import 'package:flutter/material.dart';

/// 取色面的统一配方。
///
/// Apple Music iOS 27 的详情页（歌手 / 专辑 / 歌单）都是同一套做法：从封面
/// 抽一颗主色，归一化到固定明度、固定饱和度区间，铺成自上而下的三级渐变。
/// 三张页面共用这一份，免得公式各写一遍之后慢慢漂。
class TintFace {
  const TintFace(this.seed);

  /// 抽不到色时的中性深灰蓝：白字照样读得清。
  static const Color fallback = Color(0xFF2C3138);

  final Color seed;

  /// 把主色钉到指定明度。原图可能雪白也可能墨黑，归一化之后出来的一定是
  /// 能压住白字的色面；饱和度按 0.86 放大再夹在 0.14–0.58（0.72/0.44 那档
  /// 实机看着像蒙了一层雾，Apple 的色面明显更厚）。
  Color tone(double lightness) {
    final h = HSLColor.fromColor(seed);
    return h
        .withSaturation((h.saturation * 0.86).clamp(0.14, 0.58))
        .withLightness(lightness)
        .toColor();
  }

  /// 整页底色：自上而下三级。
  List<Color> get page => <Color>[tone(0.48), tone(0.36), tone(0.26)];
}
