import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/mesh_backdrop.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dither 噪声：128±1 的灰，alpha 满', () async {
    final image = await buildDitherNoise(side: 16);
    expect(image.width, 16);
    expect(image.height, 16);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final data = bytes!.buffer.asUint8List();
    final seen = <int>{};
    for (var i = 0; i < 16 * 16; i++) {
      final r = data[i * 4];
      final g = data[i * 4 + 1];
      final b = data[i * 4 + 2];
      expect(data[i * 4 + 3], 255, reason: '不透明，overlay 才只动亮度');
      expect(g, r, reason: 'RGB 必须相等，否则会染色');
      expect(b, r);
      expect(r, inInclusiveRange(127, 129));
      seen.add(r);
    }
    expect(seen, containsAll(<int>[127, 129]), reason: '两侧都要有，才抖得动');
    image.dispose();
  });

  test('同种子可复现', () async {
    final a = await buildDitherNoise(side: 8, seed: 7);
    final b = await buildDitherNoise(side: 8, seed: 7);
    final da = (await a.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer
        .asUint8List();
    final db = (await b.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer
        .asUint8List();
    expect(da, db);
    a.dispose();
    b.dispose();
  });
}
