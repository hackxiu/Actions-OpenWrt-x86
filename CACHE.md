# GitHub Actions 构建缓存

本项目在 GitHub 托管的 Ubuntu 24.04 上构建。缓存仅用于减少重复下载和编译，不改变插件选择、网络默认值、镜像格式或固件更新来源。

## 使用方式

手动运行 **Build OpenWrt** 时可选择 cache_mode：

| 模式 | 跨次缓存行为 |
| --- | --- |
| normal（默认） | 恢复兼容缓存，保存本次更新 |
| refresh | 不恢复，构建后保存新缓存 |
| off | 不恢复、不保存跨次缓存；单次任务内部仍使用编译器缓存 |

repository_dispatch 默认使用 normal。不要用缓存命中状态代替编译和固件检查。

## 自适应磁盘分配

构建环境清理后，scripts/prepare-build-space.sh 根据实际可用空间分配，不假设 GitHub 机器的固定磁盘容量：

- / 与 /mnt 属于同一个文件系统时，只创建一个 PV，避免重复分配吃掉根分区预留。
- /mnt 是独立文件系统且空间足够时，才创建第二个 PV。
- 根文件系统保留 8 GiB，独立 /mnt 保留 1 GiB；每次分配额外扣除 512 MiB 余量，创建 4 GiB swap。
- 预计编译卷不足 32 GiB 时提前停止。32 GiB 是分配检查下限，不是完整固件构建的容量保证。
- 挂载后复查预留、独立文件系统及编译卷可用空间，失败时按顺序回收本脚本创建的卷、loop 设备和文件；如果卸载、停用 swap、删除卷组或分离 loop 失败，则保留仍可能在使用的后端文件，交由临时 runner 销毁回收。

环境准备显式安装 lvm2、e2fsprogs、util-linux，分配前检查所需命令。实际分配仅允许 GitHub 托管 Ubuntu 24.04，拒绝覆盖已有卷、分配文件或非空 /workdir。--plan 只显示计划，不创建卷。不会在 netweb 上执行实际磁盘分配。

## 缓存临时空间保护

actions/cache 在 RUNNER_TEMP 所在文件系统创建临时归档；TMPDIR=/workdir/tmp 不会将这些归档自动移到编译卷。

恢复前分别检查临时目录和缓存目录的可用字节与 inode，同盘时计入解压数据和临时归档的合计预算。空间不足则跳过对应缓存，正常下载或编译。

每次保存前，按文件实际逻辑大小、2% 压缩余量、每文件 4 KiB 元数据以及 1 GiB 安全余量检查 RUNNER_TEMP。下载快照过大时按可用空间重建较小快照；不足以建立 256 MiB 预算时跳过保存。编译对象和 Rust 分发包空间不足时直接跳过，不删除本次构建数据。检查失败也不会阻断正常编译。

编译对象优先于最终下载快照保存。这里的空间预算用于提前规避磁盘写满；不能保证其他进程不会在检查后消耗空间，因此缓存 Action 本身仍保留 continue-on-error。

## 三层结构

| 层 | GitHub 机器上的路径 | 策略 |
| --- | --- | --- |
| 下载 | /workdir/cache/downloads | 源码包、Rust bootstrap 下载、Go 模块下载文件、Cargo crate/index/Git 数据库；快照上限约 3 GiB |
| 编译对象 | /workdir/cache/objects | ccache 2 GiB、Go 编译缓存 1 GiB、sccache 512 MiB |
| Rust 分发包 | /workdir/cache/rust | 已成功安装、验证的分发包及 SHA256 清单；上限约 2 GiB |

以上为本地文件大小预算，不是 GitHub 压缩归档的实测大小。默认仓库缓存容量为 10GB，历史版本和其他工作流共享该额度；GitHub 可自动淘汰旧缓存。本项目不自动删除仓库中的其他缓存。

下载快照只保存下载数据，不保存 Go/Cargo 解压目录或 Cargo 凭据。Cargo Git 数据库及 registry index 按整组保留，避免容量裁剪造成半个数据库。预算不足时只缩减快照，不删除本次实际构建需要的文件。

编译对象合并保存以简化结构；相关工具链变化时整组重新建立。编译缓存由对应编译器校验输入。下载恢复后仍执行 make download，并保留源码校验。Go 使用 CONFIG_GOLANG_BUILD_CACHE_DIR，Rust 使用 CONFIG_RUST_SCCACHE_DIR，避免只设置被构建规则覆盖的环境变量。

## 执行顺序

1. 拉取源码和插件、应用项目配置与补丁。
2. 设置缓存路径，执行 make defconfig，计算兼容性指纹。
3. 检查恢复空间，恢复可容纳的缓存，将下载快照接入 dl，清零本次编译统计。
4. 下载缺失源码；首次无缓存时立即保存初始下载快照。
5. 构建 OpenWrt tools、目标工具链、Rust。
6. 验证 Rust、保存新分发包，再释放 bootstrap 中间文件。
7. 编译固件。
8. 整理编译缓存及新增下载依赖，输出报告；逐层检查空间后先保存编译对象，再保存最终下载快照。

普通编译失败后仍尝试保存下载及编译对象。强制取消、超时或机器磁盘故障时，不保证后续保存步骤能执行。

## Rust 复用与回退

Rust 指纹包含主机系统/架构、GitHub 镜像版本、主机编译器、相关目标配置、tools/toolchain/include 文件及 Rust 配方和补丁。缓存目录和缓存开关不改变 Rust 兼容性指纹。Rust 只在完整兼容性指纹匹配时恢复，不使用跨版本的宽泛回退。

命中后，补丁在 Host/Compile 中验证分发包清单与 SHA256，通过上游 Host/Install 正常安装。OpenWrt 自己生成构建标记；没有手动伪造 installed/built 状态。安装后检查 rustc/cargo、sysroot、Rust 版本，并用目标标准库编译 metadata 探针。

缓存缺失、校验失败时直接源码编译。如果已使用的 Rust 缓存造成安装或探针失败，则清理该 Rust 包并从源码重试一次；原始编译失败不会无限重试。已验证 SDK 的可选缓存写入失败不会被当成固件编译失败。

首次构建、Rust/工具链/相关参数变化、GitHub 镜像更新都可能需要重新编译 Rust。这不是缓存失效错误。

## sccache

使用官方正式版 0.20.1 的 Linux musl 二进制，并固定 SHA256。下载或校验失败时关闭可选 Rust sccache，保留正常编译；已有其他版本的 sccache 不会被误当成已验证版本。该工具只安装在构建机器，不加入目标固件。

## 日志与判断方法

构建日志 Artifact 中包含：

- runner-space.json：分配方式、实际预留及编译卷可用空间。
- cache-space-checks.jsonl：每次缓存恢复/保存的容量、inode 与跳过/缩减原因。
- cache-report.md：本次恢复键、各层大小和 Rust 是否实际复用。
- cache-plan.json：本次缓存键与指纹。
- ccache-statistics.txt / sccache-statistics.txt：恢复后清零的本次统计。
- timings.tsv：各阶段退出码和耗时。
- rust-cache.json：分发包版本与哈希。
- source-revisions.txt / config.buildinfo：源码提交及实际配置。
- 各阶段详细编译日志；发生 Rust 回退时保留 retry/clean 日志。

缓存键末尾包含运行编号，恢复通常走兼容前缀，因此 cache-hit=false 不等于没有恢复。看恢复出的键、编译统计和阶段耗时。首次缓存构建与下一次相同源码/配置构建才能形成有效速度对照。

## 维护入口

- .github/workflows/build-openwrt.yml：明确列出恢复/保存时点及失败条件。
- scripts/ci-cache.py：路径、指纹、快照、容量、统计、Rust 复用。
- scripts/ci-build.sh：make 退出码、日志、Rust 验证与单次回退。
- patches/rust-dist-cache.patch：接入 Rust 原有构建/安装流程。
- scripts/clean-rust-bootstrap.sh：验证 SDK 后清理，可重复执行。
- scripts/prepare-build-space.sh：自适应卷分配、失败回收和分配后验证。
- scripts/prepare-github-runner.sh：构建环境及可选 sccache 安装。

旧 scripts/ci-cache-keys.sh 已被统一入口替代，应从 GitHub 删除。

.config、.diffconfig_istore、init_build_environment.sh、scripts/init-settings.sh 为现有历史配置/脚本，当前主构建工作流不调用；保留作为独立配置及参考。固件内更新脚本虽然存在重复片段，本次不重构其运行逻辑。
