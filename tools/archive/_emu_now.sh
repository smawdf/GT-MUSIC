#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT=/d/kaifa/gt_listen/shots
export MSYS_NO_PATHCONV=1
"$ADB" $D shell am force-stop fun.upup.musicfree
"$ADB" $D shell am start -n fun.upup.musicfree/.MainActivity >/dev/null 2>&1; sleep 9
"$ADB" $D exec-out screencap -p > "$OUT/_mf_now.png"
"$ADB" $D shell am force-stop cn.toside.music.mobile
"$ADB" $D shell monkey -p cn.toside.music.mobile -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
"$ADB" $D shell am start -n cn.toside.music.mobile/.MainActivity >/dev/null 2>&1; sleep 9
"$ADB" $D exec-out screencap -p > "$OUT/_lx_now.png"
ls -l "$OUT/_mf_now.png" "$OUT/_lx_now.png"
echo "=== gitee ikun source ==="
curl -s -m 15 -o /tmp/gitee.html -w "%{http_code} %{size_download}\n" "https://gitee.com/ikun0014/lx-music-source"
echo "=== gitee raw plugins ==="
curl -s -m 15 -o /tmp/lxsrc.json -w "%{http_code} %{size_download}\n" "https://gitee.com/ikun0014/lx-music-source/raw/master/plugins.json"
head -c 300 /tmp/lxsrc.json 2>/dev/null
