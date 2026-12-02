#!/bin/bash
set -e
export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D="D:/kaifa/gt_listen"
cd /d/kaifa/gt_listen
$ADB -s 127.0.0.1:5557 install -r "$D/dist/gt_listen-latest.apk" | tail -2
$ADB -s 127.0.0.1:5557 shell cmd uimode night no
$ADB -s 127.0.0.1:5557 shell am force-stop com.yg.gt_listen
$ADB -s 127.0.0.1:5557 shell am start -n com.yg.gt_listen/.MainActivity > /dev/null
sleep 6
$ADB -s 127.0.0.1:5557 shell input tap 620 1170
sleep 3
$ADB -s 127.0.0.1:5557 shell input swipe 360 950 360 420 320
sleep 2
$ADB -s 127.0.0.1:5557 exec-out screencap -p > shots/mode_music_search.png
echo cap-music-ok
