import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/nav_glass_shell.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  test('两端回到 premium：静止态的描边 / 凹面 / 透镜带只有这一档有', () {
    expect(navGlassQuality(0), GlassQuality.premium);
    expect(navGlassQuality(1), GlassQuality.premium);
    // 弹簧落地的末值可能是 0.9999xx，也必须算「到位」。
    expect(navGlassQuality(0.9995), GlassQuality.premium);
    expect(navGlassQuality(0.0004), GlassQuality.premium);
  });

  test('形变途中降 standard：premium 每帧都要重抓背景纹理', () {
    expect(navGlassQuality(0.0011), GlassQuality.standard);
    expect(navGlassQuality(0.5), GlassQuality.standard);
    expect(navGlassQuality(0.9989), GlassQuality.standard);
  });

  // 降档不足以救形变：库在 Skia 下两档都退化成 BackdropFilter，实测同一段
  // 形变 35–43ms/帧。真正吃帧的是 GlassFillLayer / NavInnerShadow /
  // NavEdgeHighlight 三层的高级混合模式（luminosity / multiply / plus）——
  // 它们要先抓一张「画布上已有什么」当底图，而这块面的尺寸每帧都在变。
  // 所以形变途中整块换成 srcOver 的 FlatNavSurface，两端再挂回 premium。
  test('形变途中走 flat：与降档同一条边界', () {
    expect(navGlassFlat(0.0011), isTrue);
    expect(navGlassFlat(0.5), isTrue);
    expect(navGlassFlat(0.9989), isTrue);
  });

  test('两端不用 flat：静止态必须是真玻璃', () {
    expect(navGlassFlat(0), isFalse);
    expect(navGlassFlat(1), isFalse);
    expect(navGlassFlat(0.9995), isFalse);
    expect(navGlassFlat(0.0004), isFalse);
  });
}
