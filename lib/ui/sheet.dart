import 'ios/app_icons.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio_cache.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../downloads.dart';
import '../models.dart';
import '../player.dart';
import '../state.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'tap_pop.dart';
import 'toast.dart';

/// 兼容壳：底衬的唯一实现已经搬去 ios/sheet.dart（[IosSheetPlate]）。
///
/// 播放页的简介表与换源表还在按老名字构造它，这里只做转发、不再另写一份画法 —
/// 两份底衬一旦色值分叉，同一个播放页里就会并排出现两种墨底。
class SheetPlate extends IosSheetPlate {
  const SheetPlate({
    super.key,
    required super.dark,
    required super.child,
    super.radius,
    super.colors,
  });

  static List<Color> colorsFor(bool dark) => IosSheetPlate.colorsFor(dark);

  static Color textColor(bool dark) => IosSheetPlate.textColor(dark);

  static Color mutedTextColor(bool dark) => IosSheetPlate.mutedTextColor(dark);
}

/// 播放页三张底部表 —— 简介 / 选集 / 定时 —— 与换源表共用的高度基线。
///
/// 数值只在 ios/sheet.dart 里定义一次（屏高 72%、封顶 620）；这里留薄转发，
/// 老调用点不必改名，也不会再长出第二个「屏高百分之几」。
const double kPlayerSheetFraction = kIosSheetFraction;
const double kPlayerSheetMaxHeight = kIosSheetMaxHeight;

double playerSheetHeight(BuildContext context) => iosSheetHeight(context);

/// 抽屉自带一套深浅，不跟 App 主题走。
///
/// 行内发丝线、按压高亮、输入框光标都从 Theme 取色；不把子树按抽屉自己的深浅
/// 包起来，浅色主题下弹一张墨底表就会出现「白字压浅色分隔线」。
final ThemeData _sheetThemeDark = ThemeData(
  brightness: Brightness.dark,
  useMaterial3: true,
);
final ThemeData _sheetThemeLight = ThemeData(
  brightness: Brightness.light,
  useMaterial3: true,
);
ThemeData sheetTheme(bool dark) => dark ? _sheetThemeDark : _sheetThemeLight;

/// 抽屉自己的强调色。
///
/// 抽屉的深浅是**入参**（跟这张纸走），不是外层 App 主题。`iosAccent(context)`
/// 读的是 `Theme.of(context).brightness` —— 在抽屉根节点的 context 上那还是
/// App 主题，于是浅色主题下拉一张墨底抽屉会拿到浅色档的暗红（落在深底上几乎
/// 看不见），深色主题拉一张亮纸又会拿到亮档的浅红。所有抽屉统一走这一处，
/// 按自己的 `dark` 解析。
Color sheetAccent(BuildContext context, bool dark) =>
    SkinScope.maybeOf(context)?.accentFor(dark) ??
    MeiloAccent.defaultSeed(dark);

/// 抓手同理：旧名字指向 ios/sheet.dart 里那一条（暗底白、亮底黑）。
typedef SheetGrip = IosSheetGrip;

/// 「这一集在盘上吗」。默认查 [AudioCache]；测试里换成一张表 ——
/// widget 测试跑在假时钟里，真实文件 IO 的 Future 永远等不到。
typedef CachedProbe = Future<bool> Function(String bookId, String rid);

/// 打开「选集列表」底部抽屉。
///
/// [dark] 由调用方按**弹出的那个页面**的底色定，不是按主题定：
/// 播放页无论明暗主题都是一片暗场，所以传 true。
Future<void> showEpisodeSheet({
  required BuildContext context,
  required AppState state,
  required ValueChanged<int> onPick,
  PlayerService? player,
  DownloadManager? downloads,
  CachedProbe? cachedProbe,
  bool dark = false,
}) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    isScrollControlled: true,
    useRootNavigator: false,
    builder: (ctx) => SizedBox(
      height: playerSheetHeight(ctx),
      child: SheetPlate(
        dark: dark,
        child: EpisodeSheetContent(
          state: state,
          onPick: onPick,
          player: player,
          downloads: downloads,
          cachedProbe: cachedProbe,
          dark: dark,
        ),
      ),
    ),
  );
}

class EpisodeSheetContent extends StatefulWidget {
  final AppState state;
  final ValueChanged<int> onPick;

  /// 传入后抽屉顶部出现「顺序 / 随机 / 单曲」三选一分段控件。
  final PlayerService? player;

  /// 传入后抽屉顶部出现「下载整本 / 已全部缓存」动作与进度。
  ///
  /// 不传就整块不渲染：抽屉还有别的入口（设置页里当纯选集用），那里没有
  /// 下载能力，画一个点不动的按钮只会骗人。
  final DownloadManager? downloads;

  /// 覆盖「这一集缓存好了吗」的判据（见 [CachedProbe]）。
  final CachedProbe? cachedProbe;

  /// 抽屉底色：暗场（播放页）为 true，文字转白、底衬转墨。
  final bool dark;

  const EpisodeSheetContent({
    super.key,
    required this.state,
    required this.onPick,
    this.player,
    this.downloads,
    this.cachedProbe,
    this.dark = false,
  });

  @override
  State<EpisodeSheetContent> createState() => EpisodeSheetContentState();
}

class EpisodeSheetContentState extends State<EpisodeSheetContent> {
  /// 强调色跟随皮肤（外观页选什么就是什么），且按**抽屉自己的深浅**解析 ——
  /// 见 [sheetAccent]。
  /// 早先这里写死一支暖玫红 #E05672，和设置页的系统红同屏出现就是两种红。
  Color get _accent => sheetAccent(context, widget.dark);
  static const double rowHeight = 70.0;
  static const double listVerticalPadding = 8.0;

  bool _isAsc = true;
  late final ScrollController _scrollController;

  /// 当前这本书「已经在盘上」的回目 rid。
  Set<String> _cached = const <String>{};

  /// [_cached] 是给哪本书扫的。换书那一帧旧集合不能拿来画，否则角标会挂在
  /// 错的书上。
  String _cachedBookId = '';

  bool _scanning = false;
  bool _rescanQueued = false;

  /// 上一次扫盘对应的（书, 已下集数），见 [_onChanged]。
  String _seenBookId = '';
  int _seenDone = -1;

  /// 抽屉里所有会改变渲染的源：播放状态 + 下载进度。
  late final Listenable _listen;

  /// 测试注入的逐集探针走这条路径，保持假时钟下原有行为不变。
  Future<Set<String>> _probeWith(
    CachedProbe probe,
    String bookId,
    List<Episode> episodes,
  ) async {
    final found = <String>{};
    for (final ep in episodes) {
      if (!mounted) break;
      if (await probe(bookId, ep.rid)) found.add(ep.rid);
    }
    return found;
  }

  /// 扫一遍这本书的回目在不在盘上。
  ///
  /// 只扫当前书（最多几百次 stat），不做全目录统计 —— 那是「我的缓存」页的活。
  /// 扫描期间再来的请求只记一个「待重扫」：下载每下一集都会 notify 一次，
  /// 不挡的话会扫出队列来。
  Future<void> _scanCached() async {
    if (!mounted) return;
    if (_scanning) {
      _rescanQueued = true;
      return;
    }
    _scanning = true;
    try {
      do {
        _rescanQueued = false;
        final bookId = widget.state.bookId;
        final episodes = widget.state.book(bookId)?.episodes ?? const [];
        final probe = widget.cachedProbe;
        final found = probe == null
            ? await AudioCache.readyRids(
                bookId,
                episodes.map((e) => e.rid),
              )
            : await _probeWith(probe, bookId, episodes);
        if (!mounted) return;
        if (_cachedBookId != bookId ||
            _cached.length != found.length ||
            !_cached.containsAll(found)) {
          setState(() {
            _cached = found;
            _cachedBookId = bookId;
          });
        }
      } while (_rescanQueued && mounted);
    } finally {
      _scanning = false;
    }
  }

  /// 状态每变一次（播放进度跳动也算）都会进到这里，所以只做「值变了没有」的
  /// 判断：只有换书、或者下载又多下一集时，才值得去盘上重扫一遍。
  void _onChanged() {
    if (!mounted) return;
    final bookId = widget.state.bookId;
    final done = widget.downloads?.taskOf(bookId)?.done ?? -1;
    if (bookId == _seenBookId && done == _seenDone) return;
    _seenBookId = bookId;
    _seenDone = done;
    unawaited(_scanCached());
  }

  /// 「已听 X 回」的口径：收听历史里这本书停在的回次（= 听到第几回）。
  ///
  /// 不能拿 [AppState.epSecondsOf] 去数 —— 曲目表自带时长时它对每一回都返回
  /// 正数（等于说整本书都听过）。历史里的 ep 是最后一次真正打开过的回次，
  /// 评书又是顺序听的，拿它当「听到哪」最不撒谎。
  int _heardCount(List<Episode> episodes) {
    final state = widget.state;
    var heard = state.epIndex;
    for (final entry in state.history) {
      if (entry.id == state.bookId) {
        heard = entry.ep;
        break;
      }
    }
    if (heard < 0) return 0;
    if (episodes.isNotEmpty && heard > episodes.length) return episodes.length;
    return heard;
  }

  /// 这本书已缓存的回数（只认当前书扫出来的那一份）。
  int _cachedCount(String bookId) =>
      _cachedBookId == bookId ? _cached.length : 0;

  bool _isCached(String bookId, String rid) =>
      _cachedBookId == bookId && _cached.contains(rid);

  static double calculateInitialScrollOffset({
    required AppState state,
    required bool isAsc,
    double rowHeight = 70.0,
    double listVerticalPadding = 8.0,
  }) {
    final audio = state.book(state.bookId);
    final rawEpisodes = audio?.episodes ?? const [];
    // 顺序 headings 与 raw 同序，倒序时第 i 个显示项对应 raw 的倒数第 i 个。
    final guess = state.epIndex - 1;
    final rawIndex = (guess >= 0 && guess < rawEpisodes.length &&
                rawEpisodes[guess].index == state.epIndex)
            ? guess
            : rawEpisodes.indexWhere((ep) => ep.index == state.epIndex);
    if (rawIndex < 0) return 0.0;
    final targetIndex = isAsc ? rawIndex : (rawEpisodes.length - 1 - rawIndex);
    if (targetIndex <= 0) return 0.0;
    // 居中/微偏上可见位置（露出前2回作为上下文）
    final offset =
        listVerticalPadding + (targetIndex * rowHeight) - (rowHeight * 2);
    return math.max(0.0, offset);
  }

  @override
  void initState() {
    super.initState();
    final initialOffset = calculateInitialScrollOffset(
      state: widget.state,
      isAsc: _isAsc,
    );
    _scrollController = ScrollController(initialScrollOffset: initialOffset);
    _listen = Listenable.merge(<Listenable?>[
      widget.state.structuralChanges,
      widget.downloads,
    ]);
    _listen.addListener(_onChanged);
    _seenBookId = widget.state.bookId;
    // 放到首帧之后：扫盘要 await IO，在 initState 里直接 setState 会撞上
    // 「build 期间标脏」的断言。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_scanCached());
    });
  }

  @override
  void dispose() {
    _listen.removeListener(_onChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrent({required bool isAsc}) {
    if (!_scrollController.hasClients) return;
    final targetOffset = calculateInitialScrollOffset(
      state: widget.state,
      isAsc: isAsc,
    );
    final maxScroll = _scrollController.position.maxScrollExtent;
    final clamped = targetOffset.clamp(0.0, maxScroll);
    // 跨几百回的跳转若逐帧动画，中间每行都会被构建/布局一次；直接跳过去。
    if (Motion.reduced(context) ||
        (clamped - _scrollController.offset).abs() > rowHeight * 40) {
      _scrollController.jumpTo(clamped);
      return;
    }
    _scrollController.animateTo(
      clamped,
      duration: Motion.slow,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    // 抽屉自带的深浅压到 Theme 上：发丝线、按压高亮、输入框光标都从 Theme
    // 取色，只传颜色只能改文字，线仍会跟着 App 主题走成浅色。
    return Theme(
      data: sheetTheme(widget.dark),
      child: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: _listen,
          builder: (context, _) {
            final isDark = widget.dark;
            final audio = widget.state.book(widget.state.bookId);
            final meta = widget.state.metaOf(widget.state.bookId);
            final rawEpisodes = audio?.episodes ?? const [];
            // 真实集数：优先 total，缺了/为 0 就用真正拿到的回目数，绝不回落到
            // 那个历史遗留的 320。
            final total = (audio?.total ?? 0) > 0
                ? audio!.total
                : rawEpisodes.length;
            final player = widget.player;
            final faved = widget.state.isFaved(widget.state.bookId);
            final cachedCount = _cachedCount(widget.state.bookId);
            final heardUpTo = _heardCount(rawEpisodes);

            return Column(
              children: [
                IosSheetGrip(dark: isDark),
                _header(
                  audio,
                  meta,
                  total,
                  heardUpTo,
                  cachedCount,
                  isDark,
                  faved,
                  tracking,
                ),
                _continueBar(total, isDark, tracking),
                _titleRow(total, isDark, tracking),
                if (player != null) _modeSegment(player, isDark, tracking),
                const SizedBox(height: 4),
                Expanded(
                  child: ListView.builder(
                    controller: _scrollController,
                    itemExtent: rowHeight,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: listVerticalPadding,
                    ),
                    itemCount: rawEpisodes.length,
                    itemBuilder: (context, index) => _episodeRow(
                      context,
                      _isAsc
                          ? rawEpisodes[index]
                          : rawEpisodes[rawEpisodes.length - 1 - index],
                      isDark,
                      heardUpTo,
                      tracking,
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

  /// 顶部书级身份：封面 + 书名 + 「播讲人 · 共 N 回」+「已听 X 回 · 已下 Y 回」
  /// + 收藏 / 关闭。
  ///
  /// 第三行是把「这本书听到哪了、下到哪了」摊在同一处：整本下载是一个可能跑
  /// 十几分钟的动作，用户需要一个不用点进去就能看见的进度锚点。
  Widget _header(
    BookAudio? audio,
    BookMeta meta,
    int total,
    int heardUpTo,
    int cachedCount,
    bool isDark,
    bool faved,
    double tracking,
  ) {
    final textColor = MeiloSkin.text(isDark);
    final sub = MeiloSkin.sub(isDark);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 8, 12),
      child: Row(
        children: [
          CoverArt(
            url: audio?.cover ?? '',
            size: 54,
            radius: MeiloSkin.radiusCard,
          ),
          const SizedBox(width: MeiloSkin.gapTight),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  meta.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.title3(tracking).copyWith(color: textColor),
                ),
                const SizedBox(height: 2),
                Text(
                  '${audio?.artist ?? meta.artist} · 共 $total 回',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.footnote(tracking).copyWith(color: sub),
                ),
                const SizedBox(height: 2),
                Text(
                  '已听 $heardUpTo 回 · 已下 $cachedCount 回',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.footnote(tracking).copyWith(color: sub),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          _glyphAction(
            icon: faved ? AppIcons.heartFilled : AppIcons.heartOutline,
            color: faved ? _accent : sub,
            semanticLabel: faved ? '取消收藏' : '收藏',
            onTap: () {
              HapticFeedback.selectionClick();
              widget.state.toggleFavOf(widget.state.bookId);
            },
          ),
          TapPop(
            pressedScale: 0.92,
            onTap: () {
              HapticFeedback.selectionClick();
              Navigator.of(context).maybePop();
            },
            child: Semantics(
              button: true,
              label: '关闭选集',
              child: SizedBox(
                width: MeiloSkin.iconButton,
                height: MeiloSkin.iconButton,
                child: Center(
                  child: Icon(AppIcons.close, size: 20, color: sub),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 「继续听」摘要（左）+ 整本下载（右）。
  ///
  /// 摘要只说一件事：接下来该听哪几回；点它把列表滚回当前回。刻意不新建第二个
  /// 列表页 ——「我现在听到哪」和「选哪一回」本来是一件事，拆成两页只会让人
  /// 来回跳，还会多出一份要同步的滚动位置。
  Widget _continueBar(int total, bool isDark, double tracking) {
    final textColor = MeiloSkin.text(isDark);
    final mutedTextColor = MeiloSkin.sub(isDark);
    final state = widget.state;
    final bookId = state.bookId;
    final next = state.epIndex + 1;
    final String summary;
    if (total <= 1) {
      summary = '只有这一回';
    } else if (next > total) {
      summary = '已到最后一回';
    } else if (state.epIndex <= 1) {
      summary = '从第 1 回开始';
    } else if (total - next >= 2) {
      summary = '接下来 · 第 $next–${next + 2} 回';
    } else {
      summary = '从第 ${state.epIndex} 回继续';
    }

    final downloads = widget.downloads;
    final task = downloads?.taskOf(bookId);
    final allCached = total > 0 && _cachedCount(bookId) >= total;

    // 标签只回答「点下去会发生什么」，不搬下载器的内部状态机上来。
    final String label;
    final IconData icon;
    var color = mutedTextColor;
    if (task != null && task.running) {
      label = task.statusText;
      icon = AppIcons.downloading;
      color = _accent;
    } else if (task != null && task.aborted) {
      label = '重试下载';
      icon = AppIcons.refresh;
    } else if (task != null && task.canceled) {
      label = '继续下载';
      icon = AppIcons.play;
    } else if (allCached) {
      label = '已全部缓存';
      icon = AppIcons.check;
    } else {
      label = '下载整本';
      icon = AppIcons.restore;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: '回到当前回',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _scrollToCurrent(isAsc: _isAsc);
                    },
                    child: Row(
                      children: [
                        Icon(AppIcons.play, size: 14, color: _accent),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeiloType.footnote(tracking).copyWith(
                              fontWeight: FontWeight.w600,
                              color: textColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (downloads != null) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  // 长状态（12/320 · 46 MB）在小屏上会顶到摘要，给个上限让它自己
                  // 省略，而不是把整行撑成溢出条纹。
                  constraints: const BoxConstraints(maxWidth: 168),
                  child: Semantics(
                    button: !allCached,
                    label: label,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: allCached
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              unawaited(downloads.start(bookId));
                            },
                      child: Container(
                        height: 30,
                        padding: const EdgeInsets.symmetric(
                          horizontal: MeiloSkin.gapTight,
                        ),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: MeiloSkin.segmentTrack(isDark),
                          borderRadius: BorderRadius.circular(
                            MeiloSkin.radiusPill,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 13, color: color),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeiloType.caption1(tracking).copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: color,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (task != null && task.running)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
              child: LinearProgressIndicator(
                value: task.progress,
                minHeight: 2,
                backgroundColor: MeiloSkin.segmentTrack(isDark),
                valueColor: AlwaysStoppedAnimation<Color>(_accent),
              ),
            ),
          ),
      ],
    );
  }

  /// 头部动作键：44dp 命中区 + 裸字形。
  ///
  /// 原来是 38dp 带底圈的圆钮，一屏里连着三个圈（收藏 / 关闭 / 正倒序）比内容
  /// 还抢眼；层级交给字形本身，命中区靠盒子撑满 44，手指一样点得准。
  Widget _glyphAction({
    required IconData icon,
    required Color color,
    required String semanticLabel,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: MeiloSkin.iconButton,
          height: MeiloSkin.iconButton,
          child: Center(child: Icon(icon, size: 20, color: color)),
        ),
      ),
    );
  }

  /// 「选集 · 400」标题行，右侧只留正倒序切换。
  ///
  /// 这里原本还有个带 ▶ 的「继续播放」药丸，删掉了：续播的唯一入口是底部
  /// 常驻播放条，抽屉顶上再挂一个同名动作，等于同一个操作在两处竞争。
  Widget _titleRow(int total, bool isDark, double tracking) {
    final textColor = MeiloSkin.text(isDark);
    final mutedTextColor = MeiloSkin.sub(isDark);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 12, 10),
      child: Row(
        children: [
          Text(
            '选集 · $total',
            style: MeiloType.headline(tracking).copyWith(color: textColor),
          ),
          const Spacer(),
          Semantics(
            button: true,
            label: _isAsc ? '切换为倒序' : '切换为正序',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                final newAsc = !_isAsc;
                setState(() => _isAsc = newAsc);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _scrollToCurrent(isAsc: newAsc);
                });
                showToast(newAsc ? '已切换为正序排列' : '已切换为倒序排列');
              },
              child: SizedBox(
                width: MeiloSkin.iconButton,
                height: MeiloSkin.iconButton,
                child: Center(
                  child: Icon(
                    AppIcons.swapVert,
                    size: 20,
                    color: mutedTextColor,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 播放模式三选一：点评书是连续长内容，模式比「分享/清空」更值得摆在明面上。
  Widget _modeSegment(PlayerService player, bool isDark, double tracking) {
    final textColor = MeiloSkin.text(isDark);
    final mutedTextColor = MeiloSkin.sub(isDark);
    const modes = <(String, String, IconData)>[
      ('all', '顺序', AppIcons.playOrder),
      ('shuffle', '随机', AppIcons.shuffle),
      ('one', '单曲', AppIcons.repeatOne),
    ];
    return Container(
      height: 36,
      margin: const EdgeInsets.fromLTRB(18, 0, 18, 10),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: MeiloSkin.segmentTrack(isDark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
      ),
      child: Row(
        children: [
          for (final mode in modes)
            Expanded(
              child: Semantics(
                button: true,
                selected: player.mode == mode.$1,
                label: '播放模式${mode.$2}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => player.setMode(mode.$1));
                    showToast('播放模式：${player.modeLabel}');
                  },
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.fast),
                    curve: Motion.springSettle,
                    decoration: BoxDecoration(
                      // 选中块得比 12% 白的轨道明显亮一档，用 elevated 只差
                      // 2/255 —— 实机上三个模式看着一模一样。
                      color: player.mode == mode.$1
                          ? MeiloSkin.segmentThumb(isDark)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        MeiloSkin.radiusRowCover,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          mode.$3,
                          size: 14,
                          color: player.mode == mode.$1
                              ? textColor
                              : mutedTextColor,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          mode.$2,
                          style: MeiloType.footnote(tracking).copyWith(
                            fontWeight: player.mode == mode.$1
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: player.mode == mode.$1
                                ? textColor
                                : mutedTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 单回行：与首页榜单同一种平面排版 —— 左侧回次方块（当前回反白并显示
  /// 播放/暂停）、主标题、次级「第 N 回 · 时长」、右侧正在播放的均衡器。
  /// 不再有整行浅色圆角底与描边（那是卡片）；当前回只靠方块反白 + 强调色
  /// 标题表达，行与行之间只留一条缩进到文字左缘的发丝线。
  Widget _episodeRow(
    BuildContext context,
    Episode ep,
    bool isDark,
    int heardUpTo,
    double tracking,
  ) {
    final textColor = MeiloSkin.text(isDark);
    final sub = MeiloSkin.sub(isDark);
    final isCurrent = widget.state.epIndex == ep.index;
    final cached = _isCached(widget.state.bookId, ep.rid);
    // 「听过」= 排在当前回前面的回目。评书是顺序听的，历史里停在的回次就是
    // 分界线；当前回本身不算听过（它正在听），后面的更不算。
    final heard = !isCurrent && ep.index < heardUpTo;
    final numStr = (ep.shownIndex < 10
        ? '0${ep.shownIndex}'
        : '${ep.shownIndex}');
    // 时长：实测过的显示真值，没测过的显示统一估算值并标「约」——
    // 全库 2775 集的原生时长都是 0，给每集贴同一个「26:51」等于撒谎。
    final knownSecs = widget.state.epSecondsOf(ep);
    final durStr = knownSecs > 0
        ? fmtDur(Duration(seconds: knownSecs))
        : '约 ${kEpisodeEstimateSeconds ~/ 60} 分';
    // 当前回方块是反白的：暗底用白块 + 黑字，亮底反过来，靠 text(!isDark) 取。
    final onChipColor = MeiloSkin.text(!isDark);

    return FlatListRow(
      leading: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          // 当前回用反白块；其余回的序号方片跟抽屉的卡面同色 —— 直接取
          // `elevated` 在玻璃态抽屉里比它身下的卡片亮一档，40dp 的小方片会
          // 浮起来像一颗按钮。
          color: isCurrent
              ? textColor
              : IosSheetPlate.cardColor(context, isDark),
          borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
        ),
        child: isCurrent
            ? Icon(
                widget.state.playing ? AppIcons.pause : AppIcons.play,
                size: 20,
                color: onChipColor,
              )
            : Text(
                numStr,
                style: MeiloType.subheadline(tracking).copyWith(
                  fontWeight: FontWeight.w700,
                  color: sub,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
      ),
      leadingWidth: 40,
      title: ep.displayTitle,
      subtitle: ep.rid.startsWith('bili:')
          ? 'P${ep.shownIndex} · $durStr'
          : '第 ${ep.shownIndex} 回 · $durStr',
      // MeiloType 的字号是可空 double（TextStyle 的字段），FlatListRow 要非空；
      // 掉到 MeiloSkin.body 是同一档 15，等于没有兜底分支。
      titleSize: MeiloType.subheadline(tracking).fontSize ?? MeiloSkin.body,
      titleWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
      titleColor: isCurrent ? _accent : textColor,
      subtitleColor: sub,
      // itemExtent 是 70：行高 69 + 1dp 发丝线正好把线压在格底，
      // 行内 58 的净高让 40 的回次方块上下留白一致（Apple 的行节奏）。
      height: 69,
      verticalPadding: 6,
      // 外层 ListView 已经给了 16 的左右内边距，行自己不再缩进。
      horizontalPadding: 0,
      dividerStartIndent: 52,
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onPick(ep.index);
        Navigator.of(context).maybePop();
      },
      trailing: _rowTrailing(isCurrent, cached, heard, isDark, tracking),
    );
  }

  /// 行尾：当前回给均衡器，已缓存的回给「已下」角标，听过的回给「已听」——
  /// 缓存与收听是两件事，可以同时成立，所以两个角标并排而不是二选一。
  ///
  /// 角标用次级色小字而不是图标或色块：它是副信息，不该和当前回的强调色抢
  /// 注意力，也就不用再引一种新颜色。
  Widget? _rowTrailing(
    bool isCurrent,
    bool cached,
    bool heard,
    bool isDark,
    double tracking,
  ) {
    final mutedTextColor = MeiloSkin.sub(isDark);
    Widget? badge;
    if (cached) {
      badge = Text(
        '已下',
        style: MeiloType.caption1(tracking)
            .copyWith(fontWeight: FontWeight.w600, color: mutedTextColor),
      );
    }
    // 两个角标同时出现时只留「已下」：能下载说明这一回还能重新听，而音频是否
    // 听过已经由行标题的排位（在当前回之前）说明了，堆两个小字反而更吵。
    if (heard && !cached && !isCurrent) {
      badge = Text(
        '已听',
        style: MeiloType.caption1(tracking)
            .copyWith(fontWeight: FontWeight.w500, color: mutedTextColor),
      );
    }
    if (isCurrent) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (badge != null) ...[badge, const SizedBox(width: 8)],
          EqualizerBars(width: 16, height: 14, active: widget.state.playing),
        ],
      );
    }
    return badge;
  }
}
