#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
URL="https://gh-proxy.com/https://raw.githubusercontent.com/pdone/lx-music-source/main/ikun/latest.js"
"$ADB" $D shell input tap 360 624; sleep 1
"$ADB" $D shell input text "$URL"; sleep 2
"$ADB" $D shell input tap 505 737; sleep 6
"$ADB" $D shell uiautomator dump /sdcard/u5.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/u5.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -24
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_import_now.png
