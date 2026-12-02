#!/usr/bin/env bash
set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
PKG=com.yg.gt_listen

for mode in light dark; do
  $ADB shell cmd uimode night $([ "$mode" = dark ] && echo yes || echo no) >/dev/null
  $ADB shell am force-stop $PKG
  $ADB shell am start -n $PKG/.MainActivity >/dev/null
  sleep 6
  $ADB shell input tap 470 1170; sleep 3
  $ADB exec-out screencap -p > "shots/uni2_${mode}_settings2.png"
  echo "  -> shots/uni2_${mode}_settings2.png"
done
echo OK