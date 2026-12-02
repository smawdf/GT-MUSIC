set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
$ADB install -r dist/gt_listen-latest.apk 2>&1 | tail -2
$ADB shell am force-stop com.yg.gt_listen
$ADB shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 5
$ADB exec-out screencap -p > shots/np2_00_home.png
$ADB shell input tap 360 1070
sleep 3
$ADB exec-out screencap -p > shots/np2_01_main.png
echo done