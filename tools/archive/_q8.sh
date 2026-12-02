export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
$ADB -s $D shell input tap 360 350
sleep 5
$ADB -s $D exec-out screencap -p > D:/kaifa/gt_listen/shots/q2_11_lyrics3.png
echo ok