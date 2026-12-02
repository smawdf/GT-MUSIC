#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT="/d/kaifa/gt_listen/shots"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 300 1225; sleep 5     # 底部条 → 播放页
"$ADB" $D exec-out screencap -p > "$OUT/_mf_player.png"
echo ok
