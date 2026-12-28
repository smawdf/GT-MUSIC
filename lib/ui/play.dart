import 'ios/app_icons.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../core/anim_scope.dart';
import '../core/am_layout.dart';
import '../core/app_colors.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../core/theme_preset.dart';
import '../downloads.dart';
import '../failover.dart';
import '../models.dart';
import '../player.dart';
import '../state.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'failover_sheet.dart';
import 'lyric_settings_sheet.dart';
import 'lyrics_view.dart';
import 'mesh_backdrop.dart';
import 'sheet.dart';
import 'sleep_sheet.dart';
import 'toast.dart';

/// 播放页「渐变」背景档：深灰 → 纯黑，白字照样压得住。
const LinearGradient _playerStageGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: <Color>[Color(0xFF23262B), Color(0xFF000000)],
);

/// 深色播放页里封面占位（未解码完 / 加载失败）时露出的底色。
///
/// 不能交给 CoverArt 的默认占位色：浅色主题下它是 0xFFE8EAF0（几乎纯白），
/// 占满封面位置时整页就多出一大块刺眼白方块 —— 这正是「播放页白得刺眼」
/// 最直接的来源之一。Apple 的 Now Playing 也从不给亮底占位块。
const Color _kCoverPlaceholder = Color(0xFF262A33);

/// 三条内缩线，逐条抄 AppleMusicDimensions.kt：
/// 封面 26（:7 artworkInset）、进度条 26（:8 progressInset）、
/// 标题 / 控制排 / 底部动作条 28（:9 albumInfoInset）。
///
/// 旧版这几条是「由封面占屏宽的比例反推」出来的 —— 换个封面比例，全页的
/// 对齐线就跟着漂一次。源码里它们是三个独立常量，封面只是被这三条线框住的
/// 一块正方形，所以比例这回事退回到 [_cover] 一处。
const double _kArtworkInset = 26;
const double _kProgressInset = 26;
const double _kAlbumInfoInset = 28;

/// 封面圆角 12（AppleMusicPlayer.kt:346 `normalRadius = 12.dp.toPx()`）。
///
/// 不借 MeiloSkin.radiusCover(16)：那一档是 AppShapes.large，属于卡片；
/// 源码播放页的封面是独立的一个 12dp，跟卡片、跟 sheet 都不是同一档。
const double _kArtworkRadius = 12;

/// 全屏沉浸播放页（Now Playing），版式逐条对齐 MeiloX 的 Apple Music 播放页
/// （源码行号见 docs/meilox-src/02-player.md）：
/// - 背景：封面取色场（[_CoverBackdrop]）+ 半档 MeiloSkin.playerScrim + 暗角；
///   纹理亮度按 AlbumTextureProcessor 压到 0.75；「封面环境光」关掉时整页
///   退回纯深色底（MeiloSkin.page(true)），不再取封面色
/// - 顶栏：居中的 36×4 抓手（白 α0.3，距顶 8；源码 :407-417）+ 左上不可见
///   返回热区；倍速缩成右端 32dp 高、白 α0.12 的胶囊
/// - 封面：宽度驱动，边长 min(视口 - 2×26, 可用高度)、圆角 12、elevation 16 的
///   柔和投影（AppleMusicPlayer.kt:346-347）；暂停时收一档到 0.75
///   （AppleMusicArtworkMotion.kt:113；播放中完全静止，无呼吸）
/// - 标题行：书名单行 18/21 Bold 白 + 播讲人 17/21 Normal 白 40%
///   （AppleMusicPlayer.kt:589-594）；右侧两颗 44dp 白 α0.10 实心圆：星标(24) /
///   •••(22)，图标 tint 白 80%（尺寸以实机截图为准，见 _titleAction 注释）
/// - 进度条：容器 20dp、常态 7dp、按下 12dp（spring 0.6/200），已播纯白 /
///   未播白 50%（AppleMusicProgressSlider.kt:111-114/227），中间保留回次胶囊
/// - 控制排：Row 高 84、两端 Spacer 0.4、三颗命中区各 64、图标 44、
///   主键透明底 + 白字形（PlayerControls.kt:61-76）；按下是一圈白 10% 的水洗
///   （进 40ms / 出 300ms，:175-185），prev/next 长按仍是 -15s / +30s
/// - 底部只剩一行五枚 28dp 字形：简介 / 定时关闭 / 音量 / 播放模式 / 队列，
///   整行 α0.5、命中 48（PlayerActionToolbar.kt:102/152/193）。原来分成
///   「工具行 + 动作条」两排，白吃 56dp 竖向空间把封面压到 157dp；合并后
///   那 56dp 全还给封面（360×640 上封面 275dp）。歌词入口不在这排：点封面就是
/// - 点封面切歌词视图（模糊封面铺满 + 歌词），再点回封面；歌词为空时老实写
///   「暂无歌词」（听书源不提供词条；听歌走网易云歌词接口，能拿到整行 LRC）
///
/// 【与源码仍不可复刻的地方】① 背景是 mesh 流体着色器（BHPMesh + 旋转中心
/// 0.2），Flutter 侧没有等价实现，这里用「取色光斑 + 提饱和纹理 + 暗角」
/// 近似；② 源码的唱片信息行带边缘渐隐跑马灯，这里只做两行省略号；
/// ③ 歌词页在源码是独立全屏页（主行 28sp、offset 48dp），这里仍是封面方块
/// 内的两态切换，字号按 28/15 给到；④ 音质胶囊换成回次胶囊（本 App 不分音质档）。
/// - 「•••」仍是 Apple 式**紧凑锚定菜单**（挂在按钮旁、不上浮遮屏），
///   6 行纯动作：跳过片头片尾 › / 播放模式 › / 收藏本回 / 分享本回 /
///   下载本回 / 报告播放问题。选音源已全部交给后台自动调度，故菜单里
///   不再有手选音源。
///
/// 这一版只动视觉与手势层：播放控制、进度、定时、倍速、换源、下拉退出的
/// 语义与旧版逐行一致。
/// 黑幕的历史定标曲线：封面越亮，三段黑幕越重（顶部永远 ≤0.25）。
///
/// 播放页现在统一走 MeiloSkin.playerScrim（皮肤的数值来源），这条曲线留在这里
/// 是因为 test/play_scrim_test.dart 钉住了它的端点与单调性 —— 它是「别再
/// 把封面压死」这件事的记录，真要回到亮度自适应就是它。
///
/// 【为什么从「压暗封面」改成「只压文字区」】
/// 旧背景是封面去饱和 30% + 亮度打 0.62 折，再叠 52.5% / 60% / 77% 三层黑幕。
/// 两层压暗是相乘的：浅色书封合成后顶部只剩约 10% 亮度、色度几乎归零 ——
/// 屏幕上那块「中性黑」不是设计稿，是算术结果，封面的琥珀/暖木色全被吃掉了。
///
/// 现在背景改由 [ _CoverBackdrop ] 用封面取色画一片**彩色的场**（提饱和，
/// 不再压暗），黑幕只负责把文字与控件从场里托出来：
/// 顶部几乎通透（0.06–0.20），中部保持（0.10–0.26），底部控制区才压到
/// 0.44–0.64。白字对场上最亮处仍 ≥ 8:1，而封面色相第一次真正出现在页面上。
///
/// 放在顶层而不是 State 里：它是个纯函数，测试要能直接调 —— 只能靠
/// 截图肉眼比对「浅色封面这次压暗了没有」的测试等于没有。
List<double> playScrimAlphas(double luminance) {
  final k = (luminance / 0.62).clamp(0.0, 1.0);
  return [0.06 + 0.14 * k, 0.10 + 0.16 * k, 0.44 + 0.20 * k];
}

/// 播放页背景的**底色**：主色相，暗色 饱和 0.30 / 亮度 0.10，浅色 饱和 0.20 /
/// 亮度 0.58（_CoverBackdrop 第一层）。
///
/// 展开动画在容器之外要「接管背景」时必须是这一块色 —— 用纯黑会在 p→1 的
/// 瞬间露出色差，用纸面白则整页白字先消失一帧。取值与 [_CoverBackdrop]
/// 第一层同一个公式，改那边就得改这里（test/player_sheet_test.dart 钉住关系）。
///
/// [dark] 必须跟着播放页自身主题走：音乐模式的播放页浅色下底图是「封面提白」
/// 的亮场（实测中位亮度 ~130），暗色下是「封面压黑」的暗场（~20）。早先这里
/// 恒用暗色那一档，浅色主题下展开/收起的中段就是一块近黑色先铺满整屏再退场
/// —— 用户说的「展开和回缩会黑屏」正是这一条。
Color playerBackdropColor(CoverPalette palette, {bool dark = true}) {
  final seed = palette.accent2 ?? palette.accent;
  return HSLColor.fromAHSL(
    1,
    HSLColor.fromColor(seed).hue % 360,
    dark ? 0.30 : 0.20,
    dark ? 0.10 : 0.58,
  ).toColor();
}

/// 播放页「封面渐变」档：拿封面取到的两族色相，做成一条顶亮底黑的竖向渐变。
/// 色相来自封面（换歌会跟着换），亮度压到 0.20 / 0.12，白字对最亮处仍够对比。
LinearGradient playerCoverGradient(CoverPalette palette) {
  final seedA = palette.accent2 ?? palette.accent;
  final seedB = palette.accent3 ?? palette.accent;
  Color tone(double hue, double s, double l) =>
      HSLColor.fromAHSL(1, hue, s, l).toColor();
  final double hueA = HSLColor.fromColor(seedA).hue % 360;
  final double hueB = HSLColor.fromColor(seedB).hue % 360;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[
      tone(hueA, 0.42, 0.20),
      tone(hueB, 0.50, 0.12),
      const Color(0xFF000000),
    ],
    stops: const <double>[0.0, 0.55, 1.0],
  );
}

class PlayView extends StatefulWidget {
  final AppState state;
  final PlayerService player;
  final CoverPalette palette;
  final VoidCallback onOpenEpisodes;
  final VoidCallback onClose;

  /// 是否自己接管系统返回键。Shell 里所有覆盖层挂在同一条路由上，返回键
  /// 只能由 Shell 一处收口（否则一次返回会同时关掉两层），那里传 false。
  /// 单独 pump 这个页面的测试/外部使用保持默认 true，行为不变。
  final bool handleSystemBack;

  /// 时间行「预计播完 23:40」用的时钟。只在测试里替换；线上就是
  /// [DateTime.now]，所以默认留空。
  final DateTime Function()? clock;

  /// 跨源兜底（「换源试试」）的搜索器。同样只在测试里替换；线上留空，
  /// 由抽屉现场建一套真实目录并在关掉时释放。
  final FailoverSearch? failoverSearch;

  /// 下载器。菜单里的「下载本回」走它的单集通道；为 null（单独 pump 这个
  /// 页面的测试）时那一项置灰，不假装能下。
  final DownloadManager? downloads;

  /// 红心写回网易云账号。参数是（网易云 trackId, 是否红心）；为 null 时
  /// 菜单里那一项不出现（听书、非网易云音源本来也没有这个动作）。
  final Future<String> Function(int trackId, bool like)? onLikeSong;

  /// Shell 驱动的手势收起回调（与音乐播放页 NowPlaying 同名）。只挂在顶栏
  /// 抓手与顶部安全区那一小条上，不与正文/进度条的滚动抢手势；不传时页面
  /// 维持自己的整页下拉退出（见 [_onPullStart]），单独 pump 的测试行为不变。
  final GestureDragStartCallback? onSheetDragStart;
  final GestureDragUpdateCallback? onSheetDragUpdate;
  final GestureDragEndCallback? onSheetDragEnd;
  final VoidCallback? onSheetDragCancel;

  const PlayView({
    super.key,
    required this.state,
    required this.player,
    required this.palette,
    required this.onOpenEpisodes,
    required this.onClose,
    this.handleSystemBack = true,
    this.clock,
    this.failoverSearch,
    this.downloads,
    this.onLikeSong,
    this.onSheetDragStart,
    this.onSheetDragUpdate,
    this.onSheetDragEnd,
    this.onSheetDragCancel,
  });

  @override
  State<PlayView> createState() => _PlayViewState();
}

class _PlayViewState extends State<PlayView> with TickerProviderStateMixin {
  /// 强调色跟随皮肤。
  ///
  /// **固定按暗场解析**：这一页从封面到工具行都是墨底，强调色要么压在深色
  /// 背景上、要么当作实心按键的底色（字色再由 `MeiloAccent.content` 反推）。
  /// 早先按 `iosAccent(context)` 走的是 App 主题的明暗：浅色主题下拿到的是
  /// 给白纸底校正过的深红，拿它当实心键底色 + 白字 = 白底白字；反过来暗色
  /// 主题配深红底也会糊成一片。主题只决定「这一页之外」的抽屉，不决定舞台。
  Color get _accent =>
      SkinScope.maybeOf(context)?.accentFor(true) ??
      MeiloAccent.defaultSeed(true);

  /// 当前这一回的网易云 trackId（`wy:12345` → 12345）。听书与其它音源回 null：
  /// 红心是网易云账号的动作，别家的歌写不进去，菜单里就不出现。
  int? get _neteaseTrackId {
    final rid = _st.episode(_st.bookId, _st.epIndex)?.rid ?? '';
    if (!rid.startsWith('wy:')) return null;
    return int.tryParse(rid.substring(3));
  }

  /// 播放页图标的墨量：工具行退到背景层。
  ///
  /// 只压不透明度、不换灰值：这一页的底是模糊封面叠黑幕，亮度随封面走，
  /// 白 + alpha 才会跟背景自然融合。0.62 的白落在典型暗场（#1A1A1A 上下）
  /// 仍有约 7:1 对比度，远在可读线之上，退后的是权重而不是可用性。
  static const double _inkUtility = 0.62;

  /// 播放键与进度条共用的中性灰（#B3B3B3）。这两样原本是纯白，在暗场上
  /// 太刺眼；压成同一支灰之后画面视线回到封面和标题上。
  static const Color _kControlGrey = Color(0xFFB3B3B3);

  /// Apple 的暂停反馈：封面收一档，一次性过渡，播放中静止不动。
  ///
  /// 0.75 是源码 AppleMusic 风格的那一档（AppleMusicArtworkMotion.kt:113；
  /// 其它风格才是 0.9）。收缩同时投影跟着按比例减弱（:123）。
  static const double _artScalePlaying = 1.0;
  static const double _artScalePaused = 0.75;
  static const Duration _artScaleDuration = Duration(milliseconds: 420);

  /// 全局字间距（绝对值 sp，默认 0.7）。build 里从 SkinScope 取一次，
  /// 供本页所有 [MeiloType.style] 用 —— 皮肤里的滑杆是绝对 sp 值。
  double _tracking = MeiloType.defaultTracking;

  static const List<double> _speeds = [0.5, 1.0, 1.25, 1.5, 2.0];

  static const Color _menuColor = Color(0xF21C1C1E);

  final GlobalKey _moreKey = GlobalKey();

  /// 拖动进度条时的临时值（松手前不让位置流抢旋钮）。
  double? _dragValue;

  /// 封面 / 歌词两态。纯视觉层：不碰播放器，切集、切歌都不强制退回封面。
  bool _showLyrics = false;

  /// 音量面板是否展开。点底部工具行的音量图标切换。
  ///
  /// 这一槽位原本只有 0/1 的静音开关，可 state.markVolume 与
  /// player.setVolume 一直是完整的 0..1 通道 —— 滑杆是在「改成纯字形
  /// 图标」那一版里掉的，这里补回来。
  bool _showVolume = false;

  /// 静音前的音量，静音键再点一下按它还原。
  double _lastVolume = 1.0;

  /// 时间行右端显示什么：`false` = 「-剩余」，`true` = 「预计播完的钟点」。
  ///
  /// 睡前听书时人问的是「还剩多久」和「几点能完」，不是「一共多长」——两种
  /// 都摆上去会挤掉中间的回次胶囊，所以点一下时间行就地互换。默认留在剩余
  /// 时长：那是不用换算就能读的一档。
  bool _endClock = false;

  /// 整页下拉退出用的位移控制器：值 0..1 = 当前被拉下多少个屏高。
  ///
  /// 【为什么上次会「卡」】上一版在 onVerticalDragUpdate 里 setState 改位移，
  /// 每帧重建整棵播放页 —— 这一页顶着一层 44 sigma 的封面模糊、还有进度条
  /// 与三个滑杆面板，手指一动就整页重排重绘，观感就是「跟着走但一顿一顿」。
  /// 这一版把位移收敛到一个 controller：拖动期间只经过 [AnimatedBuilder] 的
  /// Transform，子树被 RepaintBoundary 缓存、零重建；也绝不用 Opacity（那会
  /// 强制整页离屏合成），退场遮罩用一层普通 ColoredBox 压低亮度就够了。
  late final AnimationController _pullCtl = AnimationController(
    vsync: this,
    duration: Motion.base,
  );

  /// 拖动起点处已有的位移（拉半截又接着拉时用），单位：屏高。
  double _pullBase = 0;
  double _pullStartY = 0;

  /// 已经判定要退出，退场动画正在跑。
  ///
  /// 这期间必须把新的拖动挡回去：手指再碰一下屏就会走到 [_onPullStart] 里的
  /// `_pullCtl.stop()`，把 onClose 还没发出去的这一次退出直接掐掉 —— 表现
  /// 就是「拉到底、松手、页面弹回来、死活退不出去」。
  bool _closing = false;

  /// 当前视口高度，供拖动换算位移；build 里更新，拖动回调直接读。
  double _viewportHeight = 640;

  AppState get _st => widget.state;
  PlayerService get _pl => widget.player;

  static String fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  DateTime _now() => (widget.clock ?? DateTime.now)();

  /// 时间行右端那一段文字。
  ///
  /// 跨过零点写「明 00:12」而不是「完 00:12」—— 夜里定时听书时，用户分不清
  /// 那是今晚还是明晚。
  String _rightTimeLabel(Duration remaining) {
    if (!_endClock) return '-${fmt(remaining)}';
    final now = _now();
    final end = now.add(remaining);
    final hh = end.hour.toString().padLeft(2, '0');
    final mm = end.minute.toString().padLeft(2, '0');
    return end.day == now.day ? '完 $hh:$mm' : '明 $hh:$mm';
  }

  // ── 下拉退出 ───────────────────────────────────────────────────────────
  //
  // 整页往下拉、松手过阈值就收起。位移只写 [_pullCtl]（build 里由
  // AnimatedBuilder 消费），所以拖动期间**没有 setState、没有子树重建**。

  void _onPullStart(DragStartDetails d) {
    if (_closing) return;
    _pullStartY = d.globalPosition.dy;
    _pullBase = _pullCtl.value;
    _pullCtl.stop();
  }

  void _onPullUpdate(DragUpdateDetails d) {
    if (_closing) return;
    final dy = d.globalPosition.dy - _pullStartY;
    // 只认往下拉：往上推不把页面顶出去，也不跟进度条/列表抢手势。
    if (dy <= 0 && _pullBase == 0) return;
    final h = _viewportHeight <= 0 ? 640.0 : _viewportHeight;
    _pullCtl.value = ((_pullBase * h + dy) / h).clamp(0.0, 1.0);
  }

  void _onPullEnd(DragEndDetails d) {
    // 已经开始退场：手指离开时还会再走一次这里，不挡住就会发第二次 onClose
    // （外壳那边已经是空栈，第二次直接作用到「退出 App」上）。
    if (_closing) return;
    final h = _viewportHeight <= 0 ? 640.0 : _viewportHeight;
    final v = d.velocity.pixelsPerSecond.dy;
    // Apple 动量投影：结合当前位置与松手初速预测惯性落点，超过屏高 18% 即关闭。
    final projectedY = _pullCtl.value * h + Motion.projectMomentum(v);
    final past = projectedY > h * 0.18;
    final vNorm = (v / h).clamp(-8.0, 8.0);
    if (v > 700 || past) {
      HapticFeedback.mediumImpact();
      _closing = true;
      // whenCompleteOrCancel，不是 whenComplete：退场动画随时可能被
      // dispose 或外部的 stop() 打断，那时动画 future 以 TickerCanceled
      // 结束 —— 推出请求必须无论如何都发出去。
      final dismissSpring = Motion.spring(response: 0.26, dampingRatio: 1.0);
      _pullCtl
          .animateWith(
            SpringSimulation(
              dismissSpring,
              _pullCtl.value,
              1.0,
              math.max(vNorm, 1.5),
              snapToEnd: true,
            ),
          )
          .whenCompleteOrCancel(() {
            if (mounted) widget.onClose();
          });
      return;
    }
    _pullBase = 0;
    final returnSpring = Motion.spring(response: 0.34, dampingRatio: 0.92);
    _pullCtl.animateWith(
      SpringSimulation(
        returnSpring,
        _pullCtl.value,
        0.0,
        vNorm,
        snapToEnd: true,
      ),
    );
  }

  void _onPullCancel() {
    if (_closing) return;
    _pullBase = 0;
    if (_pullCtl.value <= 0.0001) return;
    final returnSpring = Motion.spring(response: 0.34, dampingRatio: 0.92);
    _pullCtl.animateWith(
      SpringSimulation(
        returnSpring,
        _pullCtl.value,
        0.0,
        0.0,
        snapToEnd: true,
      ),
    );
  }

  /// 进度条粗细（7 ↔ 12dp）。源码用 spring(dampingRatio 0.6, stiffness 200)
  /// 过渡（AppleMusicProgressSlider.kt:111-114），这里用同一组参数的
  /// SpringSimulation 驱动一个 unbounded controller —— 按下去是「弹」到 12，
  /// 不是线性涨。
  late final AnimationController _trackCtl = AnimationController.unbounded(
    vsync: this,
    value: _kTrackIdle,
  );

  static const double _kTrackIdle = 7;
  static const double _kTrackPressed = 12;

  static final SpringDescription _kTrackSpring = SpringDescription(
    // 质量 1、刚度 200、阻尼比 0.6 → 阻尼系数 = 0.6 × 2√200 ≈ 16.97。
    mass: 1,
    stiffness: 200,
    damping: 0.6 * 2 * math.sqrt(200),
  );

  void _animateTrack(double target) {
    _trackCtl.animateWith(
      SpringSimulation(_kTrackSpring, _trackCtl.value, target, 0),
    );
  }

  @override
  void dispose() {
    _pullCtl.dispose();
    _trackCtl.dispose();
    super.dispose();
  }

  static String speedLabel(double v) {
    final t = v.toStringAsFixed(2);
    final trimmed = t.endsWith('0') ? t.substring(0, t.length - 1) : t;
    return '${trimmed}x';
  }

  static const List<ui.FontFeature> _tabular = [
    ui.FontFeature.tabularFigures(),
  ];

  // ── 交互 ───────────────────────────────────────────────────────────────

  void _toggle() {
    HapticFeedback.lightImpact();
    widget.player.toggle();
  }

  void _cycleSpeed() {
    final i = _speeds.indexOf(_st.speed);
    final next = _speeds[(i < 0 ? 1 : i + 1) % _speeds.length];
    HapticFeedback.selectionClick();
    widget.player.setSpeed(next);
    showToast('倍速播放：${speedLabel(next)}');
  }

  /// 点封面进歌词视图，再点回封面。
  ///
  /// 只切一个 bool —— 歌词视图与封面视图共用同一套进度条/控制排/工具行，
  /// 换的只是中间那块主角位。
  void _toggleLyrics() {
    HapticFeedback.selectionClick();
    setState(() => _showLyrics = !_showLyrics);
  }

  /// 播放模式：源码那颗键是**三态循环**（PlayerActionToolbar.kt:112-116
  /// 依次 repeat / repeat.1 / shuffle），点一下进一档。
  ///
  /// 语义仍走 PlayerService 现成的 mode 字段，与「••• → 播放模式」同一份，
  /// 不另开状态；cycleMode 自己不 notify，所以这里补一次 setState。
  void _cyclePlayMode() {
    HapticFeedback.selectionClick();
    _pl.cycleMode();
    setState(() {});
    showToast('播放模式：${_pl.modeLabel}');
  }

  /// 全页黑幕：MeiloSkin.playerScrim 每段 alpha 折半。
  ///
  /// 源码播放页根本没有 scrim —— 可读性是「纹理亮度 ×0.75 + shader 暗角
  /// + 标题投影」三道叠出来的（docs/meilox-src/02-player.md §8）。我们仍然
  /// 要一层保底黑（_CoverBackdrop 的色斑在某些封面上会偏亮），但按半档用：
  /// 原值 0.4/0.6/0.8 压上去，封面色相就彻底没了。
  static LinearGradient _scrim() {
    final g = MeiloSkin.playerScrim;
    return LinearGradient(
      begin: g.begin,
      end: g.end,
      colors: [for (final c in g.colors) c.withValues(alpha: c.a * 0.5)],
      stops: g.stops,
    );
  }

  /// 定时关闭：弹出选择表，点哪条就是哪条 —— 不再盲点循环。
  Future<void> _showSleepSheet() async {
    final picked = await showSleepSheet(
      context: context,
      minutes: _st.sleepMinutes,
    );
    if (picked == null) return;
    widget.player.setSleep(picked);
    showToast(picked == 0 ? '已关闭定时睡眠' : '定时关闭：$picked 分钟后停止');
  }

  Future<void> _seekBy(Duration delta) async {
    final d = _st.duration > Duration.zero
        ? _st.duration
        : const Duration(seconds: kEpisodeEstimateSeconds);
    var t = _st.position + delta;
    if (t < Duration.zero) t = Duration.zero;
    if (t > d) t = d;
    await _pl.seek(t);
    showToast(delta.isNegative ? '快退 15 秒' : '快进 30 秒');
  }

  /// 简介：和「选集 / 定时」同一个框 —— 同一个高度基线、同一块底衬、同一条抓手。
  ///
  /// 以前这里是内容撑多高就多高，文案短的时候只有两行，跟旁边两个表一比就像
  /// 少画了一块。现在固定成 [playerSheetHeight]，短文案也照样是那个盒子，
  /// 长文案在盒子内部滚，不再顶到屏幕一半。
  void _showIntro() {
    final meta = _st.metaOf(_st.bookId);
    final book = _st.book(_st.bookId);
    final desc = meta.desc.trim();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      isScrollControlled: true,
      useRootNavigator: false,
      builder: (ctx) {
        // 抽屉的明暗**由抽屉自己定**，不能沿用「播放页是暗场」的假设：
        // 浅色主题下 SheetPlate 是亮纸底，标题却还写着 Colors.white —— 白字
        // 压白底，整张简介表只剩抓手看得见。
        final dark = iosIsDark(ctx);
        return Theme(
          data: sheetTheme(dark),
          child: SizedBox(
            height: playerSheetHeight(ctx),
            // 底表跟应用主题走：这一页的深色只属于舞台，不属于抽屉。
            child: SheetPlate(
              dark: dark,
              child: SafeArea(
                top: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SheetGrip(dark: dark),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 2, 24, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            meta.title.isEmpty ? '简介' : meta.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            // 20 → MeiloSkin.section（与 title3 同号）。字重仍留 w800：
                            // 这张 sheet 的标题没有分隔线托底，靠字重压住上沿。
                            style: MeiloType.style(
                              size: MeiloSkin.section,
                              weight: FontWeight.w800,
                              color: MeiloSkin.text(dark),
                              tracking: _tracking,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            [
                              if (meta.artist.isNotEmpty) meta.artist,
                              if (book != null) '共 ${book.total} 回',
                              if (meta.category.isNotEmpty) meta.category,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            // 14 → 15（bodyMedium）；white54 换成皮肤的次级墨 ——
                            // 深浅两档都由 [dark] 决定，不再自己调 α。
                            style: MeiloType.style(
                              size: MeiloSkin.body,
                              color: MeiloSkin.sub(dark),
                              tracking: _tracking,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                        child: Text(
                          desc.isEmpty ? '这本书暂时没有简介。' : desc,
                          // 行高仍是 1.65 倍（15 × 1.65 = 24.75）：MeiloType.style 吃的是
                          // 绝对行高，疏排是这段长文可读性的来源，不跟着字号缩水。
                          style: MeiloType.style(
                            size: MeiloSkin.body,
                            lineHeight: 24.75,
                            color: MeiloSkin.sub(dark),
                            tracking: _tracking,
                          ),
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

  // ── ••• 锚定菜单 ───────────────────────────────────────────────────────

  RelativeRect _menuAnchor() {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final box = _moreKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null) return const RelativeRect.fromLTRB(0, 0, 0, 0);
    if (box == null) {
      return RelativeRect.fromLTRB(overlay.size.width - 16, 56, 0, 0);
    }
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    return RelativeRect.fromRect(
      Rect.fromLTWH(origin.dx, origin.dy, box.size.width, box.size.height),
      Offset.zero & overlay.size,
    );
  }

  PopupMenuItem<String> _menuItem({
    required String value,
    required IconData icon,
    required String label,
    bool chevron = false,
    bool checked = false,
    bool dim = false,
  }) {
    return PopupMenuItem<String>(
      value: value,
      height: 46,
      child: Row(
        children: [
          Icon(icon, size: 18, color: dim ? Colors.white38 : Colors.white70),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              // 16 → 17（titleMedium）：iOS 菜单项就是 17，与设置页的行标题同号。
              style: MeiloType.style(
                size: MeiloSkin.title,
                color: dim ? MeiloSkin.sub(true) : MeiloSkin.text(true),
                tracking: _tracking,
              ),
            ),
          ),
          if (checked)
            const Icon(AppIcons.check, size: 18, color: Colors.white)
          else if (chevron)
            const Icon(AppIcons.chevronRight, size: 18, color: Colors.white38),
        ],
      ),
    );
  }

  Future<void> _showMoreMenu() async {
    HapticFeedback.lightImpact();
    final rect = _menuAnchor();
    final faved = _st.faved;
    final sel = await showMenu<String>(
      context: context,
      position: rect,
      requestFocus: false,
      color: _menuColor,
      elevation: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: [
        _menuItem(
          value: 'skip',
          icon: AppIcons.fastForward,
          label: '跳过片头片尾',
          chevron: true,
        ),
        _menuItem(
          value: 'mode',
          icon: AppIcons.repeat,
          label: '播放模式',
          chevron: true,
        ),
        _menuItem(
          value: 'lyrics',
          icon: AppIcons.lyrics,
          label: '歌词显示',
          chevron: true,
        ),
        _menuItem(
          value: 'fav',
          // 星=「收藏图书」（与播放页标题行那颗星同一套），心=「红心到网易云」。
          // 早先两项都是心形，菜单里并排两行长得一模一样，只能靠字分辨。
          icon: faved ? AppIcons.favoriteFilled : AppIcons.favorite,
          label: faved ? '已收藏' : '收藏图书',
          checked: faved,
        ),
        if (_neteaseTrackId != null)
          _menuItem(
            value: 'like',
            icon: AppIcons.heartOutline,
            label: '红心到网易云',
            dim: widget.onLikeSong == null,
          ),
        _menuItem(value: 'share', icon: AppIcons.share, label: '分享本回'),
        _menuItem(
          value: 'download',
          icon: AppIcons.restore,
          label: '下载本回',
          dim: widget.downloads == null,
        ),
        _menuItem(value: 'report', icon: AppIcons.flag, label: '报告播放问题'),
      ],
    );
    if (!mounted || sel == null) return;
    switch (sel) {
      case 'skip':
        await _showSkipMenu(rect);
      case 'mode':
        await _showModeMenu(rect);
      case 'lyrics':
        await showLyricSettingsSheet(
          context: context,
          state: _st,
          rid: _st.episode(_st.bookId, _st.epIndex)?.rid ?? '',
          dark: MeiloSkin.sheetDark(context),
        );
      case 'fav':
        HapticFeedback.mediumImpact();
        _st.toggleFav();
        // 这一份收藏在书库里就叫「收藏」，两处用同一套说法。
        showToast(_st.faved ? '已加到「收藏」' : '已移出「收藏」');
      case 'like':
        final trackId = _neteaseTrackId;
        final like = widget.onLikeSong;
        if (trackId == null || like == null) {
          showToast('这首歌还写不回账号');
          break;
        }
        HapticFeedback.mediumImpact();
        final hint = await like(trackId, true);
        showToast(hint);
      case 'share':
        final ep = _st.episode(_st.bookId, _st.epIndex);
        final meta = _st.metaOf(_st.bookId);
        await Clipboard.setData(
          ClipboardData(
            text:
                '${meta.title} · ${ep?.displayTitle ?? ''}'
                '（${meta.artist} 评书）—— 我在 GT Listen 听的。',
          ),
        );
        showToast('分享文案已复制到剪贴板');
      case 'download':
        final dl = widget.downloads;
        final ep = _st.episode(_st.bookId, _st.epIndex);
        if (dl == null || ep == null || _st.bookId.isEmpty) {
          showToast('这一回暂时没有可下载的地址');
          break;
        }
        if (await dl.episodeCached(_st.bookId, ep.rid)) {
          showToast('这一回已经在本地了');
          break;
        }
        HapticFeedback.mediumImpact();
        unawaited(
          dl.startSingle(
            bookId: _st.bookId,
            rid: ep.rid,
            title: ep.displayTitle,
          ),
        );
        showToast('开始下载：${ep.displayTitle}');
      case 'report':
        await Clipboard.setData(ClipboardData(text: _reportText()));
        showToast('播放问题报告已复制到剪贴板');
    }
  }

  Future<void> _showSkipMenu(RelativeRect rect) async {
    final sel = await showMenu<String>(
      context: context,
      position: rect,
      requestFocus: false,
      color: _menuColor,
      elevation: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: [
        _menuItem(
          value: 'intro',
          icon: _st.skipIntro ? AppIcons.checkbox : AppIcons.checkboxBlank,
          label: '跳过片头 15 秒',
          checked: _st.skipIntro,
        ),
        _menuItem(
          value: 'outro',
          icon: _st.skipOutro ? AppIcons.checkbox : AppIcons.checkboxBlank,
          label: '跳过片尾 20 秒',
          checked: _st.skipOutro,
        ),
      ],
    );
    if (!mounted || sel == null) return;
    if (sel == 'intro') {
      _st.toggleSkipIntro();
      showToast(_st.skipIntro ? '已开启：跳过片头 15 秒' : '已关闭：跳过片头');
    } else {
      _st.toggleSkipOutro();
      showToast(_st.skipOutro ? '已开启：跳过片尾 20 秒' : '已关闭：跳过片尾');
    }
  }

  Future<void> _showModeMenu(RelativeRect rect) async {
    final sel = await showMenu<String>(
      context: context,
      position: rect,
      requestFocus: false,
      color: _menuColor,
      elevation: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: [
        _menuItem(
          value: 'all',
          icon: AppIcons.playlistPlay,
          label: '顺序连播全集',
          checked: _pl.mode == 'all',
        ),
        _menuItem(
          value: 'one',
          icon: AppIcons.repeatOne,
          label: '单回循环',
          checked: _pl.mode == 'one',
        ),
        _menuItem(
          value: 'shuffle',
          icon: AppIcons.shuffle,
          label: '随机播放',
          checked: _pl.mode == 'shuffle',
        ),
      ],
    );
    if (!mounted || sel == null) return;
    _pl.setMode(sel);
    setState(() {});
    showToast('播放模式：${_pl.modeLabel}');
  }

  String _reportText() {
    final meta = _st.metaOf(_st.bookId);
    final ep = _st.episode(_st.bookId, _st.epIndex);
    final b = StringBuffer()
      ..writeln('GT Listen 播放问题报告')
      ..writeln('时间：${DateTime.now().toIso8601String()}')
      ..writeln('书目：${meta.title} / ${meta.artist}')
      ..writeln('回目：${ep?.displayTitle ?? '-'}（rid=${ep?.rid ?? '-'}）')
      ..writeln(
        '状态：${_st.playing ? '播放中' : '已暂停'} '
        '${fmt(_st.position)} / ${fmt(_st.duration)} '
        '倍速 ${speedLabel(_st.speed)} 音量 ${(_st.volume * 100).round()}%',
      )
      ..writeln('内置播放线路（按优先级排序）：');
    for (final s in _pl.sources.order().take(4)) {
      final st = _pl.sources.stat(s.id);
      final err = (st.lastError ?? '').isEmpty ? '' : ' 最近错误=${st.lastError}';
      // 冷却中要单独写出来：否则「可用性 0.83 却一直轮不到它」看起来像 bug。
      final cool = st.cooling
          ? ' 冷却中(剩 ${(st.cooldownLeft?.inSeconds ?? 0)}s)'
          : '';
      b.writeln(
        '  · ${s.label} 可用性 ${st.availabilityText} '
        '延迟 ${st.lastMs}ms 失败 ${st.fail} 次$cool$err',
      );
    }
    b.writeln('播放器最近错误：${_pl.lastError ?? '无'}');
    return b.toString();
  }

  // ── 构建 ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final book = _st.book(_st.bookId);
    final meta = _st.metaOf(_st.bookId);
    final ep = _st.episode(_st.bookId, _st.epIndex);
    final coverUrl = book?.cover ?? '';
    final title = meta.title.isNotEmpty ? meta.title : (book?.title ?? '未在播放');
    final artist = meta.artist.isNotEmpty ? meta.artist : (book?.artist ?? '');
    // 次级行只放「播讲人 · 回次」。回声那批专辑的上游回目名就是「1」「2」，
    // 以前原样铺在这里，于是同一屏左右出现两套写法（次级行「001」、回次胶囊
    // 「第 1 回」）。纯数字的回目名统一改写成与胶囊一致的中文回次，有真名的
    // （相声段子那种）原样保留 —— 那才是内容。
    final epLabel = ep == null
        ? ''
        : (RegExp(r'^[0-9]+$').hasMatch(ep.displayTitle)
              ? '第 ${ep.shownIndex} 回'
              : ep.displayTitle);
    final sub = [
      if (artist.isNotEmpty) artist,
      if (epLabel.isNotEmpty) epLabel,
    ].join(' · ');

    final playing = _st.playing;
    final dur = _st.duration;

    _viewportHeight = MediaQuery.sizeOf(context).height;

    // 播放页是沉浸式舞台，和全局主题分开：默认「封面取色」保留原来的
    // MeshFlowBackdrop / _CoverBackdrop 取色链路；也可在设置里单独改成
    // 纯色或渐变（不影响全局主题，全局主题也不影响这一页）。
    // 用 maybeOf —— SkinScope 由主壳挂在树上，但这一页也会被单页入口或测试
    // 直接 pump（树上没有 SkinScope），那时按默认「封面取色」处理。
    final skin = SkinScope.maybeOf(context);
    final PlayerBackground bgMode =
        skin?.playerBackground ?? PlayerBackground.cover;
    final bool dynamicBg =
        bgMode == PlayerBackground.cover && (skin?.dynamicTheme ?? true);

    // 皮肤里的字间距是**绝对值 sp**（默认 0.7，上限 1.4，见 MeiloType）：
    // 取一次给全页的 MeiloType.style 用，别让每个 Text 各读一遍 InheritedWidget。
    _tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;

    final page = Scaffold(
      backgroundColor: MeiloSkin.playerStage,
      body: Stack(
        children: [
          // 0. 纯色档：底色就是黑色舞台；渐变档：深灰 → 纯黑；
          //    封面渐变档：取封面两族色相做的顶亮底黑渐变（换歌跟着换色）。
          if (bgMode == PlayerBackground.gradient)
            Positioned.fill(
              child: DecoratedBox(
                decoration: const BoxDecoration(gradient: _playerStageGradient),
              ),
            )
          else if (bgMode == PlayerBackground.coverGradient)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: playerCoverGradient(widget.palette),
                ),
              ),
            ),
          // 1. 封面取色场铺满整页（仅「封面取色」档 + 封面环境光开启时）。
          // 这条路里有两个阶段：色浆还没压好（读缓存 + 解码 + 六步调色约
          // 一百毫秒）时铺旧的模糊光斑，就绪后交叉淡入 BHP 流体网格。
          // 两层各带 RepaintBoundary：64 sigma 高斯只光栅一次，流体的每帧
          // 重绘也不牵连外面。
          if (dynamicBg)
            Positioned.fill(
              child: MeshFlowBackdrop(
                url: coverUrl,
                playing: playing,
                fallback: RepaintBoundary(
                  child: _CoverBackdrop(url: coverUrl, palette: widget.palette),
                ),
              ),
            ),
          // 2. 压暗层：MeiloSkin.playerScrim 折半使用（见 [_scrim]）。
          // 封面先被 _CoverBackdrop 压成一块有色暗面（亮度 0.75 + 暗角），
          // 再叠这半档黑幕，白字对场上最亮处仍 ≥ 10:1，而封面色相留得住。
          if (dynamicBg)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: _scrim()),
              ),
            ),
          // 3. 内容（顶栏 + 自适应横屏/短屏布局与错误重试横幅）
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isLandscape = AmLayout.isLandscapePlay(
                  Size(constraints.maxWidth, constraints.maxHeight),
                );
                final isShort = constraints.maxHeight < 560;

                // 三套版式（横屏 / 短屏 / 竖屏）共用同一个外壳：顶栏在上，
                // 主体在下。顶栏只管视觉与手势，不参与任何播放逻辑。
                Widget shell(Widget body) => Column(
                  children: [
                    _topBar(),
                    Expanded(child: body),
                  ],
                );

                if (isLandscape) {
                  // 右列占屏宽 58%。内缩是常量（28），不再需要把列宽往下传。
                  return shell(
                    Row(
                      children: [
                        SizedBox(
                          width: constraints.maxWidth * 0.42,
                          child: Column(
                            children: [
                              Expanded(
                                child: _showLyrics
                                    ? _lyricsPage()
                                    : _cover(coverUrl),
                              ),
                              const SizedBox(height: 6),
                            ],
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _titleBlock(title: title, sub: sub),
                                _errorBanner(),
                                const SizedBox(height: 6),
                                _progress(dur: dur),
                                const SizedBox(height: 8),
                                _controls(playing: playing),
                                const SizedBox(height: 8),
                                _volumePanel(),
                                _bottomRow(),
                                const SizedBox(height: 12),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                if (isShort) {
                  return shell(
                    SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      // 短屏（<560dp）兜底：列高按内容自然撑开，不再用
                      // ConstrainedBox(minHeight: 视口) + spaceBetween 把每一行
                      // 强行钉在视口里。520/540dp 上那套等距撑满会把最后一行
                      // (_bottomRow) 连底部呼吸一起挤出视口约 40dp；改成
                      // mainAxisSize.min + 可滚动，内容超高时整列可滑，核心控件
                      // 一律可达、不裁切，也不会触发 RenderFlex overflow。
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 封面/歌词位短屏自适应：高度随视口收缩，最低 88dp；
                          // 不再固定放大到视口 35% 之外还叠加等距撑满。
                          SizedBox(
                            height: math.max(
                              88.0,
                              constraints.maxHeight * 0.28,
                            ),
                            child: _showLyrics
                                ? _lyricsPage()
                                : _cover(coverUrl),
                          ),
                          _titleBlock(title: title, sub: sub),
                          _errorBanner(),
                          const SizedBox(height: 6),
                          _progress(dur: dur),
                          const SizedBox(height: 8),
                          _controls(playing: playing),
                          const SizedBox(height: 10),
                          _volumePanel(),
                          const SizedBox(height: 8),
                          _bottomRow(),
                          // 底部呼吸压缩到 8dp（原 16dp），省下的高度全部让给
                          // 核心控件；超高部分由外层 SingleChildScrollView 兜底。
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  );
                }

                return shell(
                  Column(
                    children: [
                      // 封面贴住信息群，而不是在整块弹性区里居中。
                      //
                      // 旧版是 Expanded(child: _cover())：封面按「屏宽七成」
                      // 封顶（1440 宽屏即 1008dp），Expanded 在 2560 高的机器上
                      // 还剩四百多 dp，居中之后一半在封面上方、一半变成封面与
                      // 书名之间的洞 —— 标题被推到屏幕下三分之一，封面孤零零
                      // 悬在上头。改成 hug + 底部对齐：多出来的高度全给上方，
                      // 进度条与按钮仍在拇指够得到的地方。
                      // 歌词态不再借用封面那一格：MeiloX 的歌词页是整块主角位
                      // （LyricScreen fillMaxSize + weight(1f)），塞进 308dp 方格里
                      // 28sp 的字只能折行到省略号。
                      Expanded(
                        child: _showLyrics
                            ? _lyricsPage()
                            : Align(
                                alignment: Alignment.bottomCenter,
                                child: _cover(coverUrl, hug: true),
                              ),
                      ),
                      // 封面底到标题顶 16dp（原版 32px）。
                      const SizedBox(height: 16),
                      _titleBlock(title: title, sub: sub),
                      _errorBanner(),
                      const SizedBox(height: 10),
                      _progress(dur: dur),
                      const SizedBox(height: 14),
                      _controls(playing: playing),
                      const SizedBox(height: 18),
                      _volumePanel(),
                      _bottomRow(),
                      // 内容群整体上抬：底部留出与系统手势区同量级的呼吸。
                      // 封面是 Expanded，会跟着缩掉这部分，于是标题/进度/按钮
                      // 一起上移 —— 而不是把内容硬顶在屏幕最下沿。
                      // 0.045 → 0.075：整块再上抬约 20dp（640dp 高的机器），
                      // 之前标题—进度—控制这一簇压得偏低，底下空得发虚。
                      SizedBox(
                        height: math.max(24, constraints.maxHeight * 0.075),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );

    // 整页下拉退出。位移只写 [_pullCtl]，由 AnimatedBuilder 在这里消费；
    // 真正的页面子树交给 RepaintBoundary 缓存，拖动期间不会被重建。
    //
    // 外壳主动接管收起手势时（`onSheetDragUpdate != null`，音乐页 / 听书页
    // 都走 Shell 那一套）**绝不**再挂自己这一套：两层竖直拖动识别器叠在同一
    // 棵树上，一次下滑会同时喂给两边 —— 页面既跟手下移、又由外壳再推一次，
    // 位移翻倍、松手还可能连发两次 onClose。有线时整页就让给外壳，只保留
    // 顶栏抓手那一小条（见 [_topBar]）。
    final outerDrag = widget.onSheetDragUpdate != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.handleSystemBack) widget.onClose();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // `DragStartBehavior.down`：默认的 `.start` 把「起手点」定在**越过滑动
        // 阈值的那一帧**。手指甩得够快时（或测试里一次 moveBy 300dp），第一个
        // 移动事件就已经越过阈值，于是 onStart 报的是移动后的坐标、位移一段都
        // 没进 onUpdate —— 页面纹丝不动、松手也不退出。改成 `.down` 后起手点
        // 取按下位置，跨阈值的那段位移会补进第一次 update。
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: outerDrag ? null : _onPullStart,
        onVerticalDragUpdate: outerDrag ? null : _onPullUpdate,
        onVerticalDragEnd: outerDrag ? null : _onPullEnd,
        onVerticalDragCancel: outerDrag ? null : _onPullCancel,
        child: AnimatedBuilder(
          animation: _pullCtl,
          builder: (context, child) {
            final t = _pullCtl.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                Transform.translate(
                  offset: Offset(0, t * _viewportHeight),
                  child: child,
                ),
                // 越往下拉页面越暗一档：给「松手就会收起」一个视觉承诺。
                // 用普通 ColoredBox 而非 Opacity —— 后者会让整页离屏合成，
                // 正是上一版拖动时发卡的元凶之一。
                IgnorePointer(
                  child: ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.32 * t)),
                ),
              ],
            );
          },
          child: RepaintBoundary(child: page),
        ),
      ),
    );
  }

  /// 顶栏：左「⌄」收起，右一颗 40dp 倍速圆键。
  ///
  /// 源码的 Apple Music 播放页没有顶栏：它由迷你条 morph 上来，退出靠
  /// 58×4dp 抓手 + 系统返回（AppleMusicPlayer.kt:407-417/:179-181）。我们是
  /// 独立路由，左上必须还能退出 —— 所以留一块**不可见**的 48dp 返回热区
  /// （读屏仍报「收起播放页」），但一个字形都不画：画了就不是原版那一眼。
  ///
  /// 原版顶栏只有抓手，没有倍速徽标；倍速是本 App 的必需入口，因此缩到
  /// 32dp 高、白 α0.12 —— 视觉权重压在抓手同一档，不跟封面抢注意力。
  Widget _topBar() {
    return SizedBox(
      height: 40,
      child: Stack(
        children: [
          Positioned(
            left: _kArtworkInset - 10,
            top: 0,
            bottom: 0,
            child: Semantics(
              button: true,
              label: '收起播放页',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: const SizedBox(width: 48),
              ),
            ),
          ),
          // 抓手 58×4、白 α0.3、距顶 8（AppleMusicPlayer.kt:407-417）：宽度按
          // 我们 360dp 的窄屏收到 36，厚度与颜色一档不改。
          // 外壳接入时（音乐页同款）让这一小条抓手跟手下拉收起；命中区只在
          // 顶栏这 40dp 内，正文滚动/进度条一律不碰。未接线时是纯装饰。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 28,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: widget.onSheetDragStart,
              onVerticalDragUpdate: widget.onSheetDragUpdate,
              onVerticalDragEnd: widget.onSheetDragEnd,
              onVerticalDragCancel: widget.onSheetDragCancel,
              child: Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: _kAlbumInfoInset,
            top: 4,
            child: _topChip(
              semantic: '倍速 ${speedLabel(_st.speed)}',
              onTap: _cycleSpeed,
              child: Text(
                speedLabel(_st.speed),
                style: MeiloType.style(
                  size: MeiloSkin.micro,
                  weight: FontWeight.w700,
                  color: Colors.white,
                  tracking: _tracking,
                ).copyWith(fontFeatures: _tabular),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 顶栏的倍速胶囊：32dp 高、白 α0.12、999 圆角。
  ///
  /// 原版这一格没有徽标，所以它必须比内容轻 —— 32 高 + α0.12 正好是「看得见
  /// 但不抢封面」的一档。不是玻璃：铁律只允许三处折射，这里不做模糊。
  Widget _topChip({
    required Widget child,
    required VoidCallback onTap,
    required String semantic,
  }) {
    return Semantics(
      button: true,
      label: semantic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
          ),
          child: child,
        ),
      ),
    );
  }

  /// 平面图标按钮：没有玻璃圆底，墨量默认取 [_inkUtility] 那一档。
  ///
  /// 播放页整页只有字形，不出现按钮盘 —— 顶栏那颗「⌄」与底部工具行都用它：
  /// 一排圆饼会把视线从封面上拽下来。激活态（定时已设 / 静音中）改用品牌粉
  /// 说话，不靠底色。
  Widget _flatIcon({
    required IconData icon,
    required VoidCallback onTap,
    double size = 28,
    Color? color,
    bool active = false,
    String? semantic,
    // 整排「顺便调的」键的 0.5 弱化。做成字形 α 而不是外层 Opacity：
    // 亮着的那颗不再被一起压暗，也不必为此多开一层离屏合成。
    double opacity = 1.0,
  }) {
    final resolved = active
        ? _accent
        : (color ?? Colors.white.withValues(alpha: _inkUtility));
    return Semantics(
      button: true,
      label: semantic,
      toggled: active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(
            icon,
            size: size,
            color: opacity >= 1.0
                ? resolved
                : resolved.withValues(alpha: resolved.a * opacity),
          ),
        ),
      ),
    );
  }

  /// 封面 / 歌词两态共用的「主角位」。
  ///
  /// 边长取「视口宽 − 2×26」（AppleMusicDimensions.kt:7 artworkInset）与
  /// 「可用高度」的较小者 —— 360dp 的机器上得 308dp，即占宽 85.6%，左右各空
  /// 26。以前是按屏宽比例 0.73 推的（只有 257dp），比例这回事退回到本方法
  /// 一处，标题 / 进度条 / 控制排各有自己的常量，不再互相牵连。
  ///
  /// [hug] 决定它占多大：`true` 时把自身收到封面尺寸，交给外层
  /// [Align]/[Flexible] 定位（竖屏用，这样封面与书名之间不会留出空洞）；
  /// `false` 时铺满可用空间并在其中居中（横屏与短屏用）。
  Widget _cover(String coverUrl, {bool hug = false}) {
    return LayoutBuilder(
      builder: (ctx, c) {
        // 封面边长 = 内容列宽 − 2 × artworkInset(26)。**必须整条 26 都从这一
        // 层扣掉**：进度条那一行是在同一个内容列里再缩进 `_kProgressInset`
        // 26，两条线要对齐，封面这里就不能替外层 pagePad 打折。
        // 旧写法 `26 − pagePad(16)` 只扣 10，封面比进度条左右各宽出 16dp，
        // 一眼就看得出「封面和进度条不是一条线」。
        // 高度只做兜底夹取 —— 之前竖屏这一维被底部两排（工具行 + 动作条）
        // 吃掉，封面只剩 157dp。两排合并成一排后，兜底值才真正落在宽度一侧。
        final side = math.min(
          (c.maxWidth - 2 * _kArtworkInset).clamp(0.0, double.infinity),
          c.maxHeight,
        );
        final art = AnimatedScale(
          scale: _st.playing ? _artScalePlaying : _artScalePaused,
          // 系统开了「减少动态效果」就直接到位：缩放对前庭敏感的人最易不适；
          // 播放恢复走弹性舒展曲线，暂停收敛利落落位。
          duration: Motion.of(ctx, _artScaleDuration),
          curve: _st.playing ? Motion.springSettle : Curves.easeOutCubic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 点封面进歌词、再点回封面：整块封面就是那一下的命中区，
            // 不必再摆一枚专门的歌词按钮。
            onTap: _toggleLyrics,
            child: SizedBox(
              width: side,
              height: side,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  // 圆角 12 不是皮肤里的 radiusCover(16)：AppShapes 的 16 是
                  // 卡片圆角，播放页封面在源码里是 AppleMusicPlayer.kt:346
                  // `normalRadius = 12.dp.toPx()`。
                  borderRadius: BorderRadius.circular(_kArtworkRadius),
                  // elevation 16dp（AppleMusicPlayer.kt:347 normalShadow）
                  // 近似成 blur 2×、下移 0.5×：Flutter 的 BoxShadow 没有
                  // Material elevation 的层高语义，按视觉量级折算。
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x59000000),
                      blurRadius: 32,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: CoverArt(
                  url: coverUrl,
                  size: side,
                  radius: _kArtworkRadius,
                  placeholderColor: _kCoverPlaceholder,
                ),
              ),
            ),
          ),
        );
        if (hug) return SizedBox(width: side, height: side, child: art);
        return Center(child: art);
      },
    );
  }

  /// 歌词整页：与封面同级的「主角位」，不是封面里的一格。
  ///
  /// MeiloX 的 LyricScreen 是 \`fillMaxSize()\` + \`weight(1f)\`（LyricScreen.kt:182/196），
  /// 横向内缩取 AppleMusicDimensions.lyricTextInset(28dp) 减去渲染器自带的
  /// 16dp = 12dp；我们这边 LyricsPane 没有那层 16dp 的内部留白，所以直接留
  /// 28dp 得到同一个视觉位置。
  ///
  /// 先前把它塞进封面那 308dp 的方格里，结果 28sp 的大字折行后只剩「作曲：
  /// Keyshia Cole/Greg Curt…」，等于把歌词当摘要读 —— 那是排版事故，不是设计。
  ///
  /// 听书五源给的是一条整段 mp3/m4a，响应里没有词条，所以有声书永远落空态
  /// 「暂无歌词」，不伪造时间轴。听歌（\`wy:\`）走网易云自己的歌词接口，能拿到
  /// 整行 LRC 与译文 —— 取词与换链完全解耦，见 \`lib/music_netease.dart\`。
  Widget _lyricsPage() {
    final meta = _st.metaOf(_st.bookId);
    final total = _st.duration > Duration.zero
        ? _st.duration
        : const Duration(seconds: kEpisodeEstimateSeconds);
    return Padding(
      // lyricTextInset 28dp（AppleMusicDimensions.kt:11）
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: LyricsPane(
        rid: _st.episode(_st.bookId, _st.epIndex)?.rid ?? '',
        position: _st.position,
        positionListenable: _st.positionListenable,
        // 听书多数时候没有词条，落空态；真带上词条时也按同一个连续时钟走，
        // 免得两个页面各自一套时间轴。
        playing: _st.playing,
        speed: _st.speed,
        tracking: _tracking,
        onTap: _toggleLyrics,
        // 听书同样支持点歌词跳集内位置：行首时间就是这一句的起点。
        onSeek: widget.player.seek,
        // 换行时把这一句的显示时间交给 AppState：「一键对齐」拿它当锚点。
        onLine: _st.markLyricCursor,
        // 网易云没收录时靠这三样去 lrclib / 酷狗查：歌名、歌手、时长。
        title: meta.title,
        artist: meta.artist,
        duration: total,
        lyricScale: _st.lyricScale,
        lyricAlign: _st.lyricAlign,
        lyricFont: _st.lyricFont,
        lyricGlowSpeed: _st.lyricGlowSpeed,
        lyricOffsetMs: _st.effectiveLyricOffsetMs(
          _st.episode(_st.bookId, _st.epIndex)?.rid ?? '',
        ),
      ),
    );
  }

  Widget _errorBanner() {
    final err = widget.player.lastError;
    if (err == null || err.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(AppIcons.songInfo, size: 16, color: AppColors.warn),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              err,
              // 12 → 13（footnote）。warnInk 保留：皮肤的 destructive 是删除红，
              // 这里的琥珀色是「这条链路上出了问题」，语义不同。
              style: MeiloType.style(
                size: MeiloSkin.label,
                weight: FontWeight.w500,
                color: AppColors.warnInk,
                tracking: _tracking,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              widget.player.retry();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: _accent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '重试',
                style: MeiloType.style(
                  size: MeiloSkin.label,
                  weight: FontWeight.w700,
                  // 白字只在深色强调色上读得清。种子色一旦偏亮（暗色主题的
                  // 亮红、封面取色出来的浅橙），白字就掉到 2:1 以下 —— 由
                  // 强调色自己的对比度反推墨白，不写死。
                  color: MeiloAccent.content(_accent),
                  tracking: _tracking,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _failoverAction(),
        ],
      ),
    );
  }

  /// 「换源试试」：失败态里除了原地重试，再给一条「去别家找这一回」的路。
  ///
  /// 做成描边胶囊、排在实心「重试」之后：重试仍是第一选择（本源的链路常常
  /// 只是抖了一下），换源是另一条备选，不该抢主按钮的视线。
  Widget _failoverAction() {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        _openFailover();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
        ),
        child: Text(
          '换源试试',
          style: MeiloType.style(
            size: MeiloSkin.label,
            weight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.9),
            tracking: _tracking,
          ),
        ),
      ),
    );
  }

  void _openFailover() {
    final book = widget.state.book(widget.state.bookId);
    // 库里没有这本书：冷启动还没取到集表，或者这本书已被清掉 —— 没有能换的对象。
    if (book == null) return;
    unawaited(
      showFailoverSheet(
        context: context,
        state: widget.state,
        player: widget.player,
        book: book,
        epIndex: widget.state.epIndex,
        dark: iosIsDark(context),
        search: widget.failoverSearch,
      ),
    );
  }

  /// 标题行：书名 + 播讲人，右侧压两颗 44dp 磨砂圆键（收藏 / 队列）。
  ///
  /// 这两颗是 MeiloX 播放页的标志性动作 —— 半透明磨砂圆压在封面上下之间，
  /// 白字从它们中间穿过去也不打架。也是全项目允许用玻璃的第三处：面积小、
  /// 只承载两个动作，不参与任何可读性对比度。
  Widget _titleBlock({required String title, required String sub}) {
    return Padding(
      // 左右 28 = AppleMusicDimensions.kt:9 albumInfoInset（专辑信息不是跟着
      // 封面 26 走，源码里它自己多让 2dp）。
      padding: const EdgeInsets.symmetric(horizontal: _kAlbumInfoInset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  // 单行截断：原版专辑信息是「一行标题 + 一行歌手」的卡片
                  // （AppleMusicPlayer.kt:589-594），折行会把封面往下推、把
                  // 标题与歌手的层级压平。长书名让省略号说话。
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // 18 / 21 Bold（AppleMusicPlayer.kt:590 albumTitleStyle）。
                  // 旧版拿 hero(22) + 负字距，是「iOS 大标题」的路子；源码这张
                  // 卡片的标题比它小一号，靠字重和投影压住封面。
                  style: MeiloType.style(
                    size: 18,
                    lineHeight: 21,
                    weight: FontWeight.w700,
                    color: Colors.white,
                    tracking: _tracking,
                    // 封面直接当背景，标题可读性全靠这道投影（Title.kt:63-67：
                    // blur 12、offset 2/2、black α0.3）。
                    shadows: const [
                      Shadow(
                        color: Color(0x4D000000),
                        offset: Offset(2, 2),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // 17 / 21 Normal + white α0.4（AppleMusicPlayer.kt:593、
                    // Title.kt:103）。α0.4 比旧的 0.7 更退后，层级才拉得开。
                    style: MeiloType.style(
                      size: 17,
                      lineHeight: 21,
                      color: Colors.white.withValues(alpha: 0.4),
                      tracking: _tracking,
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 间距 12（Title.kt:109-115 `Arrangement.spacedBy(12.dp)`）。
          const SizedBox(width: 12),
          _titleAction(
            semantic: _st.faved ? '取消收藏' : '收藏图书',
            active: _st.faved,
            onTap: () {
              HapticFeedback.mediumImpact();
              _st.toggleFav();
            },
            // 图标 24 Bold。收藏与「•••」同属一套单色体系：未收藏是
            // 白 α0.8 的描边星，已收藏是高对比的纯白实心星（Apple Music
            // 播放页的星标不吃封面色）。
            icon: Icon(
              _st.faved ? AppIcons.favoriteFilled : AppIcons.favorite,
              size: 24,
              color: _st.faved
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(width: 12),
          KeyedSubtree(
            // 更多菜单锚在这颗键上弹，GlobalKey 得继续挂在同一位置。
            key: _moreKey,
            child: _titleAction(
              semantic: '更多',
              onTap: _showMoreMenu,
              // ••• 图标 22、tint 白 α0.8（Title.kt:169-170）。
              icon: const Icon(AppIcons.more, size: 22, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  /// 标题行右侧的动作键：**44dp 白 α0.10 实心圆底** + 居中图标，命中区同 44。
  ///
  /// 早先按 Title.kt:120/:155 的 `.size(34.dp)` 做成透明 34dp 命中区，实机
  /// 截图（shots/_mx_star_zoom.png）推翻了那个结论：两颗圆盘在真机上是白的
  /// α≈0.10 实心圆，边缘干净、没有模糊也没有描边 —— 所以这是**纯色片**，
  /// 不是玻璃（铁律只允许三处折射，这里不做 BackdropFilter）。
  ///
  /// 44 也顺手回到 Material 的最小命中尺寸，读屏与测试照旧按语义名找得到。
  Widget _titleAction({
    required Widget icon,
    required VoidCallback onTap,
    required String semantic,
    bool active = false,
  }) {
    return Semantics(
      button: true,
      label: semantic,
      toggled: active,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: MeiloSkin.glassButton,
          height: MeiloSkin.glassButton,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            shape: BoxShape.circle,
          ),
          child: icon,
        ),
      ),
    );
  }

  /// 无拇指轨道：Slider 只负责交互与进度条，圆圈一律不放。
  ///
  /// 已播纯白、未播白 α0.5（AppleMusicProgressSlider.kt:227-233）。
  /// 旧版未播是 α0.24，压在深色封面上几乎看不见「还剩多少」，源码这半档
  /// 才是 Apple Music 那条的观感。
  SliderThemeData _sliderTheme({required double trackHeight}) {
    return SliderThemeData(
      trackHeight: trackHeight,
      trackShape: const _FlatSliderTrackShape(),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 0),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 0),
      activeTrackColor: Colors.white,
      inactiveTrackColor: Colors.white.withValues(alpha: 0.5),
      thumbColor: Colors.white,
      overlayColor: Colors.transparent,
    );
  }

  Widget _progress({required Duration dur}) {
    // 两端时间：左 12sp Medium、右 11sp Bold，都是纯白
    // （AppleMusicProgressSlider.kt:238-243 / :259-273）。
    final timeStyle = MeiloType.style(
      size: 12,
      lineHeight: 16,
      weight: FontWeight.w500,
      color: Colors.white,
      tracking: _tracking,
    ).copyWith(fontFeatures: _tabular);
    final rightStyle = timeStyle.copyWith(
      fontSize: 11,
      fontWeight: FontWeight.w700,
    );
    // 进度条与两端时间局部订阅 positionListenable：duration 不变时也能平滑刷新，
    // 同时避免整页 PlayView 每 200ms 重建。
    return ValueListenableBuilder<Duration>(
      valueListenable: _st.positionListenable,
      builder: (context, livePos, _) {
        final pos = _dragValue != null && dur > Duration.zero
            ? dur * _dragValue!
            : livePos;
        final remaining = dur > pos ? dur - pos : Duration.zero;
        final frac = dur.inMilliseconds <= 0
            ? 0.0
            : (_dragValue ?? (livePos.inMilliseconds / dur.inMilliseconds))
                  .clamp(0.0, 1.0)
                  .toDouble();
        return Padding(
          // 水平内缩 26（AppleMusicDimensions.kt:8 progressInset）。
          padding: const EdgeInsets.symmetric(horizontal: _kProgressInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 纯色轨道，不做液态玻璃：常态 7dp、按住 12dp、容器高 20dp
              // （AppleMusicProgressSlider.kt:150 / :111-114）。粗细走
              // spring(dampingRatio .6, stiffness 200) 而不是线性 tween ——
              // 源码就是弹回去的，松手那一刻能看见一点回弹。
              //
              // SliderTheme 里 noThumb + overlay 0：只有一条棒，没有圆圈；
              // 已播纯白、未播白 α0.5（:227-233）。tap-to-seek 是 Slider 自带的。
              SizedBox(
                height: 20,
                child: AnimatedBuilder(
                  animation: _trackCtl,
                  builder: (context, child) => SliderTheme(
                    data: _sliderTheme(trackHeight: _trackCtl.value),
                    child: child!,
                  ),
                  child: Slider(
                    value: (_dragValue ?? frac).clamp(0.0, 1.0),
                    onChangeStart: (v) {
                      HapticFeedback.lightImpact();
                      _animateTrack(_kTrackPressed);
                      setState(() => _dragValue = v);
                    },
                    onChanged: (v) => setState(() => _dragValue = v),
                    // 拖动全程只改 _dragValue（实时 seek 会把 just_audio 拖卡），
                    // 松手才真正 seek。
                    onChangeEnd: (v) {
                      _animateTrack(_kTrackIdle);
                      setState(() => _dragValue = null);
                      if (dur > Duration.zero) _pl.seek(dur * v);
                    },
                  ),
                ),
              ),
              // 时间行与轨道同宽：noThumb/noOverlay 之后轨道不再自带 overlay 内缩，
              // 若这里还留 9dp 内缩，两端数字会比条形两端各缩进一截（用户报的「突出一截」）。
              Padding(
                // 时间行内缩 1dp、最小高 22dp（同文件 :244-248）。
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 22),
                  child: Row(
                    children: [
                      Text(fmt(pos), style: timeStyle),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Center(child: _episodePill()),
                        ),
                      ),
                      // 右端可点：'-剩余' ↔ '完 23:40'。用最小命中区包住这行数字
                      // （文字本身 12dp 高，手指点不中），敲一下就换，带一下选择触感。
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _endClock = !_endClock);
                        },
                        child: Semantics(
                          button: true,
                          label: _endClock ? '显示剩余时长' : '显示预计播完时间',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              _rightTimeLabel(remaining),
                              style: rightStyle,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 时间行中间那枚胶囊：参考页放的是「无损」，这里放回次，
  /// 顺带把选集入口送到拇指够得到的地方。
  Widget _episodePill() {
    final total = _st.totalOf(_st.bookId);
    // 回次取上游自己标的编号，不取文件序号 —— 缺集的书（岳飞传缺第 13 回）
    // 从缺口处开始，文件序号会比真实回次少 1。
    final ep = _st.episode(_st.bookId, _st.epIndex);
    final shown = ep?.shownIndex ?? _st.epIndex;
    // 载入中就地提示：暂停后 playing=false，胶囊立刻回到回次，
    // 不会像全局 toast 那样在暂停之后才浮出来。
    final loading = _pl.isLoading && _st.playing;
    // 只有一回（听歌时一首歌就是单集专辑）不摆回次胶囊：它点开是一张只有
    // 一行的选集表，除了「第 1 回 · 共 1 回」这行废话没有任何信息。
    if ((total <= 0 || total == 1) && !loading) return const SizedBox.shrink();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onOpenEpisodes();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: MeiloSkin.gapTight,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          // 音质胶囊的底与圆角：0x14FFFFFF（白 α0.08）+ r5
          // （AppleMusicProgressSlider.kt:275-288）。
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.listBulleted,
              size: 12,
              color: Colors.white.withValues(alpha: 0.45),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                loading ? '载入中…' : '第 $shown 回 · 共 $total 回',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                // 11sp、白 α0.45（同文件 :275-288）。
                style: MeiloType.style(
                  size: 11,
                  weight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.45),
                  tracking: _tracking,
                ).copyWith(fontFeatures: _tabular),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 控制排：上一回 · 播放 · 下一回（源码这一排只有这三颗）。
  ///
  /// 随机 / 循环不再占两颗独立键 —— 源码把播放模式收进下面动作条的一颗
  /// 三态键（PlayerActionToolbar.kt:112-116）。语义仍走 PlayerService.mode。
  Widget _controls({required bool playing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _kAlbumInfoInset),
      child: SizedBox(
        // 整排 84dp（PlayerControls.kt:66-72）。
        height: 84,
        child: Row(
          children: [
            // 两端各 0.4 权重、中间三颗各 1 权重（PlayerControls.kt:73-147，
            // 总权重 3.8）：跳过键的内沿恒定夹着主键，整排又被 Row 撑满，
            // 于是不再需要「固定 256dp + 反推内缩」那套补丁。
            const Spacer(flex: 4),
            Expanded(
              flex: 10,
              child: Center(
                child: _WashHit(
                  icon: AppIcons.skipPrevious,
                  semantic: '上一回，长按快退 15 秒',
                  onTap: () {
                    HapticFeedback.lightImpact();
                    _pl.prev();
                  },
                  onLongPress: () => _seekBy(const Duration(seconds: -15)),
                ),
              ),
            ),
            Expanded(flex: 10, child: Center(child: _playKey(playing))),
            Expanded(
              flex: 10,
              child: Center(
                child: _WashHit(
                  icon: AppIcons.skipNext,
                  semantic: '下一回，长按快进 30 秒',
                  onTap: () {
                    HapticFeedback.lightImpact();
                    _pl.next();
                  },
                  onLongPress: () => _seekBy(const Duration(seconds: 30)),
                ),
              ),
            ),
            const Spacer(flex: 4),
          ],
        ),
      ),
    );
  }

  /// 主播放键：**透明底 + 白色字形**，不是白圆底黑字形。
  ///
  /// 源码这一排三颗都是同一种「无底盘」按钮（PlayerControls.kt:64 图标
  /// 44dp，命中区 64dp）；白圆黑字是我们上一轮自创的 iOS 迷你播放器造型。
  /// 换形只做一次 0.3→1 的缩放（AppleMusicPlaybackMotion.kt:104-105 是
  /// 60ms 出 + 220ms 进的写法，这里合并成一档 220ms easeOutQuad）。
  Widget _playKey(bool playing) {
    return Semantics(
      button: true,
      label: playing ? '暂停' : '播放',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutQuad,
              switchOutCurve: Curves.easeOutQuad,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: ScaleTransition(
                  scale: anim.drive(Tween<double>(begin: 0.3, end: 1)),
                  child: child,
                ),
              ),
              child: Icon(
                playing ? AppIcons.pause : AppIcons.play,
                key: ValueKey<bool>(playing),
                size: 44,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 唯一一条底部图标行：简介 · 定时 · 音量 · 播放模式 · 队列。
  ///
  /// 原版的 PlayerActionToolbar 只有一排（整排 alpha 0.5、命中 48dp、字形
  /// 22；PlayerActionToolbar.kt:95-102）。我们之前把它拆成「工具行 + 动作条」
  /// 两排，白吃掉 56dp 竖向空间 —— 竖屏封面被压到 157dp，而原版是 264dp。
  /// 合并成一排 5 枚后，那 56dp 全还给封面，也不再出现两条同权重的入口线。
  /// 歌词入口不在这排：点封面就是切歌词（原版同样以封面为开关）。
  Widget _bottomRow() {
    final muted = _st.volume <= 0;
    final (IconData modeIcon, String modeLabel) = switch (_pl.mode) {
      // 三态图标：单回 repeat.1 / 全循环 repeat / 随机 shuffle
      // （PlayerActionToolbar.kt:112-116）。
      'one' => (AppIcons.repeatOne, '播放模式：单回循环'),
      'shuffle' => (AppIcons.shuffle, '播放模式：随机播放'),
      _ => (AppIcons.playOrder, '播放模式：顺序连播全集'),
    };
    return Padding(
      // 与标题同一条 28dp 内缩线。
      padding: const EdgeInsets.symmetric(horizontal: _kAlbumInfoInset),
      // 整排 α0.5 改由每颗键自己承担（见 [_utilItem]）：外层统一压 0.5 的话，
      // 已经开启的那颗（定时 / 静音 / 展开音量）也被一起压暗，强调色根本看不
      // 出来 —— 用户看到的是「点了没反应」。
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _utilItem(AppIcons.listArticle, '简介', _showIntro),
          _utilItem(
            AppIcons.timer,
            _st.sleepMinutes > 0 ? '定时关闭（${_st.sleepMinutes} 分）' : '定时关闭',
            _showSleepSheet,
            active: _st.sleepMinutes > 0,
          ),
          // 音量这枚展开滑杆：之前只切 0/1，想小点声只能靠系统音量键。
          _utilItem(
            muted ? AppIcons.volumeOff : AppIcons.volumeUp,
            muted ? '静音中，点开可调音量' : (_showVolume ? '收起音量条' : '音量'),
            () => setState(() => _showVolume = !_showVolume),
            active: muted || _showVolume,
          ),
          _utilItem(modeIcon, modeLabel, _cyclePlayMode),
          _utilItem(AppIcons.listBulleted, '播放队列', widget.onOpenEpisodes),
        ],
      ),
    );
  }

  void _toggleMute() {
    if (_st.volume > 0) {
      _lastVolume = _st.volume;
      unawaited(_pl.setVolume(0));
    } else {
      unawaited(_pl.setVolume(_lastVolume > 0 ? _lastVolume : 1));
    }
  }

  /// 音量面板：滑杆 + 百分比，与进度条同一支笔（无旋钮、等宽数字）。
  ///
  /// 不做弹层 —— 它本来就该贴在工具行上方。展开/收起由 AnimatedSize 撑高，
  /// 多出来的高度由底部呼吸吸收，封面跟着缩一点，标题不会跳位。
  Widget _volumePanel() {
    final v = _st.volume.clamp(0.0, 1.0);
    final muted = v <= 0;
    return AnimatedSize(
      duration: Motion.base,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !_showVolume
          ? const SizedBox(width: double.infinity, height: 0)
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 22, 0),
              child: Row(
                children: [
                  // 面板里这枚小图标才是静音键：点一下 0 ↔ 上次音量。
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _toggleMute();
                    },
                    child: SizedBox(
                      width: 34,
                      height: 34,
                      child: Icon(
                        muted ? AppIcons.volumeOff : AppIcons.volumeDown,
                        size: 18,
                        color: Colors.white.withValues(alpha: _inkUtility),
                      ),
                    ),
                  ),
                  // 与进度条同一支笔：库原生 GlassSlider（半透明细条 + 玻璃药丸）。
                  Expanded(
                    child: SizedBox(
                      height: 34,
                      child: Center(
                        child: GlassSlider(
                          value: v,
                          trackHeight: 4,
                          thumbRadius: 7,
                          activeColor: _kControlGrey,
                          inactiveColor: Colors.white.withValues(alpha: 0.22),
                          useOwnLayer: true,
                          quality: GlassQuality.premium,
                          settings: trackGlass(),
                          onChangeStart: (_) => HapticFeedback.lightImpact(),
                          onChanged: (n) => unawaited(_pl.setVolume(n)),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${(v * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: MeiloType.style(
                        size: MeiloSkin.label,
                        color: Colors.white.withValues(alpha: kMutedOnDark),
                        tracking: _tracking,
                      ).copyWith(fontFeatures: _tabular),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  /// 底部实用行的一枚键：纯字形，无圆底。
  ///
  /// 原来这四枚是玻璃圆饼（与底部导航栏同材质）。问题是播放页是一整块
  /// 暗场，四个圆饼浮在封面上像四颗按钮，把主角挤掉了。改成字形后整排退到
  /// 背景里，只有激活时才用品牌粉亮一下。
  Widget _utilItem(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool active = false,
  }) {
    return _flatIcon(
      icon: icon,
      size: 28,
      semantic: label,
      active: active,
      // 未激活的那几颗才退回 0.5；激活（强调色）保持满亮，否则看不出状态。
      opacity: active ? 1.0 : 0.5,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
    );
  }
}

/// 整页背景：封面重度模糊 + 轻微放大（放大是为了不露模糊边缘）。
/// 只解码一张小图（memCacheWidth 220）再吹大模糊，代价极低。
///
/// 底下常驻一层「本书强调色」压暗渐变：封面还没解码出来（首次进页、换书、
/// 断网）时先看到的是这本书的颜色，而不是一块死黑再被图片硬切上来；
/// 图片就绪后由 CachedNetworkImage 自带的 500ms fadeIn 淡入，
/// 所以这里**不再叠 AnimatedOpacity**（否则两段淡入叠成一段拖沓的慢动作）。
///
/// 模糊层外面套了一层 [_backdropMatrix]：把封面当**色相来源**而不是**光源**。
/// 这是 Apple 全屏播放页的关键动作 —— 无论书封是白底还是黑底，铺底后的
/// 亮度都被锁到 62%、饱和度降到 70%，再叠黑幕，整页永远是一块有色暗面。
class _CoverBackdrop extends StatelessWidget {
  const _CoverBackdrop({required this.url, required this.palette});

  final String url;
  final CoverPalette palette;

  /// 封面当「纹理」时的色彩矩阵：饱和度 ×3.0、亮度 ×0.75。
  ///
  /// MeiloX 的 AlbumTextureProcessor 对 32×32 缩略图依次做「对比 0.4 →
  /// 饱和 ×3.0 → 对比 1.7 → 亮度 0.75」，再用它铺 flow 背景。这里合并成一个
  /// 3×3 饱和矩阵（s=3，Rec.709 亮度权重）再整体乘 0.75 —— 饱和与亮度是
  /// 源码真值，对比那两步交给上面的 Opacity 0.30 与暗角去近似。
  /// 负系数会被裁到 0，观感是「色相更纯、整片更沉」。
  static const List<double> _coverTint = <double>[
    1.9311, -1.0728, -0.1083, 0, 0, //
    -0.3189, 1.1772, -0.1083, 0, 0, //
    -0.3189, -1.0728, 2.1417, 0, 0, //
    0, 0, 0, 1, 0, //
  ];

  /// 这本书的某一族色相：优先用封面第二/第三色系的真色相，
  /// 没有第二族时按角度错开 —— 单色系封面也能得到有方向的场，
  /// 但不会变成与封面无关的随机彩虹。
  double _hueOf(Color? other, double shift) {
    if (other != null) return HSLColor.fromColor(other).hue;
    final base = HSLColor.fromColor(palette.accent).hue;
    return (base + shift) % 360;
  }

  Color _field(double hue, double saturation, double lightness, double alpha) {
    return HSLColor.fromAHSL(
      alpha,
      hue % 360,
      saturation.clamp(0.0, 1.0),
      lightness.clamp(0.0, 1.0),
    ).toColor();
  }

  Widget _blob(
    Alignment center,
    double radius,
    double hue,
    double saturation,
    double lightness,
    double alpha,
  ) {
    final c = _field(hue, saturation, lightness, alpha);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: center,
          radius: radius,
          colors: [c, c.withValues(alpha: 0)],
          stops: const [0.0, 1.0],
        ),
      ),
    );
  }

  /// 背景是「封面取色的场」，不是一张压暗的封面。
  ///
  /// 三层：① 主色相压到 10% 亮度的底；② 三团彩色光斑（主色 / 第二色系 /
  /// 第三色系，圆心分别落在左上、右侧、底部，半径过屏高才能连成一片）；
  /// ③ 模糊 64 + 提饱和的封面，只留 30% 不透明度当纹理 —— 它提供的是这张图
  /// 的纹理走向，不是它的亮度。旧版正是把第 ③ 层当成颜色来源，再去饱和、
  /// 打 0.62 折、叠 52–86% 黑幕，四道工序之后封面色相已经不存在了。
  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: _field(_hueOf(palette.accent2, 0), 0.30, 0.10, 1),
          ),
        ),
        _blob(
          const Alignment(-0.55, -0.62),
          1.05,
          _hueOf(palette.accent2, 26),
          0.66,
          0.32,
          0.95,
        ),
        _blob(
          const Alignment(0.82, 0.10),
          0.88,
          _hueOf(palette.accent3, -24),
          0.60,
          0.26,
          0.80,
        ),
        _blob(
          const Alignment(0.02, 0.92),
          1.20,
          _hueOf(palette.accent2, 12),
          0.55,
          0.16,
          0.85,
        ),
        if (url.isNotEmpty)
          ClipRect(
            child: Opacity(
              opacity: 0.30,
              child: Transform.scale(
                scale: 1.25,
                child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix(_coverTint),
                  // 展开/收起形变期间不模糊（理由同音乐页，见 lib/core/anim_scope.dart）。
                  child: ValueListenableBuilder<bool>(
                    valueListenable: playerSheetAnimating,
                    child: CoverArt(
                      url: url,
                      size: 220,
                      radius: 0,
                      placeholderColor: _kCoverPlaceholder,
                    ),
                    builder: (context, busy, child) => ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: busy ? 0 : 64,
                        sigmaY: busy ? 0 : 64,
                      ),
                      child: child!,
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 暗角：ShaderSource 那层 `smoothstep(0.3, 0.8)` 的落地形状 ——
        // 中心 35% 半径内不动，往外一路压到 0.4 黑（源码的 0.6 + vignette·0.4
        // 是「保留 60%~100% 亮度」，换算成压黑就是 0 → 0.4）。
        // 它替我们干了 scrim 的一半活，所以外层黑幕只剩半档（见 [_scrim]）。
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              radius: 0.9,
              colors: [Color(0x00000000), Color(0x66000000)],
              stops: [0.35, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}

/// 跳过键：64dp 命中区 + 44dp 字形 + 按下去晕开的一层白。
///
/// 三个数都是源码值：命中 64、图标 44（PlayerControls.kt:61-64），水洗
/// 白 α0.1（:175-185 `drawCircle(Color.White.copy(alpha = washAlpha))`）。
/// 水洗的节奏也照抄：按下 40ms 亮起、松手 300ms 退掉，都用 EaseOutQuad ——
/// 反馈要「立刻有」，消失要「慢慢退」，反过来就是一闪一闪的廉价感。
class _WashHit extends StatefulWidget {
  const _WashHit({
    required this.icon,
    required this.semantic,
    required this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final String semantic;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_WashHit> createState() => _WashHitState();
}

class _WashHitState extends State<_WashHit> {
  bool _down = false;

  // 长按（快退/快进）会把 tap 手势判负并触发 onTapCancel；若此时直接把水洗
  // 关掉，用户还按着手指灯却灭了。用这个标记让长按期间的水洗保持到抬手。
  bool _long = false;

  void _set(bool v) {
    if (_down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semantic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          _long = false;
          _set(true);
        },
        onTapUp: (_) {
          _long = false;
          _set(false);
        },
        onTapCancel: () {
          if (!_long) _set(false);
        },
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onLongPressStart: widget.onLongPress == null
            ? null
            : (_) => _long = true,
        onLongPressEnd: widget.onLongPress == null
            ? null
            : (_) {
                _long = false;
                _set(false);
              },
        child: SizedBox(
          width: 64,
          height: 64,
          child: Stack(
            alignment: Alignment.center,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: _down ? 1 : 0),
                duration: Duration(milliseconds: _down ? 40 : 300),
                curve: Curves.easeOutQuad,
                builder: (context, t, child) => Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.1 * t),
                  ),
                ),
              ),
              Icon(widget.icon, size: 44, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

/// 等高轨道：Flutter 自带的 RoundedRectSliderTrackShape 会给 active 段上下
/// 各加 1dp（paint 的 additionalActiveTrackHeight 默认 2），于是静置时白棒
/// 比灰槽胖一圈 —— 实测 7.25dp vs 5.25dp。这里自己画两段：同高、同圆角、
/// 在拇指位置严丝合缝地对接。
class _FlatSliderTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const _FlatSliderTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final double? height = sliderTheme.trackHeight;
    if (height == null || height <= 0) return;

    final Rect rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    // 忽略 parentBox 给的上下留白，两段都严格按 trackHeight 居中。
    final double cy = rect.center.dy;
    final Rect band = Rect.fromLTRB(
      rect.left,
      cy - height / 2,
      rect.right,
      cy + height / 2,
    );
    final Radius radius = Radius.circular(height / 2);
    final Canvas canvas = context.canvas;

    canvas.drawRRect(
      RRect.fromRectAndRadius(band, radius),
      Paint()
        ..color = sliderTheme.inactiveTrackColor ?? const Color(0x33FFFFFF),
    );

    final double activeRight = thumbCenter.dx.clamp(band.left, band.right);
    if (activeRight > band.left) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(band.left, band.top, activeRight, band.bottom),
          radius,
        ),
        Paint()
          ..color = sliderTheme.activeTrackColor ?? const Color(0xFFFFFFFF),
      );
    }
  }
}
