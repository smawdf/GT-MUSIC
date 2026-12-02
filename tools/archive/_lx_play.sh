#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 300 373; sleep 9
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
"$ADB" $D shell uiautomator dump /sdcard/ud.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/ud.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | tail -12
echo "--- tap bottom bar to open detail ---"
"$ADB" $D shell input tap 300 1225; sleep 6
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play_detail.png
