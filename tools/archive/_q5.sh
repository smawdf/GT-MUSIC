export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
shot() { $ADB -s $D exec-out screencap -p > "D:/kaifa/gt_listen/shots/$1"; }
$ADB -s $D shell input tap 360 1195   # 队列 -> 关
sleep 2
shot q2_06_cover_back.png
$ADB -s $D shell input tap 360 350    # 点封面 -> 歌词
sleep 3
shot q2_07_lyrics.png
echo done