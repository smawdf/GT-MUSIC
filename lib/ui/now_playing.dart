import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;

import '../audio_eq.dart';
import '../audio_output.dart';
import '../cover_cache.dart';
import 'ios/app_icons.dart';
import 'audio_output_sheet.dart';

import 'package:flutter/services.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import '../core/am_layout.dart';
import '../core/am_motion.dart';
import '../core/anim_scope.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/player_orientation.dart';
import '../core/skin_controller.dart';
import '../core/theme_preset.dart';
import '../local_music.dart';
import '../models.dart';
import '../remote_catalog.dart';
import '../music_feed.dart';
import '../music_lyrics.dart';
import '../music_platform.dart';
import '../music_quality.dart';
import '../song_credits.dart';
import '../player.dart';
import '../state.dart';
import '../system_volume.dart';
import 'am_chrome.dart';
import 'am_lossless_badge.dart';
import 'am_transport.dart';
import 'add_to_playlist_sheet.dart';
import 'common.dart';
import 'credits_sheet.dart';
import 'lyric_settings_sheet.dart';
import 'lyric_share_sheet.dart';
import 'lyrics_view.dart';
import 'more_actions.dart';
import 'music_queue_page.dart';
import 'song_share_sheet.dart';
// 旧版「模糊封面」底图已不再挂在播放页上（改由 mesh_backdrop.dart 的
// NowPlayingBackdrop 按 PlayerBackground 统一出图），这里只借用它的取色兜底
// 公式，所以把同名 widget 藏掉，避免与新的 NowPlayingBackdrop 撞名。
import 'now_playing_backdrop.dart' hide NowPlayingBackdrop;
import 'mesh_backdrop.dart';
import 'player_sheet.dart';
import 'sleep_sheet.dart';
import 'toast.dart';
import 'tune_sheet.dart';

/// 收藏星标弹跳曲线（0..1 → 缩放值）。
///
/// 三段式：1.0 → 1.28 → 0.94 → 1.0。峰值出现在 t = 0.45，两侧都精确回到
/// 1.0，尾段收得比头段短，读起来是「弹起来再轻轻坐回去」。
/// 纯函数，单测直接锁边界与峰值。
@visibleForTesting
double favoriteStarPopScale(double t) {
  final x = t.clamp(0.0, 1.0);
  if (x <= 0.45) {
    // 0 → 0.45：1.0 → 1.28（缓出，起步快收尾慢）。
    final u = x / 0.45;
    return 1.0 + 0.28 * (1.0 - math.pow(1.0 - u, 3));
  }
  if (x <= 0.72) {
    // 0.45 → 0.72：1.28 → 0.94（回落到原位以下）。
    final u = (x - 0.45) / 0.27;
    return 1.28 - 0.34 * (u * u * (3 - 2 * u));
  }
  // 0.72 → 1：0.94 → 1.0（轻轻坐回去）。
  final u = (x - 0.72) / 0.28;
  return 0.94 + 0.06 * (u * u * (3 - 2 * u));
}

/// 垂直拖动进度条时的精细速度档：手指离按下点越远，横向拖动越慢。
///
/// 纯函数，四档边界与 [scrubSpeedLabel] 一一对应；绝对值输入，向上/向下
/// 拉开都同样减速。Apple Music 的精细拖动就是靠「拉开=微调」这一个手势。
@visibleForTesting
double scrubSpeedMultiplier(double verticalOffsetDp) {
  final d = verticalOffsetDp.abs();
  if (d < 36.0) return 1.0;
  if (d < 72.0) return 0.5;
  if (d < 116.0) return 0.25;
  return 0.1;
}

/// 当前精细拖动档位的人话；1.0（常速）不显示胶囊。
@visibleForTesting
String? scrubSpeedLabel(double multiplier) {
  if (multiplier >= 0.99) return null;
  if (multiplier >= 0.49) return '半速拖动';
  if (multiplier >= 0.24) return '四分之一速';
  return '精细微调';
}

/// 音量条右端喇叭的声波档位（纯函数，供单测直接锁边界）。
///
/// 左端仍按「0 = 静音叉、其余 = 低波」保持既有契约；右端用三档声波可视化
/// 当前音量：低 ≤0.35 一声波、中 ≤0.70 两声波、高 三声波。
@visibleForTesting
IconData volumeRightSpeakerIcon(double volume) {
  if (volume <= 0.35) return AppIcons.volumeDown;
  if (volume <= 0.70) return AppIcons.volumeMid;
  return AppIcons.volumeUp;
}

/// 右端 SF `variableValue` 风格声波点亮档位（0..3，纯函数）。
///
/// 越过 0.01 / 0.35 / 0.70 三道坎时依次点亮第 1 / 2 / 3 道弧：
/// * `<= 0.01` → 0（静音，一道都不亮）；
/// * `<= 0.35` → 1；
/// * `<= 0.70` → 2；
/// * `> 0.70` → 3。
@visibleForTesting
int volumeWaveTier(double volume) {
  if (volume <= 0.01) return 0;
  if (volume <= 0.35) return 1;
  if (volume <= 0.70) return 2;
  return 3;
}

/// 音量条两端的喇叭外推（dp）：按住越深，两侧被推得越开。
///
/// 左喇叭往左、右喇叭往右，幅值对称，便于单测直接锁数值；不按压时为 0，
/// 所以静止时布局与既有版本逐像素一致。
@visibleForTesting
double volumeSpeakerNudge(double press, {required bool isRight}) {
  final p = press.clamp(0.0, 1.0);
  return isRight ? 3.5 * p : -3.5 * p;
}

/// 歌词 ↔ 待播清单的交叉淡入时长。
///
/// 早先退场 250ms（线性 `reverse`）与进场 250ms 各跑各的，中间还有 42ms 谁都
/// 不在的「死区」；[_queueHeader] 又用一条 500ms 的弹簧，三者节奏对不上，
/// 整段切换读起来是「先空一拍、再突然并到一半、最后停住」。现在统一 320ms
/// `easeInOutCubic`，两层用对称的错峰区间（见 [queueLyricLayerAlpha] /
/// [queuePanelAlpha]），过渡中途始终有一层在主位。
const Duration queueSwap = Duration(milliseconds: 320);

/// 退场层（歌词）的淡出区间：走到 65% 就已经完全透明，余下 35% 留给进场层收尾。
const Interval queueOutInterval = Interval(
  0.0,
  0.65,
  curve: Curves.easeOutCubic,
);

/// 进场层（待播清单）的淡入区间：前 25% 原地等着，让退场层先走半个身位，
/// 否则两层在同一时刻各占一半，糊成一层灰。
const Interval queueInInterval = Interval(
  0.25,
  1.0,
  curve: Curves.easeOutCubic,
);

/// 歌词层在 `q`（0 = 歌词、1 = 队列）处的透明度：退场用 [queueOutInterval]。
///
/// 反向（1 → 0）走的是同一条曲线的镜像 —— 一个 q 值对应一个不透明度，两个
/// 方向都不会出现「进场比退场快」的不对称手感。
@visibleForTesting
double queueLyricLayerAlpha(double q) =>
    1.0 - queueOutInterval.transform(q.clamp(0.0, 1.0));

/// 歌词层的轻缩放：1.0 → 0.96，与透明度同步退场（不出屏、不位移）。
@visibleForTesting
double queueLyricLayerScale(double q) =>
    lerpDouble(1.0, 0.96, 1.0 - queueLyricLayerAlpha(q))!;

/// 队列层在 `q` 处的透明度：进场用 [queueInInterval]。
@visibleForTesting
double queuePanelAlpha(double q) => queueInInterval.transform(q.clamp(0.0, 1.0));

/// 队列层的轻缩放：0.96 → 1.0，随 [queuePanelAlpha] 一起进场。
@visibleForTesting
double queuePanelScale(double q) =>
    lerpDouble(0.96, 1.0, queuePanelAlpha(q))!;

/// 把「正在播放的那首歌」转成可加入自定义歌单的 [MusicSong]。
///
/// 关键是 source 与 id：source 必须从 rid 前缀解析（QQ / 酷狗 / 咪咕都不是
/// 网易云），id 优先用专辑 id，其次取 rid 尾段整数，仍为 0 时用 rid 的
/// hash 兜底，确保不同曲目不会撞成同一个 bookId。
@visibleForTesting
MusicSong songFromPlaying(BookAudio book, Episode ep) {
  final rid = ep.rid;
  final platform = MusicPlatform.fromRid(rid) ?? MusicPlatform.netease;
  final tail = int.tryParse(rid.split(':').last) ?? 0;
  final id = book.albumId > 0
      ? book.albumId
      : (tail != 0 ? tail : (rid.hashCode & 0x7fffffff));
  return MusicSong(
    id: id,
    name: book.title,
    artist: book.artist,
    cover: book.cover,
    seconds: ep.duration,
    source: platform,
    rid: rid,
  );
}

/// 播放页的三种态。原地切换，不换路由 —— 这一条抄自 AppRhyme
/// （lib/mobile/pages/play_display_page.dart 的 enum PageState：
/// main / list / lyric）。
///
/// 为什么不用路由：这三种态共享同一张封面、同一个进度、同一条播放器状态，
/// 走路由就得把播放器当参数传来传去，还要处理「播放页在栈里被销毁时正在播」。
/// 原地切只是把中间那一格换成另一个 widget，返回键的语义也保持「关掉整页」。
enum NowPlayingPane { main, lyrics, queue }

/// 音乐模式的播放页（Apple Music 骨架）。
///
/// 与听书模式的 PlayView 并存，不是替换：有声书的播放页要选集数、倍速、
/// 跳过片头片尾、显示播讲人，那是另一套信息结构；歌的信息只有「一首、一个
/// 歌手、还有哪些歌要放」。硬塞进同一页会让两边都别扭，所以分两个文件、
/// 交互下拉态的封面矩形：横向走 [playerArtworkRect]，顶边锚在两阶段卡片上。
///
/// 与 [playerTopAnchoredArtworkRect] 的区别仅在容器路径：后者用线性的
/// [playerContainerRect]（被 collapse 单测逐像素锁定），这里用
/// [playerInteractiveDragRect] 的厚卡片。锚点偏移仍按同样的 mix 从胶囊内边距
/// 过渡到满屏封面顶部，保证飞行封面在卡片裁切框里始终完整可见。
///
/// [activeContainer] 是调用方按同一 [progress] 算好的两阶段卡片矩形，
/// [sourceContainer] / [targetContainer] 只用于算锚点偏移（胶囊内边距 → 满屏顶部）。
@visibleForTesting
Rect interactiveDragArtworkRect(
  Rect source,
  Rect target,
  Rect sourceContainer,
  Rect targetContainer,
  Rect activeContainer,
  double progress,
) {
  final p = progress.clamp(0.0, 1.0);
  final artwork = playerArtworkRect(source, target, p);
  final top = activeContainer.top +
      mix(
        source.top - sourceContainer.top,
        target.top - targetContainer.top,
        p,
      );
  return Rect.fromLTWH(artwork.left, top, artwork.width, artwork.height);
}

/// 由 Shell 按内容模式挑一个（见 lib/main.dart 的 nowPlaying 层）。
///
/// 版式照 Apple Music 的播放页：
/// 顶行 [收起键 · 正在播放 · 收藏]、方形封面、左对齐歌名/歌手、进度条、
/// 上一首/播放/下一首、底行 [歌词 · 音源 · 待播清单]。所有尺寸与配色取自
/// AmLayout / AmColors，不在这里写裸数字 —— 版式要能整体调。
class NowPlaying extends StatefulWidget {
  const NowPlaying({
    super.key,
    required this.state,
    required this.player,
    required this.palette,
    required this.dark,
    required this.onClose,
    this.onOpenSourceSheet,
    this.onOpenFailover,
    this.onDownloadCurrent,
    this.onSearchArtist,
    this.onOpenEpisodes,
    this.sheetProgress,
    this.sheetArtworkSource,
    this.sheetContainerSource,
    this.sheetInteractiveDrag = false,
    this.showBackground = true,
    this.fullBleedCover,
    this.onSheetDragStart,
    this.onSheetDragUpdate,
    this.onSheetDragEnd,
    this.onSheetDragCancel,
    this.volumeBridge,
    this.audioOutput,
    this.onToggleLandscape,
    this.manageImmersive = true,
  });

  final AppState state;
  final PlayerService player;
  final CoverPalette palette;

  /// 取深色还是浅色版式。音乐播放页不再强制暗色：Apple Music 浅色模式下
  /// 播放页是暖白底 + 黑字，用户白天在车里看得清。
  final bool dark;

  final VoidCallback onClose;

  /// 底行中间那个槽位（Apple Music 是 AirPlay）。本 App 没有 AirPlay，
  /// 换成「音源」面板：当前唱的这条链路是哪家、还能换给谁。
  final VoidCallback? onOpenSourceSheet;

  /// 听书跨源换源 / 错误横幅「换源」共用入口。为空 = 不摆可点的音源胶囊。
  ///
  /// 音乐 / B 站由页面自己开音质与换源表，听书交给宿主 showFailoverSheet。
  final VoidCallback? onOpenFailover;

  /// 「下载当前单曲/单集」入口（更多操作顶部快捷条）。为空 = 不摆下载胶囊。
  final VoidCallback? onDownloadCurrent;

  /// 点歌手名去搜这个歌手。为空 = 歌手只是字（没有搜索层的宿主时）。
  final ValueChanged<String>? onSearchArtist;

  /// 打开「选集」列表（B 站分 P / 有声书这类多回目）。为空 = 不摆选集入口。
  ///
  /// 入口不在底行（那一排要和听歌一模一样），而是挂在待播清单的标题行：
  /// 队列本身就是整本回目，选集补的是「下载整本 / 已缓存角标 / 正倒序」。
  final VoidCallback? onOpenEpisodes;

  final Animation<double>? sheetProgress;
  final Rect? sheetArtworkSource;
  final Rect? sheetContainerSource;

  /// 手指下拉收起期间用 [playerInteractiveDragRect] 的两阶段厚卡片来锚定封面，
  /// 保持飞行封面始终框在卡片里。false（默认）走原有精确路径，逐像素不变。
  final bool sheetInteractiveDrag;
  final bool showBackground;

  /// 是否启用顶到状态栏的 3:4 全出血动态封面。null 时从 [SkinScope] 读，
  /// 便于单测直接覆盖，也让没有皮肤作用域的宿主维持默认方形封面。
  final bool? fullBleedCover;

  /// 整页跟手下拉收起回调（由 Shell 驱动 `_playEnter`）：封面态全页空白/封面区
  /// 与详情态顶部抓手均可直接下拉缩回底部胶囊。
  final GestureDragStartCallback? onSheetDragStart;
  final GestureDragUpdateCallback? onSheetDragUpdate;
  final GestureDragEndCallback? onSheetDragEnd;
  final VoidCallback? onSheetDragCancel;

  /// 系统媒体音量桥。null = 页面自己建一只（Android 走 `STREAM_MUSIC`，
  /// 其它平台静默降级到 `player.setVolume`）。
  ///
  /// 留这个口子是为了单测：注一只带内存后端的桥，就能断言「拖到 0.37 时
  /// 真的下发过 0.37」，不必去 mock 平台通道。
  final SystemVolumeBridge? volumeBridge;

  /// 音频输出设备控制器。null 时页面自己惰性建一只，并在 dispose 时释放。
  ///
  /// 留这个口子是为了单测：注入一只 fake controller，就能断言外接蓝牙设备时
  /// 底部按钮高亮 / 显示设备名 / 点击弹出面板，不必 mock 平台通道。
  final AudioOutputController? audioOutput;

  /// 横屏切换入口。为空时回退到 [PlayerOrientation.instance.toggleLandscape]。
  final VoidCallback? onToggleLandscape;

  /// 是否由本页自行同步系统沉浸态。主壳托管时传 false，统一由主壳
  /// `_syncPlayerOrientation()` 收口管理，避免退场/叠加层期间互相打架。
  final bool manageImmersive;

  /// 封面按下暂停时的收缩比。Apple Music 用 0.88（AppleMusicArtworkMotion
  /// 那一档），与听书页的 0.75 不同 —— 那边是「整块舞台退后」，这边只是一张
  /// 方块轻轻一收。
  static const double artworkScalePaused = 0.88;
  static const Duration artworkScaleDuration = Duration(milliseconds: 420);

  /// 3:4 全出血封面的宽高比。屏宽满铺，高度 = 宽 × 1.18（3:4 视觉裁切区），
  /// 但绝不越过控制区；下沿由 ShaderMask 融进流体背景。
  /// 3:4 全出血封面的宽高比。屏宽满铺，高度 = 宽 × 1.18（3:4 视觉裁切区），
  /// 但绝不越过控制区；下沿由 ShaderMask 融进流体背景。
  static const double fullBleedAspect = 1.18;

  /// Ken Burns 呼吸：16 秒一个来回，1.0 → 1.06，缓入缓出地慢慢漂移。
  static const Duration fullBleedBreathDuration = Duration(seconds: 16);
  static const double fullBleedBreathScale = 1.06;
  static const Offset fullBleedBreathDrift = Offset(0.012, 0.009);

  @override
  State<NowPlaying> createState() => NowPlayingState();
}

/// 全出血封面高度：min(宽 × 1.18, 控制区顶 + 56)，与 [_fullBleedArtwork] 同一口径。
/// 纯函数，供呼吸漂移把比例位移换算成像素。
@visibleForTesting
double fullBleedArtworkHeight(double width, PlayPlan plan) {
  final wanted = width * NowPlaying.fullBleedAspect;
  return wanted.clamp(0.0, math.min(plan.controlsTop + 56, wanted)).toDouble();
}

/// 切档结束后的提示文案：失败/保持原档绝不报成功，档位不符分别说明。
///
/// 纯函数，便于单测穷举全部分支。`previous` 是回滚后仍在播的档位（给
/// keptPrevious 用），`preferred` 是偏好兜底文案。
String qualitySwitchResultToast({
  required MusicQuality picked,
  MusicQuality? actual,
  MusicQuality? previous,
  required MusicQuality preferred,
  String? error,
  QualitySwitchStatus status = QualitySwitchStatus.switched,
}) {
  if (status == QualitySwitchStatus.keptPrevious) {
    final fallback = (previous ?? preferred).label;
    return '${picked.label}暂不可用，已保持 $fallback';
  }
  if (status == QualitySwitchStatus.failed) {
    return '切换${picked.label}失败：${error ?? '未知错误'}';
  }
  if (error != null && error.isNotEmpty) return '切换${picked.label}失败：$error';
  if (actual == null || actual == picked) return '已切换为 ${picked.label}';
  if (actual.rank > picked.rank) {
    return '音源当前返回 ${actual.label}，暂未提供独立${picked.label}流';
  }
  return '已切换为 ${picked.label}（当前最高可用 ${actual.label}）';
}

class NowPlayingState extends State<NowPlaying> with TickerProviderStateMixin {
  /// 一次构造、长期复用的 merged listenable：动画builder 每帧重订阅会白白
  /// 分配对象并反复走 addListener/removeListener，这里统一在 initState 备好。
  late final Listenable _mergeFullBleed;
  late final Listenable _mergeLyricPane;
  late final Listenable _mergeQueuePane;
  late final Listenable _mergeControls;
  late final Listenable _mergeTitle;
  late final Listenable _mergeArtwork;
  late final Listenable _mergeVolume;
  late final Listenable _mergeQueueHeader;
  late final Listenable _mergePortraitLandscapeBtn;
  late final Listenable _mergeLandscapeRight;

  /// 正在切换的目标档；非 null 时胶囊显示加载态并挡掉重复点击。
  MusicQuality? _switchingQuality;

  /// 单测用：整页 `build` 次数。
  ///
  /// 进度 tick（`AppState.markProgress`）**不该**让它涨 —— 那是 Issue #9 的
  /// 核心契约：以前每 200ms 一次的全页重建（3884 行）必须彻底消失，进度只由
  /// 进度条那一格自己的 `ValueListenableBuilder<Duration>` 接。
  @visibleForTesting
  static int debugBuildCount = 0;

  @visibleForTesting
  double get debugControlsFade => _controlsFade.value;

  @visibleForTesting
  NowPlayingPane get debugPane => _pane;

  @visibleForTesting
  bool get debugIsLandscape => _isLandscape;

  bool backToSong() {
    if (_pane == NowPlayingPane.main) return false;
    _toPane(NowPlayingPane.main);
    return true;
  }

  NowPlayingPane _pane = NowPlayingPane.main;
  bool _lyricsControlsVisible = true;
  bool _controlsHidden = false;
  Timer? _controlsHideTimer;
  bool _wasPlaying = false;
  bool _isLandscape = false;
  bool _autoOpenedLyricsInLandscape = false;
  bool _userChangedPaneInLandscape = false;

  void _handleToggleLandscape() {
    final callback = widget.onToggleLandscape;
    if (callback != null) {
      callback();
    } else {
      unawaited(PlayerOrientation.instance.toggleLandscape(
        currentlyLandscape: _isLandscape,
      ));
    }
  }

  void _syncLandscapeState(bool isLandscape) {
    if (isLandscape == _isLandscape) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _isLandscape = isLandscape);
      // 主壳托管时沉浸态由 main.dart 的 _syncPlayerOrientation() 统一收口，
      // 独立挂载（manageImmersive == true）才由本页自行切换。
      if (widget.manageImmersive) {
        unawaited(PlayerOrientation.instance.setImmersive(isLandscape));
      }
      if (isLandscape) {
        _controlsHideTimer?.cancel();
        _lyricsControlsVisible = true;
        _controlsHidden = false;
        if (_controlsFade.value > 0.001) {
          _controlsFade.animateTo(0.0, curve: Curves.easeOutCubic);
        }
        if (_pane == NowPlayingPane.main && !_autoOpenedLyricsInLandscape) {
          _autoOpenedLyricsInLandscape = true;
          _toPane(NowPlayingPane.lyrics);
          _userChangedPaneInLandscape = false;
        }
      } else {
        if (_autoOpenedLyricsInLandscape && !_userChangedPaneInLandscape &&
            _pane == NowPlayingPane.lyrics) {
          _toPane(NowPlayingPane.main);
        }
        _autoOpenedLyricsInLandscape = false;
        _userChangedPaneInLandscape = false;
        if (_pane == NowPlayingPane.lyrics) {
          _armControlsHide();
        }
      }
    });
  }

  /// 歌词层已装载的歌词与当前行：由 [LyricsPane.onLinesLoaded] 回报，
  /// 打开「制作歌词分享卡」时直接复用，不重新联网取词。
  List<LyricLine> _loadedLyricLines = const <LyricLine>[];
  int _loadedLyricIndex = -1;

  /// 记录挂载瞬间的封面缩放初值：暂停态打开播放页时封面直接停在 0.88，
  /// 避免在展开飞行途从 1.0 又往回缩一截。
  late final double _initialPlayScale = _s.playing
      ? 1.0
      : NowPlaying.artworkScalePaused;

  void _armControlsHide() {
    // 横屏永不自动隐藏控制栏，绝不把 _controlsFade 推向 1.0。
    if (_isLandscape) return;
    _controlsHideTimer?.cancel();
    _wasPlaying = _s.playing;
    if (_pane != NowPlayingPane.lyrics ||
        !_lyricsControlsVisible ||
        !_s.playing) {
      return;
    }
    _controlsHideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _pane == NowPlayingPane.lyrics) {
        setState(() => _lyricsControlsVisible = false);
        _syncControlsFade();
      }
    });
  }

  void _toggleLyricsControls() {
    setState(() => _lyricsControlsVisible = !_lyricsControlsVisible);
    _syncControlsFade();
    _armControlsHide();
  }

  /// 控制区收起进度：0 = 完全可见，1 = 完全收起。
  ///
  /// 控制块下滑与歌词底部的渐隐带必须读同一个数 —— 上游就是一条
  /// `controlsFadeShift` 同时喂给两处（`AppleMusicPlayer.kt:259` 与 `:535-567`）。
  /// 早先控制块用 `TweenAnimationBuilder`、歌词没有渐隐带，于是控制条往下滑的
  /// 那 250ms 里，歌词已经直接顶到屏幕最底下、贴着滑走的按钮透出来。
  late final AnimationController _controlsFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  );

  /// 全出血封面的独立呼吸时钟。只在「播放中 + 主态 + 未开减动态」时循环，
  /// 暂停或切进歌词/队列后回到静止值 0，以后再播从 0 平滑接着走。
  late final AnimationController _fullBleedBreath = AnimationController(
    vsync: this,
    duration: NowPlaying.fullBleedBreathDuration,
  );

  void _syncFullBleedBreath() {
    final skin = SkinScope.maybeOf(context);
    final enabled =
        (widget.fullBleedCover ?? skin?.fullBleedCover ?? false) &&
        (skin?.animatedArt ?? true) &&
        _s.playing &&
        _pane == NowPlayingPane.main &&
        !MediaQuery.disableAnimationsOf(context);
    if (!enabled) {
      if (_fullBleedBreath.isAnimating) _fullBleedBreath.stop();
      if (_fullBleedBreath.value != 0) {
        _fullBleedBreath.animateTo(0, curve: Curves.easeOutCubic);
      }
      return;
    }
    if (!_fullBleedBreath.isAnimating) {
      _fullBleedBreath.repeat(reverse: true);
    }
  }

  void _syncControlsFade() {
    final hidden = _pane == NowPlayingPane.lyrics && !_lyricsControlsVisible;
    final target = hidden ? 1.0 : 0.0;
    // 歌词层用布尔量决定底部尾段是 0.2 还是 0.85；只有滑到两端才切换，
    // 中途重建会让整页动画掉帧，端点处控制区已经完全隐/显，看不出跳变。
    if ((_controlsFade.value - target).abs() < 0.001) {
      if (_controlsHidden != hidden) setState(() => _controlsHidden = hidden);
      _controlsFade.value = target;
      return;
    }
    _controlsFade.animateTo(target, curve: Curves.easeOutCubic).whenComplete(() {
      if (!mounted) return;
      // 竞态：动画跑着的这 250ms 里用户可能又点了一下歌词（或切回封面态），
      // 这时拿**进来时**算的 hidden 落状态，会把已经重新可见的控制区标成
      // 收起 —— 下一帧控制块就凭空滑走了。回调里重算一次当前真值。
      final nowHidden =
          _pane == NowPlayingPane.lyrics && !_lyricsControlsVisible;
      if (_controlsHidden != nowHidden) {
        setState(() => _controlsHidden = nowHidden);
      }
    });
  }

  /// 拖动进度条时的临时值（松手前不让位置流抢）。
  double? _dragValue;

  /// 垂直拉开进度条后的精细拖动档（null = 常速，不显示胶囊）。
  double? _scrubSpeed;

  /// 封面播放/暂停缩放：真弹簧（mass 1 / stiffness 260 / damping 24），
  /// 两端精确停在 1.0 与 0.88 —— [TweenAnimationBuilder] 仍在 build 里挂着
  /// 作为契约端点，实际绘制值由这条弹簧给出。
  ///
  /// **不再** `addListener(() => setState(() {}))`：那会在松手后那 300ms 里
  /// 逐帧重建整页树（3884 行），只为把封面放大约 12%。这条弹簧现在被并进
  /// 封面那一格局部的 `AnimatedBuilder`（见 `_buildStage` 的封面层），
  /// 每帧只重跑那一小块。
  late final AnimationController _artworkScaleSpring = AnimationController(
    vsync: this,
    lowerBound: NowPlaying.artworkScalePaused,
    upperBound: 1.0,
    value: _initialPlayScale,
  );

  static const SpringDescription _artworkScaleDescription =
      SpringDescription(mass: 1.0, stiffness: 260.0, damping: 24.0);

  SpringSimulation _artworkScaleSimulation(double to) => SpringSimulation(
    _artworkScaleDescription,
    _artworkScaleSpring.value,
    to,
    _artworkScaleSpring.velocity,
    snapToEnd: true,
  );

  void _syncArtworkScale() {
    final target = _s.playing ? 1.0 : NowPlaying.artworkScalePaused;
    if (Motion.reduced(context)) {
      _artworkScaleSpring.stop();
      _artworkScaleSpring.value = target;
      return;
    }
    if ((_artworkScaleSpring.value - target).abs() < 0.0001 &&
        !_artworkScaleSpring.isAnimating) {
      return;
    }
    _artworkScaleSpring.animateWith(_artworkScaleSimulation(target));
  }

  /// 进度条按下进度：0 = 常态，1 = 按下（轨道 7→12、整块 ×1.05、文字提亮）。
  ///
  /// 用 spring 而不是 tween（源码 dampingRatio 0.6 / stiffness 200）：7→12 这
  /// 一下是「弹出来」的，不是线性变粗；松手回落也带一点过冲。
  late final AnimationController _scrubPress = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  /// 松手后 UI 继续显示的目标位置。播放器还没跟上时（慢源要 1–3 秒）用它，
  /// 否则进度条会先弹回旧位置、再跳过去。
  Duration? _pendingSeek;
  Timer? _pendingSeekTimer;

  void _pressScrubber() {
    HapticFeedback.selectionClick();
    if (Motion.reduced(context)) {
      _scrubPress.value = 1;
      return;
    }
    _scrubPress.animateWith(
      AmMotion.scrubSimulation(
        _scrubPress.value,
        1,
        velocity: _scrubPress.velocity,
      ),
    );
  }

  void _releaseScrubber() {
    if (Motion.reduced(context)) {
      _scrubPress.value = 0;
      return;
    }
    _scrubPress.animateWith(
      AmMotion.scrubSimulation(
        _scrubPress.value,
        0,
        velocity: _scrubPress.velocity,
      ),
    );
  }

  // ── 系统媒体音量（Apple Music 那条音量槽位）────────────────────────────

  /// 音量桥：默认接管 Android 的 `STREAM_MUSIC`；测试可以整只注入。
  ///
  /// [initialVolume] 只在「读不到系统音量」的平台（桌面 / Web / flutter test）
  /// 生效 —— 那里音量条改的是应用自己的播放音量，起点必须是 `state.volume`。
  late final SystemVolumeBridge _volume =
      widget.volumeBridge ??
      SystemVolumeBridge(
        fallback: widget.player.setVolume,
        initialVolume: _s.volume,
      );

  // ── 音频输出（Android 版 AirPlay）────────────────────────────────────────

  /// 音频输出控制器：注入的归调用方管，自己建的自己 dispose。
  late final AudioOutputController _audioOutput =
      widget.audioOutput ?? AudioOutputController();

  bool get _ownsAudioOutput => widget.audioOutput == null;

  // ── 封面 / 收藏强调色同步 ────────────────────────────────────────────────

  /// 已经真正画出来的封面 URL。封面出现之前，收藏星标不切到新歌的强调色 ——
  /// 否则就是「星标先变色、封面还在淡入」的那半拍。
  String? _coverReadyUrl;

  /// 最近一次「封面已就绪」时解析出的强调色。新封面还没出来时沿用它，
  /// 而不是先退回中性白再跳一次。
  Color? _lastReadyAccent;

  /// 当前封面是否已经可见：无封面地址（纯文字歌）视为立即可见；
  /// `CoverCache` 里已有本地文件时也算（`CoverArt` 会立刻铺本地底图）。
  bool get _coverReady =>
      _cover.isEmpty ||
      _coverReadyUrl == _cover ||
      CoverCache.peekCachedPath(_cover) != null;

  /// [CoverArt.onImageReady]：封面画出来了，记下是哪一张，再触发一次重建
  /// 让收藏色跟上。同一张只记一次，避免每帧 setState。
  ///
  /// [url] 由调用点在 build 时捕获，而不是在这里读 `_cover`：post-frame 回调
  /// 可能跨过一次切歌，读当前值会把新歌误标成「已就绪」。
  void _onCoverRendered(String url) {
    if (!mounted || url.isEmpty || _coverReadyUrl == url) return;
    setState(() => _coverReadyUrl = url);
  }

  /// 音量条按下进度。与进度条同一个 spring（damping 0.6 / stiffness 200）：
  /// 7→12 的粗细与整行 1.05 的放大都读它，手指一按就弹，不等 tap 的 100ms。
  late final AnimationController _volumePress = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  /// 拖到 0.0 / 1.0 端点时对应侧喇叭的轻弹（一次 180ms 的缩放脉冲）。
  late final AnimationController _volumePulse = AnimationController(
    vsync: this,
    duration: AmLayout.volumeEndpointPulseDuration,
  );

  /// 上一次触发过端点反馈的一侧：-1 = 不在端点、0 = 左（0.0）、1 = 右（1.0）。
  ///
  /// 只在「刚进入端点」的那一下弹一次 + 一次 lightImpact。连着拖在端点上时
  /// 前后两帧都在端点，判据不成立，所以不会每帧刷震动。
  int _volumeEndpoint = -1;

  void _pressVolume() {
    _volume.beginUserInteraction();
    _volumePress.animateWith(
      AmMotion.scrubSimulation(
        _volumePress.value,
        1,
        velocity: _volumePress.velocity,
      ),
    );
  }

  void _releaseVolume() {
    _volume.endUserInteraction();
    _volumePress.animateWith(
      AmMotion.scrubSimulation(
        _volumePress.value,
        0,
        velocity: _volumePress.velocity,
      ),
    );
  }

  /// 拖动中：本地值立刻跟手（桥内部按 40ms 节流下发），并检查端点。
  void _onVolumeChanged(double value) {
    final next = value.clamp(0.0, 1.0);
    final prev = _volume.volume;
    _volume.setVolume(next);
    _noteVolumeEndpoint(prev, next);
  }

  /// 松手 / 点轨道：这一帧必须真的下发（否则节流窗口里的最后一格会丢），
  /// 然后回读一次系统真实档位（Android 是按档位量化的）。
  ///
  /// [value] 为 null 表示来自拖动结束：直接以 `_volume.volume` 为准，避免同帧内
  /// `onHorizontalDragUpdate` 与 `onHorizontalDragEnd` 连续触发时读到 `_VolumeTrack`
  /// 尚未重建的旧 `volume` 属性把音量拽回原位。
  void _onVolumeDone([double? value]) {
    final next = (value ?? _volume.volume).clamp(0.0, 1.0);
    final prev = _volume.volume;
    _volume.setVolume(next, flush: true);
    _noteVolumeEndpoint(prev, next);
    _volume.endUserInteraction();
  }

  /// 点两侧喇叭：一步 [AmLayout.volumeStep]，夹在 0..1。
  void _stepVolume(double delta) {
    final prev = _volume.volume;
    final next = (prev + delta).clamp(0.0, 1.0);
    _volume.setVolume(next, flush: true);
    _noteVolumeEndpoint(prev, next);
  }

  void _noteVolumeEndpoint(double prev, double next) {
    if (next <= 0.0001 && prev > 0.0001 && _volumeEndpoint != 0) {
      _volumeEndpoint = 0;
      _pulseVolumeEndpoint();
    } else if (next >= 0.9999 && prev < 0.9999 && _volumeEndpoint != 1) {
      _volumeEndpoint = 1;
      _pulseVolumeEndpoint();
    } else if (next > 0.0001 && next < 0.9999) {
      _volumeEndpoint = -1;
    }
  }

  void _pulseVolumeEndpoint() {
    _volumePulse.forward(from: 0);
    // 到底的那一下只给一次轻反馈：再重就是「震动器坏了」而不是「到头了」。
    HapticFeedback.lightImpact();
  }

  /// 两态主时钟：0 = 封面态，1 = 歌词态。
  ///
  /// 进度不是「切页动画的百分比」，而是整页的状态 —— 封面从 350 缩到 68、
  /// 歌名从封面底下飞到小封面右边、歌词从歌名行位置顶上视口，读的都是这一个
  /// 值（源码 `lyricAnimFraction`）。所以它必须是 spring 而不是 tween：
  /// 用户点到一半反悔，值从当前位置往回收，视觉上是一条路走回去，不会先弹回
  /// 起点再来一遍。
  late final AnimationController _lyric = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  /// 歌词 ↔ 队列的交叉淡入。与 [_lyric] 分开：队列是从封面态直接开的另一页，
  /// 它自己的进出只有一条 320ms 的对称曲线（退场层与进场层错开半个身位，
  /// 见 [queueLyricLayerAlpha] / [queuePanelAlpha]）。
  late final AnimationController _queue = AnimationController(
    vsync: this,
    duration: queueSwap,
  );
  late final AnimationController _queueHeader = AnimationController(
    vsync: this,
    duration: queueSwap,
  );

  bool _queueOpen = false;
  NowPlayingPane _lastDetailPane = NowPlayingPane.lyrics;
  bool _queuePrepared = false;
  final ValueNotifier<double> _queueHeaderOffset = ValueNotifier(0);
  final ValueNotifier<int> _queueReveal = ValueNotifier(0);

  /// 歌词列表的静默定位句柄：从待播清单切回歌词时先无动画把当前行放回焦点位。
  final LyricsPaneHandle _lyricsHandle = LyricsPaneHandle();

  /// 歌词层此刻是不是「当前这一页」。给 [LyricsPane.visible] 用：它在淡入
  /// 中途不该自己滚一下再停住（见 [LyricsPaneHandle.snapToCurrent]）。
  bool get _lyricOpen => _pane == NowPlayingPane.lyrics;

  AppState get _s => widget.state;

  @override
  void initState() {
    super.initState();
    // 这些 merged listenable 只依赖 State 自己持有的 controller，一次构造即可；
    // 放进 build/AnimatedBuilder 里会每帧新建并反复订阅/退订，动画越密越费。
    _mergeFullBleed = Listenable.merge(<Listenable>[_lyric, _fullBleedBreath]);
    _mergeLyricPane = Listenable.merge(<Listenable>[
      _lyric,
      _queue,
      _queueHeader,
      ?widget.sheetProgress,
    ]);
    _mergeQueuePane = Listenable.merge(<Listenable>[
      _lyric,
      _queue,
      _queueHeader,
      _queueHeaderOffset,
      ?widget.sheetProgress,
    ]);
    _mergeControls = Listenable.merge(<Listenable>[
      _controlsFade,
      ?widget.sheetProgress,
    ]);
    _mergeTitle = Listenable.merge(<Listenable>[
      _lyric,
      _queueHeader,
      _queueHeaderOffset,
      ?widget.sheetProgress,
    ]);
    _mergeArtwork = Listenable.merge(<Listenable>[
      _lyric,
      _queue,
      _queueHeader,
      _queueHeaderOffset,
      _artworkScaleSpring,
      ?widget.sheetProgress,
    ]);
    _mergeVolume = Listenable.merge(<Listenable>[
      _volume,
      _volumePress,
      _volumePulse,
    ]);
    _mergeQueueHeader = Listenable.merge(<Listenable>[_lyric, _queueHeader]);
    _mergePortraitLandscapeBtn = Listenable.merge(<Listenable>[
      _lyric,
      _controlsFade,
      ?widget.sheetProgress,
    ]);
    _mergeLandscapeRight = Listenable.merge(<Listenable>[_lyric, _queue]);
    // 播放页三态都直接读 AppState 与队列，所以两个源都要盯住：外层 main.dart 的
    // ListenableBuilder 只盯 _state，队列（PlayQueue 是独立 ChangeNotifier）改了
    // 它不会重建 —— 「待播清单里拖一下顺序」就会看起来没反应。
    //
    // 这里盯的是 structuralChanges 而不是 AppState 本体：播放器每 200ms 上报一次
    // 进度（`markProgress`），绑在 AppState 上等于每 200ms 重建一次整页 3884 行
    // 的树（Issue #9）。进度本身由进度条那一格自己的 ValueListenableBuilder 接。
    _s.structuralChanges.addListener(_refresh);
    _s.queue.addListener(_refresh);
    playerSheetAnimating.addListener(_flushRefresh);
    // 音量的初值与事件流从这一帧起接管：Android 上读的是 STREAM_MUSIC，
    // 其它平台读不到就保持 state.volume（桥内部静默降级）。
    _volume.start();
    // 音频输出：拉取一次设备列表并订阅热插拔。非 Android 上后端走安全降级，
    // 不碰任何未注册的 MethodChannel / EventChannel。
    unawaited(_audioOutput.start());
    _audioOutput.addListener(_refresh);
    // 呼吸时钟不在这里读 SkinScope / MediaQuery：initState 期间读 InheritedWidget
    // 会触发「dependOnInheritedWidgetOfExactType was called before initState
    // completed」，而这一帧本来就要由 build 里的 _syncFullBleedBreath 补齐。
  }

  @override
  void dispose() {
    if (_isLandscape && widget.manageImmersive) {
      unawaited(PlayerOrientation.instance.setImmersive(false));
    }
    _controlsHideTimer?.cancel();
    _pendingSeekTimer?.cancel();
    _scrubPress.dispose();
    _artworkScaleSpring.dispose();
    _volumePress.dispose();
    _volumePulse.dispose();
    // 注入进来的那只桥归调用方（测试）管：这里只把自己建的那只关掉，
    // 否则测试在 tearDown 里再 dispose 一次会撞「已销毁」。
    if (widget.volumeBridge == null) _volume.dispose();
    _audioOutput.removeListener(_refresh);
    if (_ownsAudioOutput) _audioOutput.dispose();
    _s.structuralChanges.removeListener(_refresh);
    _s.queue.removeListener(_refresh);
    playerSheetAnimating.removeListener(_flushRefresh);
    _lyric.dispose();
    _queue.dispose();
    _queueHeader.dispose();
    _queueHeaderOffset.dispose();
    _queueReveal.dispose();
    _controlsFade.dispose();
    _fullBleedBreath.dispose();
    super.dispose();
  }

  bool _refreshPending = false;

  void _flushRefresh() {
    if (!playerSheetAnimating.value && _refreshPending) {
      _refreshPending = false;
      if (mounted) setState(() {});
    }
  }

  void _refresh() {
    if (_wasPlaying != _s.playing) {
      _armControlsHide();
      _syncFullBleedBreath();
      _syncArtworkScale();
    }
    if (playerSheetAnimating.value) {
      _refreshPending = true;
      return;
    }
    if (mounted) setState(() {});
  }

  bool get _dark => widget.dark;

  /// 当前这首。歌是「单集专辑」，所以 bookId + epIndex 一定指得到唯一一条。
  BookAudio? get _book => _s.book(_s.bookId);
  Episode? get _ep => _s.episode(_s.bookId, _s.epIndex);

  String get _title => _book?.title ?? _s.metaOf(_s.bookId).title;
  String get _artist => _book?.artist ?? _s.metaOf(_s.bookId).artist;

  /// 播放页副标：音乐给歌手，听书（非音乐 rid）给当前回目标题。
  ///
  /// 通知卡里一直是「第001集 白纸人」，播放页却只有书名和来源，听到一半
  /// 回桌面再回来就不知道在第几集。回目标题与书名相同（或为空）时仍回落
  /// 到歌手，避免副标重复主标。
  String get _subtitle {
    final ep = _ep;
    if (ep != null && MusicPlatform.fromRid(ep.rid) == null) {
      final total = _s.totalOf(_s.bookId);
      final t = ep.title.trim();
      // 多回目（B 站分 P / 有声书）把「第几集 · 共几集」写进副标：否则播放页
      // 只看得见书名，根本不知道自己停在整条视频的第几个分 P，也没法预判还有几段。
      final pos = total > 1 ? '第 ${ep.shownIndex} 集 · 共 $total 集' : '';
      if (pos.isNotEmpty) {
        return (t.isNotEmpty && t != _title) ? '$t · $pos' : pos;
      }
      if (t.isNotEmpty && t != _title) return t;
    }
    return _artist;
  }

  String get _cover => _book?.cover ?? '';

  /// 切歌身份：进度、播放态、歌词行都不换曲。同一首歌换源时 bookId/epIndex
  /// 不变，封面 URL 会变，但那是「同一首」的换链，不在这里做整页切歌过渡。
  String get _trackKey => '${_s.bookId}:${_s.epIndex}';

  Duration get _total {
    if (_s.duration > Duration.zero) return _s.duration;
    final secs = _ep?.duration ?? 0;
    return secs > 0 ? Duration(seconds: secs) : Duration.zero;
  }

  Duration get _position => _s.position;

  /// 切态 = 给两个时钟换目标，不是换一个 widget。
  ///
  /// `_pane` 现在只是「手上的状态机」，真正被画出来的东西全由两个 controller
  /// 的值决定。这也是为什么抓手能「先回封面、再关整页」——回封面是 p 归零，
  /// 关页才是路由层的事，两件事不互相干扰。
  void _toPane(NowPlayingPane pane) {
    // 非自动路径在横屏主动切 pane，退出横屏时不再把自动打开的歌词 pane 复位。
    if (_isLandscape && _autoOpenedLyricsInLandscape) {
      _userChangedPaneInLandscape = true;
    }
    if (pane == NowPlayingPane.lyrics) {
      // 与队列键同一套语义：已经在歌词态时再点一次回封面。
      // 早先这里直接 return，第三颗按钮变成单向门 —— 进得去出不来，只能
      // 先点歌词区把控制条叫回来再猜别的出口。
      if (_pane == NowPlayingPane.lyrics) {
        _toPane(NowPlayingPane.main);
        return;
      }
      setState(() => _pane = NowPlayingPane.lyrics);
      _lyricsControlsVisible = true;
      _armControlsHide();
      _setDetail(NowPlayingPane.lyrics);
      return;
    }
    if (pane == NowPlayingPane.queue) {
      if (_pane == NowPlayingPane.queue) {
        _toPane(NowPlayingPane.main);
        return;
      }
      setState(() => _pane = NowPlayingPane.queue);
      _setDetail(NowPlayingPane.queue);
      // 已经建好的队列页不会重新 initState：每次点进来都重新滚到当前这一条。
      _queueReveal.value++;
      return;
    }
    final settled = !_queueOpen && _lyric.value == 0;
    if (settled) {
      if (_pane != NowPlayingPane.main) {
        setState(() => _pane = NowPlayingPane.main);
      }
      return;
    }
    setState(() => _pane = NowPlayingPane.main);
    _setDetail(NowPlayingPane.main);
  }

  void _setDetail(NowPlayingPane pane) {
    _syncFullBleedBreath();
    if (pane != NowPlayingPane.lyrics) _controlsHideTimer?.cancel();
    // 离开歌词态时控制区恒可见，渐隐带必须跟着收回到 0，
    // 否则下次进歌词会从「已经收起」的位置开始滑。
    _syncControlsFade();
    final showDetail = pane != NowPlayingPane.main;
    final showLyrics = pane == NowPlayingPane.lyrics;
    // 待播清单 → 歌词：先无动画把当前行静默摆回焦点位，再开始 320ms 交叉淡入。
    // 否则 LyricsPane 在淡入途中接到 visible=true 才去定位，用户会看到歌词
    // 从上一首的位置「跳滚」一下（Issue #11）。
    if (showLyrics && _lastDetailPane == NowPlayingPane.queue) {
      _lyricsHandle.snapToCurrent();
    }
    _queueOpen = showDetail && !showLyrics;
    if (showDetail) _lastDetailPane = pane;
    if (pane == NowPlayingPane.queue) _queuePrepared = true;
    if (showDetail) {
      if (showLyrics) {
        // 反向：从当前进度平滑退回，不重头开始（中途反悔也不会闪一下）。
        _queue.animateBack(
          0,
          duration: queueSwap,
          curve: Curves.easeInOutCubic,
        );
      } else {
        _queue.animateTo(
          1,
          duration: queueSwap,
          curve: Curves.easeInOutCubic,
        );
      }
      // 头部与内容同一条 320ms 曲线（原先是一条 500ms 弹簧、一条 250ms 线性，
      // 两者脱节：内容都落定了，封面那行还在半路）。从当前值出发，中途反向
      // 也能连续接管。
      _queueHeader.animateTo(
        showLyrics ? 0 : 1,
        duration: queueSwap,
        curve: Curves.easeOutCubic,
      );
    } else {
      _queue.animateTo(
        _lastDetailPane == NowPlayingPane.queue ? 1 : 0,
        duration: queueSwap,
        curve: Curves.easeInOutCubic,
      );
      _queueHeader.animateTo(
        _lastDetailPane == NowPlayingPane.queue ? 1 : 0,
        duration: queueSwap,
        curve: Curves.easeOutCubic,
      );
    }
    _driveLyric(to: showDetail ? 1 : 0);
  }

  void _driveLyric({required double to}) {
    if ((_lyric.value - to).abs() < 0.0001) return;
    _lyric.animateWith(
      AmMotion.lyricSimulation(_lyric.value, to, velocity: _lyricVelocity),
    );
  }

  /// 当前速度（progress / 秒）。spring 接管时要带上，否则动画中途反向会
  /// 顿一下 —— 减速到 0 再重新加速，看得出断点。
  double get _lyricVelocity => _lyric.velocity;

  /// 松手才真的 seek。
  ///
  /// 三件事必须一起做，否则「拖完松手」这一段是坏的：
  /// 1. 一次 LongPress 触感 —— 源码 `HapticFeedbackType.LongPress`，这是「落地」
  ///    的唯一反馈，进度条本身不动，没有触感就分不清是拖到了还是没拖到；
  /// 2. 写 pendingSeek 锁 1000ms —— 慢源换位置要 1–3 秒，不锁的话 UI 会先弹回
  ///    旧位置再跳一次，看起来像「拖了没用」；
  /// 3. 再发 seek。
  void _seekTo(double fraction) {
    final total = _total;
    if (total <= Duration.zero) return;
    final ms = (total.inMilliseconds * fraction.clamp(0.0, 1.0)).round();
    final target = Duration(milliseconds: ms);
    // Flutter 没有 LongPress 这一档，heavyImpact 是 Android 上最接近的那一下
    // （源码 HapticFeedbackType.LongPress → 长振动）。
    HapticFeedback.heavyImpact();
    _pendingSeekTimer?.cancel();
    setState(() => _pendingSeek = target);
    _pendingSeekTimer = Timer(AmLayout.pendingSeekHold, () {
      if (!mounted) return;
      setState(() => _pendingSeek = null);
    });
    widget.player.seek(target);
  }

  @override
  Widget build(BuildContext context) {
    debugBuildCount += 1;
    // 先读 SkinScope：InheritedNotifier 的依赖要在这里登记，开关切换后才会重建。
    final skin = SkinScope.maybeOf(context);
    final tracking = skin?.letterSpacing ?? MeiloType.defaultTracking;
    // 播放页背景只认 skin.playerBackground —— 与全局主题（themeSource /
    // preset / coverMood）完全无关，设置页「播放页」那一段是唯一入口。
    final bgMode = skin?.playerBackground ?? PlayerBackground.cover;
    // initState 里不能安全读 MediaQuery / SkinScope，呼吸时钟改由这里每帧同步。
    _syncFullBleedBreath();
    final fullBleed =
        widget.fullBleedCover ??
        SkinScope.maybeOf(context)?.fullBleedCover ??
        false;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: Colors.transparent,
        child: LayoutBuilder(
          builder: (context, outerBox) {
            final outerIsLandscape = AmLayout.isLandscapePlay(
              Size(outerBox.maxWidth, outerBox.maxHeight),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                // 底图单独一层边界：展开/收起结束后它要把 45σ 模糊挂回去，
                // 那一次重栅格只该重画这张整屏底图，不该把封面/歌词/进度条
                // 一起重画（实测动画收尾 +710ms 那一帧的尖峰就是整页重录）。
                if (widget.showBackground)
                  RepaintBoundary(
                    child: NowPlayingBackdrop(
                      mode: bgMode,
                      coverUrl: _cover,
                      palette: widget.palette,
                      playing: _s.playing,
                      staticMode: _s.meshStatic,
                      fallbackColor: const Color(0xFF24262B),
                    ),
                  ),
                // 全出血封面真正从屏幕最顶缘（y=0）起铺，压在 SafeArea 之外：
                // 状态栏下方也要是同一张封面，而不是被安全区切掉一条。尺寸与
                // 呼吸/漂移仍按舞台的 PlayPlan 计算，保持逐像素一致。
                if (fullBleed)
                  Builder(
                    builder: (context) {
                      final topInset = MediaQuery.paddingOf(context).top;
                      final plan = AmLayout.playPlan(
                        Size(
                          outerBox.maxWidth,
                          outerBox.maxHeight - topInset,
                        ),
                      );
                      final Widget layer = outerIsLandscape
                          ? _landscapeAmbientCoverLayer(
                              outerBox.maxWidth,
                              outerBox.maxHeight,
                            )
                          : Align(
                              alignment: Alignment.topLeft,
                              widthFactor: 1,
                              heightFactor: 1,
                              child: SizedBox(
                                width: outerBox.maxWidth,
                                height: fullBleedArtworkHeight(
                                  outerBox.maxWidth,
                                  plan,
                                ),
                                child: _fullBleedLayer(
                                  outerBox.maxWidth,
                                  plan,
                                  topInset,
                                ),
                              ),
                            );
                      final sheetAnim = widget.sheetProgress;
                      // 展开/收起时整张全出血封面跟着 sheetProgress 淡入淡出，
                      // 不再在某一帧硬弹出。child 是同一个实例，每帧只重建一层 Opacity。
                      return sheetAnim == null
                          ? layer
                          : AnimatedBuilder(
                              animation: sheetAnim,
                              child: layer,
                              builder: (context, child) => Opacity(
                                opacity: playerContentAlpha(
                                  sheetAnim.value.clamp(0.0, 1.0),
                                ),
                                child: child,
                              ),
                            );
                    },
                  ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, box) => _buildStage(
                      box,
                      tracking,
                      isLandscape: outerIsLandscape,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ── 横屏播放舞台（iOS 27：左封面+控制 / 右同步歌词）─────────────────────

  bool get _queueMounted => _queuePrepared;

  /// 竖屏右上角的小横屏入口；36×36 命中区，颜色克制，不碰 AppIcons.*。
  Widget _buildPortraitLandscapeButton() {
    final color = (_dark ? Colors.white : Colors.black).withValues(alpha: 0.48);
    return AnimatedBuilder(
      animation: _mergePortraitLandscapeBtn,
      builder: (context, _) {
        final sheetProgress = (widget.sheetProgress?.value ?? 1.0).clamp(
          0.0,
          1.0,
        );
        final controlsVisible = 1.0 - _controlsFade.value.clamp(0.0, 1.0);
        final detailFade = lerpDouble(
          1.0,
          controlsVisible,
          _lyric.value.clamp(0.0, 1.0),
        )!;
        final alpha = playerContentAlpha(sheetProgress) * detailFade;
        return Opacity(
          opacity: alpha,
          child: IgnorePointer(
            ignoring: sheetProgress < 0.99 || detailFade < 0.1,
            child: SizedBox(
              width: 36,
              height: 36,
              child: IconButton(
                key: const Key('am-landscape-toggle'),
                tooltip: '横屏播放',
                splashRadius: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                icon: Icon(
                  AppIcons.orientationLandscape,
                  size: 18,
                  color: color,
                ),
                onPressed: _handleToggleLandscape,
              ),
            ),
          ),
        );
      },
    );
  }

  /// 横屏舞台：同一条纵向拖拽手势 + 四层几何（右栏 / 变形控制区 / 封面 / 工具胶囊）。
  Widget _buildLandscapeStage(BoxConstraints box, double tracking) {
    final w = box.maxWidth;
    final h = box.maxHeight;
    final plan = AmLayout.landscapePlayPlan(Size(w, h));
    final canStageDrag =
        _pane == NowPlayingPane.main && widget.onSheetDragUpdate != null;
    final canLeftDrag =
        _pane != NowPlayingPane.main && widget.onSheetDragUpdate != null;

    Widget stage = Stack(
      fit: StackFit.expand,
      children: [
        // 左栏拖拽退出手势：歌词/队列态下仍可从左侧或封面下滑收起，不干扰右栏滚动。
        if (canLeftDrag)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: plan.rightPaneRect.left,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart:
                  canLeftDrag ? widget.onSheetDragStart : null,
              onVerticalDragUpdate:
                  canLeftDrag ? widget.onSheetDragUpdate : null,
              onVerticalDragEnd: canLeftDrag ? widget.onSheetDragEnd : null,
              onVerticalDragCancel:
                  canLeftDrag ? widget.onSheetDragCancel : null,
              child: const SizedBox.expand(),
            ),
          ),
        // 1. 右栏：歌词 ↔ 队列错峰交接，整体随 _lyric 从聚焦态滑入。
        Positioned.fromRect(
          rect: plan.rightPaneRect,
          child: AnimatedBuilder(
            animation: _mergeLandscapeRight,
            builder: (context, _) {
              final p = _lyric.value.clamp(0.0, 1.0);
              final q = _queue.value.clamp(0.0, 1.0);
              return Transform.translate(
                offset: Offset((1 - p) * 28.0, 0),
                child: Transform.scale(
                  scale: lerpDouble(0.97, 1.0, p)!,
                  alignment: Alignment.centerLeft,
                  child: Opacity(
                    opacity: p,
                    child: IgnorePointer(
                      ignoring: p < 0.08,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Opacity(
                            opacity: queueLyricLayerAlpha(q),
                            child: Transform.scale(
                              scale: queueLyricLayerScale(q),
                              child: IgnorePointer(
                                ignoring: q > 0.2,
                                child: _buildLandscapeLyrics(tracking),
                              ),
                            ),
                          ),
                          if (_queueMounted)
                            Offstage(
                              offstage: q <= 0.001 || p <= 0.001,
                              child: Opacity(
                                opacity: queuePanelAlpha(q),
                                child: Transform.scale(
                                  scale: queuePanelScale(q),
                                  child: IgnorePointer(
                                    ignoring: q < 0.2,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 48),
                                      child: MusicQueuePage(
                                        state: _s,
                                        player: widget.player,
                                        revealCurrentOnOpen: true,
                                        revealSignal: _queueReveal,
                                        onOpenEpisodes: _hasEpisodes
                                            ? widget.onOpenEpisodes
                                            : null,
                                        dark: _dark,
                                        tracking: tracking,
                                        accent: MeiloAccent.resolve(
                                          widget.palette.accent,
                                          isDark: _dark,
                                        ),
                                        padding: const EdgeInsets.fromLTRB(
                                          4,
                                          8,
                                          8,
                                          24,
                                        ),
                                        currentHeader: const SizedBox.shrink(),
                                      ),
                                    ),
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
          ),
        ),
        // 2. 变形控制区：聚焦态在右半、分栏态落到左列封面下方。
        AnimatedBuilder(
          animation: _lyric,
          builder: (context, _) {
            final p = _lyric.value.clamp(0.0, 1.0);
            final rect = plan.controlsRectAt(p);
            final scale = lerpDouble(plan.focusScale, plan.splitScale, p)!;
            final baseH = lerpDouble(
              plan.focusControlsBaseHeight,
              plan.splitControlsBaseHeight,
              p,
            )!;
            return Positioned.fromRect(
              rect: rect,
              child: _buildLandscapeControls(
                tracking,
                plan: plan,
                p: p,
                width: rect.width,
                height: rect.height,
                scale: scale,
                baseHeight: baseH,
              ),
            );
          },
        ),
        // 3. 封面：同点插值位置上叠播放/暂停的轻微缩放。
        // 封面解码尺寸固定取两态最大值并提到外层 child，避免聚焦↔分栏过渡中
        // 每帧改变 memCacheWidth 触发缓存未命中与占位闪烁。
        AnimatedBuilder(
          animation: _lyric,
          child: _artworkImage(
            math.max(plan.focusArtRect.width, plan.splitArtRect.width),
          ),
          builder: (context, coverChild) {
            final p = _lyric.value.clamp(0.0, 1.0);
            final rect = plan.artRectAt(p);
            final radius = plan.artCornerRadiusAt(p);
            return Positioned.fromRect(
              rect: rect,
              child: AnimatedBuilder(
                animation: _mergeArtwork,
                child: coverChild,
                builder: (context, child) => TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    begin: _s.playing ? 1.0 : 0.94,
                    end: _s.playing ? 1.0 : 0.94,
                  ),
                  duration: NowPlaying.artworkScaleDuration,
                  curve: Curves.easeOutCubic,
                  builder: (context, playScale, _) => Transform.scale(
                    scale: playScale,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.player.toggle,
                      onVerticalDragStart:
                          canLeftDrag ? widget.onSheetDragStart : null,
                      onVerticalDragUpdate:
                          canLeftDrag ? widget.onSheetDragUpdate : null,
                      onVerticalDragEnd: canLeftDrag ? widget.onSheetDragEnd : null,
                      onVerticalDragCancel:
                          canLeftDrag ? widget.onSheetDragCancel : null,
                      child: _artworkShell(
                        cornerRadius: radius,
                        shadowStrength: lerpDouble(1.0, 0.72, p)!,
                        child: child!,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        // 4. 右上角毛玻璃工具胶囊：竖屏切换 + 收起。
        _buildLandscapeTopActions(),
        // 5. 错误横幅（仅播放失败时浮出）。
        if (_showErrorBanner) _errorBanner(),
      ],
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: canStageDrag ? widget.onSheetDragStart : null,
      onVerticalDragUpdate: canStageDrag ? widget.onSheetDragUpdate : null,
      onVerticalDragEnd: canStageDrag ? widget.onSheetDragEnd : null,
      onVerticalDragCancel: canStageDrag ? widget.onSheetDragCancel : null,
      child: stage,
    );
  }

  /// 横屏右栏歌词：与 [_buildLyrics] 同参数/同 Key，只把控制区从栏内移走。
  Widget _buildLandscapeLyrics(double tracking) {
    final rid = _ep?.rid ?? '';
    final total = _s.totalOf(_s.bookId);
    final epName = _ep?.name.trim() ?? '';
    final lyricTitle = total > 1 && epName.isNotEmpty ? epName : _title;
    final isMusicLyrics = MusicPlatform.fromRid(rid) != null ||
        rid.startsWith('bili:') ||
        LocalTrack.isLocalRid(rid) ||
        rid.trim().isEmpty;
    return LyricsPane(
      rid: rid,
      music: isMusicLyrics,
      controller: _s.activeLyrics,
      simplified: _s.lyricSimplified,
      visible: _lyricOpen && !_queueOpen,
      handle: _lyricsHandle,
      controlsVisible: false,
      position: _position,
      positionListenable: _s.positionListenable,
      playing: _pane == NowPlayingPane.lyrics &&
          _s.playing &&
          amQueueDetailAlpha(_queue.value) < 0.99,
      speed: _s.speed,
      tracking: tracking,
      onTap: () {},
      onSeek: (at) => widget.player.seek(at),
      onLine: _s.markLyricCursor,
      onActiveIndexChanged: (index) {
        _loadedLyricIndex = index;
      },
      onLinesLoaded: (lines, index) {
        _loadedLyricLines = lines;
        _loadedLyricIndex = index;
      },
      title: lyricTitle,
      artist: _artist,
      album: '',
      duration: _total > Duration.zero
          ? _total
          : (_ep != null && _ep!.duration > 0
              ? Duration(seconds: _ep!.duration)
              : null),
      dark: widget.dark,
      lyricScale: _s.lyricScale,
      lyricAlign: _s.lyricAlign,
      lyricFont: _s.lyricFont,
      lyricGlowSpeed: _s.lyricGlowSpeed,
      showTranslation: _s.showLyricTranslation,
      showRomaji: _s.showLyricRomaji,
      onToggleTranslation: () =>
          _s.markShowLyricTranslation(!_s.showLyricTranslation),
      onToggleRomaji: () => _s.markShowLyricRomaji(!_s.showLyricRomaji),
      lyricOffsetMs: _s.effectiveLyricOffsetMs(_ep?.rid ?? ''),
      topFade: 52,
      bottomFade: 56,
      controlsTop: null,
    );
  }

  /// 横屏变形控制区：所有间距之和在任意 p∈[0,1] 恒等于 [baseHeight]，零 RenderFlex 溢出。
  Widget _buildLandscapeControls(
    double tracking, {
    required LandscapePlayPlan plan,
    required double p,
    required double width,
    required double height,
    required double scale,
    required double baseHeight,
  }) {
    final contentW = (width / scale).clamp(180.0, 600.0);
    // 音量段（含前后间距）从聚焦态 46 平滑过渡到分栏态 40 或 0。
    final volH = lerpDouble(
      46.0,
      plan.splitShowVolume ? 40.0 : 0.0,
      p,
    )!;
    final volUnit = volH / 46.0;
    return ClipRect(
      child: SizedBox(
        width: width,
        height: height,
        child: OverflowBox(
          minWidth: contentW,
          maxWidth: contentW,
          minHeight: baseHeight,
          maxHeight: baseHeight,
          alignment: Alignment.topCenter,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topCenter,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.15,
              child: Column(
                mainAxisSize: MainAxisSize.max,
                children: [
                  SizedBox(
                    height: 52.0,
                    child: OverflowBox(
                      minWidth: contentW,
                      maxWidth: contentW,
                      minHeight: 0,
                      maxHeight: 64.0,
                      alignment: Alignment.centerLeft,
                      child: _buildTitleRow(tracking, p: 0),
                    ),
                  ),
                  SizedBox(height: lerpDouble(8.0, 6.0, p)!),
                  _buildScrubber(tracking),
                  SizedBox(height: lerpDouble(12.0, 8.0, p)!),
                  SizedBox(
                    height: lerpDouble(68.0, 62.0, p)!,
                    child: _buildTransport(),
                  ),
                  if (plan.splitShowVolume) ...[
                    SizedBox(height: lerpDouble(8.0, 6.0, p)!),
                    SizedBox(
                      width: contentW,
                      height: AmLayout.volumeRowHeight,
                      child: _buildVolumeBar(),
                    ),
                    SizedBox(height: lerpDouble(10.0, 6.0, p)!),
                  ] else if (p < 0.999) ...[
                    SizedBox(height: 8.0 * volUnit),
                    SizedBox(
                      height: AmLayout.volumeRowHeight * volUnit,
                      child: ClipRect(
                        child: IgnorePointer(
                          ignoring: p > 0.2,
                          child: Opacity(
                            opacity: (1.0 - p * 1.6).clamp(0.0, 1.0),
                            child: OverflowBox(
                              minWidth: contentW,
                              maxWidth: contentW,
                              minHeight: AmLayout.volumeRowHeight,
                              maxHeight: AmLayout.volumeRowHeight,
                              alignment: Alignment.topCenter,
                              child: SizedBox(
                                width: contentW,
                                height: AmLayout.volumeRowHeight,
                                child: _buildVolumeBar(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: 10.0 * volUnit),
                  ],
                  SizedBox(height: lerpDouble(0.0, 4.0, p)!),
                  SizedBox(height: AmLayout.actionHit, child: _buildBottomRow()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 右上角悬浮毛玻璃胶囊：竖屏播放 + 收起播放页。
  Widget _buildLandscapeTopActions() {
    final ink = (_dark ? Colors.white : Colors.black).withValues(alpha: 0.82);
    Widget button({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
    }) =>
        SizedBox(
          width: 36,
          height: 36,
          child: IconButton(
            key: key,
            tooltip: tooltip,
            splashRadius: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: Icon(icon, size: 18, color: ink),
            onPressed: onTap,
          ),
        );
    return Positioned(
      top: 8,
      right: 12,
      child: Container(
        key: const Key('am-landscape-top-actions'),
        decoration: BoxDecoration(
          color: (_dark ? Colors.black : Colors.white).withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: ink.withValues(alpha: 0.14),
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(
              key: const Key('am-landscape-toggle'),
              icon: AppIcons.orientationPortrait,
              tooltip: '竖屏播放',
              onTap: _handleToggleLandscape,
            ),
            SizedBox(
              width: 1,
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ink.withValues(alpha: 0.22),
                ),
              ),
            ),
            button(
              key: const Key('am-landscape-close'),
              icon: AppIcons.chevronDown,
              tooltip: '收起播放页',
              onTap: widget.onClose,
            ),
          ],
        ),
      ),
    );
  }

  // ── 舞台 ────────────────────────────────────────────────────────────────

  /// 外层全出血层：封面从 y=0 起铺，顶端盖一层柔和暗纱托住状态栏白字与抓手。
  ///
  /// 放在 SafeArea 外侧，LayoutBuilder 拿到整屏尺寸；高度仍按舞台去掉
  /// topInset 后的 PlayPlan 算，呼吸 / 漂移 / Fade 与舞台内的小封面同帧。
  Widget _fullBleedLayer(double width, PlayPlan plan, double topInset) {
    final height = fullBleedArtworkHeight(width, plan);
    return AnimatedBuilder(
      animation: _mergeFullBleed,
      builder: (context, child) {
        final fade = (1 - _lyric.value * 1.4).clamp(0.0, 1.0);
        if (fade <= 0.001 || _lyric.value >= 0.99) {
          return const SizedBox.shrink();
        }
        final breath = (SkinScope.maybeOf(context)?.animatedArt ?? true)
            ? _fullBleedBreath.value
            : 0.0;
        final eased = Curves.easeInOut.transform(breath);
        final scale = 1 + (NowPlaying.fullBleedBreathScale - 1) * eased;
        final drift = Offset(
          NowPlaying.fullBleedBreathDrift.dx * width * eased,
          NowPlaying.fullBleedBreathDrift.dy * height * eased,
        );
        // 顶层暗纱：topInset+52dp 处从黑 34% 淡到透明，保证状态栏白字与
        // 18dp 处的抓手在亮封面上也读得清。
        final scrimHeight = topInset + 52;
        // 暗纱与封面一起做呼吸/漂移，挂在同一个 Stack 里。Stack 的 fit 用
        // expand 让默认非定位子项铺满，暗纱用 Positioned 固定在顶端。
        return IgnorePointer(
          child: Opacity(
            opacity: fade,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topCenter,
              child: Transform.translate(
                offset: drift,
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    child!,
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: scrimHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.34),
                              Colors.black.withValues(alpha: 0),
                            ],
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
      // 把全屏 ShaderMask 预先栅格化成独立图层：60fps 的呼吸 Transform
      // 只搬运 GPU 纹理，不再每帧重算整屏 dstIn 渐变。
      child: RepaintBoundary(child: _fullBleedArtwork(width, plan)),
    );
  }

  /// 横屏环境封面：左 ~58% 宽贴顶满高的封面，向右用 dstIn 水平渐变融进
  /// [MeshFlowBackdrop] 流体底，保留同一条 Ken Burns 呼吸时钟。
  Widget _landscapeAmbientCoverLayer(double width, double height) {
    final coverW = width * 0.58;
    return AnimatedBuilder(
      animation: _mergeFullBleed,
      builder: (context, child) {
        final breath = (SkinScope.maybeOf(context)?.animatedArt ?? true)
            ? _fullBleedBreath.value
            : 0.0;
        final eased = Curves.easeInOut.transform(breath);
        final scale = 1 + (NowPlaying.fullBleedBreathScale - 1) * eased;
        final drift = Offset(
          NowPlaying.fullBleedBreathDrift.dx * coverW * eased,
          NowPlaying.fullBleedBreathDrift.dy * height * eased,
        );
        return IgnorePointer(
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: Transform.translate(
              offset: drift,
              child: child,
            ),
          ),
        );
      },
      child: RepaintBoundary(
        child: ShaderMask(
          key: const ValueKey<String>('am-landscape-ambient-cover'),
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: const [
              Color(0x6BFFFFFF),
              Color(0x42FFFFFF),
              Color(0x14FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: const [0.0, 0.36, 0.74, 1.0],
          ).createShader(bounds),
          child: SizedBox(
            width: coverW,
            height: height,
            child: TrackArtworkSwitcher(
              trackKey: _trackKey,
              reduced: Motion.reduced(context),
              child: CoverArt(
                url: _cover,
                size: coverW,
                radius: 0,
                expand: true,
                onImageReady: () => _onCoverRendered(_cover),
                placeholderColor: playerBackdropBaseColor(
                  widget.palette,
                  dark: widget.dark,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 一整页就是一个 Stack —— 封面自己飞，别的层只跟着淡。
  ///
  /// 这里**不是**三张页面交叉淡入。MeiloX 的做法是：同一个封面节点，位置 /
  /// 尺寸 / 圆角 / 投影全部由那个 spring 进度插值（大方形 ↔ 左上 68dp），
  /// 歌名行从封面底下「长」到小封面右边，歌词整块从歌名行的位置顶上来。
  /// 三件事共一条时间轴，所以看着是「一页在变形」，不是「两页在换」。
  ///
  /// 层序照源码（AppleMusicPlayer.kt:556-820）：
  /// 歌词 → 队列 → 控制区 → 歌名行 → 小标题行 → 抓手 → 封面（最上）。
  /// 封面放最上不会盖住文字：歌词视口从它下沿才开始画，小标题文字在它右边。
  Widget _buildStage(
    BoxConstraints box,
    double tracking, {
    required bool isLandscape,
  }) {
    _syncLandscapeState(isLandscape);
    if (isLandscape) {
      return KeyedSubtree(
        key: const ValueKey<String>('am-landscape-stage'),
        child: _buildLandscapeStage(box, tracking),
      );
    }
    final fullBleed =
        widget.fullBleedCover ?? SkinScope.maybeOf(context)?.fullBleedCover ?? false;
    // Capture before SafeArea removes padding from descendant contexts.
    final safePadding = MediaQuery.paddingOf(context);
    final safeOrigin = Offset(safePadding.left, safePadding.top);
    final w = box.maxWidth;
    final h = box.maxHeight;
    // 源码 AppleMusicDimensions.headerTopInset = 42.dp，在 SafeArea 内直接对齐 42。
    const headerTop = 42.0;
    final headerRect = Rect.fromLTWH(
      AmLayout.lyricHeaderInset,
      headerTop,
      AmLayout.lyricHeaderSize,
      AmLayout.lyricHeaderSize,
    );
    // 歌词视口顶端：小封面下沿再退 2dp（源码 lyricViewportTop）。
    final lyricViewportTop = headerTop + AmLayout.lyricHeaderSize - 2;
    // 一套比例吃所有手机分辨率（见 AmLayout.playPlan）：封面恒占可用宽
    // ~85.5%，矮屏由控制区等比缩回，而不是把封面压小。
    final plan = AmLayout.playPlan(Size(w, h));
    final controlsTop = plan.controlsTop;
    // 歌词渐隐带的锚点是**进度条轨道顶**，不是控制区整块的上沿：上游
    // `AppleMusicPlayer.kt:564` 传的是 `progressTrackTopInRoot`。控制区里
    // 轨道上面还压着 46dp 的歌名块与 8dp 缝，拿块顶当锚点会把这 54dp 也算成
    // 「控制区」，中心那一句歌词正好落进带子里被抹掉（实测：当前句只剩 15%
    // 不透明度、且被模糊）。
    final progressTop = plan.progressTop;
    final queueViewportBottom = plan.controlsTop;
    // 文本顶 = 控制区顶（歌名与控制区共用一条上界）；封面底再往上一道缝。
    // 反过来写（文本顶 = 控制区顶 + coverGap）会让封面底正好压在歌名上，
    // 中间一点留白都没有。
    final infoTop = plan.controlsTop;
    final artBottom = plan.artBottom;
    final side = plan.side;
    final normalRect = Rect.fromLTWH(
      (w - side) / 2,
      artBottom - side,
      side,
      side,
    );
    final controlsSlide = (h - controlsTop).clamp(0.0, h);

    final sheetAnim = widget.sheetProgress;
    final canStageDrag =
        _pane == NowPlayingPane.main && widget.onSheetDragUpdate != null;
    final canHandleDrag =
        _pane != NowPlayingPane.main && widget.onSheetDragUpdate != null;

    Widget stage = Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: AnimatedBuilder(
            animation: sheetAnim ?? const AlwaysStoppedAnimation(1),
            builder: (context, child) {
              final progress = sheetAnim?.value ?? 1.0;
              return IgnorePointer(ignoring: progress < 0.99, child: child);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Apple Music 全出血封面已挪到 SafeArea 外层（从 y=0 起铺），
                // 舞台内不再画第二份，避免同屏两张封面重叠 / double-scale。
                // 1. 歌词：比文字晚 8% 进场，从歌名行的位置往上顶。
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _mergeLyricPane,
                    builder: (context, child) {
                      final p = _lyric.value;
                      final q = _queue.value;
                      final sheet = sheetAnim?.value ?? 1.0;
                      // 歌词层从播放页一打开就挂着：p=0 时透明度为 0（RenderOpacity
                      // 直接跳过画笔），但子树仍然建、仍然 layout，所以 LyricsPane
                      // 的 initState 与取词在封面态就已经跑完。此前 p<=0.001 直接
                      // 返回 SizedBox.shrink()，歌词面板要等点下「歌词」才挂载，
                      // 取词那半秒就是用户说的「点了歌词一片空白」。
                      //
                      // 与队列的交接走 [queueLyricLayerAlpha]：0 → 1 时它在前 65%
                      // 就退干净（队列在后 75% 才起来），两层错峰、不退成空气。
                      final alpha =
                          amLyricsAlpha(p) *
                          queueLyricLayerAlpha(q) *
                          playerContentAlpha(sheet);
                      return IgnorePointer(
                        ignoring: p < 0.99 || q > 0.01,
                        child: Opacity(
                          opacity: alpha,
                          child: Transform.translate(
                            offset: Offset(
                              0,
                              amLyricsTranslationY(
                                p,
                                albumInfoBottom: infoTop,
                                lyricViewportTop: lyricViewportTop,
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.only(top: lyricViewportTop),
                              child: Transform.scale(
                                // 退场时轻轻缩 4%：比纯淡出更有「让位」的空间感，
                                // 又不会真的位移（歌词一移就会和下一句错位）。
                                scale: queueLyricLayerScale(q),
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    child: _buildLyrics(
                      tracking,
                      progressTop - lyricViewportTop,
                    ),
                  ),
                ),
                // 2. 队列：与歌词互斥。进场层与退场层用对称错峰区间（见
                //    [queuePanelAlpha] / [queueLyricLayerAlpha]），320ms 走完，
                //    同时从 0.96 放大到 1 —— 只缩不放会像抽屉。
                //
                //    **常驻保活**：第一次打开过之后，q 归零不再返回
                //    `SizedBox.shrink()` 把整页销毁重挂，改成 Offstage 压着。
                //    以前每次切回来都是冷挂载：List 重建 + 历史记录重新拉一次，
                //    那半秒空白就是用户说的「切一下卡一下、历史还闪一下」。
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _mergeQueuePane,
                    builder: (context, child) {
                      // 没打开过队列页时连子树都不挂：首次进入才 initState。
                      if (!_queuePrepared) return const SizedBox.shrink();
                      final q = _queue.value;
                      final sheet = sheetAnim?.value ?? 1.0;
                      final alpha =
                          queuePanelAlpha(q) *
                          amLyricsAlpha(_lyric.value) *
                          playerContentAlpha(sheet);
                      // 退到 0 之后：保 State、保滚动位置、保历史列表，但不画、
                      // 不接手势、不跑 ticker。q 一抬起来立刻恢复绘制 —— 开头
                      // 那一下就把 offstage 切回 false，过渡零掉帧。
                      final hidden = q <= 0.001 || alpha <= 0.001;
                      return Offstage(
                        offstage: hidden,
                        child: IgnorePointer(
                          ignoring: hidden || alpha < 0.99,
                          child: Opacity(
                            // 反向（1 → 0）走同一条 [queuePanelAlpha] 的镜像，
                            // 与进场完全对称。
                            opacity: alpha,
                            child: Transform.scale(
                              scale: queuePanelScale(q),
                              child: ClipRect(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    top: headerTop,
                                    // 队列内容止于控制区上沿：控制块现在按
                                    // controlsScale × plan.scale（totalScale）
                                    // 整体缩放，这里同口径扣掉标题块 + 间距，
                                    // 两边不会差出十几 dp 的空档或压字。
                                    bottom:
                                        h -
                                        plan.controlsTop -
                                        (AmLayout.titleBlockHeight +
                                                AmLayout.infoToProgress) *
                                            plan.controlsScale *
                                            plan.scale,
                                  ),
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    child: _buildQueue(tracking),
                  ),
                ),
                // 3. 控制区（进度 / 传输 / 动作条）：整块缓存进 RepaintBoundary；
                //    展开时错峰从下方轻柔上浮并微幅舒展（0.965→1），歌词态收起时往下滑出。
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _mergeControls,
                    builder: (context, child) {
                      final p = _controlsFade.value;
                      final sheet = sheetAnim?.value ?? 1.0;
                      final a =
                          amAlbumInfoAlpha(p) * playerControlsAlpha(sheet);
                      final dy =
                          p * controlsSlide + playerControlsSlideY(sheet);
                      final ctrlScale = playerControlsScale(sheet);
                      return IgnorePointer(
                        ignoring: p > 0.01 || sheet < 0.99,
                        child: Opacity(
                          opacity: a,
                          child: Transform.translate(
                            offset: Offset(0, dy),
                            child: Transform.scale(
                              scale: ctrlScale,
                              alignment: Alignment.bottomCenter,
                              child: child,
                            ),
                          ),
                        ),
                      );
                    },
                    child: RepaintBoundary(
                      child: _buildControls(tracking, plan: plan, width: w),
                    ),
                  ),
                ),
                // 4. 歌名块：封面态那一行与歌词态的小标题行是**同一行**。
                //
                // 展开时紧随封面之后由下轻滑浮出（早于控制区，拉开层次）。
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedBuilder(
                    animation: _mergeTitle,
                    builder: (context, _) {
                      final p = _lyric.value.clamp(0.0, 1.0);
                      final sheet = sheetAnim?.value ?? 1.0;
                      final queueTarget = amQueueArtworkTarget(
                        header: headerRect,
                        scrollOffset: _queueHeaderOffset.value,
                        viewportTop: headerTop,
                        viewportBottom: queueViewportBottom,
                      );
                      final queueHeaderOpacity = lerpDouble(
                        1,
                        queueTarget.opacity,
                        _queueHeader.value * p,
                      )!;
                      final inset = lerpDouble(
                        AmLayout.artworkInset,
                        AmLayout.lyricHeaderInset,
                        p,
                      )!;
                      // 与队列内 currentHeader 的交接：以前这里是
                      // `_queueOpen && p >= 0.999 && _queueHeader >= 0.999` 的
                      // 0/1 硬切 —— 只要有一个值差 0.001，悬浮头部就整块闪掉。
                      // 现在按 `_queueHeader` 的进度线性把手，两边同时淡进淡出，
                      // 中途不会出现「两块头部都在」或「两块都不在」。
                      final handoff = _queueOpen
                          ? _queueHeader.value.clamp(0.0, 1.0)
                          : 0.0;
                      final baseOpacity = lerpDouble(
                        queueHeaderOpacity,
                        0.0,
                        handoff,
                      )!;
                      final titleTop =
                          lerpDouble(
                            infoTop,
                            headerTop +
                                _queueHeaderOffset.value * _queueHeader.value,
                            p,
                          )! +
                          playerTitleSlideY(sheet);
                      // 用 Transform.translate 承载纵向位移而非 Padding(top: ...)：
                      // 队列滚动或切到「历史」视图时 _queueHeaderOffset 为负值，
                      // 算出的 top 会小于 0，传入 EdgeInsets 会触发 RenderPadding 断言崩溃。
                      return Transform.translate(
                        offset: Offset(0, titleTop),
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: inset),
                          child: IgnorePointer(
                            // 飞行途中不接手势：这时它既不是这一态的、也不是那一态的。
                            ignoring:
                                _queueOpen ||
                                sheet < 0.99 ||
                                (p > 0.01 && p < 0.99),
                            child: Opacity(
                              opacity: baseOpacity * playerTitleAlpha(sheet),
                              child: _buildTitleRow(tracking, p: p),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                // 6. 抓手：两态常驻。封面态点它关整页，详情页点它先回封面；
                //    详情态在抓手上也可直接下拉收起整页，不与歌词/队列滚动冲突。
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedBuilder(
                    animation: sheetAnim ?? const AlwaysStoppedAnimation(1),
                    builder: (context, child) {
                      final sheet = sheetAnim?.value ?? 1.0;
                      return Opacity(
                        opacity: playerHandleAlpha(sheet),
                        child: child,
                      );
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      dragStartBehavior: DragStartBehavior.down,
                      onVerticalDragStart: canHandleDrag
                          ? widget.onSheetDragStart
                          : null,
                      onVerticalDragUpdate: canHandleDrag
                          ? widget.onSheetDragUpdate
                          : null,
                      onVerticalDragEnd: canHandleDrag
                          ? widget.onSheetDragEnd
                          : null,
                      onVerticalDragCancel: canHandleDrag
                          ? widget.onSheetDragCancel
                          : null,
                      child: AmHandle(
                        dark: _dark,
                        onTap: () {
                          final settled =
                              _pane == NowPlayingPane.main &&
                              _lyric.value == 0 &&
                              !_queueOpen;
                          if (settled) {
                            widget.onClose();
                          } else {
                            _toPane(NowPlayingPane.main);
                          }
                        },
                      ),
                    ),
                  ),
                ),
                // 竖屏态右上角的横屏入口：与抓手同受 sheetProgress 门控，
                // 用 Material 图标而非 AppIcons.*，避免撞既有图标计数契约。
                Positioned(
                  top: 6,
                  right: 16,
                  child: _buildPortraitLandscapeButton(),
                ),
              ],
            ),
          ),
        ),
        // 7. 封面：整页唯一「动」的那一个。静态位图独立进 RepaintBoundary，
        //    形变与缩放只走 GPU 矩阵与单层 RRect 裁切；阴影模糊半径钉死在
        //    AmLayout.artworkShadow、只调透明度，避免每帧重算 28dp 高斯模糊。
        Positioned.fill(
          child: TweenAnimationBuilder<double>(
            // 契约端点照旧挂在这里（单测读 tween.end），真正绘制的 playScale
            // 走下面的弹簧控制器：静止端点与 tween 完全一致，中途换成物理曲线。
            tween: Tween<double>(
              begin: _initialPlayScale,
              end: _s.playing ? 1.0 : NowPlaying.artworkScalePaused,
            ),
            duration: NowPlaying.artworkScaleDuration,
            curve: Curves.easeOutCubic,
            builder: (context, _, _) => AnimatedBuilder(
              // 封面播放/暂停的弹簧也并进这一格：松手后那 300ms 只重跑这层
              // 封面（位置 / 缩放 / 投影），不再逐帧重建整页树。
              animation: _mergeArtwork,
              child: TrackArtworkSwitcher(
                key: const ValueKey<String>('now-playing-artwork-switcher'),
                trackKey: _trackKey,
                reduced: Motion.reduced(context),
                child: _artworkImage(side),
              ),
              builder: (context, coverChild) {
                final p = _lyric.value;
                // 全出血模式：主态不叠方形封面，切进歌词/队列后才落回顶栏 68dp 小封面。
                // 交接用共享的 _lyric 进度，避免两块封面在同一态里重叠。
                if (fullBleed) {
                  final header = (p * 1.4 - 0.4).clamp(0.0, 1.0);
                  if (header <= 0.001) {
                    // 主态：整幅封面由外层 `_fullBleedLayer` 负责，但它按
                    // playerContentAlpha 要等到 p≈0.2 才出现、p≈0.8 全显。
                    // 这里让共享封面以等比 BoxFit.cover 裁切连续飞到全幅矩形
                    // （无 1.18× 纵向拉伸），并在外层全出血图就位（0.35→0.80）
                    // 时平滑淡出交接，消除叠影与 0.999 处硬切。
                    final sheet =
                        (sheetAnim?.value ?? 1.0).clamp(0.0, 1.0);
                    final source = widget.sheetArtworkSource;
                    final container = widget.sheetContainerSource;
                    final screen = Offset.zero & MediaQuery.sizeOf(context);
                    final handoffFade =
                        1.0 -
                        easeInCubic(
                          ((sheet - 0.35) / 0.45).clamp(0.0, 1.0),
                        );
                    if (source == null ||
                        container == null ||
                        handoffFade <= 0.001) {
                      return const SizedBox.shrink();
                    }
                    final activeContainer = widget.sheetInteractiveDrag
                        ? playerInteractiveDragRect(container, screen, sheet)
                        : playerContainerRect(container, screen, sheet);
                    final containerOffset = activeContainer.topLeft;
                    final bleedTarget = Rect.fromLTWH(
                      0,
                      0,
                      screen.width,
                      fullBleedArtworkHeight(screen.width, plan),
                    );
                    final rawBounds = widget.sheetInteractiveDrag
                        ? interactiveDragArtworkRect(
                            source,
                            bleedTarget,
                            container,
                            screen,
                            activeContainer,
                            sheet,
                          )
                        : playerTopAnchoredArtworkRect(
                            source,
                            bleedTarget,
                            container,
                            screen,
                            sheet,
                          );
                    final bounds = rawBounds.shift(
                      -containerOffset - safeOrigin,
                    );
                    return IgnorePointer(
                      ignoring: _queueOpen,
                      child: Opacity(
                        opacity: handoffFade,
                        child: Stack(
                          children: [
                            Positioned.fromRect(
                              rect: bounds,
                              child: _artworkShell(
                                // 迷你圆角 → 全幅直角，跟着展开进度单调收平。
                                cornerRadius:
                                    MeiloSkin.miniCoverRadius * (1 - sheet),
                                shadowStrength: sheet * handoffFade,
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  child: SizedBox(
                                    width: side,
                                    height: side,
                                    child: coverChild!,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  // 全出血模式下 68dp 小封面也要跟着队列头部走，并在下拉收起时
                  // 与普通模式同口径飞回迷你条封面，避免悬停原地被裁切。
                  final queueTarget = amQueueArtworkTarget(
                    header: headerRect,
                    scrollOffset: _queueHeaderOffset.value,
                    viewportTop: headerTop,
                    viewportBottom: queueViewportBottom,
                  );
                  final headerBounds = Rect.lerp(
                    headerRect,
                    queueTarget.bounds,
                    _queueHeader.value,
                  )!;
                  final rawSheet = sheetAnim?.value ?? 1.0;
                  final sheet = rawSheet.clamp(0.0, 1.0);
                  final source = widget.sheetArtworkSource;
                  final container = widget.sheetContainerSource;
                  final screenRect = Offset.zero & MediaQuery.sizeOf(context);
                  final activeContainerRect = container == null
                      ? screenRect
                      : (widget.sheetInteractiveDrag
                          ? playerInteractiveDragRect(
                              container,
                              screenRect,
                              sheet,
                            )
                          : playerContainerRect(container, screenRect, sheet));
                  final containerOffset = container == null
                      ? Offset.zero
                      : activeContainerRect.topLeft;
                  final artworkBounds = source == null || container == null
                      ? headerBounds
                      : widget.sheetInteractiveDrag
                          ? interactiveDragArtworkRect(
                              source,
                              headerBounds.shift(safeOrigin),
                              container,
                              screenRect,
                              activeContainerRect,
                              sheet,
                            ).shift(-containerOffset - safeOrigin)
                          : playerTopAnchoredArtworkRect(
                              source,
                              headerBounds.shift(safeOrigin),
                              container,
                              screenRect,
                              sheet,
                            ).shift(-containerOffset - safeOrigin);
                  final headerOpacity =
                      1 -
                      (1 - queueTarget.opacity) *
                          _queueHeader.value *
                          p.clamp(0.0, 1.0);
                  final artworkOpacity =
                      header * playerFlightArtworkAlpha(sheet, headerOpacity);
                  final headerScale = (artworkBounds.width / side).clamp(
                    0.001,
                    double.infinity,
                  );
                  final cornerRadius =
                      lerpDouble(
                        MeiloSkin.miniCoverRadius,
                        AmLayout.lyricHeaderCorner,
                        sheet,
                      )! /
                      headerScale;
                  return IgnorePointer(
                    ignoring: _queueOpen,
                    child: Opacity(
                      opacity: artworkOpacity,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            width: side,
                            height: side,
                            child: Transform(
                              alignment: Alignment.topLeft,
                              transform: Matrix4.identity()
                                ..translateByDouble(
                                  artworkBounds.left,
                                  artworkBounds.top,
                                  0,
                                  1,
                                )
                                ..scaleByDouble(
                                  headerScale,
                                  artworkBounds.height / side,
                                  1,
                                  1,
                                ),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _toPane(NowPlayingPane.main),
                                child: _artworkShell(
                                  cornerRadius: cornerRadius,
                                  shadowStrength: 0,
                                  child: coverChild!,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final queueTarget = amQueueArtworkTarget(
                  header: headerRect,
                  scrollOffset: _queueHeaderOffset.value,
                  viewportTop: headerTop,
                  viewportBottom: queueViewportBottom,
                );
                final queueHeader = Rect.lerp(
                  headerRect,
                  queueTarget.bounds,
                  _queueHeader.value,
                )!;
                final frame = amArtworkFrame(
                  normal: normalRect,
                  header: queueHeader,
                  normalRadius: AmLayout.artworkRadius,
                  headerRadius: AmLayout.lyricHeaderCorner,
                  normalShadow: AmLayout.artworkShadow,
                  playbackScale: _artworkScaleSpring.value,
                  progress: p,
                );
                final rawSheet = sheetAnim?.value ?? 1.0;
                final sheet = rawSheet.clamp(0.0, 1.0);
                final source = widget.sheetArtworkSource;
                final container = widget.sheetContainerSource;
                final screenRect = Offset.zero & MediaQuery.sizeOf(context);
                final activeContainerRect = container == null
                    ? screenRect
                    : (widget.sheetInteractiveDrag
                        ? playerInteractiveDragRect(container, screenRect, sheet)
                        : playerContainerRect(container, screenRect, sheet));
                final containerOffset = container == null
                    ? Offset.zero
                    : activeContainerRect.topLeft;
                // Share the shell's vertical path so the cover stays inside
                // its clip and lands in the capsule without a late catch-up.
                var artworkBounds = source == null || container == null
                    ? frame.bounds
                    : widget.sheetInteractiveDrag
                        ? interactiveDragArtworkRect(
                            source,
                            frame.bounds.shift(safeOrigin),
                            container,
                            screenRect,
                            activeContainerRect,
                            sheet,
                          ).shift(-containerOffset - safeOrigin)
                        : playerTopAnchoredArtworkRect(
                            source,
                            frame.bounds.shift(safeOrigin),
                            container,
                            screenRect,
                            sheet,
                          ).shift(-containerOffset - safeOrigin);
                // 仅在弹簧末段过冲（rawSheet > 1）时叠一丝中心微弹呼吸：
                // [0, 1] 区间与胶囊对齐路径逐像素一致，落位瞬间更有弹性。
                if (rawSheet > 1.0) {
                  final overScale = playerArtworkOvershootScale(rawSheet);
                  final overLift = playerArtworkOvershootLift(rawSheet);
                  final wOver = artworkBounds.width * overScale;
                  final hOver = artworkBounds.height * overScale;
                  artworkBounds = Rect.fromCenter(
                    center: artworkBounds.center.translate(0, overLift),
                    width: wOver,
                    height: hOver,
                  );
                }
                final headerOpacity =
                    1 -
                    (1 - queueTarget.opacity) *
                        _queueHeader.value *
                        p.clamp(0.0, 1.0);
                // 共享飞行封面全程不透明（不乘 sheet 的 surface）：起飞/落地
                // 都是 100% 连续放大。队列页滚动后 headerOpacity 可能 < 1，
                // 下拉关闭的最后 5% 平滑恢复到 1.0，绝不凭空消失成黑盒。
                final artworkOpacity = playerFlightArtworkAlpha(
                  sheet,
                  headerOpacity,
                );
                final scaleX = (artworkBounds.width / side).clamp(
                  0.001,
                  double.infinity,
                );
                final cornerRadius =
                    lerpDouble(
                      MeiloSkin.miniCoverRadius,
                      frame.cornerRadius,
                      sheet,
                    )! /
                    scaleX;
                final shadowAlpha =
                    (frame.shadowElevation / AmLayout.artworkShadow).clamp(
                      0.0,
                      1.0,
                    ) *
                    sheet;
                return IgnorePointer(
                  ignoring: _queueOpen,
                  child: Opacity(
                    opacity: artworkOpacity,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          width: side,
                          height: side,
                          child: Transform(
                            alignment: Alignment.topLeft,
                            transform: Matrix4.identity()
                              ..translateByDouble(
                                artworkBounds.left,
                                artworkBounds.top,
                                0,
                                1,
                              )
                              ..scaleByDouble(
                                artworkBounds.width / side,
                                artworkBounds.height / side,
                                1,
                                1,
                              ),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              // 落在前半程点它进歌词、后半程点它回封面 —— 飞在
                              // 路上的时候按「离哪头近」算，两头都不会点不动。
                              onTap: () => _toPane(
                                _pane == NowPlayingPane.queue || p >= 0.5
                                    ? NowPlayingPane.main
                                    : NowPlayingPane.lyrics,
                              ),
                              child: _artworkShell(
                                cornerRadius: cornerRadius,
                                shadowStrength: shadowAlpha,
                                child: coverChild!,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );

    // 错误横幅：唯一「平时零占位」的浮层 —— lastError 为空时整块不挂载，
    // 有错且不在 loading 时才以 Positioned 胶囊浮在抓手之下，不参与
    // PlayPlan 的任何布局计算（封面/控制区几何一字不动）。
    // 用 Stack 的 children 是可变 list：这里在返回前追加一颗，等价于写在最末层。
    stage = Stack(
      fit: StackFit.expand,
      children: [
        stage,
        if (_showErrorBanner) _errorBanner(),
      ],
    );

    // 舞台根节点**永远是同一个 GestureDetector**，只在主态挂上 4 个纵向拖拽
    // 回调（与上面那根抓手的 `canHandleDrag` 同一个写法）。
    //
    // 早先这里写成 `if (canStageDrag) stage = GestureDetector(...)`：主态是
    // GestureDetector、歌词态与队列态是裸 Stack，点一下「歌词」根组件类型就换，
    // Flutter 会把整棵 stage（含 LyricsPane）卸载重建 —— 每次进歌词都重新取一次
    // 词，屏上先闪一帧「正在取歌词…」。回调按条件开关，组件树身份不变。
    stage = GestureDetector(
      behavior: HitTestBehavior.translucent,
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: canStageDrag ? widget.onSheetDragStart : null,
      onVerticalDragUpdate: canStageDrag ? widget.onSheetDragUpdate : null,
      onVerticalDragEnd: canStageDrag ? widget.onSheetDragEnd : null,
      onVerticalDragCancel: canStageDrag ? widget.onSheetDragCancel : null,
      child: stage,
    );
    return stage;
  }

  // ── 错误横幅 ────────────────────────────────────────────────────────────
  /// 只有播放器确实失败、且不在重试中才浮出来。
  bool get _showErrorBanner =>
      _pane == NowPlayingPane.main &&
      widget.player.lastError != null &&
      !widget.player.isLoading;

  /// Apple 风格半透明毛玻璃提示条：浮在抓手之下（top 46），不占布局。
  ///
  /// 两枚紧凑按钮：「重试」原地重连，「换源」按内容类型分路 —— 音乐/B 站复用
  /// 页内音质与换源表，听书交给宿主 [NowPlaying.onOpenFailover]。
  Widget _errorBanner() {
    final message = widget.player.lastError ?? '';
    // 颜色全部走 MeiloSkin 语义色：深色白字、浅色黑字，背景取反色半透明。
    final fg = MeiloSkin.text(_dark);
    // 高对比度下不糊底、改用略高不透明度的实色横幅保证文字清晰。
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final bannerBackground = MeiloSkin.text(!_dark).withValues(
      alpha: highContrast ? 0.94 : 0.9,
    );
    final banner = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bannerBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: fg.withValues(alpha: 0.12),
        ),
      ),
      child: Row(
                children: [
                  Icon(
                    AppIcons.cloudOff,
                    size: 16,
                    color: fg.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      message,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.style(
                        size: 12,
                        weight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _bannerButton(
                    key: const ValueKey<String>('np-error-retry'),
                    label: '重试',
                    color: fg,
                    filled: true,
                    onTap: () => unawaited(widget.player.retry()),
                  ),
                  const SizedBox(width: 6),
                  _bannerButton(
                    key: const ValueKey<String>('np-error-failover'),
                    label: '换源',
                    color: fg,
                    filled: false,
                    onTap: _failoverFromBanner,
                  ),
                ],
              ),
    );
    return Positioned(
      key: const ValueKey<String>('np-error-banner'),
      top: 46,
      left: 16,
      right: 16,
      child: IgnorePointer(
        ignoring: false,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: banner,
        ),
      ),
    );
  }

  Widget _bannerButton({
    required Key key,
    required String label,
    required Color color,
    required bool filled,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: filled ? color.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: filled ? null : Border.all(color: color.withValues(alpha: 0.30)),
        ),
        child: Text(
          label,
          style: MeiloType.style(
            size: 11,
            weight: FontWeight.w700,
            color: color,
          ),
        ),
      ),
    );
  }

  /// 认当前曲目是不是音乐：先认 rid，老历史 rid 为空时再按本地书 id 的源前缀
  /// 兜底（QQ/酷狗/网易云/咪咕单曲都在库里，只是播放标识丢了）。
  MusicPlatform? _resolvedMusicPlatform() {
    final byRid = MusicPlatform.fromRid(_ep?.rid ?? '');
    if (byRid != null) return byRid;
    final sourceId = RemoteBook.sourceOfLocalId(_s.bookId);
    return switch (sourceId) {
      RemoteBook.netease || 'netease' => MusicPlatform.netease,
      RemoteBook.qq || 'qq' => MusicPlatform.qq,
      RemoteBook.kugou || 'kugou' => MusicPlatform.kugou,
      RemoteBook.kuwoMusic || 'kuwo' => MusicPlatform.kuwo,
      RemoteBook.migu || 'migu' => MusicPlatform.migu,
      _ => null,
    };
  }

  /// 咪咕这类没有档位的音乐：只摆换源半边，seed 保留「歌名 + 歌手」。
  /// 绝不能回落成听书的 onOpenFailover。
  Future<void> _openMusicSourceMenu() async {
    final snapBookId = _s.bookId;
    final snapEpIndex = _s.epIndex;
    final snapRid = _ep?.rid ?? '';
    final artist = _artist.trim();
    final seed = artist.isEmpty
        ? _title.trim()
        : '${_title.trim()} $artist';
    HapticFeedback.selectionClick();
    final pick = await showTuneSheet(
      context: context,
      seed: seed,
      currentRid: snapRid,
      wanted: MusicQuality.k320, // 不展示音质，仅占位
      showQuality: false,
      dark: MeiloSkin.sheetDark(context),
      state: _s,
    );
    if (!mounted || pick == null) return;
    if (pick is TuneSourcePick) {
      if (!_matchesTrackSnapshot(snapBookId, snapEpIndex, snapRid)) {
        showToast('当前曲目已切换，已取消换源');
        return;
      }
      await _switchToSource(
        pick.song,
        expectedBookId: snapBookId,
        expectedEpIndex: snapEpIndex,
        expectedRid: snapRid,
      );
    }
  }

  /// 横幅「换源」/听书中间胶囊共用：音乐/B 站走页内菜单，听书走宿主回调。
  void _failoverFromBanner() {
    HapticFeedback.selectionClick();
    final rid = _ep?.rid ?? '';
    final platform = _resolvedMusicPlatform();
    if (platform != null) {
      if (MusicQualityPrefs.selectable.contains(platform)) {
        unawaited(_openQualityMenu(platform));
      } else {
        unawaited(_openMusicSourceMenu());
      }
      return;
    }
    if (rid.startsWith('bili:') ||
        RemoteBook.sourceOfLocalId(_s.bookId) == RemoteBook.bili) {
      unawaited(_openBiliSourceMenu());
      return;
    }
    final open = widget.onOpenFailover ?? widget.onOpenSourceSheet;
    if (open != null) open();
  }

  /// 控制区：从 [top] 起按常量高度往下排，内容顶部对齐。
  ///
  /// 顶部那格 [AmLayout.titleBlockHeight] 是给歌名行留的位置 —— 歌名不在这一
  /// 层画，但它占的高度要算进来，否则进度条会往上顶到歌名上。
  ///
  /// 各段间距照 MeiloX：歌名行 ↓24 进度条 ↓24 传输键 ↓24 动作栏 ↓16 收边
  /// （AppleMusicPlayer.kt 的 `albumInfoBottomGap` + PlayerControlsSection 的
  /// 两个 `Spacer(24.dp)` 与末尾 `Spacer(16.dp)`）。早先挤成 14 / 4 / 10，
  /// 整簇就贴着底线往上摞，比 MeiloX 低了 40dp。
  Widget _buildControls(
    double tracking, {
    required PlayPlan plan,
    required double width,
  }) {
    // 整块按 controlsScale 缩小是**等比**缩，横向也会缩：360×640 下进度条
    // 只剩 257，比封面短一截。这里统一按 1/scale 放宽排，缩完正好落回设计
    // 宽度 —— 各分辨率比例一致。宽度比父级宽几 dp，靠 OverflowBox 让它先按
    // 大尺寸排版、再由 Transform 缩回来。
    //
    // **排版高度必须是设计稿的 321（[AmLayout.mainControlsHeight]），不能乘
    // plan.scale**：这一簇里的字号、间距、命中区全是绝对常量，内容天生就要
    // 321dp。早先按 `controlsHeight`（= 321 × k）排版，< 360dp 的屏（k 被
    // clamp 到 0.90）上内容比盒子高 32.1dp，底部动作栏直接溢出报错。现在内层
    // 按 321 排，外层按 totalScale = controlsScale × scale 缩回来：需要的绘制
    // 高度 321 × totalScale 与 `controlsTop` 的推导严丝合缝，底边正好压在屏幕
    // 底（412dp 也不再留一条死白）。
    final totalScale = plan.controlsScale * plan.scale;
    final contentWidth = width / totalScale;
    // 三行同一条竖线：封面内距（源码 `progressInset = 26.dp` 与 `artworkInset`
    // 同值，AppleMusicDimensions.kt:7-8）。进度条不加宽，只加粗 —— 见
    // AmLayout.scrubHeightIdle/Active（YG 2026-11-06：「宽是上下」）。
    final bodyPad = plan.hPad / totalScale;
    // 上沿钉在 plan.controlsTop，整块按 totalScale 从顶边往下缩 ——
    // 缩放后底边正好落回屏幕底（controlsTop + mainControlsHeight × totalScale
    // == h），矮屏只是字与间距一起小一档，版式比例不变。
    return Padding(
      padding: EdgeInsets.only(top: plan.controlsTop),
      // 缩放只改绘制，不改布局：不减出来的话 SizedBox 仍按未缩高度要位，
      // 矮屏上留给它的只有 mainControlsHeight × totalScale，Column 就会溢出。
      // OverflowBox 让内容按 321 排版，再由 Transform 缩到剩下的那段里。
      child: SizedBox(
        height: AmLayout.mainControlsHeight * totalScale,
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minWidth: contentWidth,
          maxWidth: contentWidth,
          minHeight: AmLayout.mainControlsHeight,
          maxHeight: AmLayout.mainControlsHeight,
          child: Transform.scale(
            scale: totalScale,
            alignment: Alignment.topCenter,
            // 大字号（系统 1.3× / 2×）下这一簇会自己顶破 321 的固定行高：
            // 时间行、传输键、动作栏都是绝对尺寸。整块钳到 1.15 倍；22dp 的
            // 时间行连 1.15 都装不下，在那一段单独再钳死（见 _buildScrubber）。
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.15,
              child: SizedBox(
                height: AmLayout.mainControlsHeight,
                child: Padding(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: AmLayout.titleBlockHeight),
                      const SizedBox(height: AmLayout.infoToProgress),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: bodyPad),
                        child: _buildScrubber(tracking),
                      ),
                      const SizedBox(height: AmLayout.progressToTransport),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: bodyPad),
                        child: _buildTransport(),
                      ),
                      const SizedBox(height: AmLayout.transportToVolume),
                      // 音量槽位挂在控制区里（不是舞台另一层）：歌词态控制区
                      // 整体下滑 / 淡出时它跟着一起走，不会留一条悬在歌词上。
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: bodyPad),
                        child: _buildVolumeBar(),
                      ),
                      const SizedBox(height: AmLayout.volumeToActions),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: bodyPad),
                        child: _buildBottomRow(),
                      ),
                      const SizedBox(height: AmLayout.bottomPad),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 歌名 / 歌手 + 星标 / 更多。原先是「顶行一根收起键 + 正在播放 + 收藏」，
  /// 三条信息散在两头；现在收起靠抓手，收藏靠标题行末端的星标。
  ///
  /// [p] 是歌词态的行程：同一行从「封面态 26 内距 / 18+17 字号 / 无封面格」
  /// 长到「歌词态 28.5 内距 / 16+15 字号 / 68 封面格 + 12 缝」。中间没有第二份
  /// 字，所以不存在交叉淡入那种重影。
  Widget _buildTitleRow(double tracking, {double p = 0}) {
    final v = p.clamp(0.0, 1.0);
    // 收藏星标的颜色 = 当前封面的动态强调色（Apple Music 的口径）。但**封面
    // 就绪之前不切**：切歌瞬间 palette 已经是新歌的颜色、封面却还在下载/淡入，
    // 星标先变会让眼睛觉得「封面慢了」。就绪前沿用上一张封面的强调色。
    final dynamicAccent = MeiloAccent.resolve(
      widget.palette.accent,
      isDark: _dark,
    );
    final ready = _coverReady;
    if (ready) _lastReadyAccent = dynamicAccent;
    final starAccent = ready
        ? dynamicAccent
        : (_lastReadyAccent ?? (_dark ? Colors.white : Colors.black));
    return AmTitleRow(
      title: _title,
      artist: _subtitle,
      dark: _dark,
      tracking: tracking,
      liked: _s.isFaved(_s.bookId),
      accent: starAccent,
      favoriteBuilder: (context, icon, color, liked, onTap) =>
          // 就绪那一帧颜色可能一次跨两首歌：240ms easeOutCubic 平滑过去，
          // 不做硬切。ColorTween 的 begin 由 TweenAnimationBuilder 从当前
          // 动画值接上，所以中途再换色也不会跳。
          TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: color),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            builder: (context, animated, _) => _AnimatedFavoriteButton(
              key: const ValueKey<String>('am-favorite-star-btn'),
              trackKey: _trackKey,
              icon: icon,
              color: animated ?? color,
              liked: liked,
              dark: _dark,
              onTap: onTap,
            ),
          ),
      onLike: () => setState(() => _s.toggleFavOf(_s.bookId)),
      onMore: _more,
      onArtistTap: _artistTap,
      titleSize: lerpDouble(
        AmLayout.titleSize,
        AmLayout.lyricHeaderTitleSize,
        v,
      )!,
      artistSize: lerpDouble(
        AmLayout.artistSize,
        AmLayout.lyricHeaderArtistSize,
        v,
      )!,
      coverSlot: lerpDouble(0, AmLayout.lyricHeaderSize, v)!,
      coverGap: lerpDouble(0, AmLayout.lyricHeaderGap, v)!,
      explicit: isExplicitTitle(_title),
    );
  }

  /// 点歌手那一行：交给 Shell 打开音乐搜索（歌手类型 + 预填名字）。
  ///
  /// 空歌手不挂点击 —— 「未知歌手」搜不出东西，点了只会得到一张空表。
  VoidCallback? get _artistTap {
    final name = _artist.trim();
    final open = widget.onSearchArtist;
    if (open == null || name.isEmpty || name == '未知歌手') return null;
    return () => open(name);
  }

  /// 更多：MeiloX 那张「更多操作」分组表（实现见 lib/ui/more_actions.dart）。
  ///
  /// 以前这里只有三行 ListTile。现在表里的行集合、行序、排序偏好都由
  /// MoreAction / MoreSortOrder 决定，「点哪一行做什么」留在本类 —— 表只管画
  /// 和关，动作与播放器状态有关，不能搬进通用组件。
  Future<void> _more() async {
    final s = _s;
    await showMoreActionsSheet(
      context: context,
      // 底表跟应用主题走，不跟这一页的深色舞台走（见 MeiloSkin.sheetDark）。
      dark: MeiloSkin.sheetDark(context),
      sortOrder: MoreSortOrder.parse(s.moreSort),
      customOrder: s.moreOrder,
      liked: s.isFaved(s.bookId),
      sourceLabel: _sourceLabel(),
      sleepLabel: s.sleepMinutes > 0 ? '${s.sleepMinutes} 分钟' : null,
      canRun: (a) => a != MoreAction.source ||
          widget.onOpenSourceSheet != null ||
          widget.onOpenFailover != null,
      // 顶部快捷条：这些参数全是可选的，不传时 MoreActionsSheet 一块都不挂 ——
      // MoreAction.values 仍是那 9 项，more_actions_test 的排序契约不动。
      playbackSpeed: s.speed,
      onPickSpeed: (v) {
        unawaited(widget.player.setSpeed(v));
        showToast('播放速度 ${v}x');
      },
      isSpokenContent: shouldApplyIntroOutroSkip(
        rid: _ep?.rid ?? '',
        totalEpisodes: s.totalOf(s.bookId),
      ),
      skipIntro: s.skipIntro,
      skipOutro: s.skipOutro,
      onToggleSkipIntro: (v) {
        s.markSkipIntro(v);
        showToast(v ? '已开启：跳过片头 15 秒' : '已关闭：跳过片头');
      },
      onToggleSkipOutro: (v) {
        s.markSkipOutro(v);
        showToast(v ? '已开启：跳过片尾 20 秒' : '已关闭：跳过片尾');
      },
      onDownload: widget.onDownloadCurrent,
      bookIntro: s.metaOf(s.bookId).desc.trim().isEmpty
          ? null
          : s.metaOf(s.bookId).desc,
      // Apple Music 顶部曲目卡 + 四宫格：标题非空才挂，不传时行为不变。
      trackTitle: _title,
      trackArtist: _subtitle,
      trackCoverUrl: _cover,
      onShareLyrics: _loadedLyricLines.isNotEmpty ? _openLyricShareSheet : null,
      onShareSong: () {
        final rid = _ep?.rid ?? '';
        final platform = MusicPlatform.fromRid(rid);
        final quality = widget.player.qualityFor(rid)?.label ??
            (platform == null ? '' : _qualityChipLabel(platform));
        unawaited(
          showSongShareSheet(
            context: context,
            title: _title,
            artist: _artist,
            coverUrl: _cover,
            rid: rid,
            qualityLabel: quality,
            platformLabel: _sourceLabel(),
            palette: widget.palette,
            dark: _dark,
          ),
        );
      },
      onOpenArtist: _artistTap,
      // 歌词自动转简体（默认开）：与设置页「播放页 · 歌词」那一格同一份状态，
      // 改完播放条与播放页当场一起换字（ActiveLyricController.setSimplified）。
      lyricSimplified: s.lyricSimplified,
      onToggleLyricSimplified: (v) {
        unawaited(s.setLyricSimplified(v));
        showToast(v ? '歌词已自动转简体' : '歌词按原文显示');
      },
      onSort: (o) => s.markMoreSort(o.id),
      onCustomOrder: (list) => s.markMoreOrder([for (final a in list) a.id]),
      onPick: _onMoreAction,
      onToggleLandscape: _handleToggleLandscape,
      isLandscape: _isLandscape,
    );
  }

  /// 表关掉之后才走到这里（MoreActionsSheet 先 pop 再回调）。
  void _onMoreAction(MoreAction action) {
    if (!mounted) return;
    switch (action) {
      case MoreAction.queue:
        _toPane(NowPlayingPane.queue);
      case MoreAction.source:
        // 与错误横幅「换源」同一条分路：音乐/B 站开页内音质与换源表，
        // 听书交给宿主 showFailoverSheet。
        // 没有 onOpenFailover 时退回旧的 onOpenSourceSheet 语义。
        if (widget.onOpenFailover != null) {
          _failoverFromBanner();
        } else {
          widget.onOpenSourceSheet?.call();
        }
      case MoreAction.addToPlaylist:
        _addCurrentToPlaylist();
      case MoreAction.info:
        unawaited(
          showSongInfoSheet(
            context: context,
            dark: MeiloSkin.sheetDark(context),
            rows: _songInfoRows(),
            onOpenCredits: _openCreditsSheet,
          ),
        );
      case MoreAction.lyric:
        unawaited(
          showLyricSettingsSheet(
            context: context,
            state: _s,
            rid: _ep?.rid ?? '',
            dark: MeiloSkin.sheetDark(context),
            canShareLyrics: _loadedLyricLines.isNotEmpty,
            onShareLyrics: _loadedLyricLines.isNotEmpty ? _openLyricShareSheet : null,
          ),
        );
      case MoreAction.sleep:
        unawaited(_pickSleepMinutes());
      case MoreAction.copy:
        _copySongInfo();
      case MoreAction.favorite:
        setState(() => _s.toggleFavOf(_s.bookId));
      case MoreAction.close:
        widget.onClose();
    }
  }

  /// 打开「制作歌词分享卡」：歌词由 [LyricsPane] 预先装载，这里只做组装与转场。
  void _openLyricShareSheet() {
    if (!mounted || _loadedLyricLines.isEmpty) return;
    unawaited(
      showLyricShareSheet(
        context: context,
        title: _title,
        artist: _artist,
        coverUrl: _cover,
        palette: widget.palette,
        lines: _loadedLyricLines,
        initialIndex: _loadedLyricIndex,
        dark: MeiloSkin.sheetDark(context),
      ),
    );
  }

  /// 把当前正在放的那首歌交给「添加到歌单」表。
  ///
  /// 播放页手里是 [BookAudio]，[MusicSong] 的 rid / 封面都在第一集与书元数据里；
  /// 没有有效曲目（听书的多回目书、空 rid）就不弹表，只说一句为什么。
  Future<void> _addCurrentToPlaylist() async {
    final book = _book;
    final ep = _ep;
    final rid = ep?.rid ?? '';
    if (book == null || rid.isEmpty || MusicPlatform.fromRid(rid) == null) {
      showToast('当前没有可添加的歌曲');
      return;
    }
    final song = songFromPlaying(book, ep!);
    await showAddToPlaylistSheet(context: context, song: song);
  }

  /// 歌曲信息表的行。取不到的一律留空 —— 表里画成「—」，不编造。
  ///
  /// 两行会按内容消失：回目与标题一模一样时（音乐模式下集名就是歌名）、
  /// 专辑 ID 与资源 ID 的尾段相同（网易云的 albumId 就是歌曲 id）。
  /// 同一张表里出现两遍同样的字是噪声，不是信息。
  Map<String, String> _songInfoRows() {
    final ep = _ep;
    // 用 EP 元数据兜底：刚切歌还没 buffer 出真实时长时，信息表也显示已知值。
    final duration = _total > Duration.zero
        ? _total
        : (ep != null && ep.duration > 0
            ? Duration(seconds: ep.duration)
            : Duration.zero);
    final rid = ep?.rid ?? '';
    final epName = ep?.name ?? '';
    final albumId = _book?.albumId.toString() ?? '';
    final ridTail = rid.contains(':') ? rid.split(':').last : rid;
    return <String, String>{
      '标题': _title,
      '歌手': _artist,
      if (epName.isNotEmpty && epName != _title) '回目': epName,
      '时长': duration > Duration.zero ? fmtDur(duration) : '',
      '音源': _sourceLabel(),
      '资源 ID': rid,
      if (albumId.isNotEmpty && albumId != ridTail) '专辑 ID': albumId,
    };
  }

  /// 从歌词头解析出来的制作人员表，打开「制作人员」弹层用。
  ///
  /// 曲目元数据来自正在放的这一首；音质写**实际在放**的档位（与音质胶囊同源），
  /// 音源写 [_sourceLabel]，时长用播放器实测的总时长。歌词没取到时制作人员为空，
  /// 弹层自己会收起那一组，只留「暂未从歌词中解析到词曲制作信息」。
  void _openCreditsSheet() {
    if (!mounted) return;
    final rid = _ep?.rid ?? '';
    final platform = MusicPlatform.fromRid(rid);
    final actual = widget.player.qualityFor(rid)?.label;
    final credits = SongCredits.fromLines(
      lines: _loadedLyricLines,
      title: _title,
      artist: _artist,
      album: '',
      cover: _cover,
      sourceLabel: _sourceLabel(),
      qualityLabel: actual ?? (platform == null ? '' : _qualityChipLabel(platform)),
      durationSec: _total.inSeconds,
    );
    unawaited(
      showSongCreditsSheet(
        context: context,
        credits: credits,
        dark: MeiloSkin.sheetDark(context),
      ),
    );
  }

  /// 复制歌曲信息：和歌曲信息表同样的内容，纯文本，粘到哪儿都能读。
  void _copySongInfo() {
    final lines = <String>[
      for (final entry in _songInfoRows().entries)
        if (entry.value.isNotEmpty) '${entry.key}：${entry.value}',
    ];
    if (lines.isEmpty) return;
    unawaited(
      Clipboard.setData(ClipboardData(text: lines.join('\n'))).then((_) {
        showToast('歌曲信息已复制');
      }),
    );
  }

  Future<void> _pickSleepMinutes() async {
    final picked = await showSleepSheet(
      context: context,
      minutes: _s.sleepMinutes,
    );
    if (picked == null || !mounted) return;
    widget.player.setSleep(picked);
    showToast(picked == 0 ? '已关闭定时睡眠' : '定时关闭：$picked 分钟后停止');
  }

  /// 「正在播放」下面那行小字：这一首是从哪家来的。
  ///
  /// 五个音源都在用（回声 / 酷我 / 酷我听书 / 蜻蜓 / 网易云），用户听得出来
  /// 换台了但看不出来 —— 歌名一样、封面色不一样，不写一行就永远不知道刚才
  /// 那首为什么没词或者音质差。
  String _sourceLabel() {
    final rid = _ep?.rid ?? '';
    final cutoff = rid.indexOf(':');
    final tag = cutoff > 0 ? rid.substring(0, cutoff) : '';
    final byRid = _labelForTag(tag);
    if (byRid != null) return byRid;
    // 老记录（以及走了换源的那几回）rid 可能是个裸 id，认不出来就退到
    // 书的本地 id —— 它首字母就是来源：w 网易云 / n QQ / g 酷狗 …
    final id = _book?.id ?? '';
    if (id.isEmpty) return '在线音源';
    return _labelForTag(id.substring(0, 1)) ?? '在线音源';
  }

  /// rid 前缀（`wy:` / `qq:`）与本地 id 首字母（`w…` / `n…`）都走这一张表。
  static String? _labelForTag(String tag) => switch (tag) {
    'wy' || 'w' => '网易云音乐',
    'qq' || 'n' => 'QQ 音乐',
    'kg' || 'g' => '酷狗',
    // 酷我的歌 rid 是裸数字（没有前缀），认平台只能退到本地 id 首字母 u。
    'kw' || 'u' || 'kwm' => '酷我音乐',
    'mg' || 'm' => '咪咕音乐',
    'kwts' || 't' => '酷我听书',
    'e' || 'echo' => '回声',
    'qt' || 'qtfm' || 'q' => '蜻蜓 FM',
    'sub' || 'subsonic' || 's' => '自建音乐库',
    'v' || 'bili' => '哔哩哔哩',
    'mf' || 'f' => '听书插件',
    _ => null,
  };

  /// 音质胶囊自己的定位锚：菜单要贴着它弹。
  ///
  /// 用整页的 `context` 算 anchor 会弹到屏幕外 —— 这个 State 的盒子是整屏，
  /// 底面中心落在底边，菜单就跑到视口外面去了。
  final GlobalKey _qualityChipKey = GlobalKey();

  /// 进度条那行中段的胶囊：有档位的平台挂档位（可点），其余挂源名。
  ///
  /// 判据就是 [MusicQualityPrefs.selectable]——**有档位表才有得选**。网易云 /
  /// QQ / 酷狗 / 酷我音乐在列（酷我 2026-11-06 起：`kw:` rid 走 carSign，
  /// 128k / 320k / flac 三档真的是三份源）。哔哩哔哩、酷我听书、回声、自建库
  /// 那条链路本来就不分档，给它们挂一枚「无损」是骗人 —— 点开也改不了任何
  /// 东西，所以仍旧只报源名。
  Widget _middleChip(double tracking) {
    final rid = _ep?.rid ?? '';
    final platform = _resolvedMusicPlatform();
    if (platform == null || !MusicQualityPrefs.selectable.contains(platform)) {
      // 音乐没有档位（咪咕）或老历史丢了 rid：只能换源，绝不绑听书回调。
      if (platform != null) {
        return GestureDetector(
          key: _qualityChipKey,
          behavior: HitTestBehavior.opaque,
          onTap: _openMusicSourceMenu,
          child: AmSourceChip(
            label: _sourceLabel(),
            dark: _dark,
            tracking: tracking,
            trailing: true,
          ),
        );
      }
      // B 站音轨没有档位，但能换到别的音乐平台：给个可点的「换源」入口，
      // 否则听 B 站遇到版权/音源问题就完全无路可走（用户反馈）。
      if (rid.startsWith('bili:') ||
          RemoteBook.sourceOfLocalId(_s.bookId) == RemoteBook.bili) {
        return GestureDetector(
          key: _qualityChipKey,
          behavior: HitTestBehavior.opaque,
          onTap: _openBiliSourceMenu,
          child: AmSourceChip(
            label: _sourceLabel(),
            dark: _dark,
            tracking: tracking,
            trailing: true,
          ),
        );
      }
      // 听书（酷我听书 / 蜻蜓 / 回声这类非音乐链路）：有宿主回调就把源名胶囊
      // 变成可点的「换源」入口，否则只是一行字（与旧版逐像素一致）。
      if (widget.onOpenFailover != null) {
        return GestureDetector(
          key: _qualityChipKey,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onOpenFailover!.call();
          },
          child: AmSourceChip(
            label: _sourceLabel(),
            dark: _dark,
            tracking: tracking,
            trailing: true,
          ),
        );
      }
      return AmSourceChip(
        label: _sourceLabel(),
        dark: _dark,
        tracking: tracking,
      );
    }
    final quality = _effectiveQuality(platform);
    final glyphColor = _dark
        ? Colors.white.withValues(alpha: 0.72)
        : Colors.black.withValues(alpha: 0.62);
    final switching = _switchingQuality;
    return GestureDetector(
      key: _qualityChipKey,
      behavior: HitTestBehavior.opaque,
      // 切换中挡掉重复点击：再开一张表只会排队重载，反而把切换拖慢。
      onTap: switching != null ? null : () => _openQualityMenu(platform),
      child: AmSourceChip(
        label: switching != null ? '${switching.label}…' : quality.label,
        dark: _dark,
        tracking: tracking,
        trailing: true,
        leading: switching != null
            ? SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  valueColor: AlwaysStoppedAnimation<Color>(glyphColor),
                ),
              )
            : isDolbyAtmosQuality(quality)
            ? AmAtmosIcon(
                key: const ValueKey<String>('am-atmos-icon'),
                color: glyphColor,
              )
            : isLosslessQuality(quality)
            ? AmLosslessIcon(
                key: const ValueKey<String>('am-lossless-icon'),
                color: glyphColor,
              )
            : null,
      ),
    );
  }

  /// 胶囊文字与徽标共用的这一档：实际解析出来的优先，没解析出来才退到偏好。
  ///
  /// 优先写**正在放的那一档**（[PlayerService.currentQuality]）：平台给不出无损时
  /// 会往下退，此时若还写设置里那枚「无损」，用户就永远发现不了自己听的是 128k。
  /// 只认「为当前这条 rid 解析出来的档位」：换源瞬间 rid 已变、新档位还没
  /// 回来时，别把上一家的无损挂在这首头上（用户反馈的「外面没改过来」）。
  MusicQuality _effectiveQuality(MusicPlatform platform) {
    final actual = widget.player.qualityFor(_ep?.rid ?? '');
    final pref = MusicQualityPrefs.decode(_s.musicQualitySpec).of(platform);
    return actual ?? pref;
  }

  String _qualityChipLabel(MusicPlatform platform) =>
      _effectiveQuality(platform).label;

  bool _matchesTrackSnapshot(String bookId, int epIndex, String rid) =>
      _s.bookId == bookId && _s.epIndex == epIndex && (_ep?.rid ?? '') == rid;

  /// 点胶囊弹出的那张表：上半换源、下半音质。
  ///
  /// 勾打在**实际在放的那一档**上（与胶囊文字同源）：选了母带但平台只给无损时，
  /// 表里勾的也是无损 —— 两处必须一致，否则用户以为自己没切成功。actual 还没
  /// 解析出来时表内退回设置值。
  Future<void> _openQualityMenu(MusicPlatform platform) async {
    final snapBookId = _s.bookId;
    final snapEpIndex = _s.epIndex;
    final snapRid = _ep?.rid ?? '';
    final prefs = MusicQualityPrefs.decode(_s.musicQualitySpec);
    final wanted = prefs.of(platform);
    final artist = _artist.trim();
    final seed = artist.isEmpty ? _title.trim() : '${_title.trim()} $artist';
    HapticFeedback.selectionClick();
    final pick = await showTuneSheet(
      context: context,
      seed: seed,
      currentRid: snapRid,
      wanted: wanted,
      actual: widget.player.qualityFor(snapRid),
      // 底表跟应用主题走，不跟这一页的深色舞台走（见 MeiloSkin.sheetDark）：
      // 浅色主题下这块表该是白底，跟设置页、搜索页一套，而不是一块黑。
      dark: MeiloSkin.sheetDark(context),
      state: _s,
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case TuneSourcePick(:final song):
        if (!_matchesTrackSnapshot(snapBookId, snapEpIndex, snapRid)) {
          showToast('当前曲目已切换，已取消换源');
          return;
        }
        await _switchToSource(
          song,
          expectedBookId: snapBookId,
          expectedEpIndex: snapEpIndex,
          expectedRid: snapRid,
        );
      case TuneQualityPick(:final quality):
        await _applyQuality(
          platform,
          quality,
          prefs,
          reloadIfSameTrack: _matchesTrackSnapshot(
            snapBookId,
            snapEpIndex,
            snapRid,
          ),
        );
    }
  }

  /// B 站音轨没有音质档位，但可以换到别的音乐平台：只开「换源」半边。
  Future<void> _openBiliSourceMenu() async {
    final snapBookId = _s.bookId;
    final snapEpIndex = _s.epIndex;
    final snapRid = _ep?.rid ?? '';
    // 合集大标题常带「【Hi-Res】《晴天》现场版」与 UP 主名；换源只认歌名，
    // 多 P 时优先当前分 P 的标题。
    final epName = _ep?.name.trim() ?? '';
    final raw = _s.totalOf(_s.bookId) > 1 && epName.isNotEmpty ? epName : _title;
    final seed = cleanBiliTitle(raw);
    HapticFeedback.selectionClick();
    final pick = await showTuneSheet(
      context: context,
      seed: seed,
      currentRid: snapRid,
      wanted: MusicQuality.k320, // 不展示音质，仅占位
      showQuality: false,
      dark: MeiloSkin.sheetDark(context),
      state: _s,
    );
    if (!mounted || pick == null) return;
    if (pick is TuneSourcePick) {
      if (!_matchesTrackSnapshot(snapBookId, snapEpIndex, snapRid)) {
        showToast('当前曲目已切换，已取消换源');
        return;
      }
      await _switchToSource(
        pick.song,
        expectedBookId: snapBookId,
        expectedEpIndex: snapEpIndex,
        expectedRid: snapRid,
      );
    }
  }

  /// 换到另一家平台的同一首歌。
  ///
  /// 顺序与 [showFailoverSheet] 一致：先换 rid 再重试 —— `retry()` 会重新读
  /// state 里的这一集，反过来的话它拿到的还是那条不要了的 rid，白重试一次。
  Future<void> _switchToSource(
    MusicSong song, {
    String? expectedBookId,
    int? expectedEpIndex,
    String? expectedRid,
  }) async {
    final rid = song.playRid;
    final bookId = _s.bookId;
    if (rid.isEmpty || bookId.isEmpty) return;
    if (expectedBookId != null &&
        expectedEpIndex != null &&
        expectedRid != null &&
        !_matchesTrackSnapshot(expectedBookId, expectedEpIndex, expectedRid)) {
      showToast('当前曲目已切换，已取消换源');
      return;
    }
    _s.swapEpisodeRid(
      bookId,
      _s.epIndex,
      rid,
      title: song.name,
      duration: song.seconds > 0 ? Duration(seconds: song.seconds) : null,
    );
    // 这条 rid 属于另一个源站，路由里可能还留着它上一次的失败记录。
    widget.player.sources.invalidate(rid);
    _s.logEvent('换源：${song.source.label} · ${song.name}');
    setState(() {});
    showToast('已换到 ${song.source.label}：${song.name}');
    await widget.player.retry();
  }

  /// 改这一首的档位偏好并按新档重换一次链路。
  Future<void> _applyQuality(
    MusicPlatform platform,
    MusicQuality picked,
    MusicQualityPrefs prefs, {
    bool reloadIfSameTrack = true,
  }) async {
    final currentRid = _ep?.rid ?? '';
    final preferred = prefs.of(platform);
    final currentActual = widget.player.qualityFor(currentRid);
    // 偏好与实得档都已经是目标档才算「没得切」；偏好是无损但还在播 24Bit
    // （旧缓存回放 / 上次降级残留）时必须照常重载，否则用户点「无损」没反应。
    if (picked == preferred &&
        (!reloadIfSameTrack || currentActual == picked)) {
      showToast('当前已是 ${picked.label}');
      return;
    }
    if (!reloadIfSameTrack) {
      _s.markMusicQuality(prefs.withQuality(platform, picked).encode());
      setState(() {});
      showToast('已设为默认 ${picked.label}');
      return;
    }
    // 弹框已经 pop 了，这里立刻把胶囊切成加载态并先报一句，用户才知道在切。
    if (!mounted) return;
    setState(() => _switchingQuality = picked);
    showToast('正在切换为 ${picked.label}…');
    final QualitySwitchResult res;
    try {
      res = await widget.player.switchQuality(currentRid, picked);
    } finally {
      if (mounted) setState(() => _switchingQuality = null);
    }
    if (res.status == QualitySwitchStatus.cancelled) return;
    // 只在真正切成功时提交偏好；保持原档 / 失败都不改（原音质偏好保留）。
    if (res.status == QualitySwitchStatus.switched && picked != preferred) {
      _s.markMusicQuality(prefs.withQuality(platform, picked).encode());
    }
    if (!mounted || (_ep?.rid ?? '') != currentRid) return;
    showToast(
      qualitySwitchResultToast(
        picked: picked,
        actual: res.actual,
        previous: res.previous,
        preferred: preferred,
        error: res.error,
        status: res.status,
      ),
    );
  }

  /// Apple Music 3:4 全出血封面：贴顶满宽，高度取 min(宽×1.18, 控制区顶+56)，
  /// 下缘用垂直 ShaderMask 从 60% 处开始渐隐，融进 BHP 流体背景而不出硬边。
  Widget _fullBleedArtwork(double width, PlayPlan plan) {
    final height = fullBleedArtworkHeight(width, plan);
    final coverUrl = _cover;
    return ShaderMask(
      key: const ValueKey<String>('am-full-bleed-artwork'),
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [
          Color(0xFFFFFFFF),
          Color(0xFFFFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: const [0.0, 0.60, 1.0],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: SizedBox(
        width: width,
        height: height,
        child: TrackArtworkSwitcher(
          trackKey: _trackKey,
          reduced: Motion.reduced(context),
          child: CoverArt(
            url: coverUrl,
            size: width,
            radius: 0,
            expand: true,
            onImageReady: () => _onCoverRendered(coverUrl),
            placeholderColor: playerBackdropBaseColor(
              widget.palette,
              dark: widget.dark,
            ),
          ),
        ),
      ),
    );
  }

  /// 封面静态位图层：单独缓存进 [RepaintBoundary] 且关闭内层圆角裁切，
  /// 展开与歌词变形全程零重栅格化，只由外层 [_artworkShell] 做 GPU 裁切与阴影。
  Widget _artworkImage(double side) {
    // 曲目身份由外层 TrackArtworkSwitcher 负责；这里只缓存静态位图。
    // 同一首换源时仍走 URL 键的轻量淡换，但不再叠一层缩放。
    final coverUrl = _cover;
    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: Motion.of(context, AmMotion.artworkSwap),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: child,
        ),
        child: KeyedSubtree(
          key: ValueKey<String>(_cover),
          child: CoverArt(
            url: coverUrl,
            size: side,
            radius: 0,
            decodeSize: side,
            onImageReady: () => _onCoverRendered(coverUrl),
            placeholderColor: playerBackdropBaseColor(
              widget.palette,
              dark: widget.dark,
            ),
          ),
        ),
      ),
    );
  }

  /// 封面外壳：单层圆角裁切 + Apple Music 双层真实投影。
  ///
  /// 外层是 28dp 的环境扩散（深 42% / 浅 16%），内层是 8dp 的接触压底
  /// （深 28% / 浅 10%）。两层都只按 [shadowStrength] 调透明度，模糊半径钉死，
  /// 避免每帧重算高斯模糊；弱到看不见时整组卸掉，静止帧零开销。
  Widget _artworkShell({
    required double cornerRadius,
    required double shadowStrength,
    required Widget child,
  }) {
    final radius = BorderRadius.circular(cornerRadius);
    final k = shadowStrength.clamp(0.0, 1.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: k <= 0.02
            ? const <BoxShadow>[]
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: (_dark ? 0.42 : 0.16) * k,
                  ),
                  blurRadius: AmLayout.artworkShadow,
                  offset: Offset(0, 14 * k),
                ),
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: (_dark ? 0.28 : 0.10) * k,
                  ),
                  blurRadius: 8,
                  offset: Offset(0, 3 * k),
                ),
              ],
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
  }

  Widget _buildScrubber(double tracking) {
    // 进度只喂这一格：播放器 200ms 一次的上报通过 [AppState.positionListenable]
    // 直达轨道与两端时间标签，播放页整棵树一次都不重建（Issue #9）。
    return ValueListenableBuilder<Duration>(
      valueListenable: _s.positionListenable,
      builder: (context, live, _) => _buildScrubberTrack(tracking, live),
    );
  }

  /// [live] 是 `positionListenable` 这一帧的播放位置（含手势拖动与 pendingSeek 锁）。
  Widget _buildScrubberTrack(double tracking, Duration live) {
    // 预缓冲期 _total 还是 0：先拿 EP 元数据里的时长顶上，进度条立刻显示
    // 真实总时长，右侧不再闪 -0:00；彻底未知时才落到原逻辑。
    final total = _total > Duration.zero
        ? _total
        : (_ep != null && _ep!.duration > 0
            ? Duration(seconds: _ep!.duration)
            : Duration.zero);
    // 松手后到播放器真正跟上之前，显示的仍是目标位置（pendingSeek 锁）。
    final pending = _pendingSeek;
    final locked =
        pending != null &&
        total > Duration.zero &&
        (live - pending).abs() > AmLayout.pendingSeekSettle;
    final drag = _dragValue;
    final shownPos = drag != null
        ? (total > Duration.zero
              ? Duration(
                  milliseconds: (total.inMilliseconds * drag.clamp(0.0, 1.0))
                      .round(),
                )
              : live)
        : (locked ? pending : live);
    final frac = AmLayout.amScrubFraction(total, shownPos);
    return AnimatedBuilder(
      animation: _scrubPress,
      builder: (context, _) {
        final t = _scrubPress.value;
        final reduced = Motion.reduced(context);
        final timeScale = scrubberTimeScale(t, reduced: reduced);
        // 1.05 的外层放大只作用在轨道上：时间行自己由 scrubberTimeScale(t)
        // 独立驱动 1.0 → 1.06。此前两层相乘（1.05×1.06≈1.113）让时间戳
        // 虚胖、与轨道对不齐；拆开后手感利落，纯函数契约也不动。
        return Column(
          children: [
            Transform.scale(
              scale: 1 + (AmLayout.scrubPressScale - 1) * t,
              alignment: Alignment.center,
              child: _Scrubber(
                fraction: frac,
                press: t,
                dark: _dark,
                semanticValue: AmLayout.amPosition(shownPos),
                buffering: widget.player.isLoading,
                onPressStart: _pressScrubber,
                onPressEnd: _releaseScrubber,
                onChanged: (f) => setState(() => _dragValue = f),
                onSpeedChanged: (s) => setState(() => _scrubSpeed = s),
                onCancel: () {
                  if (_dragValue != null || _scrubSpeed != null) {
                    setState(() {
                      _dragValue = null;
                      _scrubSpeed = null;
                    });
                  }
                },
                onDone: (f) {
                  _seekTo(f);
                  setState(() {
                    _dragValue = null;
                    _scrubSpeed = null;
                  });
                },
              ),
            ),
              const SizedBox(height: 2),
              // 时间行是固定的 22dp（AmLayout.timeRowHeight），装不下 1.3×
              // 系统字号：整行钳死 1.0，宁可时间戳不跟着放大，也不能让
              // 进度条把上下两段顶开。
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.0,
                child: SizedBox(
                  height: AmLayout.timeRowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Row(
                    children: [
                      Transform.scale(
                        key: const ValueKey<String>('am-scrub-elapsed-scale'),
                        scale: timeScale,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          AmLayout.amPosition(shownPos),
                          style: MeiloType.style(
                            size: AmLayout.timeSize,
                            weight: FontWeight.w500,
                            color: AmColors.timeLabel(_dark, press: t),
                            tracking: tracking,
                            tabular: true,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: (() {
                            final speed = _scrubSpeed;
                            final label = speed == null
                                ? null
                                : scrubSpeedLabel(speed);
                            if (label == null) return _middleChip(tracking);
                            return Container(
                              key: const ValueKey<String>('am-scrub-speed-pill'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _dark
                                    ? Colors.white.withValues(alpha: 0.22)
                                    : Colors.black.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                label,
                                style: MeiloType.style(
                                  size: 10,
                                  weight: FontWeight.w700,
                                  color: AmColors.title(_dark),
                                  tracking: tracking,
                                ),
                              ),
                            );
                          })(),
                        ),
                      ),
                      Transform.scale(
                        key: const ValueKey<String>('am-scrub-remaining-scale'),
                        scale: timeScale,
                        alignment: Alignment.centerRight,
                        child: Text(
                          total <= Duration.zero
                              ? '--:--'
                              : AmLayout.amRemaining(total, shownPos),
                          // 右侧「-剩余」比左侧小一号、粗一档（源码 11sp Bold）。
                          style: MeiloType.style(
                            size: AmLayout.timeRemainingSize,
                            weight: FontWeight.w700,
                            color: AmColors.timeLabel(_dark, press: t),
                            tracking: tracking,
                            tabular: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildTransport() {
    final fg = AmColors.title(_dark);
    final q = _s.queue;
    // 「有没有下一首」由队列说了算，不是由按钮说了算。
    //
    // 队列里只有当前这一首（从搜索结果/榜单直接点开某首歌时就是这样）时
    // peekNext 返回 null —— 这时再画一颗实心可按的「下一首」，点下去什么
    // 都不会发生，看起来就是「功能坏了」。MeiloX 的写法是
    // enabled = canSkipNext，按不动就置灰，用户立刻知道到头了。
    //
    // 队列只有一首时仍要退回到「这本书的下一回」：听书模式的整本集表不走
    // 队列（QueueItem 只描述单集专辑），那是 PlayerService.next() 的老路径。
    //
    // 但音乐模式例外：这颗键永远可按。队列里没有下一首时 [PlayerService.next]
    // 会先拿首页那份列表补一次，仍无目标就原地重播 —— 按下去一定有反馈。
    // 置灰看着「诚实」，用户读到的是「坏了」（2026-10-29 反馈）。
    const canNext = true;
    // 出错时只要还有别的曲目可切，「上一首」就必须可用 —— 失败态里位置是 0，
    // 旧判据会把它禁灰，用户连退一首自救都做不到。
    final alwaysCanPrev =
        q.hasMultiple ||
        (widget.player.lastError != null &&
            _s.bookId.isNotEmpty &&
            _s.totalOf(_s.bookId) > 1);
    Widget buildPrevButton(bool enabled) => AppleMusicSkipButton(
      forward: false,
      iconSize: AmLayout.transportSize,
      targetSize: AmLayout.playSize,
      enabled: enabled,
      color: fg,
      semanticLabel: '上一首',
      onPressed: () => widget.player.prev(),
      onLongPress: () {
        HapticFeedback.mediumImpact();
        unawaited(widget.player.shift(const Duration(seconds: -15)));
        showToast('快退 15 秒');
      },
    );
    // 三个键的格子等宽（源码是三个 weight(1f) 夹在 0.4f 的 Spacer 之间），
    // 所以中心的播放键天然居中，左右两键的圆心不在「自己那一格的中心」也
    // 无所谓 —— 视觉重量靠图标对齐，不靠盒子对齐。
    return SizedBox(
      height: AmLayout.transportRowHeight,
      child: Row(
        children: [
          const Spacer(flex: 4),
          Expanded(
            flex: 10,
            child: Center(
              // 单曲队列下只有播放超 3 秒才启用「上一首」（重头播）；局部订阅
              // positionListenable，避免整页重建又能实时亮起。
              child: alwaysCanPrev
                  ? buildPrevButton(true)
                  : ValueListenableBuilder<Duration>(
                      valueListenable: _s.positionListenable,
                      builder: (context, pos, _) =>
                          buildPrevButton(pos > const Duration(seconds: 3)),
                    ),
            ),
          ),
          Expanded(
            flex: 10,
            child: Center(
              child: AppleMusicTransportButton(
                targetSize: AmLayout.playSize,
                semanticLabel: _s.playing ? '暂停' : '播放',
                onPressed: () => widget.player.toggle(),
                // 缓冲时不换成 Material 转圈：Apple Music 的播放键一直在，
                //  buffering 由进度条上的流光表达，按钮始终可按。
                child: AppleMusicPlayPauseIcon(
                  playing: _s.playing,
                  // MeiloX 的字形盒就是 64dp：暂停条 42.5、播放三角 37.5，
                  // 我们用 44 的盒画出来是 29 / 33，肉眼小一号。
                  size: AmLayout.playSize,
                  color: fg,
                ),
              ),
            ),
          ),
          Expanded(
            flex: 10,
            child: Center(
              child: AppleMusicSkipButton(
                forward: true,
                iconSize: AmLayout.transportSize,
                targetSize: AmLayout.playSize,
                enabled: canNext,
                color: fg,
                semanticLabel: '下一首',
                onPressed: () => widget.player.next(),
                onLongPress: () {
                  HapticFeedback.mediumImpact();
                  unawaited(widget.player.shift(const Duration(seconds: 30)));
                  showToast('快进 30 秒');
                },
              ),
            ),
          ),
          const Spacer(flex: 4),
        ],
      ),
    );
  }

  /// Apple Music 的音量槽位：一条 7dp（按下弹到 12dp）的**无拇指**轨道，
  /// 两端各一颗喇叭。key 固定为 `am-volume-slider`，单测靠它抓拖动几何。
  ///
  /// 视觉与手势完全复用进度条那一套（[AmMotion.scrubSimulation] 的 spring、
  /// 整行 ×[AmLayout.scrubPressScale]、[AmColors.track] 的两档 α），差别只有：
  /// - 落点写的是**系统媒体音量**（Android 的 `STREAM_MUSIC`），实体音量键与
  ///   这条轨道双向同步（见 [SystemVolumeBridge]）；
  /// - 两端喇叭可点，一步 [AmLayout.volumeStep]，拖到端点时对应侧轻弹一次；
  /// - 按住时整行放大、轨道变粗、喇叭提亮（0.45 → 0.85）。
  ///
  /// 它挂在控制区里，所以歌词态收起控制区时跟整块一起滑走 —— 不穿透、不留残影。
  Widget _buildVolumeBar() {
    return SizedBox(
      height: AmLayout.volumeRowHeight,
      child: AnimatedBuilder(
        animation: _mergeVolume,
        builder: (context, _) {
          final t = _volumePress.value;
          final v = _volume.volume.clamp(0.0, 1.0);
          // 脉冲曲线 4t(1-t)：0 → 1 → 0，t=0.5 时最大，正好「弹一下」回原位。
          final pulse =
              4 * _volumePulse.value * (1 - _volumePulse.value) *
              AmLayout.volumeEndpointPulseScale;
          final ink = AmColors.volumeIcon(_dark, press: t);
          // 按住时喇叭再提一档亮度：静止清晰、拖动灵动。
          final pressGlow = t * 0.08;
          return Transform.scale(
            // 与进度条同一档：按下整行放大 1.05，只放大不位移，松手不跳。
            scale: 1 + (AmLayout.scrubPressScale - 1) * t,
            alignment: Alignment.center,
            child: Row(
              children: [
                _VolumeStepButton(
                  // 静音时左喇叭换成「打叉」那一颗，形状本身就是状态。
                  icon: v <= 0 ? AppIcons.volumeOff : AppIcons.volumeDown,
                  color: ink,
                  dark: _dark,
                  semanticLabel: '降低音量',
                  bounce: _volumeEndpoint == 0 ? pulse : 0,
                  nudgeX: volumeSpeakerNudge(t, isRight: false),
                  activeGlow: pressGlow,
                  volume: v,
                  isRight: false,
                  onTap: () => _stepVolume(-AmLayout.volumeStep),
                ),
                const SizedBox(width: AmLayout.volumeIconGap),
                Expanded(
                  child: _VolumeTrack(
                    key: const ValueKey<String>('am-volume-slider'),
                    volume: v,
                    press: t,
                    dark: _dark,
                    onPressStart: _pressVolume,
                    onPressEnd: _releaseVolume,
                    onChanged: _onVolumeChanged,
                    onDone: _onVolumeDone,
                  ),
                ),
                const SizedBox(width: AmLayout.volumeIconGap),
                _VolumeStepButton(
                  icon: AppIcons.volumeUp,
                  color: ink,
                  dark: _dark,
                  semanticLabel: '提高音量',
                  bounce: _volumeEndpoint == 1 ? pulse : 0,
                  nudgeX: volumeSpeakerNudge(t, isRight: true),
                  activeGlow: pressGlow,
                  volume: v,
                  isRight: true,
                  onTap: () => _stepVolume(AmLayout.volumeStep),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 底部动作条：歌词 / 播放模式 / 待播清单。
  ///
  /// 整行 alpha 0.5（源码 `PlayerActionToolbar.kt:322-323`）：这一排是「顺便调的」，
  /// 视觉重量必须低于上面那排传输键，否则一页里有两处同样响的按钮。
  ///
  /// 次序照源码 LYRICS / PLAY_MODE / QUEUE（`PlayerActionToolbar.kt:95-103`）。
  /// 2026-11-06 之前我们是 模式 / 队列 / 歌词 —— 顺手按常见度排的，但同一页左右
  /// 位置一漂，肌肉记忆就废；对齐源码后和 Apple 一致（歌词在左、队列在右）。
  /// 歌词放第一格还有个本地理由：点封面进歌词是隐藏手势，摆一颗明显的键才被发现。
  /// 当前这本书是不是「多回目」（B 站分 P / 有声书）：是才摆「选集」入口。
  bool get _hasEpisodes => _s.totalOf(_s.bookId) > 1;

  Widget _buildBottomRow() {
    final mode = widget.player.mode;
    final modeIcon = switch (mode) {
      'one' => AppIcons.repeatOne,
      'shuffle' => AppIcons.shuffle,
      _ => AppIcons.playOrder,
    };
    final ink = AmColors.title(_dark);
    final accent = MeiloAccent.resolve(widget.palette.accent, isDark: _dark);
    // 音频输出键：蓝牙 → 蓝牙字形，有线/USB → 耳机字形，否则通用投射字形。
    // 外接设备正在放音时提亮并在图标正下方补一行 10sp 设备名（单行省略号，
    // 不撑破 AmLayout.actionHit）。
    final device = _audioOutput.activeDevice;
    final external = _audioOutput.hasExternalActive;
    final outputIcon = switch (device.type) {
      AudioOutputType.bluetooth => AppIcons.bluetooth,
      AudioOutputType.wiredHeadset || AudioOutputType.usb => AppIcons.headphones,
      AudioOutputType.speaker => AppIcons.speaker,
      _ => AppIcons.airplay,
    };
    // 整行 α0.5 的弱化交给每颗键自己（_BottomButton 内部）：外层统一压
    // 0.5 的话，选中那颗也会被一起压掉，看不出「已开启」。
    //
    // 四颗等分整行宽度（360dp 屏上每颗约 77dp）：外接蓝牙时设备名才有地方
    // 完整居中显示，而不是在 56dp 里被截成「Xiaomi B...」。等分也保证四颗
    // 始终严格等距、以页面中轴左右对称。
    return SizedBox(
      height: AmLayout.actionHit,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: _BottomButton(
              icon: AppIcons.lyrics,
              color: ink,
              dark: _dark,
              // 歌词态 = 选中态：字形换实心 + accent 提亮（行 α 回到 1.0）。
              // 2026-11-07 按实拍口径从「白圆抠字」改成这一版：白圆是源码给
              // 「睡眠定时已启用」那种长驻动作的形状，不是歌词键的。
              selected: _pane == NowPlayingPane.lyrics,
              selectedIcon: AppIcons.lyricsFilled,
              selectedColor: accent,
              // 进/出同一个键：无障碍台词跟着当前所在态走。
              semanticLabel: _pane == NowPlayingPane.lyrics ? '退出歌词' : '歌词',
              onTap: () => _toPane(NowPlayingPane.lyrics),
            ),
          ),
          Expanded(
            child: _BottomButton(
              key: const ValueKey<String>('now-playing-audio-output-btn'),
              icon: outputIcon,
              color: ink,
              dark: _dark,
              selected: external,
              selectedColor: accent,
              semanticLabel: external ? '音频输出：${device.name}' : '音频输出',
              showDeviceName: external,
              deviceName: device.name,
              deviceColor: accent,
              onTap: () {
                unawaited(
                  showAudioOutputSheet(
                    context: context,
                    controller: _audioOutput,
                    dark: MeiloSkin.sheetDark(context),
                  ),
                );
              },
            ),
          ),
          Expanded(
            child: _BottomButton(
              icon: modeIcon,
              color: ink,
              dark: _dark,
              semanticLabel: widget.player.modeLabel,
              onTap: () => setState(widget.player.cycleMode),
            ),
          ),
          // 「选集」不摆在这一排：听歌本来就只有四颗键（歌词 / 音频输出 /
          // 模式 / 待播），多回目书多出一颗会让同一个页面在两种内容下长得
          // 不一样。选集入口挪进待播清单的标题行（见 [MusicQueuePage.onOpenEpisodes]）。
          Expanded(
            child: _BottomButton(
              icon: AppIcons.queue,
              color: ink,
              dark: _dark,
              selected: _pane == NowPlayingPane.queue,
              semanticLabel: '待播清单',
              onTap: () => _toPane(NowPlayingPane.queue),
            ),
          ),
        ],
      ),
    );
  }

  // ── 歌词态 ──────────────────────────────────────────────────────────────
  /// 歌词态只有歌词本身。
  ///
  /// 抓手与小标题行由舞台层画（它们是同一条时间轴上跟着 p 走的两个元素），
  /// 这里再画一份，过渡中途就会看见两个抓手、两个小封面在飞。
  /// 轻点歌词切换控制区，播放时五秒无操作后自动收起。
  /// [controlsTopInPane] 是进度条轨道顶在歌词视口内的位置（dp）：落点与底部
  /// 渐隐带的端点都固定在这条线上，控件自动隐藏时歌词不跟着动。
  Widget _buildLyrics(double tracking, double controlsTopInPane) {
    final rid = _ep?.rid ?? '';
    // 多 P 视频合集要按当前分 P 的歌名查词，不能再拿合集大标题（UP 主自己
    // 起的「2026 精选串烧」）去问；单集书与音乐仍用书名。
    final total = _s.totalOf(_s.bookId);
    final epName = _ep?.name.trim() ?? '';
    final lyricTitle = total > 1 && epName.isNotEmpty ? epName : _title;
    // 空态措辞靠内容模式，不靠 rid 前缀：rid 还没解析出来时保持音乐口径，
    // 明确的听书 rid（回声/酷我听书/蜻蜓/T78…）才老实说「有声书没有配套歌词」。
    final isMusicLyrics = MusicPlatform.fromRid(rid) != null ||
        rid.startsWith('bili:') ||
        LocalTrack.isLocalRid(rid) ||
        rid.trim().isEmpty;
    return LyricsPane(
      rid: rid,
      music: isMusicLyrics,
      // 与播放条同一个控制器、同一份繁简：切行时刻精确到同一个毫秒（Issue #6）。
      // 控制器挂在 AppState 上，两边都不必自己取词 / 转码 / 套偏移。
      controller: _s.activeLyrics,
      simplified: _s.lyricSimplified,
      // 只有「歌词这一页真的在台前」时才算可见：队列压在上面 / 停在封面态时，
      // 它自己的展示时钟停表，也不会在淡入途中偷偷滚一下。
      visible: _lyricOpen && !_queueOpen,
      // 从队列切回歌词时的静默预定位（见 [_setDetail]）。
      handle: _lyricsHandle,
      // 控制条自动收起后歌词下半屏恢复清晰，只留极浅底缘渐隐。
      controlsVisible: !_controlsHidden,
      position: _position,
      positionListenable: _s.positionListenable,
      // 展示时钟只在「真的在放 + 歌词这一层看得见」时转：队列态被
      // `amQueueDetailAlpha` 盖掉，那时还按 60fps 逐字上色是白烧帧。
      //
      // 判据用**面板身份**（_pane），不用过渡进度 `_lyric.value > 0`：后者要
      // 等 250ms 的转场动画跨过第一帧才为真，点下「歌词」后有两百毫秒歌词
      // 停在上一次的高亮行上不动，看着像时钟没走。
      playing:
          _pane == NowPlayingPane.lyrics &&
          _s.playing &&
          amQueueDetailAlpha(_queue.value) < 0.99,
      speed: _s.speed,
      tracking: tracking,
      onTap: _toggleLyricsControls,
      // 点某一行歌词就跳到那一行（行首时间）；当前行仍然只是收起/展开控件。
      onSeek: (at) => widget.player.seek(at),
      // 换行时把这一句的显示时间交给 AppState：「一键对齐」拿它当锚点。
      onLine: _s.markLyricCursor,
      // 切行时同步当前活跃行号，让歌词分享卡始终默认预选正在唱的那一句。
      onActiveIndexChanged: (index) {
        _loadedLyricIndex = index;
      },
      // 歌词装载完成（含换歌/校正后重算）时记下当前列表与行号，供分享卡复用。
      onLinesLoaded: (lines, index) {
        _loadedLyricLines = lines;
        _loadedLyricIndex = index;
      },
      title: lyricTitle,
      artist: _artist,
      album: '',
      duration: _total > Duration.zero
          ? _total
          : (_ep != null && _ep!.duration > 0
              ? Duration(seconds: _ep!.duration)
              : null),
      dark: widget.dark,
      // 三档排版偏好（字号 / 对齐 / 字体）由设置页写入 AppState，这里透传。
      // 原先这一处漏传了 lyricScale —— 音乐模式改字号没有任何反应。
      lyricScale: _s.lyricScale,
      lyricAlign: _s.lyricAlign,
      lyricFont: _s.lyricFont,
      lyricGlowSpeed: _s.lyricGlowSpeed,
      // 译文 / 发音开关由设置表与右下角语言胶囊共用同一份持久化状态。
      showTranslation: _s.showLyricTranslation,
      showRomaji: _s.showLyricRomaji,
      onToggleTranslation: () =>
          _s.markShowLyricTranslation(!_s.showLyricTranslation),
      onToggleRomaji: () => _s.markShowLyricRomaji(!_s.showLyricRomaji),
      // 全局滑杆 + 本曲微调：两者都作用在同一条时间轴上。
      lyricOffsetMs: _s.effectiveLyricOffsetMs(_ep?.rid ?? ''),
      topFade: AmLayout.lyricTopFade,
      bottomFade: AmLayout.lyricBottomFade,
      controlsTop: controlsTopInPane,
    );
  }

  // ── 队列态 ──────────────────────────────────────────────────────────────
  Widget _buildQueue(double tracking) => MusicQueuePage(
    state: _s,
    player: widget.player,
    // 打开待播清单落在当前这一条，而不是从第 1 条已播放开始。
    revealCurrentOnOpen: true,
    revealSignal: _queueReveal,
    // 多回目书：待播清单里整本回目都在，选集只剩「下载 / 缓存 / 升降序」
    // 这些列表本身给不了的能力，所以入口留在它的标题行上。
    onOpenEpisodes: _hasEpisodes ? widget.onOpenEpisodes : null,
    dark: _dark,
    tracking: tracking,
    accent: MeiloAccent.resolve(widget.palette.accent, isDark: _dark),
    onHeaderOffsetChanged: (offset) {
      if (mounted) _queueHeaderOffset.value = offset;
    },
    currentHeader: AnimatedBuilder(
      animation: _mergeQueueHeader,
      builder: (context, _) {
        // 与舞台上那行悬浮头部**共用**同一个 `_queueHeader` 进度做交叉淡入：
        // 队列打开到一半时两行各占一半不透明度，越过头就不再有 0/1 的硬切。
        // 外层队列层本身也在淡入（由 _queue 驱动），所以这里只跟头部进度。
        final t = (_queueOpen ? _queueHeader.value : 0.0).clamp(0.0, 1.0);
        final visible = Curves.easeOutCubic.transform(t);
        return IgnorePointer(
          ignoring: visible < 0.05,
          child: Opacity(
            opacity: visible,
            child: Stack(
              children: [
                Center(child: _buildTitleRow(tracking, p: 1)),
                Positioned(
                  left: 0,
                  top: 0,
                  width: AmLayout.lyricHeaderSize,
                  height: AmLayout.lyricHeaderSize,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toPane(NowPlayingPane.main),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// 一根 7dp（按下 12dp）的进度条 —— 和 Apple Music 一样**没有拇指**。
///
/// 粗细照 `thickness = 7.dp` → 按下弹到 12（`AppleMusicProgressSlider.kt:99-114`）。
/// 早先用 4dp，缩略图里细得像一条分隔线（YG 2026-11-06：「我说的宽是上下」）。
/// 命中区 28 只放大手感；不用 Material Slider 是因为它定死轨道/拇指/命中高度，
/// 改 theme 也压不出这种手感，点击跳转还带默认动效。
///
/// **没有拇指**是照源码画的（`.kt:220-234`）：只有两段圆角矩形 —— 未播
/// `White α0.5`、已播纯白，同一条 path 只 clip 一次，所以已播段末端是平口。
/// 早先我们在按下时画过一颗 accent 圆点，那是 Material Slider 的形状，不是
/// Apple Music 的：Apple 的「位置」就是已播白段的那条边。
///
/// 交互与源码一致（`.kt:125-131, 151-210, 302-319`）：
/// - 按下即变粗（Listener 的 pointerDown，不等 tap 的 100ms 超时）；
/// - 拖动只改预览，**松手才 seek** + 一次 LongPress 触感 + 1000ms pendingSeek；
/// - 键盘 ←/→ 每次 ±0.05、HOME/END 到 0/1；
/// - 读屏当 slider 暴露（等价 `progressBarRangeInfo`），±5% 可调。
class _Scrubber extends StatefulWidget {
  const _Scrubber({
    required this.fraction,
    required this.press,
    required this.dark,
    required this.semanticValue,
    required this.onPressStart,
    required this.onPressEnd,
    required this.onChanged,
    required this.onDone,
    this.onCancel,
    this.buffering = false,
    this.onSpeedChanged,
  });

  final double fraction;

  /// 按下进度 0..1，由父层的 spring 驱动（7→12 的粗细、整块 1.05 都用它）。
  final double press;

  final bool dark;

  /// 读屏念的位置（「1:43」）。
  final String semanticValue;

  final VoidCallback onPressStart;
  final VoidCallback onPressEnd;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onDone;
  final VoidCallback? onCancel;

  /// 正在缓冲：轨道上叠一层横向流光，替代播放键上的 Material 转圈。
  final bool buffering;

  /// 精细拖动档变化通知（null = 常速）。父层据此显示/收起速度胶囊。
  final ValueChanged<double?>? onSpeedChanged;

  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber>
    with SingleTickerProviderStateMixin {
  final FocusNode _focus = FocusNode(debugLabel: 'am-scrubber');

  /// 缓冲流光时钟：只在 buffering 且未开减动态时 repeat，松手/缓冲结束立即停。
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  /// 相对拖动状态：按下点不跳，后续位移按速度档折算。
  double _dragAnchorY = 0;
  double _lastDragX = 0;
  double _dragFrac = 0;
  double _lastSpeed = 1.0;
  bool _pointerCancelled = false;

  void _syncShimmer() {
    final shouldRun = widget.buffering && !Motion.reduced(context);
    if (!shouldRun) {
      if (_shimmer.isAnimating) _shimmer.stop();
      if (_shimmer.value != 0) _shimmer.value = 0;
      return;
    }
    if (!_shimmer.isAnimating) _shimmer.repeat();
  }

  @override
  void initState() {
    super.initState();
    // initState 里不能读 MediaQuery（Inherited 尚未就绪）；第一帧由
    // didChangeDependencies 接管，这里先把初值置到静止端。
    _shimmer.value = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncShimmer();
  }

  @override
  void didUpdateWidget(covariant _Scrubber oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncShimmer();
  }

  @override
  void dispose() {
    _shimmer.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 键盘/读屏的一步：±5%（源码 `.kt:151-176`）。
  void _step(double delta) =>
      widget.onDone((widget.fraction + delta).clamp(0.0, 1.0));

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _step(-0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _step(0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      widget.onDone(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      widget.onDone(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final h =
        AmLayout.scrubHeightIdle +
        (AmLayout.scrubHeightActive - AmLayout.scrubHeightIdle) * widget.press;
    // 读屏按 slider 暴露：value/increasedValue/decreasedValue 三件必须成套
    // （框架 line 3790 断言：有 increase 动作就必须同时给 value 与 increasedValue），
    // 百分比给「可调」用，具体时间放 hint —— 与源码 progressBarRangeInfo 等价。
    final pct = (widget.fraction * 100).round();
    final inc = ((widget.fraction + 0.05).clamp(0.0, 1.0) * 100).round();
    final dec = ((widget.fraction - 0.05).clamp(0.0, 1.0) * 100).round();
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Semantics(
        slider: true,
        label: '播放进度',
        value: '$pct%',
        increasedValue: '$inc%',
        decreasedValue: '$dec%',
        hint: widget.semanticValue,
        onIncrease: () => _step(0.05),
        onDecrease: () => _step(-0.05),
        child: LayoutBuilder(
          builder: (context, c) {
            final width = c.maxWidth;
            double fracOf(Offset local) =>
                width <= 0 ? 0 : (local.dx / width).clamp(0.0, 1.0);
            return Listener(
              // 按下即变粗。源码在 pointerInput 的 Initial pass 里就置
              // pointerPressed；Flutter 的 TapGestureRecognizer 要等 100ms 超时
              // 才发 onTapDown —— 手指按住却纹丝不动的那 100ms 就是「差一点」。
              onPointerDown: (_) {
                _pointerCancelled = false;
                _focus.requestFocus();
                widget.onPressStart();
              },
              onPointerUp: (_) => widget.onPressEnd(),
              onPointerCancel: (_) {
                _pointerCancelled = true;
                widget.onPressEnd();
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 轻点直接跳到落点；拖动则完全相对，按下那一下不跳。
                onTapUp: (d) => widget.onDone(fracOf(d.localPosition)),
                onHorizontalDragStart: (d) {
                  _dragAnchorY = d.localPosition.dy;
                  _lastDragX = d.localPosition.dx;
                  _dragFrac = widget.fraction;
                  _lastSpeed = 1.0;
                  widget.onChanged(_dragFrac);
                },
                onHorizontalDragUpdate: (d) {
                  final absDy = (d.localPosition.dy - _dragAnchorY).abs();
                  final speed = scrubSpeedMultiplier(absDy);
                  if (speed != _lastSpeed) {
                    _lastSpeed = speed;
                    HapticFeedback.selectionClick();
                    widget.onSpeedChanged?.call(speed);
                  }
                  final deltaFrac = width <= 0
                      ? 0.0
                      : ((d.localPosition.dx - _lastDragX) / width) * speed;
                  _lastDragX = d.localPosition.dx;
                  _dragFrac = (_dragFrac + deltaFrac).clamp(0.0, 1.0);
                  widget.onChanged(_dragFrac);
                },
                onHorizontalDragEnd: (_) {
                  final cancelled = _pointerCancelled;
                  _pointerCancelled = false;
                  widget.onSpeedChanged?.call(null);
                  if (cancelled) {
                    widget.onCancel?.call();
                  } else {
                    widget.onDone(_dragFrac);
                  }
                },
                onHorizontalDragCancel: () {
                  _pointerCancelled = false;
                  widget.onSpeedChanged?.call(null);
                  widget.onCancel?.call();
                },
                child: SizedBox(
                  height: AmLayout.scrubHitHeight,
                  child: Center(
                    child: SizedBox(
                      height: AmLayout.scrubCanvasHeight,
                      // 源码 .kt:220-234 只 clip 一条圆角 path，再往里 drawRect：
                      // radius = trackHeight / 2 —— 圆角是**那根条**的，不是 14dp
                      // 画布的。所以 clip 必须包在「条这一层」（高 h），包在画布上
                      // 时 7dp 的条碰不到画布的 14dp 圆角，常态两端就成了直角。
                      child: Center(
                        child: SizedBox(
                          width: double.infinity,
                          height: h,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(h / 2),
                            child: Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                Container(
                                  height: h,
                                  color: AmColors.track(
                                    widget.dark,
                                    press: widget.press,
                                  ),
                                ),
                                // 缓冲流光：一条窄渐变横扫过轨道。挂在基准轨道之后，
                                // 既保证 find.descendant(...Container).first 仍读到 h，
                                // 又让流光压在未播段上、被同一层圆角裁掉两端。
                                if (widget.buffering)
                                  AnimatedBuilder(
                                    animation: _shimmer,
                                    builder: (context, _) {
                                      final t = _shimmer.value;
                                      return Positioned.fill(
                                        key: const ValueKey<String>(
                                          'am-scrub-buffering-shimmer',
                                        ),
                                        child: Align(
                                          alignment: Alignment(
                                            -1 + 2 * t.clamp(0.0, 1.0),
                                            0,
                                          ),
                                          widthFactor: 0.35,
                                          heightFactor: 1,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                colors: [
                                                  Colors.transparent,
                                                  (widget.dark
                                                          ? Colors.white
                                                          : Colors.black)
                                                      .withValues(alpha: 0.42),
                                                  Colors.transparent,
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                FractionallySizedBox(
                                  widthFactor: widget.fraction.clamp(0.0, 1.0),
                                  child: Container(
                                    height: h,
                                    color: AmColors.trackPlayed(
                                      widget.dark,
                                      press: widget.press,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Apple Music 右端喇叭那三道 `variableValue` 风格的可变声波弧。
///
/// 只画「点亮」的那几道（0/1/2/3）；暗底的三道常驻幽灵弧由底下的
/// `AppIcons.volumeUp` 本体提供 —— 这样 `find.byIcon(AppIcons.volumeUp)`
/// 仍然恰好一颗，既有测试契约不动。
class _VolumeWaveArcsPainter extends CustomPainter {
  const _VolumeWaveArcsPainter({required this.tier, required this.color});

  /// 0..3，来自 [volumeWaveTier]。
  final int tier;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (tier <= 0) return;
    final stroke = (size.shortestSide * 0.12).clamp(1.4, 2.6).toDouble();
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    final cx = size.width * 0.34;
    final cy = size.height / 2;
    // 三道弧由内到外，半径随图标里那三道 SF wave 依次外扩。
    const radii = <double>[0.26, 0.42, 0.58];
    // 每道弧覆盖的角度，越往外越宽（更外圈的弧半径大、同样的角度显得更长）。
    const sweeps = <double>[0.95, 1.15, 1.35];
    for (var i = 0; i < tier && i < 3; i++) {
      final r = size.shortestSide * radii[i];
      final half = sweeps[i];
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, cy), radius: r),
        // 弧口朝右（3 点钟方向）：圆心在图标左侧，弧要往右张开才是喇叭的声波。
        // 原先从 -π/2 - half/2 起画 = 以 12 点钟为中心，弧口朝上，看着像 Wi-Fi。
        -half / 2,
        half,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VolumeWaveArcsPainter oldDelegate) =>
      oldDelegate.tier != tier || oldDelegate.color != color;
}

/// 音量条两侧的喇叭：命中区 32×28，图标 15，点一下 ±[AmLayout.volumeStep]。
///
/// 端点轻弹由 [bounce] 传进来（0 = 不动）：值来自父层的脉冲 controller，
/// 这里只负责把它画成一次缩放 —— 不需要自己养定时器，组件销毁时自然停。
/// [nudgeX] 是按压时父层算好的外推距离（左负右正），[activeGlow] 与 [volume]
/// 一起决定常态亮度：低音量时左喇叭略亮、高音量时右喇叭略亮。
class _VolumeStepButton extends StatelessWidget {
  const _VolumeStepButton({
    required this.icon,
    required this.color,
    required this.dark,
    required this.semanticLabel,
    required this.bounce,
    required this.nudgeX,
    required this.activeGlow,
    required this.volume,
    required this.isRight,
    required this.onTap,
  });

  final IconData icon;
  final Color color;

  /// 播放页舞台的明暗。**不能**读 `Theme.of(context).brightness`：全屏播放页
  /// 是固定的深色舞台，外层 MaterialApp 却是浅色主题，按压提亮方向会反掉
  /// （浅色下朝黑提亮，暗舞台上的喇叭越按越黑）。
  final bool dark;
  final String semanticLabel;

  /// 端点脉冲带来的额外缩放（0..volumeEndpointPulseScale）。
  final double bounce;

  /// 按压时往外推的距离（dp）；负 = 左，正 = 右。
  final double nudgeX;

  /// 按压驱动的额外提亮（0..0.08）。
  final double activeGlow;

  /// 当前音量，决定哪一侧喇叭更亮。
  final double volume;

  /// 这颗按钮在音量条的哪一侧（左 false / 右 true）。静音时左侧图标换成
  /// volumeOff，不能再靠图标形状反推左右。
  final bool isRight;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 低音量为左喇叭加分，高音量为右喇叭加分；两端最明显，中间接近对称。
    // 左右由构造参数显式给出：静音时左喇叭换成 volumeOff，按图标推断会出错。
    final sideBias = isRight ? volume : 1 - volume;
    final glow = activeGlow * (0.4 + 0.6 * sideBias);
    final glowColor = Color.lerp(
          color,
          dark ? Colors.white : Colors.black,
          glow,
        ) ??
        color;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: _TapPop(
        pressedScale: 0.92,
        onTap: onTap,
        // 视觉行高仍是 28dp，但命中区扩到 44×44dp（Transform.scale 不改布局）。
        child: Transform.scale(
          scale: AmLayout.volumeRowHeight / 44,
          alignment: Alignment.center,
          child: SizedBox(
          width: 44,
          height: 44,
          // 图标贴外沿对齐，消除原来 Center 造成的左右各 8.5dp 视觉缩进：
          // 喇叭外缘因此与上方进度条、封面严格垂直对齐。
          child: Align(
            alignment: isRight ? Alignment.centerRight : Alignment.centerLeft,
            child: Transform.translate(
              offset: Offset(nudgeX, 0),
              child: Transform.scale(
                // 端点弹跳 + 按压轻放大，两个源叠加但都不改变命中区。
                scale: 1 + bounce.clamp(0.0, 0.5) + activeGlow,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      icon,
                      key: const ValueKey<String>('am-volume-speaker-icon'),
                      size: AmLayout.volumeIconSize,
                      // 右端显示常驻的三道暗弧（SF Symbols variableValue 的
                      // "ghost arcs"）：用低透明度的 volumeUp 提供它们，
                      // find.byIcon(AppIcons.volumeUp) 仍然恰好一颗。
                      color: isRight
                          ? glowColor.withValues(alpha: glowColor.a * 0.30)
                          : glowColor,
                    ),
                    // 真正点亮的弧用矢量 CustomPaint 叠在上面：随音量把
                    // 0 / 1 / 2 / 3 道弧画成满亮色，对应 volumeWaveTier。
                    if (isRight)
                      CustomPaint(
                        key: const ValueKey<String>('am-volume-wave-arcs'),
                        size: Size.square(AmLayout.volumeIconSize),
                        painter: _VolumeWaveArcsPainter(
                          tier: volumeWaveTier(volume),
                          color: glowColor,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          ),
        ),
      ),
    );
  }
}

/// 轻量按压反馈：GestureDetector 竞技场判定 + 0.92 缩放，不改任何布局尺寸。
/// [Motion.reduced] 打开时停在静止态，只保留点击回调。
class _TapPop extends StatefulWidget {
  const _TapPop({
    required this.child,
    required this.onTap,
    this.pressedScale = 0.92,
  });

  final Widget child;
  final VoidCallback onTap;
  final double pressedScale;

  @override
  State<_TapPop> createState() => _TapPopState();
}

class _TapPopState extends State<_TapPop> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) {
        if (!reduced && mounted) setState(() => _pressed = true);
      },
      onTapUp: (_) {
        if (mounted && _pressed) setState(() => _pressed = false);
      },
      onTapCancel: () {
        if (mounted && _pressed) setState(() => _pressed = false);
      },
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed && !reduced ? widget.pressedScale : 1.0,
        duration: reduced
            ? Duration.zero
            : const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 播放页标题行右侧的收藏星标：原地弹跳 + 一次强调色光环脉冲。
///
/// 控制器归自己、`dispose()` 正常释放，动画跑完自然停 —— 不会给
/// `pumpAndSettle()` 留下未结束的 ticker。默认测试路径里不弹 toast：
/// Apple Music 的收藏反馈就是原地这一下，不需要额外留下 2100ms 定时器。
class _AnimatedFavoriteButton extends StatefulWidget {
  const _AnimatedFavoriteButton({
    super.key,
    required this.trackKey,
    required this.icon,
    required this.color,
    required this.liked,
    required this.dark,
    required this.onTap,
  });

  final String trackKey;
  final bool dark;
  final IconData icon;
  final Color color;
  final bool liked;
  final VoidCallback onTap;

  @override
  State<_AnimatedFavoriteButton> createState() =>
      _AnimatedFavoriteButtonState();
}

class _AnimatedFavoriteButtonState extends State<_AnimatedFavoriteButton>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 340);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
  );

  /// 本次是「加收藏」还是「取消收藏」：前者弹跳 + 光环，后者只轻触回弹。
  bool _celebrate = false;

  @override
  void didUpdateWidget(covariant _AnimatedFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trackKey != oldWidget.trackKey) {
      // 切歌带来的收藏态变化静默同步，不误触发弹跳/光环/震动。
      _controller.stop();
      _controller.value = 0;
      _celebrate = false;
      return;
    }
    if (widget.liked == oldWidget.liked) return;
    _celebrate = widget.liked;
    if (Motion.reduced(context)) return;
    if (widget.liked) {
      HapticFeedback.lightImpact();
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(
      widget.icon,
      size: AmLayout.actionGlyphStar,
      color: widget.color,
    );
    if (Motion.reduced(context)) {
      return _starFrame(child: glyph);
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final scale = _celebrate
            ? favoriteStarPopScale(t)
            : 1.0 - 0.14 * math.sin(math.pi * t);
        // 光环：半径 0.65 → 1.65，透明度 0.55 → 0.0，只给「加收藏」。
        final halo = _celebrate && t > 0 && t < 1
            ? Opacity(
                opacity: 0.55 * (1 - t),
                child: Transform.scale(
                  scale: 0.65 + t,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: widget.color, width: 1.5),
                    ),
                    child: const SizedBox(
                      width: AmLayout.actionDot,
                      height: AmLayout.actionDot,
                    ),
                  ),
                ),
              )
            : null;
        return _starFrame(
          child: Stack(
            alignment: Alignment.center,
            children: [
              ?halo,
              Transform.scale(scale: scale, child: glyph),
            ],
          ),
        );
      },
      child: glyph,
    );
  }

  Widget _starFrame({required Widget child}) {
    return Semantics(
      button: true,
      label: widget.liked ? '取消收藏' : '收藏',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          width: AmLayout.actionDot,
          height: AmLayout.actionDot,
          child: Center(
            child: Container(
              key: ValueKey<String>(
                'am-action-disc-${widget.liked ? "取消收藏" : "收藏"}',
              ),
              width: AmLayout.actionDisc,
              height: AmLayout.actionDisc,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.dark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.10),
                  width: 0.5,
                ),
              ),
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// 音量轨道：与 [_Scrubber] 同一套画法 —— 无拇指、两段圆角矩形、按下变粗。
///
/// 唯一的几何差别是它只占「整行减去两颗喇叭与两道缝」的那一段（父层用
/// Expanded 给），拖动比例就是这一段内的 dx 百分比。
class _VolumeTrack extends StatelessWidget {
  const _VolumeTrack({
    super.key,
    required this.volume,
    required this.press,
    required this.dark,
    required this.onPressStart,
    required this.onPressEnd,
    required this.onChanged,
    required this.onDone,
  });

  final double volume;

  /// 按下进度 0..1，由父层的 spring 驱动（轨道 7→12）。
  final double press;

  final bool dark;

  final VoidCallback onPressStart;
  final VoidCallback onPressEnd;
  final ValueChanged<double> onChanged;
  final void Function([double? value]) onDone;

  @override
  Widget build(BuildContext context) {
    final h =
        AmLayout.scrubHeightIdle +
        (AmLayout.scrubHeightActive - AmLayout.scrubHeightIdle) * press;
    // 读屏当 slider 暴露：value / increasedValue / decreasedValue 三件成套
    // （框架断言：有增减动作就必须同时给这三个）。一步 10%，与喇叭按钮一致。
    final pct = (volume * 100).round();
    final inc = ((volume + AmLayout.volumeStep).clamp(0.0, 1.0) * 100).round();
    final dec = ((volume - AmLayout.volumeStep).clamp(0.0, 1.0) * 100).round();
    return Semantics(
      slider: true,
      label: '音量',
      value: '$pct%',
      increasedValue: '$inc%',
      decreasedValue: '$dec%',
      onIncrease: () =>
          onDone((volume + AmLayout.volumeStep).clamp(0.0, 1.0)),
      onDecrease: () =>
          onDone((volume - AmLayout.volumeStep).clamp(0.0, 1.0)),
      child: LayoutBuilder(
        builder: (context, c) {
          final width = c.maxWidth;
          double fracOf(Offset local) =>
              width <= 0 ? 0 : (local.dx / width).clamp(0.0, 1.0);
          return Listener(
            // 按下即变粗：不等 tap 的 100ms 超时，与进度条同一个理由。
            onPointerDown: (_) => onPressStart(),
            onPointerUp: (_) => onPressEnd(),
            onPointerCancel: (_) => onPressEnd(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => onDone(fracOf(d.localPosition)),
              onHorizontalDragStart: (d) => onChanged(fracOf(d.localPosition)),
              onHorizontalDragUpdate: (d) => onChanged(fracOf(d.localPosition)),
              onHorizontalDragEnd: (_) => onDone(),
              child: SizedBox(
                height: AmLayout.volumeRowHeight,
                child: Center(
                  child: SizedBox(
                    height: AmLayout.scrubCanvasHeight,
                    child: Center(
                      child: SizedBox(
                        width: double.infinity,
                        height: h,
                        // clip 包在「条」这一层而不是 14dp 画布上：圆角是那根
                        // 条的（radius = h/2），与进度条逐像素一致。
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(h / 2),
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              Container(
                                height: h,
                                color: AmColors.track(dark, press: press),
                              ),
                              FractionallySizedBox(
                                widthFactor: volume.clamp(0.0, 1.0),
                                child: Container(
                                  height: h,
                                  color: AmColors.trackPlayed(
                                    dark,
                                    press: press,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BottomButton extends StatelessWidget {
  const _BottomButton({
    super.key,
    required this.icon,
    required this.color,
    required this.dark,
    required this.onTap,
    this.semanticLabel,
    this.selected = false,
    this.selectedIcon,
    this.selectedColor,
    this.showDeviceName = false,
    this.deviceName,
    this.deviceColor,
  });

  final IconData icon;
  final Color color;
  final bool dark;
  final VoidCallback? onTap;
  final String? semanticLabel;

  /// 选中态（2026-11-07 实拍口径）：字形换实心 + 强调色提亮，整颗回到 α1.0。
  ///
  /// 源码 PlayerActionToolbar.kt:251-292 的 PlayerPageActionButton 另有一个
  /// 「36dp 白圆 + DstOut 抠字」的开启态，那是给睡眠定时这种长驻动作的；
  /// Apple Music 的歌词键是「实心字形 + 提亮」，这里照后者。
  final bool selected;
  final IconData? selectedIcon;
  final Color? selectedColor;

  /// 外接设备时图标正下方那行 10sp 设备名。命中区不因此长高：名字从图标
  /// 底部那点空白里挤出来（图标 22 居中，上下各留 13dp）。
  final bool showDeviceName;
  final String? deviceName;
  final Color? deviceColor;

  @override
  Widget build(BuildContext context) {
    // 设备名字段空串（原生某次只回了 id，或测试注入的假设备）时不能进
    // 「图标 + 设备名」那一支：会把一颗 20dp 的图标配一行空文字排出来，
    // 图标比平时小一号、还错位，看着像键坏了。
    final externalDevice =
        showDeviceName && (deviceName?.trim().isNotEmpty ?? false);
    // 高对比反色胶囊：选中时深色底白字形、浅色底黑字形。外接音频输出**不画
    // 胶囊**：Apple Music 播放页底栏只给「歌词 / 队列」这类面板切换键垫底，
    // 蓝牙/AirPlay 键只提亮图标、在图标下方优雅居中显示设备名。
    final pillColor = dark
        ? Colors.white.withValues(alpha: 0.88)
        : Colors.black.withValues(alpha: 0.86);
    final inverseGlyph = dark ? const Color(0xFF1C1C1E) : Colors.white;
    final fg = selected
        ? (externalDevice ? (selectedColor ?? color) : inverseGlyph)
        : color;
    final iconWidget = Icon(
      selected ? (selectedIcon ?? icon) : icon,
      size: externalDevice ? 20 : 22,
      color: fg,
    );
    return Opacity(
      // 整行 α0.5（源码）改由每颗键自己承担，选中那颗例外 —— 外层统一压
      // 0.5 的话，选了也看不出「已开启」。
      opacity: selected ? 1 : AmLayout.actionRowAlpha,
      child: Semantics(
        button: true,
        selected: selected,
        label: semanticLabel,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            // 宽度交给外层 Expanded（四颗等分），不再是写死的 56dp：
            // 360dp 屏上每颗约 77dp，设备名才有地方居中显示而不被截成
            // 「Xiaomi B...」，四颗仍严格等距居中。
            width: double.infinity,
            height: AmLayout.actionHit,
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Apple Music 选中态：36×32dp 的高对比圆角胶囊 + 满不透明度
                // 图标。字形语义不变（歌词仍是实心），颜色反相保证在亮胶囊上
                // 读得清。外接设备键没有胶囊（理由见上）。
                final Widget? pill = selected && !externalDevice
                    ? Positioned(
                        key: ValueKey<String>(
                          'am-bottom-pill-${semanticLabel ?? "已选中"}',
                        ),
                        left: (constraints.maxWidth - 36) / 2,
                        top: (AmLayout.actionHit - 32) / 2,
                        width: 36,
                        height: 32,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: pillColor,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      )
                    : null;
                return Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    ?pill,
                    if (externalDevice)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        // 图标 + 2dp + 设备名整组居中：图标不再顶破方框上沿，
                        // 名字也不再撞下沿（旧的 5 / 1 上下定位正是那两处遮挡）。
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            iconWidget,
                            const SizedBox(height: 2),
                            Text(
                              deviceName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: MeiloType.family,
                                fontSize: 10,
                                height: 1.15,
                                fontWeight: FontWeight.w500,
                                color: deviceColor ?? fg,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      iconWidget,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
