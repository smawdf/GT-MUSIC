#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
sleep 20
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play4.png
"$ADB" $D shell uiautomator dump /sdcard/w.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/w.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"' | sed -E 's/text="([^"]+)"/\1/' | tail -6 | tr '\n' ' | '
