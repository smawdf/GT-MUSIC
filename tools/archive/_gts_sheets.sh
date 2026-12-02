#!/usr/bin/env bash
# 补抓外观页各 sheet：软件主题 / 主题与背景 / 底部栏样式 / 播放器背景
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
PKG="com.lumina.music.player"
OUT="/d/kaifa/gt_listen/shots"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }
back() { "$ADB" $D shell input keyevent 4; sleep 2; }

"$ADB" $D shell am force-stop "$PKG"; sleep 1
"$ADB" $D shell am start -n "$PKG/.MainActivityAliasRed" >/dev/null; sleep 7
"$ADB" $D shell input tap 467 1185; sleep 2
"$ADB" $D shell input tap 480 500;  sleep 3
"$ADB" $D shell input swipe 360 900 360 550 300; sleep 2
"$ADB" $D shell input tap 655 1090; sleep 3        # 回到顶部
grab "_gts_page_top.png"

"$ADB" $D shell input tap 620 328; sleep 3          # 软件主题
grab "_gts_softtheme.png"; back
"$ADB" $D shell input tap 620 420; sleep 3          # 主题与背景
grab "_gts_theme.png"; back
"$ADB" $D shell input tap 620 967; sleep 3          # 底部栏样式
grab "_gts_bottombar.png"; back
for i in 1 2 3 4 5; do "$ADB" $D shell input swipe 360 1100 360 250 150; sleep 1; done
"$ADB" $D shell input tap 620 668; sleep 3          # 播放器背景（底态）
grab "_gts_playerbg.png"
echo done
