#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT="/d/kaifa/gt_listen/shots"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }
export MSYS_NO_PATHCONV=1

# LX: 关掉「谨防被骗」原生对话框
"$ADB" $D shell input tap 510 1054; sleep 3
grab "_lx_01.png"
"$ADB" $D shell am force-stop cn.toside.music.mobile

# MusicFree: 关掉存储权限对话框
"$ADB" $D shell am start -n fun.upup.musicfree/.MainActivity >/dev/null; sleep 8
"$ADB" $D shell uiautomator dump /sdcard/mf.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/mf.xml" | tr '>' '>\n' | grep -o 'text="[^"]*"[^>]*bounds="[^"]*"' | grep -v 'text=""' | head -20
echo done
