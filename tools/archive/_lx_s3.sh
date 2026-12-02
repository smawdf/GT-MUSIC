#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
"$ADB" $D shell input tap 417 164; sleep 2
"$ADB" $D shell input text "Hello"; sleep 2
"$ADB" $D shell input keyevent 66; sleep 10
echo "--- results ---"; python tools/lx_ui.py dump | sed -n '1,12p'
