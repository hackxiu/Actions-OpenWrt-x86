# Actions-OpenWrt-x86

面向 **x86-64 主机**的 OpenWrt 定制固件，基于 [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede) 的 master 分支，通过 GitHub Actions 编译。提供 BIOS／UEFI 启动镜像，集成代理分流、VPN、Docker、磁盘管理、下载及系统监控功能。

默认采用**旁路由模式**：LAN 使用静态地址，关闭 LAN 的 DHCPv4、DHCPv6、RA 和 NDP 通告／代理，保留 DNS 功能。

## 默认登录与网络配置

| 项目 | 默认值 | 说明 |
| --- | --- | --- |
| 管理地址 | http://10.0.0.2 | 在相同局域网内访问 LuCI 管理页面 |
| 管理员账号 | root | Web 管理及 SSH 管理账号 |
| 初始密码 | password | 登录后请修改 |
| LAN IPv4 地址 | 10.0.0.2 | 旁路由自身的管理地址 |
| 子网掩码 | 255.255.240.0 | 对应 /20 |
| 网段 | 10.0.0.0/20 | 广播地址为 10.0.15.255 |
| 默认网关 | 10.0.0.1 | 旁路由使用的上游主路由地址；已有配置时保留原值 |
| 上游 DNS | 10.0.0.1 | 已有 LAN DNS 配置时保留原值 |
| LAN DHCPv4 服务 | 关闭 | 不向局域网设备分配 IPv4 地址 |
| LAN DHCPv6 服务 | 关闭 | 不向局域网设备分配 IPv6 地址 |
| LAN RA | 关闭 | 不向客户端发送 IPv6 路由通告 |
| LAN NDP 代理 | 关闭 | 不在 LAN 上启用 NDP 代理 |
| DNS 服务 | 保留 | 保留 dnsmasq 的 DNS 功能；关闭 DHCP 不等于关闭 DNS |
| 时区 | Asia/Shanghai，UTC+8 | 北京时间 |

这些是项目针对全新配置的默认设置，依据 [diy-part2.sh](diy-part2.sh) 中的地址替换及首次启动脚本。保留旧配置升级时，LAN 地址、掩码以已有网络配置为准；网关、DNS 已有值也不会被上述脚本覆盖。首次初始化脚本仍会关闭 LAN 的 DHCP／RA／NDP。

旁路由应接入主路由的 LAN 网络，主路由负责 DHCP 地址分配。先确认 10.0.0.2 未被其他设备使用；如果实际主路由不是 10.0.0.1，应按实际网络修改旁路由地址、网关和 DNS。接口与网口的对应关系取决于设备识别结果，请在“网络 → 接口”中确认。

## 插件清单说明

主构建工作流读取 [.diffconfig](.diffconfig)，并在拉取源码和 feeds 后执行 make defconfig。下表分别列出配置显式选择的应用、已有测试固件中的默认应用，以及后台工具，避免将翻译包、依赖库和功能开关重复计为插件。

**配置选择不等于最终安装结果。** 上游 master 和插件仓库会更新，实际包含的软件包、版本与 LuCI 页面应以对应构建的最终配置和固件内已安装清单为准。仅下载了插件源码，也不代表已编译进固件。

## 配置显式选择的应用

当前 .diffconfig 显式选择 **19 项 LuCI 应用**。其中标注“待构建确认”的项目，已有测试产物没有同名应用包，不能直接写成成品已经包含。

| 分类 | 插件 | 软件包 | 中文功能介绍 | 配置与收录说明 |
| --- | --- | --- | --- | --- |
| 代理分流 | PassWall | luci-app-passwall | 节点与订阅管理、多协议代理、访问分流和透明代理配置 | 已选择；与 PassWall2 共用部分核心组件 |
| 代理分流 | PassWall2 | luci-app-passwall2 | 另一套代理管理界面，提供节点管理、分流和透明代理配置 | 已选择；与 PassWall 同时编译安装 |
| 代理分流 | OpenClash | luci-app-openclash | Clash 配置、订阅、规则及策略组管理 | 已选择；项目额外预置 Meta 核心及 GeoIP／GeoSite 数据 |
| VPN／组网 | WireGuard 管理 | luci-app-wireguard | WireGuard VPN 管理 | 同名应用包待构建确认；另已选择 WireGuard 协议支持、工具及内核模块 |
| VPN／组网 | IPSec VPN 服务 | luci-app-ipsec-vpnd | 配置 IPSec VPN 服务，供远程设备接入 | 已选择；配合 strongSwan |
| VPN／组网 | OpenVPN 服务 | luci-app-openvpn-server | 管理 OpenVPN 服务端及远程接入配置 | 已选择；配合 OpenVPN 和证书工具 |
| VPN／组网 | SoftEther VPN | luci-app-softethervpn | 管理 SoftEther 多协议 VPN | 已选择；同时选择服务端、客户端和桥接组件 |
| VPN／组网 | ZeroTier | luci-app-zerotier | 加入虚拟局域网，实现远程组网 | 已选择 |
| 多线路 | MWAN3 | luci-app-mwan3 | 多 WAN 策略路由、链路切换与负载均衡 | 已选择 |
| 多线路 | MWAN3 Helper | luci-app-mwan3helper | 多线路辅助配置与规则管理 | 已选择；同名应用包待构建确认 |
| 容器 | Docker 管理 | luci-app-dockerman | 在 Web 页面管理 Docker 镜像、容器、网络及存储 | 已选择；配套 Docker、dockerd、Docker Compose |
| 存储 | DiskMan | luci-app-diskman | 查看磁盘、分区、挂载及磁盘健康信息 | 已选择；启用相关磁盘工具选项 |
| 网盘 | 阿里云盘 WebDAV | luci-app-aliyundrive-webdav | 将阿里云盘内容通过 WebDAV 提供给客户端访问 | 已选择 |
| 下载 | qBittorrent 静态版管理 | luci-app-qbittorrent_static | 管理 BT 下载服务 | 已选择；同名应用包待构建确认 |
| 远程接入 | NPS 客户端管理 | luci-app-nps | 管理连接到 NPS 服务端的 npc 客户端，实现内网穿透 | 已选择 |
| 系统监控 | Netdata | luci-app-netdata | 查看 CPU、内存、网络及磁盘等实时监控数据 | 已选择 |
| 系统管理 | Web 终端 | luci-app-ttyd | 通过浏览器打开路由器命令行 | 已选择 |
| 系统管理 | iStore 应用商店 | luci-app-store | 在 Web 页面浏览、安装和管理适配的软件应用 | 已选择 |
| 固件维护 | ROM 在线更新 | luci-app-romupdate | 查看本地／云端固件版本，进行手动或定时更新 | 已选择；保留 hackxiu 固件更新来源 |

“待构建确认”依据服务器上已有测试源码包索引和测试固件清单标注，不代表已确认本次 GitHub 拉取的最新源码也缺少该包。本次文档更新未增删任何插件选项。

## 已有测试固件中的上游默认应用

下面 **8 项应用**出现在已有测试固件清单中，由上游默认配置或依赖带入；当前 .diffconfig 没有逐项显式选择它们。新编译时是否继续包含，以实际构建结果为准。

| 插件 | 软件包 | 中文功能介绍 |
| --- | --- | --- |
| SSR Plus+ | luci-app-ssr-plus | 多协议代理、节点管理和分流；项目还配置了部分核心选项 |
| 动态 DNS | luci-app-ddns | 将动态公网地址更新到配置的域名服务商 |
| UPnP | luci-app-upnp | 管理局域网设备请求的自动端口映射 |
| 防火墙 | luci-app-firewall | 配置防火墙区域、访问规则及端口转发 |
| 定时重启 | luci-app-autoreboot | 设置路由器定时重启任务 |
| 软件包管理 | luci-app-package-manager | 在 LuCI 中查询、安装和卸载软件包 |
| 设备厂商识别 | luci-app-oui | 为设备／租约页面提供 MAC 地址厂商信息 |
| Vlmcsd | luci-app-vlmcsd | 提供 Vlmcsd KMS 服务的管理界面 |

## 管理界面主题

| 主题 | 软件包 | 中文介绍 | 来源 |
| --- | --- | --- | --- |
| Argon | luci-theme-argon | LuCI 管理界面主题 | 当前配置显式选择 |
| Bootstrap | luci-theme-bootstrap | LuCI 基础管理界面主题 | 已有测试固件中包含 |
| Design | luci-theme-design | 另一套 LuCI 管理界面主题 | 已有测试固件中包含 |

中文翻译包是对应应用的语言资源，不作为独立插件重复统计。

## 后台服务、代理核心与常用工具

以下组件不都拥有独立的 LuCI 菜单。代理核心按独立组件列出，供多个管理插件共用，不重复计入上面的应用数量。

| 分类 | 组件／软件包 | 中文功能介绍 |
| --- | --- | --- |
| 代理核心 | xray-core | Xray 多协议代理核心 |
| 代理核心 | sing-box | 多协议代理及规则处理核心 |
| 代理核心 | v2ray-core | V2Ray 代理核心 |
| 代理核心 | hysteria、naiveproxy | 对应协议的代理客户端／核心 |
| 代理组件 | Shadowsocks Libev、Shadowsocks Rust、ShadowsocksR Libev | 对应代理协议的客户端、服务端或转发组件；部分由 PassWall 的包含选项带入 |
| 代理组件 | simple-obfs、trojan-plus、tuic-client、xray-plugin、v2ray-plugin | 混淆、协议客户端及传输插件；由配置或对应应用的包含选项选择 |
| 分流与解析 | chinadns-ng、geoview、v2ray-geoip、v2ray-geosite | DNS 分流、地理规则数据处理及 IP／域名规则数据 |
| 转发与均衡 | haproxy、ipt2socks | 连接转发、负载均衡及透明代理辅助组件 |
| 音乐服务 | UnblockNeteaseMusic-Go | 网易云音乐解锁后台组件；未显式选择对应 LuCI 管理应用 |
| 容器运行环境 | docker、dockerd、docker-compose | Docker 命令行、容器守护进程及 Compose 编排支持 |
| 远程接入 | frpc、frps | FRP 客户端与服务端，提供反向代理及内网穿透能力 |
| 远程文件传输 | openssh-sftp-client、openssh-sftp-server | SFTP 客户端与服务端子系统支持 |
| 文件服务 | gowebdav | 独立 WebDAV 文件服务 |
| 文件服务 | vsftpd-alt | FTP 服务后台；当前未显式选择 luci-app-vsftpd 管理页 |
| 网络唤醒 | etherwake、wol | 发送网络唤醒数据包；当前未显式选择 luci-app-wol 管理页 |
| 流量统计 | nlbwmon | 按设备统计网络流量的后台；当前未显式选择 luci-app-nlbwmon 管理页 |
| 网络监控 | snmpd | 提供 SNMP 监控数据 |
| 网络诊断 | iperf3、tcping、tcpping | 测试带宽、TCP 端口连通性与延迟 |
| Web 服务 | nginx、nginx-ssl、nginx-util、nginx-ssl-util | Web／HTTPS 服务及相关配置工具；项目通过本地补丁指定 Nginx 版本 |
| VPN 组件 | openvpn-openssl、openvpn-easy-rsa、strongswan 及模块 | OpenVPN、证书管理与 IPSec 支持 |
| VPN 组件 | softethervpn5-server、softethervpn5-client、softethervpn5-bridge | SoftEther 服务端、客户端与桥接支持 |
| VPN 组件 | wireguard-tools、kmod-wireguard、luci-proto-wireguard | WireGuard 命令行、内核及网络接口协议支持 |
| 网络协议 | mwan3、proto-bonding、luci-proto-bonding、ipv6helper、6in4 | 多线路策略、接口绑定与 IPv6 隧道等支持 |
| 磁盘与分区 | cfdisk、fdisk、parted、lsblk、blkid、losetup、mount-utils | 磁盘识别、分区、块设备与挂载工具 |
| 文件系统 | e2fsprogs、resize2fs、btrfs-progs、f2fs-tools、f2fsck | ext 系列、Btrfs、F2FS 文件系统维护及容量调整 |
| 硬件检查 | smartmontools、usbutils | 磁盘健康检查与 USB 设备信息查询 |
| 终端与编辑 | bash、nano、vim-full、coreutils 相关工具 | Shell、文本编辑及常用命令 |
| 压缩归档 | tar、gzip、bzip2、xz、xz-utils、unzip | 常见压缩格式及归档文件处理；配置包含 Zstandard 相关支持 |
| 运行环境 | Ruby 及模块、taskd、script-utils、LuCI 支持库 | 为依赖这些组件的应用提供运行环境和任务支持 |

此外还选择了网络过滤、加密、隧道、文件系统等内核模块及共享库。这些属于底层依赖，不作为独立可操作插件逐个计数。PassWall 的 INCLUDE 选项是功能开关，也不作为另一个应用统计。

## 已拉取源码，但未显式选择的管理插件

| 项目 | 软件包／源码 | 当前配置说明 |
| --- | --- | --- |
| FRP 客户端管理页 | luci-app-frpc | 工作流拉取源码，但 .diffconfig 未显式选择该管理页；frpc、frps 后台已选择 |
| DDNS.to 远程访问 | luci-app-ddnsto、ddnsto | diy-part1.sh 拉取源码，但 .diffconfig 未显式选择；不能因此认定已装入固件 |

## 固件更新与编译说明

- 固件更新保留 [hackxiu/Actions-OpenWrt-x86](https://github.com/hackxiu/Actions-OpenWrt-x86) 上游来源，提供版本查看、手动及定时更新入口。
- 当前源码使用 LEDE master，内核及插件版本会随源码更新。请以对应固件实际运行信息为准，不将旧测试版本当作新构建的固定版本。
- GitHub Actions 使用 Ubuntu 24.04，缓存及磁盘分配说明见 [CACHE.md](CACHE.md)。
- 插件已安装不代表对应后台服务全部启用；请根据用途在各自页面配置。

## 致谢

感谢 P3TERX、coolsnowwolf、Openwrt-Passwall、vernesong、linkease、Blueplanet20120 及相关开源项目维护者。

## 界面示例

以下为项目原有界面示意，实际页面以当前固件为准。

![固件管理界面示例](https://user-images.githubusercontent.com/59961153/232178875-3bff84ef-2740-4607-a788-9acc5e8321e5.png)
