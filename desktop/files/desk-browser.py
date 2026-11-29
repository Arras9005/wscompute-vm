#!/usr/bin/python3
"""Drive one visible desk Chromium using its inherited DevTools pipes. No TCP listener."""
import fcntl
import json
import os
from pathlib import Path
import select
import signal
import sys
import time

PROFILE = Path.home() / ".config/chromium"
FIFO = "/run/desk/open-url"
MAX_URL = 4096


def profile_owner():
    """A stale profile link after shutdown is not a running browser."""
    try:
        pid = int(os.readlink(PROFILE / "SingletonLock").rsplit("-", 1)[1])
        return pid if os.readlink(f"/proc/{pid}/exe") == "/usr/lib/chromium/chromium" else None
    except (OSError, ValueError, IndexError):
        return None


class Disconnected(Exception):
    pass


class CommandError(Exception):
    pass


class BrowserPipe:
    def __init__(self, command, reply):
        self.command = command
        self.reply = reply
        self.seq = 0
        self.buf = bytearray()

    def receive(self):
        while True:
            pos = self.buf.find(0)
            if pos >= 0:
                packet = bytes(self.buf[:pos])
                del self.buf[:pos + 1]
                return json.loads(packet)
            data = os.read(self.reply, 65536)
            if not data:
                raise Disconnected()
            self.buf.extend(data)

    def call(self, method, **params):
        self.seq += 1
        data = json.dumps(dict(id=self.seq, method=method, params=params)).encode() + b"\0"
        try:
            with memoryview(data) as buf:
                offset = 0
                while offset < len(buf):
                    offset += os.write(self.command, buf[offset:])
        except BrokenPipeError:
            raise Disconnected() from None
        while True:
            reply = self.receive()
            if reply.get("id") == self.seq:
                if "error" in reply:
                    raise CommandError(method + ": " + str(reply["error"].get("code")))
                return reply["result"]

    def open(self, url):
        target = self.call("Target.createTarget", url=url, background=False)
        # The owner may close this tab between creation and activation.
        try:
            self.call("Target.activateTarget", targetId=target["targetId"])
        except CommandError:
            pass

    def ready(self):
        while True:
            for t in self.call("Target.getTargets")["targetInfos"]:
                if t["type"] == "page":
                    try:
                        window = self.call("Browser.getWindowForTarget", targetId=t["targetId"])
                    except CommandError:
                        continue
                    if isinstance(window.get("windowId"), int):
                        return
            time.sleep(.2)


def run_browser(scale, initial, pending):
    # Keep the original desk profile. Chromium disallows debugging its default
    # profile; CHROME_CONFIG_HOME changes only Chromium's default path calculation.
    env = dict(os.environ, CHROME_CONFIG_HOME=str(Path.home() / ".config/wscompute-default"))
    read_command, write_command = os.pipe()
    read_reply, write_reply = os.pipe()
    # If read_command already happens to be 3, dup2(3,3) leaves CLOEXEC
    # unchanged on some libc implementations. Use unambiguous source FDs.
    child_in = fcntl.fcntl(read_command, fcntl.F_DUPFD_CLOEXEC, 10)
    child_out = fcntl.fcntl(write_reply, fcntl.F_DUPFD_CLOEXEC, 10)
    actions = [(os.POSIX_SPAWN_DUP2, child_in, 3), (os.POSIX_SPAWN_DUP2, child_out, 4)]
    try:
        proc = os.posix_spawn("/usr/bin/chromium", ["chromium", "--remote-debugging-pipe",
            "--user-data-dir=" + str(PROFILE), "--no-first-run", "--no-default-browser-check",
            "--password-store=basic", "--start-maximized", "--force-device-scale-factor=" + scale,
            initial], env, file_actions=actions)
    finally:
        for fd in (read_command, write_reply, child_in, child_out):
            os.close(fd)
    try:
        browser = BrowserPipe(write_command, read_reply)
        browser.ready()
        with os.fdopen(os.open(FIFO, os.O_RDWR | os.O_NONBLOCK), "rb", buffering=0) as fifo:
            partial = b""
            while True:
                while pending:
                    try:
                        browser.open(pending[0])
                    except CommandError as err:
                        print("桌面未能打开此标签:", err, file=sys.stderr, flush=True)
                    pending.pop(0)
                ready, _, _ = select.select([read_reply, fifo], [], [])
                if read_reply in ready:
                    browser.receive()  # Includes EOF after the last browser window closes.
                if fifo in ready:
                    partial += os.read(fifo.fileno(), 65536)
                    *records, partial = partial.split(b"\n")
                    for item in records:
                        if len(item) < MAX_URL and item.startswith((b"http://", b"https://")):
                            pending.append(item.decode("utf-8"))
    except Disconnected:
        pass
    except BaseException:
        # An unexpected controller failure must not wait on a live browser
        # indefinitely. Kill only the child we started in this desk session.
        try:
            os.kill(proc, signal.SIGTERM)
        except ProcessLookupError:
            pass
        raise
    finally:
        os.close(write_command)
        os.close(read_reply)
        os.waitpid(proc, 0)


def main():
    scale, initial = sys.argv[1:]
    pending = []
    while True:
        # An already-live profile can take a little time to finish on restart.
        # Do not send it a launch URL or remove its singleton files.
        while profile_owner() is not None:
            time.sleep(.5)
        try:
            run_browser(scale, initial, pending)
        except (OSError, CommandError, ValueError) as err:
            print("桌面浏览器:", type(err).__name__, str(err)[:160], file=sys.stderr, flush=True)
        initial = "about:blank"
        time.sleep(1)


if __name__ == "__main__":
    main()
