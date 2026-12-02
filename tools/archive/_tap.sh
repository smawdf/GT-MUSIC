export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
$ADB -s 127.0.0.1:5557 shell input keyevent 4
sleep 2
$ADB -s 127.0.0.1:5557 exec-out screencap -p > D:/kaifa/gt_listen/shots/q_09_after_back.png