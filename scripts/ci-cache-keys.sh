#!/bin/bash
set -Eeuo pipefail
cd "${1:?OpenWrt directory required}"
test -f .config
python3 - <<'PY'
import hashlib, os, platform, subprocess
from pathlib import Path
root=Path.cwd()
def digest(paths):
    h=hashlib.sha256()
    for p in sorted(set(paths)):
        h.update(str(p.relative_to(root)).encode()+b"\0")
        h.update(p.read_bytes()+b"\0")
    return h.hexdigest()[:20]
# OpenWrt still verifies recipe source hashes after restoring downloads.
recipes=list(root.glob("package/**/Makefile"))+list(root.glob("feeds/**/Makefile"))
download_hash=digest(recipes+[root/".config"])
selected=b"\n".join(l for l in (root/".config").read_bytes().splitlines()
                   if l.startswith((b"CONFIG_TARGET_",b"CONFIG_GCC_",b"CONFIG_USE_MUSL",
                                    b"CONFIG_LIBC",b"CONFIG_ARCH_")))
compiler_files=[p for top in ("toolchain","include") for p in (root/top).rglob("*")
                if p.is_file() and (p.suffix in (".mk",".in") or p.name.startswith("Config."))]
family=hashlib.sha256((digest(compiler_files)+platform.machine()).encode()+selected).hexdigest()[:16]
prefix=f"owrt-cc-v1-ubuntu2404-{family}-"
run=os.getenv("GITHUB_RUN_ID","local")+"-"+os.getenv("GITHUB_RUN_ATTEMPT","1")
values={"download-key":f"owrt-dl-v1-{download_hash}",
        "ccache-prefix":prefix,"ccache-key":prefix+run}
destination=os.getenv("GITHUB_OUTPUT")
if not destination: raise SystemExit("GITHUB_OUTPUT is required")
with open(destination,"a") as f:
    for k,v in values.items(): f.write(f"{k}={v}\n")
logs=Path(os.getenv("CI_LOG_DIR","/workdir/ci-logs"))
logs.mkdir(parents=True,exist_ok=True)
def revision(p):
    r=subprocess.run(["git","-C",str(p),"rev-parse","HEAD"],text=True,capture_output=True)
    return r.stdout.strip() if r.returncode==0 else "unavailable"
with (logs/"source-revisions.txt").open("w") as f:
    for p in [root,*sorted(p for p in (root/"feeds").glob("*") if p.is_dir()),
              root/"feeds/packages/lang/golang",
              *sorted(p for p in (root/"package").glob("*") if (p/".git").exists())]:
        f.write(f"{p.relative_to(root)} {revision(p)}\n")
(logs/"config.buildinfo").write_bytes((root/".config").read_bytes())
(logs/"cache-keys.txt").write_text("\n".join(f"{k}={v}" for k,v in values.items())+"\n")
PY
