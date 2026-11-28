#!/bin/bash
# 下载 QEMU 官方源码包，核对官方签名（指纹写死在 config），再核对 config 里的 SHA-256（还没填时打印出来）。
# 用法：qemu/fetch-source.sh <输出目录>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/config"
out=$(realpath -m "$1")
mkdir -p "$out"
cd "$out"
tar="qemu-$QEMU_VERSION.tar.xz"
curl -fsSL --retry 5 -o "$tar" "https://download.qemu.org/$tar"
curl -fsSL --retry 5 -o "$tar.sig" "https://download.qemu.org/$tar.sig"
export GNUPGHOME=$(mktemp -d)
for ks in hkps://keyserver.ubuntu.com hkps://keys.openpgp.org; do
    gpg --batch --keyserver "$ks" --recv-keys "$QEMU_SIGNER" && break
done
gpg --batch --status-fd 1 --verify "$tar.sig" "$tar" > verify.txt
grep -q "^\[GNUPG:\] VALIDSIG $QEMU_SIGNER " verify.txt || { cat verify.txt; echo "签名不是 $QEMU_SIGNER 的" >&2; exit 1; }
sum=$(sha256sum "$tar" | cut -d' ' -f1)
echo "签名核对通过（$QEMU_SIGNER），SHA-256 $sum"
if [ -n "$QEMU_SHA256" ] && [ "$sum" != "$QEMU_SHA256" ]; then echo "SHA-256 和 config 里的不一样" >&2; exit 1; fi
[ -n "$QEMU_SHA256" ] || echo "config 里还没填 QEMU_SHA256：核对后填 $sum"
echo "$sum  $tar" > "$tar.sha256"
