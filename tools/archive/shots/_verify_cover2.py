import zipfile
p = r'D:/kaifa/gt_listen/dist/gt_listen-latest.apk'
z = zipfile.ZipFile(p)
sos = [n for n in z.namelist() if n.endswith('libapp.so')]
print('libapp', sos)
blob = b''.join(z.read(n) for n in sos)
print('bytes', len(blob))
for needle in ['gt_covers', 'CoverCache', 'gt_covers.img', 'GTListen']:
    print(needle, blob.count(needle.encode()))