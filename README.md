# wscompute-vm

本地算力站「③ 原生运行」用的 Linux 虚拟机的**构建脚本**，以及由 GitHub Actions 构建出来的**发布文件**（Releases）。

本地算力站让隔离区里的智能体把重活交给用户自己的电脑。③ 原生运行（装依赖、编译、跑测试、起网页服务）不直接在 Windows / macOS 上跑，而是放进算力站自带的一台小 Linux 虚拟机：虚拟机**没有网卡、没有共享文件夹、没有显卡**，程序读不到用户电脑的信息；联网只经隔离区。虚拟机**只是运行环境**，智能体本身不在里面运行。

## 这里有什么

| 目录 | 内容 |
|---|---|
| `image/` | 虚拟机的系统盘（只读 squashfs）、内核、initrd 的构建脚本：Debian 13 最小系统，固定日期的快照源；initrd 的开机脚本；开机核对脚本 |
| `desktop/` | 可选的桌面层（单独的只读根目录）：Xfce 的窗口管理器、面板、桌面、文件管理器、终端，Chromium 和拼音输入法；开机核对会截空桌面、右键菜单和打开网页后的画面 |
| `desktop/` | 可按需安装的桌面层。Xvnc、Xfce、Debian Chromium 与 fcitx5 在独立账号下渲染客机网页。开机检查从真实 Chromium 网页核对字体、代理和虚拟设备参数 |
| `qemu/` | Windows 版精简 QEMU 的构建脚本：只要 x86_64、WHPX（Windows 虚拟机监控程序平台）、qemu-img，关掉图形、声音、USB、网络后端 |
| `vfkit/` | Intel 和苹果芯片 Mac 共用的 vfkit（Red Hat 官方发布，Apache-2.0）：核对固定哈希后原样打包，不改程序、保留官方签名 |
| `mac-tools/` | 苹果芯片 Mac 的固定任务工具：MuPDF 1.28.5（mutool）、Whisper.cpp 1.8.2（whisper-cli）用 Zig 0.14.1 从官方源码交叉编译；在苹果芯片 macOS 上实测（连同算力站用的 FFmpeg 9.1 arm64） |
| `inputs/` | 构建时带进系统盘的程序（vm-agent），按 `SHA256SUMS` 核对 |
| `ci/` | 自动任务用的小脚本（日志推到 `ci-results` 分支） |
| `LICENSES/` | 发布文件里各部分的许可证说明 |

这里**没有**算力站、网关、vm-agent 的源码，也没有任何服务器地址、主机名或钥匙。

## 发布

- 打标签触发：`mac-tools-v<年月日>.<序号>`（苹果芯片的 MuPDF、Whisper，和开发机构建逐字节一样、在苹果芯片 macOS 上实测后发布）、`linux-v<年月日>.<序号>`（系统盘）、`desktop-v<年月日>.<序号>`（桌面层）、`qemu-v<QEMU 版本>-<序号>`（QEMU）、`vfkit-v<vfkit 版本>-<序号>`（Mac 的 vfkit，打两次逐字节一样、在 Intel macOS 上核对签名和虚拟化权限后发布）。
- 桌面层打标签 `desktop-v<快照日期>.<序号>` 发布，同样两次构建逐字节一样、开机核对通过才发布。
- 系统盘在两台测试机上各构建一次，**逐字节一样**才发布；发布前用 QEMU 开机核对八次，包括断电恢复、系统盘升级、换回旧版和明确选择后的系统层重置，核对工作盘上的项目和工具仍在。
- QEMU 的源码包核对官方签名（指纹写在 `qemu/config`），和编好的程序放在同一个 Release 里。
- 每个 Release 带 `SHA256SUMS`。**本地算力站只认它自己代码里写死的哈希**，这里的 `SHA256SUMS` 只作参考：仓库公开，算力站不信任它。

## 在 Windows 上测试发布版本

`windows-release-test` 在标准 Windows 测试机上下载指定版本的 QEMU 和系统镜像，核对两个 ZIP 的 SHA-256，以临时普通账号连续开机两次，使用镜像自带的开机核对模式检查工作盘、网卡和隔离设置。结果在 `ci-results` 分支的 `windows-release-test/LATEST` 指向的目录。每次记录实际使用 WHPX 或 TCG。

## 苹果芯片系统盘和桌面

苹果芯片用的两个发布文件均以 `-arm64.zip` 结尾。系统包里有 Debian ARM64 内核、启动盘和只读系统盘，桌面包单独下载。算力站使用通用版 vfkit。电脑已有的文件存放在独立的工作盘上。

维护者推送 `apple-vm-v<年月日>.<序号>` 标签会启动 `.github/workflows/apple-vm.yml`。选一个系统盘和桌面都未占用的版本号。两份系统盘、两份桌面分别在独立 ARM 构建机生成。逐字节核对一致后，用 QEMU 启动 ARM 客机，核对工作盘恢复、桌面右键菜单、中文页面和浏览器沙箱。通过后分别发布 `linux-v<年月日>.<序号>` 和 `desktop-v<年月日>.<序号>`。客户 Mac 的首次开机还需验证苹果虚拟化框架、vfkit 和客机之间的连接。

## 自己构建

系统盘（要 Docker，以能用 `--privileged` 的账号）：

```bash
. image/config
docker run --rm --privileged -v "$PWD:/src" -w /src "$BUILDER_IMAGE" bash image/ci-build.sh amd64 out
bash image/smoke.sh out logs        # 要 qemu-system-x86_64、qemu-img
```

QEMU 使用 MSYS2 的 UCRT64、PowerShell 7 和 Windows SDK 的 x64 `mt.exe` 构建，步骤见 `.github/workflows/qemu.yml`。两个程序的清单均启用 UTF-8。发布前在含中文的目录里用普通 Windows 账号连续启动两次虚拟机，并核对工作盘。Release 附官方源码和对应的构建脚本。

## 许可证

构建脚本：MIT（见 `LICENSES/README.md`）。发布文件里的各部分按各自的许可证，见 `LICENSES/README.md`。
