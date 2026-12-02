#!/usr/bin/env bash
# 抓 MeiloX 源码（逐文件走 gh-proxy，整仓 zip 会被代理截断）
set -u
cd /d/kaifa/apks/meilox_src
OUT=src
BASE=https://gh-proxy.com/https://raw.githubusercontent.com/NEORUAA/MeiloX/main
node -e "const t=require('./tree.json');const all=t.tree.filter(x=>x.type==='blob');const want=all.filter(x=>/\\.(kt|kts|gradle|toml|xml|json|md|pro|properties|txt)$/.test(x.path)&&(x.size||0)<600000);console.log(want.map(x=>x.path).join('\n'))" > files.txt
wc -l < files.txt
fetch() {
  local p="$1"
  local dst="$OUT/$p"
  mkdir -p "$(dirname "$dst")"
  if [ -s "$dst" ]; then return; fi
  curl -sL --max-time 90 -o "$dst" "$BASE/$p" || echo "FAIL $p"
}
export -f fetch 2>/dev/null || true
export OUT BASE
cat files.txt | xargs -P 12 -I{} bash -c 'p="{}"; dst="$OUT/$p"; mkdir -p "$(dirname "$dst")"; [ -s "$dst" ] || curl -sL --max-time 90 -o "$dst" "$BASE/$p" || echo "FAIL $p"'
echo "done: $(find $OUT -name '*.kt' | wc -l) kt files"
du -sh $OUT
