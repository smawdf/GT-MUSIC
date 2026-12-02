set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
$ADB install -r dist/gt_listen-latest.apk 2>&1 | tail -1
$ADB shell am force-stop com.yg.gt_listen
$ADB shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 5
$ADB exec-out screencap -p > shots/np3_00_home.png
$ADB shell input tap 360 1070
sleep 3
$ADB exec-out screencap -p > shots/np3_01_main.png
# 回到封面态再录一次过渡
$ADB shell input tap 180 240
sleep 2
$ADB shell "screenrecord --time-limit 3 --bit-rate 8000000 /sdcard/np3_tr.mp4" &
sleep 0.6
$ADB shell input tap 360 400
sleep 3
wait
$ADB pull /sdcard/np3_tr.mp4 shots/np3_tr.mp4 >/dev/null 2>&1
$ADB exec-out screencap -p > shots/np3_02_lyrics.png
echo done