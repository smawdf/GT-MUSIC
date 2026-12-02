"""比较两段 screenrecord 的帧间隔：帧间隔 > 40ms 的比例、最长间隔、p95。

用法：
  python tools/_rec_gaps.py shots/rec_new.mp4 shots/rec_old.mp4

screenrecord 在模拟器里本身就会有抖动，所以这里只看「新版相对旧版」的改善，
不当绝对帧率。40ms 略宽于 30fps 的 33.3ms，用来区分「正常抖动」与「真掉帧」。
"""
import subprocess
import sys


def gaps(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0",
         "-show_entries", "frame=pts_time", "-of", "csv=p=0", path],
        capture_output=True, text=True, check=True).stdout.split()
    ts = sorted(float(x.strip(",")) for x in out if x.strip(", "))
    d = [b - a for a, b in zip(ts, ts[1:])]
    if not d:
        return None
    d.sort()
    n = len(d)
    return {
        "frames": n,
        "dur": ts[-1] - ts[0],
        "over40": sum(1 for x in d if x > 0.040) / n,
        "over66": sum(1 for x in d if x > 0.066) / n,
        "p95": d[int(n * 0.95) - 1],
        "max": d[-1],
        "med": d[n // 2],
    }


for p in sys.argv[1:]:
    g = gaps(p)
    if g is None:
        print(f"{p}: no frames")
        continue
    print(f"{p}: frames={g['frames']} dur={g['dur']:.2f}s med={g['med']*1000:.1f}ms "
          f"p95={g['p95']*1000:.1f}ms max={g['max']*1000:.1f}ms "
          f">40ms={g['over40']*100:.1f}% >66ms={g['over66']*100:.1f}%")
