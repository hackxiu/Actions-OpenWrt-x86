#!/bin/bash
# One build entry point; preserve make's exit code and full diagnostics.
set -Eeuo pipefail
phase=${1:?Expected download, tools, toolchain, rust or firmware}
root=${OPENWRT_ROOT:-/workdir/openwrt}
logs=${CI_LOG_DIR:-/workdir/ci-logs}
helper="$root/.ci/ci-cache.py"
case "$phase" in
    download) args=(-j8 download V=s) ;;
    tools) args=(-j4 JOBS=1 -l6 tools/install V=s) ;;
    toolchain) args=(-j4 JOBS=1 -l6 toolchain/install V=s) ;;
    rust) args=(-j2 JOBS=1 -l6 package/feeds/packages/rust/host/compile V=s) ;;
    firmware) args=(-j4 JOBS=1 -l6 V=s) ;;
    *) echo "Unknown build phase: $phase" >&2; exit 2 ;;
esac
cd "$root"
test -f include/toplevel.mk
mkdir -p "$logs"
export CARGO_BUILD_JOBS=2
export SCCACHE_DIR="${CI_CACHE_ROOT:-/workdir/cache}/objects/sccache"
export SCCACHE_CACHE_SIZE=512M
export SCCACHE_IGNORE_SERVER_IO_ERROR=1

run_make() {
    local label=$1
    shift
    set +e
    make "$@" 2>&1 | tee "$logs/$label.log"
    local status=("${PIPESTATUS[@]}")
    set -e
    (( status[0] == 0 )) || return "${status[0]}"
    return "${status[1]}"
}

validate_rust() {
    local status=0
    python3 "$helper" rust-capture "$root" > "$logs/rust-validation.log" 2>&1 || status=$?
    cat "$logs/rust-validation.log"
    return "$status"
}

if [[ $phase == rust ]]; then
    test -x staging_dir/host/bin/libdeflate-gzip || {
        echo "Run tools/install before Rust." >&2; exit 1;
    }
    compilers=(staging_dir/toolchain-*/bin/*-openwrt-linux-*-gcc)
    [[ -x ${compilers[0]} ]] || {
        echo "Run toolchain/install before Rust." >&2; exit 1;
    }
fi
started=$SECONDS
code=0
run_make "$phase" "${args[@]}" || code=$?
if [[ $phase == rust ]]; then
    if (( code == 0 )); then
        validate_rust || code=$?
    fi
    # Retry only when a restored Rust distribution was actually used.
    if (( code != 0 )) && [[ -f .ci/rust-cache-used ]]; then
        echo "Restored Rust failed build/validation; retrying once from source."
        rm -f .ci/rust-cache-used
        cache="${CI_CACHE_ROOT:-/workdir/cache}/rust"
        rm -f "$cache/manifest.json"
        make -j1 package/feeds/packages/rust/host/clean V=s > "$logs/rust-clean.log" 2>&1
        code=0
        run_make rust-retry "${args[@]}" || code=$?
        if (( code == 0 )); then
            validate_rust || code=$?
        fi
    fi
fi
printf '%s\t%s\t%s\n' "$phase" "$code" "$((SECONDS-started))" >> "$logs/timings.tsv"
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    printf '* %s: exit %s, %s seconds\n' "$phase" "$code" "$((SECONDS-started))" >> "$GITHUB_STEP_SUMMARY"
fi
exit "$code"
