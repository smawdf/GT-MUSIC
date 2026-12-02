#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
dumpx() { "$ADB" $D shell uiautomator dump /sdcard/d.xml >/dev/null 2>&1; "$ADB" $D shell "cat /sdcard/d.xml" | tr '>' '>\n' | grep -oE 'text="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/.*text="([^"]+)".*bounds="([^"]+)".*/\1 \2/'; }
echo "--- state now ---"; dumpx | head -8
