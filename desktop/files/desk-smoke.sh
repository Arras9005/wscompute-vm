#!/bin/bash
# 桌面层的开机核对：只在测试开机时，由系统盘的 smoke-guest.sh 调（envBuilder 设计 30 二十六·4）。
# 以 root 在系统盘的根目录里运行，$1 是挂好的桌面层。每行 SMOKE 键=值；截图的 base64 夹在
# SMOKE-PNG-BEGIN 和 SMOKE-PNG-END 之间。照 Claude 的用法：dev 在 127.0.0.1:3000 起网页服务，桌面的 Chromium 打开它。
# initrd 可能只导出 /bin。挂载及切根工具在 /usr/sbin。
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
R=$1
say() { echo "SMOKE $1=$2"; }
as_dev() { setpriv --reuid=1000 --regid=1000 --clear-groups "$@"; }
say desk_os "$(. "$R/etc/os-release"; echo "$ID $VERSION_ID")"
say desk_snapshot "$(cat "$R/usr/local/share/wscompute/snapshot")"
say desk_chromium "$(chroot "$R" dpkg-query -W -f '${Version}' chromium 2>&1)"

say chromium_machine "$(od -An -tu2 -j18 -N2 "$R/usr/lib/chromium/chromium" | tr -d ' ')"

mkdir -p /home/dev/site
cp "$R/usr/local/share/wscompute/desk-test.html" /home/dev/site/index.html
chown -R 1000:1000 /home/dev/site
# 模拟系统代理：看到指定 CONNECT 就证明 Chromium 遵守策略，测试不需要外网。
as_dev python3 -m http.server 3128 --bind 127.0.0.1 --directory /home/dev/site > /tmp/proxy.log 2>&1 &
as_dev python3 -m http.server 3000 --bind 127.0.0.1 --directory /home/dev/site > /tmp/http.log 2>&1 &
# 正式版由 vm-agent 建：desk 的家目录在工作盘上（0700），运行目录在内存盘上（0700）
install -d -m 0700 -o 1001 -g 1001 /home/desk /run/desk
[ -e /home/desk/.config ] || { cp -a "$R/etc/skel/." /home/desk/ && chmod 0700 /home/desk && chown -R 1001:1001 /home/desk; }
mkfifo -m 0600 /run/desk/open-url && chown 1001:1001 /run/desk/open-url
LANG=zh_CN.UTF-8 TZ=America/Los_Angeles unshare --mount --propagation private \
    bash "$R/usr/local/lib/wscompute/desk-enter.sh" "$R" /home/desk /run/desk 1920x1080 96 about:blank > /tmp/desk.log 2>&1 &

i=0
until [ -S /run/desk/vnc.sock ]; do i=$((i + 1)); [ $i -gt 600 ] && break; sleep 0.1; done
say vnc_sock "$(stat -c '%a %u' /run/desk/vnc.sock 2>&1)"
running() {  # running <程序名>：desk 名下有没有这个进程
    for p in /proc/[0-9]*; do
        [ "$(cat "$p/comm" 2>/dev/null)" = "$1" ] && [ "$(stat -c %u "$p")" = 1001 ] && { echo yes; return; }
    done
    echo no
}
# 先看空桌面：图标、面板、设置服务都起来了，浏览器还没启动
for _ in $(seq 1 300); do [ "$(running xfdesktop)" = yes ] && [ -e /home/desk/.config/wscompute/desktop.json ] && break; sleep 0.2; done
say chromium_idle "$(running chromium)"
say desk_icons "$(cd /home/desk/桌面 2>/dev/null && stat -c '%n:%a' * | LC_ALL=C sort | paste -sd, -)"
# 先把光标移到要点的地方再截（光标画在画面里，位置要一样才好比较）
shot() { python3 "$R/usr/local/lib/wscompute/rfbshot.py" /run/desk/vnc.sock "$@"; }
# 测试机的软件模拟可能要一分钟以上才能画出图标。光标留在中央，
# 从左边图标区取样，确认它已有内容后再点。
icons=
deadline=$((SECONDS + 180))
while (( SECONDS < deadline )); do
    icons=$(shot /tmp/idle.png --click 960 300 0 --icons --region 900 280 360 420) && break
    sleep 2
done
say desktop_painted "$([ -n "$icons" ] && echo yes || echo no)"
menu=$(shot /tmp/menu.png --click 960 300 3 --region 900 280 360 420)
deadline=$((SECONDS + 30))
while [ "$icons" = "$menu" ] && (( SECONDS < deadline )); do
    sleep 1
    menu=$(shot /tmp/menu.png --region 900 280 360 420)
done
say right_click_menu "$([ "${icons% *}" = 1920x1080 ] && [ "${menu% *}" = 1920x1080 ] && [ "${icons#* }" != "${menu#* }" ] && echo yes || echo "no $icons / $menu")"
# 点菜单外面关掉菜单，不影响后面的核对
python3 "$R/usr/local/lib/wscompute/rfbshot.py" /run/desk/vnc.sock /tmp/closed.png --click 1700 150 1 > /dev/null 2>&1
# 跟正式入口一样提交第一个网址。写方等浏览器就绪后再送达。
timeout 90 sh -c 'echo "http://127.0.0.1:3000/" > /run/desk/open-url'
i=0
until grep -q 'GET / ' /tmp/http.log 2>/dev/null; do i=$((i + 1)); [ $i -gt 180 ] && break; sleep 1; done
say page_loaded "$(grep -q 'GET / ' /tmp/http.log && echo yes || echo no)"
# 一次桌面会话中打开第二个页面，检查已运行的 Chromium 实例实际收到了地址。
if grep -q 'GET / ' /tmp/http.log; then
    timeout 5 sh -c 'echo "http://127.0.0.1:3000/?opened=1" > /run/desk/open-url'
    for _ in $(seq 1 30); do grep -q 'GET /?opened=1 ' /tmp/http.log && break; sleep 1; done
fi
say url_opened "$(grep -q 'GET /?opened=1 ' /tmp/http.log && echo yes || echo no)"
for _ in $(seq 1 35); do grep -q 'GET /?foreground=' /tmp/http.log && break; sleep 1; done
say foreground "$(grep -q 'GET /?foreground=1 ' /tmp/http.log && echo yes || echo no)"
say browser_checks "$(sed -n 's|.*"GET /?guest-check=\([a-z0-9_-]*\) HTTP.*|\1|p' /tmp/http.log | tail -1)"
say proxy_used "$(grep -q 'CONNECT wscompute-proxy-check.invalid:443 ' /tmp/proxy.log && echo yes || echo no)"
# 用会话的真实根目录和 desk 的可写缓存查字体，避免只读层内 root 家目录产生诊断。
x=$(pgrep -u 1001 -o -x Xvnc)
say desk_font_zh "$(chroot --userspec=1001:1001 "/proc/$x/root" /usr/bin/env HOME=/home/desk fc-match -f '%{family[0]}' 'sans-serif:lang=zh-cn')"

for prog in Xvnc xfwm4 xfce4-panel xfdesktop xfsettingsd fcitx5 chromium; do say "run_$prog" "$(running "$prog")"; done
# Chromium 的沙箱：渲染进程在自己的用户命名空间里
sandbox=no
for p in /proc/[0-9]*; do
    tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q -- '--type=renderer' || continue
    [ "$(readlink "$p/ns/user")" != "$(readlink /proc/1/ns/user)" ] && sandbox=yes && break
done
say chromium_sandbox "$sandbox"
clog="/proc/$(pgrep -u 1001 -o -x Xvnc)/root/tmp/chromium.log"
say chromium_nosandbox_msg "$(if [ -r "$clog" ]; then grep -c 'No usable sandbox' "$clog"; else echo missing; fi)"
# 虚拟机里只有 dev 的网页服务和模拟代理在听 TCP：Xvnc、输入法、浏览器都不开端口
say tcp_listen "$(for f in /proc/net/tcp /proc/net/tcp6; do awk 'NR>1 && $4=="0A" {split($2,a,":"); print a[2]}' "$f"; done | while read -r h; do printf '%d\n' "0x$h"; done | sort -un | paste -sd, -)"
# dev（Claude 的代码）碰不到桌面
say dev_vnc "$(as_dev python3 -c "import socket; socket.socket(socket.AF_UNIX).connect('/run/desk/vnc.sock')" >/dev/null 2>&1 && echo connected || echo denied)"
say dev_x_abstract "$(as_dev python3 -c "import socket; socket.socket(socket.AF_UNIX).connect('\0/tmp/.X11-unix/X1')" >/dev/null 2>&1 && echo connected || echo denied)"
say dev_home "$(as_dev ls /home/desk >/dev/null 2>&1 && echo readable || echo denied)"
size=$(python3 "$R/usr/local/lib/wscompute/rfbshot.py" /run/desk/vnc.sock /tmp/shot.png 2>&1)
say shot "$size"
for pair in PNG:shot IDLE:idle MENU:menu; do
    echo "SMOKE-${pair%:*}-BEGIN"
    base64 -w 76 "/tmp/${pair#*:}.png" 2>/dev/null
    echo "SMOKE-${pair%:*}-END"
done
for f in desk.log http.log; do sed "s/^/LOG $f: /" "/tmp/$f" | tail -20; done
x=$(pgrep -u 1001 -o -x Xvnc 2>/dev/null) && for f in setup.log xvnc.log chromium.log fcitx5.log panel.log xfwm4.log xfdesktop.log xfsettingsd.log; do
    sed "s/^/LOG $f: /" "/proc/$x/root/tmp/$f" 2>/dev/null | tail -15
done
