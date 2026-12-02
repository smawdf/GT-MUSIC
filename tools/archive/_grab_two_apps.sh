#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT="/d/kaifa/gt_listen/shots"
grab() { "$ADB" $D exec-out screencap -p > "$OUT/$1"; }
start() { "$ADB" $D shell am start -n "$1" >/dev/null; sleep 8; }
"$ADB" $D shell am force-stop fun.upup.musicfree
"$ADB" $D shell am force-stop cn.toside.music.mobile
start fun.upup.musicfree/.MainActivity
grab "_mf_home.png"
"$ADB" $D shell am force-stop fun.upup.musicfree
start cn.toside.music.mobile/.MainActivity
grab "_lx_home.png"
echo done
