#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
dumpx() { "$ADB" $D shell uiautomator dump /sdcard/d.xml >/dev/null 2>&1; "$ADB" $D shell "cat /sdcard/d.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"' | sed -E 's/text="([^"]+)"/\1/'; }
echo "--- sources ---"; dumpx | grep -E 'v[0-9]' | head -6
"$ADB" $D shell am force-stop cn.toside.music.mobile; sleep 1
"$ADB" $D shell am start -n cn.toside.music.mobile/.MainActivity >/dev/null 2>&1; sleep 7
"$ADB" $D shell input tap 300 164; sleep 1
"$ADB" $D shell input text "Hello"; sleep 2
"$ADB" $D shell input keyevent 66; sleep 8
"$ADB" $D shell input tap 300 373; sleep 9
echo "--- after tap ---"; dumpx | tail -8
"$ADB" $D exec-out screencap -p > /d/kaifa/gt_listen/shots/_lx_play.png
