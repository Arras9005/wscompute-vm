#!/bin/bash
# 在 Linux 上用 QEMU 开机核对桌面层（envBuilder 设计 30 二十六·4）。系统盘用 desktop/config 里写的已发布版本
# （下载、核对哈希），桌面层接成第三块只读盘（序列号 wscompute-desk），按测试模式 desktop 开机。
# 用法：desktop/smoke.sh <desktop.img 所在目录> <日志目录>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/config"
desk=$(realpath "$1")
logs=$(realpath -m "$2")
mkdir -p "$logs"
run=$(mktemp -d)
trap 'rm -rf "$run"' EXIT
repo=${GITHUB_REPOSITORY:-Arras9005/wscompute-vm}
if [ -n "${3:-}" ]; then
    sys=$(realpath "$3")
else
    sys="$run/sys"
    curl -fsSL --retry 5 -o "$run/sys.zip" "https://github.com/$repo/releases/download/$SYSTEM_RELEASE/$SYSTEM_RELEASE-x86_64.zip"
    echo "$SYSTEM_ZIP_SHA256  $run/sys.zip" | sha256sum -c -
    mkdir "$run/sys"
    (cd "$run/sys" && unzip -q "$run/sys.zip")
fi
qemu-img create -q -f qcow2 "$run/work.qcow2" 4G
head -c 32 /dev/urandom > "$run/seed"
accel=(-accel tcg)
if [ -w /dev/kvm ]; then accel=(-accel kvm -accel tcg); fi
qemu=qemu-system-x86_64
machine=(-machine q35)
console=ttyS0
if [ "${4:-amd64}" = arm64 ]; then
    qemu=qemu-system-aarch64
    machine=(-machine virt -cpu max)
    accel=(-accel tcg)
    console=ttyAMA0
fi
echo "加速：${accel[*]}；系统盘 $SYSTEM_RELEASE"
log="$logs/console.log"
start=$SECONDS
timeout 900 "$qemu" \
    -nodefaults -no-user-config -display none -vga none -monitor none -parallel none -nic none -no-reboot \
    "${machine[@]}" "${accel[@]}" -smp 2 -m 3072 \
    -kernel "$sys/vmlinuz" -initrd "$sys/initrd.img" -append "console=$console panic=1 wscompute.test=desktop" \
    -drive "if=none,id=sys,file=$sys/system.img,format=raw,readonly=on" -device virtio-blk-pci,drive=sys,serial=wscompute-sys \
    -drive "if=none,id=work,file=$run/work.qcow2,format=qcow2,discard=unmap,cache=writeback" -device virtio-blk-pci,drive=work,serial=wscompute-work \
    -drive "if=none,id=desk,file=$desk/desktop.img,format=raw,readonly=on" -device virtio-blk-pci,drive=desk,serial=wscompute-desk \
    -device virtio-serial-pci -chardev null,id=agent -device virtserialport,chardev=agent,name=org.wscompute.agent \
    -fw_cfg "name=opt/org.wscompute/seed,file=$run/seed" -device virtio-rng-pci \
    -smbios type=1,manufacturer=wscompute,product=compute,serial=compute -uuid 3f6b2c7e-1d4a-4c59-9b2e-5a1f0c7d8e91 \
    -rtc base=utc -serial "file:$log" || echo "QEMU 退出码 $?"
echo "开机到关机 $((SECONDS - start)) 秒"
tr -d '\r' < "$log" > "$run/console.txt"
grep '^SMOKE [-a-z_A-Z0-9]*=' "$run/console.txt" | sed 's/^SMOKE //' > "$logs/smoke.txt" || true
grep '^LOG ' "$run/console.txt" > "$logs/desk-logs.txt" || true
for pair in PNG:desktop IDLE:desktop-idle MENU:desktop-menu; do
    sed -n "/^SMOKE-${pair%:*}-BEGIN$/,/^SMOKE-${pair%:*}-END$/p" "$run/console.txt" | grep -E '^[A-Za-z0-9+/=]+$' | base64 -d > "$logs/${pair#*:}.png" 2>/dev/null || true
done

val() { { grep -m1 "^$1=" "$logs/smoke.txt" 2>/dev/null || true; } | cut -d= -f2-; }
fail=0
expect() {
    local got; got=$(val "$1")
    if [ "$got" = "$2" ]; then echo "  ✓ $1=$got"; else echo "  ✗ $1：期望 $2，实际 ${got:-（没有）}"; fail=1; fi
}
expect done yes
expect desk_os "debian 13"
expect desk_font_zh "Noto Sans CJK SC"
expect vnc_sock "600 1001"
expect page_loaded yes
expect url_opened yes
expect foreground yes
for p in Xvnc xfwm4 xfce4-panel xfdesktop xfsettingsd fcitx5 chromium; do expect "run_$p" yes; done
expect chromium_idle no
expect desk_icons "wscompute-browser.desktop:755,wscompute-terminal.desktop:755,使用说明.txt:600"
expect desktop_painted yes
expect right_click_menu yes
case ${4:-amd64} in arm64) expect chromium_machine 183 ;; amd64) expect chromium_machine 62 ;; esac
expect chromium_sandbox yes
expect chromium_nosandbox_msg 0
expect browser_checks screen-1_locale-1_zone-1_gpu-1_os-1_cpus-1
expect proxy_used yes
expect tcp_listen 3000,3128
expect dev_vnc denied
expect dev_x_abstract denied
expect dev_home denied
expect shot 1920x1080
if head -c 8 "$logs/desktop.png" 2>/dev/null | od -An -tx1 | grep -q '89 50 4e 47'; then
    echo "  ✓ 截图 $(stat -c %s "$logs/desktop.png") 字节"
else
    echo "  ✗ 没有截图"; fail=1
fi
echo "桌面层：$(val desk_os)，Chromium $(val desk_chromium)，快照 $(val desk_snapshot)"
exit $fail
