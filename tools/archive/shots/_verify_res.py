import zipfile
p = r'D:/kaifa/gt_listen/dist/gt_listen-latest.apk'
z = zipfile.ZipFile(p)
names = z.namelist()
print('png count:', sum(1 for n in names if n.endswith('.png')))
print('sample res:', [n for n in names if n.startswith('res/')][:8])
arsc = z.read('resources.arsc')
for enc in ['utf-16-le', 'utf-8']:
    print(enc, 'ic_stat_gt_listen' , 'ic_stat_gt_listen'.encode(enc) in arsc)
print('arsc has ic_launcher:', 'ic_launcher'.encode('utf-16-le') in arsc)