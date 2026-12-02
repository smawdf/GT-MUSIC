p=r"D:/kaifa/apks/mei/sp_app/resources/app.asar"
d=open(p,'rb').read()
print("size", len(d))
for kw in [b"PORTABLE_EXECUTABLE_DIR", b"requestSingleInstanceLock", b"isPortable", b"app.quit()", b"SPlayer", b"process.platform"]:
    print(kw.decode(), d.count(kw))
