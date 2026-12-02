import re
p=r"D:/kaifa/apks/mei/sp_app/SPlayer-Next.exe"
d=open(p,'rb').read()
print("size", len(d))
for kw in [b"bad option", b"Electron", b"electron", b"chromium", b"node", b"Tauri", b"tauri"]:
    print(kw.decode(), d.count(kw))
i=d.find(b"bad option")
print(repr(d[max(0,i-160):i+160]))
