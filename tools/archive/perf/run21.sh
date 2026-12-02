#!/usr/bin/env bash
set -u
export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=${1:-$($ADB devices | awk 'NR>1 && $2=="device"{print $1; exit}')}
OUT=${2:-D:/kaifa/gt_listen/tools/archive/perf/run21.txt}
$ADB -s "$D" logcat -c
for i in 1 2 3 4; do
  $ADB -s "$D" shell input tap 700 1540
  sleep 4
  $ADB -s "$D" shell input keyevent 4
  sleep 4
done
$ADB -s "$D" logcat -d -s flutter:I > "$OUT" 2>&1
grep -c "PROBE f" "$OUT" || true