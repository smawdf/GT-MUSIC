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
import '../mesh/bhp_mesh.dart';
import '../models.dart';

/// 流体背景的默认流速（源码 MeshFlowSpeedKey 的默认值 0.25）。
///
/// 0.25 意味着「UV 每秒转 0.5 弧度」—— 慢到几乎看不出在动，这正是桌面端
/// 动态背景该有的手感：抬眼看它在呼吸，低头听书时又不抢注意力。
const double kMeshFlowSpeed = 0.25;

/// 1/255 的 dither 噪声：AGSL 逐像素加噪是为了压住 32x32 色浆放大后的色带。
///
/// 这里预生成一张 [side]×[side] 的 128±1 灰噪，铺屏时用 `TileMode.repeated`
/// 平铺、走 `BlendMode.overlay` —— overlay 在 0.5 附近近似恒等，所以
/// 灰度 128±1 只把亮度抖动 ±1 级：色带被打断，但看不出颗粒。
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

ui.Image? _sharedNoiseImage;
Future<ui.Image>? _sharedNoisePending;

Future<ui.Image> _ensureSharedNoise() {
  final cached = _sharedNoiseImage;
  if (cached != null) return Future<ui.Image>.value(cached);
  return _sharedNoisePending ??= buildDitherNoise().then((img) {
    _sharedNoiseImage = img;
    return img;
  });
}

/// 每个 patch 的细分段数。源码 50（5x5 控制点 → 4 万顶点），照抄。
///
/// 2026-11-07 从 32 提到 50：32 段在 720p 上单格 5.6px，色带交界那条「波浪」
/// 会露出折线；50 段 3.6px，波浪是软的。代价是顶点 16.6k → 40.4k（每帧重算
/// uv 约 320KB），中端机仍在 1ms 内；哪台低端机掉帧再单独退回 32。
const int kMeshSubdivision = 50;

/// 播放页的流体背景：把封面压成 32x32 色浆，铺在一张 BHP 网格上慢慢转。
///
/// 与 MeiloX 的 FluidBackground 的对应关系：
///   - 网格：lib/mesh/bhp_mesh.dart 一比一复刻，几何按画布尺寸缓存一次
///   - 色浆：lib/mesh/album_texture.dart 一比一复刻（六步调色 + 四趟模糊）
///   - 采样：源码用 AGSL 片元着色器逐像素算 `finalUV`，这里把同一个公式
///     算在「逐顶点纹理坐标」上 —— 三角形内是线性插值，而旋转本身是线性
///     变换，两者数学等价，于是不需要着色器也能跑在 GPU 上（双线性由
///     ImageShader 的 FilterQuality 提供）
///   - 时间：只有「正在播放且没开静态模式」才累加，暂停时冻在当前角度
///
/// 为什么不用 ImageShader 的 local matrix 上旋转（最初就是这么写的）：
/// Impeller 在 drawVertices 上不认那个矩阵 —— 改矩阵后每帧都重绘画布，
/// 但整块图案一动不动。改成旋转画布更糟：转的是整块几何，屏幕四角会露黑。
/// 所以旋转落在纹理坐标上，每帧重算 16384 个顶点的 uv（约 128KB）。
///
/// 唯一没搬的是音频频谱响应（scale/contrast/saturation 随低/中/高频抖动）：
/// 本 App 的播放链路没有 FFT 输出 —— just_audio 只给 `androidAudioSessionId`，
/// 拿频谱要么走 Android Visualizer（要 RECORD_AUDIO，听书 App 不接受）、
/// 要么自己解 PCM 跑 FFT。两条都不划算，于是取常数 1.0，
/// 代价是少了「低音一沉、背景跟着胀」那一下。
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
  /// 只留一张静态网格底色。省电，也让「不想看东西一直动」的人有处可关。
  final bool staticMode;

  /// 色浆还没就绪（或封面缺失）时铺在下面的东西：播放页传旧的模糊光斑。
  final Widget fallback;

  final int subdivision;
  final double flowSpeed;

  /// 固定控制点组合用（测试与截图需要可复现），默认按封面地址取。
  final int? seed;
  final double brightness;

  /// 预热当前封面的色浆、GPU 纹理、网格与抖动噪声：在首页换歌时提前做好，
  /// 这样点开播放页第 0 帧就有彩色流体底，避免展开中途才解码建网掉帧或闪灰。
  static Future<void> prewarm(
    String url, {
    int subdivision = kMeshSubdivision,
    int? seed,
  }) async {
    if (url.isEmpty) return;
    try {
      final effectiveSeed = seed ?? url.hashCode;
      BhpMesh.buildForSeed(effectiveSeed, subdivision: subdivision);
      final noiseFuture = _ensureSharedNoise();
      final texture = await loadAlbumTexture(url);
      if (texture != null) await texture.toImage();
      await noiseFuture;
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

  ui.Image? _image;
  ui.Image? _noise;
  BhpMesh? _mesh;

  /// 当前色浆的平均感知亮度：喂给 [effectiveMeshBrightness] 做自适应压暗。
  /// 命中预热缓存与异步解码完成两条路径都会写这里。
  double _avgLuminance = 0;

  /// 换封面时的上一帧图层：垫在新图层下面做交叉淡入，淡完之后立刻清掉
  /// （静止渲染不再多画一遍 4 万顶点）。
  ui.Image? _prevImage;
  BhpMesh? _prevMesh;
  double _prevBrightness = kMeshBrightness;

  /// 是否需要淡入：首帧已从预热缓存同步命中时直接满透绘制，省去展开期整屏 Opacity 层。
  bool _fadeIn = true;

  /// 当前这次淡入是不是「换封面交叉淡入」（560ms easeInOutCubic），
  /// 而不是首次异步解码完成后的常规淡入（500ms Motion.enter）。
  bool _crossFade = false;

  /// 换封面交叉淡入时长。与封面态/展开态的其他 560ms 过渡同一节奏。
  static const Duration kCrossFadeDuration = Duration(milliseconds: 560);

  /// 换封面时作废旧请求（异步解码回来时封面早就切了）。
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    // 形变期间停表：流体每帧都新建 Vertices + 128KB 的 Float32List 再
    // drawVertices(a 整屏 imageShader)，这笔开销叠在缩放/裁剪上就是必掉帧。
    // 停表的视觉效果几乎为零 —— 这段只有 0.7 秒，画面本来在缩放。
    playerSheetAnimating.addListener(_syncTicker);
    if (_hydrateFromCache()) {
      _fadeIn = false;
      if (_noise == null) {
        unawaited(
          _ensureSharedNoise().then((n) {
            if (mounted && _noise == null) setState(() => _noise = n);
          }),
        );
      }
    } else {
      _load();
    }
  }

  bool _hydrateFromCache() {
    final cachedTex = cachedAlbumTexture(widget.url);
    final cachedImg = cachedTex?.cachedImage;
    if (cachedImg == null) return false;
    final effectiveSeed = widget.seed ?? widget.url.hashCode;
    final cachedMesh =
        BhpMesh.cachedForSeed(effectiveSeed, subdivision: widget.subdivision) ??
        BhpMesh.buildForSeed(effectiveSeed, subdivision: widget.subdivision);
    _image = cachedImg;
    _mesh = cachedMesh;
    _noise = _sharedNoiseImage;
    _avgLuminance = cachedTex!.averageLuminance;
    return true;
  }

  /// 换封面时怎么过渡：有旧图层就把它垫在下面、新图层 0 → 1 交叉淡入；
  /// 没有旧图层（首次打开命中预热缓存）就直出，不加任何 Opacity 层。
  ///
  /// [instantWhenNoPrev] 为 true 时，「没有旧图层」走 0ms 直出；为 false 时
  /// 走常规 500ms 淡入（异步解码完成的首帧）。
  void _startFade({
    required ui.Image? oldImage,
    required BhpMesh? oldMesh,
    required double oldBrightness,
    required bool instantWhenNoPrev,
  }) {
    final newImage = _image;
    final canCrossFade =
        oldImage != null &&
        oldMesh != null &&
        newImage != null &&
        !identical(oldImage, newImage) &&
        !Motion.reduced(context);
    if (canCrossFade) {
      _prevImage = oldImage;
      _prevMesh = oldMesh;
      _prevBrightness = oldBrightness;
      _fadeIn = true;
      _crossFade = true;
    } else {
      _prevImage = null;
      _prevMesh = null;
      _crossFade = false;
      _fadeIn = !instantWhenNoPrev;
    }
  }

  /// 交叉淡入结束：把上一帧图层摘掉，静止态不再多画一遍 4 万顶点。
  void _onFadeEnd() {
    if (!mounted) return;
    if (_prevImage == null && _prevMesh == null) return;
    setState(() {
      _prevImage = null;
      _prevMesh = null;
      _crossFade = false;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant MeshFlowBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      // 先留住「此刻屏上这一帧」：命中缓存时 _hydrateFromCache 会当场覆盖
      // _image/_mesh，不先存下来就没有旧图层可淡出了。
      final oldImage = _image;
      final oldMesh = _mesh;
      final oldBrightness = effectiveMeshBrightness(
        oldWidget.brightness,
        _avgLuminance,
      );
      if (_hydrateFromCache()) {
        _token++;
        _startFade(
          oldImage: oldImage,
          oldMesh: oldMesh,
          oldBrightness: oldBrightness,
          // 首次打开就命中预热缓存：0ms 直出，不额外挂一层 Opacity。
          instantWhenNoPrev: true,
        );
      } else {
        // 缓存没命中：旧图层先撤掉，等 _load 解完再按同一规则决定是否淡入。
        _prevImage = null;
        _prevMesh = null;
        _crossFade = false;
        _load();
      }
    }
    if (oldWidget.playing != widget.playing ||
        oldWidget.staticMode != widget.staticMode) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    playerSheetAnimating.removeListener(_syncTicker);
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
        !playerSheetAnimating.value;
    if (want && !ticker.isActive) {
      _lastElapsed = Duration.zero;
      ticker.start();
    } else if (!want && ticker.isActive) {
      ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? Duration.zero
        : elapsed - _lastElapsed;
    _lastElapsed = elapsed;
    // 30fps 的间隔是 33ms；掉帧到 100ms 以上按 100ms 算，
    // 免得后台待久了回来一下子转过去一大截。
    final seconds = (dt.inMicroseconds / 1e6).clamp(0.0, 0.1);
    if (seconds <= 0) return;
    _time.value += seconds * widget.flowSpeed;
  }

  Future<void> _load() async {
    final token = ++_token;
    final loaded = await loadAlbumTexture(widget.url);
    if (!mounted || token != _token) return;
    // Keep the current album visible while its replacement loads.
    //
    // `loadAlbumTexture` 只有两种 null：拿不到字节（4 秒预算超时 / 断网）或
    // 解码失败。那是「这一次没取到图」，不是「这张封面没有颜色」—— 一律回落
    // flatGray 会让整块背景在用户眼皮底下从暖橙变成纯灰，而且 url 不变就不会
    // 重载（实拍 shots/q_09_after_back.png：R=G=B、饱和度 0.00）。所以失败时
    // 保留屏上已有的纹理，只有还没有任何纹理可用时才退回中性灰。
    if (loaded == null && _image != null) return;
    final texture = loaded ?? AlbumTexture.flatGray();

    final image = await texture.toImage();
    if (!mounted || token != _token) return;

    final effectiveSeed = widget.seed ?? widget.url.hashCode;
    final mesh = BhpMesh.buildForSeed(
      effectiveSeed,
      subdivision: widget.subdivision,
    );

    final noise = _noise ??= await _ensureSharedNoise();
    if (!mounted || token != _token) return;

    final oldImage = _image;
    final oldMesh = _mesh;
    final oldBrightness = effectiveMeshBrightness(
      widget.brightness,
      _avgLuminance,
    );
    _image = image;
    _mesh = mesh;
    _noise = noise;
    _avgLuminance = texture.averageLuminance;
    // 从一首有封面的歌换到另一首：旧色浆垫在下面做 560ms 交叉淡入；
    // 首次加载（还没有旧图）仍走常规 500ms 淡入。
    _startFade(
      oldImage: oldImage,
      oldMesh: oldMesh,
      oldBrightness: oldBrightness,
      instantWhenNoPrev: false,
    );
    setState(() {});
  }

  /// 把一张色浆铺成一层。prev/current 共用同一份噪点与时间轴。
  Widget _layer(ui.Image image, BhpMesh mesh, double brightness) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _MeshPainter(
          mesh: mesh,
          image: image,
          noise: _noise,
          time: _time,
          brightness: brightness,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final mesh = _mesh;
    final painted = image != null && mesh != null
        ? _layer(
            image,
            mesh,
            effectiveMeshBrightness(widget.brightness, _avgLuminance),
          )
        : null;
    final prevImage = _prevImage;
    final prevMesh = _prevMesh;
    final previous = prevImage != null && prevMesh != null
        ? _layer(prevImage, prevMesh, _prevBrightness)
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
        // 纯 Flutter 渐变：零 4 万顶点开销，切歌时颜色自己淡过去。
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

class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.mesh,
    required this.image,
    required this.noise,
    required this.time,
    required this.brightness,
  }) : super(repaint: time);

  final BhpMesh mesh;
  final ui.Image image;
  final ui.Image? noise;
  final ValueNotifier<double> time;
  final double brightness;

  /// 旋转中心：uv 空间里的 (0.2, 0.2)（源码 centered = uv - float2(0.2)）。
  ///
  /// 偏心不是笔误 —— 绕正中心转，图案会像唱片一样规规矩矩地原地打转；
  /// 偏心之后每次转动都从左上往右下抹过去，才有流体的错觉。
  static const double _centerX = 0.2;
  static const double _centerY = 0.2;

  /// 铺到屏幕上的顶点（屏幕像素，已按 cover 放大），随画布尺寸缓存。
  Float32List? _positions;
  Size? _positionsSize;

  /// 复用 UV 缓冲区与 Shader，避免每帧分配 320KB 临时数组。
  Float32List? _uvs;
  ui.ImageShader? _imageShader;
  ui.Image? _shaderImage;
  ui.ImageShader? _noiseShader;
  ui.Image? _shaderNoise;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF000000),
    );

    // 旋转只能算在纹理坐标上，不能交给 ImageShader 的 local matrix：
    // Impeller 在 drawVertices 上不认那个矩阵（实测改矩阵后整块画面一动不动），
    // 也不能靠 canvas 旋转 —— 那样转的是「整块几何」，屏幕四角会露黑边。
    // 于是每帧按源码原式重算一遍 uv：
    //   finalUV = rotate(uv - 0.2, time * 2) + 0.5
    //   texel   = finalUV * textureSize
    // 三角形内是线性插值，而旋转是线性变换，所以这套逐顶点旋转与逐像素
    // 采样数学等价，不需要额外细分。
    final edge = image.width.toDouble();
    final theta = time.value * 2;
    final cosT = math.cos(theta);
    final sinT = math.sin(theta);
    final count = mesh.vertexCount;
    var uvs = _uvs;
    if (uvs == null || uvs.length != count * 2) {
      uvs = Float32List(count * 2);
      _uvs = uvs;
    }
    final srcCoords = mesh.textureCoords;
    for (var i = 0; i < count; i++) {
      final i2 = i * 2;
      final u = srcCoords[i2] - _centerX;
      final v = srcCoords[i2 + 1] - _centerY;
      uvs[i2] = (u * cosT - v * sinT + 0.5) * edge;
      uvs[i2 + 1] = (u * sinT + v * cosT + 0.5) * edge;
    }

    if (!identical(_shaderImage, image)) {
      _shaderImage = image;
      _imageShader = ui.ImageShader(
        image,
        TileMode.mirror,
        TileMode.mirror,
        Matrix4.identity().storage,
      );
    }

    final paint = Paint()
      ..colorFilter = ColorFilter.matrix([
        brightness,
        0,
        0,
        0,
        0,
        0,
        brightness,
        0,
        0,
        0,
        0,
        0,
        brightness,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ])
      ..filterQuality = FilterQuality.medium
      ..shader = _imageShader;

    canvas.drawVertices(
      ui.Vertices.raw(
        ui.VertexMode.triangles,
        _positionsFor(size),
        textureCoordinates: uvs,
        indices: mesh.indices,
      ),
      BlendMode.srcOver,
      paint,
    );
    _paintDither(canvas, size);
    _paintVignette(canvas, size);
  }

  /// 1/255 dither：overlay 一张 128±1 灰噪，只抖亮度一级。
  ///
  /// 放在网格之后、暗角之前 —— 暗角是刻意压暗的，抖动要打断的是色浆的色带。
  void _paintDither(Canvas canvas, Size size) {
    final noise = this.noise;
    if (noise == null) return;
    if (!identical(_shaderNoise, noise)) {
      _shaderNoise = noise;
      _noiseShader = ui.ImageShader(
        noise,
        TileMode.repeated,
        TileMode.repeated,
        Matrix4.identity().storage,
      );
    }
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..blendMode = BlendMode.overlay
        ..filterQuality = FilterQuality.none
        ..shader = _noiseShader,
    );
  }

  /// 顶点铺到屏幕上：按 cover 放大，不拉伸变形。
  ///
  /// 几何与纹理分开走 —— 位置用 BHP 的变形网格（鼓包在这里），纹理坐标用
  /// 未变形的 uv（颜色贴附在这里）。两者混用会让鼓包把图案也一起拧掉。
  Float32List _positionsFor(Size size) {
    final cached = _positions;
    if (cached != null && _positionsSize == size) return cached;

    final count = mesh.vertexCount;
    final positions = Float32List(count * 2);
    final aspect = size.width / size.height;
    final scaleX = aspect > 1 ? 1.0 : 1 / aspect;
    final scaleY = aspect > 1 ? aspect : 1.0;
    final halfW = size.width * 0.5;
    final halfH = size.height * 0.5;
    for (var i = 0; i < count; i++) {
      final x = mesh.positions[i * 2] * scaleX;
      final y = mesh.positions[i * 2 + 1] * scaleY;
      positions[i * 2] = (x + 1) * halfW;
      positions[i * 2 + 1] = (1 - y) * halfH;
    }
    _positions = positions;
    _positionsSize = size;
    return positions;
  }

  /// 暗角：距中心 0.3 起压暗，0.8 处压到 40%（源码 0.6 + vignette * 0.4）。
  ///
  /// 在缩放过的坐标系里画，于是等距线和 uv 空间一一对应 —— 直接把圆画在
  /// 画布上会变成两个方向压得不一样宽。
  void _paintVignette(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width, size.height);
    final shader = ui.Gradient.radial(
      const Offset(0.5, 0.5),
      0.8,
      const <Color>[
        Color(0x00000000),
        Color(0x10000000),
        Color(0x33000000),
        Color(0x56000000),
        Color(0x66000000),
      ],
      const <double>[0.375, 0.53125, 0.6875, 0.84375, 1.0],
    );
    canvas.drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint()..shader = shader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MeshPainter oldDelegate) =>
      oldDelegate.mesh != mesh ||
      oldDelegate.image != image ||
      oldDelegate.noise != noise ||
      oldDelegate.brightness != brightness;
}
