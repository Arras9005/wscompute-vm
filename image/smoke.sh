#!/bin/bash
# 在 Linux 上用 QEMU 开机核对系统盘（envBuilder 设计 30 第三节、十七·2、十七·4）。CI 里跑；有 /dev/kvm 用 KVM，没有用纯软件。
# 用法：image/smoke.sh <system.img 等所在目录> <日志目录>
# ①②同版，③写盘中断电，④恢复，⑤换只读系统盘，⑥换回原盘。六次共用一块工作盘。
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
qemu=qemu-system-x86_64
machine=(-machine q35)
console=ttyS0
arch=${3:-amd64}
if [ "$arch" = arm64 ]; then
    qemu=qemu-system-aarch64
    machine=(-machine virt -cpu max)
    accel=(-accel tcg)
    console=ttyAMA0
fi
echo "加速：${accel[*]}"

boot() {  # boot <序号> <normal|hang|upgrade> [系统盘目录]
    local n=$1 mode=$2 bootimg=${3:-$img} log="$logs/console-$1.log"
    local reset=
    if [ "$mode" = reset ]; then reset=" wscompute.reset-system=1"; fi
    local args=(
        -nodefaults -no-user-config -display none -vga none -monitor none -parallel none
        -nic none -no-reboot
        "${machine[@]}" "${accel[@]}" -smp 2 -m 1024
        -kernel "$bootimg/vmlinuz" -initrd "$bootimg/initrd.img"
        -append "console=$console panic=1 lockdown=integrity wscompute.test=$mode$reset"
        -drive "if=none,id=sys,file=$bootimg/system.img,format=raw,readonly=on"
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
        "$qemu" "${args[@]}" & local pid=$!
        for _ in $(seq 600); do kill -0 "$pid" 2>/dev/null || { tail -40 "$log"; return 1; }; grep -q '^SMOKE hang=writing' "$log" 2>/dev/null && break; sleep 1; done
        sleep 3
        kill -9 "$pid"; wait "$pid" || true
        echo "第 $n 次：写文件时强制结束（$((SECONDS - start)) 秒）"
    else
        timeout 900 "$qemu" "${args[@]}" || echo "第 $n 次：QEMU 退出码 $?"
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
if [ "$(val 1 done)" != yes ]; then tail -40 "$logs/console-1.log"; exit 1; fi
boot 2 normal
boot 3 hang
boot 4 normal

# 给只读 SquashFS 加一个可从客机观察的新文件，并将新盘的实际 SHA-256
# 写入配套 initrd。只改临时副本，发布物仍用上面的原始文件。
up="$run/new-image"
mkdir -p "$up" "$run/lower-change" "$run/initrd"
printf '%s\n' changed > "$run/lower-change/wscompute-smoke-lower"
cp --reflink=auto "$img/system.img" "$up/system.img"
mksquashfs "$run/lower-change" "$up/system.img" -no-progress -processors 2 -no-recovery > "$logs/new-lower.txt"
ln -s "$img/vmlinuz" "$up/vmlinuz"
(
    cd "$run/initrd"
    gzip -dc "$img/initrd.img" | cpio --quiet -id
    original=$(sha256sum "$img/system.img" | cut -d' ' -f1)
    new=$(sha256sum "$up/system.img" | cut -d' ' -f1)
    [[ "$(cat etc/system-image-sha256)" = "$original" && "$new" != "$original" ]]
    printf '%s\n' "$new" > etc/system-image-sha256
    find . -mindepth 1 -print0 | LC_ALL=C sort -z | cpio --quiet --null -o -H newc -R 0:0 | gzip -n > "$up/initrd.img"
)
boot 5 upgrade "$up"
boot 6 normal
boot 7 reset
boot 8 normal

for n in 1 2 4; do
    expect $n done yes
    expect $n hostname compute
    expect $n ifaces lo
    if [ "$arch" = arm64 ]; then
        expect $n arch aarch64
    else
        expect $n dmi_vendor wscompute
        expect $n dmi_product compute
        expect $n dmi_serial compute
        expect $n dmi_uuid 3f6b2c7e-1d4a-4c59-9b2e-5a1f0c7d8e91
    fi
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
    expect $n font_sans "DejaVu Sans"
    expect $n font_zh_sans "Noto Sans CJK SC"
    expect $n font_zh_serif "Noto Serif CJK SC"
    expect $n font_mono "DejaVu Sans Mono"
    expect $n font_dev_zh listed
    expect $n font_user_cache 0
    expect $n base_packages 3
    expect $n resize2fs present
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
expect 1 system_marker absent
expect 2 system_marker first-layer
expect 4 system_marker first-layer
expect 4 tools_marker persistent-sdk
for n in 5 6; do
    expect "$n" done yes
    expect "$n" boots "$n"
    expect "$n" work_state clean
    expect "$n" system_marker absent
    expect "$n" tools_marker persistent-sdk
done
expect 7 done yes
expect 7 boots 7
expect 7 system_marker absent
expect 7 tools_marker persistent-sdk
expect 8 done yes
expect 8 boots 8
expect 8 system_marker after-reset
expect 8 tools_marker persistent-sdk
expect 5 lower_variant changed
expect 6 lower_variant original
m1=$(val 1 machine_id) m2=$(val 2 machine_id)
if [ -n "$m1" ] && [ "$m1" != "$m2" ]; then echo "  ✓ 两次开机 machine-id 不同"; else echo "  ✗ machine-id 没换：$m1 / $m2"; fail=1; fi
echo "看到的内核、系统：$(val 1 kernel)，$(val 1 os)；内存 $(val 1 mem_kb) kB"
exit $fail
