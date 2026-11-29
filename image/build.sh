#!/bin/bash
# 构建虚拟机的系统盘 system.img（只读 squashfs）、内核 vmlinuz、initrd.img（envBuilder 设计 30 十七·1、十七·4）。
# 在 Debian 上以 root 运行（CI 里在 image/ci-build.sh 的容器里）。用法：image/build.sh amd64 <输出目录>
# 第一版只做 amd64；arm64（苹果芯片）等 Mac 那一步：那里要不压缩的内核。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/config"
arch=${1:?架构}
out=$(realpath -m "${2:?输出目录}")
[ "$arch" = amd64 ] || { echo "这一版只做 amd64" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "要以 root 运行" >&2; exit 2; }
SOURCE_DATE_EPOCH=$(date -u -d "${SNAPSHOT:0:4}-${SNAPSHOT:4:2}-${SNAPSHOT:6:2}" +%s)
export SOURCE_DATE_EPOCH SNAPSHOT ARCH=$arch KARCH=$arch OUT=$out HERE=$here
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out"
mkdir -p "$out"

mirror="http://snapshot.debian.org/archive/debian/$SNAPSHOT"
security="http://snapshot.debian.org/archive/debian-security/$SNAPSHOT"
pkgs=$(grep -vE '^[[:space:]]*(#|$)' "$here/packages.txt" | paste -sd, -)

# 不要 man、info、文档（许可证文件 copyright 保留）；程序提示的翻译只留中文（虚拟机里默认英文，66 MB 里绝大多数是别的语言）
mmdebstrap --variant=minbase --architectures="$arch" --mode=root \
    --aptopt='Acquire::Check-Valid-Until "false"' --aptopt='Acquire::Retries "5"' \
    --dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/info/*' \
    --dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
    --dpkgopt='path-exclude=/usr/share/locale/*' --dpkgopt='path-include=/usr/share/locale/locale.alias' \
    --dpkgopt='path-include=/usr/share/locale/zh_CN/*' \
    --include="$pkgs" \
    --customize-hook='bash "$HERE/customize.sh" "$1"' \
    "$SUITE" "$work/rootfs" \
    "deb $mirror $SUITE main" "deb $mirror $SUITE-updates main" "deb $security $SUITE-security main"

kver=$(cat "$out/kernel-version")

# 包清单记进 BUILDINFO（构建两次比对、查许可证都用它）
{
    echo "suite=$SUITE"
    echo "snapshot=$SNAPSHOT"
    echo "builder=$BUILDER_IMAGE mmdebstrap=$(mmdebstrap --version 2>/dev/null | head -1)"
    echo "kernel=$kver"
    echo "source_date_epoch=$SOURCE_DATE_EPOCH"
    echo "--- packages"
    chroot "$work/rootfs" dpkg-query -W -f '${Package} ${Version}\n' | LC_ALL=C sort
    cat "$out/kernel-package"
} > "$out/BUILDINFO.txt"

# Preserve the installed base so an owner can distinguish additional packages.
install -d -m 0755 "$work/rootfs/usr/local/share/wscompute"
chroot "$work/rootfs" dpkg-query -W -f '${Package}\n' | LC_ALL=C sort -u > "$work/rootfs/usr/local/share/wscompute/base-packages"

# mmdebstrap 说清理了 apt，实际系统盘里留着下载的 .deb（126 MB）和包列表（56 MB）、pkgcache.bin（带生成时间）：
# 在它全部结束后、打包前再删一遍。虚拟机里用 apt 时先 update，会重建
rm -rf "$work/rootfs"/var/cache/apt/archives/*.deb "$work/rootfs"/var/cache/apt/archives/partial/* "$work/rootfs"/var/cache/apt/*.bin
find "$work/rootfs/var/lib/apt/lists" -mindepth 1 -maxdepth 1 ! -name partial ! -name lock -exec rm -rf {} +

# mksquashfs 不许 SOURCE_DATE_EPOCH 和 -mkfs-time/-all-time 同时出现（第三轮 CI），这里只用参数
env -u SOURCE_DATE_EPOCH mksquashfs "$work/rootfs" "$out/system.img" -noappend -comp zstd -Xcompression-level 19 -b 1M \
    -reproducible -mkfs-time "$SOURCE_DATE_EPOCH" -all-time "$SOURCE_DATE_EPOCH" -no-progress
bash "$here/initrd.sh" "$work/rootfs" "$out" "$kver"
(cd "$out" && sha256sum system.img vmlinuz initrd.img > SHA256SUMS && ls -l system.img vmlinuz initrd.img)
