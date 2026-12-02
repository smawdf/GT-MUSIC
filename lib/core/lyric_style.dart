/// 歌词的排版偏好：字号、对齐方式与字体。
///
/// 为什么单独一层：`AppState` 只存 `SharedPreferences` 里那串 id 或系数，
/// UI 需要的是整数 sp、`TextAlign` 与 `fontFamily`。枚举放在 core 里，
/// `state.dart` 与 `lyrics_view.dart` 各自 import，两边都不必依赖对方的
/// 类型（state 不认识 widget，lyrics_view 不认识存储）。
library;

import 'package:flutter/widgets.dart';

import 'am_layout.dart';

/// 播放页可调的字号区间（sp）。以当前行为基准，其它行与译文按同一系数缩放。
///
/// 18 是长句在 6.7 寸屏上仍能一行放下两句的下限；40 再大就会把当前行挤成
/// 三行、上一句直接顶出视口。滑杆步进 1sp，用户看到的就是真实字号。
const double kLyricFontSizeMin = 18;
const double kLyricFontSizeMax = 40;

/// 存盘仍沿用 [AppState.lyricScale] 系数（老盘值不必迁移），这两个常量是
/// 它在字号区间两端对应的系数。
const double kLyricScaleMin = kLyricFontSizeMin / AmLayout.lyricMainSize;
const double kLyricScaleMax = kLyricFontSizeMax / AmLayout.lyricMainSize;

/// 当前行字号（sp）。存的是系数，界面显示与滑杆位置都换算成整数 sp。
int lyricFontSizeOf(double scale) => (AmLayout.lyricMainSize * scale).round();

/// 滑杆给出的整数 sp 换回存盘系数。
double lyricScaleForFontSize(double size) => size / AmLayout.lyricMainSize;

/// 逐字高亮速度的滑杆步进（0.1）。只在当前行内部缩放时间轴，不改行切换时机。
const double kLyricGlowSpeedStep = 0.1;

/// 把当前行内的播放位置按倍率缩放，用于逐字高亮速度。
///
/// 以行首为锚点：speed=2 时这一行的时间轴走两倍快，speed=0.5 时走一半。
/// 行与行之间的切换仍由真实播放位置决定，所以这里只影响「一行之内亮到哪」。
Duration lyricGlowPosition(Duration pos, Duration lineAt, double speed) {
  if (speed == 1.0 || pos <= lineAt) return pos;
  final scaled = ((pos - lineAt).inMicroseconds * speed).round();
  return lineAt + Duration(microseconds: scaled);
}

/// 歌词时间轴校正的范围与步进（毫秒）。±3s、100ms 一格。
///
/// 为什么只给 ±3 秒：源站 LRC 的偏差来自「这一版压制多了一段前奏」，量级在
/// 几百毫秒；超过 3 秒已经说明拿错了整首（同名翻唱、live 版），继续平移只是
/// 把错的歌词硬凑上去。
const int kLyricOffsetMin = -3000;
const int kLyricOffsetMax = 3000;
const int kLyricOffsetStep = 100;

/// 校正值的文案：`0` / `+0.5s` / `-1.2s`。
String lyricOffsetLabel(int ms) {
  if (ms == 0) return '0';
  final sign = ms > 0 ? '+' : '-';
  final abs = ms.abs();
  final sec = abs / 1000;
  final text = sec == sec.roundToDouble()
      ? sec.toStringAsFixed(0)
      : sec.toStringAsFixed(1);
  return '$sign${text}s';
}

/// 打点对齐：把「这一刻听到的那一句」对到点击的那一瞬间。
///
/// [lineAt] 是这一句**当前的显示时间**（已含既有校正），[current] 是这一首现在
/// 生效的合计校正，[tappedAt] 是点击那一刻的播放位置。
///
/// 为什么这么算：显示时间 = 原始时间 + 校正。要让这一句落回它真正被唱到的时刻，
/// 就得让新校正把显示时间推到 [tappedAt]，于是 `delta = tappedAt − lineAt` 直接
/// 加在原校正上。这个差与行号无关，所以一次点击就把整条时间轴的相位修完了 ——
/// 比 ±0.1s 一下一下试快几十倍。
///
/// 结果夹在 ±3s：超出这个量级说明拿错了整首（同名翻唱 / live 版），继续平移
/// 只是把错的词硬凑上去（与全局滑杆同一套口径）。
int alignLyricOffsetMs({
  required Duration tappedAt,
  required Duration lineAt,
  required int current,
}) {
  final delta = (tappedAt - lineAt).inMilliseconds;
  return (current + delta).clamp(kLyricOffsetMin, kLyricOffsetMax);
}

/// 歌词对齐：整屏居中（Apple Music 的默认），或靠左（跟读书/提词器一样，长句
/// 换行后左缘齐平，扫读时眼睛不用每次找起点）。
enum LyricAlign {
  center('center'),
  left('left');

  const LyricAlign(this.id);

  /// 存进 `SharedPreferences` 的值。用字符串而不是 enum index：枚举顺序一变，
  /// 老用户的设置就会跟着跳档。
  final String id;

  TextAlign get textAlign =>
      this == LyricAlign.left ? TextAlign.left : TextAlign.center;

  String get label => this == LyricAlign.left ? '靠左' : '居中';

  static LyricAlign parse(String? raw) => raw == left.id ? left : center;
}

/// 歌词字体。三个非默认档都是**系统自带**的通用族名，不额外打包字体文件：
/// 衬线在 Android 上落到 Noto Serif CJK（宋体感），等宽落到 monospace，
/// 「使用系统字体」落到 sans-serif（随系统语言落到系统无衬线族）。
///
/// [system] 的 family 是 null，最终会走 MeiloType 的 SF Pro —— 那是 App 自带的
/// 字体，不是用户手机的系统字体，所以单独留了 [device]。
enum LyricFont {
  system('system', '默认', null),
  device('device', '使用系统字体', 'sans-serif'),
  serif('serif', '衬线', 'serif'),
  mono('mono', '等宽', 'monospace');

  const LyricFont(this.id, this.label, this.family);

  final String id;
  final String label;

  /// 传给 `TextStyle.fontFamily` 的值；null = 用 App 自己的字体（SF Pro）。
  final String? family;

  static LyricFont parse(String? raw) {
    for (final f in values) {
      if (f.id == raw) return f;
    }
    return system;
  }
}
