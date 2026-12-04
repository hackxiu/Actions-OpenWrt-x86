#!/bin/bash
# Allocate each filesystem once. Destructive operations are restricted to hosted Ubuntu CI.
set -Eeuo pipefail

root_reserve=8192
temp_reserve=1024
swap_mib=4096
margin_mib=512
min_build_mib=32768
mode=${1:-}
[[ -z $mode || $mode == --plan ]] || { echo "Usage: $0 [--plan]" >&2; exit 2; }

available_mib() { echo "$(( $(df --block-size=1 --output=avail "$1" | tail -n 1) / 1048576 ))"; }
filesystem_id() { stat -c '%d' "$1"; }
report() {
    echo "Disk layout and usable space:"
    df -hT / /mnt 2>/dev/null || df -hT /
    df -i / /mnt 2>/dev/null || true
    findmnt -T / -o SOURCE,TARGET,FSTYPE,MAJ:MIN
    [[ ! -d /mnt ]] || findmnt -T /mnt -o SOURCE,TARGET,FSTYPE,MAJ:MIN
    [[ -z ${RUNNER_TEMP:-} ]] || findmnt -T "$RUNNER_TEMP" -o SOURCE,TARGET,FSTYPE,MAJ:MIN
    free -h
    swapon --show
}
plan() {
    separate=false
    if [[ -d /mnt && $(filesystem_id /) != "$(filesystem_id /mnt)" ]]; then
        separate=true
    fi
    root_pv_mib=$(( $(available_mib /) - root_reserve - margin_mib ))
    temp_pv_mib=0
    if [[ $separate == true ]]; then
        temp_pv_mib=$(( $(available_mib /mnt) - temp_reserve - margin_mib ))
        (( temp_pv_mib > 0 )) || temp_pv_mib=0
    fi
    (( root_pv_mib > 0 )) || { echo "Insufficient root space for the requested reserve." >&2; return 1; }
    build_mib=$((root_pv_mib + temp_pv_mib - swap_mib - 64))
    echo "Separate /mnt filesystem: $separate"
    echo "PV allocations: root=$root_pv_mib MiB, temp=$temp_pv_mib MiB"
    echo "Reserves: root=$root_reserve MiB, temp=$temp_reserve MiB; swap=$swap_mib MiB"
    echo "Estimated build volume: $build_mib MiB"
    (( build_mib >= min_build_mib )) || {
        echo "Build space below the $min_build_mib MiB minimum; refusing allocation." >&2
        return 1
    }
}

if [[ $mode == --plan ]]; then
    report
    plan
    exit 0
fi

[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]] || {
    echo "Allocation is only permitted on disposable GitHub-hosted runners." >&2; exit 1;
}
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 ]] || {
    echo "Expected the ubuntu-24.04 runner image." >&2; exit 1;
}
for tool in fallocate losetup pvcreate pvremove vgs vgcreate vgremove lvcreate \
    mkfs.ext4 mkswap swapon swapoff mount umount mountpoint findmnt python3; do
    command -v "$tool" >/dev/null || {
        echo "Required build-space tool is missing: $tool" >&2; exit 1;
    }
done
mountpoint -q /workdir && { echo "/workdir is already mounted; refusing to replace it." >&2; exit 1; }
[[ ! -d /workdir || -z $(ls -A /workdir) ]] || {
    echo "/workdir is not empty; refusing to shadow existing files." >&2; exit 1;
}
for file in /pv.img /mnt/tmp-pv.img; do
    [[ ! -e $file && ! -L $file ]] || { echo "Allocation file already exists: $file" >&2; exit 1; }
done
sudo vgs buildvg >/dev/null 2>&1 && { echo "buildvg already exists." >&2; exit 1; }

loops=()
files=()
vg_created=false
swap_active=false
build_mounted=false
rollback() {
    local status=$?
    trap - EXIT
    if (( status != 0 )); then
        set +e
        echo "Allocation failed; releasing only resources created by this script." >&2
        # Never unlink a backing file while its mount/swap/VG is still active.
        if [[ $build_mounted == true ]] && ! sudo umount /workdir; then
            echo "Unmount failed; retaining backing resources for runner disposal." >&2
            exit "$status"
        fi
        if [[ $swap_active == true ]] && ! sudo swapoff /dev/buildvg/swap; then
            echo "Swap release failed; retaining backing resources for runner disposal." >&2
            exit "$status"
        fi
        if [[ $vg_created == true ]] && ! sudo vgremove -f buildvg; then
            echo "Volume-group release failed; retaining backing resources for runner disposal." >&2
            exit "$status"
        fi
        for device in "${loops[@]}"; do
            sudo pvremove -ff -y "$device"
            sudo losetup -d "$device" || {
                echo "Loop detach failed; retaining backing files for runner disposal." >&2
                exit "$status"
            }
        done
        for file in "${files[@]}"; do sudo rm -f -- "$file"; done
    fi
    exit "$status"
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

report
# Preserve the previous workflow's unused-image cleanup.
if command -v docker >/dev/null; then
    sudo docker image prune --all --force || echo "::warning::Docker image cleanup failed."
fi
sudo swapoff -a
if [[ -f /mnt/swapfile && ! -L /mnt/swapfile ]]; then sudo rm -f /mnt/swapfile; fi
plan

create_pv() {
    local file=$1 size=$2 device
    files+=("$file")
    sudo fallocate -l "$((size * 1048576))" "$file"
    device=$(sudo losetup --find --show "$file")
    loops+=("$device")
    sudo pvcreate -f "$device"
}
create_pv /pv.img "$root_pv_mib"
if (( temp_pv_mib > 0 )); then create_pv /mnt/tmp-pv.img "$temp_pv_mib"; fi
sudo vgcreate buildvg "${loops[@]}"
vg_created=true
sudo lvcreate -L "${swap_mib}M" -n swap buildvg
sudo mkswap /dev/buildvg/swap
sudo swapon /dev/buildvg/swap
swap_active=true
sudo lvcreate -l 100%FREE -n buildlv buildvg
# Do not discard the backing-file allocation, which protects the root reserve.
sudo mkfs.ext4 -Enodiscard -m0 /dev/buildvg/buildlv
sudo mkdir -p /workdir
sudo mount /dev/buildvg/buildlv /workdir
build_mounted=true
sudo chown "$(id -u):$(id -g)" /workdir

(( $(available_mib /) >= root_reserve )) || {
    echo "Root reserve verification failed." >&2; exit 1;
}
if (( temp_pv_mib > 0 )); then
    (( $(available_mib /mnt) >= temp_reserve )) || {
        echo "/mnt reserve verification failed." >&2; exit 1;
    }
fi
mountpoint -q /workdir
[[ $(filesystem_id /workdir) != "$(filesystem_id /)" ]] || {
    echo "/workdir is not a separate build filesystem." >&2; exit 1;
}
(( $(available_mib /workdir) >= min_build_mib )) || {
    echo "Mounted build space is below the minimum." >&2; exit 1;
}
echo "Allocation and reserve verification passed."
report
df -hT /workdir
ROOT_PV_MIB=$root_pv_mib TEMP_PV_MIB=$temp_pv_mib SEPARATE_MNT=$separate \
ROOT_RESERVE_MIB=$root_reserve SWAP_MIB=$swap_mib python3 - <<'PY'
import json, os, shutil
from pathlib import Path
data = {name.lower(): os.environ[name] for name in
        ("ROOT_PV_MIB", "TEMP_PV_MIB", "SEPARATE_MNT", "ROOT_RESERVE_MIB", "SWAP_MIB")}
data["available_bytes"] = {p: shutil.disk_usage(p).free for p in ("/", "/workdir")}
data["runner_temp"] = os.getenv("RUNNER_TEMP")
destination = Path(os.environ["GITHUB_WORKSPACE"]) / "runner-space.json"
destination.write_text(json.dumps(data, indent=2) + "\n")
PY
