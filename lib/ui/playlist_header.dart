import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/motion.dart';
import 'common.dart';
import 'detail_scroll_header.dart';
import 'tint_face.dart';

/// 深滚动时无需持续通知封面和顶栏，回到零点时必须完全撤掉模糊。
void updatePlaylistScrollOffset(double raw, ValueNotifier<double> offset) {
  const limit = PlaylistDetailCover.maxSide + PlaylistDetailCover.titleEnd;
  final next = raw.clamp(-120.0, limit);
  if (next != 0 &&
      next != limit &&
      next != -120 &&
      (next - offset.value).abs() < 0.5) {
    return;
  }
  offset.value = next;
}

/// 在线歌单、自建歌单与加载占位共享相同的封面位置和投影。
class PlaylistDetailCover extends StatelessWidget {
  const PlaylistDetailCover({
    super.key,
    required this.covers,
    required this.size,
  });

  final List<String> covers;
  final double size;

  // MeiloX 的列表顶距 72dp，加上 PlaylistHeader 自身的 16dp。
  static const double top = 72 + 16;
  static const double maxSide = 300;
  static double sideFor(double width) =>
      ((width - 2 * 24) * 0.68).clamp(0.0, maxSide);

  // 正文标题在封面下方 22dp。标题滚入顶栏后才开始交接。
  static const double titleStart = top + 22 - 60;
  static const double titleEnd = titleStart + 44;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          boxShadow: [BoxShadow(color: Color(0x29000000), blurRadius: 18)],
        ),
        child: PlaylistMosaicCover(covers: covers, size: size, radius: 14),
      ),
    );
  }
}

/// 顶栏和页面共用取色动画，列表和按钮在取色过程中保持不变。
class PlaylistSurface extends StatelessWidget {
  const PlaylistSurface({
    super.key,
    required this.tint,
    required this.scrollOffset,
    required this.topBar,
    required this.child,
  });

  final Color tint;
  final ValueListenable<double> scrollOffset;
  final Widget topBar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edgeHeight =
        MediaQuery.paddingOf(context).top + PlaylistDetailCover.top;
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: tint),
      duration: Motion.of(context, const Duration(milliseconds: 420)),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, animatedTint, content) {
        final colors = TintFace(animatedTint ?? tint).page;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
              stops: const [0.0, 0.55, 1.0],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              content!,
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: edgeHeight,
                child: IgnorePointer(
                  child: DetailScrollBuilder(
                    offset: scrollOffset,
                    select: (offset) => (offset / 52).clamp(0.0, 1.0),
                    builder: (context, progress, _) => _PlaylistScrollEdge(
                      height: edgeHeight,
                      progress: progress,
                      color: colors[1],
                    ),
                  ),
                ),
              ),
              topBar,
            ],
          ),
        );
      },
    );
  }
}

class _PlaylistScrollEdge extends StatelessWidget {
  const _PlaylistScrollEdge({
    required this.height,
    required this.progress,
    required this.color,
  });

  final double height;
  final double progress;
  final Color color;

  static final _blur = ui.ImageFilter.blur(
    sigmaX: 14,
    sigmaY: 14,
    tileMode: TileMode.clamp,
  );

  @override
  Widget build(BuildContext context) {
    if (progress <= 0) return const SizedBox.shrink();
    final highContrast = MediaQuery.highContrastOf(context);
    final maskColor = highContrast ? color : Colors.white;
    // 只在按钮下沿附近的 44dp 内渐隐，刘海或状态栏高度不改变羽化宽度。
    final mask = LinearGradient(
      begin: FractionalOffset(0.5, 1 - 44 / height),
      end: Alignment.bottomCenter,
      colors: [
        maskColor.withValues(alpha: progress),
        maskColor.withValues(alpha: progress * 0.85),
        maskColor.withValues(alpha: progress * 0.5),
        maskColor.withValues(alpha: progress * 0.15),
        maskColor.withValues(alpha: 0),
      ],
    );
    if (highContrast) {
      return DecoratedBox(decoration: BoxDecoration(gradient: mask));
    }
    return ClipRect(
      child: BackdropFilter(
        filter: _blur,
        child: CustomPaint(
          foregroundPainter: _EdgeMask(mask),
          child: ColoredBox(color: color.withValues(alpha: 0.54)),
        ),
      ),
    );
  }
}

/// 直接在 BackdropFilter 的图层上羽化。外包 ShaderMask 会先建空白离屏层，
/// 使滤镜采不到下方滚动的封面和文字。
class _EdgeMask extends CustomPainter {
  const _EdgeMask(this.gradient);

  final LinearGradient gradient;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = gradient.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_EdgeMask oldDelegate) => gradient != oldDelegate.gradient;
}
