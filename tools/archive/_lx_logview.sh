#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
"$ADB" $D shell input tap 43 90; sleep 2
python tools/lx_ui.py tap "设置"; sleep 3
python tools/lx_ui.py tap "查看日志" 16; sleep 4
echo "--- log window ---"
python tools/lx_ui.py dump | head -30
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_log.png
