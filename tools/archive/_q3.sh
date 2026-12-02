export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
shot() { $ADB -s $D exec-out screencap -p > "D:/kaifa/gt_listen/shots/$1"; }
$ADB -s $D shell input tap 240 1170   # 发现
sleep 2
$ADB -s $D shell input swipe 360 900 360 500 300
sleep 1
shot q2_02_discover.png
$ADB -s $D shell input tap 180 650    # 推荐歌单首个
sleep 3
shot q2_03_playlist.png
echo nav1-done