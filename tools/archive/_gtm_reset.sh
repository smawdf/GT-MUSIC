#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT="/d/kaifa/gt_listen/shots"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell pm clear com.lumina.music.player
"$ADB" $D shell am start -n com.lumina.music.player/.MainActivityAliasRed >/dev/null; sleep 8
"$ADB" $D exec-out screencap -p > "$OUT/_gtm_reset.png"
"$ADB" $D shell uiautomator dump /sdcard/g.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/g.xml" | tr '>' '>\n' | grep -o 'text="[^"]*"[^>]*bounds="[^"]*"' | grep -v 'text=""' | head -8
