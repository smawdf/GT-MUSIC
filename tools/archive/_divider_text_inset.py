"""给『每行都有图标方片』的分组卡补上 dividerInset: IosKit.dividerTextInset。"""
import re
import pathlib

FILES = {
    "lib/ui/appearance.dart": 3,
    "lib/ui/cache_page.dart": 2,
    "lib/ui/account_page.dart": 2,
}

for name, expect in FILES.items():
    p = pathlib.Path(name)
    src = p.read_text(encoding="utf-8")
    # 只在直接构造处加参数：IosGroupedCard( -> IosGroupedCard(dividerInset: ...)
    src, n = re.subn(
        r"IosGroupedCard\(\s*\n(\s*)children:",
        lambda m: f"IosGroupedCard(\n{m.group(1)}dividerInset: IosKit.dividerTextInset,\n{m.group(1)}children:",
        src,
    )
    p.write_text(src, encoding="utf-8")
    print(name, "patched", n, "expected", expect)
