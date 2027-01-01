# 构建、维护与发布

以下命令在仓库根目录使用 Bash 执行。支持的发行版、架构及 OIDC 支持情况见 [README](README.md#支持的系统)。

## 构建与容器测试

本地需要 Make、Docker 和 BuildKit。跨架构构建需配置模拟器。

```bash
make build test DIST=bookworm ARCH=amd64
make build test lint unit-test DIST=trixie ARCH=amd64
make build test lint unit-test DIST=el9 ARCH=amd64
make build test DIST=el10 ARCH=arm64
```

`DIST` 默认为 `bookworm`，`ARCH` 默认为本机架构（`amd64` 或 `arm64`）。构建产物位于 `dist/<发行版代号>-<架构>/`。运行 `make all` 可依次构建并测试全部目标。

[构建脚本](scripts/build.sh)按 [VERSION](VERSION) 中的 `SHA256` 校验上游源码包，固定 `SOURCE_DATE_EPOCH`（`Makefile` 默认取当前提交时间，未传入时回退为源码包最新文件时间）生成 Debian 变更日志并构建二进制包。[容器测试](scripts/test.sh)检查首次安装、包前置依赖、随包文档与手册页、编译功能、默认配置，以及从发行版自带包升级后能否保留本地配置。容器内不启动 systemd。`make lint` 在目标镜像中运行 `lintian --fail-on warning`，`make unit-test` 通过[上游单元测试脚本](scripts/unit-test.sh)编译并运行上游无需特权的 C 单元测试。

EL 9、10 共用 [RPM SPEC](rpm/ocserv.spec)。[构建镜像](Dockerfile.rpm)使用对应版本的 Rocky Linux，启用 EPEL 和 CRB，通过 `dnf builddep` 安装 SPEC 声明的构建依赖。`rpmbuild` 从 `VERSION` 取得版本、修订号，配置来自 `debian/ocserv.conf`，安装时使用 EL 证书路径和独立的 PAM 配置。`%check` 检查必选功能宏，`make lint` 对 RPM 执行 `rpmlint`。[RPM 容器测试](scripts/test-rpm.sh)不启用 CRB，检查包元数据、动态库、配置、证书、重装、卸载和从 EPEL 迁移。

[Build ocserv](.github/workflows/build.yml) 在拉取请求、推送到 `main`、推送以数字开头的标签或手动触发时，使用原生架构运行器并行执行 14 组构建和容器测试，在 `trixie`、`el9`、`el10` 的 `amd64` 上运行静态检查和上游 C 单元测试。[系统验收](tests/acceptance/README.md)独立运行，Rocky Linux 和 AlmaLinux 分别验收相同大版本的 RPM。

## 更新版本

本地更新需要 `devscripts`、GnuPG 和 `curl`。按需选择以下命令。

| 命令 | 用途 |
| --- | --- |
| `make check-update` | 按 [debian/watch](debian/watch) 查询上游稳定版 |
| `make update` | 更新到最新稳定版 |
| `make update VERSION=1.6.1` | 指定高于当前版本的稳定版，示例为 `1.6.1` |

[更新脚本](scripts/update.sh)使用[上游公钥](debian/upstream/signing-key.asc)验证源码包签名，计算 SHA-256，写入新的 `OCSERV_VERSION` 和 `SHA256`，并将 `PKG_REVISION` 重置为 `1`。仅修改打包规则时，手动递增 `PKG_REVISION`。

[Check upstream](.github/workflows/update.yml) 每天 UTC 02:00 在 `main` 上运行，也可手动触发。仓库需允许 GitHub Actions 创建拉取请求。检测到新版本后，工作流创建升级拉取请求并调度 Build ocserv。若调度失败，在 Actions 中选定对应的升级分支手动运行 Build ocserv。

## 发布 GitHub Release

审核上游变更和构建结果，合并后在 `main` 上选定待发布的提交。首次打包以版本号为标签（如 `1.6.0`），后续修订追加修订号（如 `1.6.0-2`）。保留已发布的标签。

```bash
source VERSION
tag=$OCSERV_VERSION
if (( PKG_REVISION > 1 )); then tag+="-$PKG_REVISION"; fi
git tag "$tag" && git push origin "refs/tags/$tag"
```

推送标签后，Build ocserv 重新构建并测试全部目标。发布任务核对标签与 `VERSION` 是否一致，并确认该提交已包含在 `origin/main` 中。

发布时仅将 DEB 文件名中的 `~` 替换为 `.`。例如，`ocserv_1.6.0-2.deb12_amd64.deb` 的包内版本仍为 `1.6.0-2~deb12`。RPM 保持原名，例如 `ocserv-1.6.1-3.el10.aarch64.rpm`。工作流按当前版本逐一核对 10 个 DEB 和 4 个 RPM 的文件名，生成统一的 `SHA256SUMS`，将软件包和校验清单上传至草稿后正式发布。
