#!/usr/bin/env python3
"""Package a self-contained Intel or Apple silicon macOS CLI for the pc tool registry."""
import argparse
import hashlib
from pathlib import Path
import struct
import zipfile


def verify_macho(binary):
    # mach_header_64, CPU_TYPE_X86_64 or CPU_TYPE_ARM64, MH_EXECUTE.
    magic, cpu, _, filetype, count, size, _, _ = struct.unpack_from("<8I", binary)
    if (magic, filetype) != (0xFEEDFACF, 2) or cpu not in (0x01000007, 0x0100000C):
        raise ValueError("expected a thin Intel or Apple silicon macOS executable")
    signed = False
    pos, end = 32, 32 + size
    if end > len(binary):
        raise ValueError("truncated Mach-O header")
    for _ in range(count):
        cmd, length = struct.unpack_from("<2I", binary, pos)
        if length < 8 or pos + length > end:
            raise ValueError("invalid Mach-O load command")
        # LC_LOAD_DYLIB, LOAD_WEAK_DYLIB, REEXPORT_DYLIB, LAZY_LOAD_DYLIB, LOAD_UPWARD_DYLIB.
        if cmd in (0xC, 0x80000018, 0x8000001F, 0x20, 0x80000023):
            offset, = struct.unpack_from("<I", binary, pos + 8)
            if not 24 <= offset < length:
                raise ValueError("invalid dylib name")
            name = binary[pos + offset:pos + length].split(b"\0")[0].decode()
            if not name.startswith(("/usr/lib/", "/System/Library/")) or ".." in Path(name).parts:
                raise ValueError(f"additional runtime dependency: {name}")
        signed |= cmd == 0x1D  # LC_CODE_SIGNATURE
        pos += length
    if pos != end:
        raise ValueError("inconsistent Mach-O load command count")
    # Apple silicon kills unsigned arm64 code; the linker's ad-hoc signature is enough.
    if cpu == 0x0100000C and not signed:
        raise ValueError("Apple silicon executable has no code signature")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    binary = args.binary.read_bytes()
    verify_macho(binary)
    entry = zipfile.ZipInfo(args.binary.name, (1980, 1, 1, 0, 0, 0))
    entry.create_system = 3
    entry.external_attr = 0o100644 << 16
    with zipfile.ZipFile(args.archive, "w") as output:
        output.writestr(entry, binary, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)
    package = args.archive.read_bytes()
    for path, data in ((args.binary, binary), (args.archive, package)):
        print(hashlib.sha256(data).hexdigest(), len(data), path.name)


if __name__ == "__main__":
    main()
