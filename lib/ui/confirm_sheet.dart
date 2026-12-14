import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';

/// 破坏性动作的确认表：一张说明卡 + 一张动作卡。
///
/// 为什么要有它：退出登录、清空收听历史、删除音源脚本，原来全挂在行尾一个
/// 小字形上，点下去就执行、而且回不来。iOS 的规矩是这类动作先确认再动手，
/// 这里照同一套做 —— 滑掉表、点「取消」、按返回键，都等于没发生。
///
/// 只给「一次点击换不回数据」的动作用它。预加载档位、主题这类能当场改回来
/// 的设置不要挂确认，确认太多等于没有确认。
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  String? message,
  required String action,
}) async {
  final ok = await showIosModalSheet<bool>(
    context: context,
    isScrollControlled: false,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (ctx) =>
        _ConfirmSheet(title: title, message: message, action: action),
  );
  return ok == true;
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.title,
    this.message,
    required this.action,
  });

  final String title;
  final String? message;
  final String action;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          MeiloSkin.pagePad,
          0,
          MeiloSkin.pagePad,
          10,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 36,
              height: 5,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: MeiloSkin.hairline(dark),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            IosGroupedCard(
              dark: dark,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    16,
                    IosKit.rowInset,
                    14,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: MeiloType.headline(tracking),
                      ),
                      if (message != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            message!,
                            textAlign: TextAlign.center,
                            style: MeiloType.footnote(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            IosGroupedCard(
              dark: dark,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: _GlassSlideToConfirm(
                    label: action,
                    dark: dark,
                    onConfirm: () {
                      HapticFeedback.mediumImpact();
                      Navigator.of(context).pop(true);
                    },
                  ),
                ),
                _SheetAction(
                  label: '取消',
                  color: MeiloSkin.text(dark),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(context).pop(false);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 表内的一行动作：52 高、居中、无图标（iOS 动作表的排版）。
class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => Container(
        height: 52,
        alignment: Alignment.center,
        color: pressed
            ? MeiloSkin.hairline(iosIsDark(context)).withValues(alpha: 0.5)
            : null,
        child: Text(
          label,
          style: MeiloType.body(
            tracking,
          ).copyWith(fontSize: 17, fontWeight: FontWeight.w600, color: color),
        ),
      ),
    );
  }
}

/// 液态玻璃右滑确认：胶囊轨 + 跟手玻璃拇指。
///
/// 可访问性优先于手势 —— 轨中央保留唯一一份 label，轻点即确认，
/// 测试与 VoiceOver/TalkBack 都能命中；右滑到 82% 自动吸附并确认。
class _GlassSlideToConfirm extends StatefulWidget {
  const _GlassSlideToConfirm({
    required this.label,
    required this.dark,
    required this.onConfirm,
  });

  final String label;
  final bool dark;
  final VoidCallback onConfirm;

  static const double height = 52;
  static const double thumb = 44;
  static const double edge = 4;
  static const double threshold = 0.82;

  @override
  State<_GlassSlideToConfirm> createState() => _GlassSlideToConfirmState();
}

class _GlassSlideToConfirmState extends State<_GlassSlideToConfirm>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  double _progress = 0;
  bool _done = false;
  double _from = 0;
  double _target = 0;

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  /// 当前进度：回弹动画期间用控制器插值，其余时刻用手势值。
  double get _value =>
      _spring.isAnimating ? _from + (_target - _from) * _spring.value : _progress;

  void _animateTo(double target) {
    if (Motion.reduced(context)) {
      _spring.stop();
      setState(() => _progress = target);
      return;
    }
    if ((_progress - target).abs() < 0.001) {
      setState(() => _progress = target);
      return;
    }
    _from = _value;
    _target = target;
    _spring
      ..reset()
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          setState(() => _progress = target);
        }
      });
    _spring.animateTo(
      1,
      curve: target == 0 ? Motion.springSettle : Curves.easeOutBack,
    );
  }

  void _commit() {
    if (_done) return;
    HapticFeedback.mediumImpact();
    setState(() => _done = true);
    _animateTo(1);
    widget.onConfirm();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final danger = MeiloSkin.destructive(widget.dark);
    final trackColor = widget.dark
        ? const Color(0x26FF6B6B)
        : const Color(0x1FFF453A);
    final highlight = widget.dark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.72);

    return Semantics(
      button: true,
      label: widget.label,
      hint: '轻点确认，或向右滑动到底',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final travel = math.max(
            0.0,
            width - 2 * _GlassSlideToConfirm.edge - _GlassSlideToConfirm.thumb,
          );
          return AnimatedBuilder(
            animation: _spring,
            builder: (context, child) {
              final p = _value;
              final fade = (1 - p * 2.3).clamp(0.0, 1.0);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _commit,
                onHorizontalDragUpdate: (details) {
                  if (_done) return;
                  final box = context.findRenderObject() as RenderBox?;
                  if (box == null || travel <= 0) return;
                  final local = box.globalToLocal(details.globalPosition);
                  setState(() {
                    _progress = ((local.dx - _GlassSlideToConfirm.edge) / travel)
                        .clamp(0.0, 1.0);
                  });
                },
                onHorizontalDragEnd: (details) {
                  if (_done) return;
                  if (_progress >= _GlassSlideToConfirm.threshold) {
                    _commit();
                  } else {
                    _animateTo(0);
                  }
                },
                child: SizedBox(
                  width: width,
                  height: _GlassSlideToConfirm.height,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: <Widget>[
                      Container(
                        width: width,
                        height: _GlassSlideToConfirm.height,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            _GlassSlideToConfirm.height / 2,
                          ),
                          gradient: LinearGradient(
                            colors: <Color>[
                              trackColor,
                              trackColor.withValues(alpha: 0.45),
                            ],
                          ),
                          border: Border.all(color: highlight, width: 1),
                        ),
                      ),
                      Positioned.fill(
                        child: Opacity(
                          opacity: fade,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Text(
                                widget.label,
                                style: MeiloType.body(tracking).copyWith(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: danger,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                 AppIcons.chevronForwardIos,
                                size: 13,
                                color: danger.withValues(alpha: 0.55),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: _GlassSlideToConfirm.edge + p * travel,
                        top: (_GlassSlideToConfirm.height -
                                _GlassSlideToConfirm.thumb) /
                            2,
                        child: Container(
                          width: _GlassSlideToConfirm.thumb,
                          height: _GlassSlideToConfirm.thumb,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.24),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.62),
                              width: 1,
                            ),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.18),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Icon(
                            _done ? AppIcons.check : AppIcons.chevronRight,
                            size: 22,
                            color: _done ? danger : danger.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
