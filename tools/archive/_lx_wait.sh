#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
sleep 12
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play2.png
"$ADB" $D shell input tap 677 1218; sleep 4
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play3.png
echo ok
