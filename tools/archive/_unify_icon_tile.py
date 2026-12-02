"""把设置栈里裸 Icon 的 leading 换成统一方片 IosIconTile（34dp / 19dp / α0.12）。

裸 23dp 图标没有底盘，行文字比目录行左移 11dp —— 设置页各卡内容左右不齐的
根就在这里。脚本只做这一件事，缩进沿用原文。
"""
import re
import pathlib

APP = pathlib.Path("lib/ui/appearance.dart")
CACHE = pathlib.Path("lib/ui/cache_page.dart")

pat_accent = re.compile(
    r"leading: Icon\(\s*\n(\s*)Icons\.(\w+),\s*\n\s*size: _iconSize,\s*\n\s*color: skin\.accentFor\(dark\),\s*\n(\s*)\),"
)
pat_sub = re.compile(
    r"leading: Icon\(\s*\n(\s*)Icons\.(\w+),\s*\n\s*size: IosKit\.iconSize,\s*\n\s*color: MeiloSkin\.sub\(dark\),\s*\n(\s*)\),"
)


def sub_accent(m):
    return f"leading: IosIconTile(icon: Icons.{m.group(2)}, color: skin.accentFor(dark)),"


def sub_sub(m):
    return f"leading: IosIconTile(icon: Icons.{m.group(2)}, color: MeiloSkin.sub(dark)),"


src = APP.read_text(encoding="utf-8")
src, n_a = pat_accent.subn(sub_accent, src)
APP.write_text(src, encoding="utf-8")

src = CACHE.read_text(encoding="utf-8")
src, n_c = pat_sub.subn(sub_sub, src)
CACHE.write_text(src, encoding="utf-8")

print("appearance replaced", n_a, "cache replaced", n_c)
