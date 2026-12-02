#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
cd /d/kaifa/apks
curl -sL -m 30 -o ikun-lx.js "https://gh-proxy.com/https://raw.githubusercontent.com/pdone/lx-music-source/main/ikun/latest.js"
ls -l ikun-lx.js; head -c 120 ikun-lx.js; echo
"$ADB" $D push ikun-lx.js /sdcard/Download/ikun.js
"$ADB" $D shell input tap 43 90; sleep 2
"$ADB" $D shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/u.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -20
