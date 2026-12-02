import re, pathlib
files = ['lib/ui/settings.dart','lib/ui/appearance.dart','lib/ui/cache_page.dart','lib/ui/data_page.dart']
single = re.compile(r'IosIconTile\(icon: (.+?), color: [^;\n]+?\),')
multi = [
  ('IosIconTile(\n              icon: Icons.text_fields_rounded,\n              color: accent,\n            ),', 'IosGlyph(Icons.text_fields_rounded),'),
  ('IosIconTile(\n          icon: Icons.brightness_6_outlined,\n          color: skin.accentFor(dark),\n        ),', 'IosGlyph(Icons.brightness_6_outlined),'),
  ('IosIconTile(\n            icon: Icons.sd_storage_outlined,\n            color: SkinScope.maybeOf(context)?.accentFor(dark) ??\n                MeiloSkin.accentDefault,\n          ),', 'IosGlyph(Icons.sd_storage_outlined),'),
]
for f in files:
    p = pathlib.Path(f)
    s = p.read_text(encoding='utf-8')
    n0 = s.count('IosIconTile(')
    for a,b in multi:
        s = s.replace(a,b)
    s = single.sub(lambda m: 'IosGlyph(%s),' % m.group(1), s)
    p.write_text(s, encoding='utf-8')
    print(f, n0, '->', s.count('IosIconTile('))