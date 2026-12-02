export MSYS_NO_PATHCONV=1
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
D=127.0.0.1:5557
$ADB -s $D exec-out screencap -p > D:/kaifa/gt_listen/shots/q2_08_lyrics_3s.png
$ADB -s $D logcat -d -t 400 2>/dev/null | grep -iE "lyric|歌词|yrc|lrc" | tail -20
echo ---
ls -1 D:/kaifa/gt_listen/shots/ | grep -iE "^ly_|lyrics" | head -30