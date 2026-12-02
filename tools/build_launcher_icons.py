#!/usr/bin/env python3
"""从母版图重新生成 Android 启动图标（legacy 位图 + 自适应图标前景层）。

母版：assets/icon/app_icon_master.png（1024×1024，取自 GT Music 1.0.0 的图标卡片）。
产物：
  res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png            48/72/96/144/192
  res/mipmap-{...}/ic_launcher_foreground.png                            108/162/216/324/432
自适应图标的底板色在 res/values/colors.xml 的 ic_launcher_background（#F6F8FA，
即图标卡片边缘的实测中位色）。前景层把艺术缩到画布的 72%，与 GT Music 原始
mipmap 的构图一致；运行时系统会再按 66% 安全区裁一次，所以别把艺术贴到边。

用法：python tools/build_launcher_icons.py
注意：仓库里现在这份 res/mipmap-*/ic_launcher*.png 是从 GT Music 1.0.0 的
mipmap 逐密度原样拷来的（字节一致）；本脚本是从母版重跑的同构版本，只有改动
图标时才需要执行。
"""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
MASTER = ROOT / "assets" / "icon" / "app_icon_master.png"
RES = ROOT / "android" / "app" / "src" / "main" / "res"

LEGACY = {"mipmap-mdpi": 48, "mipmap-hdpi": 72, "mipmap-xhdpi": 96,
          "mipmap-xxhdpi": 144, "mipmap-xxxhdpi": 192}
FOREGROUND = {"mipmap-mdpi": 108, "mipmap-hdpi": 162, "mipmap-xhdpi": 216,
              "mipmap-xxhdpi": 324, "mipmap-xxxhdpi": 432}
ART_FRACTION = 0.72   # 前景层里艺术占画布的比例（GT Music 原图实测值）
CORNER_RADIUS = 0.22  # legacy 位图的圆角半径占比


def rounded(img: Image.Image, size: int) -> Image.Image:
    """把母版缩到 size 并按圆角裁掉四角，四角透明（交给桌面自己裁）。"""
    out = img.resize((size, size), Image.Resampling.LANCZOS).convert("RGBA")
    mask = Image.new("L", (size * 4, size * 4), 0)
    d = ImageDraw.Draw(mask)
    r = int(size * 4 * CORNER_RADIUS)
    d.rounded_rectangle([0, 0, size * 4 - 1, size * 4 - 1], radius=r, fill=255)
    mask = mask.resize((size, size), Image.Resampling.LANCZOS)
    out.putalpha(mask)
    return out


def foreground(img: Image.Image, size: int) -> Image.Image:
    """艺术缩到画布 72%，居中，四周留透明。"""
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    inner = int(size * ART_FRACTION)
    art = img.resize((inner, inner), Image.Resampling.LANCZOS).convert("RGBA")
    off = (size - inner) // 2
    canvas.paste(art, (off, off), art)
    return canvas


def main() -> None:
    master = Image.open(MASTER).convert("RGBA")
    for folder, size in LEGACY.items():
        (RES / folder).mkdir(parents=True, exist_ok=True)
        rounded(master, size).save(RES / folder / "ic_launcher.png", "PNG")
        print(f"{folder}/ic_launcher.png ({size}x{size})")
    for folder, size in FOREGROUND.items():
        foreground(master, size).save(RES / folder / "ic_launcher_foreground.png", "PNG")
        print(f"{folder}/ic_launcher_foreground.png ({size}x{size})")


if __name__ == "__main__":
    main()
