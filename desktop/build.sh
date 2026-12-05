#!/bin/bash
# 构建桌面层 desktop.img（只读 squashfs，一个完整的根目录）。envBuilder 设计 30 第二十六·4。
# 和系统盘用同一个 Debian 快照；以 root 在 Debian 上运行（CI 里在 desktop/ci-build.sh 的容器里）。
# 用法：desktop/build.sh amd64 <输出目录>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../image/config"
arch=${1:?架构}
out=$(realpath -m "${2:?输出目录}")
case "$arch" in amd64|arm64) ;; *) echo "unsupported architecture: $arch" >&2; exit 2 ;; esac
[ "$(id -u)" = 0 ] || { echo "要以 root 运行" >&2; exit 2; }
SOURCE_DATE_EPOCH=$(date -u -d "${SNAPSHOT:0:4}-${SNAPSHOT:4:2}-${SNAPSHOT:6:2}" +%s)
export SOURCE_DATE_EPOCH SNAPSHOT HERE=$here
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out"
mkdir -p "$out"

mirror="http://snapshot.debian.org/archive/debian/$SNAPSHOT"
security="http://snapshot.debian.org/archive/debian-security/$SNAPSHOT"
pkgs=$(grep -vE '^[[:space:]]*(#|$)' "$here/packages.txt" | paste -sd, -)

# 同系统盘：不要 man、info、文档（保留 copyright），程序翻译只留中文；Chromium 的界面语言只留英文和简体中文
mmdebstrap --variant=minbase --architectures="$arch" --mode=root \
    --aptopt='Acquire::Check-Valid-Until "false"' --aptopt='Acquire::Retries "5"' \
    --dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/info/*' \
    --dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
    --dpkgopt='path-exclude=/usr/share/locale/*' --dpkgopt='path-include=/usr/share/locale/locale.alias' \
    --dpkgopt='path-include=/usr/share/locale/zh_CN/*' \
    --dpkgopt='path-exclude=/usr/lib/chromium/locales/*' \
    --dpkgopt='path-include=/usr/lib/chromium/locales/en-US.pak' --dpkgopt='path-include=/usr/lib/chromium/locales/zh-CN.pak' \
    --include="$pkgs" \
    --customize-hook='bash "$HERE/customize.sh" "$1"' \
    "$SUITE" "$work/rootfs" \
    "deb $mirror $SUITE main" "deb $mirror $SUITE-updates main" "deb $security $SUITE-security main"

{
    echo "suite=$SUITE"
    echo "snapshot=$SNAPSHOT"
    echo "builder=$BUILDER_IMAGE mmdebstrap=$(mmdebstrap --version 2>/dev/null | head -1)"
    echo "source_date_epoch=$SOURCE_DATE_EPOCH"
    echo "--- packages"
    chroot "$work/rootfs" dpkg-query -W -f '${Package} ${Version}\n' | LC_ALL=C sort
} > "$out/BUILDINFO.txt"

# 同系统盘：mmdebstrap 留下的 .deb、包列表、pkgcache.bin 打包前再删一遍。桌面层里不用 apt
rm -rf "$work/rootfs"/var/cache/apt/archives/*.deb "$work/rootfs"/var/cache/apt/archives/partial/* "$work/rootfs"/var/cache/apt/*.bin
find "$work/rootfs/var/lib/apt/lists" -mindepth 1 -maxdepth 1 ! -name partial ! -name lock -exec rm -rf {} +

env -u SOURCE_DATE_EPOCH mksquashfs "$work/rootfs" "$out/desktop.img" -noappend -comp zstd -Xcompression-level 19 -b 1M \
    -reproducible -mkfs-time "$SOURCE_DATE_EPOCH" -all-time "$SOURCE_DATE_EPOCH" -no-progress
(cd "$out" && sha256sum desktop.img > SHA256SUMS && ls -l desktop.img)
