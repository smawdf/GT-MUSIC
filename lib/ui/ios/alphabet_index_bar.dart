/// A–Z 拼音快滑索引条（Task 17）。
///
/// 右侧贴边 22dp 宽，支持点按与纵向拖擦；每换一个字母给一次 selection click，
/// 左侧浮出一枚半透明大字母气泡，松手即隐。所有字母塞进 [FittedBox]，
/// 360×640 这种矮屏也不会把 27 行撑出 RenderFlex overflow。
library;

import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lpinyin/lpinyin.dart';

import '../../core/meilo_skin.dart';
import '../../core/motion.dart';

/// 常量字母表：A–Z + '#'（数字、符号、空串都归到 '#'，排在 Z 之后）。
const List<String> kAlphabetLetters = <String>[
  'A',
  'B',
  'C',
  'D',
  'E',
  'F',
  'G',
  'H',
  'I',
  'J',
  'K',
  'L',
  'M',
  'N',
  'O',
  'P',
  'Q',
  'R',
  'S',
  'T',
  'U',
  'V',
  'W',
  'X',
  'Y',
  'Z',
  '#',
];

/// 取一个标题/歌手名的拼音首字母（大写）。
///
/// 复用 [PinyinHelper.getShortPinyin]：中文按拼音，英文按原文；首字符落在
/// A–Z 就返回它，数字 / 标点 / 空串一律返回 '#'。
String pinyinInitialLetter(String text) {
  if (text.isEmpty) return '#';
  String head;
  try {
    final short = PinyinHelper.getShortPinyin(text);
    head = short.isEmpty ? text.trim() : short;
  } catch (_) {
    // 某些生僻字 lpinyin 会抛 PinyinException：降级用原文，仍然给出稳定首字母。
    head = text.trim();
  }
  if (head.isEmpty) return '#';
  final first = head[0].toUpperCase();
  if (first.codeUnitAt(0) >= 65 && first.codeUnitAt(0) <= 90) return first;
  return '#';
}

/// 右侧索引条。可用字母由外部传入（不可用的字淡显且不响应），点选/拖擦都回调。
class AlphabetIndexBar extends StatefulWidget {
  const AlphabetIndexBar({
    super.key,
    required this.availableLetters,
    required this.onSelectLetter,
    required this.dark,
    this.accent,
  });

  /// 列表中实际存在的首字母集合。不在集合里的字母画成淡灰，拖过时跳过。
  final Set<String> availableLetters;
  final ValueChanged<String> onSelectLetter;
  final bool dark;
  final Color? accent;

  @override
  State<AlphabetIndexBar> createState() => _AlphabetIndexBarState();
}

class _AlphabetIndexBarState extends State<AlphabetIndexBar>
    with SingleTickerProviderStateMixin {
  /// null = 不在拖擦，气泡隐藏。
  String? _active;
  String _shownLetter = '';

  late final AnimationController _bubbleCtl = AnimationController(
    vsync: this,
    duration: Motion.fast,
  )..addStatusListener(_onBubbleStatus);

  void _onBubbleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _active == null &&
        _shownLetter.isNotEmpty &&
        mounted) {
      setState(() => _shownLetter = '');
    }
  }

  @override
  void dispose() {
    _bubbleCtl.removeStatusListener(_onBubbleStatus);
    _bubbleCtl.dispose();
    super.dispose();
  }

  /// 每个字母格的中心 Y（相对索引条自身），拖擦时按 Y 找最近的字母。
  double _slotHeight = 12;

  double get _barWidth => 22;

  void _start(double y) {
    _update(y, force: true);
  }

  void _update(double y, {bool force = false}) {
    // floor 而不是 round：格子按 [slotStart, slotEnd) 划分，round 会让每格
    // 上半格落到前一个字母上，拖到条尾时还会算到 Z 之后的越界值。
    final index = (y / _slotHeight).floor().clamp(
      0,
      kAlphabetLetters.length - 1,
    );
    final letter = kAlphabetLetters[index];
    if (!widget.availableLetters.contains(letter)) return;
    if (!force && _active == letter) return;
    setState(() {
      _active = letter;
      _shownLetter = letter;
    });
    if (Motion.reduced(context)) {
      _bubbleCtl.value = 1.0;
    } else {
      _bubbleCtl.forward();
    }
    HapticFeedback.selectionClick();
    widget.onSelectLetter(letter);
  }

  void _end() {
    if (_active == null) return;
    if (Motion.reduced(context)) {
      _bubbleCtl.stop();
      _bubbleCtl.value = 0.0;
      setState(() {
        _active = null;
        _shownLetter = '';
      });
      return;
    }
    setState(() => _active = null);
    _bubbleCtl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    // Apple Music 的索引字母是品牌红（可用字母实红，不可用的淡红），
    // 不再跟随主题强调色走黑白墨色。
    final accent =
        widget.accent ?? MeiloSkin.musicBrandAccent(context, override: null);
    final available = accent;
    final inactive = accent.withValues(alpha: widget.dark ? 0.34 : 0.28);

    // 高度自己说了算：父级 Stack 给多少就用多少。FittedBox 让 27 行字母
    // 在矮屏里等比缩小，而不是把 Column 撑破。
    //
    // letters 必须在 LayoutBuilder 里、用**实时**的 slotHeight 现搭：上一版在
    // 外面用字段 `_slotHeight`（首帧是默认 12），布局一变行高和字母就对不上，
    // 首帧/旋转/换字号时索引会整体偏移几格。
    return LayoutBuilder(
      builder: (context, constraints) {
        // 可用高度平分给 27 个字母：拖擦时用同一把尺子算下标。
        final slotHeight = constraints.maxHeight > 0
            ? constraints.maxHeight / kAlphabetLetters.length
            : 12.0;
        _slotHeight = slotHeight;
        final letters = Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final letter in kAlphabetLetters)
              SizedBox(
                height: slotHeight,
                child: Center(
                  child: Text(
                    letter,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      height: 1,
                      fontWeight: _active == letter
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _active == letter
                          ? accent
                          : widget.availableLetters.contains(letter)
                          ? available
                          : inactive,
                    ),
                  ),
                ),
              ),
          ],
        );
        return SizedBox(
          width: _barWidth,
          height: constraints.maxHeight,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerRight,
            children: [
              Positioned.fill(
                child: FittedBox(
                  fit: BoxFit.contain,
                  alignment: Alignment.center,
                  child: letters,
                ),
              ),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _start(d.localPosition.dy),
                  onVerticalDragStart: (d) => _start(d.localPosition.dy),
                  onVerticalDragUpdate: (d) => _update(d.localPosition.dy),
                  onVerticalDragEnd: (_) => _end(),
                  // 拖擦被系统/父级滚动打断时不会走 end/up：少了这一条，
                  // 浮出来的大字母会永远粘在屏幕上。
                  onVerticalDragCancel: _end,
                  onTapUp: (_) => _end(),
                  onTapCancel: _end,
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                right: _barWidth + 10,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedBuilder(
                      animation: _bubbleCtl,
                      builder: (context, _) {
                        final raw = _bubbleCtl.value.clamp(0.0, 1.0);
                        if (_shownLetter.isEmpty || raw <= 0.001) {
                          return const SizedBox.shrink();
                        }
                        final reduced = Motion.reduced(context);
                        final p = Curves.easeOutCubic.transform(raw);
                        final scale = reduced
                            ? 1.0
                            : lerpDouble(
                                0.78,
                                1.0,
                                (_active != null
                                        ? Motion.springSettle
                                        : Curves.easeOutCubic)
                                    .transform(raw),
                              )!;
                        final radius = BorderRadius.circular(24);
                        // 阴影挪到 ClipRRect 外层；BackdropFilter 不包在 Opacity 内，
                        // 改为随进度递增/递减 sigma，且退场完成后清空 _shownLetter。
                        return Transform.scale(
                          scale: scale,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: 0.16 * p,
                                  ),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: radius,
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 16 * p,
                                  sigmaY: 16 * p,
                                ),
                                child: Container(
                                  width: 48,
                                  height: 48,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: (widget.dark
                                            ? Colors.black
                                            : Colors.white)
                                        .withValues(
                                          alpha:
                                              (widget.dark ? 0.56 : 0.78) * p,
                                        ),
                                    borderRadius: radius,
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: (widget.dark ? 0.16 : 0.65) * p,
                                      ),
                                      width: 0.5,
                                    ),
                                  ),
                                  child: Opacity(
                                    opacity: p,
                                    child: Text(
                                      _shownLetter,
                                      style: TextStyle(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w700,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
