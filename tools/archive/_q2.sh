export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
$ADB devices
$ADB -s 127.0.0.1:5557 install -r D:/kaifa/gt_listen/dist/gt_listen-latest.apk 2>&1 | tail -3
$ADB -s 127.0.0.1:5557 shell am force-stop com.yg.gt_listen
$ADB -s 127.0.0.1:5557 shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 4
$ADB -s 127.0.0.1:5557 exec-out screencap -p > D:/kaifa/gt_listen/shots/q2_01_home.png
echo shot-done