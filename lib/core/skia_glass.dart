import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/scheduler.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Skia 上必须自己补真折射的判据。
///
/// 库里 canUsePremiumShader = ... && quality == premium && _canUseImpeller，
/// 而 _canUseImpeller 就是 [ui.ImageFilter.isShaderFilterSupported]：
/// 只有 Impeller 为 true。Skia（模拟器、无 Vulkan 的老机）上 quality: premium
/// 被静默降级成轻量档，轻量档只有在拿到 backgroundKey（背景纹理）时才走
/// shader 的 PATH A（边缘位移折射 + RGB 色散），否则只剩 frost + rim ——
/// 这就是「液态玻璃一直不对」的根因，不是配方错。
///
/// 判据（2026-11-03 用户否决自采样方案后定）：**默认走库组件 GlassContainer**，
/// 只有显式 --dart-define=SKIA_GLASS_FORCE=true 才启用下面这套自采样面。
///
/// 为什么不默认开：emulator-5556 是 Impeller-OpenGLES，isShaderFilterSupported
/// 报 true → 旧判据跳过自采样、走库；后来改成非 Web 一律自采样，拿到的确是
/// 更亮的 PATH A，但用户看的是「组件的观感」，自绘那套（白纱 + 抓图模糊）
/// 观感不对，已按要求退回组件。这套代码留着当逃生门，别再默认接上。
///
/// 历史实测（同一页面同一配方，胶囊内部均值 /0-255），供以后判断值不值得再开：
///   库 GlassContainer（现默认）  123.3 / 150.2 / 151.5
///   自采样 PATH A + adaptive    204.7 / 168.6 / 170.0
///   自采样 PATH A + clear       225.3 / 180.8 / 183.8
const bool _kSamplingEnabled = bool.fromEnvironment(
  'SKIA_GLASS_FORCE',
  defaultValue: false,
);

bool get skiaGlassNeedsSampling =>
    !kIsWeb && (_kSamplingEnabled || !ui.ImageFilter.isShaderFilterSupported);

/// 一帧背景纹理。多个玻璃面共用同一个实例：一次抓取，整簇着色。
///
/// 与库的 LightweightLiquidGlass 的差别只有一处，但这一处决定了成败：
/// 库只在边界 size/position 变化时重抓（lightweight_liquid_glass.dart:292-298），
/// 连续 3 帧无变化就 ticker.stop()；而滚动列表时那个 RepaintBoundary 的
/// 尺寸与全局位置都不变，纹理于是一冻结就再也不更新 —— 玻璃里映出的
/// 背景会粘在原地。这里改成每帧重抓（见 [SkiaGlassSampler]）。
class GlassBackdropFrame extends ChangeNotifier {
  ui.Image? _image;
  Size _logicalSize = Size.zero;
  Offset _originGlobal = Offset.zero;
  ui.Image? _retired;

  ui.Image? get image => _image;
  Size get logicalSize => _logicalSize;
  Offset get originGlobal => _originGlobal;

  bool get hasTexture => _image != null && _logicalSize.width > 1.0;

  void publish(ui.Image image, Size logicalSize, Offset originGlobal) {
    // 上一帧的图可能还有一次绘制在排队，延后一帧再 dispose，
    // 避免 used-after-dispose。
    _retired?.dispose();
    _retired = _image;
    _image = image;
    _logicalSize = logicalSize;
    _originGlobal = originGlobal;
    notifyListeners();
  }

  @override
  void dispose() {
    _image?.dispose();
    _retired?.dispose();
    _image = null;
    _retired = null;
    super.dispose();
  }
}

/// 把 [GlassBackdropFrame] 往下传。用 InheritedWidget 而不是构造参数：
/// 底栏药丸 / 搜索圆钮 / 迷你条三条链路各自隔了 4-5 层 widget，
/// 一路手穿 backgroundKey 要改 5 个文件；InheritedWidget 只认位置。
class SkiaGlassBackdrop extends InheritedWidget {
  const SkiaGlassBackdrop({
    super.key,
    required this.frame,
    required super.child,
  });

  final GlassBackdropFrame frame;

  static GlassBackdropFrame? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SkiaGlassBackdrop>()?.frame;

  @override
  bool updateShouldNotify(SkiaGlassBackdrop oldWidget) =>
      oldWidget.frame != frame;
}

/// 每帧把 [backgroundKey] 指向的 RepaintBoundary 抓成一张纹理，喂给下游玻璃面。
///
/// 抓图时机：Ticker 里挂 addPostFrameCallback —— 这一帧画完之后再抓，
/// 抓到的永远是刚渲染完的合法内容，也不会撞上 toImageSync 的
/// still-needs-paint 断言。代价是玻璃里映出的背景晚一帧（60fps 下 16ms，
/// 底栏静止时内容本来就不动）。
///
/// 降采样：kCapturePixelRatio = 0.3。折射靠 shader 取整块的边缘位移，
/// 半分辨率纹理在 22dp 圆角、10dp 厚度下看不出差别，却把每帧的抓取/显存
/// 成本压到 1/4；顺带起到一层轻模糊（双线性放大），比锐利原图更接近
/// Impeller premium 的观感。
class SkiaGlassSampler extends StatefulWidget {
  const SkiaGlassSampler({
    super.key,
    required this.backgroundKey,
    required this.child,
    this.enabled = true,
  });

  /// 被采样的 RepaintBoundary。必须画在玻璃面之下且不含玻璃自身，
  /// 否则玻璃会折射自己的上一帧（反馈鬼影）。
  final GlobalKey backgroundKey;

  final Widget child;

  /// 底栏被盖住 / 键盘弹出时可以关掉，省掉整段抓取。
  final bool enabled;

  @override
  State<SkiaGlassSampler> createState() => _SkiaGlassSamplerState();
}

class _SkiaGlassSamplerState extends State<SkiaGlassSampler> {
  final GlassBackdropFrame _frame = GlassBackdropFrame();

  /// 两次抓图之间的最小间隔（≈30fps）。
  ///
  /// 之前是 Ticker 驱动的「每一帧都 `toImageSync`」：静置的页面明明一个像素
  /// 都没变，60/120Hz 屏上仍然每秒抓 60/120 张 GPU 同步拷贝。现在改成
  /// **帧末观察者**（自续的 `addPostFrameCallback` 链，自身不请求新帧）：
  /// 只有当别的东西真的产出了一帧（滚动、动画、内容变更）时才回调，纯静置
  /// 页面根本不产帧、也就完全不抓图。再叠一层 30fps 节流，滚动时抓图负载
  /// 立降一半以上。
  static const Duration _kCaptureInterval = Duration(milliseconds: 33);
  Duration _lastCaptureAt = Duration.zero;
  bool _frameObserverScheduled = false;
  bool _disposed = false;

  /// 当前上下文里的 [TickerMode] 是否打开。
  ///
  /// 它是「这一支子树现在该不该动」的官方真源：进后台、被多任务栏盖住、
  /// 或底栏所在的 Tab 不可见时，宿主（Shell / Offstage 的 Tab）会把
  /// TickerMode 关掉。**只靠 muted 不够**：muted 只是让 ticker 不回调，
  /// 而我们的采样是「tick → postFrame → toImageSync」，一旦哪一帧漏了
  /// 判断就会白抓一张图（GPU 同步拷贝，最贵的一步）。这里在
  /// didChangeDependencies 里监听它，关掉就立刻 stop，连 postFrame 也不排。
  bool _tickerModeEnabled = true;

  /// 真正该不该每帧抓图。
  bool get _shouldSample => widget.enabled && _tickerModeEnabled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // TickerMode.valuesOf 会登记依赖：值一变，本方法就会再被调一次。
    _tickerModeEnabled = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(SkiaGlassSampler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled) _syncTicker();
  }

  void _syncTicker() {
    if (_shouldSample) {
      if (!_frameObserverScheduled) _scheduleFrameObserver();
      // 刚打开（或刚换页）时补一张：那一帧的内容已经画完，直接抓。
      if (SchedulerBinding.instance.schedulerPhase !=
          SchedulerPhase.idle) {
        // 正在帧内：等这一帧画完再抓，避免撞 still-needs-paint。
        SchedulerBinding.instance.addPostFrameCallback(_capture);
      }
    }
    // 关掉时不摘观察者：它自身不驱动帧，静置时不会回调；留着可以
    // 在重新打开的那一帧立刻恢复采样，省掉一次摘挂。
  }

  /// 自续的帧末观察者：只在**别的组件真的产帧**之后的帧末跑一次。
  ///
  /// 用 `addPostFrameCallback` 而不是 Ticker：前者不请求新帧，静置页面
  /// 不会因为采样而自己转起来（这正是原来每帧 `toImageSync` 的病根）。
  void _scheduleFrameObserver() {
    if (_disposed || _frameObserverScheduled) return;
    _frameObserverScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback(_onFrame);
  }

  void _onFrame(Duration timestamp) {
    _frameObserverScheduled = false;
    if (_disposed) return;
    // 再续下一帧：这一行不请求新帧，只是等下一次有人产帧。
    _scheduleFrameObserver();
    if (!_shouldSample) return;
    if (timestamp - _lastCaptureAt < _kCaptureInterval) return;
    _lastCaptureAt = timestamp;
    // 已在帧末，内容画完，直接抓。
    _capture(timestamp);
  }

  void _capture(Duration _) {
    if (!mounted || !_shouldSample) return;
    final ro = widget.backgroundKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary || !ro.attached || ro.size.isEmpty) {
      return;
    }
    // 这个回调跑在 post-frame，正常都已 clean；万一被别的 markNeedsPaint
    // 抢在前面就跳过这一帧，绝不触发断言。
    if (ro.debugNeedsPaint) return;
    final ui.Image image;
    try {
      image = ro.toImageSync(pixelRatio: kCapturePixelRatio);
    } catch (_) {
      return;
    }
    _frame.publish(
      image,
      // 逻辑尺寸（不是像素尺寸）：shader 里 uv = (bgOrigin + local) / bgSize，
      // 两侧都是逻辑 px 才对齐，这也是能降 pixelRatio 的前提。
      ro.size,
      ro.localToGlobal(Offset.zero),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SkiaGlassBackdrop(frame: _frame, child: widget.child);
}

/// 背景纹理的抓取倍率。0.3 = 三成分辨率（见 [SkiaGlassSampler] 的说明）：
/// 再低会在渐变区放大出条带，再高就白吃抓图成本。
const double kCapturePixelRatio = 0.3;

/// Skia 专用玻璃面：CustomPaint 里跑库的轻量 shader，背景纹理由
/// [SkiaGlassSampler] 每帧提供。
///
/// 只在 [skiaGlassNeedsSampling] 为真、且上下文里有 [SkiaGlassBackdrop] 时
/// 才被 navGlassShell 选中；否则调用方仍旧走库的 GlassContainer。
class SkiaGlassPane extends StatefulWidget {
  const SkiaGlassPane({
    super.key,
    required this.radius,
    required this.settings,
    required this.child,
    this.width,
    this.height,
  });

  final BorderRadius radius;
  final LiquidGlassSettings settings;
  final Widget child;

  final double? width;
  final double? height;

  @override
  State<SkiaGlassPane> createState() => _SkiaGlassPaneState();
}

class _SkiaGlassPaneState extends State<SkiaGlassPane> {
  final GlobalKey _selfKey = GlobalKey();

  Offset _globalOrigin() {
    final ro = _selfKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached) return Offset.zero;
    return ro.localToGlobal(Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    final frame = SkiaGlassBackdrop.maybeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: DecoratedBox(
        // 原来这块投影由库的 GlassContainer 出（kNavGlass 里的 BoxShadow），
        // 自己画就得自己补，否则底栏会浮不起来。
        decoration: BoxDecoration(
          borderRadius: widget.radius,
          boxShadow: widget.settings.effectiveShadow,
        ),
        child: ClipRRect(
          borderRadius: widget.radius,
          child: RepaintBoundary(
            child: CustomPaint(
              key: _selfKey,
              painter: _SkiaGlassPainter(
                settings: widget.settings,
                radius: widget.radius,
                dark: dark,
                backdropLuma: dark ? 0.15 : 0.85,
                frame: frame,
                globalOrigin: _globalOrigin,
                // shader 的 localLogical = (gl_FragCoord - uOrigin) / uScale，
                // 而 gl_FragCoord 是**物理**像素 —— 所以 uScale 必须是
                // devicePixelRatio、uOrigin 必须是「逻辑全局原点 × dpr」。
                // 不能拿 canvas.getTransform()：CustomPaint 在 RepaintBoundary
                // 里开新图层，那里的矩阵是单位阵（缩放 1、位移 0），
                // 拿它当物理量整块折射会偏掉一整个 dpr。
                pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 复刻 lightweight_glass.frag 的 35 个 uniform。
///
/// 顺序逐字照抄库的 _updateShaderUniforms
/// （lightweight_liquid_glass.dart:862-1043）—— 这里错一个槽位，
/// 整块玻璃就是错的配方，而不是差一点。
class _SkiaGlassPainter extends CustomPainter {
  _SkiaGlassPainter({
    required this.settings,
    required this.radius,
    required this.backdropLuma,
    required this.frame,
    required this.globalOrigin,
    required this.pixelRatio,
    required this.dark,
  }) : super(repaint: frame);

  final LiquidGlassSettings settings;
  final BorderRadius radius;
  final double backdropLuma;
  final GlassBackdropFrame? frame;
  final Offset Function() globalOrigin;
  final double pixelRatio;

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = SkiaGlassProgram.instance?.shader;
    if (shader == null) return;

    final tex = frame;
    final hasTex = tex != null && tex.hasTexture;
    final bgSize = hasTex ? tex.logicalSize : const Size(1, 1);
    final bgOrigin = hasTex ? globalOrigin() - tex.originGlobal : Offset.zero;

    _updateUniforms(
      shader: shader,
      size: size,
      // 关键：这块 CustomPaint 自己就在 RepaintBoundary 里，shader 的
      // FlutterFragCoord() 报的是**该边界表面**的物理坐标（原点 = 0），
      // 不是窗口绝对坐标。传窗口原点会让 SDF 整体偏出去、mask 恒 0。
      physicalOrigin: Offset.zero,
      physicalScale: Offset(pixelRatio, pixelRatio),
      bgOrigin: bgOrigin,
      bgSize: bgSize,
    );

    shader.setImageSampler(
      0,
      hasTex ? tex.image! : SkiaGlassProgram.dummyImage,
      filterQuality: FilterQuality.medium,
    );

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  void _updateUniforms({
    required ui.FragmentShader shader,
    required Size size,
    required Offset physicalOrigin,
    required Offset physicalScale,
    required Offset bgOrigin,
    required Size bgSize,
  }) {
    var i = 0;
    void f(double v) => shader.setFloat(i++, v);

    // 0,1 uSize
    f(size.width);
    f(size.height);
    // 2,3 uOrigin
    f(physicalOrigin.dx);
    f(physicalOrigin.dy);
    // 4-7 uGlassColor（whitenVeil 抬白之后）
    final whitenVeil = (settings.effectiveWhitenStrength.clamp(0.0, 1.0) * 1.5)
        .clamp(0.0, 1.0);
    final color = whitenVeil <= 0.0
        ? settings.effectiveGlassColor
        : Color.lerp(
            settings.effectiveGlassColor,
            const Color(0xFFFFFFFF),
            whitenVeil,
          )!;
    f((color.r * 255.0).round().clamp(0, 255) / 255.0);
    f((color.g * 255.0).round().clamp(0, 255) / 255.0);
    f((color.b * 255.0).round().clamp(0, 255) / 255.0);
    f(color.a.clamp(0.0, 1.0));
    // 8 uThickness
    f(settings.effectiveThickness);
    // 9,10 uLightDirection
    f(math.cos(settings.lightAngle));
    f(-math.sin(settings.lightAngle));
    // 11 uLightIntensity
    f(settings.effectiveLightIntensity);
    // 12 uAmbientStrength（地板取自 glassColor 的亮度意图）
    final gc = settings.effectiveGlassColor;
    final glassLuminance = 0.2126 * gc.r + 0.7152 * gc.g + 0.0722 * gc.b;
    f(math.max(settings.effectiveAmbientStrength, gc.a * glassLuminance * 0.6));
    // 13 uSaturation
    f(settings.effectiveSaturation);
    // 14 uRefractiveIndex
    f(settings.effectiveRefractiveIndex);
    // 15 uChromaticAberration
    f(settings.chromaticAberration.clamp(0.0, 1.0));
    // 16 uCornerRadius（我们只用对称圆角）
    f(radius.topLeft.y.clamp(0.0, math.min(size.width, size.height) / 2.0));
    // 17,18 uScale
    f(physicalScale.dx);
    f(physicalScale.dy);
    // 19-21 glow / density / indicator
    f(0.0);
    f(0.0);
    f(0.0);
    // 22 specularSharpness
    f(settings.specularSharpness.glslIndex.toDouble());
    // 23 backdropLuma
    f(backdropLuma.clamp(0.0, 1.0));
    // 24-27 四角半径（对称形态不用，写 0 保证槽位对齐）
    f(0.0);
    f(0.0);
    f(0.0);
    f(0.0);
    // 28-31 背景纹理跟踪
    f(bgOrigin.dx);
    f(bgOrigin.dy);
    f(bgSize.width);
    f(bgSize.height);
    // 32 edgeAbsorption
    f(settings.edgeAbsorption.clamp(0.0, 1.0));
    // 33 fresnelStrength
    f(settings.fresnelStrength.clamp(0.0, 4.0));
    // 34 bodyMode
    f(settings.bodyMode == GlassBodyMode.clear ? 1.0 : 0.0);
  }

  @override
  bool shouldRepaint(_SkiaGlassPainter oldDelegate) =>
      oldDelegate.settings != settings ||
      oldDelegate.dark != dark ||
      oldDelegate.radius != radius ||
      oldDelegate.backdropLuma != backdropLuma ||
      oldDelegate.pixelRatio != pixelRatio ||
      oldDelegate.frame != frame;
}

/// 共享的 shader 程序：一个 [ui.FragmentShader] 实例，所有玻璃面轮流写 uniform。
///
/// 用库同一个资源路径（库的 preWarm 也是这条），所以不额外占一份 shader，
/// 也不会出现库的玻璃和我们的玻璃配方不一致。
class SkiaGlassProgram {
  SkiaGlassProgram._(this.shader);

  final ui.FragmentShader shader;

  static SkiaGlassProgram? instance;
  static ui.Image? _dummy;

  static ui.Image get dummyImage => _dummy ??= _createDummyImage();

  static const String assetPath =
      'packages/liquid_glass_widgets/shaders/lightweight_glass.frag';

  static Future<void> ensureLoaded() async {
    if (instance != null) return;
    final program = await ui.FragmentProgram.fromAsset(assetPath);
    instance = SkiaGlassProgram._(program.fragmentShader());
  }

  static ui.Image _createDummyImage() {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 1, 1),
      Paint()..color = const Color(0x00000000),
    );
    return recorder.endRecording().toImageSync(1, 1);
  }
}

/// 启动时预热：shader 编译要 100-300ms，第一次进底栏前先编译好，
/// 免得首帧玻璃是透明再跳变。
Future<void> warmUpSkiaGlass() async {
  if (!skiaGlassNeedsSampling) return;
  await SkiaGlassProgram.ensureLoaded();
}
