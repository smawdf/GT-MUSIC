#!/usr/bin/env python3
"""Tiny LX Music UI driver: dump / tap text / toggle by text."""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

ADB = r"D:/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
DEV = "127.0.0.1:5557"


def sh(*args):
    r = subprocess.run([ADB, "-s", DEV, *args], capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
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


def texts(root):
    out = []
    for n in root.iter("node"):
        t = n.get("text")
        c = center(n)
        if t and c:
            out.append((t, c))
    return out


def find(root, needle):
    hits = [(t, c) for t, c in texts(root) if needle in t]
    return hits


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "dump"
    if action == "dump":
        root = dump()
        for t, c in texts(root):
            print(f"{t}\t{c}")
        return 0
    if action in ("tap", "toggle"):
        needle = sys.argv[2]
        max_scroll = int(sys.argv[3]) if len(sys.argv) > 3 else 0
        root = dump()
        hits = find(root, needle)
        scrolled = 0
        while not hits and scrolled < max_scroll:
            sh("shell", "input", "swipe", "360", "1000", "360", "500", "250")
            time.sleep(0.8)
            scrolled += 1
            root = dump()
            if root is not None:
                hits = find(root, needle)
        if not hits:
            print("NOT FOUND")
            return 1
        t, (x, y) = hits[0]
        sh("shell", "input", "tap", str(x), str(y))
        print(f"tapped {t!r} at {x},{y}")
        return 0
    print("unknown action")
    return 2


if __name__ == "__main__":
    sys.exit(main())
