#!/usr/bin/env python3
# 经 Xvnc 的套接字文件取一张整屏截图存成 PNG（只给开机核对用）。走的就是算力站正式版要连的那个套接字。
# 用法：rfbshot.py <vnc.sock> <输出.png>；打印「宽x高」
import socket, struct, sys, zlib

def recv(s, n):
    b = b''
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError('连接断了')
        b += c
    return b

s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
if not recv(s, 12).startswith(b'RFB 003.'):
    raise SystemExit('不是 RFB')
s.sendall(b'RFB 003.008\n')
n = recv(s, 1)[0]
if n == 0:
    raise SystemExit('服务器拒绝：' + recv(s, struct.unpack('>I', recv(s, 4))[0]).decode(errors='replace'))
if 1 not in recv(s, n):
    raise SystemExit('没有「无认证」')
s.sendall(b'\x01')
if struct.unpack('>I', recv(s, 4))[0] != 0:
    raise SystemExit('握手失败')
s.sendall(b'\x01')
w, h = struct.unpack('>HH', recv(s, 4))
recv(s, 16)
recv(s, struct.unpack('>I', recv(s, 4))[0])
# 32 位、小端、红在第 16 位
s.sendall(struct.pack('>B3xBBBBHHHBBB3x', 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))
s.sendall(struct.pack('>BxHi', 2, 1, 0))
s.sendall(struct.pack('>BBHHHH', 3, 0, 0, 0, w, h))
fb = bytearray(w * h * 4)
got = 0
while got < w * h:
    t = recv(s, 1)[0]
    if t != 0:
        raise SystemExit('意外的消息 %d' % t)
    recv(s, 1)
    for _ in range(struct.unpack('>H', recv(s, 2))[0]):
        x, y, rw, rh, enc = struct.unpack('>HHHHi', recv(s, 12))
        if enc != 0:
            raise SystemExit('意外的编码 %d' % enc)
        data = recv(s, rw * rh * 4)
        for row in range(rh):
            o = ((y + row) * w + x) * 4
            fb[o:o + rw * 4] = data[row * rw * 4:(row + 1) * rw * 4]
        got += rw * rh
raw = bytearray()
for y in range(h):
    raw.append(0)
    line = fb[y * w * 4:(y + 1) * w * 4]
    rgb = bytearray(w * 3)
    rgb[0::3] = line[2::4]
    rgb[1::3] = line[1::4]
    rgb[2::3] = line[0::4]
    raw += rgb
def chunk(k, d):
    return struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d) & 0xffffffff)
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + \
      chunk(b'IDAT', zlib.compress(bytes(raw), 6)) + chunk(b'IEND', b'')
open(sys.argv[2], 'wb').write(png)
print('%dx%d' % (w, h))
