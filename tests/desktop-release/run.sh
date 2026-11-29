#!/bin/bash
# Run two fixed, published images. No build or hypervisor fallback.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
logs=$(realpath -m "$1")
mkdir -p "$logs"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
for item in 'linux-v20261127.11 1317554e85f3df4611fead1a81ab8c3c3a44ca6606781cf12ffb56752c1ded00' \
            'desktop-v20261127.3 107cd4df6fc20c24f6176d7e97299429838ecdad9c723aa8bffab91da4125a3b'; do
    read -r tag digest <<<"$item"
    archive="$tag-x86_64.zip"
    curl -fsSL --retry 3 "https://github.com/Arras9005/wscompute-vm/releases/download/$tag/$archive" -o "$archive"
    echo "$digest  $archive" | sha256sum -c -
    mkdir "$tag" && (cd "$tag" && unzip -qo "../$archive" && sha256sum -c SHA256SUMS)
done
sys=linux-v20261127.11
data=desktop-v20261127.2
read -r key _ < <(sha256sum "$sys/system.img")
upper="stage/sys/images/$key/upper"
install -D -m 0755 "$here/guest.sh" "$upper/usr/local/lib/wscompute/smoke-guest.sh"
install -d "$upper/opt/input-check"
install -m 0644 "$here/keys.py" "$here/index.html" "$upper/opt/input-check/"
truncate -s 4G work.raw
sudo chown -R 0:0 stage
sudo mkfs.ext4 -q -F -L wscompute-work -d stage work.raw
sudo rm -rf -- stage
head -c 32 /dev/urandom > seed
test -w /dev/kvm || { echo 'KVM unavailable'; exit 1; }
echo 'QEMU acceleration: KVM (required)'
timeout 540 qemu-system-x86_64 -nodefaults -no-user-config -nographic -vga none -monitor none -parallel none -nic none -no-reboot \
    -machine q35 -accel kvm -smp 2 -m 3072 -kernel "$sys/vmlinuz" -initrd "$sys/initrd.img" \
    -append 'console=ttyS0 panic=1 wscompute.test=desktop lockdown=integrity' \
    -drive "if=none,id=sys,file=$sys/system.img,format=raw,readonly=on" -device virtio-blk-pci,drive=sys,serial=wscompute-sys \
    -drive 'if=none,id=work,file=work.raw,format=raw' -device virtio-blk-pci,drive=work,serial=wscompute-work \
    -drive "if=none,id=desk,file=$data/desktop.img,format=raw,readonly=on" -device virtio-blk-pci,drive=desk,serial=wscompute-desk \
    -device virtio-serial-pci -chardev null,id=agent -device virtserialport,chardev=agent,name=org.wscompute.agent \
    -fw_cfg name=opt/org.wscompute/seed,file=seed -device virtio-rng-pci -serial file:"$logs/console.txt"
tr -d '\r' < "$logs/console.txt" > clean
sed -n '/^PNG-BEGIN$/,/^PNG-END$/p' clean | sed '1d;$d' | base64 -d > "$logs/desktop.png"
sed '/^PNG-BEGIN$/,/^PNG-END$/d' clean > "$logs/console.txt"
tail -60 "$logs/console.txt"
test -s "$logs/desktop.png"
grep -qx 'KEYS=pass' "$logs/console.txt"
