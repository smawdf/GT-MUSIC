#!/usr/bin/env bash
set -uo pipefail
LD=/e/leidian/LDPlayer14/ldconsole.exe
ADB=/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe
LOG=/d/kaifa/gt_listen/tools/_ld_boot.log
: > "$LOG"
"$LD" quit --index 0 >/dev/null 2>&1 || true
for i in $(seq 1 20); do n=$(tasklist 2>/dev/null | grep -c dnplayer); [ "$n" -eq 0 ] && break; sleep 2; done
echo "quit done, dnplayer=$(tasklist 2>/dev/null | grep -c dnplayer)" >> "$LOG"
sleep 3
"$LD" launch --index 0 >/dev/null 2>&1 || true
echo "launched" >> "$LOG"
for i in $(seq 1 100); do
  "$ADB" connect 127.0.0.1:5555 >/dev/null 2>&1 || true
  D="$("$ADB" devices 2>/dev/null | grep '^127.0.0.1:5555' | awk '{print $2}')"
  BOOT="$("$ADB" -s 127.0.0.1:5555 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n')"
  echo "[$i] state=${D:-none} boot=${BOOT:-none}" >> "$LOG"
  if [ "$BOOT" = "1" ]; then echo READY >> "$LOG"; exit 0; fi
  sleep 5
done
echo TIMEOUT >> "$LOG"
exit 1
