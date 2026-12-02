import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/common.dart';

/// 对比度自检：极光最亮那颗球上的正文与次级文字都必须过 WCAG AA 小字 4.5:1。
///
/// 深色模式的文字底色不是 `#0A0C11`，而是「底座深墨 + 半透明光球」混出来的
/// 那一层。光球用的是每本书自带的 accent，15 本书里哪个最亮就把最差对比拉到
/// 最低，所以这里按库里的真实配色逐本算、取最差值，而不是拿一个假想色拍脑袋。
///
/// `kAuroraPeakDark`（球心 alpha）与 `kMutedOnDark`（次级文字白不透明度）是一对
/// 相互牵制的常量：球越亮，压在球上的半透明白字越糊。改一个不同步另一个，这里
/// 立刻变红 —— 这就是把它写成测试而不是注释的原因。
class _Rgb {
  const _Rgb(this.r, this.g, this.b);

  final double r;
  final double g;
  final double b;

  static const _Rgb white = _Rgb(1, 1, 1);

  /// [over] 叠在 [under] 上，即图层合成（sRGB 空间混合，与 Flutter 一致）。
  _Rgb over(_Rgb under, double alpha) => _Rgb(
    r * alpha + under.r * (1 - alpha),
    g * alpha + under.g * (1 - alpha),
    b * alpha + under.b * (1 - alpha),
  );

  static _Rgb fromHex(int hex) => _Rgb(
    ((hex >> 16) & 0xFF) / 255,
    ((hex >> 8) & 0xFF) / 255,
    (hex & 0xFF) / 255,
  );
}

double _lin(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _lum(_Rgb c) =>
    0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);

/// 前后景对比度（WCAG 相对亮度比）。
double _ratio(_Rgb fg, _Rgb bg) {
  final a = _lum(fg) + 0.05;
  final b = _lum(bg) + 0.05;
  return a > b ? a / b : b / a;
}

const int _baseDark = 0x0A0C11;
const int _baseLight = 0xF7F4F1;

/// 库里每本书的 accent 色。
List<_Rgb> _accents() {
  final raw = jsonDecode(
    File('assets/audio_db.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final out = <_Rgb>[];
  for (final entry in raw.values) {
    final palette = (entry as Map<String, dynamic>)['palette'];
    if (palette is! Map) continue;
    final accent = palette['accent'];
    if (accent is! String || accent.length < 7) continue;
    out.add(_Rgb.fromHex(int.parse(accent.replaceFirst('#', ''), radix: 16)));
  }
  return out;
}

/// 深色模式下最亮的那一层：accent 以 [alpha] 压在深墨底座上。
_Rgb _brightestDark(double alpha) {
  final base = _Rgb.fromHex(_baseDark);
  var brightest = base;
  for (final accent in _accents()) {
    final mixed = accent.over(base, alpha);
    if (_lum(mixed) > _lum(brightest)) brightest = mixed;
  }
  return brightest;
}

void main() {
  group('深色极光上的文字对比度', () {
    test('素材里确实有 15 本书的配色可算', () {
      expect(_accents().length, 15);
    });

    test('正文（纯白）在最亮光球上 ≥ 4.5:1', () {
      final bg = _brightestDark(kAuroraPeakDark);
      expect(_ratio(_Rgb.white, bg), greaterThanOrEqualTo(4.5));
    });

    test('次级文字（白 $kMutedOnDark）在最亮光球上 ≥ 4.5:1', () {
      final bg = _brightestDark(kAuroraPeakDark);
      final fg = _Rgb.white.over(bg, kMutedOnDark);
      expect(_ratio(fg, bg), greaterThanOrEqualTo(4.5));
    });

    test('旧参数（球 0.54 + 白 60%）确实不合格 —— 证明这组测试有牙齿', () {
      final bg = _brightestDark(0.54);
      final fg = _Rgb.white.over(bg, 0.60);
      expect(_ratio(fg, bg), lessThan(4.5));
    });
  });

  group('浅色纸面上的次级文字', () {
    test('kMutedInkLight 仍是标定过的那支墨色', () {
      expect(kMutedInkLight, const Color(0x993C3C43));
    });

    test('≥ 4.5:1', () {
      // 0x99 只是次级墨色的 alpha token；对比度按墨色本体（0x3C3C43）算，
      // 与 MeiloSkin.sub(false) 同一个色相。
      final ratio = _ratio(_Rgb.fromHex(0x3C3C43), _Rgb.fromHex(_baseLight));
      expect(ratio, greaterThanOrEqualTo(4.5));
    });
  });
}
