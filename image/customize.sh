#!/bin/bash
# mmdebstrap 的 customize 钩子：$1 是根目录。环境里有 ARCH、KARCH、OUT、HERE、SOURCE_DATE_EPOCH。
set -euo pipefail
root=$1

# 1、内核：单独下载、解包，不装 initramfs-tools（initrd 我们自己做，见 initrd.sh）
meta=linux-image-cloud-$KARCH
if [ "$ARCH" = arm64 ]; then meta=linux-image-arm64; fi
# awk 不提前退出：开着 pipefail，提前退出会让 apt-cache 收到 SIGPIPE、整条算失败
kpkg=$(chroot "$root" apt-cache depends "$meta" | awk '/Depends: linux-image-/ && !p {print $2; p=1}')
[ -n "$kpkg" ] || { echo "找不到 $meta 依赖的内核包" >&2; exit 1; }
mkdir -p "$root/tmp/k"
chroot "$root" sh -c "cd /tmp/k && apt-get -q download $kpkg"
deb=$(ls "$root"/tmp/k/*.deb)
dpkg-deb -x "$deb" "$root/tmp/k/x"
moddir=
for d in "$root"/tmp/k/x/usr/lib/modules/* "$root"/tmp/k/x/lib/modules/*; do
    [ -d "$d" ] && { moddir=$d; break; }
done
[ -n "$moddir" ] || { echo "内核包里没有模块目录" >&2; exit 1; }
kver=$(basename "$moddir")
kernel="$root/tmp/k/x/boot/vmlinuz-$kver"
if [ "$ARCH" = arm64 ]; then
    case "$(od -An -tx1 -N2 "$kernel" | tr -d ' ')" in
        1f8b) gzip -dc "$kernel" > "$OUT/vmlinuz" ;;
        *) cp "$kernel" "$OUT/vmlinuz" ;;
    esac
    # VZLinuxBootLoader consumes an uncompressed AArch64 Image.
    [ "$(od -An -tx1 -j56 -N4 "$OUT/vmlinuz" | tr -d ' ')" = 41524d64 ] ||
        { echo "invalid arm64 Linux Image: $(file "$kernel")" >&2; exit 1; }
else
    cp "$kernel" "$OUT/vmlinuz"
fi
cp "$root/tmp/k/x/boot/config-$kver" "$OUT/kernel-config"
mkdir -p "$root/usr/lib/modules"
cp -a "$moddir" "$root/usr/lib/modules/"
chroot "$root" depmod "$kver"
echo "$kver" > "$OUT/kernel-version"
echo "kernel_package=$(dpkg-deb -f "$deb" Package) $(dpkg-deb -f "$deb" Version)" > "$OUT/kernel-package"
rm -rf "$root/tmp/k"

# 2、用户 dev（uid 1000，没有 sudo）；/home 开机时绑到工作盘，第一次用时从 /etc/skel 建 dev 的家目录
chroot "$root" useradd -m -u 1000 -U -s /bin/bash dev
mkdir -p "$root/opt/tools"

# 3、主机名、hosts、machine-id（开机时由 init 在内存盘上新生成一个，盖到这个空文件上）
echo compute > "$root/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\tcompute\n::1\tlocalhost ip6-localhost ip6-loopback\n' > "$root/etc/hosts"
: > "$root/etc/machine-id"
rm -f "$root/var/lib/dbus/machine-id"
ln -sf /usr/share/zoneinfo/UTC "$root/etc/localtime"
echo UTC > "$root/etc/timezone"

# 4、语言：中文和英文 UTF-8，别的用 C.UTF-8
printf 'zh_CN.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n' > "$root/etc/locale.gen"
chroot "$root" locale-gen
echo 'LANG=C.UTF-8' > "$root/etc/default/locale"

# 5、运行时 apt 的源（pc toolchain apt 用）：Debian 官方 https 源，拿安全更新；构建时的快照源去掉
rm -f "$root/etc/apt/sources.list"
cat > "$root/etc/apt/sources.list.d/debian.sources" <<SRC
Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://deb.debian.org/debian-security
Suites: trixie-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
cat > "$root/etc/apt/apt.conf.d/90wscompute-proxy" <<'APT'
Acquire::http::Proxy "http://127.0.0.1:3128";
Acquire::https::Proxy "http://127.0.0.1:3128";
APT
# 装包时不启动任何服务
printf '#!/bin/sh\nexit 101\n' > "$root/usr/sbin/policy-rc.d"
chmod 755 "$root/usr/sbin/policy-rc.d"

# 6、vm-agent：在 envBuilder 里编好，放在本仓库 inputs/（按 SHA256SUMS 核对）；还没有时系统盘里就没有它
mkdir -p "$root/usr/local/sbin" "$root/usr/local/lib/wscompute" "$root/etc/wscompute"
agent="$HERE/../inputs/vm-agent-linux-$ARCH"
if [ "$ARCH" = arm64 ] || [ -f "$agent" ]; then
    (cd "$HERE/../inputs" && grep " vm-agent-linux-$ARCH\$" SHA256SUMS | sha256sum -c -)
    install -m 755 "$agent" "$root/usr/local/sbin/vm-agent"
fi
install -m 755 "$HERE/smoke-guest.sh" "$root/usr/local/lib/wscompute/smoke-guest.sh"
echo "$SNAPSHOT" > "$root/etc/wscompute/snapshot"

# 7、字体缓存：fontconfig 按目录的修改时间判断缓存是否还有效。打包时 mksquashfs 把所有时间统一成
# SOURCE_DATE_EPOCH，所以先把字体目录也改成这个时间再重建系统缓存：两次构建一样，虚拟机里缓存有效，
# 程序不用每次重新扫描几十 MB 的中文字体、也不往家目录写缓存
rm -rf "$root/var/cache/fontconfig"
mkdir -p "$root/var/cache/fontconfig"
find "$root/usr/share/fonts" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
chroot "$root" env SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" fc-cache -s -f

# 8、去掉每次构建都不一样的东西
# mmdebstrap 把构建机的 resolv.conf 抄了进来（各台构建机的搜索域不同，也不该带进发布文件）；
# 虚拟机没有网卡，不要 DNS 设置。99mmdebstrap 是构建时的 apt 选项（关了 Release 过期检查），运行时不要
rm -f "$root/etc/resolv.conf" "$root/etc/apt/apt.conf.d/99mmdebstrap"
rm -rf "$root"/tmp/* "$root"/var/tmp/* "$root"/var/cache/ldconfig/aux-cache
find "$root/var/log" -type f -delete
rm -f "$root"/var/lib/dpkg/*-old "$root"/var/cache/debconf/*-old "$root"/etc/*-
