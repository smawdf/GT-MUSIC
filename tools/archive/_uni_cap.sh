#!/usr/bin/env bash
# 色系统一取证：装最新包，浅/深两套各拍 首页 / 搜索空态 / 题材网格 / 设置
set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
PKG=com.yg.gt_listen
OUT=shots
$ADB install -r "D:/kaifa/gt_listen/dist/gt_listen-latest.apk" | tail -2

cap () { $ADB exec-out screencap -p > "$OUT/$1.png"; echo "  -> $OUT/$1.png"; }

run () {  # $1 = light|dark
  local mode=$1
  $ADB shell cmd uimode night $([ "$mode" = dark ] && echo yes || echo no) >/dev/null
  $ADB shell am force-stop $PKG
  $ADB shell am start -n $PKG/.MainActivity >/dev/null
  sleep 6
  cap "uni2_${mode}_home"
  $ADB shell input tap 620 1170; sleep 3
  cap "uni2_${mode}_search"
  $ADB shell input swipe 360 900 360 460 320; sleep 2
  cap "uni2_${mode}_grid"
  $ADB shell input tap 470 1170; sleep 3
  cap "uni2_${mode}_settings"
}

run light
run dark
echo DONE