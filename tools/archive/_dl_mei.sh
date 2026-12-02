#!/usr/bin/env bash
set -u
mkdir -p /d/kaifa/apks/mei
cd /d/kaifa/apks/mei
curl -sL -m 300 -o Mei_v1.54.apk "https://gh-proxy.com/https://github.com/ljyh223/Mei/releases/download/v1.54/Mei_v1.54.apk" &
curl -sL -m 300 -o MeiloX_1.55.1.apk "https://gh-proxy.com/https://github.com/NEORUAA/MeiloX/releases/download/1.55.1/app-release.apk" &
curl -sL -m 600 -o SPlayer-Next-1.2.0-x64-portable.exe "https://gh-proxy.com/https://github.com/SPlayer-Dev/SPlayer-Next/releases/download/v1.2.0/SPlayer-Next-1.2.0-x64-portable.exe" &
wait
ls -l
