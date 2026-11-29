#!/bin/bash
# 在构建容器里运行（以 root）：容器的 apt 指到和系统盘同一个快照，装构建工具，再调 desktop/build.sh。
# 用法：bash desktop/ci-build.sh amd64 <输出目录>
set -euo pipefail
here=$(cd "$(dirname "$0")/../image" && pwd)
. "$here/config"
# 用 http：容器里还没有 ca-certificates；包的真假靠 apt 核对 Release 签名。
cat > /etc/apt/sources.list.d/debian.sources <<SRC
Types: deb
URIs: http://snapshot.debian.org/archive/debian/$SNAPSHOT
Suites: $SUITE $SUITE-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
Check-Valid-Until: no

Types: deb
URIs: http://snapshot.debian.org/archive/debian-security/$SNAPSHOT
Suites: $SUITE-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
Check-Valid-Until: no
SRC
apt-get -o Acquire::Retries=5 update
DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
    mmdebstrap squashfs-tools cpio xz-utils zstd gzip zip kmod file
exec bash "$here/../desktop/build.sh" "$@"
