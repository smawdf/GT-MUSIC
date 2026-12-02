#!/bin/bash
# 抓一帧：shell screencap 落 sdcard 再 pull（exec-out 偶发 0 字节）。
# 先删本地文件，避免 pull 失败时把上一张当成新帧。
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
DEV="127.0.0.1:5557"
OUT="$1"
rm -f "$OUT"
for i in 1 2 3; do
  R="/sdcard/_cap_$$_$i.png"
  "$ADB" -s "$DEV" shell screencap -p "$R" >/dev/null 2>&1
  "$ADB" -s "$DEV" pull "$R" "$OUT" >/dev/null 2>&1
  "$ADB" -s "$DEV" shell rm -f "$R" >/dev/null 2>&1
  sz=$(stat -c %s "$OUT" 2>/dev/null || echo 0)
  [ "$sz" -gt 10000 ] && { echo "$OUT $sz"; exit 0; }
  sleep 1
done
echo "FAIL $OUT"; exit 1
