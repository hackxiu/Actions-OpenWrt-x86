#!/bin/bash
# Only prepare disposable GitHub-hosted Ubuntu runners, never the SSH build host.
set -Eeuo pipefail
if [[ ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted ]]; then
    echo "This script only runs on a GitHub-hosted Actions runner." >&2
    exit 1
fi
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 ]] || {
    echo "Expected the ubuntu-24.04 runner image." >&2
    exit 1
}
echo "Disk before preparation:"
df -h /
# Unused SDKs supplied by the runner image; OpenWrt builds its own toolchains.
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /usr/local/.ghcup \
    /opt/hostedtoolcache/CodeQL /usr/share/swift /usr/local/share/powershell
sudo apt-get -o Acquire::Retries=3 update
sudo env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
    rsync build-essential ca-certificates git curl wget file unzip zip bzip2 xz-utils zstd \
    python3 python3-setuptools python3-dev python3-pyelftools libncurses-dev libssl-dev \
    zlib1g-dev gawk gettext bison flex patch diffutils perl time ccache pkg-config cmake \
    ninja-build libelf-dev libtool autoconf automake autopoint texinfo help2man gperf \
    swig quilt subversion qemu-utils lvm2 e2fsprogs util-linux
sudo apt-get clean
sudo timedatectl set-timezone "${TZ:-Asia/Shanghai}"
echo "Disk after preparation (before allocating the build volume):"
df -h /

# Optional Rust compiler cache; firmware builds still work if this download is unavailable.
install_sccache() (
    set -Eeuo pipefail
    version=0.20.1
    archive="sccache-v$version-x86_64-unknown-linux-musl"
    temporary=$(mktemp -d)
    trap 'rm -rf -- "$temporary"' EXIT
    curl --fail --location --retry 2 --connect-timeout 20 --max-time 120 \
        "https://github.com/mozilla/sccache/releases/download/v$version/$archive.tar.gz" \
        -o "$temporary/sccache.tar.gz" || exit 1
    echo "c9f6c5a3ae84d9da0956b28c357a365827bda33f3383647fc0b67484c74a5ea9  $temporary/sccache.tar.gz" | sha256sum -c - || exit 1
    tar -xzf "$temporary/sccache.tar.gz" -C "$temporary" || exit 1
    "$temporary/$archive/sccache" --version || exit 1
    sudo install -m 0755 "$temporary/$archive/sccache" /usr/local/bin/sccache
)
if ! install_sccache; then
    echo "::warning::sccache unavailable; Rust compilation will proceed without it."
fi
