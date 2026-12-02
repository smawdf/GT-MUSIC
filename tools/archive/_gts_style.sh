#!/usr/bin/env bash
# 抓 GT Music 某个「播放界面样式」的播放页。用法: _gts_style.sh <名字> <样式行 y>
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
PKG="com.lumina.music.player"
OUT="/d/kaifa/gt_listen/shots"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }

"$ADB" $D shell am force-stop "$PKG"; sleep 1
"$ADB" $D shell am start -n "$PKG/.MainActivityAliasRed" >/dev/null; sleep 7
"$ADB" $D shell input tap 467 1185; sleep 2          # 设置 tab
"$ADB" $D shell input tap 480 500;  sleep 2          # 外观与界面
for i in 1 2 3; do "$ADB" $D shell input swipe 360 500 360 1200 200; sleep 1; done   # 滚到顶
sleep 1
"$ADB" $D shell input swipe 360 950 360 450 300; sleep 2   # 下卷一屏
grab "_dbg_row.png"
"$ADB" $D shell input tap 620 711; sleep 3           # 播放界面样式
grab "_dbg_sheet.png"
"$ADB" $D shell input tap 300 "$2"; sleep 2          # 选中样式
"$ADB" $D shell input tap 360 1190; sleep 5          # 迷你播放器（药丸在 y≈1190，1065 是列表行会误触）
grab "style_$1.png"
echo "captured $1"