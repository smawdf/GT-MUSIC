"""取色取证：沿垂直/水平扫描线打印像素，用于判定 UI 异常色块的真实 RGB。

用法:
  python tools/scanline.py <img> v <x> <y0> <y1> [step]
  python tools/scanline.py <img> h <y> <x0> <x1> [step]
  python tools/scanline.py <img> patch <x0> <x1> <y0> <y1>

判断依据：Flutter 在缺少 Material/DefaultTextStyle 祖先时会回退到
WidgetsApp._errorTextStyle，其 decorationColor 恰为 Color(0xFFFFFF00)。
若采样值命中 (255,255,0)，即可确认是「默认文本样式缺失」而非设计色。
"""
import sys

from PIL import Image


def main() -> None:
    path = sys.argv[1]
    mode = sys.argv[2]
    img = Image.open(path).convert("RGB")

    if mode == "v":
        x = int(sys.argv[3])
        y0, y1 = int(sys.argv[4]), int(sys.argv[5])
        step = int(sys.argv[6]) if len(sys.argv) > 6 else 1
        for y in range(y0, y1, step):
            print(f"y={y:5d} {img.getpixel((x, y))}")
        return

    if mode == "h":
        y = int(sys.argv[3])
        x0, x1 = int(sys.argv[4]), int(sys.argv[5])
        step = int(sys.argv[6]) if len(sys.argv) > 6 else 1
        for x in range(x0, x1, step):
            print(f"x={x:5d} {img.getpixel((x, y))}")
        return

    if mode == "patch":
        x0, x1 = int(sys.argv[3]), int(sys.argv[4])
        y0, y1 = int(sys.argv[5]), int(sys.argv[6])
        counts: dict[tuple[int, int, int], int] = {}
        for y in range(y0, y1):
            for x in range(x0, x1):
                px = img.getpixel((x, y))
                counts[px] = counts.get(px, 0) + 1
        total = (x1 - x0) * (y1 - y0)
        print(f"patch=({x0},{y0})-({x1},{y1}) px={total}")
        for px, n in sorted(counts.items(), key=lambda kv: -kv[1])[:20]:
            print(f"  {px}  {n:6d}  {n * 100.0 / total:5.1f}%")
        return

    raise SystemExit(f"unknown mode: {mode}")


if __name__ == "__main__":
    main()
