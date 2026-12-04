#!/usr/bin/env python3
"""OpenWrt CI caches: download snapshots, compiler caches, and verified Rust distributions."""
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile

GIB = 1024 ** 3
DOWNLOAD_LIMIT = 3 * GIB
GO_LIMIT = GIB
RUST_LIMIT = 2 * GIB


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, indent=2) + "\n")
    temporary.replace(path)


def digest(files, base):
    result = hashlib.sha256()
    for path in sorted(set(files)):
        if path.is_file():
            result.update(str(path.relative_to(base)).encode() + b"\0")
            result.update(path.read_bytes() + b"\0")
    return result.hexdigest()


def sha256(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def output(name, value):
    destination = os.getenv("GITHUB_OUTPUT")
    if destination:
        with open(destination, "a") as stream:
            stream.write(f"{name}={value}\n")


def command(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def has_sccache():
    binary = shutil.which("sccache")
    if not binary:
        return False
    try:
        return command(binary, "--version") == "sccache 0.20.1"
    except (OSError, subprocess.SubprocessError):
        return False


def link_or_copy(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.link(source, destination)
    except OSError:
        shutil.copy2(source, destination)


def regular_files(directory):
    if not directory.exists():
        return []
    return [p for p in directory.rglob("*") if p.is_file() and not p.is_symlink()]


def recipe_files(directory):
    # A nested Go feed clone has .git/logs timestamps that change on every checkout.
    return [p for p in regular_files(directory)
            if not {".git", "__pycache__"}.intersection(p.relative_to(directory).parts)]


def trim(directory, limit):
    files = regular_files(directory)
    size = sum(p.stat().st_size for p in files)
    for path in sorted(files, key=lambda p: p.stat().st_mtime):
        if size <= limit:
            break
        size -= path.stat().st_size
        path.unlink()
    return size


def configure(root, cache):
    """Only alter build cache options; package selections stay untouched."""
    options = {
        "DEVEL": "y",
        "CCACHE": "y",
        "CCACHE_DIR": json.dumps(str(cache / "objects/ccache")),
        "GOLANG_BUILD_CACHE_DIR": json.dumps(str(cache / "objects/go")),
        "RUST_SCCACHE": "y" if has_sccache() else "n",
        "RUST_SCCACHE_DIR": json.dumps(str(cache / "objects/sccache")),
    }
    config = root / ".config"
    lines = config.read_text().splitlines()
    for key, value in options.items():
        pattern = re.compile(r"^(?:CONFIG_" + key + r"=|# CONFIG_" + key + r" is not set$)")
        lines = [line for line in lines if not pattern.match(line)]
        lines.append(f"CONFIG_{key}={value}" if value != "n" else f"# CONFIG_{key} is not set")
    config.write_text("\n".join(lines) + "\n")
    (root / ".ci").mkdir(exist_ok=True)
    shutil.copy2(Path(__file__), root / ".ci/ci-cache.py")
    for name in ("downloads", "objects/ccache", "objects/go", "objects/sccache", "rust"):
        (cache / name).mkdir(parents=True, exist_ok=True)


def keys(root, cache, logs):
    config = (root / ".config").read_text().splitlines()
    cache_only = ("CONFIG_RUST_SCCACHE=", "CONFIG_RUST_SCCACHE_DIR=",
                  "CONFIG_GOLANG_BUILD_CACHE_DIR=")
    selected = "\n".join(line for line in config if line.startswith(
        ("CONFIG_TARGET_", "CONFIG_GCC_", "CONFIG_USE_MUSL", "CONFIG_LIBC",
         "CONFIG_ARCH_", "CONFIG_RUST_", "CONFIG_GOLANG_", "CONFIG_PKG_"))
        and not line.startswith(cache_only)).encode()
    compiler_files = [p for name in ("tools", "toolchain", "include")
                      for p in recipe_files(root / name)]
    host = json.dumps({
        "os": Path("/etc/os-release").read_text(),
        "machine": platform.machine(),
        "gcc": command("gcc", "-dumpfullversion"),
        "image": os.getenv("ImageVersion", "local"),
        "libc": platform.libc_ver(),
    }, sort_keys=True)
    family = hashlib.sha256(host.encode() + selected +
                            digest(compiler_files, root).encode()).hexdigest()[:24]
    rust_dir = root / "feeds/packages/lang/rust"
    rust_fingerprint = hashlib.sha256((family + digest(recipe_files(rust_dir), root)).encode()).hexdigest()
    go_fingerprint = digest(recipe_files(root / "feeds/packages/lang/golang"), root)
    object_family = hashlib.sha256((family + rust_fingerprint + go_fingerprint).encode()).hexdigest()[:24]
    recipes = list(root.glob("package/**/Makefile")) + list(root.glob("feeds/**/Makefile"))
    download_family = digest(recipes + [root / ".config"], root)[:24]
    run = os.getenv("GITHUB_RUN_ID", "local") + "-" + os.getenv("GITHUB_RUN_ATTEMPT", "1")
    plan = {
        "root": str(root), "cache": str(cache), "logs": str(logs),
        "rust_fingerprint": rust_fingerprint,
        "downloads_prefix": "owrt-dl-v2-",
        "downloads_key": f"owrt-dl-v2-{download_family}-{run}",
        "objects_prefix": f"owrt-obj-v2-{object_family}-",
        "objects_key": f"owrt-obj-v2-{object_family}-{run}",
        "rust_prefix": f"owrt-rust-v2-{rust_fingerprint}-",
        "rust_key": f"owrt-rust-v2-{rust_fingerprint}-{run}",
    }
    write_json(root / ".ci/cache-plan.json", plan)
    for name, value in plan.items():
        if name.endswith(("_key", "_prefix")):
            output(name.replace("_", "-"), value)
    logs.mkdir(parents=True, exist_ok=True)
    shutil.copy2(root / ".config", logs / "config.buildinfo")
    write_json(logs / "cache-plan.json", plan)
    with (logs / "source-revisions.txt").open("w") as stream:
        for path in [root, *sorted(p for p in (root / "feeds").glob("*") if p.is_dir()),
                     root / "feeds/packages/lang/golang",
                     *sorted(p for p in (root / "package").glob("*") if (p / ".git").exists())]:
            try:
                revision = command("git", "-C", str(path), "rev-parse", "HEAD")
            except subprocess.CalledProcessError:
                revision = "unavailable"
            stream.write(f"{path.relative_to(root)} {revision}\n")


def hydrate(root, cache):
    for source in regular_files(cache / "downloads"):
        relative = source.relative_to(cache / "downloads")
        destination = root / "dl" / relative
        if not destination.exists() and not destination.is_symlink():
            link_or_copy(source, destination)


def snapshot(root, cache, limit=None):
    """Archive downloads; keep Git databases/indexes atomic and omit credentials."""
    limit = DOWNLOAD_LIMIT if limit is None else limit
    download = root / "dl"
    files = [p for p in download.glob("*") if p.is_file() and not p.is_symlink()]
    for name in ("rustc", "go-mod-cache/cache/download", "cargo/registry/cache"):
        files.extend(regular_files(download / name))
    units = [[p] for p in set(files) if not p.name.endswith((".lock", ".tmp", ".partial"))]
    # A partially saved Git database can break Cargo instead of causing a clean miss.
    for name in ("cargo/git/db", "cargo/registry/index"):
        parent = download / name
        if parent.exists():
            for directory in parent.iterdir():
                if directory.is_dir() and not directory.is_symlink():
                    group = [p for p in regular_files(directory) if not p.name.endswith(".lock")]
                    if group:
                        units.append(group)
    chosen, size = [], 0
    for group in sorted(units, key=lambda group: max(p.stat().st_mtime for p in group), reverse=True):
        length = sum(p.stat().st_size for p in group)
        if size + length <= limit:
            chosen.extend(group)
            size += length
    with tempfile.TemporaryDirectory(prefix="download-snapshot-", dir=cache) as temporary:
        stage = Path(temporary)
        for path in chosen:
            link_or_copy(path, stage / path.relative_to(download))
        shutil.rmtree(cache / "downloads")
        stage.rename(cache / "downloads")
    print(f"Download snapshot: {len(chosen)} files, {size / GIB:.2f} GiB")


def rust_restore(root, cache, tree, host, target):
    write_json(tree / ".ci-rust-info.json", {"host": host, "target": target})
    manifest = json.loads((cache / "rust/manifest.json").read_text())
    expected = json.loads((root / ".ci/cache-plan.json").read_text())["rust_fingerprint"]
    if (manifest["fingerprint"], manifest["host"], manifest["target"]) != (expected, host, target):
        raise ValueError("Rust cache compatibility mismatch")
    files = manifest["files"]
    if not isinstance(files, dict) or not files:
        raise ValueError("Invalid Rust distribution manifest")
    if any(not re.fullmatch(
            r"(rustc|rust-std|rust-src|cargo|llvm-tools|build-manifest)-[A-Za-z0-9_.+-]+\.tar\.gz", name)
            for name in files):
        raise ValueError("Unexpected Rust distribution filename")
    if sum((cache / "rust" / name).stat().st_size for name in files) > RUST_LIMIT:
        raise ValueError("Invalid Rust cache size")
    for name, checksum in files.items():
        archive = cache / "rust" / name
        if archive.is_symlink() or sha256(archive) != checksum:
            raise ValueError("Rust distribution checksum mismatch")
        subprocess.run(["gzip", "-t", str(archive)], check=True)
    # Upstream Host/Install installs these distributions and creates its normal stamps.
    destination = tree / "build/dist"
    destination.mkdir(parents=True, exist_ok=True)
    for name in files:
        path = destination / name
        if path.exists():
            path.unlink()
        link_or_copy(cache / "rust" / name, path)
    (root / ".ci/rust-cache-used").touch()
    print("Verified Rust distributions restored; upstream installation follows.")


def rust_capture(root, cache, logs):
    trees = list(root.glob("build_dir/target-*/host/rustc-*-src"))
    if len(trees) != 1:
        raise ValueError("Expected exactly one Rust build tree")
    tree = trees[0]
    info = json.loads((tree / ".ci-rust-info.json").read_text())
    sdk = root / "staging_dir" / tree.parents[1].name / "host"
    rustc = sdk / "bin/rustc"
    version = command(str(rustc), "--version")
    expected_version = tree.name.removeprefix("rustc-").removesuffix("-src")
    if not version.startswith("rustc " + expected_version + " "):
        raise ValueError("Installed Rust version does not match the build tree")
    if Path(command(str(rustc), "--print", "sysroot")).resolve() != sdk.resolve():
        raise ValueError("Rust sysroot does not match installed SDK")
    cargo_version = command(str(sdk / "bin/cargo"), "--version")
    with tempfile.TemporaryDirectory(prefix="rust-check-", dir=logs) as temporary:
        source = Path(temporary) / "probe.rs"
        source.write_text("pub fn cache_probe() -> usize { std::mem::size_of::<usize>() }\n")
        subprocess.run([str(rustc), "--target", info["target"], "--crate-type", "lib",
                        "--emit", "metadata", "-o", str(Path(temporary) / "probe.rmeta"),
                        str(source)], check=True)
    try:
        archives = sorted((tree / "build/dist").glob("*.tar.gz"))
        if not archives or sum(p.stat().st_size for p in archives) > RUST_LIMIT:
            print("Rust SDK verified; distributions exceed cache budget or are unavailable. Cache save skipped.")
            output("cache-ready", "false")
            return
        fingerprint = json.loads((root / ".ci/cache-plan.json").read_text())["rust_fingerprint"]
        data = dict(info, fingerprint=fingerprint, rustc=version, cargo=cargo_version,
                    files={p.name: sha256(p) for p in archives})
        stage = cache / "rust.new"
        if stage.exists():
            shutil.rmtree(stage)
        stage.mkdir()
        for path in archives:
            link_or_copy(path, stage / path.name)
        write_json(stage / "manifest.json", data)
        shutil.rmtree(cache / "rust")
        stage.rename(cache / "rust")
        write_json(logs / "rust-cache.json", data)
        output("cache-ready", "true")
        output("cache-save", "false" if (root / ".ci/rust-cache-used").exists() else "true")
        print(f"Verified {version}; {cargo_version}; Rust target metadata probe passed.")
    except OSError as error:
        print(f"::warning::Rust SDK verified, but cache capture failed: {error}")
        output("cache-ready", "false")


def objects(root, cache, logs, reset=False):
    env = dict(os.environ, CCACHE_DIR=str(cache / "objects/ccache"),
               SCCACHE_DIR=str(cache / "objects/sccache"), SCCACHE_CACHE_SIZE="512M",
               SCCACHE_IGNORE_SERVER_IO_ERROR="1")
    ccache = root / "staging_dir/host/bin/ccache"
    programs = [(str(ccache) if ccache.exists() else shutil.which("ccache"),
                 ["-z"] if reset else ["-s"], "ccache")]
    if has_sccache():
        programs.append((shutil.which("sccache"), ["--zero-stats"] if reset else ["--show-stats"], "sccache"))
    for binary, args, name in programs:
        if binary:
            try:
                result = subprocess.run([binary, *args], env=env, capture_output=True, text=True, timeout=60)
                (logs / f"{name}-statistics.txt").write_text(result.stdout + result.stderr)
                print(result.stdout + result.stderr)
            except (OSError, subprocess.SubprocessError) as error:
                print(f"::warning::{name} statistics unavailable: {error}")
    if not reset:
        if has_sccache():
            try:
                subprocess.run(["sccache", "--stop-server"], env=env, capture_output=True, timeout=60)
            except (OSError, subprocess.SubprocessError) as error:
                print(f"::warning::Unable to stop sccache for snapshot: {error}")
        trim(cache / "objects/go", GO_LIMIT)
        if ccache.exists():
            subprocess.run([str(ccache), "-M", "2G", "-c"], env=env, check=False)


CACHE_MARGIN = GIB
OBJECTS_LIMIT = 4 * GIB


def volume_space(path):
    """Use available blocks for the runner user, not root-only reserved blocks."""
    existing = Path(path)
    while not existing.exists():
        existing = existing.parent
    status = os.statvfs(existing)
    return {
        "device": existing.stat().st_dev,
        "free": status.f_bavail * status.f_frsize,
        "inodes": status.f_favail if status.f_files else None,
    }


def cache_temp():
    # Match actions/cache's createTempDirectory; TMPDIR does not control it.
    return Path(os.getenv("RUNNER_TEMP") or "/home/actions/temp")


def record_space(logs, data):
    with (logs / "cache-space-checks.jsonl").open("a") as stream:
        stream.write(json.dumps(data) + "\n")
    print("Cache space check: " + json.dumps(data))
    if os.getenv("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
            stream.write(f"* Cache {data['phase']} {data['layer']}: {data['reason']}\n")


def guard_restore(cache, logs):
    temporary = volume_space(cache_temp())
    destination = volume_space(cache)
    limits = {"downloads": DOWNLOAD_LIMIT, "objects": OBJECTS_LIMIT, "rust": RUST_LIMIT}
    total = sum(limits.values())
    for layer, limit in limits.items():
        same = temporary["device"] == destination["device"]
        required = total + limit + CACHE_MARGIN if same else limit + CACHE_MARGIN
        enough = temporary["free"] >= required
        if not same:
            enough = enough and destination["free"] >= total + CACHE_MARGIN
        for space in (temporary, destination):
            enough = enough and (space["inodes"] is None or space["inodes"] >= 4096)
        output("restore-" + layer, str(enough).lower())
        record_space(logs, {
            "phase": "restore", "layer": layer, "temporary": str(cache_temp()),
            "temporary_space": temporary, "destination_space": destination,
            "required_temp_bytes": required, "ready": enough,
            "reason": "space available" if enough else "skip restore: insufficient space or inodes",
        })


def guard_save(root, cache, logs, layer):
    if layer not in ("downloads", "objects", "rust"):
        raise ValueError("Unknown cache layer")
    temporary = volume_space(cache_temp())
    files = regular_files(cache / layer)
    size = sum(p.stat().st_size for p in files)
    metadata = len(files) * 4096
    resized = False
    # Zstd archives can be slightly larger than incompressible inputs.
    required = size + size // 50 + metadata + CACHE_MARGIN
    if layer == "downloads" and size and required > temporary["free"]:
        budget = max(0, (temporary["free"] - CACHE_MARGIN - metadata) * 100 // 102)
        budget = min(DOWNLOAD_LIMIT, budget)
        if budget >= 256 * 1024 * 1024:
            snapshot(root, cache, limit=budget)
            files = regular_files(cache / layer)
            size = sum(p.stat().st_size for p in files)
            required = size + size // 50 + len(files) * 4096 + CACHE_MARGIN
            resized = True
            temporary = volume_space(cache_temp())
    ready = bool(size) and temporary["free"] >= required
    ready = ready and (temporary["inodes"] is None or temporary["inodes"] >= 4096)
    output("ready", str(ready).lower())
    reason = "space available" if ready else "skip save: empty cache or insufficient temporary space"
    if ready and resized:
        reason = "download snapshot reduced to fit temporary space"
    record_space(logs, {
        "phase": "save", "layer": layer, "temporary": str(cache_temp()),
        "temporary_space": temporary, "payload_bytes": size,
        "required_temp_bytes": required, "resized": resized, "ready": ready, "reason": reason,
    })
    report = logs / "cache-report.md"
    if report.exists():
        lines = report.read_text().splitlines()
        for index, line in enumerate(lines):
            if line.startswith("| " + layer + " |"):
                parts = line.split("|")
                parts[-2] = f" {size / GIB:.2f} GiB "
                lines[index] = "|".join(parts)
        lines.extend(["", f"Save guard ({layer}): {reason}."])
        report.write_text("\n".join(lines) + "\n")


def main():
    operation = sys.argv[1]
    root = Path(sys.argv[2]).resolve()
    if not (root / "include/toplevel.mk").is_file():
        raise ValueError("Not an OpenWrt source directory")
    cache = Path(os.getenv("CI_CACHE_ROOT", "/workdir/cache")).resolve()
    logs = Path(os.getenv("CI_LOG_DIR", "/workdir/ci-logs")).resolve()
    logs.mkdir(parents=True, exist_ok=True)
    if operation == "configure":
        configure(root, cache)
    elif operation == "keys":
        keys(root, cache, logs)
    elif operation == "hydrate":
        try:
            hydrate(root, cache)
        except OSError as error:
            print(f"::warning::Download cache hydration incomplete: {error}; make download will verify/refetch.")
    elif operation == "snapshot":
        snapshot(root, cache)
    elif operation == "reset":
        objects(root, cache, logs, reset=True)
    elif operation == "finish":
        objects(root, cache, logs)
        snapshot(root, cache)
        report = ["## Build cache report", "",
                  f"Mode: {os.getenv('CACHE_MODE', 'normal')}", "",
                  "| Layer | Restored key / state | Size |", "|---|---|---|"]
        for layer, variable in (("downloads", "DOWNLOAD_CACHE_MATCH"),
                                ("objects", "OBJECT_CACHE_MATCH"), ("rust", "RUST_CACHE_MATCH")):
            size = sum(p.stat().st_size for p in regular_files(cache / layer))
            restored = os.getenv(variable) or "not restored"
            report.append(f"| {layer} | {restored} | {size / GIB:.2f} GiB |")
        report.extend(["", "Rust distributions used: " + str((root / ".ci/rust-cache-used").exists()),
                       "Ccache/sccache counters were reset after restore; detailed statistics are in the log artifact.", ""])
        text = "\n".join(report)
        (logs / "cache-report.md").write_text(text)
        if os.getenv("GITHUB_STEP_SUMMARY"):
            with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
                stream.write(text)
    elif operation == "guard-restore":
        guard_restore(cache, logs)
    elif operation == "guard-save":
        guard_save(root, cache, logs, sys.argv[3])
    elif operation == "rust-restore":
        try:
            rust_restore(root, cache, Path(sys.argv[3]), sys.argv[4], sys.argv[5])
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
            print(f"Rust cache miss/rejected: {error}; compile from source.")
            return 1
    elif operation == "rust-capture":
        rust_capture(root, cache, logs)
    else:
        raise ValueError(f"Unknown operation: {operation}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
