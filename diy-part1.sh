#!/bin/bash
set -Eeuo pipefail
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# Description: OpenWrt DIY script part 1 (Before Update feeds)
#

# Uncomment a feed source

# Custom git
function git_sparse_clone() (
    local branch="$1" repourl="$2" repodir
    shift 2
    repodir=$(mktemp -d "$PWD/.sparse-clone.XXXXXX")
    trap 'rm -rf -- "$repodir"' EXIT
    git clone --depth 1 --single-branch --filter=blob:none --sparse -b "$branch" "$repourl" "$repodir"
    git -C "$repodir" sparse-checkout set -- "$@"
    local path
    for path in "$@"; do
        test -d "$repodir/$path"
        mv -- "$repodir/$path" package/
    done
)

# Add a feed source
sed -i "/helloworld/d" "feeds.conf.default"
echo "src-git helloworld https://github.com/fw876/helloworld.git" >>"feeds.conf.default"
#
# Add PassWall and PassWall2 with shared dependencies first
sed -i '/^src-git[[:space:]]\+passwall\(_packages\|2\)\?[[:space:]]/d' feeds.conf.default
sed -i '1i src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main\nsrc-git passwall https://github.com/Openwrt-Passwall/openwrt-passwall.git;main\nsrc-git passwall2 https://github.com/Openwrt-Passwall/openwrt-passwall2.git;main' feeds.conf.default
# iStore
echo "src-git istore https://github.com/linkease/istore;main" >>"feeds.conf.default"
# DDNS.to
git_sparse_clone main https://github.com/linkease/nas-packages-luci luci/luci-app-ddnsto
git_sparse_clone master https://github.com/linkease/nas-packages network/services/ddnsto
#
mkdir -p files/usr/share
mkdir -p files/etc/
touch files/etc/hackxiu_version
mkdir -p wget
touch wget/DISTRIB_REVISION1
touch wget/DISTRIB_REVISION3
touch files/usr/share/Check_Update.sh
touch files/usr/share/hackxiu-auto.sh
touch files/usr/share/hackxiu-pw.sh

# backup config
cat >>files/etc/sysupgrade.conf <<-EOF
	/etc/config/dhcp
	/etc/config/sing-box
	/etc/config/romupdate
	/etc/config/passwall_show
	/etc/config/passwall_server
	/etc/config/passwall
	/usr/share/passwall/rules/
	/usr/share/singbox/
	/usr/share/v2ray/
	/etc/openclash/core/
	/usr/bin/chinadns-ng
	/usr/bin/sing-box
	/usr/bin/hysteria
	/usr/bin/xray
	/usr/share/v2ray/geoip.dat
	/usr/share/v2ray/geosite.dat
EOF

cat >rename.sh <<-\EOF
#!/bin/bash
set -euo pipefail
rename_version=$(cat files/etc/hackxiu_version)
str1=$(sed -n 's/^[[:space:]]*KERNEL_PATCHVER[[:space:]]*:=[[:space:]]*//p' target/linux/x86/Makefile)
kernel_patch=$(awk -v key="LINUX_VERSION-${str1}" '$1 == key && $2 == "=" {print $3}' "include/kernel-${str1}")
if [ -z "$rename_version" ] || [ -z "$str1" ] || [ -z "$kernel_patch" ]; then
    echo "Missing firmware or kernel version" >&2
    exit 1
fi
output=bin/targets/x86/64
bios="$output/openwrt-x86-64-generic-squashfs-combined.img.gz"
uefi="$output/openwrt-x86-64-generic-squashfs-combined-efi.img.gz"
test -s "$bios"
test -s "$uefi"
dev_version="${rename_version}_${str1}${kernel_patch}"
openwrt_dev="openwrt_x86-64-${dev_version}_dev_hackxiu.img.gz"
openwrt_dev_uefi="openwrt_x86-64-${dev_version}_uefi-gpt_dev_hackxiu.img.gz"
test ! -e "$output/$openwrt_dev"
test ! -e "$output/$openwrt_dev_uefi"
rm -f "$output/config.buildinfo" "$output/feeds.buildinfo" "$output/version.buildinfo" "$output/sha256sums"
rm -f "$output/openwrt-x86-64-generic-kernel.bin" "$output/openwrt-x86-64-generic.manifest"
rm -f "$output/openwrt-x86-64-generic-squashfs-combined-efi.vmdk" "$output/openwrt-x86-64-generic-squashfs-combined.vmdk" "$output/openwrt-x86-64-generic-squashfs-rootfs.img.gz"
mv "$bios" "$output/$openwrt_dev"
mv "$uefi" "$output/$openwrt_dev_uefi"
printf '%s\n' "$dev_version" > wget/op_version1
ls "$output" > wget/open_dev_md5
cd "$output"
md5sum "$openwrt_dev" > openwrt_dev.md5
md5sum "$openwrt_dev_uefi" > openwrt_dev_uefi.md5
EOF

cat >hackxiu.sh <<-\EOOF
	#!/bin/bash
	hackxiu_version="`date '+%y%m%d%H%M'`_dev_hackxiu" 
	echo $hackxiu_version >  wget/DISTRIB_REVISION1 
	echo $hackxiu_version | cut -d _ -f 1 >  files/etc/hackxiu_version  
	#######
	new_DISTRIB_REVISION=`cat  wget/DISTRIB_REVISION1`
	grep "DISTRIB_REVISION="  package/lean/default-settings/files/zzz-default-settings | cut -d \' -f 2 >  wget/DISTRIB_REVISION3
	old_DISTRIB_REVISION=`cat  wget/DISTRIB_REVISION3`
	sed -i "s/${old_DISTRIB_REVISION}/${new_DISTRIB_REVISION}/"   package/lean/default-settings/files/zzz-default-settings
	#
	grep "Check_Update.sh"  package/lean/default-settings/files/zzz-default-settings
	if [ $? != 0 ]; then
		sed -i 's/exit 0/ /'  package/lean/default-settings/files/zzz-default-settings
		cat>> package/lean/default-settings/files/zzz-default-settings<<-EOF
		sed -i '$ a alias hackxiu="sh /usr/share/Check_Update.sh"' /etc/profile
		chmod 755 /etc/init.d/romupdate
		exit 0
		EOF
	fi
	grep "hackxiu-auto.sh"  package/lean/default-settings/files/zzz-default-settings
	if [ $? != 0 ]; then
		sed -i 's/exit 0/ /'  package/lean/default-settings/files/zzz-default-settings
		cat>> package/lean/default-settings/files/zzz-default-settings<<-EOF
		sed -i '$ a alias hackxiu-auto="sh /usr/share/hackxiu-auto.sh"' /etc/profile
		chmod 755 /etc/init.d/romupdate
		exit 0
		EOF
	fi

	grep "hackxiu-pw.sh"  package/lean/default-settings/files/zzz-default-settings
	if [ $? != 0 ]; then
		sed -i 's/exit 0/ /'  package/lean/default-settings/files/zzz-default-settings
		cat>> package/lean/default-settings/files/zzz-default-settings<<-EOF
		sed -i '$ a alias hackxiu-pw="sh /usr/share/hackxiu-pw.sh"' /etc/profile
		chmod 755 /etc/init.d/romupdate
		exit 0
		EOF
	fi

	grep "xray_backup"  package/lean/default-settings/files/zzz-default-settings
	if [ $? != 0 ]; then
		sed -i 's/exit 0/ /'  package/lean/default-settings/files/zzz-default-settings
		cat>> package/lean/default-settings/files/zzz-default-settings<<-EOF
			cat> /etc/rc.local<<-EOFF
			# Put your custom commands here that should be executed once
			# the system init finished. By default this file does nothing.
			if [ -f "/etc/xray_backup/xray_backup" ]; then
			cp -f /etc/xray_backup/xray_backup /usr/bin/xray
			# chmod +x /usr/bin/xray
			# Check if the copy operation was successful
			  if [ $? -eq 0 ]; then
				 touch /tmp/xray_succ.log
			  fi
			rm -rf  /etc/xray_backup/xray_backup
			fi
			exit 0
			EOFF
			exit 0
		EOF
	fi
EOOF

cat >files/usr/share/Check_Update.sh <<-\EOF
	#!/bin/bash
	# https://github.com/hackxiu/Actions-OpenWrt-x86
	# Actions-OpenWrt-x86 By hackxiu 20210505
	#path=$(dirname $(readlink -f $0))
	# cd ${path}
	#检测准备
	if [ ! -f  "/etc/hackxiu_version" ]; then
		echo
		echo -e "\033[31m 该脚本在非hackxiu固件上运行，为避免不必要的麻烦，准备退出… \033[0m"
		echo
		exit 0
	fi
	rm -f /tmp/cloud_version
	# 获取固件云端版本号、内核版本号信息
	current_version=`cat /etc/hackxiu_version`
	wget -qO- -t1 -T2 "https://api.github.com/repos/hackxiu/Actions-OpenWrt-x86/releases/latest" | grep "tag_name" | head -n 1 | awk -F ":" '{print $2}' | sed 's/\"//g;s/,//g;s/ //g;s/v//g'  > /tmp/cloud_ts_version
	if [ -s  "/tmp/cloud_ts_version" ]; then
		cloud_version=`cat /tmp/cloud_ts_version | cut -d _ -f 1`
		cloud_kernel=`cat /tmp/cloud_ts_version | cut -d _ -f 2`
		#固件下载地址
		new_version=`cat /tmp/cloud_ts_version`
		DEV_URL=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz
		DEV_UEFI_URL=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
		openwrt_dev=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_dev.md5
		openwrt_dev_uefi=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_dev_uefi.md5
	else
		echo "请检测网络或重试！"
		exit 1
	fi
	####
	Firmware_Type="$(grep 'DISTRIB_ARCH=' /etc/openwrt_release | cut -d \' -f 2)"
	echo $Firmware_Type > /etc/hackxiu_firmware_type
	echo
	if [[ "$cloud_kernel" =~ "4.19" ]]; then
		echo
		echo -e "\033[31m 该脚本在hackxiu固件Sta版本上运行，目前只建议在Dev版本上运行，准备退出… \033[0m"
		echo
		exit 0
	fi
	#md5值验证，固件类型判断
	if [ ! -d /sys/firmware/efi ];then
		if [ "$current_version" != "$cloud_version" ];then
			wget -P /tmp "$DEV_URL" -O /tmp/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz
			wget -P /tmp "$openwrt_dev" -O /tmp/openwrt_dev.md5
			cd /tmp && md5sum -c openwrt_dev.md5
			if [ $? != 0 ]; then
	      echo "您下载文件失败，请检查网络重试…"
	      sleep 4
	      exit
			fi
			Boot_type=logic
		else
			echo -e "\033[32m 本地已经是最新版本，还更个鸡巴毛啊… \033[0m"
			echo
			exit
		fi
	else
		if [ "$current_version" != "$cloud_version" ];then
			wget -P /tmp "$DEV_UEFI_URL" -O /tmp/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
			wget -P /tmp "$openwrt_dev_uefi" -O /tmp/openwrt_dev_uefi.md5
			cd /tmp && md5sum -c openwrt_dev_uefi.md5
			if [ $? != 0 ]; then
	      echo "您下载文件失败，请检查网络重试…"
	      sleep 4
	      exit
			fi
			Boot_type=efi
		else
			echo -e "\033[32m 本地已经是最新版本，还更个鸡巴毛啊… \033[0m"
			echo
			exit
		fi
	fi

	open_up()
	{
	echo
	clear
	read -n 1 -p  " 您是否要保留配置升级，保留选择Y,否则选N:" num1
	echo
	case $num1 in
		Y|y)
		echo
	  echo -e "\033[32m >>>正在准备保留配置升级，请稍后，等待系统重启…-> \033[0m"
		echo
		sleep 3
		if [ ! -d /sys/firmware/efi ];then
			sysupgrade /tmp/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz  
		else
			sysupgrade /tmp/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
		fi
	    ;;
	    n|N)
	    echo
	    echo -e "\033[32m >>>正在准备不保留配置升级，请稍后，等待系统重启…-> \033[0m"
	    echo
	    sleep 3
		if [ ! -d /sys/firmware/efi ];then
			sysupgrade -n  /tmp/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz
		else
			sysupgrade -n  /tmp/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
		fi
	    ;;
	    *)
		  echo
	    echo -e "\033[31m err：只能选择Y/N\033[0m"
		  echo
	    read -n 1 -p  "请回车继续…"
		  echo
		  open_up
	esac
	}

	open_op()
	{
	echo
	read -n 1 -p  " 您确定要升级吗，升级选择Y,否则选N:" num1
	echo
	case $num1 in
		Y|y)
		  open_up
	    ;;
	  n|N)
	    echo
	    echo -e "\033[31m >>>您已选择退出固件升级，已经终止脚本…-> \033[0m"
	    echo
	    exit 1
	    ;;
	  *)
	    echo
	    echo -e "\033[31m err：只能选择Y/N\033[0m"
	    echo
	    read -n 1 -p  "请回车继续…"
	    echo
	    open_op
	esac
	}
	open_op
	exit 0
EOF

cat >files/usr/share/hackxiu-auto.sh <<-\EOF
	#!/bin/bash
	# https://github.com/hackxiu/Actions-OpenWrt-x86
	# Actions-OpenWrt-x86 By hackxiu 20210505
	#path=$(dirname $(readlink -f $0))
	# cd ${path}
	#检测准备
	if [ ! -f  "/etc/hackxiu_version" ]; then
		echo
		echo -e "\033[31m 该脚本在非hackxiu固件上运行，为避免不必要的麻烦，准备退出… \033[0m"
		echo
		exit 0
	fi
	rm -f /tmp/cloud_version

	# 备份backup-passwall中的xray文件
	if [ ! -d "/etc/xray_backup" ]; then
	    mkdir /etc/xray_backup
	fi
	cp -f /usr/bin/xray /etc/xray_backup/xray_backup

	# 获取固件云端版本号、内核版本号信息
	current_version=`cat /etc/hackxiu_version`
	wget -qO- -t1 -T2 "https://api.github.com/repos/hackxiu/Actions-OpenWrt-x86/releases/latest" | grep "tag_name" | head -n 1 | awk -F ":" '{print $2}' | sed 's/\"//g;s/,//g;s/ //g;s/v//g'  > /tmp/cloud_ts_version
	if [ -s  "/tmp/cloud_ts_version" ]; then
		cloud_version=`cat /tmp/cloud_ts_version | cut -d _ -f 1`
		cloud_kernel=`cat /tmp/cloud_ts_version | cut -d _ -f 2`
		#固件下载地址
		new_version=`cat /tmp/cloud_ts_version`
		DEV_URL=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz
		DEV_UEFI_URL=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
		openwrt_dev=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_dev.md5
		openwrt_dev_uefi=https://github.com/hackxiu/Actions-OpenWrt-x86/releases/download/${new_version}/openwrt_dev_uefi.md5
	else
		echo "请检测网络或重试！"
		exit 1
	fi
	####
	Firmware_Type="$(grep 'DISTRIB_ARCH=' /etc/openwrt_release | cut -d \' -f 2)"
	echo $Firmware_Type > /etc/hackxiu_firmware_type
	echo
	#md5值验证，固件类型判断
	if [ ! -d /sys/firmware/efi ];then
		if [ "$current_version" != "$cloud_version" ];then
			wget -P /tmp "$DEV_URL" -O /tmp/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz
			wget -P /tmp "$openwrt_dev" -O /tmp/openwrt_dev.md5
			cd /tmp && md5sum -c openwrt_dev.md5
			if [ $? != 0 ]; then
			  echo "您下载文件失败，请检查网络重试…"
			  sleep 4
			  exit
			fi
			sysupgrade /tmp/openwrt_x86-64-${new_version}_dev_hackxiu.img.gz
		else
			echo -e "\033[32m 本地已经是最新版本，还更个鸡巴毛啊… \033[0m"
			echo
			exit
		fi
	else
		if [ "$current_version" != "$cloud_version" ];then
			wget -P /tmp "$DEV_UEFI_URL" -O /tmp/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
			wget -P /tmp "$openwrt_dev_uefi" -O /tmp/openwrt_dev_uefi.md5
			cd /tmp && md5sum -c openwrt_dev_uefi.md5
			if [ $? != 0 ]; then
				echo "您下载文件失败，请检查网络重试…"
				sleep 1
				exit
			fi
			sysupgrade /tmp/openwrt_x86-64-${new_version}_uefi-gpt_dev_hackxiu.img.gz
		else
			echo -e "\033[32m 本地已经是最新版本，还更个鸡巴毛啊… \033[0m"
			echo
			exit
		fi
	fi

	exit 0
EOF

cat >files/usr/share/hackxiu-pw.sh <<-\EOF
	#!/bin/sh
	# Define variables
	TEMP_DIR="/tmp/test"
	PSVERSION_FILE="/usr/share/psversion"
	UNZIP_URL="https://downloads.openwrt.org/releases/packages-23.05/x86_64/packages/unzip_6.0-8_x86_64.ipk"
	UNZIP_PACKAGE="unzip_6.0-8_x86_64.ipk"
	RED='\033[0;31m'    # Red color
	BLUE='\033[0;34m'   # Blue color
	ORANGE='\033[0;33m' # Orange color
	NC='\033[0m'        # No Color (reset)

	# Echo message in red color
	echo_red() {
	  echo -e "${RED}$1${NC}"
	}

	# Echo message in blue color
	echo_blue() {
	  echo -e "${BLUE}$1${NC}"
	}

	# Echo message in orange color
	echo_orange() {
	  echo -e "${ORANGE}$1${NC}"
	}

	# Preparing for update (blue message)
	echo_blue "正在做更新前的准备工作..."
	# 检查 unzip 是否已安装
	if opkg list-installed | grep -q unzip; then
	    echo "unzip 已经安装，跳过安装步骤。"
	else
	    # 下载 unzip 包
	    echo "开始下载 unzip 包..."
	    wget -q --show-progress "$UNZIP_URL" -O "$UNZIP_PACKAGE"

	    # 检查下载是否成功
	    if [ $? -eq 0 ]; then
	        echo "下载成功，开始安装 unzip 包..."
	        opkg install "$UNZIP_PACKAGE"
	        
	        # 检查安装是否成功
	        if [ $? -eq 0 ]; then
	            echo "unzip 安装成功！"
	        else
	            echo "unzip 安装失败！"
	        fi
	    else
	        echo "unzip 下载失败！"
	    fi
	fi
	# Create temporary directory
	mkdir -p "$TEMP_DIR"

	# Get the latest release information from GitHub
	latest_release=$(curl -s https://api.github.com/repos/xiaorouji/openwrt-passwall/releases/latest)

	# Extract version number from GitHub release
	version=$(echo "$latest_release" | grep '"tag_name":' | sed -E 's/.*"tag_name": "([^"]+)".*/\1/')

	# Extract download URLs
	luci_app_passwall_url=$(echo "$latest_release" | grep -o '"browser_download_url": "[^"]*luci-23.05_luci-app-passwall_[^"]*"' | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/')
	luci_i18n_passwall_url=$(echo "$latest_release" | grep -o '"browser_download_url": "[^"]*luci-23.05_luci-i18n-passwall-zh-cn_[^"]*"' | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/')

	# Get installed version from the system and save to psversion file
	opkg list-installed | grep luci-app-passwall | awk '{print $3}' > "$PSVERSION_FILE"
	installed_version=$(cat "$PSVERSION_FILE" 2>/dev/null)

	# Check if the version is already up to date
	if [ "$installed_version" = "$version" ]; then
	  echo_red "已经是最新版本，还更新个鸡毛啊！"
	  exit 0
	fi

	# If versions do not match, prompt user for confirmation with a 10-second countdown
	echo_orange "你即将更新passwall为最新版本：$version，确定更新吗？(y/n,回车默认y，10秒后自动执行y)"
	read -t 10 -r confirmation
	confirmation=${confirmation:-y}

	if [ "$confirmation" != "y" ]; then
	  echo_blue "已取消更新。"
	  exit 0
	fi

	# If user confirms, continue with the update
	echo_blue "新版本可用，开始更新..."

	# Download files to the temporary directory
	wget -O "$TEMP_DIR/luci-23.05_luci-app-passwall_${version}_all.ipk" "$luci_app_passwall_url"
	wget -O "$TEMP_DIR/luci-23.05_luci-i18n-passwall-zh-cn_${version}_all.ipk" "$luci_i18n_passwall_url"
	sleep 5
	echo "下载完成:"
	echo "$TEMP_DIR/luci-23.05_luci-app-passwall_${version}_all.ipk"
	echo "$TEMP_DIR/luci-23.05_luci-i18n-passwall-zh-cn_${version}_all.ipk"

	# Install the downloaded IPK files
	opkg install "$TEMP_DIR/luci-23.05_luci-app-passwall_${version}_all.ipk"
	opkg install "$TEMP_DIR/luci-23.05_luci-i18n-passwall-zh-cn_${version}_all.ipk"

	# Restart the passwall service
	/etc/init.d/passwall restart

	# Update the version file with the new version
	echo "$version" > "$PSVERSION_FILE"

	echo_blue "插件已安装并且passwall服务已重启。"

	# Clean up
	rm -rf $TEMP_DIR

	exit 0

EOF
