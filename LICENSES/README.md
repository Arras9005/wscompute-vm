# 许可证

## 本仓库的构建脚本

MIT License

Copyright (c) 2026 Arras9005

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## 发布文件里的各部分

| 部分 | 许可证 | 源码 |
|---|---|---|
| Debian 的软件包（系统盘里） | 各包自己的许可证，见系统盘里的 `/usr/share/doc/<包>/copyright` | `snapshot.debian.org`，日期见发布文件里的 `BUILDINFO.txt` |
| 字体（Noto Sans/Serif CJK、Liberation、DejaVu，系统盘里） | SIL OFL 1.1（Noto CJK、Liberation）、Bitstream Vera 许可（DejaVu），全文见系统盘里各包的 `copyright` | 同上（`fonts-noto-cjk`、`fonts-liberation`、`fonts-dejavu` 源码包） |
| 桌面层（`desktop-v*` 发布的 `desktop.img`：Xvnc、Xfce 的窗口管理器和面板、Chromium、fcitx5、字体） | 各包自己的许可证（Chromium 主要是 BSD-3-Clause，TigerVNC 是 GPL-2.0），见桌面层里的 `/usr/share/doc/<包>/copyright` | `snapshot.debian.org`，日期见发布文件里的 `BUILDINFO.txt` |
| Linux 内核（`vmlinuz`、系统盘里的模块） | GPL-2.0 | 同上（`linux` 源码包，版本见 `BUILDINFO.txt`） |
| busybox（initrd 里） | GPL-2.0 | 同上（`busybox` 源码包） |
| QEMU（`qemu-v*` 发布） | GPL-2.0（部分文件 LGPL、BSD 等，见里面的 `COPYING.txt`） | 同一个 Release 里的 `qemu-<版本>.tar.xz`（官方源码，附官方签名） |
| QEMU 带的 DLL（glib、pixman 等，来自 MSYS2） | 各自的许可证（多为 LGPL） | MSYS2 的源码包，版本见 `BUILDINFO.txt` |
| vfkit（`vfkit-v*` 发布，Intel Mac 用） | Apache-2.0，全文见 ZIP 里的 `LICENSE.txt` | `https://github.com/crc-org/vfkit`，版本见 `BUILDINFO.txt` |
| vm-agent | 本地算力站的一部分，作者保留权利 | 不公开 |
