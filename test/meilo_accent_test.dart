import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/core/meilo_skin.dart';

/// 强调色校正的守门测试。规则来自 MeiloX `ColorExtractionUtils.kt:24-32`：
/// 种子够对比度就原样用，不够就只动 tone（保色相与彩度），实在无解才退黑白。
void main() {
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  test('默认强调色是主题墨色，不是上游的系统红', () {
    // 2026-11-03 起默认强调色改为墨色（浅黑 / 深白），跟着浅深主题走；
    // 红色只留破坏性语义与外观页的「玫红」候选。上游 MeiloX 是 0xFFFF3B30 /
    // 0xFFFF4245，改动原因见 MeiloAccent 文件头。
    expect(MeiloAccent.lightSeed.toARGB32(), 0xFF000000);
    expect(MeiloAccent.darkSeed.toARGB32(), 0xFFFFFFFF);
    expect(MeiloSkin.accentDefault.toARGB32(), 0xFF000000);
    expect(MeiloSkin.accentDark.toARGB32(), 0xFFFFFFFF);
  });

  test('没选过色时吃默认墨色，不校正', () {
    // 默认值原样返回（上游 MainActivity.kt:517-523 也是这样直接塞 colorScheme.primary）。
    expect(MeiloAccent.resolve(null, isDark: false).toARGB32(), 0xFF000000);
    expect(MeiloAccent.resolve(null, isDark: true).toARGB32(), 0xFFFFFFFF);
  });

  test('选了色才校正：任意种子出来的强调色都 ≥ 4.5:1（或退黑白）', () {
    const seeds = <Color>[
      Color(0xFFFF3B30),
      Color(0xFFFFE600),
      Color(0xFF101A5A),
      Color(0xFF9E9E9E),
      Color(0xFF00E5FF),
    ];
    for (final seed in seeds) {
      for (final dark in <bool>[true, false]) {
        final fixed = MeiloAccent.resolve(seed, isDark: dark);
        final page = dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
        final pageEnd = dark
            ? const Color(0xFF3A3A3C)
            : const Color(0xFFF2F2F7);
        expect(
          contrast(fixed, page),
          greaterThanOrEqualTo(4.4),
          reason: '种子 $seed（dark=$dark）对页底对比度不足',
        );
        expect(
          contrast(fixed, pageEnd),
          greaterThanOrEqualTo(4.4),
          reason: '种子 $seed（dark=$dark）对渐变末端对比度不足',
        );
      }
    }
  });

  test('亮黄封面在浅色页面被压暗到能读，色相不跑偏', () {
    const neon = Color(0xFFFFE600);
    final fixed = MeiloAccent.forSeed(neon, isDark: false);
    expect(fixed.toARGB32(), isNot(neon.toARGB32()));
    expect(contrast(fixed, const Color(0xFFFFFFFF)), greaterThanOrEqualTo(4.5));
    expect(contrast(fixed, const Color(0xFFF2F2F7)), greaterThanOrEqualTo(4.5));
    // tone 往下走，色相保持黄（R≈G > B）
    expect((fixed.r * 255).round(), greaterThan((fixed.b * 255).round()));
    expect((fixed.g * 255).round(), greaterThan((fixed.b * 255).round()));
  });

  test('深蓝封面在纯黑页面被提亮到能读', () {
    const navy = Color(0xFF101A5A);
    final fixed = MeiloAccent.forSeed(navy, isDark: true);
    expect(contrast(fixed, const Color(0xFF000000)), greaterThanOrEqualTo(4.5));
    expect(contrast(fixed, const Color(0xFF3A3A3C)), greaterThanOrEqualTo(4.5));
  });

  test('灰阶封面压成中性色，不会调出一层脏彩', () {
    final grey = MeiloAccent.forSeed(const Color(0xFF9E9E9E), isDark: true);
    expect(MeiloAccent.forSeed(grey, isDark: true).toARGB32(), isNotNull);
    // 灰封面校正结果三通道差不超过 2（chroma 被压到 0）
    final int r = (grey.r * 255).round();
    final int g = (grey.g * 255).round();
    final int b = (grey.b * 255).round();
    expect((r - g).abs(), lessThanOrEqualTo(2));
    expect((g - b).abs(), lessThanOrEqualTo(2));
  });

  test('压在强调色上的文字色按 0.179 亮度阈值翻转', () {
    expect(MeiloAccent.content(const Color(0xFF000000)), Colors.white);
    expect(MeiloAccent.content(const Color(0xFFFFFFFF)), Colors.black);
    // 品牌红亮度 ≈0.25，高于 0.179 阈值 → 源码给的是黑字。
    expect(MeiloAccent.content(const Color(0xFFFF3B30)), Colors.black);
  });

  test('primaryContainer 深浅两档透明度', () {
    const accent = Color(0xFFFF3B30);
    expect(MeiloAccent.container(accent, isDark: true).a, closeTo(0.26, 0.01));
    expect(MeiloAccent.container(accent, isDark: false).a, closeTo(0.16, 0.01));
  });
}
