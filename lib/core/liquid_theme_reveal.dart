// ignore_for_file: prefer_initializing_formals
/// 可复用的 Liquid Theme Reveal（液体主题切换）宿主组件与受控状态控制器。
///
/// ## 渲染架构与性能保证
/// 1. **双层视觉对应**：
///    - 底层：切换瞬间从视口 `RepaintBoundary` 抓取的原主题全屏视觉快照（含当前滚动偏移、
///      sticky/fixed 顶底栏、表单内容、弹窗外层等），包在 `IgnorePointer` +
///      `ExcludeSemantics` + `ExcludeFocus` 中，绝不进入焦点链或无障碍阅读顺序；
///    - 揭示层：真实存活的业务子树本身（零重复挂载、零重复 GlobalKey/ID、零重复事件绑定、
///      表单文本/筛选条件/滚动状态 100% 保持），立即切至目标新主题，并由
///      [_LiquidRevealClip] 按单一 `AnimationController` 逐帧裁剪联合液体 [Path]。
/// 2. **单循环零组件树重渲染**：
///    动画期间每帧仅通过 `AnimationController` 通知 `_RenderLiquidRevealClip.markNeedsPaint`
///    与边缘微光 `CustomPainter`，不触发任何 `setState`、不重建业务 Widget 树、不逐帧读布局。
/// 3. **边界与降级**：
///    - 减少动态效果（`Motion.reduced` / `MediaQuery.disableAnimations`）：跳过长动画与长流水，
///      直接提交主题并可选播短切换反馈；
///    - 矢量裁剪不可用或抓图失败：直接安全提交主题，不卡住交互；
///    - 重复点击：立即中断前一次动画与流水声（不叠加声音、不误播完成声），抓取当前合成画面
///      无缝衔接向新目标的液体倾倒；
///    - 窗口尺寸变化、页面切后台、组件卸载：及时中断并清理动画帧、快照纹理、监听器与音源，
///      同时提交待定主题保证状态一致。
/// 4. **静态快照说明**：
///    原主题底层采用 `RenderRepaintBoundary.toImageSync` 位图快照；对于原生外部纹理视频、
///    WebGL/PlatformView（如系统 WebView）等未进 Flutter 栅格合成层的画面，快照不会自动
///    重绘另一主题，而是在液体越过后由真实存活的新主题子树接管显示。
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'liquid_reveal_path.dart';
import 'liquid_theme_audio.dart';
import 'motion.dart';

/// 主题提交回调：动画正常结束或中断/降级直接切换时由宿主提交最终 [ThemeMode]。
typedef LiquidThemeCommitCallback = FutureOr<void> Function(ThemeMode mode);

/// 液体主题切换控制器（可受控接入任意主题系统，也可脱离音效单独使用）。
class LiquidThemeRevealController extends ChangeNotifier {
  LiquidThemeRevealController({
    Duration duration = LiquidRevealGeometry.defaultDuration,
    this.audioAdapter,
    this.onCommitThemeMode,
    bool Function()? isClippingSupported,
  }) : _duration = _clampDuration(duration),
       _isClippingSupported = isClippingSupported ?? _defaultClippingSupported;

  static bool _defaultClippingSupported() => true;

  static Duration _clampDuration(Duration d) {
    final int ms = d.inMilliseconds.clamp(300, 3000);
    return Duration(milliseconds: ms);
  }

  /// 可选音效适配器；为 null 时仅运行纯液体视觉动画。
  LiquidThemeAudioAdapter? audioAdapter;

  /// 默认提交主题回调（也可在每次调用 [requestThemeMode] 时按需覆写）。
  LiquidThemeCommitCallback? onCommitThemeMode;

  final bool Function() _isClippingSupported;

  Duration _duration;
  Duration get duration => _duration;

  set duration(Duration value) {
    final Duration next = _clampDuration(value);
    if (next == _duration) return;
    _duration = next;
    notifyListeners();
  }

  _LiquidThemeRevealState? _host;
  ThemeMode? _pendingThemeMode;
  LiquidRevealFrame? _currentFrame;
  bool _isAnimating = false;
  bool _disposed = false;

  /// 当前是否处于液体切换动画中（包括等待抓图的 1 帧窗口）。
  bool get isAnimating => _isAnimating;

  /// 过渡中的目标主题模式；空闲时为 null。
  ThemeMode? get pendingThemeMode => _pendingThemeMode;

  /// 当前最新物理帧快照（空闲时为 null）。
  LiquidRevealFrame? get currentFrame => _currentFrame;

  /// 解析当前应渲染的有效主题模式（动画中返回目标模式，使揭示层即刻呈现新主题）。
  ThemeMode effectiveThemeMode(ThemeMode committedMode) =>
      _pendingThemeMode ?? committedMode;

  /// 解析当前应渲染的有效深浅状态（同步驱动 MaterialApp、背景层与液态玻璃）。
  bool effectiveIsDark(BuildContext context, ThemeMode committedMode) {
    final ThemeMode mode = effectiveThemeMode(committedMode);
    if (mode == ThemeMode.system) {
      return MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    }
    return mode == ThemeMode.dark;
  }

  /// 由某个按钮 [GlobalKey] 测量其视口底部中心作为液体起点。
  static Offset? originFromKey(GlobalKey key, {BuildContext? rootContext}) {
    final RenderObject? ro = key.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    final RenderObject? ancestor = rootContext?.findRenderObject();
    final Offset bottomCenter = ro.localToGlobal(
      Offset(ro.size.width * 0.5, ro.size.height),
      ancestor: ancestor is RenderBox ? ancestor : null,
    );
    return bottomCenter;
  }

  /// 由一个按钮的 [BuildContext] 测量其底部中心作为液体起点。
  static Offset? originFromContext(BuildContext context) {
    final RenderObject? ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    return ro.localToGlobal(Offset(ro.size.width * 0.5, ro.size.height));
  }

  /// 触发切换到目标 [targetMode]。
  ///
  /// - [currentMode]：当前已提交的主题模式（如果正在动画中，会自动以当前有效亮度作起点）。
  /// - [origin] / [anchorRect]：液体流出起点（优先取 [origin]，否则取 [anchorRect.bottomCenter]）。
  /// - [delayBeforeCapture]：可选短暂等待（例如等待弹出菜单退场后再抓取干净画面）。
  /// - 返回 `true` 表示启动了完整液体动画；返回 `false` 表示已走直接提交（同亮度 / 减动态 / 降级）。
  bool requestThemeMode({
    required BuildContext context,
    required ThemeMode currentMode,
    required ThemeMode targetMode,
    Offset? origin,
    Rect? anchorRect,
    Duration delayBeforeCapture = Duration.zero,
    LiquidThemeCommitCallback? onCommit,
  }) {
    if (_disposed) return false;
    final LiquidThemeCommitCallback? commit = onCommit ?? onCommitThemeMode;
    final Brightness platformBrightness =
        MediaQuery.platformBrightnessOf(context);
    final bool currentDark = _resolveDark(
      effectiveThemeMode(currentMode),
      platformBrightness,
    );
    final bool targetDark = _resolveDark(targetMode, platformBrightness);

    // 有效深浅没有变化（如系统浅色时从「跟随系统」切到「浅色模式」）：
    // 若正在揭幕或处于延迟抓帧窗口，必须先中止并取消延迟计时器，再直接提交目标模式。
    if (currentDark == targetDark) {
      if (_isAnimating ||
          _pendingThemeMode != null ||
          (_host?.hasPendingWork ?? false)) {
        interrupt(commitPending: false);
      }
      _commitNow(commit, targetMode);
      return false;
    }

    final LiquidRevealDirection direction = targetDark
        ? LiquidRevealDirection.toDark
        : LiquidRevealDirection.toLight;

    // 尊重系统「减少动态效果」：直接切换主题并跳过长流水，仅在开启音效时播短反馈。
    if (Motion.reduced(context)) {
      interrupt(commitPending: false);
      _commitNow(commit, targetMode);
      audioAdapter?.onReducedMotionSwitch(direction);
      return false;
    }

    // 宿主未挂载或不支持矢量裁剪：直接安全切换。
    final _LiquidThemeRevealState? host = _host;
    if (host == null || !host.mounted || !_isClippingSupported()) {
      _commitNow(commit, targetMode);
      audioAdapter?.onReducedMotionSwitch(direction);
      return false;
    }

    final Offset resolvedOrigin =
        origin ?? anchorRect?.bottomCenter ?? host.defaultOrigin();
    host.startReveal(
      targetMode: targetMode,
      direction: direction,
      origin: resolvedOrigin,
      delayBeforeCapture: delayBeforeCapture,
      commit: commit,
    );
    return true;
  }

  /// 一键在浅色与深色之间往返切换（便于预览按钮与快捷入口直接调用）。
  bool toggleLightDark({
    required BuildContext context,
    required ThemeMode currentMode,
    Offset? origin,
    Rect? anchorRect,
    LiquidThemeCommitCallback? onCommit,
  }) {
    final bool currentlyDark = effectiveIsDark(context, currentMode);
    return requestThemeMode(
      context: context,
      currentMode: currentMode,
      targetMode: currentlyDark ? ThemeMode.light : ThemeMode.dark,
      origin: origin,
      anchorRect: anchorRect,
      onCommit: onCommit,
    );
  }

  /// 试听简短液体音效（浅→深偏低沉，深→浅偏清亮）。
  Future<void> previewSound(LiquidRevealDirection direction) async {
    final LiquidThemeAudioAdapter? adapter = audioAdapter;
    if (adapter == null || _disposed) return;
    await adapter.previewSample(direction);
  }

  /// 中断当前液体切换动画（停止流水、不误播完成声、移除临时层，并按需提交待定主题）。
  void interrupt({bool commitPending = true}) {
    _host?.interrupt(commitPending: commitPending);
  }

  static bool _resolveDark(ThemeMode mode, Brightness platform) =>
      switch (mode) {
        ThemeMode.dark => true,
        ThemeMode.light => false,
        ThemeMode.system => platform == Brightness.dark,
      };

  void _commitNow(LiquidThemeCommitCallback? commit, ThemeMode mode) {
    if (commit == null) return;
    try {
      final FutureOr<void> res = commit(mode);
      if (res is Future<void>) {
        unawaited(res.catchError((Object _) {}));
      }
    } catch (_) {}
  }

  void _attach(_LiquidThemeRevealState host) {
    _host = host;
  }

  void _detach(_LiquidThemeRevealState host) {
    if (identical(_host, host)) {
      _host = null;
    }
  }

  void _updateState({
    required bool isAnimating,
    required ThemeMode? pendingThemeMode,
    required LiquidRevealFrame? currentFrame,
    bool notify = true,
  }) {
    final bool changed =
        _isAnimating != isAnimating ||
        _pendingThemeMode != pendingThemeMode ||
        _currentFrame != currentFrame;
    _isAnimating = isAnimating;
    _pendingThemeMode = pendingThemeMode;
    _currentFrame = currentFrame;
    if (notify && changed && !_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _host = null;
    super.dispose();
  }
}

/// 将 [LiquidThemeRevealController] 暴露给整棵子树的轻量 Scope。
class LiquidThemeRevealScope
    extends InheritedNotifier<LiquidThemeRevealController> {
  const LiquidThemeRevealScope({
    super.key,
    required LiquidThemeRevealController controller,
    required super.child,
  }) : super(notifier: controller);

  static LiquidThemeRevealController of(BuildContext context) {
    final LiquidThemeRevealScope? scope = context
        .dependOnInheritedWidgetOfExactType<LiquidThemeRevealScope>();
    assert(scope != null, 'LiquidThemeRevealScope 缺失');
    return scope!.notifier!;
  }

  static LiquidThemeRevealController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LiquidThemeRevealScope>()
      ?.notifier;

  /// 只读查询控制器实例而不登记重建依赖（适用于事件回调与点击处理）。
  static LiquidThemeRevealController? readOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<LiquidThemeRevealScope>()
      ?.notifier;
}

/// 液体主题切换宿主容器：套在整屏视口（例如 `MaterialApp.builder`）内。
///
/// [child] 始终占据固定插槽，动画起止全程不改变节点结构、不触发子树重建，
/// 滚动位置、焦点、表单状态、定时任务和业务监听全部原样保留。
class LiquidThemeReveal extends StatefulWidget {
  const LiquidThemeReveal({
    super.key,
    required this.controller,
    required this.child,
    this.showMeniscusRim = true,
  });

  final LiquidThemeRevealController controller;
  final Widget child;

  /// 是否在液面边界叠加极轻（~1.2dp）高光描边以增强液体层次感。
  final bool showMeniscusRim;

  @override
  State<LiquidThemeReveal> createState() => _LiquidThemeRevealState();
}

class _LiquidThemeRevealState extends State<LiquidThemeReveal>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final GlobalKey _captureKey = GlobalKey();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: widget.controller.duration,
  );

  ui.Image? _baseSnapshot;
  Size _viewportSize = Size.zero;
  Offset _origin = Offset.zero;
  LiquidRevealDirection _direction = LiquidRevealDirection.toDark;
  ThemeMode? _pendingMode;
  LiquidThemeCommitCallback? _pendingCommit;
  LiquidRevealFrame? _liveFrame;

  /// 抓图与延时调度代数：被重复点击、中断或卸载推进后，迟到的回调全部作废。
  int _captureGen = 0;
  Timer? _captureDelayTimer;
  bool _overlayActive = false;

  bool get hasPendingWork =>
      _overlayActive || _pendingMode != null || _captureDelayTimer != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller._attach(this);
    _anim.addListener(_onAnimTick);
    _anim.addStatusListener(_onAnimStatus);
  }

  @override
  void didUpdateWidget(covariant LiquidThemeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller._detach(this);
      widget.controller._attach(this);
    }
    if (_anim.duration != widget.controller.duration) {
      _anim.duration = widget.controller.duration;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // 页面进入后台：立刻中断动画并停声清源，同时提交待定主题避免状态错位。
      if (_overlayActive || _pendingMode != null) {
        interrupt(commitPending: true);
      } else {
        unawaited(widget.controller.audioAdapter?.stopAll());
      }
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!_overlayActive) return;
    // 窗口尺寸或旋转变化后，旧快照尺寸已与新视口不一致：安全中断并提交新主题，防止错位。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_overlayActive) return;
      final Size? nowSize = _measureHostSize();
      if (nowSize == null) return;
      if ((nowSize.width - _viewportSize.width).abs() > 2.0 ||
          (nowSize.height - _viewportSize.height).abs() > 2.0) {
        interrupt(commitPending: true);
      }
    });
  }

  Size? _measureHostSize() {
    final RenderObject? ro = _captureKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.attached && ro.hasSize && !ro.size.isEmpty) {
      return ro.size;
    }
    return null;
  }

  Offset defaultOrigin() {
    final Size size = _measureHostSize() ?? MediaQuery.sizeOf(context);
    return Offset(size.width * 0.5, mathMin(88.0, size.height * 0.14));
  }

  double mathMin(double a, double b) => a < b ? a : b;

  /// 将全局坐标换算为当前宿主 Stack 局部坐标。
  Offset _toLocalOrigin(Offset globalOrigin) {
    final RenderObject? ro = _captureKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.attached) {
      return ro.globalToLocal(globalOrigin);
    }
    return globalOrigin;
  }

  void startReveal({
    required ThemeMode targetMode,
    required LiquidRevealDirection direction,
    required Offset origin,
    required Duration delayBeforeCapture,
    required LiquidThemeCommitCallback? commit,
  }) {
    final int gen = ++_captureGen;
    _captureDelayTimer?.cancel();
    _captureDelayTimer = null;

    // 若前一次动画正在跑：立刻停声（不误播完成提示），并准备抓取当前合成态无缝衔接。
    if (_overlayActive || _anim.isAnimating) {
      _anim.stop();
      widget.controller.audioAdapter?.onInterrupted();
    }

    _pendingMode = targetMode;
    _pendingCommit = commit;
    _direction = direction;
    _origin = _toLocalOrigin(origin);

    void beginCapture() {
      if (!mounted || gen != _captureGen) return;
      final RenderObject? ro = _captureKey.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary || !ro.attached || ro.size.isEmpty) {
        _fallbackCommitDirect(gen, targetMode, direction, commit);
        return;
      }

      // 若当前帧刚好脏（如按钮按压态刚复位），等本帧画完后的 post-frame 再同步抓图，
      // 既能拿到干净原主题帧，也不会撞上 debugNeedsPaint 断言。
      if (ro.debugNeedsPaint) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (!mounted || gen != _captureGen) return;
          _captureAndLaunch(gen, targetMode, direction, commit);
        });
        SchedulerBinding.instance.scheduleFrame();
        return;
      }
      _captureAndLaunch(gen, targetMode, direction, commit);
    }

    if (delayBeforeCapture > Duration.zero) {
      _captureDelayTimer = Timer(delayBeforeCapture, beginCapture);
    } else {
      beginCapture();
    }
  }

  void _captureAndLaunch(
    int gen,
    ThemeMode targetMode,
    LiquidRevealDirection direction,
    LiquidThemeCommitCallback? commit,
  ) {
    if (!mounted || gen != _captureGen) return;
    final RenderObject? ro = _captureKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary ||
        !ro.attached ||
        ro.size.isEmpty ||
        ro.debugNeedsPaint) {
      _fallbackCommitDirect(gen, targetMode, direction, commit);
      return;
    }

    final double dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    ui.Image? snapshot;
    try {
      snapshot = ro.toImageSync(pixelRatio: dpr);
    } catch (_) {
      snapshot = null;
    }
    if (snapshot == null) {
      _fallbackCommitDirect(gen, targetMode, direction, commit);
      return;
    }

    final Size hostSize = ro.size;
    final ui.Image? previous = _baseSnapshot;
    _baseSnapshot = snapshot;
    previous?.dispose();

    _viewportSize = hostSize;
    _overlayActive = true;
    _anim.duration = widget.controller.duration;

    final LiquidRevealFrame initialFrame = LiquidRevealGeometry.evaluateFrame(
      viewportSize: hostSize,
      origin: _origin,
      progress: 0.002,
      direction: direction,
    );
    _liveFrame = initialFrame;

    // 启动同步音效会话（仅用户交互路径到达此处，懒解锁音频上下文）。
    widget.controller.audioAdapter?.onSessionStart(direction);
    widget.controller.audioAdapter?.onFrame(initialFrame);

    // 仅在起止切换这一帧更新一次外层状态（让新主题立刻渲染于揭示层、旧快照铺于底层）。
    widget.controller._updateState(
      isAnimating: true,
      pendingThemeMode: targetMode,
      currentFrame: initialFrame,
    );
    setState(() {});
    _anim.forward(from: 0.002);
  }

  void _fallbackCommitDirect(
    int gen,
    ThemeMode targetMode,
    LiquidRevealDirection direction,
    LiquidThemeCommitCallback? commit,
  ) {
    if (gen != _captureGen) return;
    _clearOverlayVisuals();
    widget.controller._updateState(
      isAnimating: false,
      pendingThemeMode: null,
      currentFrame: null,
    );
    widget.controller._commitNow(commit, targetMode);
    widget.controller.audioAdapter?.onReducedMotionSwitch(direction);
    if (mounted) setState(() {});
  }

  /// 单一 Ticker 循环每帧回调：只计算新 [LiquidRevealFrame] 与推送音效阶段，
  /// **绝不调用 setState** —— 裁剪层与边缘高光直接监听 `_anim` 自行重绘。
  void _onAnimTick() {
    if (!_overlayActive || !mounted) return;
    final Size? nowSize = _measureHostSize();
    if (nowSize != null &&
        ((nowSize.width - _viewportSize.width).abs() > 2.0 ||
            (nowSize.height - _viewportSize.height).abs() > 2.0)) {
      interrupt(commitPending: true);
      return;
    }

    final LiquidRevealFrame frame = LiquidRevealGeometry.evaluateFrame(
      viewportSize: _viewportSize,
      origin: _origin,
      progress: _anim.value,
      direction: _direction,
    );
    _liveFrame = frame;
    widget.controller._currentFrame = frame;
    widget.controller.audioAdapter?.onFrame(frame);
  }

  void _onAnimStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (!_overlayActive) return;

    final ThemeMode? mode = _pendingMode;
    final LiquidThemeCommitCallback? commit = _pendingCommit;
    final LiquidRevealDirection dir = _direction;

    _pendingMode = null;
    _pendingCommit = null;
    _clearOverlayVisuals();

    // 先提交主题，再通知控制器退出动画态，避免提交前后闪回旧主题。
    if (mode != null) {
      widget.controller._commitNow(commit, mode);
    }
    widget.controller.audioAdapter?.onCompleted(dir);
    widget.controller._updateState(
      isAnimating: false,
      pendingThemeMode: null,
      currentFrame: null,
    );
    if (mounted) setState(() {});
  }

  void interrupt({required bool commitPending}) {
    _captureGen++;
    _captureDelayTimer?.cancel();
    _captureDelayTimer = null;
    _anim.stop();

    final ThemeMode? mode = _pendingMode;
    final LiquidThemeCommitCallback? commit = _pendingCommit;
    _pendingMode = null;
    _pendingCommit = null;

    final bool wasActive = _overlayActive;
    _clearOverlayVisuals();
    // 动画中断：仅在已激活或有待提交流水时停声且不播完成收尾声。
    if (wasActive) {
      widget.controller.audioAdapter?.onInterrupted();
    }

    if (commitPending && mode != null) {
      widget.controller._commitNow(commit, mode);
    }
    widget.controller._updateState(
      isAnimating: false,
      pendingThemeMode: null,
      currentFrame: null,
    );
    if (wasActive && mounted) setState(() {});
  }

  void _clearOverlayVisuals() {
    _overlayActive = false;
    _liveFrame = null;
    final ui.Image? snap = _baseSnapshot;
    _baseSnapshot = null;
    snap?.dispose();
  }

  @override
  void dispose() {
    _captureGen++;
    _captureDelayTimer?.cancel();
    _captureDelayTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    _anim.removeListener(_onAnimTick);
    _anim.removeStatusListener(_onAnimStatus);
    _anim.dispose();
    if (_overlayActive || _pendingMode != null) {
      widget.controller.audioAdapter?.onInterrupted();
    }
    _clearOverlayVisuals();
    widget.controller._detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool active = _overlayActive && _baseSnapshot != null;
    return RepaintBoundary(
      key: _captureKey,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // 底层（原主题视觉快照）：仅在切换期间挂载，彻底屏蔽焦点、无障碍与指针输入。
          KeyedSubtree(
            key: const ValueKey<String>('liquid-reveal-base'),
            child: active
                ? IgnorePointer(
                    child: ExcludeSemantics(
                      child: ExcludeFocus(
                        child: RawImage(
                          image: _baseSnapshot,
                          fit: BoxFit.fill,
                          filterQuality: FilterQuality.medium,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),

          // 揭示层（存活的新主题业务树）：始终占固定插槽，不重挂、不丢状态，
          // 仅在切换期间由自定义 RenderObject 逐帧应用液体联合 Path 裁剪。
          KeyedSubtree(
            key: const ValueKey<String>('liquid-reveal-live'),
            child: _LiquidRevealClip(
              repaint: _anim,
              active: active,
              frameGetter: () => _liveFrame,
              child: widget.child,
            ),
          ),

          // 极细液面边界高光：非遮罩，只勾勒 1.2dp 液面张力折光，完成后自动移除。
          KeyedSubtree(
            key: const ValueKey<String>('liquid-reveal-rim'),
            child: active && widget.showMeniscusRim
                ? IgnorePointer(
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: _LiquidMeniscusRimPainter(
                          repaint: _anim,
                          frameGetter: () => _liveFrame,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 零重建液体路径裁剪盒：直接监听 [AnimationController] 执行 `markNeedsPaint()`，
/// 且保留全屏 `hitTest`（允许在液体未涨到顶部时再次点击按钮打断/反向切换）。
class _LiquidRevealClip extends SingleChildRenderObjectWidget {
  const _LiquidRevealClip({
    required this.repaint,
    required this.active,
    required this.frameGetter,
    required super.child,
  });

  final Listenable repaint;
  final bool active;
  final LiquidRevealFrame? Function() frameGetter;

  @override
  _RenderLiquidRevealClip createRenderObject(BuildContext context) =>
      _RenderLiquidRevealClip(
        repaint: repaint,
        active: active,
        frameGetter: frameGetter,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLiquidRevealClip renderObject,
  ) {
    renderObject
      ..repaint = repaint
      ..active = active
      ..frameGetter = frameGetter;
  }
}

class _RenderLiquidRevealClip extends RenderProxyBox {
  _RenderLiquidRevealClip({
    required Listenable repaint,
    required bool active,
    required LiquidRevealFrame? Function() frameGetter,
  }) : _repaint = repaint,
       _active = active,
       _frameGetter = frameGetter {
    _repaint.addListener(_onRepaint);
  }

  Listenable _repaint;
  set repaint(Listenable value) {
    if (identical(_repaint, value)) return;
    _repaint.removeListener(_onRepaint);
    _repaint = value;
    _repaint.addListener(_onRepaint);
    markNeedsPaint();
  }

  bool _active;
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    if (!value) {
      _clipLayer.layer = null;
    }
    markNeedsPaint();
  }

  LiquidRevealFrame? Function() _frameGetter;
  set frameGetter(LiquidRevealFrame? Function() value) {
    _frameGetter = value;
  }

  final LayerHandle<ClipPathLayer> _clipLayer = LayerHandle<ClipPathLayer>();

  void _onRepaint() {
    if (_active) markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final LiquidRevealFrame? frame = _active ? _frameGetter() : null;
    if (frame == null || frame.isComplete) {
      _clipLayer.layer = null;
      context.paintChild(child!, offset);
      return;
    }
    final Path clipPath = LiquidRevealGeometry.buildPath(frame);
    _clipLayer.layer = context.pushClipPath(
      needsCompositing,
      offset,
      Offset.zero & size,
      clipPath,
      super.paint,
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  void dispose() {
    _repaint.removeListener(_onRepaint);
    _clipLayer.layer = null;
    super.dispose();
  }
}

/// 液面顶缘极细张力高光描边（仅描 1.25dp 边缘，绝不填充实体色块）。
class _LiquidMeniscusRimPainter extends CustomPainter {
  _LiquidMeniscusRimPainter({
    required Listenable repaint,
    required this.frameGetter,
  }) : super(repaint: repaint);

  final LiquidRevealFrame? Function() frameGetter;

  @override
  void paint(Canvas canvas, Size size) {
    final LiquidRevealFrame? frame = frameGetter();
    if (frame == null || frame.rimOpacity <= 0.01) return;

    final Path rim = LiquidRevealGeometry.buildMeniscusRimPath(frame);
    final bool toDark = frame.direction == LiquidRevealDirection.toDark;
    final Color strokeColor = toDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.18 * frame.rimOpacity)
        : const Color(0xFF141319).withValues(alpha: 0.12 * frame.rimOpacity);

    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true
      ..color = strokeColor;
    canvas.drawPath(rim, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidMeniscusRimPainter oldDelegate) =>
      oldDelegate.frameGetter != frameGetter;
}
