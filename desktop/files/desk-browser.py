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
# 桌面图标、菜单没带网址时发这一行，开一个起始页
NEW_WINDOW = "new-window"
START = "file:///usr/local/share/wscompute/start.html"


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

    def call(self, method, session=None, **params):
        self.seq += 1
        packet = dict(id=self.seq, method=method, params=params)
        if session is not None:
            packet["sessionId"] = session
        data = json.dumps(packet).encode() + b"\0"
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

    def open(self, url, initial=None):
        target = initial
        if target is None:
            target = self.call("Target.createTarget", url="about:blank", newWindow=url == NEW_WINDOW,
                               background=False)["targetId"]
        # A window can exist before its renderer has started. Navigate only
        # after this particular tab answers on Chromium's inherited pipe.
        session = self.call("Target.attachToTarget", targetId=target, flatten=True)["sessionId"]
        try:
            self.call("Runtime.evaluate", session=session, expression="document.readyState")
            self.call("Page.navigate", session=session, url=START if url == NEW_WINDOW else url)
        finally:
            try:
                self.call("Target.detachFromTarget", sessionId=session)
            except CommandError:
                pass
        # The owner may close this tab between creation and activation.
        try:
            self.call("Target.activateTarget", targetId=target)
        except CommandError:
            pass

    def ready(self):
        """等浏览器的窗口出来，返回里面那个页面的编号。"""
        while True:
            for t in self.call("Target.getTargets")["targetInfos"]:
                if t["type"] == "page":
                    try:
                        window = self.call("Browser.getWindowForTarget", targetId=t["targetId"])
                    except CommandError:
                        continue
                    if isinstance(window.get("windowId"), int):
                        return t["targetId"]
            time.sleep(.2)


class Requests:
    """vm-agent（pc vm 打开）和桌面上的图标往同一个管道写网址，一行一个。读端一直开着：
    浏览器没在运行时写进来的也收得到，收到后再启动浏览器。"""

    def __init__(self, path):
        self.fifo = os.fdopen(os.open(path, os.O_RDWR | os.O_NONBLOCK), "rb", buffering=0)
        self.partial = b""
        self.pending = []

    def fileno(self):
        return self.fifo.fileno()

    def read(self):
        data = os.read(self.fileno(), 65536)
        self.partial += data
        *records, self.partial = self.partial.split(b"\n")
        if len(self.partial) >= MAX_URL:
            self.partial = b""
        for item in records:
            if item == NEW_WINDOW.encode():
                self.pending.append(NEW_WINDOW)
            elif len(item) < MAX_URL and item.startswith((b"http://", b"https://", b"file://")):
                try:
                    self.pending.append(item.decode("utf-8"))
                except UnicodeDecodeError:
                    pass

    def wait(self, timeout=None):
        if select.select([self], [], [], timeout)[0]:
            self.read()


def run_browser(scale, requests):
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
            "about:blank"], env, file_actions=actions)
    finally:
        for fd in (read_command, write_reply, child_in, child_out):
            os.close(fd)
    try:
        browser = BrowserPipe(write_command, read_reply)
        # 网址一律等浏览器就绪后从管道送：直接放进启动参数时，慢机器上第一页可能一直空白、没发出请求
        blank = browser.ready()
        while True:
            while requests.pending:
                url = requests.pending[0]
                try:
                    # 第一个网址开在启动时那个最大化的窗口里，开成了就关掉空白页
                    browser.open(url, initial=blank)
                except CommandError as err:
                    print("桌面未能打开此标签:", err, file=sys.stderr, flush=True)
                blank = None
                requests.pending.pop(0)
            ready, _, _ = select.select([read_reply, requests], [], [])
            if read_reply in ready:
                browser.receive()  # Includes EOF after the last browser window closes.
            if requests in ready:
                requests.read()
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
    requests = Requests(FIFO)
    if initial != "about:blank":
        requests.pending.append(initial)
    while True:
        # 浏览器没开着时只等请求：关掉浏览器以后桌面还在，点图标或有网址来时再开
        while not requests.pending:
            requests.wait()
        # An already-live profile can take a little time to finish on restart.
        # Do not send it a launch URL or remove its singleton files.
        while profile_owner() is not None:
            requests.wait(.5)
        try:
            run_browser(scale, requests)
        except (OSError, CommandError, ValueError) as err:
            print("桌面浏览器:", type(err).__name__, str(err)[:160], file=sys.stderr, flush=True)
            time.sleep(1)


if __name__ == "__main__":
    main()
