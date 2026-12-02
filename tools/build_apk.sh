#!/usr/bin/env bash
# 唯一的打包入口。产物固定落在 dist/，不要再从 build/ 里翻文件。
#
#   bash tools/build_apk.sh                 # 默认：arm64-v8a（真机），≈26MB
#   ABI=x86_64 bash tools/build_apk.sh      # x86_64（雷电模拟器），≈28MB
#   ABI=armeabi-v7a bash tools/build_apk.sh # 32 位 ARM，≈24MB
#   ABI=universal bash tools/build_apk.sh   # 三 ABI 合一，≈69MB（分享给别人时用）
#
# 为什么默认只交一个 ABI：每个 ABI 各带一份引擎 so（libflutter 11~12MB + libapp
# 9~10MB），三合一比单 ABI 大 2.7 倍；一台设备只会装自己那一份，多出来的纯浪费。
#
# 注意：必须走 --split-per-abi 而不是 --target-platform。后者只裁 Flutter 自己的
# so，插件 jniLibs 里预编译的 .so（quickjs / dartjni 等）仍会三份全进包，实测
# x86_64 单 ABI 包会胖 3.4MB。
#
# 产物（正式包命名：GTMusic-<版本>-<abi>-release.apk）：
#   arm64-v8a（默认）      -> dist/GTMusic-<版本>-arm64-release.apk（另存一份 gt_music-latest.apk 别名）
#   x86_64 / armeabi-v7a   -> dist/GTMusic-<版本>-x86_64|armv7-release.apk
#   universal              -> dist/GTMusic-<版本>-universal-release.apk
set -euo pipefail

cd "$(dirname "$0")/.."

FLUTTER="${FLUTTER:-/d/develop/flutter/bin/flutter.bat}"
OUT_DIR="dist"
ABI="${ABI:-arm64-v8a}"

case "${ABI}" in
  arm64-v8a)   ABI_TAG="arm64" ;;
  armeabi-v7a) ABI_TAG="armv7" ;;
  x86_64)      ABI_TAG="x86_64" ;;
  universal)   ABI_TAG="universal" ;;
  *) echo "未知 ABI: ${ABI}（可选 arm64-v8a / armeabi-v7a / x86_64 / universal）" >&2; exit 2 ;;
esac

VERSION="$(grep -m1 '^version:' pubspec.yaml | awk '{print $2}')"
# 正式包名只带到版本号（1.0.0+46 -> 1.0.0），build 号进 versionCode，不进文件名。
VERSION_NAME="${VERSION%%+*}"
OUT="${OUT_DIR}/GTMusic-${VERSION_NAME}-${ABI_TAG}-release.apk"

# 切 ABI 时 flutter_assets 整目录重拷，旧目录残留会抛 PathExistsException（errno 183）
rm -rf build/app/intermediates/flutter/release

if [ "${ABI}" = "universal" ]; then
  echo "==> flutter build apk --release  (version ${VERSION}, universal)"
  "${FLUTTER}" build apk --release
  SRC="build/app/outputs/flutter-apk/app-release.apk"
else
  echo "==> flutter build apk --release --split-per-abi  (version ${VERSION}, 取 ${ABI})"
  "${FLUTTER}" build apk --release --split-per-abi
  SRC="build/app/outputs/flutter-apk/app-${ABI}-release.apk"
fi

if [ ! -f "${SRC}" ]; then
  echo "构建产物缺失: ${SRC}" >&2
  exit 1
fi

mkdir -p "${OUT_DIR}"
cp -f "${SRC}" "${OUT}"

# 默认真机包再维护一份稳定别名，ld14.sh / check_apk_res.py 的默认值靠它。
if [ "${ABI}" = "arm64-v8a" ]; then
  cp -f "${OUT}" "${OUT_DIR}/gt_music-latest.apk"
fi

SIZE="$(stat -c%s "${OUT}")"
SHA="$(sha1sum "${OUT}" | cut -d' ' -f1)"

echo
echo "产物  ${OUT}   (ABI ${ABI})"
echo "大小  ${SIZE} 字节"
echo "sha1  ${SHA}"

# 打完立刻装进雷电模拟器14 跑一遍 —— 光有包不算交付，装上去不崩才算。
# 雷电是 x86_64：装真机包（arm64）会 INSTALL_FAILED_NO_MATCHING_ABIS，先 ABI=x86_64。
# 只想打包不装：SKIP_INSTALL=1 bash tools/build_apk.sh
if [ "${SKIP_INSTALL:-0}" != "1" ]; then
  echo
  bash tools/ld14.sh "${OUT}" || echo "（安装没成，手动跑一次：bash tools/ld14.sh）"
fi
