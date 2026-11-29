"""RFB 3.8 client drives a throwaway page using only ordinary key and pointer events."""
import os
import socket
import struct
import subprocess
import time
from pathlib import Path
from urllib.parse import quote

log = Path("/tmp/keys-http.log")


def wait_for(text, seconds=30, start=0):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        if text in log.read_text(errors="replace")[start:]:
            return
        time.sleep(.1)
    raise TimeoutError(text)


def seen(tab, value, start=0):
    wait_for("GET /?seen=" + quote(tab + ":" + value, safe="") + " HTTP/", start=start)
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
    def navigate(tab):
        with open("/run/desk/open-url", "w") as fifo:
            print("http://127.0.0.1:3049/?tab=" + tab, file=fifo)
        seen(tab, "loaded")

    for tab in ("1", "2"):
        navigate(tab)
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

    key(0xffe3, True)
    press(" ")
    key(0xffe3, False)
    for c in "xyz":
        press(c)
    seen("2", "abc你好xyz")

    def shortcut(number):
        key(0xffe3, True)
        press(number)
        key(0xffe3, False)
        time.sleep(.4)

    def foreground(tab):
        seen(tab, "foreground", start=len(log.read_text(errors="replace")))

    # The initial smoke used one blank tab and two URLs; we added two above.
    # Ctrl+6 must do nothing. A rogue sixth tab would take focus from tab four.
    time.sleep(12)
    foreground("2")
    shortcut("4")
    foreground("1")
    shortcut("6")
    foreground("1")
    shortcut("5")
    foreground("2")
    shortcut("9")
    foreground("2")
    print("five tabs, latest URL remains foreground")
    subprocess.run(["python3", "/run/desk-test/usr/local/lib/wscompute/rfbshot.py",
                    "/run/desk/vnc.sock", "/tmp/typed.png"], check=True, timeout=30)

    def owner():
        try:
            return int(os.readlink("/home/desk/.config/chromium/SingletonLock").rsplit("-", 1)[1])
        except (FileNotFoundError, ValueError):
            return None

    def new_browser(previous):
        end = time.monotonic() + 25
        while time.monotonic() < end:
            current = owner()
            if current and current != previous:
                try:
                    fd = os.open("/run/desk/open-url", os.O_WRONLY | os.O_NONBLOCK)
                    os.close(fd)
                    return current
                except OSError:
                    pass
            time.sleep(.15)
        raise TimeoutError("browser did not reopen")

    pid = owner()
    assert pid
    key(0xffe3, True)
    key(0xffe1, True)
    press("W")
    key(0xffe1, False)
    key(0xffe3, False)
    pid = new_browser(pid)
    navigate("reopened")
    os.kill(pid, 9)
    new_browser(pid)
    navigate("recovered")
    foreground("recovered")
    print("navigation recovered after last window closed and after primary process exited")
