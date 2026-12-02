#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 300 164; sleep 2
"$ADB" $D shell input text "Hello"; sleep 2
"$ADB" $D shell uiautomator dump /sdcard/ua.xml >/dev/null 2>&1
echo "--- typed ---"
"$ADB" $D shell "cat /sdcard/ua.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -12
"$ADB" $D shell input tap 684 164; sleep 7
"$ADB" $D shell uiautomator dump /sdcard/ub.xml >/dev/null 2>&1
echo "--- results ---"
"$ADB" $D shell "cat /sdcard/ub.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -26
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_search.png
