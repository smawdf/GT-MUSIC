#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
for i in 1 2 3 4 5 6; do
  "$ADB" $D shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
  T=$("$ADB" $D shell "cat /sdcard/u.xml" | tr '>' '\n' | grep -oE 'text="[^"]*自定义源[^"]*"[^>]*bounds="[^"]*"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/')
  if [ -n "$T" ]; then echo "FOUND: $T"; break; fi
  "$ADB" $D shell input swipe 360 1000 360 350 300; sleep 1
done
