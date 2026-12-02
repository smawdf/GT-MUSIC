set -e
export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
$ADB connect 127.0.0.1:5557
$ADB -s 127.0.0.1:5557 install -r D:/kaifa/gt_listen/dist/gt_listen-latest.apk | tail -2
$ADB -s 127.0.0.1:5557 shell am force-stop com.yg.gt_listen
$ADB -s 127.0.0.1:5557 shell am start -n com.yg.gt_listen/.MainActivity | tail -1