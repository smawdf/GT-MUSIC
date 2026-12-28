import 'dart:async' show Timer;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, HapticFeedback;

import '../active_lyric_controller.dart';
import '../core/am_layout.dart';
import '../core/anim_scope.dart';
import '../core/lyric_style.dart';
import '../core/motion.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../lyric_fallback.dart';
import '../lyric_script.dart';
import '../music_lyrics.dart';
import '../music_netease.dart';
import '../music_qq.dart';
import '../music_platform.dart';
import 'interlude_dots.dart';
import 'toast.dart';

// `cleanBiliTitle` 的老家搬到了 `active_lyric_controller.dart`（查询参数由
// 控制器统一构造），这里原样转出去：老调用方的
// `import 'lyrics_view.dart' show cleanBiliTitle;` 不必改。
export '../active_lyric_controller.dart' show cleanBiliTitle;

/// 逐字微浮的峰值位移（dp，负数=向上）。
///
/// **已废弃**：整行上下抽动会让每一句换行时「先沉一下再弹回来」，长句还会
/// 重新折行（Issue #2）。现在的层次完全交给行级 `AnimatedScale` + 透明度 +
/// 景深模糊，文字本身稳如磐石。常量留着只是因为老的分享卡/截图脚本还在引用。
@Deprecated('歌词不再做整行微浮，改用 AnimatedScale；见 Issue #2')
const double kLyricGlyphLiftPeak = -2.0;

/// 唱完之后柔和回落的常驻位移（dp）。**已废弃**，见 [kLyricGlyphLiftPeak]。
@Deprecated('歌词不再做整行微浮，改用 AnimatedScale；见 Issue #2')
const double kLyricGlyphLiftRest = -0.8;

/// 行高里为微浮预留的余量（dp）。**已废弃**：没有位移就不需要预留。
@Deprecated('歌词不再做整行微浮，改用 AnimatedScale；见 Issue #2')
const double kLyricGlyphLiftReserve = 3.0;

/// 当前行的「逐字扫光」标记 key（单测用来确认当前行真的走了逐字路径）。
///
/// 名字里带 `lift` 是历史包袱：它曾经挂在一层 `Transform.translate` 上做整行
/// 微浮。现在位移已经彻底删掉，key 只挂在一个零位移的 [KeyedSubtree] 上，
/// 既保住老单测的定位，又保证屏幕上没有任何上下抽动。
const Key kLyricGlyphLiftKey = ValueKey('lyric-glyph-lift');

/// 非当前行的缩放：层次靠 GPU 的 `AnimatedScale` 承载，不改字号、不改行高。
///
/// 为什么不是「当前行 28sp、其余 20sp」：字号一变，长句的折行位置跟着变、
/// 行高跟着变，`ListView` 每一项的高度全都要重排 —— 换一句就抖一下，这正是
/// Issue #2 里用户看到的「歌词跳动」。
const double kLyricInactiveScale = 0.94;

/// 换行时邻行「跟上」用的曲线：无过冲的临界阻尼近似。
///
/// 旧的 `Curves.easeOutBack` 会先冲过头再弹回来，配上 1.4~8.4dp 的起始错位，
/// 看起来就是「每次换行整片字往下沉一下」。`Cubic(0.22, 1.0, 0.36, 1.0)` 的
/// 两个控制点都贴着终值，全程单调、无回弹。
const Curve kLyricCascadeCurve = Cubic(0.22, 1.0, 0.36, 1.0);

/// 量化后的模糊 ImageFilter 缓存：sigma 按 0.25 步量化，同一档复用同一
/// [ImageFilter] 实例，避免每帧/每行重建 native filter 对象。
final Map<int, ImageFilter> _lyricBlurFilterCache = <int, ImageFilter>{};

/// 返回量化到 0.25 步的模糊滤镜（复用缓存实例）。
ImageFilter _cachedLyricBlur(double sigma) {
  final q = (sigma * 4).round();
  return _lyricBlurFilterCache.putIfAbsent(
    q,
    () => ImageFilter.blur(sigmaX: q / 4.0, sigmaY: q / 4.0),
  );
}

/// 点某一行寻址时，那一行圆角高光的透明度。
///
/// 从峰值按 easeOut 衰减到 0（`progress >= 1` 时恒为 0）；深色底上用 0.14
/// 的白，浅色底上用 0.08 的黑。[reduced] 为真时完全不画。
double lyricTapHighlightAlpha(
  double progress, {
  required bool dark,
  bool reduced = false,
}) {
  if (reduced || progress >= 1.0) return 0.0;
  final peak = dark ? 0.14 : 0.08;
  final t = Curves.easeOut.transform(progress.clamp(0.0, 1.0));
  return peak * (1.0 - t);
}

/// 换行时第 [distance] 行（相对当前行的有符号距离）延迟多少毫秒再跟上。
///
/// 苹果歌词区换行是「波」而不是硬切：当前行先亮，邻行按距离依次轻轻缩放
/// 跟随，最多 6 行（再远已经在视口外，白给动画）。reduced motion 时恒为 0，
/// 直接落到终态，pumpAndSettle 干净结束。
///
/// 注意：这里只影响**缩放/透明度的相位**，不影响任何行高与位置 —— 所以
/// 「延迟」不会让文字挪位（Issue #2 的跳动就是从「延迟 + 垂直位移」来的）。
int lyricCascadeDelayMs(int distance, {bool reduced = false}) {
  if (reduced) return 0;
  return distance.abs().clamp(0, 6) * 35;
}

/// 把当前字的唱亮进度夹到 0..1，作为横向 ShaderMask 渐变的活动边缘。
///
/// 0 = 整字都还是暗墨，1 = 整字都亮满；中间值驱动左→右的柔和羽化扫过。
double lyricWordSweepStop(double lit) => lit.clamp(0.0, 1.0);

/// 当前这一行该用多少模糊（渲染像素）。
///
/// 正常跟唱时按 [AmLayout.lyricBlurPx] 的双向景深；用户正在手动浏览歌词时
/// 整页立即对焦（0），让手指翻到的几句真的读得清。恢复跟随后再把目标值交回
/// 景深表，由行内的 `TweenAnimationBuilder` 平滑落回去，不会「啪」地糊一片。
@visibleForTesting
double effectiveLyricBlurPx(
  int offset, {
  required bool narrow,
  required bool browsing,
}) {
  if (browsing) return 0.0;
  return AmLayout.lyricBlurPx(offset, narrow: narrow);
}

/// 一个字在该亮度下该带什么样的辉光；不需要就返回 null（不白加一层 filter）。
///
/// 深色底：柔和的墨色外发光，α 随唱亮进度线性长到 0.35。
/// 浅色底：白晕在浅底上就是一块脏污，只给极轻的一道墨影，几乎看不出「发光」，
/// 但能让字有一点厚度。
List<Shadow>? lyricGlyphGlow(double lit, Color ink, {required bool dark}) {
  if (!lit.isFinite || lit <= 0.05) return null;
  final t = lit >= 1 ? 1.0 : lit;
  if (!dark) {
    return <Shadow>[
      Shadow(blurRadius: 3, color: ink.withValues(alpha: 0.06 * t)),
    ];
  }
  return <Shadow>[
    Shadow(blurRadius: 8, color: ink.withValues(alpha: 0.35 * t)),
  ];
}

/// [LyricsPane] 的静默定位句柄。
///
/// 用途：播放页从封面切回歌词时，列表可能已经因为「用户滚走 / 视口变化」
/// 停在别处；如果等第一帧再 `animateTo`，用户会看到一段从错误位置滑回来的
/// 动画。拿这个句柄在**切回之前**调 [snapToCurrent]：无动画、静默把当前行
/// 放回焦点位置，切回来时它已经在正确的地方。
class LyricsPaneHandle {
  _LyricsPaneState? _state;

  /// 立刻（无动画）把当前行居中到焦点位置。没有挂载时是空操作。
  void snapToCurrent() => _state?._silentCenterToCurrent();

  void _attach(_LyricsPaneState state) => _state = state;

  void _detach(_LyricsPaneState state) {
    if (identical(_state, state)) _state = null;
  }
}

/// 播放页那方块里的歌词视图（点封面切进来的那一格）。
///
/// 尺寸适配任意视口（360dp 的机器上是 308×308，全屏模式下铺满）：
/// **所有行统一 28sp / w600**（不再当前行大字、其余行小字：字号一变长句就
/// 重新折行、行高就变，换一句抖一下 —— Issue #2），层次交给行级
/// `AnimatedScale`（当前行 1.0、其余 0.94）+ 透明度 + 景深模糊；译文 18sp。
/// 随播放进度自动居中。
///
/// 取词逻辑：
/// - 传了 [controller] 时**完全消费它的快照**（同一份 Lrc、同一份繁简、
///   同一份偏移、同一个 activeIndex），自己不再联网；
/// - 否则维持老链路：网易云按 id 取词，其余走 [findLyrics] 兜底链。
class LyricsPane extends StatefulWidget {
  const LyricsPane({
    super.key,
    required this.rid,
    this.music = false,
    this.controlsVisible = true,
    required this.position,
    required this.tracking,
    required this.onTap,
    this.playing = false,
    this.speed = 1.0,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.duration,
    this.loader,
    this.chain,
    this.dark = true,
    this.lyricScale = 1.0,
    this.lyricAlign = LyricAlign.center,
    this.lyricFont = LyricFont.system,
    this.lyricGlowSpeed = 1.0,
    this.lyricOffsetMs = 0,
    this.showTranslation = true,
    this.showRomaji = false,
    this.onToggleTranslation,
    this.onToggleRomaji,
    this.topFade = 20,
    this.bottomFade = 100,
    this.controlsTop,
    this.onSeek,
    this.onLine,
    this.onActiveIndexChanged,
    this.onLinesLoaded,
    this.positionListenable,
    this.controller,
    this.simplified = true,
    this.visible = true,
    this.handle,
  });

  /// 全局共享的歌词控制器。传了它就不再自己取词，见类注释。
  final ActiveLyricController? controller;

  /// 实时播放进度源（如 `AppState.positionListenable`）。
  ///
  /// 宿主只在结构变化时重建本组件，[position] 会在 200ms 播放期间保持旧值；
  /// 传入实时源后，间奏呼吸点进度、前后台恢复重同步与无控制器模式均读真值，
  /// 既不倒退也无需整页重建。
  final ValueListenable<Duration>? positionListenable;

  /// 繁体歌词自动转简体（只在没有 [controller] 的老链路里生效；
  /// 有控制器时繁简由控制器的 `simplified` 决定）。
  final bool simplified;

  /// 这一格当前是否可见。
  ///
  /// 由 `false` 变 `true`（例如从封面切回歌词）时，会在下一帧**无动画**把
  /// 当前行静默放回焦点位置，避免用户看到一个从旧位置滑回来的动画。
  final bool visible;

  /// 静默定位句柄，见 [LyricsPaneHandle]。
  final LyricsPaneHandle? handle;

  /// 渐隐带末端在**本视口内**的位置（dp，从歌词视口顶算）—— 取**进度条轨道
  /// 顶**，不是控制区整块的上沿（上游 `AppleMusicPlayer.kt:564` 传的就是
  /// `progressTrackTopInRoot`）。
  ///
  /// 它同时决定两件事：当前行落在 [topFade] 与渐隐带起点之间的中点，以及
  /// ShaderMask 的渐隐带端点。两者都**固定**在这个锚点上，不随控件收起进度
  /// 移动 —— 控制区自动隐藏时歌词纹丝不动（YG：「底部回缩之后也不变」）。
  /// 锚点取块顶会把歌名块那 54dp 也算成控制区，正中那一句正好落进带子里被抹掉。
  final double? controlsTop;

  /// 顶部淡出高度（dp）。默认保留通用/听书的 20dp（对齐 LyricScreen.kt 默认值）；
  /// 音乐 NowPlaying 由外部显式传入 [AmLayout.lyricTopFade] (100dp)。
  final double topFade;

  /// 底部淡出高度（dp）。默认保留通用/听书的 100dp（对齐 LyricScreen.kt 默认值）；
  /// 音乐 NowPlaying 由外部显式传入 [AmLayout.lyricBottomFade] (0dp)。
  final double bottomFade;

  /// 当前回的 rid；只对音乐平台（wy:/qq:/kg:）取词。
  final String rid;

  /// 是不是音乐模式的歌词页。
  ///
  /// 只影响空态措辞：音乐页说「有声书没有配套歌词」是错的（用户点的是歌）。
  /// 以前靠 rid 前缀反推，但 rid 可能还没解析出来（冷启动恢复队列时 `_ep` 为
  /// null）—— 那时会被误判成有声书。模式是已知的，就别猜。
  final bool music;

  /// 底部控制区当前是否可见。
  ///
  /// 控制区自动隐藏后，歌词下半屏不该继续压在 0.2 的尾段渐隐里；传 false
  /// 时尾段抬到 0.85，只留一道极浅底缘。默认 true，既有调用方逐像素不变。
  final bool controlsVisible;

  /// 播放位置（**上报值**），用来对齐歌词时间轴。
  ///
  /// 它不是每帧的真实时间：just_audio 的 `positionStream` 是 200ms 一档的量化
  /// 快照（`clamp(duration/800, 16ms, 200ms)` —— 三分半以上的歌恒为 200ms），
  /// 一条上报到达界面时，真实进度已经又走了 0–200ms。照它翻行，行切换天生慢
  /// 半拍，而且每条上报都把上一帧的推测拽回去重来。所以这里只做「对齐」，
  /// 两次上报之间由展示时钟自己往前走。
  final Duration position;

  /// 播放器是否在走。
  ///
  /// true：展示时钟随 Ticker 前进，行切换落在真正的时刻上，不必等下一次上报。
  /// false：只跟上报表，暂停后歌词绝不自己往前爬。默认 false —— 听书页和测试
  /// 里的静态快照都保持「给什么时间就画什么时间」。
  final bool playing;

  /// 播放倍速。展示时钟按它缩放：2.0x 的歌，歌词也必须两倍速往前走。
  final double speed;

  /// 用户设的字间距（绝对值 sp）。
  final double tracking;

  /// 点某一行歌词就跳到那一行的行首时间。
  ///
  /// null 时整块歌词区不可点跳（听书页、纯展示场景），行为与以前完全一致：
  /// 轻点任何地方都走 [onTap]。
  ///
  /// 当前**正在唱的那一行**不跳 —— 跳回行首只会让这句从头再唱一遍，
  /// 所以它仍然走 [onTap]，「轻点歌词区＝收起/展开控件」这条老手势还在。
  final ValueChanged<Duration>? onSeek;

  /// 换到新的一句时回报它的**显示时间**（已含校正）；没唱到第一句时回报 null。
  ///
  /// 「一键对齐」拿它当锚点：用户在「歌词显示」表里点那一下，把这一句的显示时间
  /// 和点击时刻一减，就得到这一首该平移多少（见 `AppState.alignLyricToCursor`）。
  /// 每换一句才调一次，不是每帧 —— 它不该驱动任何重建。
  final ValueChanged<Duration?>? onLine;

  /// 当前活跃行号变化时回报给宿主（供歌词分享卡等预选当前句）。
  final ValueChanged<int>? onActiveIndexChanged;

  /// 歌词装载完成时回报**当前生效的整条歌词**（已套时间轴校正）与当前行下标。
  ///
  /// 播放页拿它打开「歌词分享卡」时直接用这份列表，不重复联网取词；空歌词
  /// （没取到 / 有声书）也回报一次空表，让宿主知道入口该禁用。
  /// 只在歌词表内容变化时回调，不随逐字扫光或播放位置每帧触发。
  final void Function(List<LyricLine> lines, int activeIndex)? onLinesLoaded;

  /// 轻点一下回到封面视图。
  final VoidCallback onTap;

  /// 歌名。兜底链要拿它去别人家查，空着就只能问网易云。
  final String title;

  /// 歌手。
  final String artist;

  /// 专辑（lrclib 精确查用得上，没有也能查）。
  final String album;

  /// 整首时长。同名异版全靠它筛，拿不到就只好放宽。
  final Duration? duration;

  /// 注入点：单测不联网。
  final Future<Lrc> Function(int id)? loader;

  /// 注入点：兜底链。null 走 [defaultLyricChain]。
  final List<LyricFetcher>? chain;

  /// 底色是深的还是浅的。听书播放页永远是深底，音乐模式的浅色主题要换墨色。
  final bool dark;

  /// 字号系数（设置里「歌词字号」四档：0.9 / 1.0 / 1.15 / 1.3）。
  final double lyricScale;

  /// 对齐：居中（默认，Apple Music 那种）或靠左。
  ///
  /// 只换 `TextAlign`，容器宽度不变 —— 靠左时整行从左缘起排，长句换行后左缘
  /// 齐平，扫读时眼睛不用每次重找起点；居中的排版气氛更好，两者是取舍。
  final LyricAlign lyricAlign;

  /// 字体：默认（SF Pro）/ 衬线 / 等宽。三档都按系统通用族名换，不打包字体。
  final LyricFont lyricFont;

  /// 当前行逐字高亮的倍速；1.0 是标准，只缩放这一行内部的时间轴。
  final double lyricGlowSpeed;

  /// 整条歌词时间轴的校正量（毫秒，正数=歌词延后）。
  ///
  /// 只在渲染层对 Lrc 做一次整体平移，取词缓存里仍是源站原样 —— 换歌回来
  /// 重新套用校正即可，不会把偏移一层层叠进缓存。
  final int lyricOffsetMs;

  /// 是否显示译文行。默认 true，保证既有行为零变化。
  final bool showTranslation;

  /// 是否显示发音 / 罗马音行。默认 false。
  final bool showRomaji;

  /// 点「译」胶囊时切换译文显示。
  final VoidCallback? onToggleTranslation;

  /// 点「音」胶囊时切换发音 / 罗马音显示。
  final VoidCallback? onToggleRomaji;

  /// 测试用：展示时钟总共跑了几帧。
  ///
  /// 「扫光走完就停帧」这条优化没有别的可观测面 —— 停没停只能数帧（见
  /// `test/lyric_clock_test.dart`）。线上没有任何地方读它。
  static int debugTickCount = 0;

  @override
  State<LyricsPane> createState() => _LyricsPaneState();
}

enum _Phase { idle, loading, ready, empty, failed }

/// 右下角的「译 / 音」轻量胶囊：半透明磨砂玻璃 + 0.5dp 高光发丝边。
///
/// 选中态用更高一档反色半透（深底白 / 浅底黑），未选只留最低限度底色 ——
/// 字始终压在玻璃上读，不再是一块抢眼的实色按钮。
class _LangPill extends StatelessWidget {
  const _LangPill({
    super.key,
    required this.label,
    required this.active,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final base = dark ? Colors.white : Colors.black;
    final fill = base.withValues(alpha: active ? 0.28 : 0.12);
    final ink = base.withValues(alpha: active ? 0.96 : 0.72);
    return Semantics(
      button: true,
      selected: active,
      child: GestureDetector(
        onTap: onTap,
        // 顺序：裁剪 → 模糊 → 填充 + 描边。
        //
        // 之前是「填充 + 描边」在外面、模糊在里面：BackdropFilter 把**自己的
        // 底色和发丝描边**也糊了一遍，圆角边缘那 0.5dp 的线就被磨成一圈毛边，
        // 浅色底上尤其脏。模糊只能作用于背后的内容，必须排在装饰之前。
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: BackdropFilter(
            filter: _cachedLyricBlur(14),
            child: AnimatedContainer(
              duration: MeiloSkin.fast,
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: base.withValues(alpha: 0.16),
                  width: 0.5,
                ),
              ),
              child: Text(
                label,
                style: MeiloType.footnote(0.7).copyWith(
                  color: ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 每行的景深模糊层。
///
/// 目标 sigma 变化时不直接改旧 Tween 的 end（隐式动画在重建波动里容易守着旧
/// 目标），而是用当前屏幕上的值当新 Tween 的起点，重新起一条 300ms 动画。
/// 这样手动浏览是「从景深平滑对焦到清晰」，恢复跟随是「从清晰平滑落回景深」。
class _LyricBlurLayer extends StatefulWidget {
  const _LyricBlurLayer({
    required this.sigma,
    required this.child,
  });

  final double sigma;
  final Widget child;

  @override
  State<_LyricBlurLayer> createState() => _LyricBlurLayerState();
}

class _LyricBlurLayerState extends State<_LyricBlurLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: AmLayout.lyricBlurTransition,
    value: 1.0,
  );
  late double _from = widget.sigma;
  late double _to = widget.sigma;

  double get _current {
    final t = Curves.easeOut.transform(_anim.value.clamp(0.0, 1.0));
    return _from + (_to - _from) * t;
  }

  @override
  void didUpdateWidget(covariant _LyricBlurLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.sigma - widget.sigma).abs() <= 0.0001) return;
    // 从「此刻真正画在屏幕上的模糊量」起步，不从旧目标起步 —— 中途反向
    // 拖拽时不会先跳回旧值再动画，且始终维持同一层 ImageFiltered 节点不卸载子树。
    _from = _current;
    _to = widget.sigma;
    final duration = Motion.of(context, AmLayout.lyricBlurTransition);
    if (duration == Duration.zero) {
      _anim.stop();
      _anim.value = 1.0;
    } else {
      _anim.duration = duration;
      _anim.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _anim,
        child: widget.child,
        builder: (context, child) {
          final value = _current;
          final active = value > 0.02;
          return ImageFiltered(
            enabled: active,
            imageFilter: _cachedLyricBlur(active ? value : 0.02),
            child: child,
          );
        },
      ),
    );
  }
}

/// 换行时的行级层次层：当前行 1.0、其余行 [kLyricInactiveScale]，按距离错峰。
///
/// 与旧实现的区别（Issue #2）：
/// * 不再把整行向下瞬移 `+1.4~8.4dp`、再用 `Curves.easeOutBack` 过冲回弹 ——
///   那正是「每次换行整片字往下一沉」的来源；
/// * 只动 `Transform.scale`（纯绘制、不参与布局），所以**行高、折行位置、
///   滚动目标全程不变**；`TweenAnimationBuilder` 会在目标值变化时从当前值
///   平滑过渡（不会先跳回起点）；
/// * 曲线换成无过冲的 [kLyricCascadeCurve]。
class _LyricsCascadeRow extends StatelessWidget {
  const _LyricsCascadeRow({
    required this.distance,
    required this.current,
    required this.reduced,
    required this.alignment,
    required this.child,
  });

  final int distance;
  final bool current;
  final bool reduced;

  /// 缩放锚点：跟随这一行的文本对齐方向（居中 / 靠左 / 靠右）。
  final Alignment alignment;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scale = current ? 1.0 : kLyricInactiveScale;
    if (reduced) return child;
    final delay = lyricCascadeDelayMs(distance, reduced: reduced);
    const follow = Duration(milliseconds: 260);
    final total = follow + Duration(milliseconds: delay);
    final hold = total.inMicroseconds == 0
        ? 0.0
        : delay / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      // begin == end：首帧直接落在目标上、不播一次「入场」。之后 end 变了，
      // TweenAnimationBuilder 会从**当前值**接着动（它内部会改写 begin）。
      tween: Tween<double>(begin: scale, end: scale),
      duration: total,
      curve: Interval(
        hold.clamp(0.0, 0.95),
        1.0,
        curve: kLyricCascadeCurve,
      ),
      builder: (context, value, child) => Transform.scale(
        scale: value,
        alignment: alignment,
        child: child,
      ),
      child: child,
    );
  }
}

class _LyricsPaneState extends State<LyricsPane>
    with TickerProviderStateMixin {
  double get _mainSize => AmLayout.lyricMainSize * widget.lyricScale;
  double get _transSize => AmLayout.lyricTransSize * widget.lyricScale;

  /// 罗马音比译文再小一档，作为柔和的发音副行。
  double get _romaSize =>
      AmLayout.lyricTransSize * widget.lyricScale * 0.86;

  /// 未唱到的字：白 α0.42。比整行未高亮的 0.5 再暗一点，扫过时反差才看得见。
  static const double _dimAlpha = 0.42;

  /// 逐字扫光时复用两种极端状态的 TextStyle：已唱完 / 未唱到的字每帧都
  /// 一样，只有 1~2 个正在过渡的字才新建带插值色+辉光的样式。
  static Color? _glyphStyleInk;
  static bool? _glyphStyleDark;
  static TextStyle? _litGlyphStyle;
  static TextStyle? _unlitGlyphStyle;

  static void _ensureGlyphStyles(Color ink, bool dark) {
    // dark 会改变已唱字的辉光，必须一起进缓存键；Color 也可能同值不同实例。
    if (_glyphStyleInk == ink &&
        _glyphStyleDark == dark &&
        _litGlyphStyle != null) {
      return;
    }
    _glyphStyleInk = ink;
    _glyphStyleDark = dark;
    _litGlyphStyle = TextStyle(
      color: ink,
      shadows: lyricGlyphGlow(1.0, ink, dark: dark),
    );
    _unlitGlyphStyle = TextStyle(
      color: ink.withValues(alpha: _dimAlpha),
      shadows: null,
    );
  }

  /// 预测与上报差到这么多，就认定「不是量化误差，是真的跳了」（seek、换集、
  /// 缓冲回来）。再小的一律当量化滞后 —— 那正是展示时钟要补掉的那一段。
  static const Duration _resyncSlack = Duration(milliseconds: 260);

  final ScrollController _scroll = ScrollController();

  /// 用户手指在歌词上滑动时暂停自动跟随。
  ///
  /// 没有这个之前：手指刚把列表拖上去看后面几句，下一行时间一到，320ms 的
  /// animateTo 就把整页拽回当前行 —— 想翻歌词根本翻不动。规则照
  /// accompanist-lyrics-ui：拖动立即挂起，停手 [AmLayout.lyricFollowResume]
  /// 之后恢复并重新居中。
  bool _followSuspended = false;
  Timer? _followResume;

  /// 上一次真正落到的行：跨行滚动的时长要按「跳了几行」算（见
  /// [AmLayout.lyricScrollDuration]）。
  int _lastCentered = -1;

  /// 展示用连续时间：当前行的着色与「该亮第几行」都读它。
  ///
  /// 只喂当前行（ValueListenableBuilder）与换行判断（Ticker 里 setState），
  /// 不让整页跟着每帧重建。
  final ValueNotifier<Duration> _glow = ValueNotifier<Duration>(Duration.zero);
  late final Ticker _ticker;

  /// 「到下一行边界」的一次性定时器：Ticker 停转等边界时靠它醒来（见 [_syncClock]）。
  Timer? _boundary;

  /// 点非当前行寻址时，正在吃圆角高光的行号；动画走完自动清空。
  int? _tapHighlightIndex;

  /// 寻址高光的独立时钟。用 [AnimationController] 而不是 Timer：测试里不留
  /// pending timer，dispose 也只多一条要释放的 controller。
  late final AnimationController _tapHighlight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addStatusListener((status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() => _tapHighlightIndex = null);
    }
  });

  /// 时间轴锚点：[_clockBase] 是对齐那一刻的展示时间，[_tickBase] 是那一刻
  /// Ticker 的累计时长。两者之差乘倍速，就是此后该往前走的量。
  Duration _clockBase = Duration.zero;
  Duration _tickBase = Duration.zero;
  Duration _lastElapsed = Duration.zero;

  _Phase _phase = _Phase.idle;

  /// 源站原样的歌词（未套校正）。[_lrc] 是它按 [LyricsPane.lyricOffsetMs]
  /// 平移、按 [LyricsPane.simplified] 转繁简之后的结果。
  Lrc _rawLrc = Lrc.empty;
  Lrc _lrc = Lrc.empty;

  /// 共享控制器（可空）。有它时 [_lrc] / [_index] 完全由快照驱动。
  ActiveLyricController? _controller;

  /// 上一次应用过快照的内容修订号 / 查询键 / 强同步序号：只有内容变了才重量行高。
  int _snapRevision = -1;
  String _snapQueryKey = '';
  int _snapSyncSeq = -1;

  /// 第一帧 build 之前不允许 `setState`（initState 里应用快照会走这条路）。
  bool _built = false;

  /// [TickerMode.valuesOf] 的缓存：页签被盖住 / 播放页收起时立刻停表。
  bool _tickerMode = true;

  Duration get _offsetShift => Duration(milliseconds: widget.lyricOffsetMs);

  /// 把原样歌词按当前繁简与校正量装进 [_lrc]。
  ///
  /// 有共享控制器时**什么都不做**：同一份词、同一份繁简、同一份偏移都由
  /// 控制器算好，这里再算一遍只会两处不一致（Issue #6）。
  void _rebuildLrc() {
    if (_controller != null) return;
    final simplified = widget.simplified
        ? convertLrcToSimplified(_rawLrc)
        : _rawLrc;
    final shift = _offsetShift;
    _lrc = shift == Duration.zero ? simplified : simplified.shift(shift);
  }

  int _index = -1;
  int _requestedSeq = 0;

  // 测量缓存：避免每帧重复 TextPainter 布局
  double _lastMeasureWidth = -1;
  double _lastMeasureScale = -1;
  double _lastMeasureTracking = -1;
  // 字体换族会让同一句话排出不同高度（衬线/等宽的度量与 SF Pro 不同），
  // 所以族名必须进缓存键，否则改字体后行高全部错位一格。
  LyricFont? _lastMeasureFont;
  TextScaler? _lastMeasureTextScaler;
  // 所有行统一度量（字号 / 字重 / 行高一致），所以只需要一份高度表 ——
  // 换行时行高不会变，滚动位置与折行都不会重排（Issue #2 的根因）。
  List<double> _cachedHeights = const [];

  void _invalidateMeasure() {
    _lastMeasureWidth = -1;
    _lastMeasureScale = -1;
    _lastMeasureTracking = -1;
    _lastMeasureFont = null;
    _lastMeasureTextScaler = null;
    _cachedHeights = const [];
  }

  /// 当前实时播放位置：优先读实时源或共享控制器，回落到 [LyricsPane.position]。
  Duration get _livePosition {
    final listenable = widget.positionListenable;
    if (listenable != null) return listenable.value;
    final ctrl = _controller;
    if (ctrl != null) return ctrl.position;
    return widget.position;
  }

  void _onPositionListenableChanged() {
    if (!mounted || _controller != null) return;
    final listenable = widget.positionListenable;
    if (listenable == null) return;
    _resync(listenable.value);
    _syncClock();
  }

  bool _deferredLoad = false;

  /// 「正在取歌词…」这行字的显示闸。
  ///
  /// 取词确实可能要走网络，但**同一首第二次**是内存命中（[peekCachedLyrics]）、
  /// 冷启动第一首也只是读一次本地磁盘 —— 那两种都是 1–2 帧的事。早先 loading
  /// 一出现就把这句话摆上屏，点「歌词」时屏幕上就闪一下这句等待文案，看着像
  /// 每次都在重新取。延迟 [loadingHintDelay] 再显示：这段时间内就绪的加载一个
  /// 字都不会闪。
  static const Duration loadingHintDelay = Duration(milliseconds: 150);
  bool _showLoadingHint = false;
  Timer? _loadingHintTimer;

  void _armLoadingHint() {
    _loadingHintTimer?.cancel();
    _showLoadingHint = false;
    _loadingHintTimer = Timer(loadingHintDelay, () {
      // idle 也要算：播放页正在展开时取词是**推迟**的，这段时间就停在 idle。
      if (!mounted) return;
      if (_phase != _Phase.loading && _phase != _Phase.idle) return;
      setState(() => _showLoadingHint = true);
    });
  }

  void _cancelLoadingHint() {
    _loadingHintTimer?.cancel();
    _loadingHintTimer = null;
    _showLoadingHint = false;
  }

  void _onSheetAnimDone() {
    if (!_deferredLoad || playerSheetAnimating.value) return;
    _deferredLoad = false;
    playerSheetAnimating.removeListener(_onSheetAnimDone);
    if (mounted) _load();
  }

  /// 退到后台 / 回到前台。
  ///
  /// 退后台立刻停表：不停的话系统仍按 60/120Hz 给帧，屏在后台白烧电；回来时
  /// 还会攒出一个巨大的 `elapsed` 差值。回前台先按上报位置对齐，再按需起表 ——
  /// 时钟从「此刻」重新计，不补帧、不跳行。
  void _onForegroundChanged() {
    if (!mounted) return;
    if (!appInForeground.value) {
      _stopClock();
      return;
    }
    _resync(_livePosition);
    _syncClock();
  }

  void _attachController(ActiveLyricController? controller) {
    if (identical(controller, _controller)) return;
    _controller?.removeListener(_onControllerChanged);
    _controller = controller;
    _snapRevision = -1;
    _snapQueryKey = '';
    _snapSyncSeq = -1;
    if (controller == null) {
      if (widget.rid.isNotEmpty) _load();
      return;
    }
    controller.addListener(_onControllerChanged);
    _applySnapshot(controller.value);
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _applySnapshot(controller.value);
  }

  /// 把共享快照落到面板上。
  ///
  /// 两条路：
  /// * 内容变了（换词 / 重新繁简 / 改偏移）→ 重量行高、重置时钟、重报锚点；
  /// * 只是切行 → 只换下标并居中，不碰任何度量（这正是「不跳动」的关键）。
  void _applySnapshot(ActiveLyricSnapshot snap) {
    final contentChanged =
        snap.revision != _snapRevision || snap.queryKey != _snapQueryKey;
    final jumpSynced = snap.syncSeq != _snapSyncSeq;
    _snapSyncSeq = snap.syncSeq;
    if (contentChanged) {
      _snapRevision = snap.revision;
      _snapQueryKey = snap.queryKey;
      _invalidateMeasure();
      final phase = snap.loading
          ? _Phase.loading
          : (snap.lrc.isEmpty
                ? (snap.failed ? _Phase.failed : _Phase.empty)
                : _Phase.ready);
      void apply() {
        _rawLrc = snap.rawLrc;
        _lrc = snap.lrc;
        _phase = phase;
        _index = snap.activeIndex;
        _clockBase = snap.position;
        _lastElapsed = Duration.zero;
        _tickBase = Duration.zero;
        _glow.value = snap.position;
      }

      if (_built) {
        setState(apply);
      } else {
        apply();
      }
      if (phase == _Phase.loading) {
        _armLoadingHint();
      } else {
        _cancelLoadingHint();
      }
      widget.onLine?.call(_index >= 0 ? _lrc.lines[_index].at : null);
      widget.onActiveIndexChanged?.call(_index);
      _notifyLines();
      if (phase == _Phase.ready) {
        _syncClock();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_index >= 0) {
            _center(_index, animate: false);
          } else {
            _restAtHead();
          }
        });
      }
      return;
    }

    if (snap.activeIndex != _index) {
      setState(() => _index = snap.activeIndex);
      _center(snap.activeIndex);
      widget.onLine?.call(_index >= 0 ? _lrc.lines[_index].at : null);
      widget.onActiveIndexChanged?.call(_index);
    }
    if (_phase == _Phase.ready) {
      _resync(snap.position, force: jumpSynced);
      _syncClock();
    }
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    appInForeground.addListener(_onForegroundChanged);
    widget.positionListenable?.addListener(_onPositionListenableChanged);
    widget.handle?._attach(this);
    _controller = widget.controller;
    _controller?.addListener(_onControllerChanged);
    if (_controller != null) {
      // 共享控制器：一帧都不用等，直接把当前快照铺上屏。
      _applySnapshot(_controller!.value);
      return;
    }
    // 播放页正在从迷你条展开时推迟取词与排版，避免抢占展开动画的 300ms 帧预算；
    // 落地后立即拉取，点进歌词态时仍然早已备好。
    if (playerSheetAnimating.value) {
      _deferredLoad = true;
      playerSheetAnimating.addListener(_onSheetAnimDone);
      // 推迟期间还是 idle：等待文案的 150ms 闸也要一起起表，否则真等久了
      // 屏上一句话都没有。
      _armLoadingHint();
    } else {
      _load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // TickerMode 变化（页签被盖住 / 播放页收起）会走到这里：立刻停表，
    // 恢复时也不补帧（见 [_syncClock]）。
    _tickerMode = TickerMode.valuesOf(context).enabled;
    _syncClock();
  }

  @override
  void didUpdateWidget(covariant LyricsPane old) {
    super.didUpdateWidget(old);
    if (!identical(old.handle, widget.handle)) {
      old.handle?._detach(this);
      widget.handle?._attach(this);
    }
    if (!identical(old.positionListenable, widget.positionListenable)) {
      old.positionListenable?.removeListener(_onPositionListenableChanged);
      widget.positionListenable?.addListener(_onPositionListenableChanged);
    }
    if (!identical(old.controller, widget.controller)) {
      _attachController(widget.controller);
    }
    if (!old.visible && widget.visible) {
      // 从封面切回歌词：这一帧先把当前行静默放回焦点，不要滑回来。
      _silentCenterAfterFrame();
    }
    if (old.controlsTop != widget.controlsTop) {
      // 视口/控制区高度变了（旋转、分屏），照着新锚点重新落一次。
      if (_phase == _Phase.ready) {
        if (_index >= 0) {
          _center(_index, animate: false);
        } else {
          _restAtHead();
        }
      }
    }
    if (old.rid != widget.rid) {
      if (_controller != null) {
        // 共享控制器：换歌由它负责重取，这里只等新快照。
        _invalidateMeasure();
        return;
      }
      _load();
      return;
    }
    if (old.lyricScale != widget.lyricScale ||
        old.tracking != widget.tracking ||
        old.lyricFont != widget.lyricFont ||
        old.lyricAlign != widget.lyricAlign ||
        old.showTranslation != widget.showTranslation ||
        old.showRomaji != widget.showRomaji) {
      // 父级已经用新参数重建这一棵，build 里读的是 widget.*，不需要再 setState。
      _invalidateMeasure();
    }
    if (old.speed != widget.speed && _ticker.isActive) {
      // 倍速变了：就地折成新基准，别让时间轴跳一下。
      _clockBase = _clockNow;
      _tickBase = _lastElapsed;
    }
    if (old.simplified != widget.simplified && _controller == null) {
      _rebuildLrc();
      _invalidateMeasure();
      _index = _lrc.isEmpty ? -1 : _lrc.indexAt(_livePosition);
      _glow.value = _clockBase;
      _notifyLines();
      widget.onActiveIndexChanged?.call(_index);
    }
    if (old.lyricOffsetMs != widget.lyricOffsetMs && _controller == null) {
      _rebuildLrc();
      _invalidateMeasure();
      final pos = _livePosition;
      _index = _lrc.isEmpty ? -1 : _lrc.indexAt(pos);
      _clockBase = pos;
      _glow.value = _clockBase;
      // 校正量一变，行首时间跟着变 —— 「一键对齐」的锚点要重报一次。
      widget.onLine?.call(_index >= 0 ? _lrc.lines[_index].at : null);
      widget.onActiveIndexChanged?.call(_index);
      _notifyLines();
      if (_phase == _Phase.ready) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_index >= 0) {
            _center(_index, animate: false);
          } else {
            _restAtHead();
          }
        });
      }
    }
    // 上报只做对齐，连续时间由 Ticker 自己走。顺序不能反：先对齐再起表，
    // 否则起表那一帧用的是暂停前冻结的旧时刻。
    //
    // 共享控制器模式下也要对齐：行号由控制器决定（[_applyIndex] 是空操作），
    // 但「这一句扫到哪个字」仍然按同一份上报走，行内 seek 才不会扫错位置。
    _resync(_livePosition);
    _syncClock();
  }

  @override
  void dispose() {
    if (_deferredLoad) {
      _deferredLoad = false;
      playerSheetAnimating.removeListener(_onSheetAnimDone);
    }
    widget.handle?._detach(this);
    widget.positionListenable?.removeListener(_onPositionListenableChanged);
    _controller?.removeListener(_onControllerChanged);
    _controller = null;
    appInForeground.removeListener(_onForegroundChanged);
    _followResume?.cancel();
    _boundary?.cancel();
    _loadingHintTimer?.cancel();
    _loadingHintTimer = null;
    // 时钟可能还在转：Ticker.dispose() 断言 !isActive，必须先停。
    _ticker.stop();
    _ticker.dispose();
    _tapHighlight.dispose();
    _glow.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 公开句柄入口：静默把当前行放回焦点位置（无动画）。
  ///
  /// 会顺带解除「用户手动浏览」的挂起：这是宿主显式要求「回到正在唱的那一句」，
  /// 不该被上一次拖动留下的 2.5 秒恢复计时器挡住。
  void _silentCenterToCurrent() {
    if (!mounted || !_scroll.hasClients) return;
    _followResume?.cancel();
    _followResume = null;
    if (_followSuspended) {
      _followSuspended = false;
      if (_built) setState(() {});
    }
    if (_index >= 0) {
      _center(_index, animate: false);
    } else {
      _restAtHead();
    }
  }

  /// 下一帧再静默居中：`visible` 刚变 true 时这一帧的布局还没落定。
  void _silentCenterAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _silentCenterToCurrent();
    });
  }

  /// 这一行到什么时候算唱完：有下一行就用下一行的起点，末行按逐字终点或
  /// 4 秒估。伪逐字的扫光时长（[_spanOf]）与间奏判定都读它。
  Duration _endOf(int index) {
    if (index < 0 || index >= _lrc.lines.length) return Duration.zero;
    final line = _lrc.lines[index];
    if (index + 1 < _lrc.lines.length) {
      final next = _lrc.lines[index + 1].at;
      if (next > line.at) {
        return line.hasWords && line.endAt > next ? line.endAt : next;
      }
    }
    return line.hasWords ? line.endAt : line.at + const Duration(seconds: 4);
  }

  Duration _spanOf(int index) {
    if (index < 0 || index >= _lrc.lines.length) return Duration.zero;
    return _endOf(index) - _lrc.lines[index].at;
  }

  /// 此刻的展示时间（连续量）。
  Duration get _clockNow {
    if (!_ticker.isActive) return _clockBase;
    final delta = _lastElapsed - _tickBase;
    final scaled = (delta.inMicroseconds * widget.speed).round();
    return _clockBase + Duration(microseconds: scaled);
  }

  /// 下一行的起点；已经是末行就是 null。前奏阶段返回首行时间。
  Duration? get _nextAt {
    if (_lrc.isEmpty) return null;
    if (_index < 0) return _lrc.lines.first.at;
    final i = _index + 1;
    return i < _lrc.lines.length ? _lrc.lines[i].at : null;
  }

  /// 当前行的扫光在展示时钟上什么时候走完。
  ///
  /// 与 [_lineBody] 取法一致：真逐字用最后一个字的终点；只有整行 LRC 时按
  /// [_spanOf] + `Lrc.sweepCharMs` 估扫光长度，再按「逐字高亮速度」折算（那个
  /// 倍率只缩放行内时间轴）。走完就不用再逐帧重绘了 —— 见 [_syncClock]。
  Duration _sweepEndOf(int index) {
    if (index < 0 || index >= _lrc.lines.length) return Duration.zero;
    final line = _lrc.lines[index];
    if (line.hasWords) {
      return line.endAt > line.at ? line.endAt : line.at;
    }
    final sweep = line.sweepSpan(_spanOf(index), charMs: _lrc.sweepCharMs);
    if (sweep <= Duration.zero) return line.at;
    final glow = widget.lyricGlowSpeed <= 0 ? 1.0 : widget.lyricGlowSpeed;
    return line.at +
        Duration(microseconds: (sweep.inMicroseconds / glow).round());
  }

  /// 媒体时间 → 墙钟时长（Ticker 与 Timer 都按墙钟走，倍速要换算）。
  Duration _wallFor(Duration media) {
    final speed = widget.speed <= 0 ? 1.0 : widget.speed;
    return Duration(microseconds: (media.inMicroseconds / speed).round());
  }

  /// 让展示时钟对齐到一条上报。
  ///
  /// 只往前跟、不被量化滞后拽回去：上报落后一道量化（≤[_resyncSlack]）时保持
  /// 原速前进，落后超过阈值（seek 回去 / 缓冲结束回来）才硬对齐 —— 这时是真的
  /// 跳了，硬对齐才是对的。停表等边界的那段时间同理，只许往前推。
  void _resync(Duration reported, {bool force = false}) {
    if (!_ticker.isActive) {
      final behind = _clockBase - reported;
      if (!force &&
          widget.playing &&
          behind >= Duration.zero &&
          behind <= _resyncSlack) {
        return; // 幕间等边界：量化滞后不动它
      }
      _clockBase = reported;
      _glow.value = reported;
      _applyIndex(reported);
      return;
    }
    final delta = reported - _clockNow;
    if (force || delta > Duration.zero || delta < -_resyncSlack) {
      _clockBase = reported;
      _tickBase = _lastElapsed;
      _glow.value = reported;
      _applyIndex(reported);
    }
  }

  /// 按给定时间换行。只有行号真的变了才重建 —— 每帧都 setState 会把整页拖死。
  ///
  /// 有共享控制器时**不在本地换行**：行号由 `ActiveLyricController` 用同一枚
  /// 定时器、同一毫秒决定（Issue #6），这里只负责画。
  void _applyIndex(Duration at) {
    if (_controller != null) return;
    if (_phase != _Phase.ready || _lrc.isEmpty) return;
    final i = _lrc.indexAt(at);
    if (i == _index) return;
    setState(() => _index = i);
    _center(i);
    // 「一键对齐」的锚点：换到新的一句报一次，-1 表示还没唱到第一句。
    widget.onLine?.call(i >= 0 ? _lrc.lines[i].at : null);
    widget.onActiveIndexChanged?.call(i);
  }

  /// 停表：时钟冻在当下，边界定时器一并撤掉。
  void _stopClock() {
    _boundary?.cancel();
    _boundary = null;
    if (!_ticker.isActive) return;
    final frozen = _clockNow;
    _ticker.stop();
    _clockBase = frozen;
    _glow.value = frozen;
  }

  /// 决定「跑帧」还是「停表等下一行边界」。
  ///
  /// 逐帧只在**这一行正在扫光**时有意义。LX Music 的 `line-player.js` 就是这么
  /// 做的：rAF 只驱动当前行的字动画，换行交给一枚排在边界上的定时器。这里早先
  /// 是整首歌一直跑 60fps —— 幕间、唱完之后都在重绘同一屏字，白烧帧。
  void _syncClock() {
    if (!appInForeground.value || !_tickerMode || !widget.visible) {
      // 后台 / 被盖住 / 不可见：立刻停表。回来时按上报位置重新对齐，
      // 不补帧、不跳行。
      _stopClock();
      return;
    }
    final effectivePlaying =
        widget.playing && (_controller?.value.playing ?? true);
    if (!effectivePlaying || _phase != _Phase.ready || _lrc.isEmpty) {
      _stopClock();
      return;
    }
    if (_controller != null) {
      // 共享控制器：换行不归这里管，只把当前行的扫光时钟跑完就停。
      if (_clockNow < _sweepEndOf(_index)) {
        _boundary?.cancel();
        _boundary = null;
        if (!_ticker.isActive) {
          _lastElapsed = Duration.zero;
          _tickBase = Duration.zero;
          _ticker.start();
        }
        return;
      }
      _stopClock();
      return;
    }
    final now = _clockNow;
    final switchAt = _nextAt;
    if (switchAt != null && now >= switchAt) {
      _applyIndex(now); // 已经过界（装载慢 / 刚对齐）：先把行换过来
    }
    if (_clockNow < _sweepEndOf(_index)) {
      _boundary?.cancel();
      _boundary = null;
      if (!_ticker.isActive) {
        _lastElapsed = Duration.zero;
        _tickBase = Duration.zero;
        _ticker.start();
      }
      return;
    }
    // 扫光走完：停帧，改成定时到下一行的边界。
    // 停之前先把时钟冻在当下 —— 直接 stop 会让 _clockNow 退回上一次对齐的
    // _clockBase，边界就被算晚一整个扫光时长。
    final frozen = _clockNow;
    if (_ticker.isActive) _ticker.stop();
    _clockBase = frozen;
    final target = _nextAt;
    if (target == null) {
      _boundary?.cancel(); // 末行：唱完再也不用动
      _boundary = null;
      return;
    }
    _armBoundary(target);
  }

  /// 排一枚「到下一行边界」的定时器。
  void _armBoundary(Duration target) {
    _boundary?.cancel();
    final delta = target - _clockNow;
    _boundary = Timer(
      delta <= Duration.zero ? Duration.zero : _wallFor(delta),
      _onBoundary,
    );
  }

  /// 边界到点：把时钟钉到边界上（定时器就是按边界排的，它才是真值），再重新决策。
  void _onBoundary() {
    _boundary = null;
    if (!mounted || !widget.playing) return;
    final now = _clockNow;
    final target = _nextAt;
    if (target != null) {
      // 绝不往回钉：上报已经把它推过界时，用推过去的那一版。
      final at = target > now ? target : now;
      _clockBase = at;
      _lastElapsed = Duration.zero;
      _tickBase = Duration.zero;
      _glow.value = at;
      _applyIndex(at);
    }
    _syncClock();
  }

  void _onTick(Duration elapsed) {
    LyricsPane.debugTickCount += 1;
    _lastElapsed = elapsed;
    final now = _clockNow;
    _glow.value = now;
    // 只在「跨过边界」和「扫光结束」这两个时刻重新决策，其余帧只喂当前行着色。
    final switchAt = _nextAt;
    if (switchAt != null && now >= switchAt) {
      _applyIndex(now);
      _syncClock();
      return;
    }
    if (now >= _sweepEndOf(_index)) _syncClock();
  }

  Future<void> _load() async {
    // 共享控制器模式：取词归控制器，这里不联网。
    if (_controller != null) return;
    // 换歌 / 重取：上一条的悬挂状态和落点都不带给新歌。
    _followResume?.cancel();
    _followResume = null;
    _followSuspended = false;
    _lastCentered = -1;
    _cancelLoadingHint();
    // 请求号在**进门**就领：这首换了歌之后，上一首还在路上的那份响应必须作废，
    // 否则它回来时会把新歌的歌词/空态顶掉（同步缓存命中那条路尤其容易踩到 ——
    // 它根本不 await，旧请求的 seq 还是「最新」）。
    final seq = ++_requestedSeq;
    // 旧歌的展示时钟就地停住：重取期间歌词区是空态，表还转着只是白烧电。
    _boundary?.cancel();
    _boundary = null;
    _ticker.stop();
    _lastElapsed = Duration.zero;
    _tickBase = Duration.zero;
    final platform = MusicPlatform.fromRid(widget.rid);
    // B站视频不是 MusicPlatform 的 rid，但可以照样走兜底歌词（把视频标题
    // 洗成歌名再搜）。其它真正的听书标识仍然直接空态，不联网。
    final isBili = widget.rid.startsWith('bili:');
    if (platform == null && !isBili) {
      _invalidateMeasure();
      setState(() {
        _phase = _Phase.empty;
        _rawLrc = Lrc.empty;
        _lrc = Lrc.empty;
        _index = -1;
      });
      _notifyLines();
      return;
    }
    final id = neteaseIdOf(widget.rid);
    final queryTitle = isBili ? cleanBiliTitle(widget.title) : widget.title;
    final queryArtist = isBili ? '' : widget.artist;
    // 非网易云音乐（QQ / 酷狗），若没有歌名线索则无法打兜底搜索
    if (id == null && queryTitle.trim().isEmpty) {
      _invalidateMeasure();
      setState(() {
        _phase = _Phase.empty;
        _rawLrc = Lrc.empty;
        _lrc = Lrc.empty;
        _index = -1;
      });
      _notifyLines();
      return;
    }

    final query = LyricQuery(
      title: queryTitle,
      artist: queryArtist,
      album: widget.album,
      duration: widget.duration,
      neteaseId: id,
    );
    // 内存里已经有这首词：同步落 ready，连一帧「正在取歌词…」都不摆。
    // 切歌词 / 队列、退出再进、同一首重播都走这条 —— 早先每次都要重跑一次
    // 异步装载，屏上先闪一下等待文案再出词。
    final cached = peekCachedLyrics(query);
    if (cached != null) {
      _settle(cached, query);
      return;
    }

    _invalidateMeasure();
    // 换歌时清干净上一条的时间轴：留着会让新歌的头两帧按旧歌词滚动。
    setState(() {
      _phase = _Phase.loading;
      _rawLrc = Lrc.empty;
      _lrc = Lrc.empty;
      _index = -1;
    });
    // 等待文案要压 150ms 才上屏：读盘命中的这一次加载在第 2–3 帧就好了。
    _armLoadingHint();
    try {
      // QQ 歌：先直接问 QQ 的歌词口（param trans=1 会带译文，lyric/trans 是
      // base64）。兜底链（酷狗/lrclib）只有原文，这就是「QQ 歌没有翻译」的根因。
      Lrc? direct;
      if (platform == MusicPlatform.qq) {
        final track = qqTrackOf(widget.rid);
        if (track != null && track.mid.isNotEmpty) {
          final client = QqMusicClient();
          try {
            direct = await client.lyric(track.mid);
          } catch (_) {
            // 取不到就走下面的兜底链。
          } finally {
            client.close();
          }
        }
      }
      // 按 mid 取词只保证「同一首歌」，不保证「同一版」：时长对不上就当没取到，
      // 让下面的兜底链换一份（链上 lrclib / 酷狗 会按曲库时长筛候选）。
      if (direct != null && !lyricFitsDuration(direct, widget.duration)) {
        direct = null;
      }
      // QQ 原生只给「行级 + 译文」；如果兜底链（ttml-hub）有逐字，就把
      // QQ 的译文按时间戳贴到逐字行上，得到「逐字 + 翻译」。
      if (direct != null && direct.isNotEmpty && !direct.hasWords) {
        final worded = await findLyrics(
          LyricQuery(
            title: widget.title,
            artist: widget.artist,
            album: widget.album,
            duration: widget.duration,
            neteaseId: id,
          ),
          chain: widget.chain,
          netease: widget.loader,
        );
        if (worded.lrc.hasWords) {
          direct = LyricParser.attachTranslations(worded.lrc, direct);
        }
      }
      final found = (direct != null && direct.isNotEmpty)
          ? rememberDirectLyrics(query, LyricsFound(direct, 'qq'))
          : await findLyrics(query, chain: widget.chain, netease: widget.loader);
      if (!mounted || seq != _requestedSeq) return;
      _settle(found, query);
    } catch (_) {
      if (!mounted || seq != _requestedSeq) return;
      _invalidateMeasure();
      _cancelLoadingHint();
      setState(() => _phase = _Phase.failed);
      _notifyLines();
    }
  }

  /// 把一份取词结果落到面板上。
  ///
  /// 同步缓存命中与异步取词共用这一个出口：两条路的落点（相位、当前行、时钟
  /// 基准、锚点、首帧滚动）必须一模一样，否则「第二次进歌词页」和「第一次」
  /// 会长得不一样。
  void _settle(LyricsFound found, LyricQuery query) {
    // QQ 的歌词口是直连的（不走 findLyrics 的出口过滤）；那份文件同样带
    // 「歌名 - 歌手」抬头和 TME 的版权译文，这里统一再过一遍。
    final lrc = stripLyricMeta(found.lrc, query);
    _invalidateMeasure();
    final pos = _livePosition;
    setState(() {
      _rawLrc = lrc;
      _rebuildLrc();
      // 连不上与没收录是两句话：前者该叫人重试，后者说了实话就完了。
      _phase = lrc.isEmpty
          ? (found.failed ? _Phase.failed : _Phase.empty)
          : _Phase.ready;
      // 必须用套过时间轴校正后的 `_lrc` 算初始行号，不能用未偏移的 `lrc`。
      _index = _lrc.isEmpty ? -1 : _lrc.indexAt(pos);
    });
    _cancelLoadingHint();
    _notifyLines();
    widget.onActiveIndexChanged?.call(_index);
    _clockBase = pos;
    _lastElapsed = Duration.zero;
    _tickBase = Duration.zero;
    _glow.value = _clockBase;
    // 换歌 / 重取之后重报锚点：上一首的当前句在这里已经不成立了。
    widget.onLine?.call(_index >= 0 ? _lrc.lines[_index].at : null);
    if (_phase == _Phase.ready) {
      _syncClock();
      // 首帧还没布局，等一帧再滚 —— 否则 viewportDimension 是 0。
      // 还没到第一句时没有 current index，也不能把 ListView 留在 offset 0：
      // 那样首句会停在整屏正中（音乐页就是屏幕下半截），等开唱再突然上跳。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_index >= 0) {
          _center(_index, animate: false);
        } else {
          _restAtHead();
        }
      });
    }
  }

  /// 把当前生效的歌词表与当前行回报给宿主（制作分享卡用）。
  void _notifyLines() {
    widget.onLinesLoaded?.call(
      List<LyricLine>.unmodifiable(_lrc.lines),
      _index,
    );
  }

  Color get _ink => widget.dark ? Colors.white : Colors.black;

  /// 所有行共用的主样式：**同一档字号、同一档字重、同一档行高**。
  ///
  /// 当前行与其它行的区别只落在颜色（由调用方 copyWith）、行级
  /// [kLyricInactiveScale] 与景深模糊上 —— 字号/字重/行高只要有一项随行变化，
  /// 长句的折行位置就会跟着变、`ListView` 的行高也要重排，换一句就抖一下
  /// （Issue #2）。[cur] 只保留在签名里给调用方读，不参与度量。
  TextStyle _mainStyle(bool cur) => MeiloType.style(
    size: _mainSize,
    weight: FontWeight.w600,
    lineHeight: _mainSize * 1.34,
    color: _ink,
    tracking: widget.tracking,
    fontFamily: widget.lyricFont.family,
  );

  TextStyle _transStyle(bool cur, double dim) => MeiloType.style(
    size: _transSize,
    weight: FontWeight.w500,
    lineHeight: _transSize * 1.25,
    color: _ink.withValues(alpha: cur ? 0.52 : (dim * 0.68).clamp(0.10, 0.30)),
    tracking: widget.tracking,
    fontFamily: widget.lyricFont.family,
  );

  /// 发音副行：比译文更小、更淡，但跟着主行的对齐与高亮亮度走。
  TextStyle _romaStyle(bool cur, double dim) => MeiloType.style(
    size: _romaSize,
    weight: FontWeight.w400,
    lineHeight: _romaSize * 1.2,
    color: _ink.withValues(alpha: cur ? 0.46 : (dim * 0.60).clamp(0.09, 0.26)),
    tracking: widget.tracking,
    fontFamily: widget.lyricFont.family,
  );

  /// 背景和声的字号：约 0.68 倍主字号。
  ///
  /// 和声是「垫在主唱后面」的声部，摆成一样大就会跟主行抢读秒；缩到 0.68 后
  /// 一行里能同时容下主唱与和声，也还是看得清每个字。
  ///
  /// 与主行一样**不随当前行变化**：和声也跟着换行变字号的话，行高会跳，
  /// 整块歌词就会抽一下。
  double _bgSize(bool cur) => _mainSize * 0.68;

  TextStyle _bgStyle(bool cur, double dim) => MeiloType.style(
    size: _bgSize(cur),
    weight: FontWeight.w500,
    lineHeight: _bgSize(cur) * 1.35,
    color: _ink.withValues(
      alpha: cur ? _bgDimAlpha : (dim * 0.62).clamp(0.10, 0.30),
    ),
    tracking: widget.tracking,
    fontFamily: widget.lyricFont.family,
  );

  /// 和声未唱到时的透明度。比主行的 [_dimAlpha] 再淡一点 —— 它是陪衬。
  static const double _bgDimAlpha = 0.30;

  /// 这一行该用哪种对齐。
  ///
  /// 对唱（[Lrc.hasDuet]）时按声部分左右：主声部靠左、次声部靠右，两个人像在
  /// 对话一样各占一侧。单人歌曲 100% 沿用用户设置 —— 不能因为文件里带了个
  /// `v1` 就把整屏字挪到左边。
  TextAlign _alignFor(LyricLine line) {
    if (!_lrc.hasDuet) return widget.lyricAlign.textAlign;
    return _lrc.isSecondaryVocal(line) ? TextAlign.right : TextAlign.left;
  }

  /// 和声要显示的文字：没自带括号就包一层 `(...)`，跟 Apple Music 一样把它和
  /// 主唱区分开。
  static ({String open, String body, String close}) _bgParts(String raw) {
    final runes = raw.trim().runes.toList();
    if (runes.length >= 2) {
      final first = runes.first;
      final last = runes.last;
      final wrapped =
          (first == 0x28 && last == 0x29) || // ( )
          (first == 0xFF08 && last == 0xFF09); // （ ）
      if (wrapped) {
        return (
          open: String.fromCharCode(first),
          body: String.fromCharCodes(runes.sublist(1, runes.length - 1)),
          close: String.fromCharCode(last),
        );
      }
    }
    return (open: '(', body: String.fromCharCodes(runes), close: ')');
  }

  static String _bgText(LyricLine bg) {
    final p = _bgParts(bg.text);
    final body = p.body.trim();
    if (body.isEmpty) return '';
    return '${p.open}$body${p.close}';
  }

  void _ensureMeasured(double contentWidth, TextScaler textScaler) {
    if (_lrc.isEmpty) {
      _cachedHeights = const [];
      return;
    }
    final scale = widget.lyricScale;
    final tracking = widget.tracking;
    if (_lastMeasureWidth == contentWidth &&
        _lastMeasureScale == scale &&
        _lastMeasureTracking == tracking &&
        _lastMeasureFont == widget.lyricFont &&
        _lastMeasureTextScaler == textScaler &&
        _cachedHeights.length == _lrc.lines.length) {
      return;
    }
    _lastMeasureWidth = contentWidth;
    _lastMeasureScale = scale;
    _lastMeasureTracking = tracking;
    _lastMeasureFont = widget.lyricFont;
    _lastMeasureTextScaler = textScaler;

    final n = _lrc.lines.length;
    final heights = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      heights[i] = _computeLineHeight(
        _lrc.lines[i],
        i == _index,
        contentWidth,
        textScaler,
      );
    }
    _cachedHeights = heights;
  }

  /// 一行的高度。**与当前行无关**：字号、字重、行高、上下留白全部统一。
  ///
  /// [cur] 只为兼容旧调用点保留，不参与任何度量 —— 这是「换行不重排」的
  /// 根本保证：同一句话在「当前行」与「非当前行」两种状态下量出来必须一模一样。
  double _computeLineHeight(
    LyricLine line,
    bool cur,
    double contentWidth,
    TextScaler textScaler,
  ) {
    // 量高度必须用**这一行真正会用的对齐**：对唱时次声部靠右，折行后的行数与
    // 居中/靠左不同，用错对齐量出来的高度会让列表逐行偏一点。
    final align = _alignFor(line);
    double textHeight;
    if (contentWidth > 0) {
      final painter = TextPainter(
        text: TextSpan(text: line.text, style: _mainStyle(cur)),
        textDirection: TextDirection.ltr,
        textAlign: align,
        textScaler: textScaler,
      )..layout(maxWidth: contentWidth);
      textHeight = painter.height;
    } else {
      textHeight = textScaler.scale(_mainSize) * 1.34;
    }

    // 背景和声：主行正文下方的小字，每一句都要算进去 —— 漏算的话和声会被
    // 下一行压住（行高不够，内容只是溢出去，看起来像两行字叠在一起）。
    double bgHeight = 0.0;
    for (final bg in line.bgLines) {
      final text = _bgText(bg);
      if (text.isEmpty) continue;
      if (contentWidth > 0) {
        final bgPainter = TextPainter(
          text: TextSpan(text: text, style: _bgStyle(cur, 0.44)),
          textDirection: TextDirection.ltr,
          textAlign: align,
          textScaler: textScaler,
        )..layout(maxWidth: contentWidth);
        bgHeight += bgPainter.height + 2.0;
      } else {
        bgHeight += textScaler.scale(_bgSize(cur)) * 1.35 + 2.0;
      }
    }

    double transHeight = 0.0;
    if (widget.showTranslation &&
        line.translation != null &&
        line.translation!.isNotEmpty) {
      if (contentWidth > 0) {
        final transPainter = TextPainter(
          text: TextSpan(
            text: line.translation!,
            style: _transStyle(cur, 0.44),
          ),
          textDirection: TextDirection.ltr,
          textAlign: align,
          textScaler: textScaler,
        )..layout(maxWidth: contentWidth);
        transHeight = transPainter.height + 4.0;
      } else {
        transHeight = textScaler.scale(_transSize) * 1.25 + 4.0;
      }
    }

    double romaHeight = 0.0;
    if (widget.showRomaji && (line.romaji ?? '').isNotEmpty) {
      if (contentWidth > 0) {
        final romaPainter = TextPainter(
          text: TextSpan(text: line.romaji!, style: _romaStyle(cur, 0.44)),
          textDirection: TextDirection.ltr,
          textAlign: align,
          textScaler: textScaler,
        )..layout(maxWidth: contentWidth);
        romaHeight = romaPainter.height + 2.0;
      } else {
        romaHeight = textScaler.scale(_romaSize) * 1.2 + 2.0;
      }
    }

    // 上下留白固定 12dp：不再给「微浮」预留余量（没有位移了）。
    return textHeight + bgHeight + romaHeight + transHeight + 12.0;
  }

  double _heightFor(int i) {
    if (i < 0 || i >= _lrc.lines.length) return 0.0;
    if (i < _cachedHeights.length) return _cachedHeights[i];
    final textScaler =
        _lastMeasureTextScaler ??
        (mounted ? MediaQuery.textScalerOf(context) : TextScaler.noScaling);
    return _computeLineHeight(_lrc.lines[i], i == _index, 0, textScaler);
  }

  /// 首尾各垫的半屏高度：第一行和最后一行也能滚到正中。
  double _pad = 0;

  /// 上一次 LayoutBuilder 给的视口高度：高度变了说明首帧尺寸还没稳定，要重定位。
  double _lastViewport = -1;

  /// 还没唱到第一句（[_index] == -1）时，把首句落在同一个视觉落点上。
  ///
  /// 此前没有 current index 就没有任何定位调用，ListView 停在自己的顶部
  /// padding 上，首句正好落在视口正中；音乐播放页整页视口里那就是屏幕下半截。
  /// 用户第一眼看到的是「词在下面」，开唱后又突然上跳一截。这里按同一个
  /// [AmLayout.lyricFocusY] 先落一次，静止到第一句真正开始。
  void _restAtHead() {
    if (!mounted || _followSuspended || !_scroll.hasClients || _lrc.isEmpty) {
      return;
    }
    // 回到头部就断了「上一遍滚到哪一行」的记忆：下次换行按 1 行的距离算时长。
    _lastCentered = -1;
    final pos = _scroll.position;
    final focus = AmLayout.lyricFocusY(
      height: pos.viewportDimension,
      topFade: widget.topFade,
      controlsTop: widget.controlsTop,
    );
    final target = (_pad + _heightFor(0) / 2 - focus).clamp(
      0.0,
      pos.maxScrollExtent == 0 ? 0.0 : pos.maxScrollExtent,
    );
    _scroll.jumpTo(target);
  }

  /// 点非当前行寻址时把那一行点亮一下，240ms 后由 [_tapHighlight] 的状态
  /// 回调自动撤掉。系统要求减少动态效果时不挂高光。
  void _flashTapHighlight(int index) {
    if (Motion.reduced(context)) return;
    setState(() => _tapHighlightIndex = index);
    _tapHighlight.forward(from: 0);
  }

  void _center(int index, {bool animate = true}) {
    // Manual browsing has priority for every target, including the prelude.
    if (!mounted || _followSuspended) return;
    // 负下标 = 还没轮到第一句（重播 / 拖回开头 / 前奏）。以前这里直接 return，
    // ListView 就停在上一遍的末尾：屏幕上只剩最后几句或者整片空白，间奏点
    // 却照常在呼吸 —— 用户看到的就是「歌词没了，只剩三个点」
    // （YG 2026-11-19 实拍：暂停后重播，歌词整块不见了）。
    if (index < 0) {
      _restAtHead();
      return;
    }
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    // 落点不是视口中点：底部控制区上方还有一条渐隐带，按视口中点居中会把
    // 正在唱的那一句正好送进带子里（实拍 360×640 上只剩约 9% 不透明度）。
    final focus = AmLayout.lyricFocusY(
      height: pos.viewportDimension,
      topFade: widget.topFade,
      controlsTop: widget.controlsTop,
    );
    // 行高只量一次、且与「是不是当前行」无关，所以直接累加就是精确目标 ——
    // 不需要「先滚过去、再问真实几何补一帧」。旧实现里 `.whenComplete` 的那
    // 一次硬纠偏也一并删掉：动画结束后瞬跳一下，正是「滚到底又弹一下」的来源。
    var offset = _pad;
    for (var i = 0; i < index; i++) {
      offset += _heightFor(i);
    }
    final target = (offset + _heightFor(index) / 2 - focus).clamp(
      0.0,
      pos.maxScrollExtent == 0 ? 0.0 : pos.maxScrollExtent,
    );

    // 时长按「跳了几行 + 这两句的行间隔」算，见 AmLayout.lyricScrollDuration：
    // 跳 1 行且间隔短 ≈ 240ms（快歌干脆），跳 6 行 ≈ 600ms 上下（跟得上）。
    final prev = _lastCentered;
    Duration? interval;
    if (prev >= 0 && prev != index && prev < _lrc.lines.length) {
      final a = _lrc.lines[prev].at;
      final b = _lrc.lines[index].at;
      if (b > a) interval = b - a;
    }
    final duration = AmLayout.lyricScrollDuration(
      prev < 0 ? 1 : index - prev,
      interval: interval,
    );

    _lastCentered = index;
    if (animate && !Motion.reduced(context)) {
      _scroll.animateTo(
        target,
        duration: duration,
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 第一帧之后才允许 setState：initState 里应用共享快照时 _built 还是 false。
    _built = true;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: switch (_phase) {
        _Phase.ready => _lines(),
        // idle 与 loading 都是「还没结果」：给同一句等待文案，不能落到
        // 「暂无歌词」—— 那是在没查完的时候就先撒了个谎。
        //
        // 但这句要过 [loadingHintDelay] 才摆（[_armLoadingHint] 起表）：内存命中
        // 在第 1 帧就 ready、读盘命中在第 2–3 帧，先摆字的话点「歌词」时屏上会
        // 白闪一下这句话，看着像每次都在重新取。
        _Phase.idle || _Phase.loading =>
          _showLoadingHint
              ? _hint('正在加载歌词…', '轻点封面返回专辑图')
              : const SizedBox.expand(),
        _Phase.failed => _hint('暂未获取到歌词', '轻点封面返回专辑图，再次打开可重试'),
        _ => _emptyHint(),
      },
    );
  }

  /// 空态说明按内容模式分开。
  Widget _emptyHint() {
    final isMusic = widget.music || MusicPlatform.fromRid(widget.rid) != null;
    if (!isMusic) {
      return _hint('暂无歌词', '有声内容暂无配套歌词 · 轻点封面返回');
    }
    if (widget.rid.trim().isEmpty) {
      return _hint('暂无歌词', '正在匹配曲目信息 · 轻点封面返回');
    }
    return _hint('暂无歌词', '当前曲目暂未收录歌词 · 轻点封面返回');
  }

  Widget _hint(String main, String sub) {
    return Center(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.pagePad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              main,
              textAlign: TextAlign.center,
              style: MeiloType.title1(widget.tracking).copyWith(color: _ink),
            ),
            const SizedBox(height: MeiloSkin.gapTight),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: MeiloType.subheadline(widget.tracking)
                  .copyWith(color: _ink.withValues(alpha: 0.5)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lineBody(LyricLine line, bool cur, Duration span) {
    // 不设 maxLines：长句（尤其中英混排的长英文行）在小视口里折两行就被省略号
    // 吃掉，用户看到的就是「歌词显示不全」。行高已经由 _computeLineHeight 按
    // 无限行量过，这里放开折行不会溢出。
    if (!cur) return Text(line.text);
    // 当前行做逐字扫光：有 yrc 用真词时间；只有整行 LRC 的源（QQ / 酷狗 /
    // lrclib）按整行时长把字均分，仍然是「一个字一个字亮」。
    final glyphs = line.hasWords
        ? line.glyphs
        : line.sweepGlyphs(span, charMs: _lrc.sweepCharMs);
    if (glyphs.isEmpty) return Text(line.text);
    return ValueListenableBuilder<Duration>(
      valueListenable: _glow,
      builder: (ctx, pos, _) {
        // 逐字高亮速度只在当前行内缩放时间轴：行首是锚点，行切换仍按真实进度。
        final glow = lyricGlowPosition(pos, line.at, widget.lyricGlowSpeed);
        _ensureGlyphStyles(_ink, widget.dark);
        final litStyle = _litGlyphStyle!;
        final unlitStyle = _unlitGlyphStyle!;
        final spans = <InlineSpan>[];
        // 逐字只上色 + 辉光，**不再算任何垂直位移**：整行上下抽动在换行时会
        // 让每一句都「沉一下再弹回来」，长句还会重新折行（Issue #2）。层次
        // 交给外层行级的 AnimatedScale，文字本身纹丝不动。
        for (final g in glyphs) {
          final lit = g.litAt(glow);
          // 两端状态复用同一个 TextStyle 实例，只有正在点亮的 1~2 个字
          // 才新建插值样式 + Shadow 列表。
          final style = lit >= 1.0
              ? litStyle
              : lit <= 0.0
                  ? unlitStyle
                  : TextStyle(
                      color: _glyphColor(g, glow),
                      // 辉光只挂在唱到的字上：没唱的字加影子就是一圈脏边。
                      shadows: lyricGlyphGlow(lit, _ink, dark: widget.dark),
                    );
          spans.add(TextSpan(text: g.ch, style: style));
        }
        final text = Text.rich(TextSpan(children: spans));
        // 减动态：横向扫光遮罩也归零，只留「渐亮」这条信息通道。
        final reduced = MediaQuery.disableAnimationsOf(ctx);

        // 正在唱的那个字（0 < lit < 1）：用一层横向 ShaderMask 把「已经唱过
        // 的左半」和「还没唱到的右半」用柔和羽化分开，整行从左到右平滑扫亮。
        // span 仍逐字带各自的 TextSpan.color —— 颜色信息完整保留（单测读色不
        // 受影响），遮罩只作用在渲染像素上。
        Widget result = text;
        if (!reduced) {
          var sweepEdge = 1.0;
          // 遮罩边缘必须是**整行**的横向百分比，而不是当前那个字自己的
          // litAt()（0..1）。以前直接拿它当整行位置：每开唱一个新字，新字的
          // lit 从 0 起跳，边缘一下缩到行首，把已经唱过的整行用 dstIn 压到
          // 20% —— 表现就是「每个音节开始时整句闪一下」。
          for (var i = 0; i < glyphs.length; i++) {
            final lit = glyphs[i].litAt(glow);
            if (lit > 0 && lit < 1) {
              sweepEdge = lyricWordSweepStop((i + lit) / glyphs.length);
              break;
            }
          }
          if (sweepEdge < 1.0) {
            const feather = 0.08;
            final left = (sweepEdge - feather).clamp(0.0, 1.0).toDouble();
            final right = (sweepEdge + feather).clamp(0.0, 1.0).toDouble();
            final activeFontSize =
                DefaultTextStyle.of(ctx).style.fontSize ?? _mainSize;
            final hasExplicitBreak = line.text.contains('\n');
            result = ShaderMask(
              key: const ValueKey<String>('lyric-word-sweep'),
              shaderCallback: (rect) {
                // 折行多行歌词不能用一整块水平梯度裁切：唱到第二行前半时，
                // 第一行右侧已唱完的字会被误压回 0x33 透明；此时交由逐字
                // TextSpan 颜色 + 辉光精确推进，遮罩退化为恒等白底。
                final isMultiLine =
                    hasExplicitBreak || rect.height > activeFontSize * 1.85;
                if (isMultiLine) {
                  return const LinearGradient(
                    colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
                  ).createShader(rect);
                }
                return LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  stops: <double>[0.0, left, right, 1.0],
                  // dstIn 下只有 alpha 起作用：亮区=1、暗区=一个很低的底，
                  // 字本身的 TextSpan.color 决定明暗，遮罩只负责扫过的边界。
                  colors: <Color>[
                    const Color(0xFFFFFFFF),
                    const Color(0xFFFFFFFF),
                    const Color(0x33FFFFFF),
                    const Color(0x33FFFFFF),
                  ],
                ).createShader(rect);
              },
              blendMode: BlendMode.dstIn,
              child: result,
            );
          }
        }
        if (reduced) return result;
        // 零位移的定位标记：老单测靠它确认「当前行走了逐字路径」。名字里的
        // lift 是历史包袱，这里**没有任何 Transform.translate**。
        return KeyedSubtree(key: kLyricGlyphLiftKey, child: result);
      },
    );
  }

  /// 背景和声那一行小字（当前行按和声**自己**的时间戳逐字点亮）。
  ///
  /// [offset] 是这一行相对当前行的有符号距离。非当前行默认 softly tucked
  /// （0.90 缩放 / 0.72 不透明度）；当前行与紧邻的 ±1 行平滑展开到 1.0 ——
  /// 和声在它该被听到时自然地「浮上来」，而不是一直抢读秒。
  Widget _bgLineBody(
    LyricLine bg,
    bool cur,
    double dim,
    Duration span,
    TextAlign align, {
    int offset = 0,
  }) {
    final parts = _bgParts(bg.text);
    final body = parts.body.trim();
    if (body.isEmpty) return const SizedBox.shrink();
    final style = _bgStyle(cur, dim);
    Widget content;
    if (!cur) {
      content = Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          '${parts.open}$body${parts.close}',
          textAlign: align,
          style: style,
        ),
      );
    } else {
      final glyphs = bg.hasWords
          ? bg.glyphs
          : bg.sweepGlyphs(span, charMs: _lrc.sweepCharMs);
      if (glyphs.isEmpty) {
        content = Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            '${parts.open}$body${parts.close}',
            textAlign: align,
            style: style,
          ),
        );
      } else {
        content = Padding(
          padding: const EdgeInsets.only(top: 2),
          child: ValueListenableBuilder<Duration>(
            valueListenable: _glow,
            builder: (ctx, pos, _) {
              final glow = lyricGlowPosition(pos, bg.at, widget.lyricGlowSpeed);
              return Text.rich(
                TextSpan(
                  children: <InlineSpan>[
                    TextSpan(text: parts.open, style: style),
                    for (final g in glyphs)
                      TextSpan(
                        text: g.ch,
                        style: style.copyWith(
                          color: _ink.withValues(alpha: _bgGlyphAlpha(g, glow)),
                        ),
                      ),
                    TextSpan(text: parts.close, style: style),
                  ],
                ),
                textAlign: align,
              );
            },
          ),
        );
      }
    }
    // 当前行或紧邻行展开；更远的行 softly tucked。reduced motion 时
    // duration = 0 → 直接落到终态，不挂动画、不改文本可见性。
    final expanded = cur || offset.abs() <= 1;
    return AnimatedOpacity(
      opacity: expanded ? 1.0 : 0.72,
      duration: Motion.of(context, Motion.base),
      curve: Curves.easeOut,
      child: AnimatedScale(
        scale: expanded ? 1.0 : 0.90,
        duration: Motion.of(context, Motion.base),
        curve: Curves.easeOut,
        alignment: Alignment.center,
        child: content,
      ),
    );
  }

  /// 和声字在 [pos] 时刻的透明度：从 [_bgDimAlpha] 渐亮到 0.80 —— 顶不满，
  /// 它永远比主唱低一档。
  double _bgGlyphAlpha(LyricGlyph g, Duration pos) {
    final lit = g.litAt(pos);
    if (lit <= 0) return _bgDimAlpha;
    if (lit >= 1) return 0.80;
    return _bgDimAlpha + (0.80 - _bgDimAlpha) * lit;
  }

  Color _glyphColor(LyricGlyph g, Duration pos) {
    final lit = g.litAt(pos);
    if (lit >= 1) return _ink;
    if (lit <= 0) return _ink.withValues(alpha: _dimAlpha);
    return _ink.withValues(alpha: _dimAlpha + (1 - _dimAlpha) * lit);
  }

  /// 用户拖动 → 挂起自动跟随；松手 [AmLayout.lyricFollowResume] 后恢复并回当前行。
  /// 自己发起的 animateTo 通知不带 dragDetails，所以不会被误判成手动滑动。
  bool _onScrollNotification(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _followResume?.cancel();
      _followResume = null;
      if (!_followSuspended) setState(() => _followSuspended = true);
    } else if (n is ScrollEndNotification && _followSuspended) {
      _followResume?.cancel();
      _followResume = Timer(AmLayout.lyricFollowResume, () {
        if (!mounted) return;
        setState(() {
          _followSuspended = false;
        });
        _center(_index);
      });
    }
    return false;
  }

  /// 当前位置是否落在「这一句唱完 → 下一句开口」的长空档里（含前奏）。
  ///
  /// 阈值 10s 照 musly 的间奏判定（首行 > 10s 算前奏、行间 gap > 10s 算间奏）。
  /// 有逐字时间时用真实收尾时间，纯 LRC 只能用行首时间估。
  /// 这一句大概唱到什么时候。有逐字时间就用真值；纯 LRC 只能按字数估
  /// （220ms/字，最少 2s）—— 否则慢歌一句唱十秒也会被判成间奏，
  /// 满屏乱飘呼吸点。
  Duration _sungEnd(int index) {
    final line = _lrc.lines[index];
    if (line.hasWords) return line.endAt;
    final est = Duration(milliseconds: 220 * line.text.runes.length);
    final min = const Duration(seconds: 2);
    return line.at + (est < min ? min : est);
  }

  ({Duration start, Duration end})? _interludeSpan([Duration? position]) {
    if (_lrc.isEmpty) return null;
    const minGap = Duration(seconds: 10);
    final p = position ?? _livePosition;
    if (_index < 0) {
      final first = _lrc.lines.first.at;
      if (first >= minGap && p < first) {
        return (start: Duration.zero, end: first);
      }
      return null;
    }
    if (_index + 1 >= _lrc.lines.length) return null;
    final start = _sungEnd(_index);
    final end = _lrc.lines[_index + 1].at;
    if (end - start < minGap) return null;
    if (p < start || p >= end) return null;
    return (start: start, end: end);
  }

  Widget _lines() {
    return LayoutBuilder(
      builder: (ctx, c) {
        final contentWidth = c.maxWidth - MeiloSkin.pagePad * 2;
        _ensureMeasured(contentWidth, MediaQuery.textScalerOf(ctx));
        // 窄屏（< 400dp）整体降 20% 模糊：行距本来就小，22px 会把邻行糊成一条灰带。
        final narrow = c.maxWidth < AmLayout.lyricNarrowWidth;

        // 上下各留半屏，第一行和最后一行才滚得到正中间；否则末尾几句永远卡在
        // 底部，边唱边往下沉，像没对齐。
        final pad = (c.maxHeight / 2).clamp(0.0, 1000.0);
        _pad = pad;
        // 首帧拿到的视口高度可能还没稳定，focus 会算偏、当前行停不到位；
        // 高度一变就无动画补一次居中（只跳转、不改布局，不会自激）。
        if (_lastViewport != c.maxHeight) {
          _lastViewport = c.maxHeight;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_index >= 0) {
              _center(_index, animate: false);
            } else {
              _restAtHead();
            }
          });
        }

        // 上下淡出对齐 MeiloX AppleMusicPlayer.kt：
        // 实际传入 topFadeHeight = 100dp、bottomFadeHeight = 0dp。
        // 顶部 100dp 由透明渐变至纯白；底部不设固定渐隐（由 controlsFadeRange
        // 动态接管或自然延伸），避免在 1.0 处被错误裁成透明。
        // 控制区渐隐带：端点公式照抄 `AppleMusicArtworkMotion.kt:50-60`
        //   end   = controlsTop（进度条轨道顶，夹在视口内）
        //   start = end − 视口高 × 0.15
        // 带子固定在这个锚点上：控制区自动隐藏时它既不平移也不取消，落点和
        // 渐隐位置全程一致。上游那套「随收起进度 travel 到视口底」会让当前句
        // 下漂 150dp 左右，看起来像控件一动歌词就跳 —— 这里不跟。
        // 唯一偏离上游的一处：带子末端不抹成 0，而是留 `lyricTailAlpha` 再一路
        // 淡到视口底 —— 否则控制区下面整片空白，收起控制条后屏幕下半屏一个字
        // 都没有（YG：「把虚化直接延伸到底部」）。
        LinearGradient? gradient() {
          double? bandStart;
          double? bandEnd;
          final controlsTop = widget.controlsTop;
          if (controlsTop != null) {
            // 端点公式与 lyricFocusY 共用同一份实现，避免「落点」和「带子」
            // 各算一套、差几 dp 就把当前句喂进带子里。
            final end = controlsTop.clamp(0.0, c.maxHeight);
            bandStart = AmLayout.lyricBandStart(
              height: c.maxHeight,
              bandEnd: end,
            );
            bandEnd = end;
          }
          return AmLayout.lyricFadeGradient(
            height: c.maxHeight,
            topFade: widget.topFade,
            bottomFade: widget.bottomFade,
            bandStart: bandStart,
            bandEnd: bandEnd,
            // 控制区收起后下半屏回到清晰：尾段抬到 0.85，只留一道浅底缘。
            bandTailAlpha:
                widget.controlsVisible ? AmLayout.lyricTailAlpha : 0.85,
          );
        }

        // 设备像素比全列表恒定：在 itemBuilder 外取一次，避免每个可见行、
        // 每帧都沿 InheritedModel 查一次 MediaQuery。
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final dprDivisor = dpr <= 0 ? 1.0 : dpr;
        final list = ListView.builder(
          controller: _scroll,
          scrollCacheExtent: const ScrollCacheExtent.viewport(1.0),
          padding: EdgeInsets.symmetric(
            vertical: pad,
            horizontal: MeiloSkin.pagePad,
          ),
          itemCount: _lrc.lines.length,
          itemBuilder: (ctx, i) {
            final line = _lrc.lines[i];
            final cur = i == _index;
            // 距离当前行的带符号偏移：负数=唱过的行，正数=还没到的行。模糊表
            // 对两个方向不等距（见 AmLayout.lyricBlurPx），所以这里不能取绝对值。
            // 还没到第一句（前奏）时 _index = -1，此时以**首行**为锚：首句清晰、
            // 往后逐行加糊。原来把 offset 一律压成 0，再叠上 blur 的「无当前行
            // 就整页 22px」，前奏一进来整片糊成灰带（YG 2026-11-06 实拍）。
            final anchor = _index < 0 ? 0 : _index;
            final offset = i - anchor;
            final weight = offset.abs().clamp(0, AmLayout.lyricDimCap);
            final dim = (0.44 - 0.10 * (weight - 1))
                .clamp(0.16, 0.44)
                .toDouble();
            // 表里是渲染像素，用 itemBuilder 外缓存的 dpr 折成逻辑像素。
            final blurPx = effectiveLyricBlurPx(
              offset,
              narrow: narrow,
              browsing: _followSuspended,
            );
            final sigma = blurPx / dprDivisor;

            final align = _alignFor(line);
            final span = _spanOf(i);

            Widget body = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedDefaultTextStyle(
                  duration: MeiloSkin.fast,
                  curve: Curves.easeOut,
                  textAlign: align,
                  style: _mainStyle(
                    cur,
                  ).copyWith(color: cur ? _ink : _ink.withValues(alpha: dim)),
                  child: _lineBody(line, cur, span),
                ),
                // 背景和声：主行正文下方、译文上方的小字（TTML 的 x-bg）。
                if (line.bgLines.isNotEmpty)
                  for (final bg in line.bgLines)
                    _bgLineBody(
                      bg,
                      cur,
                      dim,
                      span,
                      align,
                      offset: offset,
                    ),
                // 发音 / 罗马音：紧贴主歌词的精炼副行，译文之上。
                if (widget.showRomaji && (line.romaji ?? '').isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    line.romaji!,
                    textAlign: align,
                    style: _romaStyle(cur, dim),
                  ),
                ],
                if (widget.showTranslation &&
                    line.translation != null &&
                    line.translation!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    line.translation!,
                    textAlign: align,
                    style: _transStyle(cur, dim),
                  ),
                ],
              ],
            );
            // 全屏渐进模糊：所有行统一挂 _LyricBlurLayer（sigma == 0 时内部平滑
            // 过渡至 enabled=false），避免切换浏览态或切行时卸载重建内部子树、
            // 导致 300ms 对焦动画被跳过或字色过渡中断。
            body = _LyricBlurLayer(sigma: sigma, child: body);
            // 行高固定（与当前行无关），所以这里用 SizedBox 而不是
            // AnimatedContainer：换行时不会因为「当前行/非当前行」的高度差
            // 触发一次 220ms 的高度动画 —— 那正是过去整页上下抽动的另一半。
            final row = SizedBox(
              height: _heightFor(i),
              child: ClipRect(
                child: OverflowBox(maxHeight: double.infinity, child: body),
              ),
            );
            // 换行级联：只动 scale（纯绘制、不参与布局），按距离错峰。
            // reduced motion 时整层退化为 child 本身，零动画。
            final cascaded = _LyricsCascadeRow(
              distance: offset,
              current: cur,
              reduced: Motion.reduced(ctx),
              alignment: switch (align) {
                TextAlign.left => Alignment.centerLeft,
                TextAlign.right => Alignment.centerRight,
                _ => Alignment.center,
              },
              child: row,
            );
            // 圆角高光垫在歌词内容背后同级 Stack 槽位中，不包住 cascaded：
            // 高光显隐切换 key 时绝不触发整行歌词卸载重建，行高也完全不变。
            Widget highlightedRow() => Stack(
              fit: StackFit.passthrough,
              children: <Widget>[
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _tapHighlight,
                      builder: (context, _) {
                        final alpha = lyricTapHighlightAlpha(
                          _tapHighlight.value,
                          dark: widget.dark,
                          reduced: Motion.reduced(context),
                        );
                        final highlight =
                            i == _tapHighlightIndex && alpha > 0.001;
                        if (!highlight) return const SizedBox.shrink();
                        return DecoratedBox(
                          key: ValueKey<String>('lyric-tap-highlight-$i'),
                          decoration: BoxDecoration(
                            color: (widget.dark ? Colors.white : Colors.black)
                                .withValues(alpha: alpha),
                            borderRadius: BorderRadius.circular(12),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                cascaded,
              ],
            );

            final seek = widget.onSeek;

            /// MeiloX 歌词行长按复制（LiquidLyricsViews.kt:143/195/238/294）：
            /// 有译文就「原文\n译文」一起进剪贴板，这是抄歌词最常见的诉求。
            void copyLine() {
              final tr = line.translation;
              final body = (tr != null && tr.trim().isNotEmpty)
                  ? '${line.text}\n$tr'
                  : line.text;
              Clipboard.setData(ClipboardData(text: body));
              HapticFeedback.mediumImpact();
              showToast('已复制歌词');
            }

            if (seek == null) {
              // 纯展示场景（听书页 / 不给跳转时）也留长按复制。
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: copyLine,
                child: highlightedRow(),
              );
            }
            // 整行都吃点击（不只是字形那一小块）：行高已经把上下留白算进去，
            // 点空白处等于点了这一行，跟上游「点歌词跳转」的手感一致。
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (cur) {
                  widget.onTap();
                  return;
                }
                _flashTapHighlight(i);
                HapticFeedback.selectionClick();
                // 行首时间是「校正后」的显示时间，播放器要的是原始音频时间。
                final at = line.at - _offsetShift;
                seek(at < Duration.zero ? Duration.zero : at);
              },
              onLongPress: copyLine,
              child: highlightedRow(),
            );
          },
        );

        // 用户拖动歌词 → 挂起自动跟随，松手 2.5s 后恢复（见 _onScrollNotification）。
        Widget content = NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: list,
        );

        final shader = gradient();
        if (shader != null) {
          content = ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => shader.createShader(rect),
            child: content,
          );
        }

        // 语言快捷胶囊：Apple Music iOS 26 的「译 / 音」开关。放在视口右下角、
        // 渐隐带与控制区之上，轻点即切；只在对应内容真的存在时才出现。
        final showTransPill = _lrc.hasTranslation && widget.onToggleTranslation != null;
        final showRomaPill = _lrc.hasRomaji && widget.onToggleRomaji != null;
        if (showTransPill || showRomaPill) {
          // 控制条可见时胶囊必须让开：`controlsTop` 是进度条轨道顶在视口里的 y，
          // 从底边量出它占掉的高度再抬上去。以前写死 bottom: 12，胶囊正好压在
          // 播放/上一首那排按钮上，用户点「译」点到的却是播放键。
          final controlsTop = widget.controlsTop;
          final reserved = controlsTop == null
              ? 0.0
              : (c.maxHeight - controlsTop).clamp(0.0, c.maxHeight);
          final maxBottom = math.max(12.0, c.maxHeight - 40);
          final pillsBottom = (widget.controlsVisible
                  ? math.max(12.0, reserved + 10.0)
                  : 12.0)
              .clamp(12.0, maxBottom)
              .toDouble();
          content = Stack(
            children: [
              content,
              AnimatedPositioned(
                // 控制条随暂停/滚动出现或收起时，胶囊平滑地让开 / 落回原位。
                duration: Motion.fast,
                curve: Curves.easeOut,
                right: MeiloSkin.pagePad,
                bottom: pillsBottom,
                child: Row(
                  key: const ValueKey('lyric-lang-pills'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showTransPill)
                      _LangPill(
                        key: const ValueKey('lyric-pill-trans'),
                        label: '译',
                        active: widget.showTranslation,
                        dark: widget.dark,
                        onTap: widget.onToggleTranslation!,
                      ),
                    if (showTransPill && showRomaPill)
                      const SizedBox(width: 8),
                    if (showRomaPill)
                      _LangPill(
                        key: const ValueKey('lyric-pill-romaji'),
                        label: '音',
                        active: widget.showRomaji,
                        dark: widget.dark,
                        onTap: widget.onToggleRomaji!,
                      ),
                  ],
                ),
              ),
            ],
          );
        }

        // 间奏 / 前奏呼吸点：只有空档够长才画，位置在「当前行正下方 8dp」——
        // 也就是下一句要顶上来的那一格，视觉上不会跟任何文字打架。
        // 订阅实时进度源（positionListenable 优先，否则 _glow），避免宿主不重建时
        // widget.position 冻结导致呼吸点卡死或不出现。
        final ValueListenable<Duration> interludeSource =
            widget.positionListenable ?? _glow;
        final idx = _index >= 0 ? _index : 0;
        final focus = AmLayout.lyricFocusY(
          height: c.maxHeight,
          topFade: widget.topFade,
          controlsTop: widget.controlsTop,
        );
        final dotsTop = (focus + _heightFor(idx) / 2 + 8).clamp(
          0.0,
          c.maxHeight,
        );
        return Stack(
          children: [
            content,
            if (!_followSuspended)
              Positioned(
                left: 0,
                right: 0,
                top: dotsTop,
                child: IgnorePointer(
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: interludeSource,
                    builder: (context, livePos, _) {
                      final gap = _interludeSpan(livePos);
                      if (gap == null) return const SizedBox.shrink();
                      // 用真实播放位置算空档进度，传给 InterludeDots 做「三点依次充能 →
                      // 句前 pop-out」；分母为 0 的极端情况按 0 处理，绝不抛。
                      final spanMicros = (gap.end - gap.start).inMicroseconds;
                      final posMicros = (livePos - gap.start).inMicroseconds;
                      final gapProgress = spanMicros <= 0
                          ? 0.0
                          : (posMicros / spanMicros).clamp(0.0, 1.0).toDouble();
                      return InterludeDots(
                        em: _mainSize,
                        color: _ink,
                        progress: gapProgress,
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
