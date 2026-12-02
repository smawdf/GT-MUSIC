import re,sys
p=r"D:/kaifa/apks/mei/SPlayer-Next-1.2.0-x64-portable.exe"
data=open(p,'rb').read()
for kw in [b'Electron', b'7z', b'NSIS', b'app-64.7z', b'SPlayer-Next.exe', b'Tauri']:
    print(kw.decode(errors='ignore'), data.count(kw))
