#!/bin/bash
# 在 Linux 上用 QEMU 开机核对系统盘（envBuilder 设计 30 第三节、十七·2、十七·4）。CI 里跑；有 /dev/kvm 用 KVM，没有用纯软件。
# 用法：image/smoke.sh <system.img 等所在目录> <日志目录>
# 开四次：①正常 ②正常（工作盘留着、machine-id 换了）③写文件时强制结束 QEMU（模拟断电）④正常（工作盘自动修好、数据还在）
set -euo pipefail
img=$(realpath "$1")
logs=$(realpath -m "$2")
mkdir -p "$logs"
run=$(mktemp -d)
trap 'rm -rf "$run"' EXIT
qemu-img create -q -f qcow2 "$run/work.qcow2" 4G
head -c 32 /dev/urandom > "$run/seed"
accel=(-accel tcg)
if [ -w /dev/kvm ]; then accel=(-accel kvm -accel tcg); fi
echo "加速：${accel[*]}"

boot() {  # boot <序号> <normal|hang>
    local n=$1 mode=$2 log="$logs/console-$1.log"
    local args=(
        -nodefaults -no-user-config -display none -vga none -monitor none -parallel none
        -nic none -no-reboot
        -machine q35 "${accel[@]}" -smp 2 -m 1024
        -kernel "$img/vmlinuz" -initrd "$img/initrd.img"
        -append "console=ttyS0 panic=1 wscompute.test=$mode"
        -drive "if=none,id=sys,file=$img/system.img,format=raw,readonly=on"
        -device virtio-blk-pci,drive=sys,serial=wscompute-sys
        -drive "if=none,id=work,file=$run/work.qcow2,format=qcow2,discard=unmap,cache=writeback"
        -device virtio-blk-pci,drive=work,serial=wscompute-work
        -device virtio-serial-pci -chardev null,id=agent -device virtserialport,chardev=agent,name=org.wscompute.agent
        -fw_cfg "name=opt/org.wscompute/seed,file=$run/seed"
        -device virtio-rng-pci
        -smbios type=1,manufacturer=wscompute,product=compute,serial=compute -uuid 3f6b2c7e-1d4a-4c59-9b2e-5a1f0c7d8e91
        -rtc base=utc
        -serial "file:$log"
    )
    local start=$SECONDS
    if [ "$mode" = hang ]; then
        qemu-system-x86_64 "${args[@]}" & local pid=$!
        for _ in $(seq 600); do grep -q '^SMOKE hang=writing' "$log" 2>/dev/null && break; sleep 1; done
        sleep 3
        kill -9 "$pid"; wait "$pid" || true
        echo "第 $n 次：写文件时强制结束（$((SECONDS - start)) 秒）"
    else
        timeout 900 qemu-system-x86_64 "${args[@]}" || echo "第 $n 次：QEMU 退出码 $?"
        echo "第 $n 次：$((SECONDS - start)) 秒关机"
    fi
    tr -d '\r' < "$log" | grep '^SMOKE ' | sed 's/^SMOKE //' > "$logs/smoke-$n.txt" || true
}
# 少了某一项时报 ✗，不让整个脚本退出
val() { { grep -m1 "^$2=" "$logs/smoke-$1.txt" 2>/dev/null || true; } | cut -d= -f2-; }
fail=0
expect() {  # expect <序号> <键> <期望值>
    local got; got=$(val "$1" "$2")
    if [ "$got" = "$3" ]; then echo "  ✓ 第 $1 次 $2=$got"; else echo "  ✗ 第 $1 次 $2：期望 $3，实际 ${got:-（没有）}"; fail=1; fi
}

boot 1 normal
boot 2 normal
boot 3 hang
boot 4 normal

for n in 1 2 4; do
    expect $n done yes
    expect $n hostname compute
    expect $n ifaces lo
    expect $n dmi_vendor wscompute
    expect $n dmi_product compute
    expect $n dmi_serial compute
    expect $n dmi_uuid 3f6b2c7e-1d4a-4c59-9b2e-5a1f0c7d8e91
    expect $n disk_serials wscompute-sys,wscompute-work
    expect $n cpus 2
    expect $n root_fs overlay
    expect $n home_fs ext4
    expect $n sudo none
    expect $n dev_uid 1000
    expect $n seed_root 32
    expect $n seed_mode 400
    expect $n seed_dev denied
    expect $n dns fail
    expect $n net fail
    expect $n python 42
    expect $n gcc ok
    expect $n lang_zh 0
    expect $n apt_leftover 0
    expect $n apt_proxy 2
    expect $n resolv none
done
expect 1 work_state new
expect 2 work_state clean
expect 1 boots 1
expect 2 boots 2
expect 3 boots 3
expect 4 boots 4
case $(val 4 work_state) in clean|fixed) echo "  ✓ 第 4 次 work_state=$(val 4 work_state)" ;; *) echo "  ✗ 第 4 次 work_state=$(val 4 work_state)"; fail=1 ;; esac
m1=$(val 1 machine_id) m2=$(val 2 machine_id)
if [ -n "$m1" ] && [ "$m1" != "$m2" ]; then echo "  ✓ 两次开机 machine-id 不同"; else echo "  ✗ machine-id 没换：$m1 / $m2"; fail=1; fi
echo "看到的内核、系统：$(val 1 kernel)，$(val 1 os)；内存 $(val 1 mem_kb) kB"
exit $fail
