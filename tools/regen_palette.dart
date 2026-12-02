// 离线重算封面取色（palette）。必须走 flutter test 才能拿到 dart:ui 的解码器，
// 保证与 App 运行时 CoverSampler.fromUrl 完全同一份算法 —— 不另写副本。
//
//   flutter test tools/regen_palette.dart --plain-name "sample"
//
// 输出形如 assets/audio_db.json 里的 palette 对象，人工核对后写回。
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/palette.dart';

String _hex(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

void main() {
  test('sample', () async {
    const url = String.fromEnvironment(
      'COVER_URL',
      defaultValue:
          'http://img1.kuwo.cn/star/albumcover/500/60/90/1357074903.jpg',
    );
    final CoverPalette? p = await CoverSampler.fromUrl(url);
    expect(p, isNotNull, reason: '取色失败：$url');
    final json = <String, String>{
      'base': _hex(p!.base.toARGB32()),
      'deep': _hex(p.deep.toARGB32()),
      'accent': _hex(p.accent.toARGB32()),
      if (p.base2 != null) 'base2': _hex(p.base2!.toARGB32()),
      if (p.deep2 != null) 'deep2': _hex(p.deep2!.toARGB32()),
      if (p.accent2 != null) 'accent2': _hex(p.accent2!.toARGB32()),
      if (p.base3 != null) 'base3': _hex(p.base3!.toARGB32()),
      if (p.deep3 != null) 'deep3': _hex(p.deep3!.toARGB32()),
      if (p.accent3 != null) 'accent3': _hex(p.accent3!.toARGB32()),
    };
    // ignore: avoid_print
    print(
      'PALETTE_JSON=${json.entries.map((e) => '"${e.key}":"${e.value}"').join(',')}',
    );
  });
}
