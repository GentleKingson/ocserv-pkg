# ocserv-pkg

本项目为 Debian 和 Ubuntu 提供 [OpenConnect VPN Server（ocserv）](https://www.infradead.org/ocserv/) 的第三方 `.deb` 软件包。软件包名为 `ocserv`，支持 `amd64` 和 `arm64` 两种架构。

## 支持的系统

| 发行版 | 代号 | OpenID Connect（OIDC）认证 |
| --- | --- | --- |
| Debian 12 | bookworm | 不支持 |
| Debian 13 | trixie | 支持 |
| Ubuntu 22.04 | jammy | 不支持 |
| Ubuntu 24.04 | noble | 支持 |
| Ubuntu 26.04 | resolute | 支持 |

## 安装

[GitHub Releases](https://github.com/GentleKingson/ocserv-pkg/releases) 提供各发行版和架构的安装包及校验清单 `SHA256SUMS`。安装脚本需要已发布的正式版本。

目标主机须运行 systemd 并已安装 `curl`。Ubuntu 还需启用 `universe` 软件源。

下载[安装脚本](install.sh)并安装最新正式版：

```bash
curl -fsSLO https://raw.githubusercontent.com/GentleKingson/ocserv-pkg/main/install.sh
sudo bash install.sh
```

脚本根据系统版本和架构选择安装包，使用同一版本的 `SHA256SUMS` 校验文件，再核对包名、版本和架构，最后通过 APT 安装。

每次成功执行脚本都会启用 `ocserv.service` 开机自启。脚本不会立即启动或重启服务。

## 首次配置与启动

首次启动或重启主机前，编辑 `/etc/ocserv/ocserv.conf`：

- 将 `server-cert` 和 `server-key` 指向服务器证书和私钥。默认配置使用测试证书，请一并检查 `ca-cert`。
- 按实际网络设置客户端地址池、DNS 和路由，避免地址池与现有网段冲突。

默认监听 TCP 和 UDP 的 443 端口。按部署需求在主机上配置防火墙、IP 转发和 NAT，安装脚本不会修改这些设置。

默认使用本地密码认证。以下命令创建示例 VPN 账户 `alice`，并提示输入密码：

```bash
sudo ocpasswd -c /etc/ocserv/passwd alice
```

配置检查通过后启动服务，并查看运行状态：

```bash
sudo ocserv --test-config --config /etc/ocserv/ocserv.conf &&
    sudo systemctl start ocserv.service
sudo systemctl status ocserv.service --no-pager
```

## 升级

重新运行 `sudo bash install.sh` 可升级到最新正式版。脚本保留本地修改过的配置文件。已安装版本与目标版本相同或更高时，脚本跳过安装。

也可通过 `--version` 指定发布标签。首次打包使用上游版本号（如 `1.6.0`），后续修订追加打包修订号（如 `1.6.0-2`）：

```bash
sudo bash install.sh --version 1.6.0-2
```

正在运行的服务需重启才能加载新版。重启会中断现有 VPN 连接，请在维护窗口执行：

```bash
sudo ocserv --test-config --config /etc/ocserv/ocserv.conf &&
    sudo systemctl restart ocserv.service
```

## 卸载

移除软件包并保留配置文件：

```bash
sudo apt remove ocserv
```

## 从源码构建

本地构建需要 Make、Docker 和 BuildKit。以 Debian 12 的 `amd64` 软件包为例：

```bash
make build test DIST=bookworm ARCH=amd64
```

`DIST` 使用上表中的发行版代号，`ARCH` 默认为本机架构。跨架构构建需预先配置模拟器。构建产物位于 `dist/<发行版代号>-<架构>/`。

容器测试覆盖首次安装、编译功能、配置检查和从发行版自带包升级。完整系统测试见 [QEMU 验收说明](tests/acceptance/README.md)。

## 许可证

本仓库的许可证见 [Apache License 2.0](LICENSE)。ocserv 及随包分发文件的版权和许可条款见 [debian/copyright](debian/copyright)。
