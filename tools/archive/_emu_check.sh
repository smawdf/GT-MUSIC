#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
export MSYS_NO_PATHCONV=1
LDCON="/c/Program Files/ldplayer9box/ldconsole.exe"
echo "=== devices ==="
"$ADB" devices
echo "=== ld list ==="
"$LDCON" list2 2>/dev/null | head -5
D="-s 127.0.0.1:5557"
if ! "$ADB" devices | grep -q '127.0.0.1:5557.*device'; then
  echo "--- connecting ---"
  "$ADB" connect 127.0.0.1:5557
fi
echo "=== packages ==="
"$ADB" $D shell pm list packages 2>&1 | grep -E 'cn.toside|fun.upup|com.lumina|com.yg' || echo "no match"
echo "=== versions ==="
for p in cn.toside.music.mobile fun.upup.musicfree com.lumina.music.player com.yg.gt_listen; do
  echo -n "$p: "
  "$ADB" $D shell dumpsys package $p 2>/dev/null | grep -m2 -E 'versionName|firstInstallTime' | tr '\n' ' '
  echo
done
