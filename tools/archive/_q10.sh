export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
shot() { $ADB -s $D exec-out screencap -p > "D:/kaifa/gt_listen/shots/$1"; }
$ADB -s $D shell input tap 360 700    # 点歌词回封面
sleep 2
$ADB -s $D shell input tap 510 1000   # 下一首
sleep 3
$ADB -s $D shell input tap 510 1000   # 再下一首
sleep 4
$ADB -s $D shell input tap 360 1195   # 队列
sleep 3
shot q3_03_queue.png
$ADB -s $D shell input tap 360 1195   # 关队列
sleep 2
shot q3_04_cover.png
echo done