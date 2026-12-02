#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
"$ADB" $D shell input tap 99 568; sleep 2
python tools/lx_ui.py dump | sed -n '25,45p'
"$ADB" $D shell input keyevent 4; sleep 2
"$ADB" $D shell input tap 300 164; sleep 1
"$ADB" $D shell input text "Hello"; sleep 2
"$ADB" $D shell input keyevent 66; sleep 8
"$ADB" $D shell input tap 300 373; sleep 9
echo "--- play ---"; python tools/lx_ui.py dump | tail -6
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
