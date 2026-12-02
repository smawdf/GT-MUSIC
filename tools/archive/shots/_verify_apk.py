import zipfile
p = r'D:/kaifa/gt_listen/dist/gt_listen-latest.apk'
z = zipfile.ZipFile(p)
names = z.namelist()
print('ic_stat in apk:', [n for n in names if 'ic_stat' in n])
blob = b''
for n in names:
    if n.startswith('classes') and n.endswith('.dex'):
        blob += z.read(n)
for k in ['notifError', 'gt_island_shadow', 'audioServiceRunning', 'audioServiceForeground', 'dartPlaying', 'miui.focus.param.media', 'GTAudioService', 'cannot']:
    print(k, k.encode() in blob)
# Dart 侧字符串是 UTF-16LE
lib = z.read('lib/arm64-v8a/libapp.so')
for k in ['通知构建失败', 'audio_service 的服务没起来']:
    print('dart', k, k.encode('utf-16-le') in lib)