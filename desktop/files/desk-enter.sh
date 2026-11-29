#!/bin/bash
# 在新的挂载空间里把桌面层当根目录、以 desk 启动桌面（envBuilder 设计 30 二十六·4）。
# vm-agent 正式版用 Go 做同样的事；这一份给开机核对用，也是对照。
# 用法（root，在 unshare --mount --propagation private 里）：
#   desk-enter.sh <桌面层根目录> <desk 的家目录> <运行目录（放 vnc.sock）> <分辨率，如 1920x1080> <dpi：96|120|144> [起始网址]
# 环境里的 LANG、TZ 原样交给桌面（跟隔离区的设置）。
# 用 pivot_root 而不是 chroot：在 chroot 里建不了用户命名空间，Chromium 的沙箱要用它。
set -euo pipefail
# initrd 可能只导出 /bin。挂载及切根工具在 /usr/sbin。
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
R=$1 home=$2 rund=$3 geo=$4 dpi=$5 url=${6:-about:blank}
lang=${LANG:-C.UTF-8} tz=${TZ:-UTC}
case $geo in 1600x900|1920x1080|2560x1440) ;; *) echo "分辨率只能是固定的几档" >&2; exit 2 ;; esac
case $dpi in 96|120|144) ;; *) echo "缩放只能是固定的几档" >&2; exit 2 ;; esac
mount --bind "$R" "$R"
mount -t proc -o nosuid,nodev,noexec proc "$R/proc"
mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$R/sys"
mount -t tmpfs -o mode=0755,nosuid,size=8m tmpfs "$R/dev"
for n in null zero full random urandom tty; do
    touch "$R/dev/$n"
    mount --bind "/dev/$n" "$R/dev/$n"
done
mkdir -m 0755 "$R/dev/pts"
mkdir -m 1777 "$R/dev/shm"
mount -t devpts -o newinstance,ptmxmode=0666,mode=0620,nosuid,noexec devpts "$R/dev/pts"
ln -s pts/ptmx "$R/dev/ptmx"
mount -t tmpfs -o mode=1777,nosuid,nodev,size=512m tmpfs "$R/dev/shm"
mount -t tmpfs -o mode=1777,nosuid,nodev,size=512m tmpfs "$R/tmp"
mount -t tmpfs -o mode=0755,nosuid,nodev,size=16m tmpfs "$R/run"
mkdir -m 0700 "$R/run/desk"
mount --bind "$rund" "$R/run/desk"
mount --bind "$home" "$R/home/desk"
mount --bind /etc/machine-id "$R/etc/machine-id"
cd "$R"
pivot_root . .
umount -l .
cd /
exec setpriv --reuid=1001 --regid=1001 --init-groups --no-new-privs \
    env -i HOME=/home/desk USER=desk LOGNAME=desk SHELL=/bin/sh PATH=/usr/local/bin:/usr/bin:/bin \
    LANG="$lang" TZ="$tz" /usr/local/lib/wscompute/desk-session "$geo" "$dpi" "$url"
