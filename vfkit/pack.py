#!/usr/bin/env python3
"""把官方 vfkit 原样打成本地算力站下载用的 ZIP（envBuilder 设计 30 十七·3）。

Intel Mac 的 ③ 用 macOS 自带的虚拟化框架开 Linux 虚拟机，开机的程序是 Red Hat 的 vfkit
（Apache-2.0，带官方签名和虚拟化权限）。这里只核对官方发布的固定哈希、不改动程序，
连同许可证打成一个 ZIP。同样的输入，打两次逐字节一样。

用法：
  pack.py --urls                     打印要下载的两个地址（vfkit、LICENSE）
  pack.py <下载目录> <输出目录> <版本>   下载目录里放 vfkit 和 LICENSE
"""
import hashlib
import sys
import zipfile
from pathlib import Path

VFKIT_VERSION = "v0.6.4"
SOURCES = {
    "vfkit": (f"https://github.com/crc-org/vfkit/releases/download/{VFKIT_VERSION}/vfkit",
              "0ed83fc8ca7aa708598835480dba1362406aa7cd1dab3b27464eb76327d9652d", 66431936),
    "LICENSE": (f"https://raw.githubusercontent.com/crc-org/vfkit/{VFKIT_VERSION}/LICENSE",
                "5f5e4630cc08816eca34d970ec6d3420f752f399bbcc4badab5b3435c1807e6b", 10765),
}


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def pinned(src, name):
    url, digest, size = SOURCES[name]
    data = (src / name).read_bytes()
    if len(data) != size or sha256(data) != digest:
        raise SystemExit(f"{name} 和固定的官方版本不一致（{url}）")
    return data


def pack(src, out, version):
    vfkit, license_text = pinned(src, "vfkit"), pinned(src, "LICENSE")
    info = "".join([
        f"本地算力站 Intel Mac 虚拟机启动程序 {version}\n",
        f"vfkit {VFKIT_VERSION}，Red Hat 官方发布的通用二进制，原样未改动，保留官方签名。\n",
        f"来源：{SOURCES['vfkit'][0]}\n",
        f"许可证：Apache-2.0，{SOURCES['LICENSE'][0]}\n",
        "源码：https://github.com/crc-org/vfkit/tree/" + VFKIT_VERSION + "\n",
    ]).encode()
    members = [("BUILDINFO.txt", info, 0o644), ("LICENSE.txt", license_text, 0o644), ("vfkit", vfkit, 0o755)]
    sums = "".join(f"{sha256(data)}  {name}\n" for name, data, _ in members).encode()
    members.append(("SHA256SUMS", sums, 0o644))
    out.mkdir(parents=True, exist_ok=True)
    path = out / f"{version}-macos.zip"
    with zipfile.ZipFile(path, "w") as z:
        for name, data, mode in members:
            entry = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = (0o100000 | mode) << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(entry, data, compresslevel=9)
    data = path.read_bytes()
    (out / "SHA256SUMS").write_text(f"{sha256(data)}  {path.name}\n")
    print(f"{path.name} {len(data)} {sha256(data)}")
    for name, data, _ in members:
        print(f"  {name} {len(data)} {sha256(data)}")


def main(argv):
    if argv == ["--urls"]:
        for name, (url, _, _) in SOURCES.items():
            print(name, url)
        return
    if len(argv) != 3 or not argv[2].startswith("vfkit-"):
        raise SystemExit(__doc__)
    pack(Path(argv[0]), Path(argv[1]), argv[2])


if __name__ == "__main__":
    main(sys.argv[1:])
