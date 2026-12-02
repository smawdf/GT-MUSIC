import os, subprocess
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

src = "D:/kaifa/apks/mei/font/uC.ttf"
out = "D:/kaifa/gt_listen/assets/fonts"
os.makedirs(out, exist_ok=True)
# UI 文本只用到拉丁/标点/货币/常用符号；中文走系统回退（与 MeiloX 在 Android 上的行为一致）
UNICODES = "U+0000-024F,U+02B0-02FF,U+0300-036F,U+1E00-1EFF,U+2000-206F,U+20A0-20CF,U+2100-214F,U+2190-21FF,U+2200-22FF,U+25A0-25FF,U+2600-26FF,U+2700-27BF,U+FB00-FB06"
for name, wght in [("Regular",400),("Medium",500),("SemiBold",600),("Bold",700)]:
    f = TTFont(src)
    f["name"].names = [n for n in f["name"].names if n.nameID not in (1,2,4,6,16,17)]
    inst = instantiateVariableFont(f, {"wght": wght}, updateFontNames=False)
    tmp = os.path.join(out, f".tmp-{name}.ttf")
    inst.save(tmp)
    dst = os.path.join(out, f"SFPro-{name}.ttf")
    subprocess.run(["pyftsubset", tmp, f"--output-file={dst}", f"--unicodes={UNICODES}",
                    "--layout-features=*", "--glyph-names", "--no-hinting"], check=False)
    os.remove(tmp)
    print(name, round(os.path.getsize(dst)/1e6,3), "MB")
