#!/bin/bash
set -Eeuo pipefail
arch=${1:?Clash architecture required}
mkdir -p files/etc/openclash/core
scratch=$(mktemp -d "${TMPDIR:-/tmp}/openclash-core.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
download() {
    curl --fail --location --retry 3 --connect-timeout 20 --max-time 600 --output "$2" "$1"
    test -s "$2"
}
download "https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-${arch}.tar.gz" "$scratch/core.tar.gz"
tar -xOzf "$scratch/core.tar.gz" > "$scratch/clash_meta"
test -s "$scratch/clash_meta"
file "$scratch/clash_meta" | grep -q 'ELF'
download "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat" "$scratch/GeoIP.dat"
download "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat" "$scratch/GeoSite.dat"
install -m 0755 "$scratch/clash_meta" files/etc/openclash/core/clash_meta
install -m 0644 "$scratch/GeoIP.dat" files/etc/openclash/GeoIP.dat
install -m 0644 "$scratch/GeoSite.dat" files/etc/openclash/GeoSite.dat
