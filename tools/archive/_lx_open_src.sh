#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
for i in 1 2 3 4 5 6 7 8 9; do "$ADB" $D shell input swipe 360 300 360 1100 250; done
sleep 1
for step in 0 1 2 3 4 5 6 7 8 9 10; do
  "$ADB" $D shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
  B=$("$ADB" $D shell "cat /sdcard/u.xml" | tr '>' '\n' | grep -oE 'text="自定义源管理"[^>]*bounds="[^"]*"' | sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\].*/\1 \2 \3 \4/')
  if [ -n "$B" ]; then
    set -- $B; CX=$(( ($1+$3)/2 )); CY=$(( ($2+$4)/2 ))
    echo "found at $CX $CY (step $step)"
    "$ADB" $D shell input tap $CX $CY; sleep 3
    "$ADB" $D shell uiautomator dump /sdcard/u2.xml >/dev/null 2>&1
    "$ADB" $D shell "cat /sdcard/u2.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/' | head -20
    exit 0
  fi
  "$ADB" $D shell input swipe 360 1000 360 500 250; sleep 1
done
echo "not found"
