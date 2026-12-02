#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
dump() { "$ADB" $D shell uiautomator dump /sdcard/d.xml >/dev/null 2>&1; "$ADB" $D shell "cat /sdcard/d.xml"; }
find_center() { # $1 = exact text
  dump | tr '>' '>\n' | grep -oE "text=\"$1\"[^>]*bounds=\"[^\"]*\"" | head -1 | sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\].*/\1 \2 \3 \4/'
}
add_src() {
  URL="$1"
  "$ADB" $D shell am force-stop cn.toside.music.mobile; sleep 1
  "$ADB" $D shell am start -n cn.toside.music.mobile/.MainActivity >/dev/null 2>&1; sleep 6
  "$ADB" $D shell input tap 43 90; sleep 2
  "$ADB" $D shell input tap 140 704; sleep 3
  B=""
  for i in 0 1 2 3 4 5 6 7 8 9 10; do
    B=$(find_center "自定义源管理")
    [ -n "$B" ] && break
    "$ADB" $D shell input swipe 360 1000 360 500 250; sleep 1
  done
  [ -z "$B" ] && { echo "no 自定义源管理"; return 1; }
  set -- $B; "$ADB" $D shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )); sleep 3
  B=$(find_center "导入"); set -- $B; "$ADB" $D shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )); sleep 2
  B=$(find_center "在线导入"); set -- $B; "$ADB" $D shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )); sleep 2
  "$ADB" $D shell input tap 360 624; sleep 1
  "$ADB" $D shell input text "$URL"; sleep 2
  "$ADB" $D shell input tap 505 737; sleep 7
  dump | tr '>' '>\n' | grep -oE 'text="[^"]+"' | sed -E 's/text="([^"]+)"/\1/' | head -6 | tr '\n' ' | '
  echo
  B=$(find_center "关闭"); if [ -n "$B" ]; then set -- $B; "$ADB" $D shell input tap $(( ($1+$3)/2 )) $(( ($2+$4)/2 )); sleep 2; fi
}
add_src "https://gh-proxy.com/https://raw.githubusercontent.com/pdone/lx-music-source/main/huibq/latest.js"
add_src "https://gh-proxy.com/https://raw.githubusercontent.com/pdone/lx-music-source/main/grass/latest.js"
