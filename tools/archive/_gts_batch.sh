#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen/tools
bash _gts_style.sh 01_raw 355
bash _gts_style.sh 02_classic 483
bash _gts_style.sh 03_am 612
bash _gts_style.sh 04_am2 763
bash _gts_style.sh 05_immersive 916
bash _gts_style.sh 06_wave 1024
bash _gts_style.sh 07_lyricphoto 1140
bash _gts_style.sh 08_stage 1259
echo BATCHDONE
