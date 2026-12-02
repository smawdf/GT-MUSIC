#!/usr/bin/env bash
set -u
cd /d/kaifa/apks/meilox_src
OUT=gla
BASE=https://gh-proxy.com/https://raw.githubusercontent.com/NEORUAA/Glasmio/main
export OUT BASE
cat glasmio_files.txt | xargs -P 12 -I{} bash -c 'p="{}"; dst="$OUT/$p"; mkdir -p "$(dirname "$dst")"; [ -s "$dst" ] || curl -sL --max-time 90 -o "$dst" "$BASE/$p" || echo "FAIL $p"'
echo "done: $(find $OUT -type f | wc -l)"
du -sh $OUT
