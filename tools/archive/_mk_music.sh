#!/usr/bin/env bash
set -u
FF="/d/tools/ffmpeg/ffmpeg_full/ffmpeg-master-latest-win64-gpl/bin/ffmpeg"
SRC="/d/kaifa/gt_listen/shots/_test_song.mp3"
CC="/d/kaifa/gt_listen/tools/data/_cover_cache"
OUT="/d/kaifa/apks/mei/music"
mkdir -p "$OUT"
mk() {
  local cover=$1 title=$2 artist=$3 album=$4 file=$5
  "$FF" -y -loglevel error -i "$SRC" -i "$CC/$cover" -map 0:a -map 1:v -c:a copy -c:v mjpeg -disposition:v attached_pic     -metadata title="$title" -metadata artist="$artist" -metadata album="$album" -id3v2_version 3 "$OUT/$file"
}
mk b1.jpg "漠河舞厅·2022" "柳爽" "每日推荐" "01-liushuang-mohe.mp3"
mk b10.jpg "以爱为囚" "Lil Ghost" "每日推荐" "02-lilghost-yiai.mp3"
mk b11.jpg "No stay" "T-Chenxi" "发现" "03-tchenxi-nostay.mp3"
mk 70731.jpg "天地龙鳞" "王力宏" "华语热歌" "04-leehom-tiandi.mp3"
ls -l "$OUT"
