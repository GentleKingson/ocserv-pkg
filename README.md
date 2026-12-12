# ocserv-pkg

为 Debian 12、13 和 Ubuntu 22.04、24.04、26.04 构建 amd64、arm64 安装包。
打包规则基于 [Debian ocserv 1.6.0-4](https://deb.debian.org/debian/pool/main/o/ocserv/)，
系统用户创建沿用 1.3.0-2 的 adduser 方式。Debian 12 和 Ubuntu 22.04 使用系统 GnuTLS，关闭 OIDC。其他目标启用 OIDC。

## 安装与升级

首个正式 Release 发布后，在运行 systemd 的目标主机上执行以下命令。Ubuntu 需要启用 universe。

```bash
curl -fsSLO https://raw.githubusercontent.com/GentleKingson/ocserv-pkg/main/install.sh
sudo bash install.sh
```

指定标签可用 `sudo bash install.sh --version 1.6.0`。脚本校验同一 Release 提供的 SHA256 和包信息，保留已有配置，跳过同版及降级。每次执行均启用开机自启，当前服务不会由脚本主动启动或重启。

首次使用前请检查 `/etc/ocserv/ocserv.conf`，将默认测试证书替换为自己的证书，并按实际网络调整地址池、DNS 和路由。脚本不会创建账户或修改转发、防火墙及 NAT。默认使用本地密码认证，创建账户并检查配置后可手动启动。

```bash
sudo ocpasswd -c /etc/ocserv/passwd 用户名
sudo ocserv --test-config --config /etc/ocserv/ocserv.conf
sudo systemctl start ocserv.service
```

已运行的服务请择时执行 `sudo systemctl restart ocserv.service` 以加载新版。卸载使用 `sudo apt remove ocserv`。

## 构建与验证

本地需要 Make、Docker 和 BuildKit。默认使用本机 Debian 架构。跨架构运行需要预先配置模拟器，GitHub Actions 使用原生 Runner。

```bash
make build test DIST=bookworm ARCH=amd64
make build test DIST=noble ARCH=arm64
make all
```

DIST 支持 bookworm、trixie、jammy、noble 和 resolute。产物位于 `dist/<发行版代号>-<架构>/`。测试在干净容器中验证首次安装、编译功能、配置检查和从发行版自带包升级。容器测试不启动 systemd。

## 更新与发布

在 GitHub 仓库的 Settings → Actions → General 中允许 GitHub Actions 创建 PR。每天 UTC 02:00 检查上游稳定版，也可手动运行 Check upstream。自动 PR 通过显式调度 Build ocserv 验证十个目标。若调度失败，可在 Actions 中选择对应升级分支手动运行。

本地更新需要 devscripts、GnuPG 和 curl。运行 `make check-update` 检查版本，`make update` 更新到最新稳定版，或 `make update VERSION=1.6.1` 指定新版。签名校验使用 Debian 收录的上游公钥，指纹为 `1F42418905D8206AA754CCDC29EE58B996865171`。更新会重写 VERSION 并将打包修订号重置为 1。仅修改打包规则时手动递增 PKG_REVISION。

每个上游版本首次发布直接使用版本号作为标签，例如 `1.6.0`。打包修订从 `1.6.0-2` 依次递增，保留旧标签。

审核上游变更和 CI 结果，合并后在要发布的 main 提交上执行以下命令。标签对应的十个目标重新验证通过后，工作流发布安装包和 SHA256SUMS。

```bash
source VERSION
tag=$OCSERV_VERSION
if (( PKG_REVISION > 1 )); then tag+="-$PKG_REVISION"; fi
git tag "$tag"
git push origin "$tag"
```

## 完整虚拟机验收

在 Actions 中选择 **VM acceptance → Run workflow**。默认从当前提交独立构建五个发行版的 amd64 和 arm64 软件包（共十份），并行执行 [QEMU 验收](tests/acceptance/README.md)。新验收会取消同组旧运行，包括单系统诊断。现有构建和发布流程保持独立。
