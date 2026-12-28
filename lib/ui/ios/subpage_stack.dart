import 'package:flutter/material.dart';

import '../../core/motion.dart';
import 'edge_swipe_back.dart';

/// 子页栈里的一页。
///
/// [id] 是这一页的身份：栈只比较 id，不比较 widget 实例 —— 这样宿主每次
/// 重建都塞进来一个新的 [builder] 闭包（捕获最新的 state）也不会被误判成
/// 「换了一页」而重放动画。缺了它，`setState` 一次就会整栈推入一遍。
class IosSubpageEntry extends Builder {
  const IosSubpageEntry({super.key, required this.id, required super.builder});

  /// 唯一标识（同一层里不能重复）。
  final String id;
}

/// iOS 风格的 Tab 内子页推入栈（`root → group → deep`）。
///
/// 为什么不用 Navigator：全站是单壳 + 底部玻璃簇，推整页会把底栏盖掉、
/// 并把页面底色换成不透明 Scaffold 底。这里的栈只在自己的矩形里演一层
/// 「推入」，底栏与主题透底画布全程留在原位。
///
/// 动画（Apple Music 口径）：
/// - 顶层页从右 `100% → 0%` 滑入，自带左侧 [shadowWidth] 的柔和投影；
/// - 底层页同步 `0 → -parallaxFactor` 视差左移，并叠一层
///   `0 → dimOpacity` 的轻暗遮罩；
/// - 推入与退出**各自**是独立 ease-out 曲线（[pushCurve] / [popCurve]），
///   绝不把推入曲线倒放成 easeIn —— 那会让返回看起来先慢后快、像被拽住；
/// - 中途改主意（推入动画没播完就要求退出）会顺着当前进度平滑反向，
///   不硬切、不跳帧。
///
/// 挂载策略：**页面永不销毁**（除了真正退出栈顶那一页）。非相邻页处于
/// [Offstage]，相邻页在动画 / 跟手期间坐在视差槽位里 —— 父级
/// `CustomScrollView` 的滚动位置、吸顶栏的毛玻璃状态都 100% 原样保留，
/// 返回时零闪烁。
///
/// 绘制策略（2026-11 卡顿根因修复）：
/// 1. 每个槽位的内容都套一层 [RepaintBoundary]，且放在位移 [Transform] 的
///    **内侧**：推入 / 退出 / 右滑跟手那 350ms 里变的是「这一层位图的偏移」，
///    子页一次都不重绘（也就不会再触发底部液态玻璃底栏重抓背景）；
/// 2. 非根层垫一层不透明画布（[pageDecoration]），消灭透明底造成的文字透叠
///    与「两块整屏各画一遍再混合」的双倍过绘；
/// 3. 从 [didUpdateWidget] 进来的对齐不再嵌套 `setState`（那一帧本来就要
///    build），新页首帧以 `value = 0` 完成首次 layout / rasterize，动画从
///    下一帧才起跑 —— 首帧只付一笔构建 + 一次栅格。
class IosSubpageStack extends StatefulWidget {
  const IosSubpageStack({
    super.key,
    required this.pages,
    required this.onPop,
    this.pushDuration = const Duration(milliseconds: 350),
    this.popDuration = const Duration(milliseconds: 320),
    this.pushCurve = const Cubic(0.32, 0.72, 0, 1),
    this.popCurve = Curves.easeOutCubic,
    this.parallaxFactor = 0.28,
    this.dimOpacity = 0.10,
    this.shadowWidth = 18,
    this.edgeSwipeEnabled = true,
    this.pageDecoration,
  });

  /// 有序页面列表：索引 0 是根页，最后一项是顶层页。
  ///
  /// 长度 +1 = 推入（顶层页从右滑入）；长度 -1 = 退出（顶层页右滑离场）。
  /// 宿主只管报「现在应该有哪些页」，「要不要播动画」由这里推导。
  final List<IosSubpageEntry> pages;

  /// 顶层页被左边缘右滑甩出时回调（宿主据此把 pages 缩短一层）。
  final VoidCallback onPop;

  /// 推入时长 / 曲线（`Cubic(0.32, 0.72, 0, 1)`：起手快、落位轻）。
  final Duration pushDuration;
  final Curve pushCurve;

  /// 退出时长 / 曲线（独立的 ease-out，不是推入曲线的倒放）。
  final Duration popDuration;
  final Curve popCurve;

  /// 底层页左移比例（0.28 = 屏宽的 28%，iOS 推入的经典视差）。
  final double parallaxFactor;

  /// 底层页遮罩终值（推入完成时的暗度）。
  final double dimOpacity;

  /// 顶层页左侧投影宽度（dp）。
  final double shadowWidth;

  /// 顶层页是否支持左边缘右滑返回（只有一层时不生效）。
  final bool edgeSwipeEnabled;

  /// 非根层页面的画布底色（不透明）。
  ///
  /// 为什么必须有：子页是**透明底**——它只画自己的列表，透出来的是宿主页的
  /// 纸面。推入 / 跟手期间顶层页盖在父页上，透明底会让两层文字直接叠影
  /// （父页的目录标题从子页行缝里透出来），GPU 还要把两块整屏各画一遍再
  /// 混合，等于双倍过绘。垫一层与主题完全一致的底色之后，顶层页是一块
  /// 干净的不透明画布，落位时又与主页面背景 100% 同色，看不出接缝。
  ///
  /// 不传时退化成 [ThemeData.scaffoldBackgroundColor]（测试与旧调用点不必
  /// 改动就能拿到一块不透明底）。
  final BoxDecoration? pageDecoration;

  @override
  State<IosSubpageStack> createState() => _IosSubpageStackState();
}

/// 栈的内部阶段。推进期与退出期各自独立，方便中途反向。
enum _Phase { idle, pushing, popping }

class _IosSubpageStackState extends State<IosSubpageStack>
    with SingleTickerProviderStateMixin {
  /// 静态左缘投影：最大 alpha 0x3D/255≈0.24，配合 Opacity((1-p)) 与原
  /// 0.24 * (1-p) 视觉完全一致；推入 / 侧滑每帧不重建 Gradient。
  static const _shadowDecoration = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: <Color>[Color(0x00000000), Color(0x3D000000)],
    ),
  );

  /// 顶层页的「就位度」：1 = 完全就位，0 = 整页在右侧屏外。
  ///
  /// 跟手拖拽时由 [IosEdgeSwipeBack] 的进度反推着写，
  /// 程序推入 / 退出时由自己的动画写。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.pushDuration,
    value: 1,
  );

  /// 当前真实挂载的页面（可能比 `widget.pages` 多一层：退出动画还没播完）。
  final List<IosSubpageEntry> _mounted = <IosSubpageEntry>[];

  _Phase _phase = _Phase.idle;

  @override
  void initState() {
    super.initState();
    // 首帧就是目标深度：从深层恢复（热重启 / 测试直接 openGroup）时不该
    // 把整条链路重放一遍推入动画。
    _mounted.addAll(widget.pages);
    _controller.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(IosSubpageStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.pages, widget.pages) ||
        oldWidget.pages.length != widget.pages.length) {
      // 本回调发生在 Flutter 正在重建这一棵子树的时候，紧接着就会执行
      // [build]。这里再 setState 只是把同一帧重新标脏一次（整栈重建两遍、
      // 新页首帧多付一笔构建），所以走 `fromUpdate` 分支直接改 [_mounted]。
      _reconcile(fromUpdate: true);
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  /// 两段列表的公共前缀长度。
  int _commonPrefix(List<IosSubpageEntry> desired) {
    var n = 0;
    while (n < desired.length &&
        n < _mounted.length &&
        desired[n].id == _mounted[n].id) {
      n++;
    }
    return n;
  }

  /// 把「应该有哪些页」对齐到挂载列表：该推的推、该退的退。
  ///
  /// [fromUpdate] = 从 [didUpdateWidget] 进来的：那一帧本来就要 build，
  /// 所有对 [_mounted] 的改动直接落，不再嵌套 setState。
  void _reconcile({bool fromUpdate = false}) {
    if (!mounted) return;
    final desired = widget.pages;
    if (desired.isEmpty) return;

    final int common = _commonPrefix(desired);
    final bool divergent = common < _mounted.length && common < desired.length;
    if (divergent) {
      // 中段身份对不上（例如从目录直接跳另一个板块，跳过了中间那层）：
      // 这不是「进一层 / 退一层」，没有可演的过渡，直接对齐最稳。
      _phase = _Phase.idle;
      if (_controller.isAnimating) _controller.stop();
      void align() {
        _mounted
          ..clear()
          ..addAll(desired);
      }

      if (fromUpdate) {
        align();
      } else {
        setState(align);
      }
      _controller.value = 1.0;
      return;
    }

    // 公共前缀的 builder 换成最新的闭包（State 由 KeyedSubtree 保住）。
    for (var i = 0; i < common; i++) {
      _mounted[i] = desired[i];
    }

    // 退出动画还没播完，宿主又把「正在退的那一页」重新打开了（可能还顺带
    // 压了更深一层）。若照常等 _onStatus 收尾，_finishPop 会 removeLast 把
    // 刚打开的同 id 页一起清掉，随后 _reconcile 再 push 一个全新实例 ——
    // 页面状态（滚动位置 / 表单 / 折叠头）全丢，视觉上还闪一下。
    // 改成就地反向：阶段先切 pushing，旧退场回调就走不到 _finishPop；
    // 用 push 曲线平滑滑回 1.0，实例与 State 全程保留，收尾仍由 _onStatus
    // 的 pushing 分支统一做 idle + reconcile，状态机不残留额外监听。
    final int poppingIndex = _mounted.length - 1;
    if (_phase == _Phase.popping &&
        poppingIndex >= 0 &&
        desired.length > poppingIndex &&
        desired[poppingIndex].id == _mounted[poppingIndex].id) {
      if (Motion.reduced(context)) {
        _phase = _Phase.idle;
        _controller.value = 1.0;
      } else {
        _phase = _Phase.pushing;
        _controller.animateTo(
          1.0,
          duration: widget.pushDuration,
          curve: widget.pushCurve,
        );
        // 非 idle 时 _requestPush 会先返回，等反向收尾后由 _onStatus
        // 触发的 _reconcile 把更深的页补推上。
        return;
      }
    }

    if (desired.length > _mounted.length) {
      // 一次只推一层：动画播完（_onStatus）会再对齐一次，于是「要求跳两层」
      // 得到的是两段连贯的推入，而不是一帧之内两个人同时从右边冒出来。
      _requestPush(desired[_mounted.length], fromUpdate: fromUpdate);
      return;
    }
    if (_mounted.length > desired.length) {
      // 同理：一次只退一层，连按返回会看到一层层退出去。
      _requestPop();
    }
  }

  /// 推入一层。
  ///
  /// 起跑时机：[_controller.value] 先压到 0，新页就在这一帧以「整页在右侧
  /// 屏外」完成第一次 layout / rasterize（RepaintBoundary 那一层位图只画
  /// 一次）；`animateTo` 的 ticker 首帧要等下一次帧调度才回来，所以真正的
  /// 350ms 位移从下一帧才开始 —— 首帧只付一笔构建 + 一次栅格，不与动画抢
  /// 预算。
  void _requestPush(IosSubpageEntry entry, {bool fromUpdate = false}) {
    if (_phase != _Phase.idle) return;
    // 从 didUpdateWidget 进来时**不能** setState：那一帧立刻就会 build，
    // 再标脏只是让整栈在同一帧里重建两次。
    if (fromUpdate) {
      _mounted.add(entry);
    } else {
      setState(() {
        _mounted.add(entry);
      });
    }
    if (Motion.reduced(context)) {
      _controller.value = 1.0;
      return;
    }
    _phase = _Phase.pushing;
    _controller.value = 0.0;
    _controller.animateTo(
      1.0,
      duration: widget.pushDuration,
      curve: widget.pushCurve,
    );
  }

  void _requestPop() {
    if (_phase == _Phase.popping) return;
    final double from = _controller.value.clamp(0.0, 1.0);
    // 已经在屏外（左边缘甩出 / 还没滑进来）：没有可播的退出动画。
    if (from <= 0.001 || Motion.reduced(context)) {
      _finishPop();
      return;
    }
    setState(() => _phase = _Phase.popping);
    _controller.animateTo(
      0.0,
      // 按剩余距离缩短时长：从 80% 处退出去不该和从 100% 处一样慢。
      duration: Duration(
        microseconds: (widget.popDuration.inMicroseconds * from).round().clamp(
          widget.popDuration.inMicroseconds ~/ 4,
          widget.popDuration.inMicroseconds,
        ),
      ),
      curve: widget.popCurve,
    );
  }

  void _finishPop() {
    _phase = _Phase.idle;
    // 兜底：收尾这一刻宿主可能已经把正在退的页重新打开了。此时不能再
    // removeLast，否则旧退场回调依旧会把新页清掉；保留实例，直接对齐。
    final int poppingIndex = _mounted.length - 1;
    final bool stillDesired =
        poppingIndex >= 0 &&
        widget.pages.length > poppingIndex &&
        widget.pages[poppingIndex].id == _mounted[poppingIndex].id;
    if (_mounted.length > 1 && !stillDesired) {
      setState(() => _mounted.removeLast());
    }
    _controller.value = 1.0;
    _reconcile();
  }

  void _onStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.reverse) {
      return;
    }
    // `animateTo` 不论方向一律把 `_direction` 记成 forward，所以**退回**播完
    // 报的也是 completed，不是 dismissed。收尾只看当前阶段，不看状态名 ——
    // 早先按 dismissed 判，程序化返回永远收不了尾，顶层页会一直挂在栈里。
    if (_phase == _Phase.pushing && status == AnimationStatus.completed) {
      setState(() => _phase = _Phase.idle);
      _controller.value = 1.0;
      _reconcile();
      return;
    }
    if (_phase == _Phase.popping) {
      _finishPop();
    }
  }

  /// 左边缘跟手：`progress = 1` 表示顶层页已经被拖到屏外。
  void _onEdgeProgress(double progress) {
    // 推入 / 退出动画期间不接受跟手，免得两条时间线打架。
    if (_phase != _Phase.idle) return;
    final double value = (1.0 - progress).clamp(0.0, 1.0);
    if (value == _controller.value) return;
    _controller.value = value;
  }

  void _onEdgeDismiss() {
    if (_phase != _Phase.idle) return;
    widget.onPop();
  }

  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    final int top = _mounted.length - 1;
    if (top < 0) return const SizedBox.shrink();
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.hardEdge,
      children: <Widget>[
        for (var i = 0; i <= top; i++)
          Positioned.fill(
            key: ValueKey<String>('ios-subpage-slot-${_mounted[i].id}'),
            child: _slot(i, top, width),
          ),
      ],
    );
  }

  Widget _slot(int index, int top, double width) {
    final IosSubpageEntry entry = _mounted[index];
    final bool isTop = index == top;

    // 页面本体：结构里只出现一次，且位置永远相同 —— 角色（top / under /
    // ancestor）变化时只换外层几何，不重建这一棵子树。这是「父页滚动位置
    // 与顶栏模糊状态原样保留」的前提。
    final Widget page = KeyedSubtree(
      key: ValueKey<String>('ios-subpage-page-${entry.id}'),
      // 退场结束只摘掉旧顶页。宿主没有传入新配置时，复用已经构建的父页。
      child: entry,
    );

    // 每一页都挂着同一条返回手势链，只有顶层且处于静止态（非推入/退出动画中）才启用。
    final Widget swipe = IosEdgeSwipeBack(
      key: const ValueKey<String>('ios-subpage-swipe'),
      enabled:
          isTop &&
          widget.edgeSwipeEnabled &&
          _mounted.length > 1 &&
          _phase == _Phase.idle,
      applyTranslation: false,
      drawShadow: false,
      onProgressChanged: isTop ? _onEdgeProgress : null,
      onDismiss: _onEdgeDismiss,
      child: page,
    );

    // 非根层垫不透明画布：子页本身是透明底，滑入时父页的文字会从缝里
    // 透出来（叠影），而且两块整屏各画一遍再混合 = 双倍过绘。在这里算一次
    // （每帧的 builder 里不再做 Theme 查找）。
    final BoxDecoration? canvas = index > 0
        ? (widget.pageDecoration ??
              BoxDecoration(color: Theme.of(context).scaffoldBackgroundColor))
        : null;

    return AnimatedBuilder(
      animation: index >= top - 1
          ? _controller
          : const AlwaysStoppedAnimation<double>(1),
      child: swipe,
      builder: (BuildContext context, Widget? child) {
        final double p = _controller.value.clamp(0.0, 1.0);
        final bool under = index == top - 1;
        // 顶层页永远在前台；相邻的下一层只在过渡期间露出来（拖拽 / 推入 /
        // 退出）；更深的祖先一律 Offstage —— 但它们都还挂在树上。
        final bool offstage = isTop ? false : (!under || p >= 0.999);
        final double dx = isTop
            ? (1 - p) * width
            : (under
                  ? -widget.parallaxFactor * width * p
                  : -widget.parallaxFactor * width);
        return Offstage(
          offstage: offstage,
          // 被盖住的设置页祖先既停 Ticker（不再空转动画）又绝不抢焦点。
          child: ExcludeFocus(
            excluding: !isTop,
            child: TickerMode(
              enabled: !offstage,
              child: IgnorePointer(
                ignoring: !isTop,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    Transform.translate(
                      key: const ValueKey<String>('ios-subpage-offset'),
                      offset: Offset(dx, 0),
                      // RepaintBoundary 放在位移的**内侧**：平移只改这一层位图的
                      // 绘制偏移，推入 / 退出 / 右滑跟手那 350ms 里子页一次都不
                      // 重绘（不改 Transform 外层，否则整棵子树每帧都要重画）。
                      child: RepaintBoundary(
                        key: ValueKey<String>(
                          'ios-subpage-boundary-${entry.id}',
                        ),
                        child: canvas == null
                            ? child!
                            : DecoratedBox(
                                key: ValueKey<String>(
                                  'ios-subpage-canvas-${entry.id}',
                                ),
                                decoration: canvas,
                                child: child!,
                              ),
                      ),
                    ),
                    if (isTop && dx > 0.5)
                      Positioned(
                        key: const ValueKey<String>('ios-subpage-shadow'),
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: widget.shadowWidth,
                        child: Transform.translate(
                          offset: Offset(dx - widget.shadowWidth, 0),
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: 1 - p,
                              child: const DecoratedBox(
                                decoration: _shadowDecoration,
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (under)
                      IgnorePointer(
                        child: ColoredBox(
                          key: ValueKey<String>('ios-subpage-dim-${entry.id}'),
                          color: Colors.black.withValues(
                            alpha: widget.dimOpacity * p,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
