#!/bin/bash
# mmdebstrap 的 customize 钩子：$1 是桌面层的根目录。环境里有 HERE、SOURCE_DATE_EPOCH。
set -euo pipefail
root=$1
f=$HERE/files

# 1、账号 desk（uid 1001）：家目录开机后由 vm-agent 绑到工作盘上的 /home/desk（0700），第一次从 /etc/skel 建。
# 这里不建 dev：桌面里碰不到 dev 的东西（envBuilder 设计 30 二十六·4）
chroot "$root" useradd -m -u 1001 -U -s /bin/bash desk
install -d -m 0755 "$root/etc/skel/.config/fcitx5"
install -m 0644 "$f/fcitx5-profile" "$root/etc/skel/.config/fcitx5/profile"
install -d -m 0755 "$root/etc/skel/下载"
# 桌面、面板、主题的默认设置放系统目录（desk-session 把它排在 XDG_CONFIG_DIRS 最前）。
# 家目录只在第一次从 /etc/skel 建，换桌面层要改的东西不能放 skel
xdg=$root/etc/xdg/wscompute
install -d -m 0755 "$xdg/menus" "$xdg/Thunar" "$xdg/xfce4/xfconf/xfce-perchannel-xml"
install -m 0644 "$f/xdg/Thunar/uca.xml" "$xdg/Thunar/"
install -m 0644 "$f/xdg/mimeapps.list" "$xdg/"
install -m 0644 "$f/xdg/menus/xfce-applications.menu" "$xdg/menus/"
install -m 0644 "$f/xdg/xfce4/helpers.rc" "$xdg/xfce4/"
install -m 0644 "$f"/xdg/xfce4/xfconf/xfce-perchannel-xml/*.xml "$xdg/xfce4/xfconf/xfce-perchannel-xml/"
# 菜单和桌面图标的启动器；同名的 chromium.desktop 盖住包里那个
install -d -m 0755 "$root/usr/local/share/applications" "$root/usr/local/share/xfce4/helpers" "$root/usr/local/share/wscompute/apps"
install -m 0644 "$f"/apps/*.desktop "$root/usr/local/share/applications/"
install -m 0644 "$f"/apps/wscompute-*.desktop "$root/usr/local/share/wscompute/apps/"
install -m 0644 "$f/wscompute-browser-helper.desktop" "$root/usr/local/share/xfce4/helpers/wscompute-browser.desktop"
install -m 0644 "$f/desk-note.txt" "$f/start.html" "$root/usr/local/share/wscompute/"
chroot "$root" update-desktop-database -q /usr/local/share/applications

# 2、主机名、hosts、machine-id（开机后由 vm-agent 把系统那份绑过来，这里只留空文件当挂载点）
echo compute > "$root/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\tcompute\n::1\tlocalhost ip6-localhost ip6-loopback\n' > "$root/etc/hosts"
: > "$root/etc/machine-id"
rm -f "$root/var/lib/dbus/machine-id"
ln -sf /usr/share/zoneinfo/UTC "$root/etc/localtime"
echo UTC > "$root/etc/timezone"

# 3、语言：中文和英文 UTF-8（桌面的语言、时区由 vm-agent 用 LANG、TZ 给，跟隔离区）
printf 'zh_CN.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n' > "$root/etc/locale.gen"
chroot "$root" locale-gen
echo 'LANG=C.UTF-8' > "$root/etc/default/locale"

# 4、Chromium 的策略：只走 vm-agent 的代理；WebRTC 不走代理就不用 UDP；不登录、不同步、不上报
install -d -m 0755 "$root/etc/chromium/policies/managed"
install -m 0644 "$f/chromium-policy.json" "$root/etc/chromium/policies/managed/wscompute.json"

# 5、开桌面的脚本和测试用的东西
install -d -m 0755 "$root/usr/local/lib/wscompute" "$root/usr/local/share/wscompute"
install -m 0755 "$f/desk-enter.sh" "$f/desk-session" "$f/desk-apps" "$f/desk-setup.py" "$f/desk-browser.py" "$f/desk-open" "$f/desk-shell" "$f/desk-smoke.sh" "$f/rfbshot.py" "$root/usr/local/lib/wscompute/"
install -m 0644 "$f/desk-test.html" "$root/usr/local/share/wscompute/"
echo "$SNAPSHOT" > "$root/usr/local/share/wscompute/snapshot"

# 6、字体缓存（同系统盘 image/customize.sh 第 7 步）：时间统一成 SOURCE_DATE_EPOCH 再重建
rm -rf "$root/var/cache/fontconfig"
mkdir -p "$root/var/cache/fontconfig"
find "$root/usr/share/fonts" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
chroot "$root" env SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" fc-cache -s -f

# Check Chromium against the architecture of this desktop.
if [ "$(chroot "$root" dpkg --print-architecture)" = arm64 ]; then
    sed -i "s/Linux x86_64/Linux aarch64/" "$root/usr/local/share/wscompute/desk-test.html"
fi

# 7、去掉每次构建都不一样的东西（同系统盘）
rm -f "$root/etc/resolv.conf" "$root/etc/apt/apt.conf.d/99mmdebstrap"
rm -rf "$root"/tmp/* "$root"/var/tmp/* "$root"/var/cache/ldconfig/aux-cache
find "$root/var/log" -type f -delete
rm -f "$root"/var/lib/dpkg/*-old "$root"/var/cache/debconf/*-old "$root"/etc/*-
