#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
for Q in Faded Numb Sugar Happy; do
  "$ADB" $D shell input tap 684 164; sleep 2          # clear
  "$ADB" $D shell input tap 300 164; sleep 1
  "$ADB" $D shell input text "$Q"; sleep 2
  "$ADB" $D shell input keyevent 66; sleep 7
  "$ADB" $D shell input tap 300 373; sleep 8
  "$ADB" $D shell uiautomator dump /sdcard/uq.xml >/dev/null 2>&1
  S=$("$ADB" $D shell "cat /sdcard/uq.xml" | tr '>' '\n' | grep -oE 'text="[^"]+"' | sed -E 's/text="([^"]+)"/\1/' | tail -7 | tr '\n' ' | ')
  echo "[$Q] $S"
done
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
