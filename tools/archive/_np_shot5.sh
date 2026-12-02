set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
$ADB shell am force-stop com.yg.gt_listen
$ADB shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 5
$ADB shell input tap 360 1070
sleep 3
$ADB shell "screenrecord --time-limit 3 --bit-rate 8000000 /sdcard/np4_tr.mp4" &
sleep 0.8
$ADB shell input tap 360 400
sleep 3
wait
$ADB pull /sdcard/np4_tr.mp4 shots/np4_tr.mp4 >/dev/null 2>&1
echo done