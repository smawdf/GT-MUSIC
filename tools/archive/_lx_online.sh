#!/usr/bin/env bash
set -u
ADB="/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe"
D="-s 127.0.0.1:5557"
export MSYS_NO_PATHCONV=1
"$ADB" $D shell input tap 515 980; sleep 2
"$ADB" $D shell uiautomator dump /sdcard/u4.xml >/dev/null 2>&1
"$ADB" $D shell "cat /sdcard/u4.xml" | tr '>' '>\n' | grep -oE '(text|class)="[^"]*"[^>]*bounds="[^"]+"' | sed -E 's/.*(text|class)="([^"]+)".*bounds="([^"]+)".*/\2 \3/' | head -24
