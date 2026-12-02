export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
shot() { $ADB -s $D exec-out screencap -p > "D:/kaifa/gt_listen/shots/$1"; }
$ADB -s $D shell input tap 155 545   # 播放全部
sleep 5
$ADB -s $D shell input tap 300 1065  # 迷你条 -> 播放页
sleep 3
shot q2_04_player.png
$ADB -s $D shell input tap 510 1000  # 下一首
sleep 3
$ADB -s $D shell input tap 510 1000  # 再下一首
sleep 4
$ADB -s $D shell input tap 360 1195  # 队列
sleep 3
shot q2_05_queue.png
echo done