#!/usr/bin/python3
"""每次开桌面时、桌面程序起来之前运行（以 desk，在会话总线里）。

家目录在工作盘上、只在第一次从 /etc/skel 建，换了桌面层不会重建，所以升级要做的事放在这里：
第一次（或桌面版本变了）放桌面图标和面板的启动器；缩放档变了就改跟缩放走的几项。主人自己改过的别的设置不动。
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

VERSION = 4
SHARE = Path("/usr/local/share/wscompute")
HOME = Path.home()
STATE = HOME / ".config/wscompute/desktop.json"

# 缩放档 → 面板高度、面板图标、桌面图标、光标、窗口边框主题、文件管理器窗口
SIZES = {
    "96": (40, 24, 48, 24, "Greybird", (900, 600)),
    "120": (48, 32, 64, 32, "Default-hdpi", (1060, 700)),
    "144": (56, 36, 72, 36, "Default-hdpi", (1200, 780)),
}


def log(*words):
    print(*words, file=sys.stderr, flush=True)


def desktop_dir():
    return HOME / ("桌面" if os.environ.get("LANG", "").startswith("zh") else "Desktop")


def remove(path):
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path, ignore_errors=True)
    else:
        try:
            path.unlink()
        except FileNotFoundError:
            pass


def install():
    """第一次，或从旧版桌面升上来。"""
    config = HOME / ".config"
    # 旧版（desktop-v20261127.3 及以前）把面板和窗口管理器的设置复制进了家目录，会盖住现在的默认值
    remove(config / "xfce4/panel")
    for name in ("xfce4-panel", "xfwm4", "xfce4-desktop", "xsettings"):
        remove(config / "xfce4/xfconf/xfce-perchannel-xml" / (name + ".xml"))
    shown = desktop_dir()
    (HOME / "下载").mkdir(exist_ok=True)
    shown.mkdir(exist_ok=True)
    config.mkdir(exist_ok=True)
    (config / "user-dirs.dirs").write_text(
        'XDG_DESKTOP_DIR="$HOME/%s"\nXDG_DOWNLOAD_DIR="$HOME/下载"\n' % shown.name, encoding="utf-8")
    for plugin, name in ((3, "wscompute-browser"), (4, "wscompute-terminal"), (5, "wscompute-files")):
        target = config / "xfce4/panel" / ("launcher-%d" % plugin)
        target.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(SHARE / "apps" / (name + ".desktop"), target / (name + ".desktop"))
    # 桌面图标要是带执行权限的普通文件：没有 gvfs 时，文件管理器这样就认它可信，双击不弹「不受信任」
    for name in ("wscompute-browser", "wscompute-terminal"):
        icon = shown / (name + ".desktop")
        remove(icon)
        shutil.copyfile(SHARE / "apps" / (name + ".desktop"), icon)
        icon.chmod(0o755)
    shutil.copyfile(SHARE / "desk-note.txt", shown / "使用说明.txt")


def xfconf(channel, prop, kind, value):
    r = subprocess.run(["xfconf-query", "-c", channel, "-p", prop, "--create", "-t", kind, "-s", str(value)],
                       capture_output=True, text=True, timeout=20)
    if r.returncode:
        log("设置没有写上:", channel, prop, r.stderr.strip()[:160])


def scale(dpi):
    panel, panel_icon, icon, cursor, frame, window = SIZES[dpi]
    xfconf("xsettings", "/Xft/DPI", "int", dpi)
    xfconf("xsettings", "/Gtk/CursorThemeSize", "int", cursor)
    xfconf("xfce4-panel", "/panels/panel-1/size", "uint", panel)
    xfconf("xfce4-panel", "/panels/panel-1/icon-size", "uint", panel_icon)
    xfconf("xfce4-desktop", "/desktop-icons/icon-size", "uint", icon)
    xfconf("xfwm4", "/general/theme", "string", frame)
    xfconf("thunar", "/last-window-width", "int", window[0])
    xfconf("thunar", "/last-window-height", "int", window[1])


def main():
    dpi = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] in SIZES else "96"
    try:
        state = json.loads(STATE.read_text(encoding="utf-8"))
        version, old = int(state.get("version", 0)), str(state.get("dpi", ""))
    except (OSError, ValueError, TypeError, AttributeError):
        version, old = 0, ""
    if version < VERSION:
        install()
    if version < VERSION or old != dpi:
        scale(dpi)
    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(json.dumps({"version": VERSION, "dpi": dpi}), encoding="utf-8")


if __name__ == "__main__":
    main()
