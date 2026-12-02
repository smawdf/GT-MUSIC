"""Quantify the liquid-glass material so parameter tuning stops being guesswork.

For each image we sample *empty* patches inside the dock (gap columns between
icons, so text/icons don't pollute the statistics) plus nearby page background.

The number that matters:
  * `lift`  = glass luminance - page luminance  -> how much the glass whitens
  * `spread`= p90 - p10 of luminance inside the dock -> is the backdrop reading
              through (blurred content varies) or is it a flat dead fill?
A real frosted lens keeps `lift` small and `spread` > 0; a dead opaque block
gives a big `lift` with `spread` ~ 0.
"""
import sys

import numpy as np
from PIL import Image


def lum(rgb: np.ndarray) -> np.ndarray:
    return rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def patch(im: np.ndarray, box):
    x0, y0, x1, y1 = box
    return im[y0:y1, x0:x1].reshape(-1, 3)


def report(path: str, patches: dict) -> dict:
    im = np.asarray(Image.open(path).convert("RGB")).astype(np.float32)
    print(f"== {path}  {im.shape[1]}x{im.shape[0]}")
    out = {}
    for name, box in patches.items():
        p = patch(im, box)
        l = lum(p)
        med = float(np.median(l))
        p10, p90 = float(np.percentile(l, 10)), float(np.percentile(l, 90))
        mean_rgb = p.mean(axis=0)
        out[name] = med
        print(
            f"   {name:16s} median_rgb=({mean_rgb[0]:6.1f},{mean_rgb[1]:6.1f},{mean_rgb[2]:6.1f})"
            f"  lum_med={med:6.1f}  lum_p10={p10:6.1f}  lum_p90={p90:6.1f}  spread={p90 - p10:5.1f}"
        )
    return out


if __name__ == "__main__":
    report(
        "shots/v29_home.png",
        {
            "dock_gap_A": (300, 1745, 360, 1850),
            "dock_gap_B": (600, 1745, 660, 1850),
            "page_above": (300, 1595, 360, 1655),
            "page_below": (300, 1870, 360, 1915),
        },
    )
    report(
        sys.argv[1],
        {
            "dock_gap_A": (210, 1725, 270, 1835),
            "dock_gap_B": (420, 1725, 480, 1835),
            "minibar": (400, 1680, 460, 1700),
            "page_below": (300, 1860, 360, 1915),
        },
    )
