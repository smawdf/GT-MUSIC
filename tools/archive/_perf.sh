#!/usr/bin/env bash
# 量一段动画的帧数据：reset -> 动作 -> 读 gfxinfo。
# 用法: bash tools/_perf.sh open|close|dock
set -u
export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D="$ADB -s 127.0.0.1:5557"
case "${1:-open}" in
  open)
    $D shell dumpsys gfxinfo com.yg.gt_listen reset >/dev/null
    $D shell input tap 300 1090
    ;;
  close)
    $D shell dumpsys gfxinfo com.yg.gt_listen reset >/dev/null
    $D shell input swipe 360 200 360 900 220
    ;;
  dock)
    $D shell dumpsys gfxinfo com.yg.gt_listen reset >/dev/null
    for i in 1 2 3; do
      $D shell input swipe 360 900 360 400 200
      sleep 0.4
      $D shell input swipe 360 400 360 900 200
      sleep 0.4
    done
    ;;
esac
sleep 2
$D shell dumpsys gfxinfo com.yg.gt_listen | grep -E 'Total frames|Janky frames|50th|90th|95th|99th|Number Missed Vsync|HISTOGRAM' | head -12
