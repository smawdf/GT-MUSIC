set -e
export MSYS_NO_PATHCONV=1
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe -s 127.0.0.1:5557"
$ADB shell am force-stop com.yg.gt_listen
$ADB shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 4
$ADB exec-out screencap -p > shots/np_00_home.png
# 进播放页：点迷你条
$ADB shell input tap 360 1070
sleep 2
$ADB exec-out screencap -p > shots/np_01_main_light.png
echo done
