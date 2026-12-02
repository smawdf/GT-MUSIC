import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// 播放页动效的数值表 —— 全部照 MeiloX 的
/// `ui/component/player/component/applemusic/AppleMusicArtworkMotion.kt` 与
/// `AppleMusicPlayer.kt:184-262` 抄，改值前先回去看源码。
///
/// 为什么单独一个文件：这些不是「随便给个 300ms」的手感参数，而是**一条
/// 时间轴上的刻度**。MeiloX 的播放页不是三张页面换来换去 —— 它只有一个
/// 时钟 `lyricAnimFraction`（spring，damping 1.2 / stiffness 800），封面的
/// 位置尺寸、两套元信息文字的透明度、歌词的入场位移全部从同一个 p 派生。
/// 拆成多个独立动画就会出现「封面到了、字还在半路」的散架感。
///
/// 我们这边唯一不能照抄的是 Compose 的 `Animatable.animateTo(spec)`：Dart
/// 侧对应 `AnimationController.animateWith(SpringSimulation(...))`，
/// 同样的 spring 参数跑出来的物理曲线是一致的（`SpringDescription.withDampingRatio`
/// 内部就是 c = 2ζ√k，与 Compose 的 spring(dampingRatio, stiffness) 同义）。
abstract final class AmMotion {
  /// 两态主时钟：略过阻尼（1.2），一开始快、最后贴住不回弹。
  ///
  /// 800 的刚度在 360dp 宽的手机上大约 260ms 走完 63%，因为跨度是「整张封面
  /// 缩成 68dp」这么大的位移，用 tween(300) 会明显「匀速滑」，spring 则是先冲
  /// 后收 —— MeiloX 注释里那句「Fractional progress drives hundreds of pixels」
  /// 就是在说这个：默认 0.0001 的可见阈值不够细，0.01 会噌一下跳过去。
  static const double lyricDamping = 1.2;
  static const double lyricStiffness = 800;
  static const double lyricVisibleThreshold = 0.0001;

  /// 歌词 ↔ 队列的交叉淡入：出 250ms，入 250ms 但延迟 50ms —— 于是 50..250ms
  /// 两页同时在屏上（源码 :876 注释写的就是这个重叠窗口）。不是 300ms 的
  /// AnimatedSwitcher：那会把出页压到 300ms 才走完，看着钝。
  static const Duration detailFadeOut = Duration(milliseconds: 250);
  static const Duration detailFadeIn = Duration(milliseconds: 250);
  static const Duration detailFadeInDelay = Duration(milliseconds: 50);

  /// 换歌时封面自己的一次呼吸：淡入 + 从 0.92 放大到 1，250ms。
  ///
  /// 源码是 250（AppleMusicArtworkMotion.kt 的交叉淡入），早先取 400 偏慢：
  /// 换歌时歌名与胶囊早就换完了，封面还在慢慢鼓起来。
  static const Duration artworkSwap = Duration(milliseconds: 250);
  static const double artworkSwapScaleFrom = 0.92;

  /// 进度条按下 → 松开：源码 spring(dampingRatio = 0.6f, stiffness = 200f)
  /// （AppleMusicProgressSlider.kt:99-114）。欠阻尼（ζ<1）会轻微过冲，
  /// 轨道 7 → 12 的那一下有一点点「弹出来」的手感，不是线性变粗。
  static const double scrubDamping = 0.6;
  static const double scrubStiffness = 200;

  static SpringDescription get scrubSpring =>
      SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: scrubStiffness,
        ratio: scrubDamping,
      );

  /// 与 [lyricSimulation] 同一个注意点：必须 snapToEnd，否则松手后
  /// value 停在 0.9999x，按下态的缩放/透明度永远回不到精确的 0。
  static SpringSimulation scrubSimulation(
    double from,
    double to, {
    double velocity = 0,
  }) => SpringSimulation(scrubSpring, from, to, velocity, snapToEnd: true);

  static SpringDescription get lyricSpring =>
      SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: lyricStiffness,
        ratio: lyricDamping,
      );

  /// 给 `AnimationController.animateWith` 用。velocity 传当前速度可以做
  /// 「动画没走完就反向」的连续接管（源码 `animateTo` 同等行为）。
  ///
  /// `snapToEnd: true` 不是可选项。`AnimationController.animateWith`（SDK
  /// `animation_controller.dart:821`）没有 snapToEnd 参数，吸附只能由 simulation
  /// 自己做：`SpringSimulation.isDone` 的容差是「位移与速度都进入 ±0.001」，
  /// 到时间停下时 value 停在 0.9999x 而不是 1。播放页的落地判据全写成
  /// `>= 0.999`（`ui/now_playing.dart:597` 隐藏飞行标题行、`:1259` 显示队列槽位
  /// 内容），差这 0.001 就永远不成立 —— 实测表现是封面浮在队列面板顶端压住
  /// 「已播放」标题、当前曲那一行左侧没有封面。Compose 的 `animateTo` 是精确
  /// 落到 targetValue，所以这里必须显式吸附才能与上游同行为；Cupertino 的
  /// `route.dart:1210,1516` 开的就是同一个参数。
  static SpringSimulation lyricSimulation(
    double from,
    double to, {
    double velocity = 0,
  }) => SpringSimulation(lyricSpring, from, to, velocity, snapToEnd: true);
}

/// 封面态的元信息（歌名 / 进度 / 传输键 / 动作条）：p 走完就完全退场。
double amAlbumInfoAlpha(double p) => 1 - p.clamp(0.0, 1.0);

/// 歌词本体比文字晚一点进场：前 8% 的行程里歌词还是全透明，之后 82% 走完
/// （源码 `(p - 0.08) / 0.82`）。先让封面飞、再让词浮上来，两件事不同时发生。
double amLyricsAlpha(double p) =>
    ((p.clamp(0.0, 1.0) - 0.08) / 0.82).clamp(0.0, 1.0);

/// 歌词层的入场位移：从「封面态歌名行底下」滑到自己的视口顶端。
///
/// 不是简单上移 100dp：起点取歌名行下沿、终点取歌词视口顶端，所以任何屏幕
/// 高度下都是「正好从字底钻出来」，换机型不用重调。
double amLyricsTranslationY(
  double p, {
  required double albumInfoBottom,
  required double lyricViewportTop,
}) => (1 - p.clamp(0.0, 1.0)) * math.max(0, albumInfoBottom - lyricViewportTop);

class AmQueueArtworkTarget {
  const AmQueueArtworkTarget({required this.bounds, required this.opacity});

  final Rect bounds;
  final double opacity;
}

/// Keep the shared cover at the current queue header's clipped edge.
AmQueueArtworkTarget amQueueArtworkTarget({
  required Rect header,
  required double scrollOffset,
  required double viewportTop,
  required double viewportBottom,
}) {
  if (viewportBottom <= viewportTop) {
    return AmQueueArtworkTarget(bounds: header, opacity: 1);
  }
  final top = (header.top + scrollOffset).clamp(
    viewportTop - header.height,
    viewportBottom,
  );
  final bounds = header.shift(Offset(0, top - header.top));
  final visible =
      (math.min(bounds.bottom, viewportBottom) -
              math.max(bounds.top, viewportTop))
          .clamp(0.0, header.height);
  return AmQueueArtworkTarget(
    bounds: bounds,
    opacity: (visible / math.max(header.height, 1)).clamp(0.0, 1.0),
  );
}

/// Queue detail pages overlap the outgoing page by 50ms, then share a 250ms fade.
double amQueueDetailAlpha(double progress) =>
    ((progress.clamp(0.0, 1.0) - 1 / 6) * 1.2).clamp(0.0, 1.0);

/// 详情页（歌词 / 队列）的进出：透明度一路带，同时 scale 0.92→1。
///
/// 源码把 scale 和 alpha 绑在同一个值上（`:915-921`），好处是反向时不会
/// 「先缩小再变淡」出现两段感 —— 一个值往回走，视觉就是一条路。
double amDetailScale(double alpha) => 0.92 + 0.08 * alpha.clamp(0.0, 1.0);

/// 封面在两种尺寸之间的那一帧：位置 / 边长 / 圆角 / 投影全部一次插完。
class AmArtworkFrame {
  const AmArtworkFrame({
    required this.bounds,
    required this.cornerRadius,
    required this.shadowElevation,
  });

  /// 屏幕上真正画出来的矩形（已含播放暂停的缩放）。
  final Rect bounds;
  final double cornerRadius;

  /// 投影强度：0 表示完全不画 —— 小封面贴在歌词页顶上时不该有一圈阴影。
  final double shadowElevation;

  @override
  String toString() =>
      'AmArtworkFrame($bounds, r=$cornerRadius, shadow=$shadowElevation)';
}

/// 源码 `appleMusicArtworkFrame`（`AppleMusicArtworkMotion.kt:105-125`）：
/// 宽高先插值，再按缩放把左上角推开（变换中心保持居中），圆角跟着缩，
/// 投影乘 (1-p) 淡出。
AmArtworkFrame amArtworkFrame({
  required Rect normal,
  required Rect header,
  required double normalRadius,
  required double headerRadius,
  required double normalShadow,
  required double playbackScale,
  required double progress,
}) {
  final p = progress.clamp(0.0, 1.0);
  final w = normal.width + (header.width - normal.width) * p;
  final h = normal.height + (header.height - normal.height) * p;
  final s = playbackScale + (1.0 - playbackScale) * p;
  final left = normal.left + (header.left - normal.left) * p + w * (1 - s) / 2;
  final top = normal.top + (header.top - normal.top) * p + h * (1 - s) / 2;
  return AmArtworkFrame(
    bounds: Rect.fromLTWH(left, top, w * s, h * s),
    cornerRadius: (normalRadius + (headerRadius - normalRadius) * p) * s,
    shadowElevation: normalShadow * (1 - p) * s,
  );
}
