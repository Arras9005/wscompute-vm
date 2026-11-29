#!/bin/bash
# 在 MSYS2 的 UCRT64 环境里编 Windows 版 QEMU：只要 x86_64、WHPX、qemu-img，别的默认功能全关（没有图形、声音、USB、网络后端）。
# 用法：qemu/build-windows.sh <源码包所在目录> <输出目录>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/config"
src=$(realpath "$1") out=$(realpath -m "$2")
work=$(mktemp -d)
# roms/（固件源码）和 tests/lcitool/libvirt-ci/ 用不到，里面的符号链接在 Windows 上建不出来，不解压。
# tests/lcitool/ 本身要留着：顶层 Makefile 要 include 它的 Makefile.include（第二轮 CI）
tar -C "$work" -xf "$src/qemu-$QEMU_VERSION.tar.xz" --exclude='qemu-*/roms/*' --exclude='qemu-*/tests/lcitool/libvirt-ci/*'
cd "$work/qemu-$QEMU_VERSION"
flags=(--target-list=x86_64-softmmu --without-default-features --enable-whpx --enable-tools --disable-docs --disable-werror)
./configure "${flags[@]}"
make -j"$(nproc)" qemu-system-x86_64.exe qemu-img.exe
rm -rf "$out"
mkdir -p "$out/share"
cp build/qemu-system-x86_64.exe build/qemu-img.exe "$out/"
# 去掉调试符号（第三轮 CI：qemu-system-x86_64.exe 带着符号有 78 MB）
strip "$out/qemu-system-x86_64.exe" "$out/qemu-img.exe"
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$(cygpath -w "$here/enable-utf8.ps1")" "$(cygpath -w "$out")"
# 只带要用的固件：q35 开机的 SeaBIOS 和直接启动内核用的 linuxboot
for f in bios-256k.bin linuxboot_dma.bin kvmvapic.bin multiboot_dma.bin; do cp "pc-bios/$f" "$out/share/"; done
# 依赖的 DLL（只取 MSYS2 自己的，不带 Windows 系统的）
for exe in qemu-system-x86_64.exe qemu-img.exe; do
    ntldd -R "$out/$exe" | awk '{print $3}' | tr '\\' '/' | grep -i '/ucrt64/bin/' || true
done | sort -u | while read -r dll; do cp "$(cygpath -u "$dll")" "$out/"; done
{
    echo "qemu=$QEMU_VERSION"
    echo "source_sha256=$(cut -d' ' -f1 "$src/qemu-$QEMU_VERSION.tar.xz.sha256")"
    echo "configure=${flags[*]}"
    echo "windows_active_code_page=UTF-8"
    echo "--- msys2 packages"
    pacman -Q
} > "$out/BUILDINFO.txt"
cp COPYING "$out/COPYING.txt"
cp LICENSE "$out/LICENSE.txt" 2>/dev/null || true
(cd "$out" && ls -l && sha256sum ./*.exe ./*.dll share/* > SHA256SUMS)
