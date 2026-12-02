import zipfile
p = r'D:/kaifa/gt_listen/dist/gt_listen-latest.apk'
z = zipfile.ZipFile(p)
names = [n for n in z.namelist() if n.startswith('classes') and n.endswith('.dex')]
blob = b''.join(z.read(n) for n in names)
print('dex files', names, 'bytes', len(blob))
for needle in ['gt_covers', 'CoverCache', 'gt_covers.img']:
    print(needle, blob.count(needle.encode()))