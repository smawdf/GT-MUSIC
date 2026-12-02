#!/usr/bin/env bash
set -u
cd /d/kaifa/apks/mei
URL="https://gh-proxy.com/https://github.com/NEORUAA/MeiloX/releases/download/1.55.1/app-release.apk"
WANT=29000832
for i in 1 2 3 4 5 6; do
  SZ=$(stat -c %s MeiloX_1.55.1.apk 2>/dev/null || echo 0)
  if [ "$SZ" -eq "$WANT" ]; then echo "size ok $SZ"; break; fi
  echo "attempt $i: have $SZ / $WANT"
  curl -sL -m 300 -C - -o MeiloX_1.55.1.apk "$URL"
done
stat -c %s MeiloX_1.55.1.apk
