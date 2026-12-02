#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
cd /d/kaifa/apks/mei
ls -l
echo "=== install Mei ==="
"$ADB" $D install -r "D:/kaifa/apks/mei/Mei_v1.54.apk" 2>&1 | tail -2
echo "=== install MeiloX ==="
"$ADB" $D install -r "D:/kaifa/apks/mei/MeiloX_1.55.1.apk" 2>&1 | tail -2
echo "=== packages ==="
"$ADB" $D shell pm list packages | grep -iE 'mei|splayer'
