#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input keyevent 4; sleep 1
"$ADB" $D shell input tap 300 164; sleep 1
"$ADB" $D shell input text "Hello"; sleep 1
"$ADB" $D shell input tap 684 164; sleep 6
"$ADB" $D shell uiautomator dump /sdcard/u8.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/u8.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -26
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_search.png
