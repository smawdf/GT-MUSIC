#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 154 809; sleep 5
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
"$ADB" $D shell uiautomator dump /sdcard/ue.xml >/dev/null 2>&1
echo "--- after dismiss ---"
"$ADB" $D shell "cat /sdcard/ue.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | tail -10
"$ADB" $D shell input tap 300 1225; sleep 6
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play_detail.png
"$ADB" $D shell uiautomator dump /sdcard/uf.xml >/dev/null 2>&1
echo "--- detail ---"
"$ADB" $D shell "cat /sdcard/uf.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -14
