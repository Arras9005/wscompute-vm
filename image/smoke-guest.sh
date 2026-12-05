#!/bin/bash
# 只在内核命令行带 wscompute.test=… 时由 init 启动（算力站从不这样启动）：作为 1 号进程，
# 打印虚拟机里能看到的东西（每行 SMOKE 键=值），给 image/smoke.sh 核对，然后关机。
# 参数：normal（查一遍）或 hang（写文件写到一半停住，给外面强制结束 QEMU 用）。
# 是 1 号进程：不能 set -e，退出就是内核崩溃。
mode=${1:-normal}
say() { echo "SMOKE $1=$2"; }
say mode "$mode"
# 桌面层的核对（desktop/smoke.sh 用）：挂序列号为 wscompute-desk 的只读盘，运行它自带的核对脚本。
# 和别的模式一样只在测试开机时有（内核命令行带 wscompute.test=），算力站从不这样启动
if [ "$mode" = desktop ]; then
    desk=
    for b in /sys/block/vd*; do [ "$(cat "$b/serial" 2>/dev/null)" = wscompute-desk ] && desk=/dev/${b##*/}; done
    mkdir -p /run/desk-test
    if [ -n "$desk" ] && mount -t squashfs -o ro "$desk" /run/desk-test && [ -f /run/desk-test/usr/local/lib/wscompute/desk-smoke.sh ]; then
        bash /run/desk-test/usr/local/lib/wscompute/desk-smoke.sh /run/desk-test
    else
        say desk_disk missing
    fi
    say done yes
    sync
    busybox poweroff -f
    sleep 60
fi
say arch "$(uname -m)"
say hostname "$(uname -n)"
say ifaces "$(ls /sys/class/net | paste -sd, -)"
say machine_id "$(cat /etc/machine-id)"
say dmi_vendor "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)"
say dmi_product "$(cat /sys/class/dmi/id/product_name 2>/dev/null)"
say dmi_serial "$(cat /sys/class/dmi/id/product_serial 2>/dev/null)"
say dmi_uuid "$(cat /sys/class/dmi/id/product_uuid 2>/dev/null)"
# serial 文件末尾没有换行，逐个补上再连起来
say disk_serials "$(for f in /sys/block/vd*/serial; do cat "$f" 2>/dev/null; echo; done | paste -sd, -)"
say cpus "$(nproc)"
say mem_kb "$(awk '/^MemTotal/{print $2}' /proc/meminfo)"
say kernel "$(uname -r)"
say os "$(. /etc/os-release; echo "$ID $VERSION_ID")"
say root_fs "$(awk '$2=="/"{print $3}' /proc/mounts)"
say home_fs "$(awk '$2=="/home"{print $3}' /proc/mounts)"
say work_state "$(cat /run/wscompute/work-state 2>/dev/null)"
say sudo "$(command -v sudo || echo none)"
say dev_uid "$(id -u dev 2>/dev/null)"
seed=/sys/firmware/qemu_fw_cfg/by_name/opt/org.wscompute/seed/raw
say seed_root "$( [ -r "$seed" ] && head -c 32 "$seed" | wc -c || echo none)"
say seed_mode "$(stat -c %a "$seed" 2>/dev/null || echo none)"
say seed_dev "$(setpriv --reuid=1000 --regid=1000 --clear-groups cat "$seed" >/dev/null 2>&1 && echo readable || echo denied)"
say dns "$(getent hosts deb.debian.org >/dev/null 2>&1 && echo resolved || echo fail)"
say net "$(curl -s -m 5 -o /dev/null https://1.1.1.1 && echo connected || echo fail)"
say python "$(python3 -c 'print(6*7)' 2>&1)"
say gcc "$(printf 'int main(){return 0;}' | gcc -x c -o /tmp/t - 2>&1 && /tmp/t && echo ok)"
# 构建时的东西不能带进来：下载的安装包、包列表、构建机的 resolv.conf
say base_packages "$(grep -Ecx 'bash|apt|dpkg' /usr/local/share/wscompute/base-packages)"
say resize2fs "$(test -x /usr/sbin/resize2fs && echo present || echo missing)"
say apt_leftover "$(ls /var/cache/apt/archives/*.deb /var/lib/apt/lists/*_Packages* 2>/dev/null | wc -l)"
say apt_proxy "$(apt-config dump | grep -Ec '^Acquire::https?::Proxy "http://127\.0\.0\.1:3128";$')"
say resolv "$( [ -e /etc/resolv.conf ] && echo present || echo none)"
say lang_zh "$(LANG=zh_CN.UTF-8 locale 2>&1 | grep -c 'Cannot set' )"
# 字体：和隔离区一样的默认字体；系统缓存在只读盘上仍然有效（dev 跑程序时不往家目录写字体缓存）
say font_sans "$(fc-match -f '%{family[0]}' sans-serif 2>&1)"
say font_zh_sans "$(fc-match -f '%{family[0]}' 'sans-serif:lang=zh-cn' 2>&1)"
say font_zh_serif "$(fc-match -f '%{family[0]}' 'serif:lang=zh-cn' 2>&1)"
say font_mono "$(fc-match -f '%{family[0]}' monospace 2>&1)"
fcdir=$(mktemp -d) && chown dev:dev "$fcdir"
# 先确认 dev 真的列出了中文字体，免得命令没跑起来时「没写缓存」也算过
zh=$(setpriv --reuid=1000 --regid=1000 --clear-groups env HOME="$fcdir" XDG_CACHE_HOME="$fcdir/cache" fc-list ':lang=zh-cn' family 2>/dev/null | grep -c 'Noto Sans CJK SC')
say font_dev_zh "$([ "${zh:-0}" -gt 0 ] && echo listed || echo none)"
say font_user_cache "$(find "$fcdir" -type f | wc -l)"
rm -rf "$fcdir"
n=$(cat /home/dev/.smoke-boots 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" > /home/dev/.smoke-boots
# 比对同一工作盘在同版、换版及换回系统盘三个场景的独立数据。
say lower_variant "$(cat /wscompute-smoke-lower 2>/dev/null || echo original)"
say system_marker "$(cat /etc/wscompute-smoke-layer 2>/dev/null || echo absent)"
say tools_marker "$(cat /opt/tools/.wscompute-smoke-sdk 2>/dev/null || echo absent)"
if [ "$n" = 1 ]; then
    echo first-layer > /etc/wscompute-smoke-layer
    echo persistent-sdk > /opt/tools/.wscompute-smoke-sdk
elif [ "$n" = 6 ]; then
    echo before-reset > /etc/wscompute-smoke-layer
elif [ "$n" = 7 ]; then
    echo after-reset > /etc/wscompute-smoke-layer
elif [ "$mode" = upgrade ]; then
    echo second-layer > /etc/wscompute-smoke-layer
fi
sync
say boots "$n"
if [ "$mode" = hang ]; then
    # 一直写，等外面强制结束 QEMU（模拟断电）
    say hang writing
    while true; do dd if=/dev/urandom of=/home/dev/.smoke-big bs=1M count=64 conv=fsync 2>/dev/null; done
fi
say done yes
sync
busybox poweroff -f
sleep 60
