// 播放页那层黑幕的定标：封面色越亮，遮罩略重一点，但绝不再把整页压死。
//
// 两版的分工换过一次：
//   · 旧版背景 = 封面去饱和 30% + 亮度打 0.62 折，所以黑幕必须压到 52.5%/60%/
//     76.9%（白底封面还要补到 85.9%）才能托住白字 —— 两层压暗相乘之后，浅色
//     书封的整页亮度只剩约 10%，封面的琥珀/暖木色全被吃掉。
//   · 现在背景是 _CoverBackdrop 用 palette 色相画的彩色场（本身就是暗的：
//     L 0.10–0.32），黑幕只负责文字可读性，顶部必须留在 0.25 以下，否则场
//     又白画了。
//
// 这里钉住四件事：端点值、单调性、顶 < 中 < 底的结构、顶部永远不越 0.25。
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/play.dart';

void main() {
  test('深色封面：黑幕最轻，让封面自己的场透出来', () {
    final alphas = playScrimAlphas(0);
    expect(alphas, hasLength(3));
    expect(alphas[0], closeTo(0.06, 0.0001));
    expect(alphas[1], closeTo(0.10, 0.0001));
    expect(alphas[2], closeTo(0.44, 0.0001));
  });

  test('白底封面顶到最深一档，但内容区仍然透', () {
    for (final lum in [0.62, 0.85, 1.0]) {
      final alphas = playScrimAlphas(lum);
      expect(alphas[0], closeTo(0.20, 0.0001), reason: 'luminance=$lum');
      expect(alphas[2], closeTo(0.64, 0.0001), reason: 'luminance=$lum');
    }
  });

  test('顶部遮罩任何一档都不许越过 0.25：越过就是又把封面压死了', () {
    for (final lum in [0.0, 0.2, 0.4, 0.62, 0.8, 1.0]) {
      expect(
        playScrimAlphas(lum)[0],
        lessThanOrEqualTo(0.25),
        reason: 'luminance=$lum',
      );
    }
  });

  test('亮度越高遮罩越重，且三段都保持顶 < 中 < 底的结构', () {
    final samples = [0.0, 0.1, 0.3, 0.5, 0.62, 0.9];
    List<double>? prev;
    for (final lum in samples) {
      final alphas = playScrimAlphas(lum);
      expect(alphas[0], lessThan(alphas[1]));
      expect(alphas[1], lessThan(alphas[2]));
      for (final a in alphas) {
        expect(a, greaterThan(0));
        expect(a, lessThan(1.0));
      }
      if (prev != null) {
        for (var i = 0; i < 3; i++) {
          expect(
            alphas[i],
            greaterThanOrEqualTo(prev[i]),
            reason: 'luminance=$lum',
          );
        }
      }
      prev = alphas;
    }
  });
}
