/// 底部表共用的底衬与抓手（AM / MeiloX 口径）。
///
/// 从 lib/ui/sheet.dart 的 SheetPlate / SheetGrip 搬过来，观感一字未改：
/// 抽屉底色仍是全不透明纸面（暗场墨底、亮场纸底），**不铺液态玻璃** ——
/// 玻璃只属于底部「迷你播放条 + 导航栏」，这是全站铁律。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/meilo_skin.dart';

/// 抽屉内部的「底衬」：28dp 圆角 + 顶浅底深的竖向渐变。
class IosSheetPlate extends StatelessWidget {
  const IosSheetPlate({
    super.key,
    required this.dark,
    required this.child,
    this.radius = 28,
    this.colors,
  });

  final bool dark;
  final Widget child;
  final double radius;

  /// 指定渐变时用它；null 走 [colorsFor]。
  final List<Color>? colors;

  /// 底衬色取自 [MeiloSkin.sheetGradient]（MeiloX sheet container =
  /// elevatedBackground：浅 #FFFFFF→#F2F2F7，深 #1C1C1E→#0A0A0A）。
  ///
  /// 早先这里是暖纸渐变 #FCFAF7→#F3EDE5 与墨蓝 #101319→#07090D：抽屉一拉
  /// 起来整屏偏黄或偏蓝，而页面是中性灰黑，两种底不在一个色系里。
  static List<Color> get darkColors => MeiloSkin.sheetGradient(true);
  static List<Color> get lightColors => MeiloSkin.sheetGradient(false);

  static List<Color> colorsFor(bool dark) => MeiloSkin.sheetGradient(dark);

  static Color textColor(bool dark) => MeiloSkin.text(dark);

  static Color mutedTextColor(bool dark) => MeiloSkin.sub(dark);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors ?? colorsFor(dark),
        ),
      ),
      child: child,
    );
  }
}

/// 抽屉顶端的抓手：40x4 的小胶囊。
///
/// 不用 Material 的 showDragHandle —— 它按弹层自己的矩形画，而我们的抽屉是
/// 28 圆角 + 渐变底衬，抓手会浮在圆角外的一条透明带上。自己画一条，位置可控。
class IosSheetGrip extends StatelessWidget {
  const IosSheetGrip({super.key, this.dark = true});

  /// 抓手的白/黑取决于底衬：暗底用白，亮底用黑（源码的 0.20 不透明度不变）。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final ink = dark ? Colors.white : Colors.black;
    return SizedBox(
      height: 18,
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: ink.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// 播放页三张底部表（简介 / 选集 / 定时）共用的高度基线：屏高 72%、封顶 620。
const double kIosSheetFraction = 0.72;
const double kIosSheetMaxHeight = 620;

double iosSheetHeight(BuildContext context) => math.min(
  MediaQuery.sizeOf(context).height * kIosSheetFraction,
  kIosSheetMaxHeight,
);
