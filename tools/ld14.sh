#!/usr/bin/env bash
# 把打出来的包装进『雷电模拟器14』并跑起来。build_apk.sh 打完会自动调它。
#
#   bash tools/ld14.sh                    # 装 dist/gt_music-latest.apk
#   bash tools/ld14.sh dist/xxx.apk       # 装指定包
#   SKIP_INSTALL=1 bash tools/build_apk.sh  # 只打包、不装
#
# 为什么单独成脚本：
#   1) 模拟器没开也要能用（脚本会自己 launch 再等 boot）；
#   2) 签名换过（release keystore 与旧调试签名不同），直接 -r 覆盖会报
#      INSTALL_FAILED_UPDATE_INCOMPATIBLE，必须卸载重装；
#   3) 装完要真启动一次并留一张截图，不然「装上了」等于没验证。
set -uo pipefail

cd "$(dirname "$0")/.."

APK="${1:-dist/gt_music-latest.apk}"
ADB="${ADB:-/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe}"
LD_CONSOLE="${LD_CONSOLE:-/e/leidian/LDPlayer14/ldconsole.exe}"
SERIAL="${SERIAL:-127.0.0.1:5555}"
PKG="com.yg.gt_listen"
ACT="${PKG}/.MainActivity"
SHOT="${SHOT:-shots/last_run.png}"

if [ ! -f "${APK}" ]; then
  echo "找不到包: ${APK}" >&2
  exit 1
fi
if [ ! -x "${ADB}" ]; then
  echo "找不到 adb: ${ADB}（用 ADB=/path/to/adb 覆盖）" >&2
  exit 1
fi

online() {
  "${ADB}" devices | grep -q "^${SERIAL}[[:space:]]*device";
}

if ! online; then
  echo "==> 雷电14 没在线，尝试启动实例 0"
  if [ -x "${LD_CONSOLE}" ]; then
    "${LD_CONSOLE}" launch --index 0 >/dev/null 2>&1 || true
  else
    echo "    找不到 ldconsole: ${LD_CONSOLE}" >&2
  fi
  for _ in $(seq 1 36); do
    "${ADB}" connect "${SERIAL}" >/dev/null 2>&1 || true
    if [ "$("${ADB}" -s "${SERIAL}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
      break
    fi
    sleep 5
  done
  "${ADB}" connect "${SERIAL}" >/dev/null 2>&1 || true
fi

if ! online; then
  echo "雷电14 还是没连上（${SERIAL}），手动开一下再看" >&2
  exit 1
fi

echo "==> 安装 $(basename "${APK}")"
OUT="$("${ADB}" -s "${SERIAL}" install -r "${APK}" 2>&1 || true)"
case "${OUT}" in
  *Success*) : ;;
  *INSTALL_FAILED_UPDATE_INCOMPATIBLE*)
    echo "    签名与已装版本不同，先卸载再装（模拟器上的收藏/历史会清）"
    "${ADB}" -s "${SERIAL}" uninstall "${PKG}" >/dev/null 2>&1 || true
    OUT2="$("${ADB}" -s "${SERIAL}" install -r "${APK}" 2>&1 || true)"
    case "${OUT2}" in
      *Success*) : ;;
      *) echo "${OUT2}" >&2; exit 1 ;;
    esac
    ;;
  *) echo "${OUT}" >&2; exit 1 ;;
esac

"${ADB}" -s "${SERIAL}" shell am force-stop "${PKG}" >/dev/null 2>&1 || true
"${ADB}" -s "${SERIAL}" shell am start -n "${ACT}" >/dev/null 2>&1 || true
sleep 6

mkdir -p "$(dirname "${SHOT}")"
"${ADB}" -s "${SERIAL}" exec-out screencap -p > "${SHOT}" 2>/dev/null || true
FOCUS="$("${ADB}" -s "${SERIAL}" shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity | tr -d '\r')"

echo
echo "设备  ${SERIAL}（雷电模拟器14）"
echo "焦点  ${FOCUS:-（拿不到，八成崩了）}"
echo "截图  ${SHOT}"
case "${FOCUS}" in
  *gt_listen*) : ;;
  *) echo "⚠ 前台不是 GT Listen，去 ${SHOT} 看一眼是不是崩了" >&2 ;;
esac
