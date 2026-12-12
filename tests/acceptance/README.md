# QEMU 验收

工作流入口为 `.github/workflows/acceptance.yml`。手动触发和 `workflow_call` 共用下列参数。

| 参数 | 默认值 | 行为 |
| --- | --- | --- |
| source | build | 用仓库 Makefile 构建，或选择 release 下载已发布的 DEB 并核对 SHA256SUMS |
| release_tag | 空 | release 模式下在分发前解析一次最新正式版 |
| distribution | all | 可单选 bookworm、trixie、jammy、noble、resolute 进行诊断 |
| architecture | all | 可单选 amd64 或 arm64，与 distribution 组合筛选 |
| debug | false | 提高 OpenConnect 日志级别，上传时仍只保留指定事件 |

每个目标有单独的 30 分钟制品 Job。虚拟机 Job 使用全新 Runner，先检查 KVM，不可用时用 TCG。执行预算分别为 45 和 120 分钟，另留准备环境及收集证据的时间。虚拟机阶段记录的 INFRA_ERROR 会在新 Runner 重试一次。构建、平台调度或工件传输失败可能没有状态文件，这时汇总会拒绝通过，无法保证自动重试。仅选择部分目标时，成功结果为 DIAGNOSTIC ONLY。

## 环境和网络

默认并行上限为 10。amd64 使用 ubuntu-24.04 和 QEMU x86_64，arm64 使用 ubuntu-24.04-arm 和 QEMU AArch64 的 virt 机型及 AAVMF 固件。ARM64 在 TCG 下使用 `max,pauth=off,sve=off`，避免模拟可选指令拖慢启动，KVM 使用宿主 CPU。两个架构共用所有功能检查，镜像、制品、重试记录和报告按发行版与架构隔离。

`images` 每行依次为代号、架构、包版本后缀、SHA256 和官方版本化 URL。更新 Ubuntu 镜像时核对官方 SHA256SUMS。Debian 先核对该目录 SHA512SUMS 再计算 SHA256。缓存只保存基础镜像，每次启动前复核，修改只写入临时 Overlay。

`vm.sh` 仅用于一次性 Linux Runner，会创建固定名称的桥、TAP 和命名空间。SSH 仅绑定回环地址。管理网使用 QEMU 用户网络，业务网单独使用两个二层桥。客户端 c1 至 c3 位于 192.0.2.0/24，没有默认路由。目标 198.51.100.2 仅通过 Guest 转发可达。目标端检查 HTTP 来源为 Guest 的 198.51.100.1。临时密钥、口令、原始客户端日志和磁盘随环境销毁。

## 验收与证据

| 编号 | 顺序 |
| --- | --- |
| ENV-01…04 | 发行版、架构、cloud-init、启动参数基线 |
| PKG-01…08 | 制品、安装、依赖、版本、文件、权限、原始配置、重复安装 |
| SVC-01…05 | 单元、启动、停止、重启、配置幂等性 |
| AUTH-01…03 | TLS 信任、正确口令、错误口令 |
| VPN-01…10 | TCP、DTLS、IPv4、DNS、路由、ICMP、HTTP、NAT、隔离、重连 |
| MULTI-01…03 | 三用户同时在线、地址唯一、独立断开 |
| BOOT-01…03 | boot ID 改变、自启动、隧道恢复 |
| CLEAN-01…04 | remove、purge、残留、重装后通信 |

原始 DEB 按打包规则默认不启用、不启动。检查后才设置临时认证和网络并启用服务。测试不会关闭系统安全机制。只测 IPv4，不做升级或性能验收。DTLS 同时要求握手日志和实际大包通过 UDP 443。

按阶段记录通过的用例。阶段失败时 JUnit 记录阶段错误，尚未确认的用例标为跳过。检查 Actions Summary 和保留 30 天的 acceptance-summary，包括各系统和汇总 JSON、JUnit XML、环境、制品和筛选后的日志。只有五个发行版的两种架构均提供独立证据、Guest 与 DEB 架构符合目标且 400 项全部通过才报告 PASS。

在仓库根目录可运行以下离线检查。

```bash
python3 -B -m unittest discover tests/acceptance
shellcheck -x tests/acceptance/*.sh
actionlint .github/workflows/acceptance*.yml
```
