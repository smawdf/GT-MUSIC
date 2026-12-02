export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
$ADB -s $D shell input tap 510 1000   # 下一首
sleep 6
$ADB -s $D exec-out screencap -p > D:/kaifa/gt_listen/shots/q2_09_lyrics2.png
sleep 4
$ADB -s $D exec-out screencap -p > D:/kaifa/gt_listen/shots/q2_10_lyrics2b.png
echo ok