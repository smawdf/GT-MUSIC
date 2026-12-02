#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
PKG="com.lumina.music.player"
OUT="/d/kaifa/gt_listen/shots"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }
"$ADB" $D shell am force-stop "$PKG"; sleep 1
"$ADB" $D shell am start -n "$PKG/.MainActivityAliasRed" >/dev/null; sleep 7
"$ADB" $D shell input tap 467 1185; sleep 2
"$ADB" $D shell input tap 480 500;  sleep 3
"$ADB" $D shell input swipe 360 900 360 550 300; sleep 2
"$ADB" $D shell input tap 655 1090; sleep 3
"$ADB" $D shell input tap 620 866; sleep 3
grab "_dbg_sheet.png"
"$ADB" $D shell input tap 300 1259; sleep 4
"$ADB" $D shell input tap 360 1190; sleep 4
"$ADB" $D shell input tap 300 1190; sleep 5
grab "style_08_stage.png"
echo done
