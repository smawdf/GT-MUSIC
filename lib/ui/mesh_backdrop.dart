import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/anim_scope.dart';
import '../core/motion.dart';
import '../core/theme_preset.dart';
import '../mesh/album_texture.dart';
import '../models.dart';

/// 流体背景的默认流速（源码 MeshFlowSpeedKey 的默认值 0.25）。
///
/// 0.25 意味着「UV 每秒转 0.5 弧度」—— 慢到几乎看不出在动，这正是桌面端
/// 动态背景该有的手感：抬眼看它在呼吸，低头听书时又不抢注意力。
/// 现在它直接喂给 `shaders/ambient_flow.frag` 的 `uTime`。
const double kMeshFlowSpeed = 0.25;

/// 1/255 的 dither 噪声：AGSL 逐像素加噪是为了压住 32x32 色浆放大后的色带。
///
/// 新的注入式背景（`ambient_flow.frag`）在片元里自己算这层抖动，不再需要
/// 一张噪点图；这个函数留给 `test/dither_noise_test.dart` 当纯函数基线
/// （生成逻辑与颜色范围仍有测试价值），生产链路不再调用。
Future<ui.Image> buildDitherNoise({int side = 64, int seed = 0x5eed}) {
  final random = math.Random(seed);
  final pixels = Uint8List(side * side * 4);
  for (var i = 0; i < side * side; i++) {
    final v = 128 + (random.nextBool() ? 1 : -1);
    pixels[i * 4] = v;
    pixels[i * 4 + 1] = v;
    pixels[i * 4 + 2] = v;
    pixels[i * 4 + 3] = 255;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    side,
    side,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// 每个 patch 的细分数。**只作为历史常量保留**。
///
/// 老实现（BHP 网格 + drawVertices）用它算顶点密度：50 段 × 4 patch = 200×200
/// = 40,401 个顶点、8 万个三角形。现在背景是一个全屏矩形 + GLSL 片元着色器，
/// 这个常量不再影响渲染；`BhpMesh` 的单测与旧的 control point 数据仍在用它。
const int kMeshSubdivision = 50;

/// 网格底图的整体亮度乘子。
///
/// 上游 MeiloX 在 `AlbumTextureProcessor` 里把封面降到 32×32 之后还要过
/// 「对比 0.4 → 饱和 ×3.0 → 对比 1.7 → **亮度 0.75**」这一串，颜色先被压暗
/// 才喂给 AGSL 网格；我们这边 `lib/palette.dart` 出的是已经定标过的 sRGB
/// 色浆，少一道压暗，直接喂进去在实机上就比 MeiloX 暗一档，所以整体 ×1.25
/// 补回同一明度。
///
/// 这个值必须只有一处：播放页静态态（`now_playing.dart`）与展开动画态
/// （`main.dart` 的 `PlayerSheetTransition.background`）是同一张图，差一点
/// 就会在交接帧上闪一下。
const double kMeshBrightness = 1.25;

/// 按封面色浆平均亮度对 [baseBrightness] 做自适应压暗。
///
/// 暗色与常规封面（avgLum <= 0.42）保持原亮度；浅白/高调封面平滑压低至
/// 最低 `baseBrightness * 0.64`（约 0.80），避免整屏泛白压不住白色歌词。
double effectiveMeshBrightness(double baseBrightness, double averageLuminance) {
  if (averageLuminance <= 0.42) return baseBrightness;
  final t = ((averageLuminance - 0.42) / 0.45).clamp(0.0, 1.0);
  return baseBrightness * (1.0 - 0.36 * t);
}

/// 流体背景的刷新间隔：约 20fps。
///
/// 背景只有 0.25 rad/s 的慢漂移，30fps 与 120fps 肉眼无差；进一步放宽到
/// 48ms（约 21fps）相对 32ms 又省掉 1/3 的整屏 GPU 重采样，而位移仍平滑
/// （每帧相位变化约 0.012 rad）。低于这个间隔的 tick 直接跳过，时间照常累加。
const Duration kAmbientFlowFrameInterval = Duration(milliseconds: 48);

/// 全屏矩形的 shader 程序（进程级缓存）。
///
/// `FragmentProgram.fromAsset` 是一次 100–300ms 的编译；播放页每次展开都重新
/// 编译一遍会让首帧明显卡一下。程序本身是不可变对象，可以安全共享；每个
/// `_MeshPainter` 各自 `fragmentShader()` 一份，避免交叉淡入的两层在同一帧
/// 互相覆盖 uniform。
ui.FragmentProgram? _ambientFlowProgram;
Future<ui.FragmentProgram?>? _ambientFlowPending;

/// 资源路径：与 `pubspec.yaml` 的 `flutter: shaders:` 一一对应。
const String kAmbientFlowShaderAsset = 'shaders/ambient_flow.frag';

/// 取（必要时编译）`ambient_flow.frag`。测试环境 / 不支持 shader 的平台返回
/// null，调用方平滑降级到纯 Flutter 的径向柔光。
Future<ui.FragmentProgram?> ensureAmbientFlowProgram() {
  final cached = _ambientFlowProgram;
  if (cached != null) return Future<ui.FragmentProgram?>.value(cached);
  return _ambientFlowPending ??= () async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        kAmbientFlowShaderAsset,
      );
      _ambientFlowProgram = program;
      return program;
    } catch (_) {
      // 单元测试里没有 shader 资产、老设备不支持 RuntimeEffect：静默降级。
      return null;
    }
  }();
}

/// 仅供测试：清掉程序缓存，模拟「第一次进播放页」。
@visibleForTesting
void debugResetAmbientFlowProgram() {
  _ambientFlowProgram = null;
  _ambientFlowPending = null;
}

/// 从 32×32 色浆里取几块柔和光斑的颜色（降级路径的颜料）。
///
/// 不用 `toByteData`（异步、每帧都要等）：[AlbumTexture.sampleArgb] 是纯 Dart
/// 的镜像双线性采样，32×32 上取 6 个点共 6 次查表，可以忽略不计。
List<Color> albumSoftLightColors(AlbumTexture texture) {
  const points = <List<double>>[
    <double>[0.22, 0.24],
    <double>[0.74, 0.20],
    <double>[0.50, 0.52],
    <double>[0.18, 0.76],
    <double>[0.80, 0.72],
    <double>[0.52, 0.90],
  ];
  final out = <Color>[];
  for (final p in points) {
    final argb = texture.sampleArgb(p[0], p[1]);
    final hsl = HSLColor.fromColor(Color(argb));
    // 光斑要「发光」而不是「一块色块」：亮度抬到 0.5 以上，饱和度收一点，
    // 否则暗封面的降级背景几乎是一整片黑。
    out.add(
      HSLColor.fromAHSL(
        1,
        hsl.hue,
        hsl.saturation.clamp(0.0, 0.72),
        math.max(hsl.lightness, 0.46),
      ).toColor(),
    );
  }
  return out;
}

/// 播放页的流体背景：把封面压成 32×32 色浆，交给 GLSL 弥散流体铺满整屏。
///
/// 与 MeiloX 的 FluidBackground 的对应关系：
///   - 色浆：`lib/mesh/album_texture.dart` 一比一复刻（六步调色 + 模糊）
///   - 流体：`shaders/ambient_flow.frag` 逐像素做两级域扭曲 + 两层反向旋转，
///     只画 **1 个全屏矩形（2 个三角形）**。旧实现是 40,401 顶点 / 8 万三角形
///     的 CPU 网格（Issue #3 的性能问题）
///   - 时间：只有「正在播放且没开静态模式」才累加，暂停时冻在当前角度
///
/// 降级：测试环境或拿不到 shader 时走 [AmbientSoftPainter] 的纯 Flutter
/// 径向柔光 —— 没有任何 `BlendMode.overlay`，也不再画自折叠网格。
class MeshFlowBackdrop extends StatefulWidget {
  const MeshFlowBackdrop({
    super.key,
    required this.url,
    required this.playing,
    required this.fallback,
    this.subdivision = kMeshSubdivision,
    this.flowSpeed = kMeshFlowSpeed,
    this.seed,
    this.brightness = kMeshBrightness,
    this.staticMode = false,
  });

  final String url;

  /// 正在播放时才转；暂停或静止模式冻住当前角度。
  final bool playing;

  /// 静止模式（源码 `MeshStaticModeKey`，设置页可关）：冻在当前角度不转，
  /// 只留一张静态底色。省电，也让「不想看东西一直动」的人有处可关。
  final bool staticMode;

  /// 色浆还没就绪（或封面缺失）时铺在下面的东西：播放页传旧的模糊光斑。
  final Widget fallback;

  /// 历史参数：老网格的细分段数。GLSL 路径不再使用，保留是为了不改调用方。
  final int subdivision;
  final double flowSpeed;

  /// 历史参数：老网格的控制点种子。GLSL 路径不再使用。
  final int? seed;
  final double brightness;

  /// 预热当前封面的色浆与 shader 程序：在首页换歌时提前做好，这样点开播放页
  /// 第 0 帧就有彩色流体底，避免展开中途才解码建网掉帧或闪灰。
  static Future<void> prewarm(
    String url, {
    int subdivision = kMeshSubdivision,
    int? seed,
  }) async {
    if (url.isEmpty) return;
    try {
      unawaited(ensureAmbientFlowProgram());
      final texture = await loadAlbumTexture(url);
      if (texture != null) await texture.toImage();
    } catch (_) {
      // 预热只是提速，失败不阻断任何主流程。
    }
  }

  @override
  State<MeshFlowBackdrop> createState() => _MeshFlowBackdropState();
}

class _MeshFlowBackdropState extends State<MeshFlowBackdrop>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _time = ValueNotifier<double>(0);

  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;

  /// 上一次真正发布新时间的 tick（30fps 限频用）。
  Duration _lastPublish = Duration.zero;

  /// 被限频吃掉的时长，攒到下一次发布一起加上（不丢时间）。
  double _pendingSeconds = 0;

  ui.Image? _image;
  List<Color> _colors = const <Color>[];

  /// 当前色浆的平均感知亮度：喂给 [effectiveMeshBrightness] 做自适应压暗。
  double _avgLuminance = 0;

  /// 换封面时的上一帧图层：垫在新图层下面做交叉淡入，淡完之后立刻清掉。
  ui.Image? _prevImage;
  List<Color> _prevColors = const <Color>[];
  double _prevBrightness = kMeshBrightness;

  /// 是否需要淡入：首帧已从预热缓存同步命中时直接满透绘制。
  bool _fadeIn = true;

  /// 当前这次淡入是不是「换封面交叉淡入」（560ms easeInOutCubic）。
  bool _crossFade = false;

  /// 换封面交叉淡入时长。与封面态/展开态的其他 560ms 过渡同一节奏。
  static const Duration kCrossFadeDuration = Duration(milliseconds: 560);

  /// 换封面时作废旧请求（异步解码回来时封面早就切了）。
  int _token = 0;

  /// 已编译好的 shader 程序。测试环境里一直是 null → 走降级画笔。
  ui.FragmentProgram? _program;

  /// [TickerMode.valuesOf] 的缓存值：didChangeDependencies 里更新。
  bool _tickerMode = true;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    // 形变期间停表：这段只有 0.7 秒，画面本来在缩放，停表看不出来。
    playerSheetAnimating.addListener(_syncTicker);
    // 进后台 / 多任务栏：立刻停表，回来时不补帧（见 [appInForeground]）。
    appInForeground.addListener(_syncTicker);
    unawaited(_loadProgram());
    if (_hydrateFromCache()) {
      _fadeIn = false;
    } else {
      _load();
    }
  }

  Future<void> _loadProgram() async {
    final program = await ensureAmbientFlowProgram();
    if (!mounted || program == null) return;
    setState(() => _program = program);
  }

  bool _hydrateFromCache() {
    final cachedTex = cachedAlbumTexture(widget.url);
    final cachedImg = cachedTex?.cachedImage;
    if (cachedImg == null) return false;
    _image = cachedImg;
    _colors = albumSoftLightColors(cachedTex!);
    _avgLuminance = cachedTex.averageLuminance;
    return true;
  }

  /// 换封面时怎么过渡：有旧图层就把它垫在下面、新图层 0 → 1 交叉淡入；
  /// 没有旧图层（首次打开命中预热缓存）就直出，不加任何 Opacity 层。
  void _startFade({
    required ui.Image? oldImage,
    required List<Color> oldColors,
    required double oldBrightness,
    required bool instantWhenNoPrev,
  }) {
    final newImage = _image;
    final canCrossFade =
        oldImage != null &&
        newImage != null &&
        !identical(oldImage, newImage) &&
        !Motion.reduced(context);
    if (canCrossFade) {
      _prevImage = oldImage;
      _prevColors = oldColors;
      _prevBrightness = oldBrightness;
      _fadeIn = true;
      _crossFade = true;
    } else {
      _prevImage = null;
      _prevColors = const <Color>[];
      _crossFade = false;
      _fadeIn = !instantWhenNoPrev;
    }
  }

  /// 交叉淡入结束：把上一帧图层摘掉，静止态不再多画一遍。
  void _onFadeEnd() {
    if (!mounted) return;
    if (_prevImage == null) return;
    setState(() {
      _prevImage = null;
      _prevColors = const <Color>[];
      _crossFade = false;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // TickerMode 变化（页签被盖住 / 播放页收起）会走到这里。
    _tickerMode = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant MeshFlowBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      // 先留住「此刻屏上这一帧」：命中缓存时 _hydrateFromCache 会当场覆盖
      // _image，不先存下来就没有旧图层可淡出了。
      final oldImage = _image;
      final oldColors = _colors;
      final oldBrightness = effectiveMeshBrightness(
        oldWidget.brightness,
        _avgLuminance,
      );
      if (_hydrateFromCache()) {
        _token++;
        _startFade(
          oldImage: oldImage,
          oldColors: oldColors,
          oldBrightness: oldBrightness,
          // 首次打开就命中预热缓存：0ms 直出，不额外挂一层 Opacity。
          instantWhenNoPrev: true,
        );
      } else {
        // 缓存没命中：旧图层先撤掉，等 _load 解完再按同一规则决定是否淡入。
        _prevImage = null;
        _prevColors = const <Color>[];
        _crossFade = false;
        _load();
      }
    }
    if (oldWidget.playing != widget.playing ||
        oldWidget.staticMode != widget.staticMode ||
        oldWidget.flowSpeed != widget.flowSpeed) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    playerSheetAnimating.removeListener(_syncTicker);
    appInForeground.removeListener(_syncTicker);
    _ticker?.dispose();
    _time.dispose();
    super.dispose();
  }

  void _syncTicker() {
    final ticker = _ticker;
    if (ticker == null) return;
    final want =
        widget.playing &&
        !widget.staticMode &&
        !Motion.reduced(context) &&
        !playerSheetAnimating.value &&
        appInForeground.value &&
        _tickerMode;
    if (want && !ticker.isActive) {
      // 从「此刻」重新起表：后台待过一段时间也不会攒出一个巨大的 dt。
      _lastElapsed = Duration.zero;
      _lastPublish = Duration.zero;
      _pendingSeconds = 0;
      ticker.start();
    } else if (!want && ticker.isActive) {
      ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (_lastElapsed == Duration.zero) {
      _lastElapsed = elapsed;
      _lastPublish = elapsed;
      return;
    }
    final dt = elapsed - _lastElapsed;
    _lastElapsed = elapsed;
    // 掉到 100ms 以上按 100ms 算（后台回来 / 主线程卡顿），不要一次转一大截。
    _pendingSeconds += (dt.inMicroseconds / 1e6).clamp(0.0, 0.1);
    if (elapsed - _lastPublish < kAmbientFlowFrameInterval) return;
    _lastPublish = elapsed;
    final seconds = _pendingSeconds;
    _pendingSeconds = 0;
    if (seconds <= 0) return;
    _time.value += seconds * widget.flowSpeed;
  }

  Future<void> _load() async {
    final token = ++_token;
    final loaded = await loadAlbumTexture(widget.url);
    if (!mounted || token != _token) return;
    // `loadAlbumTexture` 只有两种 null：拿不到字节（4 秒预算超时 / 断网）或
    // 解码失败。那是「这一次没取到图」，不是「这张封面没有颜色」—— 一律回落
    // flatGray 会让整块背景在用户眼皮底下从暖橙变成纯灰。
    if (loaded == null && _image != null) return;
    final texture = loaded ?? AlbumTexture.flatGray();

    final image = await texture.toImage();
    if (!mounted || token != _token) return;

    final oldImage = _image;
    final oldColors = _colors;
    final oldBrightness = effectiveMeshBrightness(
      widget.brightness,
      _avgLuminance,
    );
    _image = image;
    _colors = albumSoftLightColors(texture);
    _avgLuminance = texture.averageLuminance;
    _startFade(
      oldImage: oldImage,
      oldColors: oldColors,
      oldBrightness: oldBrightness,
      instantWhenNoPrev: false,
    );
    setState(() {});
  }

  /// 把一张色浆铺成一层。prev/current 共用同一份时间轴。
  Widget _layer(ui.Image image, List<Color> colors, double brightness) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _MeshPainter(
          image: image,
          colors: colors,
          time: _time,
          brightness: brightness,
          program: _program,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final painted = image != null
        ? _layer(
            image,
            _colors,
            effectiveMeshBrightness(widget.brightness, _avgLuminance),
          )
        : null;
    final prevImage = _prevImage;
    final previous = prevImage != null
        ? _layer(prevImage, _prevColors, _prevBrightness)
        : null;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        widget.fallback,
        // 上一首的色浆垫在下面：新图层从 0 → 1 盖上去，两帧之间没有硬切。
        ?previous,
        if (painted != null)
          if (!_fadeIn)
            painted
          else
            TweenAnimationBuilder<double>(
              key: ValueKey<ui.Image>(image!),
              tween: Tween<double>(begin: 0, end: 1),
              duration: _crossFade
                  ? kCrossFadeDuration
                  : const Duration(milliseconds: 500),
              curve: _crossFade ? Curves.easeInOutCubic : Motion.enter,
              onEnd: _onFadeEnd,
              builder: (context, value, child) => value >= 0.999
                  ? child!
                  : Opacity(opacity: value, child: child),
              child: painted,
            ),
      ],
    );
  }
}

/// 播放页背景的统一入口：**只认 [PlayerBackground]，完全不读全局主题**。
///
/// 为什么要有这一层：播放页的底图在展开动画（`main.dart` 的
/// `PlayerSheetTransition.background`）与静止态（`now_playing.dart`）两处各画
/// 一次。以前两处各写一份 `MeshFlowBackdrop`，参数靠人肉对齐 —— 差一点就在
/// 交接帧上闪一下。现在两处都渲染同一个 widget，颜色来源也收在一处：
///
///   - `cover` / `coverGradient` 只从 [palette]（当前封面取色）派生；
///   - `solid` / `gradient` 是固定的深色影棚底，连封面都不看。
///
/// 任何一档都不碰 `SkinController.themeSource` / `preset` / `coverMood` /
/// `dynamicTheme`，也不看 [ThemeMode] —— 全局主题换到浅色、换到樱粉，播放页
/// 该是深色流体就还是深色流体，白歌词永远压得住。
class NowPlayingBackdrop extends StatelessWidget {
  const NowPlayingBackdrop({
    super.key,
    required this.mode,
    required this.coverUrl,
    required this.palette,
    required this.playing,
    this.staticMode = false,
    this.fallbackColor,
  });

  final PlayerBackground mode;
  final String coverUrl;
  final CoverPalette palette;
  final bool playing;
  final bool staticMode;
  final Color? fallbackColor;

  /// `solid` 档的固定深色影棚底。刻意写死、不随主题/封面变。
  static const Color solidCanvas = Color(0xFF14161B);

  /// `gradient` 档的三段中性深色（上 → 中 → 下）。同样写死。
  static const List<Color> neutralGradient = <Color>[
    Color(0xFF1F242E),
    Color(0xFF14171F),
    Color(0xFF0C0E13),
  ];

  /// 所有档位共用的过渡时长/曲线：切档与切封面同节奏。
  static const Duration transition = Duration(milliseconds: 560);
  static const Curve transitionCurve = Curves.easeInOutCubic;

  @override
  Widget build(BuildContext context) {
    switch (mode) {
      case PlayerBackground.cover:
        return MeshFlowBackdrop(
          brightness: kMeshBrightness,
          url: coverUrl,
          playing: playing,
          staticMode: staticMode,
          fallback: ColoredBox(
            color: fallbackColor ?? _darkCoverFallback(palette),
          ),
        );
      case PlayerBackground.coverGradient:
        // 纯 Flutter 渐变：零 GPU 采样开销，切歌时颜色自己淡过去。
        return SizedBox.expand(
          child: AnimatedContainer(
            key: const ValueKey<String>('now-playing-bg-cover-gradient'),
            duration: transition,
            curve: transitionCurve,
            decoration: BoxDecoration(gradient: _coverGradient(palette)),
          ),
        );
      case PlayerBackground.solid:
        return const ColoredBox(
          key: ValueKey<String>('now-playing-bg-solid'),
          color: solidCanvas,
        );
      case PlayerBackground.gradient:
        return const SizedBox.expand(
          child: DecoratedBox(
            key: ValueKey<String>('now-playing-bg-gradient'),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: neutralGradient,
                stops: <double>[0.0, 0.52, 1.0],
              ),
            ),
          ),
        );
    }
  }
}

/// 封面还没解码时垫在流体网格下面的深色底：从当前封面的次色（没有就主色）
/// 压出一个很暗的同色相，避免加载瞬间闪一块浅灰。
///
/// 亮度硬顶 0.22、饱和硬顶 0.45 —— 封面再亮再艳，这层也只是「这张专辑的暗房」。
Color _darkCoverFallback(CoverPalette palette) {
  final seed = palette.accent2 ?? palette.accent;
  if (seed.a == 0) return const Color(0xFF1A1D24);
  final hsl = HSLColor.fromColor(seed);
  return HSLColor.fromAHSL(
    1,
    hsl.hue,
    hsl.saturation.clamp(0.0, 0.45),
    hsl.lightness.clamp(0.0, 0.22),
  ).toColor();
}

/// `coverGradient` 档的三段封面渐变：只用 [CoverPalette] 的三族色，亮度分别
/// 定标到 0.26 / 0.16 / 0.09，与全局主题毫无关系。
LinearGradient _coverGradient(CoverPalette palette) {
  final c1 = palette.accent;
  final c2 = palette.accent2 ?? c1;
  final c3 = palette.accent3 ?? c2;
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[
      _darkTone(c1, 0.26),
      _darkTone(c2, 0.16),
      _darkTone(c3, 0.09),
    ],
    stops: const <double>[0.0, 0.55, 1.0],
  );
}

/// 保色相、压饱和与亮度的深色定标（播放页背景永远偏暗，白字才站得住）。
Color _darkTone(Color color, double lightness) {
  final hsl = HSLColor.fromColor(color);
  return HSLColor.fromAHSL(
    1,
    hsl.hue,
    hsl.saturation.clamp(0.0, 0.52),
    lightness.clamp(0.0, 1.0),
  ).toColor();
}

/// 播放页流体背景的画笔。
///
/// 两条路径：
/// 1. **GLSL**（生产）：`ambient_flow.frag` 铺一个全屏矩形，2 个三角形；
/// 2. **降级**（测试 / 不支持 RuntimeEffect）：[AmbientSoftPainter] 的多层
///    径向柔光。绝不使用 `BlendMode.overlay` —— 它在不同 GPU 上的 gamma
///    处理不一致，浅色封面上会突然糊成一片灰。
///
/// 类名与 `image` 字段保持不变：`test/now_playing_backdrop_test.dart` 靠
/// `runtimeType.toString() == '_MeshPainter'` 数图层、靠 `image` 断言
/// 「最后画的是新色浆」。
class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.image,
    required this.colors,
    required this.time,
    required this.brightness,
    required this.program,
  }) : super(repaint: time);

  final ui.Image image;
  final List<Color> colors;
  final ValueNotifier<double> time;
  final double brightness;
  final ui.FragmentProgram? program;

  ui.FragmentShader? _shader;
  final Paint _shaderPaint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final shader = _shaderFor(size);
    if (shader != null) {
      canvas.drawRect(Offset.zero & size, _shaderPaint..shader = shader);
      return;
    }
    AmbientSoftPainter(
      colors: colors,
      time: time.value,
      brightness: brightness,
    ).paint(canvas, size);
  }

  /// 复用一个 FragmentShader（uniform 每次 paint 重写）。
  ui.FragmentShader? _shaderFor(Size size) {
    final program = this.program;
    if (program == null) return null;
    final shader = _shader ??= program.fragmentShader();
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, time.value)
      ..setFloat(3, brightness)
      // 必须显式开双线性：setImageSampler 默认 FilterQuality.none（最近邻），
      // 32×32 色浆放大到整屏就是一格格马赛克。
      ..setImageSampler(0, image, filterQuality: ui.FilterQuality.low);
    return shader;
  }

  @override
  bool shouldRepaint(covariant _MeshPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.time != time ||
      oldDelegate.brightness != brightness ||
      oldDelegate.program != program;
}

/// 降级路径：多层径向柔光。
///
/// 配方刻意简单：深色底 + 6 团不同色相的低频光斑（位置随时间轻微漂移）+
/// 一道柔和暗角。全部是 `srcOver` 的径向渐变 —— 没有任何 `BlendMode.overlay`，
/// 也没有网格，所以**不可能**出现自折叠三角形。
class AmbientSoftPainter {
  const AmbientSoftPainter({
    required this.colors,
    required this.time,
    required this.brightness,
  });

  final List<Color> colors;
  final double time;
  final double brightness;

  // 复用 Paint 实例：降级路径每帧要画 1 底 + 6 光斑 + 1 暗角，原来每帧新建
  // 8+ 个 Paint 对象；这些字段常量部分不变，逐帧只改 shader/color。
  static final Paint _basePaint = Paint();
  static final Paint _blobPaint = Paint();
  static final Paint _vignettePaint = Paint()
    ..shader = ui.Gradient.radial(
      const Offset(0.5, 0.5),
      0.82,
      const <Color>[
        Color(0x00000000),
        Color(0x14000000),
        Color(0x38000000),
        Color(0x5C000000),
        Color(0x6E000000),
      ],
      const <double>[0.36, 0.53, 0.70, 0.86, 1.0],
    );

  /// 光斑各自的锚点（相对画布 0..1）。
  static const List<List<double>> anchors = <List<double>>[
    <double>[0.22, 0.24],
    <double>[0.74, 0.20],
    <double>[0.50, 0.52],
    <double>[0.18, 0.76],
    <double>[0.80, 0.72],
    <double>[0.52, 0.90],
  ];

  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final base = brightness.clamp(0.0, 2.0);
    canvas.drawRect(rect, _basePaint..color = _scale(const Color(0xFF0B0D12), base));

    if (colors.isEmpty) return;
    final short = size.shortestSide;
    // 与 ambient_flow.frag 同口径：time 默认按 flowSpeed=0.25 累加，×4 还原为秒。
    final t = time * 4.0;
    for (var i = 0; i < colors.length && i < anchors.length; i++) {
      final a = anchors[i];
      // 柔和的轨道漂移 + 轻微半径呼吸：与主 GLSL 流体保持同节奏。
      final driftX = 0.11 * math.sin(t * 0.24 + i * 1.7);
      final driftY = 0.11 * math.cos(t * 0.19 + i * 2.3);
      final center = Offset(
        (a[0] + driftX) * size.width,
        (a[1] + driftY) * size.height,
      );
      final pulse = 1.0 + 0.08 * math.sin(t * 0.27 + i * 1.1);
      final radius = short * (0.48 + 0.08 * (i % 3)) * pulse;
      final color = _scale(colors[i], base);
      final shader = ui.Gradient.radial(
        center,
        radius,
        <Color>[
          color.withValues(alpha: 0.56),
          color.withValues(alpha: 0.22),
          color.withValues(alpha: 0.0),
        ],
        const <double>[0.0, 0.55, 1.0],
      );
      canvas.drawRect(rect, _blobPaint..shader = shader);
    }

    // 柔和暗角：与 shader 内那条同配方，保证两条路径的观感一致。
    canvas.save();
    canvas.scale(size.width, size.height);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 1, 1), _vignettePaint);
    canvas.restore();
  }

  static Color _scale(Color color, double factor) => Color.from(
    alpha: color.a,
    red: (color.r * factor).clamp(0.0, 1.0),
    green: (color.g * factor).clamp(0.0, 1.0),
    blue: (color.b * factor).clamp(0.0, 1.0),
  );
}
