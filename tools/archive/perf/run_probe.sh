#!/usr/bin/env bash
# 一次性：抓 PROBE 帧耗时（展开/收起各两次）
set -u
export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=${1:-127.0.0.1:5555}
OUT=${2:-D:/kaifa/gt_listen/shots/probe_run2.txt}
$ADB -s $D logcat -c
$ADB -s $D logcat -s flutter:I > "$OUT" 2>&1 &
LP=$!
sleep 1
for i in 1 2; do
  $ADB -s $D shell input tap 700 1540
  sleep 4
  $ADB -s $D shell input swipe 720 200 720 1700 300
  sleep 4
done
sleep 1
kill $LP 2>/dev/null
wait $LP 2>/dev/null
wc -l "$OUT"