#!/usr/bin/env bash
# 录一段固定动作序列（上滑收起 → 点左圆展开 → 点胶囊打开播放页 → 返回），
# 供 _rec_gaps.py 比较两版包的帧间隔。screenrecord 自身会占一点 CPU，所以只做
# 同一台机器上新旧两版包的相对比较，不当绝对帧率读。
#
# 用法：bash tools/_rec_perf.sh rec_new
set -u
ADB="D:/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
DEV="-s 127.0.0.1:5557"
NAME="${1:?name required}"
export MSYS_NO_PATHCONV=1

"$ADB" $DEV shell am force-stop com.yg.gt_listen >/dev/null
sleep 1
"$ADB" $DEV shell am start -n com.yg.gt_listen/.MainActivity >/dev/null
sleep 9   # 冷启动 + 首页拉数据
"$ADB" $DEV shell rm -f "/sdcard/$NAME.mp4"
"$ADB" $DEV shell screenrecord --bit-rate 6000000 --time-limit 12 "/sdcard/$NAME.mp4" &
REC=$!
sleep 2
"$ADB" $DEV shell input swipe 360 900 360 300 260    # 上滑收起
sleep 1.2
"$ADB" $DEV shell input tap 88 1200                  # 点左圆展开
sleep 1.4
"$ADB" $DEV shell input tap 300 1061                 # 点胶囊打开播放页
sleep 1.6
"$ADB" $DEV shell input keyevent 4                   # 返回
sleep 2
wait $REC
"$ADB" $DEV pull "/sdcard/$NAME.mp4" "D:/kaifa/gt_listen/shots/$NAME.mp4" >/dev/null
echo "recorded shots/$NAME.mp4"
