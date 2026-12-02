#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell am force-stop cn.toside.music.mobile; sleep 1
"$ADB" $D shell am start -n cn.toside.music.mobile/.MainActivity >/dev/null 2>&1; sleep 7
"$ADB" $D shell uiautomator dump /sdcard/u9.xml >/dev/null 2>&1
echo "--- start ---"
"$ADB" $D shell "cat /sdcard/u9.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -12
