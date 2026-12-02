#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 160 352; sleep 3
"$ADB" $D shell input tap 417 164; sleep 2
"$ADB" $D shell input text "Hello"; sleep 2
"$ADB" $D shell input keyevent 66; sleep 10
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_search.png
"$ADB" $D shell input tap 300 373; sleep 10
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
echo done
