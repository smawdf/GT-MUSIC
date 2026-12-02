#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
"$ADB" $D shell input tap 99 868; sleep 2
"$ADB" $D shell am force-stop cn.toside.music.mobile; sleep 1
"$ADB" $D shell am start -n cn.toside.music.mobile/.MainActivity >/dev/null 2>&1; sleep 7
"$ADB" $D shell input tap 43 90; sleep 2
python tools/lx_ui.py tap "搜索"; sleep 3
"$ADB" $D shell input tap 300 164; sleep 1
"$ADB" $D shell input text "Hello"; sleep 2
"$ADB" $D shell input keyevent 66; sleep 9
echo "--- results ---"; python tools/lx_ui.py dump | sed -n '1,10p'
"$ADB" $D shell input tap 300 373; sleep 10
echo "--- play ---"; python tools/lx_ui.py dump | tail -5
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
