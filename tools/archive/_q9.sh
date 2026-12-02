export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
shot() { $ADB -s $D exec-out screencap -p > "D:/kaifa/gt_listen/shots/$1"; }
$ADB -s $D install -r D:/kaifa/gt_listen/dist/gt_listen-latest.apk 2>&1 | tail -2
$ADB -s $D shell am force-stop com.yg.gt_listen
$ADB -s $D shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 5
$ADB -s $D shell input tap 240 1170   # 发现
sleep 3
$ADB -s $D shell input swipe 360 900 360 500 300
sleep 1
$ADB -s $D shell input tap 180 650    # 推荐歌单
sleep 3
$ADB -s $D shell input tap 155 545    # 播放全部
sleep 6
$ADB -s $D shell input tap 300 1065   # 迷你条 -> 播放页
sleep 3
shot q3_01_player.png
$ADB -s $D shell input tap 360 350    # 点封面 -> 歌词
sleep 6
shot q3_02_lyrics.png
echo nav-done