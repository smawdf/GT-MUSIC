#!/usr/bin/env python3
"""Import an LX Music custom source over the network via UI automation."""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

ADB = r"D:/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
DEV = "127.0.0.1:5557"


def sh(*args, capture=True):
    cmd = [ADB, "-s", DEV, *args]
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    return r.stdout or ""


def dump():
    for _ in range(3):
        sh("shell", "uiautomator", "dump", "/sdcard/d.xml")
        raw = sh("shell", "cat", "/sdcard/d.xml")
        i = raw.find("<?xml")
        if i >= 0:
            try:
                return ET.fromstring(raw[i:])
            except ET.ParseError:
                pass
        time.sleep(0.5)
    return None


def center(node):
    m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
    if not m:
        return None
    x1, y1, x2, y2 = map(int, m.groups())
    return (x1 + x2) // 2, (y1 + y2) // 2


def nodes(root, text=None, cls=None):
    out = []
    for n in root.iter("node"):
        if text is not None and n.get("text") != text:
            continue
        if cls is not None and n.get("class") != cls:
            continue
        if center(n):
            out.append(n)
    return out


def tap_xy(x, y):
    sh("shell", "input", "tap", str(x), str(y))


def tap_text(root, text):
    n = nodes(root, text=text)
    if not n:
        return False
    x, y = center(n[0])
    tap_xy(x, y)
    return True


def scroll_until(text, tries=10):
    for _ in range(tries):
        root = dump()
        if root is not None and nodes(root, text=text):
            return root
        sh("shell", "input", "swipe", "360", "1000", "360", "500", "250")
        time.sleep(0.8)
    return None


def main(url):
    sh("shell", "am", "force-stop", "cn.toside.music.mobile")
    time.sleep(1)
    sh("shell", "am", "start", "-n", "cn.toside.music.mobile/.MainActivity")
    time.sleep(6)
    tap_xy(43, 90)
    time.sleep(2)
    tap_xy(140, 704)
    time.sleep(3)
    for _ in range(9):
        sh("shell", "input", "swipe", "360", "300", "360", "1100", "250")
    time.sleep(1)
    root = scroll_until("自定义源管理")
    if root is None:
        print("FAIL: 自定义源管理 not found")
        return 1
    tap_text(root, "自定义源管理")
    time.sleep(3)

    root = dump()
    if not tap_text(root, "导入"):
        print("FAIL: 导入 button missing")
        return 1
    time.sleep(3)
    root = dump()
    if not tap_text(root, "在线导入"):
        print("FAIL: 在线导入 option missing")
        return 1
    time.sleep(3)

    root = dump()
    edits = nodes(root, cls="android.widget.EditText")
    if not edits:
        print("FAIL: url field missing")
        return 1
    x, y = center(edits[0])
    tap_xy(x, y)
    time.sleep(1)
    sh("shell", "input", "text", url)
    time.sleep(2)

    root = dump()
    btns = [n for n in nodes(root, cls="android.widget.TextView") if center(n)[1] > 600]
    if len(btns) < 2:
        print("FAIL: confirm button missing")
        return 1
    btns.sort(key=lambda n: center(n)[0])
    x, y = center(btns[-1])
    tap_xy(x, y)
    time.sleep(15)

    root = dump()
    listing = [n.get("text") for n in nodes(root) if n.get("text")]
    print("LISTING:", " | ".join(listing).encode("utf-8", "replace").decode("utf-8"))
    if root is not None:
        tap_text(root, "关闭")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
