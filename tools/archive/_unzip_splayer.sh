#!/usr/bin/env bash
set -u
cd /d/kaifa/apks/mei
WANT=132628983
for i in $(seq 1 60); do
  SZ=$(stat -c %s SPlayer-Next-1.2.0-x64.zip 2>/dev/null || echo 0)
  [ "$SZ" -ge "$WANT" ] && break
  sleep 5
done
stat -c %s SPlayer-Next-1.2.0-x64.zip
rm -rf splayer && mkdir -p splayer
unzip -q SPlayer-Next-1.2.0-x64.zip -d splayer && echo "unzip ok"
ls splayer | head -20
du -sh splayer
