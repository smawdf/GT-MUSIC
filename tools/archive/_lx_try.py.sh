#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
try() {
  echo "=== try y=$1 ==="
  "$ADB" $D shell input tap 300 $1; sleep 7
  "$ADB" $D shell uiautomator dump /sdcard/ut.xml >/dev/null 2>&1
  "$ADB" $D shell "cat /sdcard/ut.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"' | sed -E 's/text="([^"]+)"/\1/' | tail -6 | tr '\n' ' | '
  echo
}
try 468
try 765
try 1063
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
