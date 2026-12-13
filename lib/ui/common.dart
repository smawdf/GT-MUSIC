import 'dart:io' show File;
import 'dart:math' as math;

import 'ios/app_icons.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../app_mode.dart';
import '../cover_cache.dart';
import '../core/dock_compact.dart';
import '../core/liquid_glass.dart';
import '../core/meilo_skin.dart';
import '../core/motion.dart';
import '../core/nav_glass_shell.dart';
import '../core/meilo_type.dart';
import 'marquee_text.dart';
import 'mini_lyric.dart';
import 'player_sheet.dart';
import '../core/net_image.dart';
import '../lyric_fallback.dart';
import '../music_book.dart';
import '../music_feed.dart';
import '../music_lyrics.dart';
import '../music_platform.dart';
import '../core/skin_controller.dart';
import '../models.dart';
import '../state.dart';
import 'am_transport.dart';
import 'ios/kit.dart';
import 'pressable.dart';

export '../core/liquid_glass.dart';
export 'pressable.dart';

/// 共享封面起飞后，迷你条里那张封面该不该继续画。
///
/// 展开进度一越过 0.01，飞行封面就已经离开胶囊原位、在全屏页里被绘制；
/// 此刻若胶囊里的封面还亮着，就会看到「两张封面」重影（double-vision）。
/// 用极窄的 0.01 阈值：静止态（p=0，包括没有 sheetProgress 的裸 pump）恒为 1，
/// 一动就立刻藏掉底下那张。注意只藏**绘制**，不摘 [artworkKey]——共享元素
/// 的起点 bounds 仍要从同一颗 CoverArt 上量。
double miniCoverFlightOpacity(double sheetProgress) =>
    sheetProgress > 0.01 ? 0.0 : 1.0;

/// 曲目切换公共时长。三档分别对应「大封面」「标题文字」「迷你条」：
/// 大封面稍慢一点给足交叉缩放的呼吸，文字与胶囊更快收住，不让信息滞后。
/// 全部低于 300ms，符合系统级状态切换的手感。
const Duration kTrackArtworkSwitchDuration = Duration(milliseconds: 240);
const Duration kTrackTextSwitchDuration = Duration(milliseconds: 180);
const Duration kMiniTrackSwitchDuration = Duration(milliseconds: 200);

/// 封面切歌的交叉缩放淡换。
///
/// 只动 opacity 与 scale（0.95 → 1.0），且始终留在父级给定的方形舞台里，
/// 所以不会把 [amArtworkFrame] 的边长或暂停 0.88 缩放顶出去。
/// [trackKey] 只认曲目身份（bookId + epIndex），进度 tick 不得触发过渡。
class TrackArtworkSwitcher extends StatelessWidget {
  const TrackArtworkSwitcher({
    super.key,
    required this.trackKey,
    required this.child,
    this.reduced = false,
    this.duration = kTrackArtworkSwitchDuration,
  });

  final Object trackKey;
  final Widget child;
  final bool reduced;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      key: const ValueKey<String>('track-artwork-switcher'),
      duration: reduced ? Duration.zero : duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.95, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey<Object>(trackKey), child: child),
    );
  }
}

/// 歌名 / 副标切歌的柔和交错切换。
///
/// [ClipRect] 把滑入的那 0.14 倍行高的位移裁在固定槽位里，不会压到进度条；
/// `layoutBuilder` 保持左对齐，长标题切换时不会左右跳。
class TrackTextSwitcher extends StatelessWidget {
  const TrackTextSwitcher({
    super.key,
    required this.trackKey,
    required this.child,
    this.reduced = false,
    this.duration = kTrackTextSwitchDuration,
    this.slideBegin = const Offset(0, 0.14),
  });

  final Object trackKey;
  final Widget child;
  final bool reduced;
  final Duration duration;
  final Offset slideBegin;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.centerLeft,
          children: <Widget>[...previousChildren, ?currentChild],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: slideBegin,
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(key: ValueKey<Object>(trackKey), child: child),
      ),
    );
  }
}

/// 全景环境流光背景组件
///
/// 液态玻璃能被"看见"的物理前提：玻璃背后必须有**有对比度的内容**。/// 均匀纯色经模糊/折射后仍是同一个纯色，玻璃就退化成一块死板色块
/// —— 这正是此前的病根：单个圆心在顶部的径向渐变，到屏幕底部已经衰减成
/// 完全均匀的底色，底栏玻璃无论怎么调参都救不回来。
///
/// 因此这里铺满高饱和柔光球，**刻意覆盖顶部、中部与底部三段**，
/// 其中底部两球是专门给 Dock 玻璃准备的折射光源，
/// 保证底栏玻璃能采到真实的色彩梯度、棱镜色散与边缘菲涅尔高光。
///
/// 多色系：底色不是只有一个色相。封面取色会给出主/第二/第三族色相
/// （见 CoverPalette），这里把第二、第三族分别铺到页面不同象限，
/// 底部再各放一球，于是底栏玻璃左右两侧折射到的颜色也不一样 ——
/// 最终效果是"多层颜色在玻璃背后缓慢叠印"，而不是单色平板。
/// 封面只有一族色相时（base2 等为 null）这些球整块不加，外观与单色版一致。
/// 封面动态环境光晕呼吸开关（设置页「封面动态环境光晕呼吸」）——
/// 由 Shell 从 AppState 同步到这个纯展示组件，免得把 state 传进来。
bool kAmbientBreath = true;

class LiquidAtmosphere extends StatefulWidget {
  final CoverPalette palette;
  const LiquidAtmosphere({super.key, required this.palette});

  @override
  State<LiquidAtmosphere> createState() => _LiquidAtmosphereState();
}

/// 单个柔光球的漂移包装。
///
/// 只做 [Transform] 与 [Transform.scale]（合成器级别的矩阵变换），
/// 球体本身裹在 [RepaintBoundary] 里 —— 渐变只光栅化一次，
/// 之后每帧只是移动一个已缓存的图层，几乎不吃 GPU。
class _Drift extends StatelessWidget {
  const _Drift({
    required this.t,
    required this.child,
    this.ax = 0,
    this.ay = 0,
    this.phase = 0,
    this.scaleAmp = 0,
  });

  final Animation<double> t;
  final Widget child;

  /// 水平 / 垂直漂移幅度（逻辑像素）。
  final double ax;
  final double ay;

  /// 相位（0..1）。几个球各自错开，才不会像一整块布一起晃。
  final double phase;

  /// 呼吸幅度（0.05 = ±5%）。
  final double scaleAmp;

  @override
  Widget build(BuildContext context) {
    // 减弱动态效果下直接退化成静止图元：连 Transform 图层都不建。
    if (!kAmbientBreath ||
        (MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
      return child;
    }
    return AnimatedBuilder(
      animation: t,
      child: child,
      builder: (context, child) {
        final v = t.value + phase;
        final dx = math.sin(v * 2 * math.pi) * ax;
        final dy = math.cos(v * 2 * math.pi) * ay;
        // 与轨迹同频、相位差 90° → 球心画椭圆时半径同步起伏，
        // 看起来像"气团在飘"，而不是"圆片在平移"。
        final s = 1.0 + math.sin(v * 2 * math.pi + math.pi / 2) * scaleAmp;
        return Transform.translate(
          offset: Offset(dx, dy),
          child: Transform.scale(scale: s, child: child),
        );
      },
    );
  }
}

class _LiquidAtmosphereState extends State<LiquidAtmosphere>
    with TickerProviderStateMixin {
  /// 三条**互质**周期（18s / 23s / 29s）。
  ///
  /// 单独一个整体缩放看不出"流动"，只会周期性荡一下；三个球各按自己的
  /// 周期走，合成视觉周期约 3.3 小时，观感上是持续缓慢的漂移，
  /// 永远碰不到重复的接缝。
  late final AnimationController _driftA = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  late final AnimationController _driftB = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 23),
  );
  late final AnimationController _driftC = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 29),
  );

  List<AnimationController> get _all => [_driftA, _driftB, _driftC];

  /// 首次 build 前 [didChangeDependencies] 会先跑，那里才允许读 MediaQuery，
  /// 因此这里不再写 initState。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTickers();
  }

  @override
  void didUpdateWidget(covariant LiquidAtmosphere oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTickers();
  }

  /// 系统「减弱动态效果」（iOS 减弱动态效果 / Android 移除动画）必须被尊重。
  ///
  /// 极光层是全屏常驻的无限动画：三个 ticker 各自 18/23/29 秒永不停歇，
  /// 屏亮着就一直重绘。对晕动敏感的用户这是持续的干扰，对电池是纯粹的浪费。
  /// 关闭时把三个球停在各自的初始位置（静态极光，构图不塌），而不是直接隐藏。
  bool get _reduced =>
      kAmbientBreath == false ||
      (MediaQuery.maybeOf(context)?.disableAnimations ?? false);

  void _syncTickers() {
    for (final c in _all) {
      if (!_reduced) {
        if (!c.isAnimating) c.repeat();
      } else if (c.isAnimating) {
        c.stop();
        c.value = 0;
      }
    }
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  /// 三档 stops：中心实、中段厚、边缘彻底化开。
  /// 两档渐变在球与球叠印处会留下可见的硬边。
  static Widget _blob(Color c, double alpha) => DecoratedBox(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(
        colors: [
          c.withValues(alpha: alpha),
          c.withValues(alpha: alpha * 0.52),
          c.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.46, 1.0],
      ),
    ),
  );

  /// 把"底色档"提纯成"暗部档"。
  ///
  /// CoverPalette 的 base / deep 是给纸感底色定标的（s 只有 0.055–0.185），
  /// 直接拿去当光球，在亮底上铺出来只是一层白雾 —— 于是整页只有 accent
  /// 那一颗饱和红球看得见，观感就是"满屏一个红"。这里按同一色相把饱和度
  /// 抬上来、明度压下去，得到真正的暗部色，氛围层才出现
  /// 亮红 → 中间调 → 深红的纵向层次。
  static Color _deepTone(Color c, {double sat = 2.6, double light = 0.42}) {
    final h = HSLColor.fromColor(c);
    return h
        .withSaturation((h.saturation * sat).clamp(0.0, 1.0))
        .withLightness(light.clamp(0.0, 1.0))
        .toColor();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 底衬走皮肤页底色（浅 #F2F2F7 / 深纯黑）：播放页的极光仍是封面取色，
    // 但那层光叠在同一块页底上，才和其余页面是同一个色系。
    final bg = MeiloSkin.page(isDark);

    // 浅色底吃色浅，同样的 alpha 会糊成一片粉；深色底相反。
    // 两套 alpha 分开标定，而不是共用一个数。
    double a(double dark, double light) => isDark ? dark : light;

    // 第二、第三色系：封面上真的存在别的色相时才用，否则回落主色系。
    final accent2 = palette.accent2 ?? palette.accent;
    final deepAlt = _deepTone(palette.deep2 ?? palette.deep);

    return RepaintBoundary(
      child: ColoredBox(
        color: bg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── 上段：斜向流光带 + 主极光 ──
            //
            // 光带是"流动感"的主要载体：一颗圆球被非等比拉成椭圆再旋转 24°，
            // 就成了一条边缘自然化开的宽幅柔光，缓慢横扫上三分之一屏 ——
            // 比几颗原地呼吸的球更像"光在走"。
            //
            // 这里刻意不用 LinearGradient 画带子：矩形把对角线渐变投影成
            // t≈0 / 0.32 / 0.68 / 1，其中两条边落在半透明区间，
            // 旋转后会在屏幕上留下一条肉眼可见的直线分界。
            // 拉长的球边缘恒定 alpha→0，怎么转都不会有硬边。
            Positioned(
              top: 10,
              left: 20,
              width: 350,
              height: 300,
              child: _Drift(
                t: _driftC,
                ax: 56,
                ay: 14,
                phase: 0.4,
                child: RepaintBoundary(
                  child: Transform.rotate(
                    angle: -0.42,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(2.6, 0.78, 1.0),
                      child: _blob(palette.accent, a(0.40, 0.38)),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: -150,
              left: -170,
              width: 380,
              height: 380,
              child: _Drift(
                t: _driftA,
                ax: 44,
                ay: 30,
                scaleAmp: 0.05,
                child: RepaintBoundary(
                  child: _blob(palette.accent, a(kAuroraPeakDark, 0.46)),
                ),
              ),
            ),
            Positioned(
              top: -110,
              right: -150,
              width: 320,
              height: 320,
              child: _Drift(
                t: _driftB,
                ax: 34,
                ay: 26,
                phase: 0.5,
                scaleAmp: 0.06,
                child: RepaintBoundary(child: _blob(accent2, a(0.38, 0.24))),
              ),
            ),

            // ── 中段：暗部过渡，只压左侧，右侧留给内容呼吸 ──
            Positioned(
              top: 430,
              left: -200,
              width: 360,
              height: 360,
              child: _Drift(
                t: _driftB,
                ax: 38,
                ay: 40,
                phase: 0.25,
                scaleAmp: 0.055,
                child: RepaintBoundary(
                  child: _blob(_deepTone(palette.deep), a(0.44, 0.40)),
                ),
              ),
            ),
            Positioned(
              top: 690,
              right: -170,
              width: 300,
              height: 300,
              child: _Drift(
                t: _driftC,
                ax: 32,
                ay: 30,
                phase: 0.15,
                scaleAmp: 0.05,
                child: RepaintBoundary(
                  child: _blob(palette.accent, a(0.30, 0.18)),
                ),
              ),
            ),

            // ── 下段：Dock 玻璃的折射光源，左右不同色相 ──
            Positioned(
              bottom: -170,
              right: -160,
              width: 400,
              height: 400,
              child: _Drift(
                t: _driftA,
                ax: 42,
                ay: 24,
                phase: 0.75,
                scaleAmp: 0.045,
                child: RepaintBoundary(
                  child: _blob(palette.accent, a(kAuroraPeakDark, 0.40)),
                ),
              ),
            ),
            Positioned(
              bottom: -140,
              left: -150,
              width: 330,
              height: 330,
              child: _Drift(
                t: _driftB,
                ax: 36,
                ay: 22,
                phase: 0.35,
                scaleAmp: 0.05,
                child: RepaintBoundary(
                  child: _blob(
                    _deepTone(palette.deep, light: 0.38),
                    a(0.46, 0.34),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: -150,
              left: 110,
              width: 320,
              height: 320,
              child: _Drift(
                t: _driftC,
                ax: 30,
                ay: 26,
                phase: 0.85,
                scaleAmp: 0.05,
                child: RepaintBoundary(child: _blob(deepAlt, a(0.42, 0.32))),
              ),
            ),

            // ── 收口：中心留白罩 ──
            //
            // 所有球都压在四角与上下边缘，这一层再把色彩往四周推一把，
            // 于是整页的观感是"中间亮 → 四周浓"的方向性渐变，
            // 而不是满屏一个色。
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.06),
                      radius: 0.68,
                      colors: [
                        bg.withValues(alpha: a(0.42, 0.34)),
                        bg.withValues(alpha: a(0.26, 0.22)),
                        bg.withValues(alpha: a(0.10, 0.12)),
                        bg.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.36, 0.70, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 格式化时长（例如 1611 秒 -> "26:51"）
String fmtDur(Duration d) {
  final s = d.inSeconds;
  if (s <= 0) return '00:00';
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// 优雅时长描述（例如 1611 秒 -> "本回 26 分 51 秒"）
String humanDur(int seconds) {
  if (seconds <= 0) return '时长未知';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return m > 0 ? '本回 $m 分 ${s.toString().padLeft(2, '0')} 秒' : '本回 $s 秒';
}

/// 封面图片渲染器（支持平滑超椭圆、高光刃边与优雅投影）
class CoverArt extends StatefulWidget {
  final String url;
  final double size;
  final double radius;
  final bool rotating;

  /// 铺满父容器（用作背景时）。false 时是固定 [size] 的方形封面。
  final bool expand;

  /// 占位底色：图片还没解码完、或加载失败时露出的那一块。
  ///
  /// 深底场景（全屏播放页）必须显式给深色。走默认值时浅色主题会回落到
  /// 近乎白的浅灰 0xFFE8EAF0，铺在深色播放页上就是一整块刺眼白方块。
  final Color? placeholderColor;

  /// 按多大的边长去解码（null = 用 [size]）。
  ///
  /// 只为**尺寸在动画里每帧变**的用法准备：解码宽度跟着 [size] 走的话，
  /// 每一帧都会算出新的 memCacheWidth → ImageProvider 换 key → Image 把
  /// 已解码的帧丢掉重新解析，整段动画里封面就是一块占位底色（实测播放页
  /// 封面缩成小封面那 400ms 里有 15 帧全黑）。把解码宽度钉成最终尺寸即可。
  final double? decodeSize;

  /// 是否描一条 0.5dp 发丝边。默认 **不画**：过去无条件 0.8dp 亮白边框让
  /// 播放页方形封面、全出血封面、专辑/歌单大封面都带着一圈生硬白框。
  /// 只有需要在浅色页面上界定卡片边界时才显式打开。
  final bool showBorder;

  /// 这一张封面**真的画出来了**（本地缓存命中的底图，或网络图解码完成）时
  /// 回调一次。播放页用它把「收藏星标的封面强调色」和「封面出现」锁在同一帧，
  /// 避免出现「星标先变成新歌的颜色、封面还在淡入」的半拍。
  ///
  /// 回调可能在 build 的同一帧之后触发（post-frame），因此调用方在回调里
  /// `setState` 是安全的；同一个 url 只触发一次，换 url 后重新计。
  final VoidCallback? onImageReady;

  const CoverArt({
    super.key,
    required this.url,
    this.size = 64,
    this.radius = 18,
    this.rotating = false,
    this.expand = false,
    this.placeholderColor,
    this.decodeSize,
    this.showBorder = false,
    this.onImageReady,
  });

  @override
  State<CoverArt> createState() => _CoverArtState();
}

class _CoverArtState extends State<CoverArt> {
  /// 本张图是否已经通知过 [CoverArt.onImageReady]。换 url 时清零。
  bool _readyNotified = false;

  /// 网络图（或它的缓存）是否已经真的画出来了。
  ///
  /// 有本地缓存底图时，本地 `Image.file` 与 `CachedNetworkImage` 会同时在
  /// 树里各解一张全尺寸图（同一个文件 + 同一个网络 url，两层叠画、两份解码）。
  /// 网络图画出来之后就没必要再留底图：置位后把本地层摘掉，省一份解码与
  /// 一张全屏位图。
  bool _networkLoaded = false;

  @override
  void didUpdateWidget(CoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _readyNotified = false;
      _networkLoaded = false;
    }
  }

  /// 网络图首帧画出来之后摘掉本地底图。必须放到当前帧之后：
  /// `imageBuilder` 在 build 里被调用，同步 `setState` 会撞断言。
  void _markNetworkLoaded() {
    if (_networkLoaded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _networkLoaded) return;
      setState(() => _networkLoaded = true);
    });
  }

  /// 只通知一次，且永远放在当前帧之后：`build` 里同步回调外部 `setState`
  /// 会撞「setState() called during build」。
  void _notifyReady() {
    if (_readyNotified || widget.onImageReady == null) return;
    _readyNotified = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onImageReady?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fallbackBg = widget.placeholderColor ?? MeiloSkin.placeholder(isDark);
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final double displaySize = widget.decodeSize ?? widget.size;
    final int decodePx = (displaySize * dpr).round();
    // 统一升到 https 并按显示尺寸向图床要合适大小（coverRequestUrl 内部已含
    // secureImageUrl）。缩略图不再拉原图，解码宽度与下载尺寸对齐。
    final String src = coverRequestUrl(widget.url, px: decodePx);

    // 取色（CoverSampler.fromUrl）与通知大图都会把封面落到 CoverCache；那里
    // 已经有同一张图时，先用本地文件零延迟铺一层底，网络高清图到了再盖上去。
    // 以前这里只认网络地址：色已经取完、星标已经变色，封面方框却还在下载 /
    // 500ms 淡入里空着 —— 真机上就是「封面慢半拍」。
    final String? localPath = CoverCache.peekCachedPath(widget.url);
    if (localPath != null) _notifyReady();

    return Container(
      width: widget.expand ? null : widget.size,
      height: widget.expand ? null : widget.size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        // 列表里的小缩略图（≤64dp）**不画投影**：每行一颗高斯阴影就是一份
        // 离屏模糊，几十行同时滚动时光栅线程直接被拖死，而且 44dp 的小图上
        // 根本看不出这层阴影。大封面（播放页 / 详情页）保留投影撑层次。
        boxShadow: widget.expand || widget.size <= 64
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                  blurRadius: widget.size * 0.22,
                  offset: Offset(0, widget.size * 0.08),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      fallbackBg,
                      Color.alphaBlend(
                        Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
                        fallbackBg,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 本地缓存底图：与网络图同一个解码宽度，避免先按原图解码再缩。
            // 网络图一画出来就摘掉这一层（见 [_networkLoaded]）：两张全尺寸
            // 图永久叠画等于白付一份解码和一张位图。
            if (localPath != null && !_networkLoaded)
              Positioned.fill(
                child: Image.file(
                  File(localPath),
                  fit: BoxFit.cover,
                  cacheWidth: decodePx,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            if (src.isNotEmpty)
              Positioned.fill(
                child: CachedNetworkImage(
                  imageUrl: src,
                  fit: BoxFit.cover,
                  // 网易云图床认 UA 不认 Referer（core/net_image.dart）：书封面不走
                  // 这个头也能取到，歌封面不加就 403。
                  httpHeaders: imageHeadersFor(src),
                  // 按显示尺寸解码：不设的话按原始像素解码，滚动时新卡片
                  // 的解码开销会直接顶到光栅线程上。
                  memCacheWidth: decodePx,
                  // 140ms 已足够遮住网络图替换本地底图时的那一下跳变；原来是
                  // 默认 500ms，把「封面迟半拍」直接拖成肉眼可见的空白窗。
                  fadeInDuration: const Duration(milliseconds: 140),
                  fadeOutDuration: Duration.zero,
                  // 加载中**不放转圈**：CircularProgressIndicator 是无限动画，
                  // 会让所在列表每帧都重绘 —— 列表里每个玻璃卡片于是每帧重新
                  // 采一次背景，滚动直接塌到 10fps 级。占位只用下面的底色块。
                  placeholder: (context, urlStr) => const SizedBox.shrink(),
                  imageBuilder: (context, imageProvider) {
                    _markNetworkLoaded();
                    _notifyReady();
                    return Image(
                      image: imageProvider,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    );
                  },
                  errorWidget: (context, urlStr, error) {
                    // 网络图挂了（网易云图床 403 / 超时）不代表这张封面不存在：
                    // 下面那层本地缓存图已经画好了，再在它上面盖一颗大号报错
                    // 音符，等于把一张完好的离线封面涂花。有本地底图就闭嘴。
                    //
                    // 但仍然要 `_notifyReady()`：播放页的收藏星标强调色在等
                    // 「封面出现」这个信号，一张永远失败的网图若不回调，星标就
                    // 一直卡在上一首歌的颜色上。
                    _notifyReady();
                    if (localPath != null) return const SizedBox.shrink();
                    return Center(
                      child: Icon(
                        AppIcons.musicNote,
                        color: Colors.white.withValues(
                          alpha: isDark ? 0.35 : 0.45,
                        ),
                        size: (widget.size * 0.42).clamp(14.0, 48.0),
                      ),
                    );
                  },
                ),
              )
            else if (!widget.expand)
              Center(
                child: Icon(
                  AppIcons.musicNote,
                  color: Colors.white.withValues(alpha: isDark ? 0.35 : 0.45),
                  size: (widget.size * 0.42).clamp(14.0, 48.0),
                ),
              ),
            // 按需发丝描边：默认不画，避免方形封面/全出血封面那圈硬白框。
            if (widget.showBorder)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.black.withValues(alpha: 0.08),
                      width: 0.5,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 自建歌单的 Apple Music 2×2 四封面拼贴。
///
/// 去重后满 4 张有效封面时画无缝四宫格；不足 4 张回落为一张普通封面。
class PlaylistMosaicCover extends StatelessWidget {
  const PlaylistMosaicCover({
    super.key,
    required this.covers,
    required this.size,
    required this.radius,
    this.showBorder = false,
  });

  final List<String> covers;
  final double size;
  final double radius;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final unique = <String>[
      for (final url in covers)
        if (url.isNotEmpty && seen.add(url)) url,
    ];
    if (unique.length >= 4) {
      final half = size / 2;
      return ClipRRect(
        key: const ValueKey<String>('playlist-mosaic-grid'),
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(
          width: size,
          height: size,
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  CoverArt(url: unique[0], size: half, radius: 0),
                  CoverArt(url: unique[1], size: half, radius: 0),
                ],
              ),
              Row(
                children: <Widget>[
                  CoverArt(url: unique[2], size: half, radius: 0),
                  CoverArt(url: unique[3], size: half, radius: 0),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return CoverArt(
      url: unique.isEmpty ? '' : unique.first,
      size: size,
      radius: radius,
      showBorder: showBorder,
    );
  }
}

/// 全局背景环境光层：纯净极夜深空背景叠加柔和的封面主题微光
class PingshuBackdrop extends StatelessWidget {
  final CoverPalette palette;
  final Widget child;

  const PingshuBackdrop({
    super.key,
    required this.palette,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      // 底色跟随皮肤语义色：以前深色写死 CozyPalette.background、浅色写死
      // #F2F3F7，换主题后环境光层与页面纸面差一档，页脚会露出一条色带。
      color: MeiloSkin.page(isDark),
      child: Stack(
        children: [
          if (isDark) ...[
            Positioned(
              top: -60,
              right: -40,
              width: 320,
              height: 320,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        palette.accent.withValues(alpha: 0.16),
                        palette.accent.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 40,
              left: -50,
              width: 300,
              height: 300,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        palette.accent.withValues(alpha: 0.12),
                        palette.accent.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          child,
        ],
      ),
    );
  }
}

/// 悬浮迷你播放器：**两块 44dp 玻璃药丸**，中间留一道 8dp 的真空隙。
///
/// 拆块的原因（照参照图改的，不是口味）：一条整屏宽的薄玻璃把页面内容全闷在
/// 同一条雾里，封面、标题、两颗键挤在一行，谁也读不出层级。拆开之后
/// 左块只讲「放的是哪一首」，右块只讲「怎么控制」，缝里透出来的内容就是背景。
///
/// 参数沿革（都是照源码 / 实机改的）：
/// * 高度 56 → **44**，圆角 = h/2 的真胶囊，不再是 R24 的圆角矩形；
/// * 封面 40 → **28**（圆角 5），文字 15/13 → **13 w600 / 11 @72%**；
/// * 两颗 38dp 玻璃圆按钮 → **透明命中区 + 裸图标**（播放 22 / 下一首 26）：
///   源码里迷你条内部只有一处玻璃，就是它自己的容器（`§11` 那张表的注脚）。
/// * 材质与底栏同一路（`GlassSurfaceStyle.Navigation`），故配方走 `navGlass`
///   而不是 `tabGlass`（后者自带 5% 白雾，叠上叠色层就是白上叠白）。
/// 迷你条「下一首」的可见度：1 = 普通态在场，0 = 紧凑态退场。
///
/// 照 MeiloX `MiniPlayer.kt:172` 的 `showNextButton = (1 - compactProgress) > 0.001f`，
/// 但原版还给了三条一起走的收尾：宽度 `40 × v`、alpha `v`、
/// scale `0.82 + 0.18 × v`。三条缺一条就会「形变到一半忽然少一颗键」。
double miniNextVisibility(double compactProgress) =>
    (1 - compactProgress).clamp(0.0, 1.0);

/// 退场途中的命中区宽度：40dp 线性收到 0。
double miniNextWidth(double compactProgress) =>
    MeiloSkin.miniHit * miniNextVisibility(compactProgress);

/// 退场途中的缩放：1 → 0.82。
double miniNextScale(double compactProgress) =>
    0.82 + 0.18 * miniNextVisibility(compactProgress);

class MiniPlayerCapsule extends StatelessWidget {
  final AppState state;

  /// 这条播放条代表哪本书。不能直接读 [AppState.bookId]：App 不带目录，
  /// 冷启动时断点书恢复不出来（`bookId` 是空串），但「上次听」要常驻 ——
  /// 那时 Shell 传进来的就是历史上最近听的那本。
  final String bookId;
  final VoidCallback onOpen;
  final VoidCallback onToggle;
  final VoidCallback onNext;

  /// 右滑切上一首。可选：听书 / 单曲队列没有「上一首」的真实目标，不传时
  /// 右滑只做一层轻量边界阻尼再回弹 —— 绝不能把右滑误判成「下一首」。
  final VoidCallback? onPrev;

  /// 底栏收成紧凑态的程度（0 = 普通，1 = 紧凑）。只用来收掉「下一首」——
  /// MeiloX `MiniPlayer.kt:172` 的 `showNextButton = (1 - compactProgress) > 0.001f`：
  /// 紧凑胶囊里只留那颗播放键，位置让给标题和歌手（那会儿文字区只有 200dp
  /// 出头，两颗键就把「G.E.M.邓紫棋」挤成「G.E.M.邓…」）。
  ///
  /// 传的是**可监听的值**而不是 `double`：形变 320ms 里父级每帧都要变，但这条
  /// 胶囊的其他部分（封面、两行字、玻璃）一个字段都不用跟着动 —— 让同一个
  /// widget 实例一路传下去（`AnimatedBuilder.child`），Flutter 会整棵跳过
  /// rebuild，只有下面那个 `ValueListenableBuilder` 里的一小块在跑。
  /// 裸 pump 与测试传 `const AlwaysStoppedAnimation<double>(1)` 即可。
  final ValueListenable<double> compact;

  /// 位置与留白一律由父级给（普通态左右 0、紧凑态 `dockCompactMiniBounds`），
  /// 这条胶囊自己不加任何水平内边距 —— 加一层就和底栏整簇差一道边。
  const MiniPlayerCapsule({
    super.key,
    required this.state,
    required this.bookId,
    required this.onOpen,
    required this.onToggle,
    required this.onNext,
    this.onPrev,
    this.compact = const AlwaysStoppedAnimation<double>(0),
    this.sheetProgress,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
    this.artworkKey,
    this.lyricChain,
    this.lyricLoader,
    this.height = MeiloSkin.miniHeight,
    this.coverSize = MeiloSkin.miniCover,
  });

  /// 播放页展开进度（0 = 收起、1 = 全屏）：展开期间同步淡出胶囊内部文字与按钮，
  /// 让迷你条与长出来的全屏播放页自然交接、不重影。
  final ValueListenable<double>? sheetProgress;

  /// 上滑迷你条跟手拉起播放页的拖拽回调（由 Shell 驱动 `_playEnter`）。
  final GestureDragStartCallback? onVerticalDragStart;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final VoidCallback? onVerticalDragCancel;

  final Key? artworkKey;

  /// 歌词取词链与网易云 loader 的注入点：生产环境留空走默认链路，
  /// 单测传假链就不联网（与 [LyricsPane] 同一套约定）。
  final List<LyricFetcher>? lyricChain;
  final Future<Lrc> Function(int id)? lyricLoader;

  /// 这条胶囊的高度。默认 44（MeiloX 的 MiniPlayerHeight）；放进底栏时 Shell 传
  /// `MeiloSkin.dockMiniHeight`（比导航栏的 60 矮一档），合并成一行时居中在那两颗圆之间。
  final double height;

  /// 封面边长：高度变了封面跟着放大，保持封面占高的比例（默认 28 / 44 ≈ 0.64）。
  final double coverSize;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 冷启动后这本书可能还没进内存库（整本集表要现取，1-3 秒）：标题、
    // 演播者、封面先从历史里补 —— 否则底部会是一条只有按钮的空标题条。
    HistoryEntry? lastHeard;
    for (final h in state.history) {
      if (h.id == bookId) {
        lastHeard = h;
        break;
      }
    }
    final bookMeta = state.metaOf(bookId);
    final titleText = bookMeta.title.isNotEmpty
        ? bookMeta.title
        : (lastHeard?.title ?? '');
    final artistText = bookMeta.artist.isNotEmpty
        ? bookMeta.artist
        : (lastHeard?.artist ?? '');
    final coverUrl = state.book(bookId)?.cover ?? lastHeard?.cover ?? '';
    // 只有这条播放条指向的就是播放中的那本书时，才用运行时的回次与播放态；
    // 冷启动常驻的历史书用历史里记下的回次，别把别的书的进度画上来。
    final sameBook = bookId == state.bookId;
    final epIndex = sameBook ? state.epIndex : (lastHeard?.ep ?? 1);
    final ep = sameBook ? state.episode(bookId, epIndex) : null;
    final epTitle = ep?.displayTitle ?? '第$epIndex回';
    final totalEpisodes = state.totalOf(bookId);
    final isPlaying = sameBook && state.playing;

    // MeiloX 迷你条文字走 onSurface（深色白 / 浅色黑），不用强调色。
    final fg = MeiloSkin.text(isDark);
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    // 玻璃材质与底栏同路：源码 `style = GlassSurfaceStyle.Navigation`，
    // 所以配 navGlass（压白雾、把颜色让给叠色层），不用 tabGlass —— 后者
    // 自己带 5% 白雾，配上叠色层就是「白上叠白」，实机量出播放条 (2,2,2)
    // 对底栏 (34,34,35)，两条玻璃差 17 倍。
    //
    // 折射 / 透明度直接订阅 SkinScope：外观页滑块一动，迷你条与底栏必须同一帧
    // 换材质，否则两条并排立刻看出不是一种玻璃。没有 SkinScope 时退回全局量。
    final skinScope = SkinScope.maybeOf(context);
    final settings = navGlass(
      context,
      dark: isDark,
      refraction: skinScope?.glassRefraction,
      transparency: skinScope?.glassTransparency,
    );

    // 音乐模式的迷你条与听书模式只差一处（下面用到）：右下那颗键是「下一首」
    // 而不是「下一集」—— 歌没有回目的概念。
    // 药丸底缘那条 1.5dp 进度线已删（`ValueKey('mini-progress')`）：进度只由
    // 播放页交代，`test/mini_player_music_test.dart` 断言三种模式都 findsNothing。
    // 裸 pump（单测 / 预览）时树上没有 ModeScope，按接双模式之前的行为（听书）
    // 渲染 —— 与 app-modes.md 里那条「没有 ModeScope 就当听书」的约定一致。
    final music = ModeScope.maybeOf(context)?.isMusic ?? false;
    // 「下一首/下一集」到底存不存在。没有就置灰 —— MeiloX 的做法是
    // enabled = canSkipNext，而不是画一颗点下去毫无反应的键。
    //
    // 三档判断按「谁能回答这个问题」排序：队列里有别的曲目就问队列；队列
    // 只有当前这一首（从搜索结果或榜单直接点开某首歌）时，音乐模式就是到头
    // 了；听书模式退回整本集表的 epIndex < total。冷启动的常驻历史书还没进
    // 内存库（totalOf 为 0），那种情况不能置灰：点下去会先把书切回来再推进。
    //
    // 音乐模式的「下一首」**永远可按**。队列里有下一首就换歌；没有目标时
    // PlayerService.next 会退回「重播当前」，按下去一定有反馈。早先这里是
    // `peekNext != null`，冷启动恢复出来的单曲队列让这颗键整颗灰掉 ——
    // 用户 2026-10-29 报的「下一首怎么是灰的」就是它。
    final bool canSkipNext;
    final q = state.queue;
    if (music) {
      canSkipNext = true;
    } else if (q.hasMultiple) {
      canSkipNext = true;
    } else if (sameBook) {
      canSkipNext = totalEpisodes > 0 && epIndex < totalEpisodes;
    } else {
      canSkipNext = true;
    }
    // 音乐模式没有回目：下面一行要是写成「张曦匀 · 第1回」，等于把单集专辑
    // 的内部编号漏给用户看。
    // 多集听书 / 多 P B 站合集反过来：主标题只能是整本书/整条视频的名字，
    // 副标题优先给当前回目名，否则用户不知道自己停在第几回 / 哪一 P。
    final multiEpisode = totalEpisodes > 1;
    final String subText;
    if (music) {
      subText = artistText;
    } else if (multiEpisode &&
        epTitle.trim().isNotEmpty &&
        epTitle.trim() != titleText.trim() &&
        artistText.trim().isEmpty) {
      // 多集内容在没有演播者姓名时才只摆回目名；有演播者时仍带上姓名，
      // 否则「第7回」这种通用回目在列表里认不出是谁讲的（阅读器契约）。
      subText = epTitle;
    } else {
      subText = [artistText, epTitle].where((t) => t.isNotEmpty).join(' · ');
    }

    // 第二行的排版：11sp / 行高 13 / 72% 墨色。标题与副标都走「溢出才滚」。
    final subStyle = MeiloType.style(
      size: 11,
      lineHeight: 13,
      color: fg.withValues(alpha: 0.72),
      tracking: tracking,
    );

    // 播放条的第二行要不要换成歌词：只有「音乐模式 + 这条胶囊就是正在放的这首
    // + 已经有播放进度」才换。听书没有词；胶囊指着历史上的另一本时，位置是
    // 别的歌的时间轴，换了就是拿别人家的词配上这首歌。
    final showLyric = music && sameBook && state.hasActiveTrack;

    // 生产环境一律读 AppState 上那一枚共享控制器：播放条与播放页同一份词、
    // 同一份繁简、同一份偏移、同一个毫秒切行（Issue #6）。调用方显式注入了
    // 取词链 / loader（单测的离线链路）时不接管 —— 注入即覆盖，那条链路本来
    // 就是为了不联网而存在的。
    final sharedLyrics = (lyricLoader == null && lyricChain == null)
        ? state.activeLyrics
        : null;

    // 老链路把进度喂给第二行；有共享控制器时这一整块连 ValueListenableBuilder
    // 都不挂 —— 播放条（玻璃 / 封面 / 跑马灯 / 两颗键）不再跟着 200ms 时钟重建。
    Widget lyricLine(Duration at) => MiniLyricLine(
      rid: ep?.rid ?? '',
      title: titleText,
      artist: artistText,
      position: at,
      duration: state.duration > Duration.zero ? state.duration : null,
      // 与播放页同一条时间轴：全局 + 本曲。
      offsetMs: state.effectiveLyricOffsetMs(ep?.rid ?? ''),
      fallback: subText,
      style: subStyle,
      chain: lyricChain,
      loader: lyricLoader,
      controller: sharedLyrics,
      simplified: state.lyricSimplified,
    );

    // 一整条：玻璃只画一层，封面、两行字、两颗键都长在同一条胶囊里。
    // 拆成左右两块读起来像两个互不相干的部件，而播放条本身就是一个控件。
    // 库里的现成货都不合适：GlassToolbar 是满宽矩形工具条（贴屏边、带顶边线），
    // GlassButtonGroup 只装按钮、装不下「封面 + 两行字」；所以仍用 GlassContainer
    // 画这一条，配方与底栏同源（navGlass + navFills + NavInnerShadow）。
    // 左右留白由父级给（普通态 0、紧凑态 dockCompactMiniBounds），这里不再
    // 自己吃一道 dockSide —— 否则播放条比底栏整簇窄一圈，两条边对不齐
    // （实机量到右端差 25dp，一眼就看见两根不在一个矩形里）。
    // 只有「封面 + 两行字」跟手横移：玻璃壳体与右侧两颗键原地不动。
    // 横移状态放在 [_MiniSwipeContent] 内部 —— 它自己是一个 StatefulWidget，
    // 跟手只重绘这一块；外层仍是 `AnimatedBuilder.child` 里的同一个实例，
    // 底栏 320ms 形变期不会因此带着整棵子树重建。
    // 切歌身份：进度、播放态、歌词行都不算换曲。冷启动时 state.bookId 还是
    // 空串，用胶囊实际指向的 bookId 兜住，避免从历史恢复的那一刻误触发。
    final trackKey = '${state.bookId.isEmpty ? bookId : state.bookId}:$epIndex';
    final reduced = Motion.reduced(context);
    final leading = Row(
      children: [
        // 左内距按胶囊左端半圆反解（`miniCoverInset`）：写死 8dp 时封面
        // 左上角离弧线只剩 0.2dp，50 高的条里看着像溢出了玻璃
        // （2026-11-23 YG 实拍）。公式同时兜住「换高度 / 换封面尺寸」。
        SizedBox(
          width: miniCoverInset(height: height, coverSize: coverSize),
        ),
        AnimatedSwitcher(
          key: const ValueKey<String>('mini-artwork-switcher'),
          duration: reduced ? Duration.zero : kMiniTrackSwitchDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: KeyedSubtree(
            key: ValueKey<Object>(trackKey),
            child: sheetProgress == null
                ? CoverArt(
                    key: artworkKey,
                    url: coverUrl,
                    size: coverSize,
                    radius: MeiloSkin.miniCoverRadius,
                  )
                : ValueListenableBuilder<double>(
                    valueListenable: sheetProgress!,
                    // CoverArt 始终挂载（artworkKey 在树上、bounds 可测），
                    // 只把它的绘制藏掉 —— 飞行封面接手后不再有第二张封面。
                    child: CoverArt(
                      key: artworkKey,
                      url: coverUrl,
                      size: coverSize,
                      radius: MeiloSkin.miniCoverRadius,
                    ),
                    builder: (context, p, child) => Opacity(
                      opacity: miniCoverFlightOpacity(p),
                      child: child,
                    ),
                  ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TrackTextSwitcher(
            key: const ValueKey<String>('mini-text-switcher'),
            trackKey: trackKey,
            slideBegin: const Offset(0.06, 0),
            duration: kMiniTrackSwitchDuration,
            reduced: reduced,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 两行都走「溢出才滚」的跑马灯（MeiloX `MiniMediaInfo`
                // 里两行都是 `AppleMusicMarqueeText`，`edgeWidth = 8.dp`）。
                // 字号对齐原版：标题 12sp SemiBold、歌手 11sp。
                // 播放页正在展开时关掉滚动：那时这条胶囊正被当成缩放锚点，
                // 底下一行字还在自己跑，看起来像两次动画打架。
                MarqueeText(
                  text: titleText,
                  style: MeiloType.style(
                    size: 12,
                    weight: FontWeight.w600,
                    lineHeight: 15,
                    color: fg,
                    tracking: tracking,
                  ),
                ),
                if (showLyric)
                  if (sharedLyrics != null)
                    lyricLine(state.position)
                  else
                    // 只有「注入独立取词链」的那条路还需要父级按 200ms 供时钟：
                    // 共享控制器自己按下一行的时间戳排定时器，播放条整块不动。
                    ValueListenableBuilder<Duration>(
                      valueListenable: state.positionListenable,
                      builder: (context, at, _) => lyricLine(at),
                    )
                else
                  MarqueeText(text: subText, style: subStyle),
              ],
            ),
          ),
        ),
      ],
    );

    final innerRow = Row(
      children: [
        Expanded(
          child: _MiniSwipeContent(
            key: const ValueKey<String>('mini-swipe'),
            sheetProgress: sheetProgress,
            canSkipNext: canSkipNext,
            onNext: onNext,
            onPrev: onPrev,
            // Align 把命中区撑满胶囊高度（50dp）：手指落在文字行上下的玻璃上
            // 也照样能滑，而不是只认那 30dp 高的一行字。
            child: Align(alignment: Alignment.centerLeft, child: leading),
          ),
        ),
        // 文字与键之间 8dp：40dp 命中区本身没有底，贴紧文字就会被
        // 读成标题的一部分。
        const SizedBox(width: 8),
        AppleMusicTransportButton(
          key: const ValueKey<String>('mini-play'),
          targetSize: MeiloSkin.miniHit,
          semanticLabel: isPlaying ? '暂停' : '播放',
          onPressed: onToggle,
          // 迷你条两档字号：pause.fill 18dp、play.fill 16dp
          // （play 额外右移 1dp 的光学校正在 am_transport 里按比例做）。
          child: AppleMusicPlayPauseIcon(
            playing: isPlaying,
            playSize: 16,
            pauseSize: 18,
            color: fg,
          ),
        ),
        // 紧凑态收掉「下一首」，与 MeiloX 一致（`MiniPlayer.kt:172`：
        // `showNextButton = (1 - compactProgress) > 0.001f`，为 false 时
        // 整块不挂）。原版是「宽度 40 × visibility、alpha = visibility、
        // scale = 0.82 + 0.18 × visibility、clip = true」三条一起走 ——
        // 不这样就会出现「形变到一半突然少一颗键」的跳帧。
        // 只有这一小块吃形变进度：胶囊其余部分（封面、两行字、玻璃）
        // 由同实例持有，形变期间一次都不重建。
        ValueListenableBuilder<double>(
          valueListenable: compact,
          child: AppleMusicSkipButton(
            key: const ValueKey<String>('mini-next'),
            forward: true,
            targetSize: MeiloSkin.miniHit,
            iconSize: MeiloSkin.miniNextIcon,
            enabled: canSkipNext,
            color: fg,
            semanticLabel: music ? '下一首' : '下一集',
            onPressed: onNext,
          ),
          builder: (context, progress, child) {
            final show = miniNextVisibility(progress);
            if (show <= 0.001) return const SizedBox.shrink();
            return SizedBox(
              width: miniNextWidth(progress),
              // 命中区是 40dp 的方块（不是 44）—— 跟播放键同一个规格，
              // 高度写成 44 会让这颗键顶满整条，压到胶囊边缘上。
              height: MeiloSkin.miniHit,
              // 原版 clip = true：宽度收窄时图标从右侧被裁掉，
              // 视觉上跟着胶囊一起缩进去，而不是被挤变形。
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: MeiloSkin.miniHit,
                  maxWidth: MeiloSkin.miniHit,
                  child: Opacity(
                    opacity: show,
                    child: Transform.scale(
                      scale: miniNextScale(progress),
                      child: child,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 8),
      ],
    );
    final sp = sheetProgress;
    final strip = _MiniStrip(
      key: const ValueKey<String>('mini-strip'),
      dark: isDark,
      settings: settings,
      compact: compact,
      height: height,
      onTap: onOpen,
      onVerticalDragStart: onVerticalDragStart,
      onVerticalDragUpdate: onVerticalDragUpdate,
      onVerticalDragEnd: onVerticalDragEnd,
      onVerticalDragCancel: onVerticalDragCancel,
      child: Stack(
        children: [
          Positioned.fill(
            child: sp == null
                ? innerRow
                : ValueListenableBuilder<double>(
                    valueListenable: sp,
                    child: innerRow,
                    builder: (context, p, child) {
                      // 恒定的 Opacity 包装：0/1 两端 RenderOpacity 短路零
                      // saveLayer，中途也不需要切换 widget 类型 / 卸载 innerRow。
                      return Opacity(
                        opacity: p <= 0.001
                            ? 1.0
                            : playerMiniContentAlpha(p).clamp(0.0, 1.0),
                        child: child,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
    if (sp == null) return strip;
    // 玻璃壳外绝不能套半透明 Opacity（0 < alpha < 1）：那会压出离屏
    // OpacityLayer（saveLayer），BackdropFilter/GlassContainer 采不到背景，
    // 液态玻璃会在收起最后几帧消失。用一个恒定的 Opacity 包装，p >= 0.16
    // 时 alpha 归零（RenderOpacity 在 0.0 短路，零 saveLayer、零绘制，但保留
    // 布局供 artworkKey 测量），其余时候保持满不透明；无论哪一档都不切换
    // widget 类型，_MiniStrip / GestureDetector 不会在拖拽中途被卸载掉。
    return ValueListenableBuilder<double>(
      valueListenable: sp,
      child: strip,
      builder: (context, p, child) {
        final alpha = playerMiniShellAlpha(p);
        return Opacity(
          opacity: alpha <= 0.001 ? 0.0 : 1.0,
          child: child,
        );
      },
    );
  }
}

/// 迷你播放条的整条玻璃：封面 + 两行字 + 两颗键都长在同一条胶囊里。
///
/// 为什么是一整条而不是拆两块：播放条是一个控件，玻璃也只该有一层、一个
/// 圆角轮廓。拆开之后中间那道缝会把它读成「两块互不相干的部件」，背后的
/// 内容也断在缝里。配方与底栏同源（navGlass + navFills + NavInnerShadow），
/// 只是高度换成 44dp 的迷你尺寸。
class _MiniStrip extends StatefulWidget {
  final bool dark;
  final LiquidGlassSettings settings;
  final Widget child;
  final VoidCallback? onTap;
  final GestureDragStartCallback? onVerticalDragStart;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final VoidCallback? onVerticalDragCancel;

  /// 底栏紧凑度（0 普通 / 1 紧凑）。只用来决定玻璃档位：形变途中这条胶囊
  /// 的宽度每帧都在变，premium 的「抓纹理再采样」每帧要重抓一次背景
  /// （实测 40ms+），所以途中降成 standard，落回两端再回 premium。
  final ValueListenable<double> compact;

  /// 胶囊的**名义**高度：默认 44（单独出现的迷你条）。放进底栏时传
  /// `dockMiniHeight`（50）—— 展开态就是 50；合并态外壳会把约束给到 60
  /// （与底栏同高），这时以父级约束为准，见 [build] 里的 LayoutBuilder。
  final double height;

  const _MiniStrip({
    super.key,
    required this.dark,
    required this.settings,
    required this.child,
    this.onTap,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
    this.compact = const AlwaysStoppedAnimation<double>(0),
    this.height = MeiloSkin.miniHeight,
  });

  @override
  State<_MiniStrip> createState() => _MiniStripState();
}

class _MiniStripState extends State<_MiniStrip> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed == v || !mounted) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    // 材质只有一种（液态玻璃），折射 / 透明度由 [MeiloDock] 或本文件的
    // [MiniPlayerCapsule] 现算后从 [widget.settings] 传进来 —— 这里不再订阅
    // SkinScope，也不再有磨砂 / 纯色分支。
    // 高度以**父级紧约束**为准，`height` 只在没有约束时（单测、预览）当名义值。
    //
    // Shell 的两种形态现在都给 50（播放条与合并后的导航栏同高，2026-11-23 YG），
    // 所以这一层眼下是恒等的；留着是因为它只重新排版、胶囊子树（封面 / 两行字）
    // 仍是同一个 widget 实例，将来外壳改高度不必再动这里，也不会被写死值挡住。
    return LayoutBuilder(
      builder: (context, constraints) {
        // 只认**紧约束**（Positioned(top/height) / SizedBox(height:) 给的）：
        // 松约束（例如被丢进 Scaffold.body 裸放）拿到的是一整屏高度，照抄会把
        // 胶囊拉成一条通栏玻璃。
        final bool pinned =
            constraints.maxHeight.isFinite &&
            constraints.maxHeight > 0 &&
            constraints.minHeight == constraints.maxHeight;
        final double h = pinned ? constraints.maxHeight : widget.height;
        final radius = BorderRadius.circular(h / 2);
        final body = AnimatedScale(
          scale: _pressed ? 0.972 : 1.0,
          duration: Motion.of(context, Motion.press),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            height: h,
            // 与底栏同一块壳（navGlassShell）：同一层投影、同一档容器色、
            // 同一条边缘高光。m21498 用户把两条摆在一起比过 —— 早先这里的容器色
            // 单开了一档低 α、还多铺了一层 σ12 兜底模糊，看着就是另一种材质。
            //
            // 不能在壳外面再包 ClipRRect：那会把 kNavGlassLight / kNavGlassDark
            // 自带的外投影裁掉。圆角只裁壳的**内容**，投影像 MeiloDock /
            // IosFloatingSearchDock 那样完整露出来。
            child: ValueListenableBuilder<double>(
              valueListenable: widget.compact,
              builder: (context, value, shellChild) => navGlassShell(
                dark: widget.dark,
                settings: widget.settings,
                radius: radius,
                height: h,
                // 形变途中只降档（premium → standard 的轻量玻璃），**不再换平涂面**：
                // 平涂那一层是一块 srcOver 渐变，和真玻璃互换时会在起/落那一帧
                // 闪一下白（用户 2026-11-17 比对参考机时点出来的）。standard 仍是
                // 玻璃（Impeller 下是不抓纹理的 fragment shader），过渡里看不出接缝。
                quality: navGlassQuality(value),
                flat: false,
                // 按下时与 MeiloDock / IosGlassPillButton 同款 navGlassPress
                // 光学增厚提亮。
                press: _pressed ? 1.0 : 0.0,
                child: ClipRRect(
                  borderRadius: radius,
                  child: shellChild!,
                ),
              ),
              child: widget.child,
            ),
          ),
        );
        final tap = widget.onTap;
        final drag = widget.onVerticalDragUpdate;
        if (tap == null && drag == null) return body;
        return GestureDetector(
          dragStartBehavior: DragStartBehavior.down,
          onTapDown: tap == null ? null : (_) => _setPressed(true),
          onTapUp: tap == null ? null : (_) => _setPressed(false),
          onTapCancel: tap == null ? null : () => _setPressed(false),
          onTap: tap,
          onVerticalDragStart: drag == null
              ? null
              : (d) {
                  _setPressed(false);
                  widget.onVerticalDragStart?.call(d);
                },
          onVerticalDragUpdate: drag,
          onVerticalDragEnd: drag == null ? null : widget.onVerticalDragEnd,
          onVerticalDragCancel: drag == null
              ? null
              : widget.onVerticalDragCancel,
          behavior: HitTestBehavior.opaque,
          child: body,
        );
      },
    );
  }
}

/// 迷你条内部的横滑切歌层。
///
/// 只包住「封面 + 两行字」：位移、阻尼、触发阈值、滑出/回弹全在这里，玻璃
/// 壳体与右侧播放 / 下一首键是兄弟节点，一动不动。状态留在这一层而不是
/// [MiniPlayerCapsule]，是为了不破坏父级 `AnimatedBuilder.child` 的缓存 ——
/// 跟手时每帧重建的只有这一小块。
class _MiniSwipeContent extends StatefulWidget {
  const _MiniSwipeContent({
    super.key,
    required this.child,
    required this.canSkipNext,
    required this.onNext,
    this.onPrev,
    this.sheetProgress,
  });

  final Widget child;

  /// 向左是否能切下一首。不能时左滑也只做边界阻尼，不给出错误的「切歌」手感。
  final bool canSkipNext;
  final VoidCallback onNext;
  final VoidCallback? onPrev;

  /// 播放页展开进度：> 0.01 时把手势让给全屏页，避免一次拖动被两边抢。
  final ValueListenable<double>? sheetProgress;

  @override
  State<_MiniSwipeContent> createState() => _MiniSwipeContentState();
}

enum _SwipeAnim { idle, spring, fly }

class _MiniSwipeContentState extends State<_MiniSwipeContent>
    with SingleTickerProviderStateMixin {
  /// Apple Music 手感：走够 48dp，或甩得够快（≥ 350px/s 且方向与位移一致）。
  static const double _kDistance = 48;
  static const double _kVelocity = 350;

  /// 触发出场：滑出 → 从反侧弹回，总长约 240ms。
  static const Duration _kFlyDuration = Duration(milliseconds: 240);

  late final AnimationController _settle;

  _SwipeAnim _anim = _SwipeAnim.idle;

  /// 当前画出来的位移（负 = 内容向左走）。
  double _offset = 0;

  /// 手指累计位移：阈值只看它，不受阻尼影响。
  double _rawDx = 0;
  double _flyFrom = 0;
  double _flyExit = 0;
  double _flyEntry = 0;

  /// 震动每次手势最多一次：跨阈值那一下给过就不再重复。
  bool _hapticSent = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController.unbounded(vsync: this)
      ..addListener(_onTick)
      ..addStatusListener(_onStatus);
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  /// 播放页正在展开时把横滑让出去（与上拉展开交接，别两个手势同时改内容）。
  bool get _sheetOpen {
    final sp = widget.sheetProgress;
    return sp != null && sp.value > 0.01;
  }

  bool get _reduceMotion => Motion.reduced(context);

  /// 这一方向是否允许触发切歌。`onPrev == null` 时右滑永远不触发。
  bool _allowed(bool toNext) =>
      toNext ? widget.canSkipNext : widget.onPrev != null;

  /// 是否已经跨过触发阈值。速度只有在与位移同向时才算数。
  bool _shouldTrigger(double dx, double velocity) {
    if (dx == 0) return false;
    final bool toNext = dx < 0;
    if (!_allowed(toNext)) return false;
    if (dx.abs() >= _kDistance) return true;
    return velocity.abs() >= _kVelocity && velocity.sign == dx.sign;
  }

  /// 跟手位移：允许的方向 1:1 跟到阈值，越过后阻尼变沉（仍会走）；
  /// 不允许的方向只给一条几 dp 的橡皮筋，暗示「这边到头了」。
  double _translation(double dx) {
    final bool toNext = dx < 0;
    final double abs = dx.abs();
    if (_allowed(toNext)) {
      final travel = abs <= _kDistance
          ? abs
          : _kDistance + (abs - _kDistance) * 0.38;
      return toNext ? -travel : travel;
    }
    return (toNext ? -1 : 1) * 9 * (1 - math.exp(-abs / 56));
  }

  void _onDragStart(DragStartDetails details) {
    if (_sheetOpen) return;
    _settle.stop();
    _anim = _SwipeAnim.idle;
    _settle.value = 0;
    setState(() {
      _rawDx = 0;
      _offset = 0;
      _dragging = true;
      _hapticSent = false;
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging || _sheetOpen) return;
    _rawDx += details.delta.dx;
    // 拖动途中只按位移判阈（速度只在松手时才有）；越过 48dp 的瞬间给一次震动。
    if (!_hapticSent && _shouldTrigger(_rawDx, 0)) {
      _hapticSent = true;
      HapticFeedback.selectionClick();
    }
    setState(() => _offset = _translation(_rawDx));
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    if (_sheetOpen) {
      _springBack();
      return;
    }
    final double velocity = details.velocity.pixelsPerSecond.dx;
    if (!_shouldTrigger(_rawDx, velocity)) {
      _springBack(velocity: velocity);
      return;
    }
    if (!_hapticSent) {
      _hapticSent = true;
      HapticFeedback.selectionClick();
    }
    final bool toNext = _rawDx < 0;
    if (toNext) {
      widget.onNext();
    } else {
      widget.onPrev?.call();
    }
    _flyOut(toNext);
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _springBack();
  }

  /// 未过阈值：承接松手速度，通过真实物理弹簧自然弹回 0。
  void _springBack({double velocity = 0}) {
    if (_reduceMotion) {
      _settle.stop();
      setState(() {
        _anim = _SwipeAnim.idle;
        _offset = 0;
      });
      return;
    }
    _anim = _SwipeAnim.spring;
    final spring = Motion.spring(response: 0.28, dampingRatio: 0.72);
    _settle.animateWith(
      SpringSimulation(
        spring,
        _offset,
        0.0,
        velocity.clamp(-1200.0, 1200.0),
        tolerance: const Tolerance(distance: 0.1, velocity: 1.0),
        snapToEnd: true,
      ),
    );
  }

  /// 已切歌：内容从拖动方向滑出，再从反侧短暂入场、弹回居中。
  void _flyOut(bool toNext) {
    if (_reduceMotion) {
      _settle.stop();
      setState(() {
        _anim = _SwipeAnim.idle;
        _offset = 0;
      });
      return;
    }
    final double width = context.size?.width ?? 240;
    final double sign = toNext ? -1 : 1;
    _flyFrom = _offset;
    _flyExit = sign * (width + 24);
    // 反侧入场只露一小截（0.32 × 内容区宽），再落回居中。
    _flyEntry = -sign * width * 0.32;
    _anim = _SwipeAnim.fly;
    _settle.value = 0;
    _settle.animateTo(1, duration: _kFlyDuration);
  }

  void _onTick() {
    final double t = _settle.value;
    switch (_anim) {
      case _SwipeAnim.idle:
        break;
      case _SwipeAnim.spring:
        setState(() => _offset = t);
        break;
      case _SwipeAnim.fly:
        final double u = t.clamp(0.0, 1.0);
        final double next;
        if (u < 0.46) {
          final double k = Curves.easeIn.transform(u / 0.46);
          next = _flyFrom + (_flyExit - _flyFrom) * k;
        } else {
          final double k = Curves.easeOutCubic.transform((u - 0.46) / 0.54);
          next = _flyEntry * (1 - k);
        }
        setState(() => _offset = next);
        break;
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _anim == _SwipeAnim.idle) {
      return;
    }
    setState(() {
      _anim = _SwipeAnim.idle;
      _offset = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 命中区由外层 Align 撑满胶囊高度；Transform 只动画面，不动手势矩形。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: Transform.translate(
        offset: Offset(_offset, 0),
        child: widget.child,
      ),
    );
  }
}

/// 全局可滚动视图底部留白（内容避让）—— 运行时实测，天然适配所有分辨率。
///
/// 规则：`留白 = 实测的底部玻璃簇高度 + 14dp 呼吸缝`。玻璃簇 = Dock 药丸
/// （`verticalPadding + barHeight`）+ 迷你播放条（在场时）+ 机型底部安全区；
/// 高度由 `Shell` 里的 `MeasureSize` 实测，经 `AppState.bottomClusterHeight`
/// 传给三页，所以换分辨率 / 换安全区 / 有无播放条都会自动跟上，
/// 不再靠手写常量（手写的在别人机型上必然差一截）。
///
/// 只量到首帧之前时用解析回退值，常量与 `main.dart` 的 dock 参数一一对应。
///
/// 与上一版的差别：上一版只留 44dp，是故意让**最后一行**落进悬浮栏的覆盖带
/// （为了让玻璃背后永远有内容可折射）。代价就是用户报的「滑到底还是被遮挡」。
/// 现在改为「**滚动途中**内容照旧从玻璃下面穿过（玻璃该有的折射不丢），
/// 但列表**末尾**能完整停在玻璃上方」——即留白 = 栏体高度 + 缝，不是固定小值。
double calculateBottomInset(
  BuildContext context, {
  required bool hasActiveTrack,
  double measured = 0,
}) {
  const gap = 14.0; // 最后一行与玻璃之间的呼吸缝
  // measured 来自 Shell 对「迷你条 + Dock + 安全区」整簇的实测，已经包含迷你条，
  // 不能再叠加 miniExtra，否则底部留白会多出一个迷你条的高度。
  if (measured > 0) return measured + gap;
  // 回退：与 main.dart `_buildBottomDock` 的参数一一对应（首帧还没有实测值时，
  // 才按常量把迷你条算进去）。
  final safeBottom = MediaQuery.paddingOf(context).bottom;
  const dockHeight = _kDockVerticalPadding + _kDockBarHeight;
  final mini = hasActiveTrack ? _kMiniPlayerHeight + _kMiniPlayerSpacing : 0.0;
  return safeBottom + dockHeight + mini + gap;
}

// 以下常量只用于「还没实测到」的首帧回退，正常路径走
// AppState.bottomClusterHeight（实测）。
const double _kDockBarHeight = 64; // main.dart: barHeight
const double _kDockVerticalPadding = 12; // main.dart: verticalPadding
const double _kMiniPlayerHeight = 50; // main.dart: MeiloSkin.dockMiniHeight
const double _kMiniPlayerSpacing = 0; // main.dart: bottomAccessorySpacing

/// 量出子树的真实尺寸（逻辑像素），尺寸变化后回调一次。
///
/// 底部玻璃簇的高度随「有没有迷你播放条」变化，写死常量在不同分辨率 /
/// 安全区 / 语言下都会偏，所以运行时实测。
class MeasureSize extends SingleChildRenderObjectWidget {
  const MeasureSize({
    super.key,
    required Widget super.child,
    required this.onChange,
  });

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureSizeRenderObject(onChange);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _MeasureSizeRenderObject).onChange = onChange;
  }
}

class _MeasureSizeRenderObject extends RenderProxyBox {
  _MeasureSizeRenderObject(this.onChange);

  ValueChanged<Size> onChange;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final s = size;
    if (_last == s) return;
    _last = s;
    // 布局阶段不能改上层状态，挪到帧末回调
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(s));
  }
}

// ---------------------------------------------------------------------------
// 平面列表件（iPhone 列表样式的落地：发丝线 / 均衡器 / 平面行 / 左滑操作）
// ---------------------------------------------------------------------------

/// 列表发丝分隔线（对齐 iOS 的 inset hairline）。
///
/// 平面列表没有逐行卡片，靠这条 0.5dp 细线分隔；线从**文字左缘**起缩进
/// （有 44dp 封面时 72，纯序号行 52），右侧缩进 16。列表最后一行不画。
class ListHairline extends StatelessWidget {
  const ListHairline({
    super.key,
    this.startIndent = 72,
    this.endIndent = 16,
    this.dark,
  });

  final double startIndent;
  final double endIndent;

  /// 显式指定底衬明暗（抽屉弹在暗场播放页上时不能跟主题走）。
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? (Theme.of(context).brightness == Brightness.dark);
    return Container(
      height: 0.5,
      margin: EdgeInsets.only(left: startIndent, right: endIndent),
      color: isDark
          ? Colors.white.withValues(alpha: 0.12)
          : Colors.black.withValues(alpha: 0.08),
    );
  }
}

/// 一行音乐曲目是否就是当前正在播放的那一首。
///
/// 全站音乐列表共用这一处判定：没有开播（`bookId` 为空）时一律不算正在播放；
/// 传入 [bookId] 时按本地书 id 精确匹配；传入 [song] 时按 [musicBook] 换算出的
/// 本地书 id 匹配，并额外兜底比较双方非空的 `rid`（换源/老数据场景下 id 可能与
/// 当前集标识不完全同源）。只决定「是不是当前曲」，播放/暂停由 `state.playing`
/// 单独传给 `EqualizerBars.active`。
bool isActiveMusicTrack(
  AppState state, {
  String? bookId,
  MusicSong? song,
  int? epIndex,
}) {
  if (state.bookId.isEmpty) return false;
  if (bookId != null && bookId.isNotEmpty) {
    if (state.bookId != bookId) return false;
    // 多回目书籍 / 多 P 视频：同一 bookId 下只有真正正在播的那一集算活跃。
    // epIndex 为 null 时保持原有行为（所有调用点 100% 向后兼容）。
    if (epIndex != null) return state.epIndex == epIndex;
    return true;
  }
  if (song != null) {
    final currentRid = state.episode(state.bookId, state.epIndex)?.rid ?? '';
    final songRid = song.rid;
    if (currentRid.isNotEmpty && songRid.isNotEmpty) {
      return currentRid == songRid || currentRid == song.playRid;
    }
    return state.bookId == musicBook(song).id;
  }
  return false;
}

/// 给当前播放曲目的封面叠一层暗罩与居中的动态波形条。
///
/// 非活跃曲目直接返回原 [child]，不多建任何图层；只在当前曲上才用 [ClipRRect]
/// 把封面与波形一起裁成同样的圆角，保证列表里其它行的布局与观感零变化。
class PlayingCoverOverlay extends StatelessWidget {
  const PlayingCoverOverlay({
    super.key,
    required this.child,
    required this.isActive,
    required this.playing,
    this.borderRadius = 8,
    this.barWidth = 16,
    this.barHeight = 14,
  });

  final Widget child;
  final bool isActive;
  final bool playing;
  final double borderRadius;
  final double barWidth;
  final double barHeight;

  @override
  Widget build(BuildContext context) {
    if (!isActive) return child;
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        alignment: Alignment.center,
        children: [
          child,
          Positioned.fill(
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
          ),
          EqualizerBars(
            key: const ValueKey<String>('active-equalizer-bars'),
            width: barWidth,
            height: barHeight,
            color: Colors.white,
            active: playing,
          ),
        ],
      ),
    );
  }
}

/// 「正在播放」的三根跳动均衡器竖条。
///
/// Apple 的列表把当前播放行的封面/序号位换成这个（用强调色）。这里用品牌粉，
/// 与其余行的灰序号区分；三根相位各自错开，看起来是「在跳」而不是整体闪烁。
/// 分组小标题（iPhone 设置页的分组标题：小号灰字，跟在上一组之后）
class ListSectionHeader extends StatelessWidget {
  const ListSectionHeader(
    this.label, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(16, 24, 16, 8),
  });

  final String label;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 分组标题跟随皮肤的全站字距，不再自己写死 0.2 —— 设置页的字距滑杆
    // 一动，这一行也得跟着动，否则「分组标题」和它下面的行标题会脱节。
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    return Padding(
      padding: padding,
      child: Text(
        label,
        // 14 → 15（bodyMedium），行高 1.2 换成绝对行高 18（15 × 1.2）；
        // 墨色走皮肤次级色：iOS 的分组标题就是 secondaryLabel，
        // 深浅两侧不再各调一个 α。
        style: MeiloType.style(
          size: MeiloSkin.body,
          lineHeight: 18,
          weight: FontWeight.w600,
          tracking: tracking,
          color: MeiloSkin.sub(isDark),
        ),
      ),
    );
  }
}

class EqualizerBars extends StatefulWidget {
  const EqualizerBars({
    super.key,
    this.width = 18,
    this.height = 16,
    this.color,
    this.active = true,
  });

  final double width;
  final double height;

  /// 波形颜色；null 走皮肤强调色（不再写死一支暖玫红）。
  final Color? color;
  final bool active;

  @override
  State<EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<EqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 880),
  );

  static const List<double> _phase = <double>[0.0, 0.34, 0.67];

  /// 系统「减弱动态效果」：不再跑无限循环，改成一帧静止波形。
  bool get _reduced => MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  void _sync() {
    if (widget.active && !_reduced) {
      if (!_c.isAnimating) _c.repeat();
    } else if (_c.isAnimating) {
      _c.stop();
      // 停在 0.25 而不是 0：三根柱相位不同，冻结后仍是一组有高低差的
      // 波形，语义还是「正在播」；归零会变成三根一样矮的柱子，看着像暂停。
      _c.value = widget.active ? 0.25 : 0.0;
    }
  }

  /// [didChangeDependencies] 在首次 build 前一定会跑一次，且那时才允许读
  /// MediaQuery —— 所以这里不再自己写 initState（在 initState 里读继承
  /// 上下文会直接触发框架断言）。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant EqualizerBars old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final barW = (widget.width - 6) / 3;
    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List<Widget>.generate(3, (i) {
                final t = (_c.value + _phase[i]) % 1.0;
                final wave = 0.5 - 0.5 * math.cos(t * 2 * math.pi);
                return Container(
                  width: barW,
                  height: widget.height * (0.32 + 0.68 * wave),
                  decoration: BoxDecoration(
                    color: widget.color ?? iosAccent(context),
                    borderRadius: BorderRadius.circular(barW / 2),
                  ),
                );
              }),
            );
          },
        ),
      ),
    );
  }
}

/// 深色模式次级文字的白不透明度，与极光最亮那档 [kAuroraPeakDark] 是一对。
///
/// 次级文字是 13px 小字，压在最亮的光球上必须 ≥4.5:1（WCAG AA）。实测：
/// 球 0.54 + 白 60% 只有 3.12:1；把球压到 0.46、白提到 75% 是 4.73:1 ——
/// 两个数必须一起改，只动一个会把字重新压回不合格区间。
/// `test/contrast_test.dart` 用同一套合成公式复算，改了常量没同步会红。
const double kAuroraPeakDark = 0.46;
const double kMutedOnDark = 0.75;

/// 浅色模式次级文字：**直接用皮肤语义色**（[MeiloSkin.sub]），不再本地写死
/// 一支 `#5F656E`。全站二级文字的透明度只在 MeiloSkin 一处标定，改主题 /
/// 改深浅档时不会留下一个不跟队的孤立灰。
final Color kMutedInkLight = MeiloSkin.sub(false);

/// 次级文字的取色（全站唯一入口，便于对比度按主题分别标定）。
Color mutedTextColor(bool isDark) =>
    isDark ? Colors.white.withValues(alpha: kMutedOnDark) : kMutedInkLight;

/// iPhone 风格的平面列表行：无卡片背景、自身不是玻璃面。
///
/// 结构固定为 [leading 槽位] → [主标题 17 + 副标题 13 次级灰] → [尾部控件]，
/// 行高 56，行间一条缩进到文字左缘的发丝线（末行把 [showDivider] 传 false）。
class FlatListRow extends StatelessWidget {
  const FlatListRow({
    super.key,
    this.leading,
    this.leadingWidth = 44,
    required this.title,
    this.subtitle,
    this.child,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.height = 56,
    this.titleSize = 17,
    this.subtitleSize = 13,
    this.titleWeight = FontWeight.w600,
    this.titleColor,
    this.subtitleColor,
    this.showDivider = true,
    this.dividerStartIndent,
    this.horizontalPadding = 16,
    this.verticalPadding = 8,
  });

  final Widget? leading;
  final double leadingWidth;
  final String title;
  final String? subtitle;

  /// 副标题下方的附属内容（进度条、徽标等）。仍然在文字列内，
  /// 不引入任何卡片底 —— 行依旧是一条平面。
  final Widget? child;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double height;
  final double titleSize;
  final double subtitleSize;
  final FontWeight titleWeight;
  final Color? titleColor;
  final Color? subtitleColor;
  final bool showDivider;
  final double? dividerStartIndent;
  final double horizontalPadding;
  final double verticalPadding;

  /// 读屏用的一整句：标题 + 副标题。
  String get _semanticLabel {
    final sub = subtitle?.trim() ?? '';
    return sub.isEmpty ? title : '$title，$sub';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mainColor = titleColor ?? MeiloSkin.text(isDark);
    final subColor = subtitleColor ?? mutedTextColor(isDark);

    // 整行是一个语义组：标题/副标题是主体，尾部控件（播放、更多）仍能独立聚焦。
    final row = Semantics(
      container: true,
      explicitChildNodes: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: verticalPadding,
          ),
          child: Row(
            children: [
              if (leading != null)
                SizedBox(
                  width: leadingWidth,
                  child: Align(alignment: Alignment.centerLeft, child: leading),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 行级语义合并：标题与副标题合成一个节点读成一句，而不是
                    // 读屏先念标题、再单独念副标题。可点时这里就是那个按钮，
                    // 双击即激活整行；[trailing] 仍是自己的节点，不被吞掉。
                    Semantics(
                      container: true,
                      excludeSemantics: true,
                      button: onTap != null || onLongPress != null,
                      label: _semanticLabel,
                      hint: onLongPress == null ? null : '长按查看更多操作',
                      onTap: onTap,
                      onLongPress: onLongPress,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: titleSize,
                              fontWeight: titleWeight,
                              color: mainColor,
                              height: 1.15,
                            ),
                          ),
                          if (subtitle != null && subtitle!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: subtitleSize,
                                color: subColor,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // 进度条/徽标这类附属内容有自我更新的语义（value），
                    // 不并进上面那句，否则读屏拿不到「已听 62%」。
                    if (child != null) ...[const SizedBox(height: 6), child!],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
        ),
      ),
    );

    // 按下即高亮（Apple 列表行的行为）：整行铺一层极淡的对比色，
    // 松手立刻退回。此前这里是裸 GestureDetector，点下去屏幕毫无变化。
    final content = (onTap == null && onLongPress == null)
        ? row
        : Pressable(
            onTap: onTap,
            onLongPress: onLongPress,
            builder: (context, pressed) => ColoredBox(
              color: pressed ? pressHighlight(context) : Colors.transparent,
              child: row,
            ),
          );

    if (!showDivider) return content;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        content,
        ListHairline(
          startIndent:
              dividerStartIndent ??
              (horizontalPadding + (leading != null ? leadingWidth + 12 : 0)),
        ),
      ],
    );
  }
}

/// 左滑操作（Apple Music 的行内 swipe actions）。
class SwipeAction {
  const SwipeAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

/// 左滑露出操作条：手势直接推拉，松手按速度/位移吸附到展开或收起。
///
/// 本 App 页面背景是半透明极光层、行内容没有自己的底色，所以拖动时给行内容
/// 临时垫一层与页面底色同色的不透明底，否则动作条会从文字缝隙里透出来；
/// 静止态不垫，观感不受影响。
class SwipeActionRow extends StatefulWidget {
  const SwipeActionRow({
    super.key,
    required this.child,
    required this.actions,
    this.actionWidth = 84,
  });

  final Widget child;
  final List<SwipeAction> actions;
  final double actionWidth;

  @override
  State<SwipeActionRow> createState() => _SwipeActionRowState();
}

class _SwipeActionRowState extends State<SwipeActionRow> {
  double _dx = 0;

  double get _maxReveal => widget.actions.length * widget.actionWidth;

  void _close() => setState(() => _dx = 0);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = MeiloSkin.card(isDark);
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;

    return GestureDetector(
      onHorizontalDragUpdate: (d) {
        final next = (_dx + d.delta.dx).clamp(-_maxReveal, 0.0);
        if (next != _dx) setState(() => _dx = next);
      },
      onHorizontalDragEnd: (d) {
        final v = d.velocity.pixelsPerSecond.dx;
        if (v < -260) {
          setState(() => _dx = -_maxReveal);
        } else if (v > 260) {
          _close();
        } else {
          setState(() => _dx = _dx < -_maxReveal * 0.4 ? -_maxReveal : 0.0);
        }
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: widget.actions
                    .map(
                      (a) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _close();
                          a.onTap();
                        },
                        child: Container(
                          width: widget.actionWidth,
                          color: a.color,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(a.icon, size: 20, color: Colors.white),
                              const SizedBox(height: 3),
                              Text(
                                a.label,
                                // 12 → 13（footnote）。动作条底色是固定的功能性
                                // 色块，字一律纯白，不跟皮肤墨色走。
                                style: MeiloType.style(
                                  size: MeiloSkin.label,
                                  weight: FontWeight.w600,
                                  color: Colors.white,
                                  tracking: tracking,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(_dx, 0),
            child: _dx == 0
                ? widget.child
                : ColoredBox(color: base, child: widget.child),
          ),
        ],
      ),
    );
  }
}
