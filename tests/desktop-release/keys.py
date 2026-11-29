"""RFB 3.8 client drives a throwaway page using only ordinary key and pointer events."""
import os
import socket
import struct
import time
from pathlib import Path
from urllib.parse import quote

log = Path("/tmp/keys-http.log")


def wait_for(text, seconds=30):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        if text in log.read_text(errors="replace"):
            return
        time.sleep(.1)
    raise TimeoutError(text)


def seen(tab, value):
    wait_for("GET /?seen=" + quote(tab + ":" + value, safe="") + " HTTP/")
    print(f"DOM tab {tab}: {value}")


def read_exact(f, n):
    data = f.read(n)
    if len(data) != n:
        raise EOFError("VNC disconnected")
    return data


wait_for("Serving HTTP")
with socket.socket(socket.AF_UNIX) as sock:
    sock.settimeout(10)
    sock.connect("/run/desk/vnc.sock")
    buf = sock.makefile("rb")
    assert read_exact(buf, 12) == b"RFB 003.008\n"
    sock.sendall(b"RFB 003.008\n")
    assert 1 in read_exact(buf, read_exact(buf, 1)[0])
    sock.sendall(b"\x01")
    assert read_exact(buf, 4) == bytes(4)
    sock.sendall(b"\x01")
    read_exact(buf, 20)
    read_exact(buf, struct.unpack(">I", read_exact(buf, 4))[0])
    for tab in ("1", "2"):
        fd = os.open("/run/desk/open-url", os.O_WRONLY | os.O_NONBLOCK)
        with os.fdopen(fd, "w") as fifo:
            print("http://127.0.0.1:3049/?tab=" + tab, file=fifo)
        seen(tab, "loaded")
    for mask in (1, 0):
        sock.sendall(struct.pack(">BBHH", 5, mask, 400, 400))
    seen("2", "focused")

    def key(symbol, down):
        sock.sendall(struct.pack(">BB2xI", 4, down, symbol))
        time.sleep(.04)

    def press(c):
        key(ord(c), True)
        key(ord(c), False)

    for c in "abc":
        press(c)
    seen("2", "abc")
    key(0xffe3, True)
    press(" ")
    key(0xffe3, False)
    time.sleep(.3)
    for c in "nihao":
        press(c)
    time.sleep(.5)
    press(" ")
    seen("2", "abc你好")
