library;

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show ClipboardData, HapticFeedback;

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/share_bridge.dart' show ShareBridge;
import '../listening_stats.dart';
import '../music_search_rows.dart';
import '../player.dart';
import '../remote_catalog.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'replay_share_sheet.dart' show showReplayShareSheet;
import 'surface.dart';
import 'toast.dart';

/// 从本地书 id（首字母即来源前缀）推断艺人主页的搜索源。
/// 推不出来时返回 null，调用方不跳转，只弹一句提示。
MusicSearchSource? replayArtistSource(String bookId) {
  final sourceId = RemoteBook.sourceOfLocalId(bookId);
  if (sourceId == null) return null;
  return switch (sourceId) {
    RemoteBook.netease => MusicSearchSource.netease,
    RemoteBook.qq => MusicSearchSource.qq,
    RemoteBook.kugou => MusicSearchSource.kugou,
    RemoteBook.kuwoMusic => MusicSearchSource.kuwo,
    RemoteBook.migu => MusicSearchSource.migu,
    _ => null,
  };
}

/// Apple Music Replay —— 个人音乐回忆。
///
/// 这一页只做两件事：把本机真实听歌账本聚成一张战报，以及给每首歌/每位歌手
/// 一个回到内容页的出口。数据层是纯函数，页面本身不写盘。
class ReplayPage extends StatefulWidget {
  const ReplayPage({
    super.key,
    required this.state,
    required this.onClose,
    this.onOpenBook,
    this.onOpenArtist,
    this.store,
    this.now,
    this.player,
  });

  final AppState state;
  final VoidCallback onClose;
  final Future<void> Function(String bookId)? onOpenBook;
  final void Function(MusicSearchRow row)? onOpenArtist;
  final ListeningStatsStore? store;
  final DateTime? now;

  /// 播放器：进页面时先把「正在听的这一首」还没落盘的时长写进账本。
  ///
  /// 可选是因为这一层的构造方（音乐库页）手里只有 [AppState]；没传就退回
  /// [PlayerService.active]（App 里只有一个播放器）。
  final PlayerService? player;

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _collapse = ValueNotifier<double>(0);
  late final ListeningStatsStore _store;

  List<ListeningEvent> _events = const <ListeningEvent>[];
  ReplayPeriod _period = ReplayPeriod.month;
  bool _loaded = false;
  String? _error;

  /// 上一次「按状态变化」重读账本的时刻：状态通知跟着播放进度每几百毫秒抖
  /// 一次，不压频率就会一直重读盘。
  DateTime? _lastStateReloadAt;

  /// 正在读账本：并发请求只记一个标记，收尾后再补一次，绝不叠加 setState。
  bool _reloading = false;
  bool _reloadQueued = false;

  PlayerService? get _player => widget.player ?? PlayerService.active;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final p = (_scroll.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
      if ((_collapse.value - p).abs() <= 0.004) return;
      _collapse.value = p;
    });
    _store = widget.store ?? ListeningStatsStore.shared;
    // 账本一变（新记录落盘 / 清空）就重画：这一页是长驻的一层，自己不会知道
    // 刚刚又听完了一首。
    ListeningStatsStore.revision.addListener(_onStatsChanged);
    widget.state.structuralChanges.addListener(_onStateChanged);
    unawaited(_reload());
  }

  void _onStatsChanged() => unawaited(_reload());

  /// 状态变化（切歌 / 收藏 / 历史写入）时重读一次。
  ///
  /// `structuralChanges` 是所有 notify 的镜像，播放进度也在里面 —— 压到 2 秒
  /// 一次，既能让「刚播完一首」立刻反映出来，又不会每帧读一遍盘。
  void _onStateChanged() {
    final now = DateTime.now();
    final last = _lastStateReloadAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      return;
    }
    _lastStateReloadAt = now;
    unawaited(_reload());
  }

  Future<void> _reload() async {
    if (_reloading) {
      _reloadQueued = true;
      return;
    }
    _reloading = true;
    try {
      await _load();
    } finally {
      _reloading = false;
      if (_reloadQueued && mounted) {
        _reloadQueued = false;
        unawaited(_reload());
      }
    }
  }

  Future<void> _load() async {
    // 先把「正在听的这一首」还没落盘的时长写进账本，再读全量。
    // 少了这一步，用户刚听完一首就点进回忆页，看到的是上一次的旧数字 ——
    // 而那一首往往正是他想看的。
    try {
      await _player?.flushListeningStats();
    } catch (_) {}
    try {
      final events = await _store.load();
      if (!mounted) return;
      // 老版本可能已经往账本里写过有声书 / B 站事件：展示前再按音乐单曲过滤，
      // 保证「音乐回忆」页面不会被历史脏数据污染。
      final musicEvents = events
          .where((e) => isReplayMusicItem(bookId: e.bookId))
          .toList(growable: false);
      setState(() {
        _events = musicEvents;
        _loaded = true;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        if (_events.isEmpty) {
          _error = '读取听歌记录失败，请稍后重试';
        }
      });
    }
  }

  @override
  void dispose() {
    ListeningStatsStore.revision.removeListener(_onStatsChanged);
    widget.state.structuralChanges.removeListener(_onStateChanged);
    _collapse.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ReplaySummary get _summary {
    // 正在听的这一首也算进战报：账本里可能还没有它（累计够时长但还没落盘）。
    final live = _player?.activeListeningEvent;
    final events = live == null ? _events : <ListeningEvent>[..._events, live];
    return ListeningStatsStore.summarize(
      events,
      period: _period,
      now: widget.now,
      fallbackHistory: widget.state.history,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final summary = _summary;

    return DecoratedBox(
      // 画布与整站同源（纯色 / 渐变 / 封面取色三种皮肤模式走同一张描述），
      // Scaffold 自己透明 —— 不然折叠时会在页底露出一条硬编码的平底色。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // 顶栏吃状态栏，内容延伸到状态栏下方做自然模糊。
        body: CustomScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: IosTopBarDelegate(
                progress: _collapse,
                title: '音乐回忆',
                dark: dark,
                includeStatusBar: true,
                statusBarInset: MediaQuery.paddingOf(context).top,
                // 顶栏底衬取画布最上沿的颜色：渐变皮肤下不会差一档。
                backgroundColor: MeiloSkin.pageTop(dark),
                leading: IosBackButton(label: '资料库', onPressed: widget.onClose),
                actions: [
                  IosGlassPillButton(
                    key: const ValueKey<String>('replay-share-btn'),
                    semanticLabel: '分享',
                    dark: dark,
                    width: 38,
                    height: 38,
                    // 账本还在读、或这一期一次都没播时没有可分享的内容：
                    // 按钮置灰（onTap: null），别让它复制出一段空的「0 次」。
                    onTap: _loaded && _error == null && !summary.isEmpty
                        ? _openShareSheet
                        : null,
                    child: Icon(
                      AppIcons.share,
                      size: 19,
                      color: _loaded && _error == null && !summary.isEmpty
                          ? accent
                          : MeiloSkin.faint(dark),
                    ),
                  ),
                ],
              ),
            ),
            // iOS 原生下拉刷新：账本 / 历史在别处变过时，下拉即可重读。
            // 必须放在固定顶栏**之后**：放到前面时刷新指示器会被顶栏盖住，
            // 下拉看不到任何回弹。回调走 `_reload`（带串行化），不再直接
            // `_load`，避免和状态通知的并发读叠在一起。
            CupertinoSliverRefreshControl(onRefresh: _reload),
            SliverToBoxAdapter(
              // 随折叠淡出的大标题：顶栏的居中标题接手时不会两个「音乐回忆」
              // 叠在一起（旧实现用静态大标题，交接段有明显重影）。
              child: IosFadingLargeTitle(
                '音乐回忆',
                collapse: _collapse,
                trailing: Text(
                  summary.period.label,
                  style: MeiloType.footnote(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: IosKit.rowInset,
                ),
                child: SurfaceSegmented(
                  key: const ValueKey<String>('replay-period-segmented'),
                  labels: <String>[
                    ReplayPeriod.month.label,
                    ReplayPeriod.allTime.label,
                  ],
                  selectedIndex: _period.index,
                  dark: dark,
                  onSelected: (i) {
                    final next = ReplayPeriod.values[i];
                    if (next == _period) return;
                    HapticFeedback.selectionClick();
                    setState(() => _period = next);
                  },
                  selectedTextStyle: MeiloType.caption1(tracking).copyWith(
                    fontWeight: FontWeight.w600,
                    color: MeiloSkin.text(dark),
                  ),
                  unselectedTextStyle: MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
              ),
            ),
            if (!_loaded)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  key: const ValueKey<String>('replay-loading'),
                  child: CupertinoActivityIndicator(
                    radius: 12,
                    color: MeiloSkin.sub(dark),
                  ),
                ),
              )
            else if (_error != null && _events.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  key: const ValueKey<String>('replay-load-error'),
                  child: IosEmpty(
                    icon: AppIcons.cloudOff,
                    title: '读取听歌记录失败',
                    message: _error!,
                    action: FilledButton(
                      key: const ValueKey<String>('replay-load-retry'),
                      onPressed: () {
                        setState(() {
                          _loaded = false;
                          _error = null;
                        });
                        unawaited(_reload());
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: MeiloAccent.content(accent),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            MeiloSkin.radiusPill,
                          ),
                        ),
                      ),
                      child: const Text('重试'),
                    ),
                  ),
                ),
              )
            else if (summary.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: IosEmpty(
                    icon: AppIcons.sparkle,
                    title: '暂无听歌统计',
                    message: '播放几首歌曲后，这里将为你生成音乐回忆',
                  ),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    20,
                    IosKit.rowInset,
                    0,
                  ),
                  child: RepaintBoundary(
                    key: const ValueKey<String>('replay-hero-card'),
                    child: _HeroCard(
                      summary: summary,
                      dark: dark,
                      accent: accent,
                    ),
                  ),
                ),
              ),
              _sectionTitle(context, dark, '最常听歌曲'),
              if (summary.topTracks.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: IosKit.rowInset,
                    ),
                    child: Text(
                      '还没有足够的歌曲数据',
                      style: MeiloType.footnote(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ),
                )
              else
                SliverList.separated(
                  itemCount: summary.topTracks.length,
                  itemBuilder: (context, i) => _RankRow(
                    key: ValueKey<String>(
                      'replay-track-${summary.topTracks[i].bookId}',
                    ),
                    rank: i + 1,
                    title: summary.topTracks[i].title,
                    subtitle: summary.topTracks[i].artist,
                    cover: summary.topTracks[i].cover,
                    detail: _statDetail(
                      summary.topTracks[i].playCount,
                      summary.topTracks[i].totalSeconds,
                    ),
                    dark: dark,
                    accent: accent,
                    onTap: widget.onOpenBook == null
                        ? null
                        : () => unawaited(
                            widget.onOpenBook!(summary.topTracks[i].bookId),
                          ),
                  ),
                  separatorBuilder: (_, _) => _hairline(dark),
                ),
              _sectionTitle(context, dark, '最常听艺人'),
              if (summary.topArtists.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: IosKit.rowInset,
                    ),
                    child: Text(
                      '还没有足够的艺人数据',
                      style: MeiloType.footnote(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ),
                )
              else
                SliverList.separated(
                  itemCount: summary.topArtists.length,
                  itemBuilder: (context, i) => _RankRow(
                    key: ValueKey<String>(
                      'replay-artist-${summary.topArtists[i].artist}',
                    ),
                    rank: i + 1,
                    title: summary.topArtists[i].artist,
                    subtitle: '',
                    detail: _statDetail(
                      summary.topArtists[i].playCount,
                      summary.topArtists[i].totalSeconds,
                    ),
                    cover: summary.topArtists[i].cover,
                    roundCover: true,
                    dark: dark,
                    accent: accent,
                    onTap: widget.onOpenArtist == null
                        ? null
                        : () {
                            final t = summary.topArtists[i];
                            final source = replayArtistSource(t.bookId);
                            if (source == null) {
                              showToast('暂无该艺人主页');
                              return;
                            }
                            widget.onOpenArtist!(
                              MusicSearchRow(
                                kind: MusicSearchKind.artist,
                                source: source,
                                id: 'replay:${t.artist}',
                                title: t.artist,
                                subtitle: '',
                                cover: t.cover,
                              ),
                            );
                          },
                  ),
                  separatorBuilder: (_, _) => _hairline(dark),
                ),
              SliverToBoxAdapter(
                child: ListenableBuilder(
                  // 常驻底栏（Dock + 迷你播放条）的高度是运行时实测的：
                  // 不订阅就会用首帧的旧留白，按钮永远有一截压在玻璃下面。
                  listenable: widget.state.structuralChanges,
                  builder: (context, _) {
                    final bottomPad =
                        calculateBottomInset(
                          context,
                          hasActiveTrack: widget.state.hasActiveTrack,
                          measured: widget.state.bottomClusterHeight,
                        ) +
                        24;
                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                        IosKit.rowInset,
                        24,
                        IosKit.rowInset,
                        bottomPad,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: Column(
                          children: [
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const ValueKey<String>(
                                  'replay-share-sheet-btn',
                                ),
                                onPressed: _openShareSheet,
                                style: FilledButton.styleFrom(
                                  backgroundColor: accent,
                                  foregroundColor: MeiloAccent.content(accent),
                                  minimumSize: const Size.fromHeight(50),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  shape: const StadiumBorder(),
                                ),
                                child: Text(
                                  '分享我的音乐回忆',
                                  style: MeiloType.body(tracking).copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const ValueKey<String>('replay-copy-btn'),
                                onPressed: () => _copyReport(summary),
                                style: FilledButton.styleFrom(
                                  backgroundColor: accent,
                                  foregroundColor: MeiloAccent.content(accent),
                                  // iOS 胶囊按钮：整全圆角 + 50dp 高，与本页其余
                                  // 「填色主按钮」保持同一套观感。
                                  minimumSize: const Size.fromHeight(50),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  shape: const StadiumBorder(),
                                ),
                                child: Text(
                                  '复制音乐回忆战报',
                                  style: MeiloType.body(tracking).copyWith(
                                    fontWeight: FontWeight.w600,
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
            ],
          ],
        ),
      ),
    );
  }

  /// 段标题（20/22 Bold，与首页板块标题同一套节奏）。
  Widget _sectionTitle(BuildContext context, bool dark, String title) {
    final tracking = iosTracking(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          28,
          IosKit.rowInset,
          6,
        ),
        child: Text(
          title,
          style: MeiloType.title3(tracking)
              .copyWith(color: MeiloSkin.text(dark)),
        ),
      ),
    );
  }

  /// 通栏列表的发丝分隔线：与行首文字左缘对齐（排名 20 + 间距 10 + 封面 48）。
  Widget _hairline(bool dark) => Padding(
    padding: const EdgeInsets.only(left: IosKit.rowInset + 78),
    child: SizedBox(
      height: IosKit.hairline,
      child: ColoredBox(color: MeiloSkin.hairline(dark)),
    ),
  );

  String _statDetail(int playCount, int seconds) {
    final minutes = (seconds / 60).round();
    return '$playCount 次 · $minutes 分钟';
  }

  /// 打开海报分享弹层：三种风格预览 + 图片/相册/文字/复制四种出口。
  Future<void> _openShareSheet() async {
    final summary = _summary;
    HapticFeedback.selectionClick();
    await showReplayShareSheet(
      context: context,
      summary: summary,
      periodLabel: summary.period.label,
      reportText: summary.toShareText(),
      dark: iosIsDark(context),
    );
  }

  /// 底部按钮的既有「一键复制战报」契约仍保留，分享弹层由顶栏入口承载。
  Future<void> _copyReport(ReplaySummary summary) async {
    HapticFeedback.selectionClick();
    // ignore: invalid_use_of_visible_for_testing_member
    await ShareBridge.clipboardWriter(
      ClipboardData(text: summary.toShareText()),
    );
    if (!mounted) return;
    showToast('音乐回忆已复制');
  }
}

/// 战报 Hero 卡：一段低亮度渐变 + 总时长 + 三枚指标。
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.summary,
    required this.dark,
    required this.accent,
  });

  final ReplaySummary summary;
  final bool dark;
  final Color accent;

  /// Apple Music Replay 的浅色签名渐变（紫 → 品红），不是页面面色，
  /// 因此不随皮肤切换 —— 它本身就是「回忆」的识别色。
  ///
  /// 三个 stop 都比上一版压深了一档：白字要满足 WCAG AA（>= 4.5:1），
  /// 原来的 `#5B5BFF / #8E5BFF / #FF6B9A` 在亮端只有 3:1 上下。
  static const List<Color> _lightStops = <Color>[
    Color(0xFF4B3FE0),
    Color(0xFF7638D8),
    Color(0xFFC8285D),
  ];

  /// 亮色强调色回落到 Apple Music 的深绯红-梅色：默认深色主题的强调色是纯白，
  /// 直接铺在卡顶就是白字白底。
  static const Color _crimsonPlum = Color(0xFF7A1C32);

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    // 渐变在浅色下也是深紫粉：文字一律白色，不能在暗底上画黑字。
    const textColor = Colors.white;
    // 副标题提亮到 85% 白：70% 白压在亮端 stop 上只有 3.3:1，达不到 AA。
    const subColor = Color(0xD9FFFFFF);
    // 暗色下第一个 stop 必须**保证低亮度**（白字要 >= 4.5:1 的对比度）：
    // 亮色强调色回落到深绯红-梅，自定义彩色则与卡面底色按 0.65 混合。
    final Color darkTop = accent.computeLuminance() > 0.45
        ? _crimsonPlum
        : Color.lerp(MeiloSkin.elevated(true), accent, 0.65)!;
    return Container(
      key: const ValueKey<String>('replay-hero-gradient'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(IosKit.cardRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? <Color>[darkTop, MeiloSkin.elevated(true), MeiloSkin.page(true)]
              : _lightStops,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '你的总聆听时长',
            style: MeiloType.subheadline(tracking).copyWith(color: subColor),
          ),
          const SizedBox(height: 8),
          Text(
            summary.formattedTotalTime,
            style: MeiloType.style(
              size: 42,
              lineHeight: 50,
              weight: FontWeight.w700,
              tracking: tracking,
              color: textColor,
              tabular: true,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              _Metric(
                label: '播放次数',
                value: '${summary.totalPlays}',
                color: textColor,
                subColor: subColor,
              ),
              _Metric(
                label: '曲目数',
                value: '${summary.uniqueTracks}',
                color: textColor,
                subColor: subColor,
              ),
              _Metric(
                label: '艺人数',
                value: '${summary.uniqueArtists}',
                color: textColor,
                subColor: subColor,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.color,
    required this.subColor,
  });

  final String label;
  final String value;
  final Color color;
  final Color subColor;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: MeiloType.withTabular(
              MeiloType.title2(tracking).copyWith(color: color),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: MeiloType.caption1(tracking).copyWith(color: subColor),
          ),
        ],
      ),
    );
  }
}

/// 榜单里的一行：名次 + 封面 + 标题/副标 + 右侧数据。
///
/// 用 [IosListRow] 而不是 Material [ListTile]：后者自带 40dp 的水波纹与
/// 4dp 的默认内距，和本页其余 iOS 行对不齐；分隔线由外层发丝线统一画。
class _RankRow extends StatelessWidget {
  const _RankRow({
    super.key,
    required this.rank,
    required this.title,
    required this.subtitle,
    this.cover = '',
    this.roundCover = false,
    required this.detail,
    required this.dark,
    required this.accent,
    this.onTap,
  });

  final int rank;
  final String title;
  final String subtitle;
  final String cover;
  final bool roundCover;
  final String detail;
  final bool dark;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return IosListRow(
      onTap: onTap,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 20,
            child: Text(
              '$rank',
              textAlign: TextAlign.center,
              style: MeiloType.withTabular(
                MeiloType.title3(tracking).copyWith(color: accent),
              ),
            ),
          ),
          const SizedBox(width: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(roundCover ? 24 : 6),
            child: CoverArt(url: cover, size: 48, radius: roundCover ? 24 : 6),
          ),
        ],
      ),
      title: title,
      titleMaxLines: 1,
      // 艺人行没有副标：传 null 而不是空串，行高才会走 52dp 那一档。
      subtitle: subtitle.isEmpty ? null : subtitle,
      subtitleMaxLines: 1,
      trailing: Text(
        detail,
        style: MeiloType.withTabular(
          MeiloType.caption1(tracking).copyWith(color: MeiloSkin.sub(dark)),
        ),
      ),
    );
  }
}
