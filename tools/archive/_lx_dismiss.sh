#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 600 600; sleep 3
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_state.png
"$ADB" $D shell "cat /sdcard/d.xml" >/dev/null 2>&1
echo ok
