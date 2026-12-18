import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

/// 把一次滚动的落点直接算成「整卡位」。
///
/// 纯函数，便于单元测试；[pixels] 是当前偏移，[velocity] 是松手瞬间的速度
/// （单位 px/s，正向表示向列表尾部滑）。节奏刻意做成接近 iOS
/// `UIScrollView.decelerationRate = .fast`：
///  - 轻微松手（|v| < 120）只就近吸附；
///  - 每多 1400 px/s 多走一张，单次最多三张；
///  - 前向用 `page.floor()` 起步、后向用 `page.ceil()` 起步，保证「往前翻」
///    至少前进一张、「往后翻」至少退回一张，不会在拖到一半时原地弹回。
///
/// [step] <= 0 时没有卡位概念，原样夹到可滚动区间即可。
double snapTargetPixels({
  required double pixels,
  required double velocity,
  required double step,
  required double minScrollExtent,
  required double maxScrollExtent,
}) {
  if (step <= 0) {
    return pixels.clamp(minScrollExtent, maxScrollExtent);
  }
  final page = pixels / step;
  late final int targetIndex;
  if (velocity >= 120.0) {
    final cards = 1 + ((velocity - 120.0) / 1400.0).floor().clamp(0, 3);
    targetIndex = page.floor() + cards;
  } else if (velocity <= -120.0) {
    final cards = 1 + ((-velocity - 120.0) / 1400.0).floor().clamp(0, 3);
    targetIndex = page.ceil() - cards;
  } else {
    targetIndex = page.round();
  }
  return (targetIndex * step).clamp(minScrollExtent, maxScrollExtent);
}

/// 原生吸附物理：把卡位吸附做进 [createBallisticSimulation]，松手后一次连续
/// 弹簧运动直接落到目标卡位，没有「滚动结束 → 再 animateTo」的停顿。
///
/// 边界上的回弹仍交给 [parent]（通常是 [BouncingScrollPhysics]），所以两端
/// 保留 iOS 的橡皮筋手感。
class SnapScrollPhysics extends ScrollPhysics {
  const SnapScrollPhysics({required this.step, super.parent});

  /// 吸附步长 = 卡片宽 + 间距。
  final double step;

  @override
  SnapScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SnapScrollPhysics(step: step, parent: buildParent(ancestor));
  }

  static final SpringDescription _snapSpring =
      SpringDescription.withDampingRatio(
    mass: 0.8,
    stiffness: 260,
    ratio: 0.96,
  );

  @override
  SpringDescription get spring => _snapSpring;

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    // 两端越界时让父物理（BouncingScrollPhysics）处理回弹。
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final target = snapTargetPixels(
      pixels: position.pixels,
      velocity: velocity,
      step: step,
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 0.5 &&
        velocity.abs() < toleranceFor(position).velocity) {
      return null;
    }
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: toleranceFor(position),
    );
  }
}

/// 横滑卡排：松手后按「卡宽 + 间距」吸附到整卡位（对应源码
/// `rememberSnapFlingBehavior(SnapPosition.Start)`）。首页的继续聆听/每日推荐/
/// 热门歌单、发现页的题材行与榜单行、歌手页的专辑条共用这一份。
///
/// 做成 [StatefulWidget] 只为一件事：控制器必须跟这张表同生共死。以前每次
/// build 都新建一个 [ScrollController]，父级一重建（播放进度、主题切换）滚动
/// 位置就归零，旧的那个还没人释放。
class SnapRow extends StatefulWidget {
  const SnapRow({
    super.key,
    required this.height,
    required this.step,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.spacing = 12,
    this.scrollCacheExtent,
    this.physics = const BouncingScrollPhysics(),
  });

  /// 整行定高（横向 ListView 的交叉轴高度，必须给，否则卡被裁下半截）。
  final double height;

  /// 吸附步长 = 卡片宽 + 间距。
  final double step;

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// 行内边距（默认左右 16，与 MeiloSkin.pagePad 同值）。
  final EdgeInsets padding;

  /// 卡间距（默认 12）。
  final double spacing;

  /// 垂直列表预先装入多排时，控制每排在水平方向提前装入的卡片数。
  final ScrollCacheExtent? scrollCacheExtent;

  /// 边界物理（默认 iOS 回弹）；卡位吸附始终由 [SnapScrollPhysics] 负责。
  final ScrollPhysics physics;

  @override
  State<SnapRow> createState() => _SnapRowState();
}

class _SnapRowState extends State<SnapRow> {
  // keepScrollOffset:false —— 换 Tab / 重建后从第一张完整开始。
  late final ScrollController _controller = ScrollController(
    keepScrollOffset: false,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        scrollCacheExtent: widget.scrollCacheExtent,
        padding: widget.padding,
        physics: SnapScrollPhysics(step: widget.step, parent: widget.physics),
        itemCount: widget.itemCount,
        separatorBuilder: (_, _) => SizedBox(width: widget.spacing),
        // ListView 默认给每个子项加重绘边界，卡片无需再套一层。
        itemBuilder: widget.itemBuilder,
      ),
    );
  }
}
