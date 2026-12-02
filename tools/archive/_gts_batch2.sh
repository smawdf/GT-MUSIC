#!/usr/bin/env bash
# 抓剩余 7 种播放界面样式（02 已单独抓过）
set -u
cd /d/kaifa/gt_listen
for pair in 01_raw:355 03_am:612 04_am2:763 05_immersive:916 06_wave:1024 07_photo:1140 08_stage:1259; do
  name="${pair%%:*}"; y="${pair##*:}"
  bash tools/_gts_style.sh "$name" "$y"
done
ls -l shots/style_*.png | awk '{print $5, $9}'
