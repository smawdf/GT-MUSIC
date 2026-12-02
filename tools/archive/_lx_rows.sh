#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
python tools/lx_ui.py tap "关闭"; sleep 2
echo "--- settings source rows ---"
python tools/lx_ui.py dump | grep -E 'v[0-9]+(\.[0-9]+)*\s*$|长青|独家|ikun|Huibq|野草' | head -12
