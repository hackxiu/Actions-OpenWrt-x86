#!/bin/bash
# Keep full compiler diagnostics and the original failure status.
set -Eeuo pipefail
phase=${1:?Expected download, tools, toolchain, rust or firmware}
root=${OPENWRT_ROOT:-/workdir/openwrt}
logs=${CI_LOG_DIR:-/workdir/ci-logs}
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
if [[ $phase == rust ]]; then
    test -x staging_dir/host/bin/libdeflate-gzip || {
        echo "Missing OpenWrt host tools: run tools/install before Rust." >&2; exit 1;
    }
    compilers=(staging_dir/toolchain-*/bin/*-openwrt-linux-*-gcc)
    [[ -x ${compilers[0]} ]] || {
        echo "Missing target C compiler: run toolchain/install before Rust." >&2; exit 1;
    }
fi
export CARGO_BUILD_JOBS=2
started=$SECONDS
set +e
make "${args[@]}" 2>&1 | tee "$logs/$phase.log"
status=("${PIPESTATUS[@]}")
set -e
code=${status[0]}
(( code != 0 || status[1] == 0 )) || code=${status[1]}
printf '%s\t%s\t%s\n' "$phase" "$code" "$((SECONDS-started))" >> "$logs/timings.tsv"
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    printf '* %s: exit %s, %s seconds\n' "$phase" "$code" "$((SECONDS-started))" >> "$GITHUB_STEP_SUMMARY"
fi
exit "$code"
