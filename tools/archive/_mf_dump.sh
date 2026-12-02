#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
OUT="/d/kaifa/gt_listen/shots"
export MSYS_NO_PATHCONV=1
dumpw() { "$ADB" $D shell uiautomator dump /sdcard/mf.xml >/dev/null 2>&1; "$ADB" $D shell "cat /sdcard/mf.xml" | tr '>' '>\n' | grep -o 'text="[^"]*"[^>]*class="[^"]*"[^>]*bounds="[^"]*"' | grep -v 'text=""' ; }
"$ADB" $D shell input tap 116 1018; sleep 3
"$ADB" $D exec-out screencap -p > "$OUT/_mf_net.png"
echo "--- 网络安装 ---"; dumpw | head -20
