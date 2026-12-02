#!/usr/bin/env bash
# 抓 GT Music 某个「播放界面样式」的播放页。
# 用法: _gts_style2.sh <名字> <样式行 y>
# 关键：外观页滚动位置会漂移，所以先硬滚到底（底态是确定的），再固定回卷 500px 定位「播放界面样式」行。
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
PKG="com.lumina.music.player"
OUT="/d/kaifa/gt_listen/shots"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }

"$ADB" $D shell am force-stop "$PKG"; sleep 1
"$ADB" $D shell am start -n "$PKG/.MainActivityAliasRed" >/dev/null; sleep 7
"$ADB" $D shell input tap 467 1185; sleep 2     # 设置 tab
"$ADB" $D shell input tap 480 500;  sleep 3     # 外观与界面
for i in 1 2 3 4 5; do "$ADB" $D shell input swipe 360 1100 360 250 150; sleep 1; done
sleep 1
"$ADB" $D shell input swipe 360 300 360 "$3" 400; sleep 2   # 从底态回卷
grab "_dbg_row.png"
"$ADB" $D shell input tap 620 "$4"; sleep 3     # 播放界面样式
grab "_dbg_sheet.png"
"$ADB" $D shell input tap 300 "$2"; sleep 3     # 选中样式
"$ADB" $D shell input tap 360 1190; sleep 6     # 迷你播放器药丸（y≈1190）
grab "style_$1.png"
echo "captured $1"
