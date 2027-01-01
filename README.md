# ocserv-pkg

本项目为 Debian、Ubuntu 和 Enterprise Linux（EL）提供 [OpenConnect VPN Server（ocserv）](https://www.infradead.org/ocserv/) 的第三方 `.deb` 和 `.rpm` 软件包。包名为 `ocserv`，支持 `amd64`（RPM `x86_64`）和 `arm64`（RPM `aarch64`）。

## 支持的系统

| 发行版 | 代号 | OpenID Connect（OIDC）认证 |
| --- | --- | --- |
| Debian 12 | bookworm | 不支持 |
| Debian 13 | trixie | 支持 |
| Ubuntu 22.04 | jammy | 不支持 |
| Ubuntu 24.04 | noble | 支持 |
| Ubuntu 26.04 | resolute | 支持 |
| Rocky Linux、AlmaLinux 9 | el9 | 支持 |
| Rocky Linux、AlmaLinux 10 | el10 | 支持 |

EL 包按大版本构建，请使用已更新的系统和匹配的 EPEL 软件源。两版都需要 GnuTLS 3.8.2 或更高版本，EL9 还需要 `libtalloc` 2.4.4-2 或更高版本，DNF 会从 BaseOS 自动升级。RHEL 9/10 需自行启用订阅软件源和 EPEL，未纳入自动验收。不要混用不同大版本的 RPM。

## 安装

[GitHub Releases](https://github.com/GentleKingson/ocserv-pkg/releases) 提供各发行版和架构的安装包及校验清单 `SHA256SUMS`。

目标主机须运行 systemd 并已安装 `curl`。Ubuntu 还需启用 `universe` 软件源。

Rocky Linux 和 AlmaLinux 使用系统自带的 DNF 和 `python3-rpm`。如果尚未安装 `epel-release`，脚本会通过 DNF 安装它，以便获取 `radcli` 和 `liboath`。安装不需要开启 CRB。若已安装 EPEL 版 `ocserv`，请先阅读下方迁移说明。

下载[安装脚本](install.sh)并安装最新正式版：

```bash
curl -fsSLO https://raw.githubusercontent.com/GentleKingson/ocserv-pkg/main/install.sh
sudo bash install.sh
```

脚本根据系统版本和架构选择安装包，使用同一版本的 `SHA256SUMS` 校验文件，再核对包名、版本和架构，最后通过 APT 或 DNF 安装。手动安装 RPM 时先启用 EPEL，核对校验清单后用 `sudo dnf install ./文件名.rpm` 安装。项目未提供独立的 DNF 仓库或 RPM 签名。

直接安装 `.deb` 或 `.rpm` 时，服务默认不启动，也不启用开机自启。安装脚本每次成功执行都会启用 `ocserv.service` 开机自启，但不会立即启动或重启服务。

## 首次配置与启动

首次启动或重启主机前，编辑 `/etc/ocserv/ocserv.conf`：

- 将 `server-cert` 和 `server-key` 指向服务器证书和私钥。默认配置使用测试证书，请一并检查 `ca-cert`。
- 按实际网络设置客户端地址池、DNS 和路由，避免地址池与现有网段冲突。

RPM 在 `/etc/pki/ocserv/public/server.crt` 和 `/etc/pki/ocserv/private/server.key` 均不存在时才生成本机测试证书和私钥。已有文件不会被覆盖。如果缺少其中一项，请补齐配对文件或修改配置。不要将测试证书用于生产。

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

安装或升级时可用 `--version` 指定 GitHub Release 标签，例如：

```bash
sudo bash install.sh --version 1.6.1-3
```

正在运行的服务需重启才能加载新版。重启会中断现有 VPN 连接，请在维护窗口执行：

```bash
sudo ocserv --test-config --config /etc/ocserv/ocserv.conf &&
    sudo systemctl restart ocserv.service
```

### 从 EPEL 迁移

EPEL 旧包在升级时会要求 systemd 重启服务。为避免意外断线，服务运行时安装脚本和 RPM 会拒绝从现有 EPEL 包迁移。请在维护窗口备份配置、账户和证书，执行 `sudo systemctl stop ocserv.service` 后再安装。核对认证方式、地址池和证书，配置检查通过后再启动。

RPM 保留本地改过的配置，新的默认配置可能另存为 `.rpmnew`。原样未修改的 EPEL 配置可能被替换，项目默认认证方式为本地密码而非 PAM。系统更新可能选中版本更高的 EPEL 同名包，本项目不会锁定软件包版本。

## 卸载

Debian / Ubuntu 移除软件包并保留配置文件：

```bash
sudo apt remove ocserv
```

EL 执行 `sudo dnf remove ocserv`。RPM 将本地改过的配置保存为 `.rpmsave`，删除未修改的随包配置，保留本地密码文件、证书和私钥。重装后请按需恢复配置。

## 相关文档

- [构建、维护与发布](MAINTAINING.md)
- [系统验收](tests/acceptance/README.md)

## 许可证

本仓库的许可证见 [Apache License 2.0](LICENSE)。ocserv 及随包分发文件的版权和许可条款见 [debian/copyright](debian/copyright)。
