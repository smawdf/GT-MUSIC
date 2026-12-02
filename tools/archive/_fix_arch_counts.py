import re, os
os.chdir(r"D:/kaifa/gt_listen")
counts = {}
for root, dirs, files in os.walk("lib"):
    for f in files:
        if f.endswith(".dart"):
            p = os.path.join(root, f).replace(chr(92), "/")
            with open(p, encoding='utf-8') as fh:
                counts[p] = sum(1 for _ in fh)
p = "docs/architecture.md"
src = open(p, encoding='utf-8').read()
BT = chr(96)
pat = r"\| " + BT + r"(lib/[^" + BT + r"]+\.dart)" + BT + r" \| \d+ \|"
def fix(m):
    path = m.group(1)
    if path in counts:
        return "| " + BT + path + BT + " | %d |" % counts[path]
    return m.group(0)
new = re.sub(pat, fix, src)
open(p, 'w', encoding='utf-8').write(new)
print("rows:", len(re.findall(pat, new)))
