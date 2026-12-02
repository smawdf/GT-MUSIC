#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
for i in 1 2 3 4 5 6 7 8; do "$ADB" $D shell input swipe 360 300 360 1100 250; done
sleep 1
for step in 0 1 2 3 4 5 6 7 8 9 10 11; do
  "$ADB" $D shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
  L=$("$ADB" $D shell "cat /sdcard/u.xml" | tr '>' '\n' | grep -oE 'text="[^"]*源[^"]*"[^>]*bounds="[^"]*"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | tr '\n' ' | ')
  echo "[$step] $L"
  "$ADB" $D shell input swipe 360 1000 360 500 250; sleep 1
done
