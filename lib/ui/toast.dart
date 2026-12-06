import 'dart:async';

import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';

import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'surface.dart';

/// 全局提示通道。web 版用 `#toast` 单例元素 + 2.1s 定时收起，这里同构。
///
/// 文案与图标分开两个 notifier：`toastMsg` 的 2100ms 生命周期是全局契约
///（既有单测直接读它并在 3 秒后排空），图标只是随文案一起写入的装饰，
/// 文案清空时胶囊整体淡出，不需要再给图标单独挂定时器。
final ValueNotifier<String> toastMsg = ValueNotifier<String>('');

/// 当前提示的语义图标。null = 纯文字胶囊。
final ValueNotifier<IconData?> toastIcon = ValueNotifier<IconData?>(null);

Timer? _toastTimer;

void showToast(String msg, {IconData? icon}) {
  toastMsg.value = msg;
  // 没有显式图标时按文案推断；推断不出来就走纯文字胶囊。
  toastIcon.value = icon ?? inferToastIcon(msg);
  _toastTimer?.cancel();
  _toastTimer = Timer(const Duration(milliseconds: 2100), () {
    toastMsg.value = '';
  });
}

/// 高频反馈文案 → 语义图标。纯函数、零副作用，便于单测逐条锁住。
///
/// 顺序有意义：「取消收藏」必须先于「收藏」命中，否则取消收藏会被判成加收藏。
IconData? inferToastIcon(String msg) {
  if (msg.contains('取消收藏')) return AppIcons.favorite;
  if (msg.contains('收藏')) return AppIcons.favoriteFilled;
  if (msg.contains('下一首播放')) return AppIcons.play;
  if (msg.contains('歌单') || msg.contains('播放队列')) {
    return AppIcons.playlistAdd;
  }
  if (msg.contains('置顶')) return AppIcons.pinFilled;
  if (msg.contains('复制')) return AppIcons.copy;
  if (msg.contains('下载')) return AppIcons.download;
  if (msg.contains('移除') || msg.contains('删除')) return AppIcons.delete;
  if (msg.contains('定时')) return AppIcons.sleep;
  return null;
}

/// 覆盖在整屏之上的提示层。必须放在 Stack 的最上层。
///
/// Apple Music 的顶部胶囊 HUD：从状态栏下方滑入，独立于页面滚动位置；
/// 2100ms 生命周期由 [showToast] 控制，这里只负责把 same message 画成
/// 「滑入 → 停留 → 原路滑出」的一段对称动画。
class ToastLayer extends StatefulWidget {
  const ToastLayer({super.key});

  @override
  State<ToastLayer> createState() => _ToastLayerState();
}

class _ToastLayerState extends State<ToastLayer> {
  /// 保留最后一条非空文案：清空通知只驱动淡出，胶囊不会在淡出途中变成空壳。
  String _shown = '';

  void _onToast() {
    // 文案清空不在这里动 _shown（让淡出保留最后一帧内容）。
    if (toastMsg.value.isNotEmpty && toastMsg.value != _shown) {
      setState(() => _shown = toastMsg.value);
    }
  }

  void _onIcon() => setState(() {});

  @override
  void initState() {
    super.initState();
    _shown = toastMsg.value;
    toastMsg.addListener(_onToast);
    toastIcon.addListener(_onIcon);
  }

  @override
  void dispose() {
    toastMsg.removeListener(_onToast);
    toastIcon.removeListener(_onIcon);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: toastMsg,
      builder: (_, msg, _) {
        final visible = msg.isNotEmpty;
        final reduced = Motion.reduced(context);
        // 可见（或减弱动画）时落在原位、原尺寸；不可见时缩到 0.92 并上移，
        // 于是入场是「从上方小一号滑入」，退场是「缩回上方」。
        final offset = visible || reduced ? Offset.zero : const Offset(0, -0.35);
        final scale = visible || reduced ? 1.0 : 0.92;
        final curve = visible ? Motion.springSettle : Curves.easeOutCubic;
        final animDuration = Motion.of(
          context,
          visible ? Motion.base : Motion.fast,
        );
        return IgnorePointer(
          child: AnimatedOpacity(
            duration: Motion.fast,
            curve: Curves.easeOutCubic,
            opacity: visible ? 1 : 0,
            child: AnimatedSlide(
              duration: animDuration,
              offset: offset,
              curve: curve,
              child: AnimatedScale(
                duration: animDuration,
                scale: scale,
                curve: curve,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        top: 12,
                        left: 20,
                        right: 20,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: _shown.isEmpty
                            ? const SizedBox.shrink()
                            : _AmHudPill(
                                key: const ValueKey<String>('am-hud-pill'),
                                message: _shown,
                                icon: toastIcon.value,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 顶部胶囊本体：亮色是纯白 + 发丝边 + 柔投影，暗色是深炭灰同构处理。
/// 不透明底是刻意的 —— 提示压在会滚动的封面上，玻璃底纹会让正文忽明忽暗。
class _AmHudPill extends StatelessWidget {
  const _AmHudPill({super.key, required this.message, this.icon});

  final String message;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tone = SurfaceTone.of(context, dark: dark);
    final accent = iosAccent(context);
    // 正文墨色走皮肤语义 token（浅色黑 / 深色白），不再写死 #1C1C1E。
    final ink = MeiloSkin.text(dark);
    return Material(
      color: tone.fill,
      borderRadius: BorderRadius.circular(999),
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tone.fill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tone.border),
          boxShadow: dark
              ? const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 20,
                    offset: Offset(0, 8),
                  ),
                ]
              : const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x2E000000),
                    blurRadius: 18,
                    offset: Offset(0, 6),
                  ),
                ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...<Widget>[
                Icon(icon, size: 15, color: accent),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.footnote(iosTracking(context)).copyWith(
                    color: ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
