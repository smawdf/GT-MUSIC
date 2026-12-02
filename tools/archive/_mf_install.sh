#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT="/d/kaifa/gt_listen/shots"
export MSYS_NO_PATHCONV=1
URL="https://gh-proxy.com/https://raw.githubusercontent.com/maotoumao/MusicFreePlugins/master/plugins.json"
"$ADB" $D shell input tap 360 1060; sleep 2       # 输入框
"$ADB" $D shell input text "$URL"; sleep 2
"$ADB" $D shell input tap 673 945; sleep 12       # 确认
"$ADB" $D exec-out screencap -p > "$OUT/_mf_installed.png"
"$ADB" $D shell uiautomator dump /sdcard/mf.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/mf.xml" | tr '>' '>\n' | grep -o 'text="[^"]*"[^>]*bounds="[^"]*"' | grep -v 'text=""' | sed 's/class="[^"]*"//;s/package="[^"]*"//;s/ resource-id="[^"]*"//;s/ checkable="[^"]*" checked="[^"]*" enabled="[^"]*" focusable="[^"]*" focused="[^"]*" scrollable="[^"]*" long-clickable="[^"]*" password="[^"]*" selected="[^"]*"//;s/content-desc=""//' | head -20
