#!/usr/bin/env python3
"""检查 release 包里「只在运行时按名字查」的资源还在不在。

    python tools/check_apk_res.py [apk]     # 默认 dist/gt_music-latest.apk

为什么要单独一个脚本：release 开了资源收缩，Dart 侧写的是
MediaControl.custom(androidIcon: 'drawable/ic_notif_heart') —— 收缩器看不到
这种引用，会把图标删掉，删掉后不崩，只是按钮变成空白。而 release 包的
res/ 目录路径被缩短过（res/-B.png 之类），unzip -l 看不出原始文件名，
只能读 resources.arsc 里的资源名表。

退出码 0 = 全在，1 = 有缺失。
"""
import sys
import zipfile

# Windows 控制台默认 GBK，中文提示会变乱码。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

# 被收缩过一次的清单：都是运行时 getResourceId 查的 drawable。
REQUIRED = [
    "ic_stat_gt_listen",     # 通知栏小图标（lib/main.dart androidNotificationIcon）
    "ic_notif_heart",        # 卡片左侧收藏（未收藏）
    "ic_notif_heart_on",     # 卡片左侧收藏（已收藏）
    "ic_notif_repeat_all",   # 卡片右侧播放模式：列表循环
    "ic_notif_repeat_one",   # 卡片右侧播放模式：单集循环
    "ic_notif_shuffle",      # 卡片右侧播放模式：随机
]


def main(argv):
    apk = argv[1] if len(argv) > 1 else "dist/gt_music-latest.apk"
    try:
        arsc = zipfile.ZipFile(apk).read("resources.arsc")
    except (OSError, KeyError) as exc:
        print(f"读不到 {apk} 的 resources.arsc: {exc}")
        return 1

    missing = []
    for name in REQUIRED:
        # 资源名在 arsc 里按 UTF-8 或 UTF-16LE 存，两种都数一遍。
        hits = arsc.count(name.encode("utf-8")) + arsc.count(name.encode("utf-16-le"))
        print(f"{'ok  ' if hits else 'MISS'} {name}  ({hits})")
        if not hits:
            missing.append(name)

    print(f"arsc {len(arsc)} 字节 · {apk}")
    if missing:
        print("被资源收缩删掉了：" + ", ".join(missing))
        print("解法：把它们加进 android/app/src/main/res/raw/keep.xml 的 tools:keep，然后重新打包。")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
