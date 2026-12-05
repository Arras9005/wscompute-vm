#!/bin/bash
# 把桌面层打成发布用的 zip（文件顺序、时间固定）。用法：desktop/pack.sh <构建输出目录> <发布目录> <版本，例如 desktop-v20261127.1>
set -euo pipefail
src=$(realpath "$1") dist=$(realpath -m "$2") ver=$3
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../image/config"
sde=$(date -u -d "${SNAPSHOT:0:4}-${SNAPSHOT:4:2}-${SNAPSHOT:6:2}" +%s)
mkdir -p "$dist"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "$src"/{desktop.img,BUILDINFO.txt,SHA256SUMS} "$stage/"
cp "$here/../LICENSES/README.md" "$stage/LICENSES.md"
find "$stage" -type f -exec touch -d "@$sde" {} +
case ${4:-amd64} in
    amd64) suffix=x86_64 ;;
    arm64) suffix=arm64 ;;
    *) exit 2 ;;
esac
name="$ver-$suffix.zip"
(cd "$stage" && LC_ALL=C ls | TZ=UTC zip -q -X -D -0 "$dist/$name" -@)
cp "$src/SHA256SUMS" "$dist/$ver-$suffix.SHA256SUMS"
(cd "$dist" && sha256sum "$name" >> "$ver-$suffix.SHA256SUMS" && cat "$ver-$suffix.SHA256SUMS")
