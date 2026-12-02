set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
# 录屏抓过渡
$ADB shell "screenrecord --time-limit 3 --bit-rate 8000000 /sdcard/np_tr.mp4" &
sleep 0.6
$ADB shell input tap 360 400
sleep 3
wait
$ADB pull /sdcard/np_tr.mp4 shots/np2_tr.mp4 >/dev/null 2>&1
$ADB exec-out screencap -p > shots/np2_02_lyrics.png
echo done