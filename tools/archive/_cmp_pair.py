"""两图并排（等高缩放）成一张对比图，带顶部标题条与左右标签。

为什么固定这个脚本：每轮移植后都要把「MeiloX 原版」与「GT Listen 移植版」放同一张图
里比，手写 PIL 代码每次都要调字号与留白，容易比出假差异（尺寸不一致时缩放比不同，
字看起来大小就不一样）。

用法：
  python tools/_cmp_pair.py out.png LEFT.png RIGHT.png "左标签" "右标签" "总标题" [目标高度]
"""
import sys
from PIL import Image, ImageDraw, ImageFont

FONT = "C:/Windows/Fonts/msyh.ttc"


def font(size):
    return ImageFont.truetype(FONT, size)


def main():
    out, left, right = sys.argv[1], sys.argv[2], sys.argv[3]
    llabel = sys.argv[4] if len(sys.argv) > 4 else "LEFT"
    rlabel = sys.argv[5] if len(sys.argv) > 5 else "RIGHT"
    title = sys.argv[6] if len(sys.argv) > 6 else ""
    height = int(sys.argv[7]) if len(sys.argv) > 7 else 900

    ims = [Image.open(p).convert("RGB") for p in (left, right)]
    scaled = [im.resize((round(im.width * height / im.height), height), Image.LANCZOS) for im in ims]
    gap = 24
    pad = 24
    label_h = 44
    title_h = 64 if title else 0
    width = pad * 2 + scaled[0].width + gap + scaled[1].width
    canvas = Image.new("RGB", (width, title_h + label_h + height + pad), "#111214")
    d = ImageDraw.Draw(canvas)

    if title:
        d.text((pad, 18), title, font=font(34), fill="#F5F5F7")

    x = pad
    for im, lab in zip(scaled, (llabel, rlabel)):
        d.text((x + 4, title_h + 8), lab, font=font(26), fill="#A1A1A6")
        canvas.paste(im, (x, title_h + label_h))
        d.rectangle(
            [x, title_h + label_h, x + im.width - 1, title_h + label_h + height - 1],
            outline="#3A3A3C",
        )
        x += im.width + gap

    canvas.save(out)
    print(f"{out} {canvas.width}x{canvas.height}")


if __name__ == "__main__":
    main()
