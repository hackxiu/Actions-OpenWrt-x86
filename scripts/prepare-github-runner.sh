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
    swig quilt subversion qemu-utils
sudo apt-get clean
sudo timedatectl set-timezone "${TZ:-Asia/Shanghai}"
echo "Disk after preparation (before allocating the build volume):"
df -h /
