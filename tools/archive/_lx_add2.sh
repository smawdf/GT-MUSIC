#!/usr/bin/env bash
set -u
cd /d/kaifa/gt_listen
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
python tools/lx_import.py "https://gh-proxy.com/https://raw.githubusercontent.com/pdone/lx-music-source/main/changqing/latest.js"
python tools/lx_import.py "https://gh-proxy.com/https://raw.githubusercontent.com/pdone/lx-music-source/main/lx/latest.js"
