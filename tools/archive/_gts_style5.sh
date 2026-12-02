#!/usr/bin/env bash
# 抓 GT Music 某个「播放界面样式」的播放页（v5）
# 定位逻辑：外观页滚到顶（FAB 回顶）后不滚动，直接点顶态下 y=866 的「播放界面样式」行。
# 用法: _gts_style5.sh <名字> <样式行 y> [行 y，默认 866]
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
PKG="com.lumina.music.player"
OUT="/d/kaifa/gt_listen/shots"
ROWY="${3:-866}"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }

"$ADB" $D shell am force-stop "$PKG"; sleep 1
"$ADB" $D shell am start -n "$PKG/.MainActivityAliasRed" >/dev/null; sleep 7
"$ADB" $D shell input tap 467 1185; sleep 2     # 设置 tab
"$ADB" $D shell input tap 480 500;  sleep 3     # 外观与界面
"$ADB" $D shell input swipe 360 900 360 550 300; sleep 2   # 露出「回到顶部」FAB
"$ADB" $D shell input tap 655 1090; sleep 3     # 回到顶部
grab "_dbg_top.png"
"$ADB" $D shell input tap 620 "$ROWY"; sleep 3  # 播放界面样式
grab "_dbg_sheet.png"
"$ADB" $D shell input tap 300 "$2"; sleep 3     # 选中样式
"$ADB" $D shell input tap 360 1190; sleep 6     # 迷你播放器药丸
grab "style_$1.png"
echo "captured $1"
