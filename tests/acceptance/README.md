# 系统验收

[VM acceptance](../../.github/workflows/acceptance.yml) 在独立的 QEMU 虚拟机中验证 `.deb` 安装、systemd 服务和 IPv4 VPN 通信。验收直接安装软件包，不执行 `install.sh`，不覆盖性能测试。升级测试见[构建与容器测试](../../MAINTAINING.md#构建与容器测试)。

## 运行方式

在 GitHub Actions 中选择 **VM acceptance → Run workflow**。默认从所选提交构建并验收[全部目标](../../README.md#支持的系统)。新运行会取消同组正在执行的验收，包括单目标诊断。

手动运行和 `workflow_call` 使用相同参数。

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `source` | `build` | `build` 执行 `make build`，`release` 下载已发布的软件包并按 `SHA256SUMS` 校验 |
| `release_tag` | 空 | 仅用于 `release`。留空时在任务分发前统一解析最新正式版标签 |
| `distribution` | `all` | 全部发行版或单个发行版代号 |
| `architecture` | `all` | 全部架构、`amd64` 或 `arm64` |
| `debug` | `false` | 提高 OpenConnect 日志级别，上传时仍仅保留筛选后的事件 |

## 验收范围

每个目标执行 40 项检查。首次安装后先确认服务处于 `disabled` 和 `inactive` 状态，再配置临时证书、账户和网络并启用服务。

| 用例 | 检查内容 |
| --- | --- |
| `ENV-01` 至 `04` | 发行版、架构、cloud-init、内核启动参数 |
| `PKG-01` 至 `08` | 包元数据、安装、依赖、文件权限、默认配置、重复安装 |
| `SVC-01` 至 `05` | systemd 单元、启动、停止、重启、重复配置 |
| `AUTH-01` 至 `03` | TLS 证书信任、正确和错误口令 |
| `VPN-01` 至 `10` | TCP、DTLS、IPv4 地址、DNS、路由、ICMP、HTTP、NAT、隔离与重连 |
| `MULTI-01` 至 `03` | 三个账户同时在线、地址唯一、独立断开 |
| `BOOT-01` 至 `03` | 启动标识变化、服务开机自启、重新连接 |
| `CLEAN-01` 至 `04` | 卸载、清除配置、残留检查、重装后通信 |

客户端没有默认路由，只能通过 VPN 访问 `198.51.100.2`。目标端核对 HTTP 请求的源地址为虚拟机的 `198.51.100.1`。DTLS 检查同时要求握手成功日志和发往 UDP 443 的大于 850 字节的数据包。

## 结果与排查

在 Actions 运行摘要中查看[汇总结果](report.py)。下载保留 30 天的 `acceptance-summary`，查看 `summary.json`、`junit.xml`、各目标报告及日志。

| 结果 | 判定条件 |
| --- | --- |
| `PASS` | 十个目标全部成功，400 项检查按序通过，发行版、虚拟机架构、软件包架构和加速模式记录均符合要求 |
| `DIAGNOSTIC ONLY` | 仅选择部分目标，所选目标全部成功 |
| `FAILED` | 运行任务失败，或任一目标未通过、证据缺失或不一致 |

按目标和尝试次数查找 `evidence-<发行版代号>-<架构>-<次数>`，先查看 `status` 和 `phase`。JUnit 将功能失败（`FAIL`）记为失败，将基础设施错误（`INFRA_ERROR`）记为错误，未确认的用例标记为跳过。

仅当首次虚拟机任务输出 `INFRA_ERROR` 时，[工作流](../../.github/workflows/acceptance-system.yml)才在新运行器上重试一次，并以第二次结果为准。构建、调度或文件传输失败可能没有状态输出。

## 运行环境

[虚拟机任务](../../.github/workflows/acceptance-vm.yml)优先使用 KVM，执行时限为 45 分钟。KVM 不可用时使用 TCG，时限为 120 分钟。`arm64` 在 TCG 下使用 `max,pauth=off,sve=off`。[vm.sh](vm.sh) 会创建固定名称的网桥、TAP 设备和网络命名空间，仅适用于一次性 Linux 运行器。

[镜像清单](images)每行依次为发行版代号、架构、包版本后缀、SHA-256 摘要和官方镜像 URL。更新 Ubuntu 镜像时核对官方 `SHA256SUMS`。更新 Debian 镜像时先核对官方 `SHA512SUMS`，再计算 SHA-256。每次启动前校验基础镜像，所有写入均落在临时磁盘层。

在仓库根目录执行离线检查：

```bash
python3 -B -m unittest discover tests/acceptance
shellcheck -x tests/acceptance/*.sh
actionlint .github/workflows/acceptance*.yml
```
