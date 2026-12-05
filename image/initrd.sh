#!/bin/bash
# 生成 initrd.img：静态 busybox + 开机要的内核模块（解压好、按依赖排好顺序）+ init（envBuilder 设计 30 十七·4）。
# 用法：initrd.sh <根目录> <输出目录> <内核版本>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$1 out=$2 kver=$3
: "${SOURCE_DATE_EPOCH:?}"
ird=$(mktemp -d)
trap 'rm -rf "$ird"' EXIT
mkdir -p "$ird"/{bin,dev,proc,sys,etc,run,lib/modules,mnt/sys,mnt/work,mnt/root}

bb="$root/usr/bin/busybox"
[ -f "$bb" ] || bb="$root/bin/busybox"
cp "$bb" "$ird/bin/busybox"
# 必须是静态的：initrd 里没有别的库
info=$(LC_ALL=C file -b "$ird/bin/busybox")
case $info in *'statically linked'*|*'static-pie linked'*) ;; *) echo "busybox 不是静态的：$info" >&2; exit 1 ;; esac
# 每个都要真在这个 busybox 里（Debian 的 busybox 没有 blkid：第四轮 CI 开机时才发现）
applets=$("$ird/bin/busybox" --list)
for a in sh mount umount mkdir cat echo ls sleep switch_root insmod poweroff dd tr wc head od \
         chroot chown cp grep hostname ip sync rm test true; do
    grep -qx "$a" <<< "$applets" || { echo "busybox 里没有 $a" >&2; exit 1; }
    ln -s busybox "$ird/bin/$a"
done

# 开机要的模块：按 modules.dep 带上依赖、依赖在前；内核里已经编进去的跳过。
# Windows 的 QEMU 用 virtio 串口和 fw_cfg；Intel Mac 的虚拟化框架用虚拟套接字（vsock）和种子盘。
# 两种都带上，没有对应设备的模块加载后不起作用。virtio_rng 给客机内核补随机数。
mdir="$root/usr/lib/modules/$kver"
want="virtio_pci virtio_blk virtio_console virtio_rng squashfs overlay ext4 qemu_fw_cfg vmw_vsock_virtio_transport"
if [ "${ARCH:-amd64}" = arm64 ]; then
    # Apple presents virtio devices over MMIO or PCI; direct-boot QEMU uses PCI.
    # ext4 requests this crypto algorithm at mount time (no modules.dep edge).
    want+=" virtio_mmio crc32c_generic"
fi
declare -A seen=()
order=()
resolve() {
    local rel=$1 d
    [ -n "${seen[$rel]:-}" ] && return 0
    seen[$rel]=1
    for d in $(awk -F: -v m="$rel" '$1==m{print $2}' "$mdir/modules.dep"); do resolve "$d"; done
    order+=("$rel")
}
for name in $want; do
    pat="/${name//_/[_-]}\\.ko(\\.(xz|zst|gz))?\$"
    if grep -qE "$pat" "$mdir/modules.builtin"; then echo "内建：$name"; continue; fi
    rel=$(cut -d: -f1 "$mdir/modules.dep" | grep -E "$pat" || true)
    [ -n "$rel" ] || { echo "找不到模块 $name" >&2; exit 1; }
    resolve "$rel"
done
: > "$ird/etc/modules.order"
for rel in "${order[@]}"; do
    base=$(basename "$rel"); base=${base%.xz}; base=${base%.zst}; base=${base%.gz}
    case $rel in
        *.xz)  xz -dc "$mdir/$rel" ;;
        *.zst) zstd -qdc "$mdir/$rel" ;;
        *.gz)  gzip -dc "$mdir/$rel" ;;
        *)     cat "$mdir/$rel" ;;
    esac > "$ird/lib/modules/$base"
    echo "$base" >> "$ird/etc/modules.order"
done
echo "initrd 里的模块：$(paste -sd' ' "$ird/etc/modules.order")"

# The immutable lower filesystem identifies the matching writable system layer.
(cd "$out" && sha256sum system.img | cut -d' ' -f1) > "$ird/etc/system-image-sha256"
install -m 755 "$here/init" "$ird/init"
(
    cd "$ird"
    find . -mindepth 1 -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
    find . -mindepth 1 -print0 | LC_ALL=C sort -z | cpio --null --reproducible -o -H newc -R 0:0 --quiet
) | gzip -9n > "$out/initrd.img"
