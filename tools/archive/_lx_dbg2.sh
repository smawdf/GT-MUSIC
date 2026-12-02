#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
dumpx() { "$ADB" $D shell uiautomator dump /sdcard/d.xml >/dev/null 2>&1; "$ADB" $D shell "cat /sdcard/d.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/'; }
"$ADB" $D shell input swipe 360 300 360 1100 250; sleep 1
B=""
for i in 0 1 2 3 4 5 6 7 8; do
  B=$(dumpx | grep -m1 '^自定义源管理' | sed -E 's/.*\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]/\1 \2 \3 \4/')
  [ -n "$B" ] && break
  "$ADB" $D shell input swipe 360 1000 360 500 250; sleep 1
done
echo "row: $B"
set -- $B; "$ADB" $D shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )); sleep 3
echo "--- sheet ---"; dumpx | head -6
"$ADB" $D shell input tap 515 836; sleep 3
echo "--- after 导入 ---"; dumpx | head -6
"$ADB" $D shell input tap 515 980; sleep 3
echo "--- dialog ---"; dumpx | head -8
