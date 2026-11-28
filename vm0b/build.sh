#!/bin/bash
# 用法：bash vm0b/build.sh <输出目录> <vm0b-v1 等标签>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dest=$(realpath -m "${1:?传入输出目录}")
version=${2:?传入版本号}
[[ $version =~ ^vm0b-(v[0-9]+|dev)$ ]]
umask 022
mkdir -p "$dest"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
root="$stage/vm0b"
mkdir -p "$root/tools"/{node,jdk,maven} "$root/cache"/{npm,maven,wheels}
cp -r "$here/examples" "$here/run.sh" "$root/"
. "$here/toolchains"

extract_tool() {
    local name=$1 url=$2 hash=$3 check=$4
    curl -fsSL --retry 4 -o "$stage/tool.tar" "$url"
    echo "$hash  $stage/tool.tar" | "$check" -c -
    tar --extract --file "$stage/tool.tar" --strip-components=1 --directory "$root/tools/$name"
}
extract_tool node "$node_url" "$node_sha256" sha256sum
extract_tool jdk "$jdk_url" "$jdk_sha256" sha256sum
extract_tool maven "$maven_url" "$maven_sha512" sha512sum
export JAVA_HOME="$root/tools/jdk" PATH="$root/tools/node/bin:$root/tools/maven/bin:$PATH"
(
    cd "$root/examples/node"
    npm ci --cache "$root/cache/npm" --ignore-scripts --no-audit --no-fund
    rm -rf node_modules "$root/cache/npm/_logs"
)
(
    cd "$root/examples/java"
    # go-offline 会漏 Surefire 在运行时选择的 JUnit 驱动，用真正的构建补齐。
    mvn -B -ntp -C "-Dmaven.repo.local=$root/cache/maven" \
        org.apache.maven.plugins:maven-dependency-plugin:3.8.1:go-offline clean test
    rm -rf target
)
python3 -m pip --isolated --disable-pip-version-check download --only-binary=:all: --no-deps --require-hashes \
    --dest "$root/cache/wheels" -r "$root/examples/python/requirements.txt"
{
    echo "Linux x86_64 / $version"
    cat "$here/toolchains"
    node -v
    npm -v
    mvn -version
} > "$root/BUILDINFO.txt"
(cd "$stage" && tar -czf vm0b.tar.gz vm0b && sha256sum vm0b.tar.gz > SHA256SUMS)
# 外层 ZIP 便于在 Windows 解包。tar 保留 npm/mvn 等工具的执行位和符号链接。
python3 - "$stage" "$dest/$version-offline.zip" <<'PY'
from pathlib import Path
import sys
from zipfile import ZipFile

with ZipFile(sys.argv[2], "w") as archive:
    for name in ("SHA256SUMS", "vm0b.tar.gz"):
        archive.write(Path(sys.argv[1]) / name, name)
PY
(cd "$dest" && sha256sum "$version-offline.zip" > SHA256SUMS && cat SHA256SUMS)
