import pathlib, re
files=['lib/ui/account_page.dart','lib/ui/appearance.dart','lib/ui/cache_page.dart','lib/ui/data_page.dart','lib/ui/settings.dart']
for f in files:
    p=pathlib.Path(f); s=p.read_text(encoding='utf-8')
    before=s.count('dividerInset: IosKit.dividerTextInset,')
    s=re.sub(r'\n[ \t]*dividerInset: IosKit\.dividerTextInset,', '', s)
    p.write_text(s, encoding='utf-8')
    print(f, before)