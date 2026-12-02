#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 205 841; sleep 2
"$ADB" $D shell uiautomator dump /sdcard/u6.xml >/dev/null 2>&1
echo "--- after close ---"
"$ADB" $D shell "cat /sdcard/u6.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -10
"$ADB" $D shell input keyevent 4; sleep 2
"$ADB" $D shell input tap 43 90; sleep 2
"$ADB" $D shell uiautomator dump /sdcard/u7.xml >/dev/null 2>&1
echo "--- drawer ---"
"$ADB" $D shell "cat /sdcard/u7.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -10
