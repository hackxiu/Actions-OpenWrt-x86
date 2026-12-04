#!/bin/bash
# Release Rust bootstrap output only after the installed toolchain is verified.
set -Eeuo pipefail
openwrt=$(realpath -e "${1:?OpenWrt source directory required}")
mode=${2:-}
[[ -z $mode || $mode == --check-only ]] || exit 2
if [[ $mode != --check-only && ( ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted ) ]]; then
    echo "Cleanup is only allowed on a GitHub-hosted Actions runner." >&2
    exit 1
fi
[[ -f $openwrt/include/toplevel.mk && -d $openwrt/staging_dir ]] || exit 1
mapfile -d '' trees < <(find "$openwrt/build_dir" -mindepth 3 -maxdepth 3 -type d -path '*/host/rustc-*-src' -print0)
[[ ${#trees[@]} -gt 0 ]] || { echo "Rust source tree not found." >&2; exit 1; }
for tree in "${trees[@]}"; do
    tree=$(realpath -e "$tree")
    target=$(basename "$(dirname "$(dirname "$tree")")")
    [[ $target == target-* && $tree == "$openwrt/build_dir/$target/host/"rustc-*-src ]] || exit 1
    [[ -f $tree/.built && -f $tree/x.py && ! -L $tree/build ]] || exit 1
    sdk=$(realpath -e "$openwrt/staging_dir/$target/host")
    rustc=$(realpath -e "$sdk/bin/rustc")
    cargo=$(realpath -e "$sdk/bin/cargo")
    [[ $rustc == "$sdk/"* && $cargo == "$sdk/"* ]] || exit 1
    [[ $(realpath -e "$("$rustc" --print sysroot)") == "$sdk" ]] || exit 1
    before_rust=$("$rustc" --version)
    before_cargo=$("$cargo" --version)
    while IFS= read -r -d '' link; do
        resolved=$(realpath -m "$link")
        [[ $resolved != "$tree/build" && $resolved != "$tree/build/"* ]] || {
            echo "Installed toolchain still references bootstrap output: $link" >&2
            exit 1
        }
    done < <(find "$sdk" -type l -print0)
    echo "Verified installed $before_rust; $before_cargo"
    if [[ ! -e $tree/build ]]; then
        echo "Bootstrap output already released; installed toolchain is valid."
        continue
    fi
    [[ -d $tree/build ]] || exit 1
    du -sh "$tree/build"
    if [[ $mode == --check-only ]]; then
        echo "Check only: no files removed."
        continue
    fi
    rm -rf -- "$tree/build"
    [[ $("$rustc" --version) == "$before_rust" ]]
    [[ $("$cargo" --version) == "$before_cargo" ]]
    echo "Released Rust bootstrap output; installed toolchain and build stamps retained."
done
