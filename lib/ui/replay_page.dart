library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../listening_stats.dart';
import '../music_search_rows.dart';
import '../remote_catalog.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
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
  });

  final AppState state;
  final VoidCallback onClose;
  final Future<void> Function(String bookId)? onOpenBook;
  final void Function(MusicSearchRow row)? onOpenArtist;
  final ListeningStatsStore? store;
  final DateTime? now;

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
    _load();
  }

  Future<void> _load() async {
    try {
      final events = await _store.load();
      if (!mounted) return;
      // 老版本可能已经往账本里写过有声书 / B 站事件：展示前再按音乐单曲过滤，
      // 保证「音乐回忆」页面不会被历史脏数据污染。
      final musicEvents = events.where((e) => isReplayMusicItem(bookId: e.bookId)).toList(growable: false);
      setState(() {
        _events = musicEvents;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  @override
  void dispose() {
    _collapse.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ReplaySummary get _summary => ListeningStatsStore.summarize(
    _events,
    period: _period,
    now: widget.now,
    fallbackHistory: widget.state.history,
  );

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final summary = _summary;

    return Scaffold(
      backgroundColor: MeiloSkin.page(dark),
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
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
                leading: IconButton(
                  onPressed: widget.onClose,
                  tooltip: '返回',
                  icon: Icon(AppIcons.backIos, size: 18),
                  color: MeiloSkin.text(dark),
                ),
                actions: [
                  IconButton(
                    key: const ValueKey<String>('replay-share-btn'),
                    // 账本还在读、或这一期一次都没播时没有可分享的内容：
                    // 按钮置灰（onPressed: null），别让它复制出一段空的「0 次」。
                    onPressed: _loaded && !summary.isEmpty
                        ? () => _copyReport(summary)
                        : null,
                    tooltip: '分享',
                    icon: Icon(AppIcons.share, size: 20),
                    color: MeiloSkin.text(dark),
                    disabledColor: MeiloSkin.faint(dark),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: IosLargeTitle(
                '音乐回忆',
                trailing: Text(
                  summary.period.label,
                  style: MeiloType.footnote(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
                child: Row(
                  children: [
                    Expanded(
                      child: _PeriodButton(
                        key: const ValueKey<String>('replay-period-month'),
                        label: ReplayPeriod.month.label,
                        selected: _period == ReplayPeriod.month,
                        dark: dark,
                        onTap: () {
                          if (_period == ReplayPeriod.month) return;
                          HapticFeedback.selectionClick();
                          setState(() => _period = ReplayPeriod.month);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _PeriodButton(
                        key: const ValueKey<String>('replay-period-all'),
                        label: ReplayPeriod.allTime.label,
                        selected: _period == ReplayPeriod.allTime,
                        dark: dark,
                        onTap: () {
                          if (_period == ReplayPeriod.allTime) return;
                          HapticFeedback.selectionClick();
                          setState(() => _period = ReplayPeriod.allTime);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!_loaded)
              const SliverToBoxAdapter(child: SizedBox(height: 24))
            else if (summary.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: IosEmpty(
                    icon: AppIcons.sparkle,
                    title: '还没有听歌统计',
                    message: '听几首歌，这里就会生成你的音乐回忆',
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
                    child: _HeroCard(summary: summary, dark: dark, accent: accent),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    28,
                    IosKit.rowInset,
                    6,
                  ),
                  child: Text(
                    '最常听歌曲',
                    style: MeiloType.title3(tracking)
                        .copyWith(color: MeiloSkin.text(dark)),
                  ),
                ),
              ),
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
                SliverList.builder(
                  itemCount: summary.topTracks.length,
                  itemBuilder: (context, i) => _RankRow(
                    key: ValueKey<String>('replay-track-${summary.topTracks[i].bookId}'),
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
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    28,
                    IosKit.rowInset,
                    6,
                  ),
                  child: Text(
                    '最常听艺人',
                    style: MeiloType.title3(tracking)
                        .copyWith(color: MeiloSkin.text(dark)),
                  ),
                ),
              ),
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
                SliverList.builder(
                  itemCount: summary.topArtists.length,
                  itemBuilder: (context, i) => _RankRow(
                    key: ValueKey<String>('replay-artist-${summary.topArtists[i].artist}'),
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
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    IosKit.rowInset,
                    24,
                    IosKit.rowInset,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey<String>('replay-copy-btn'),
                      onPressed: () => _copyReport(summary),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: MeiloAccent.content(accent),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        '复制音乐回忆战报',
                        style: MeiloType.body(tracking)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _statDetail(int playCount, int seconds) {
    final minutes = (seconds / 60).round();
    return '$playCount 次 · $minutes 分钟';
  }

  Future<void> _copyReport(ReplaySummary summary) async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: summary.toShareText()));
    if (!mounted) return;
    showToast('音乐回忆已复制');
  }
}

class _PeriodButton extends StatelessWidget {
  const _PeriodButton({
    super.key,
    required this.label,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? (dark ? const Color(0xFF2C2C2E) : Colors.white)
              : MeiloSkin.segmentTrack(dark),
          borderRadius: BorderRadius.circular(16),
          boxShadow: selected
              ? <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ]
              : const <BoxShadow>[],
        ),
        child: Text(
          label,
          style: MeiloType.caption1(tracking).copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? MeiloSkin.text(dark) : MeiloSkin.sub(dark),
          ),
        ),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.summary,
    required this.dark,
    required this.accent,
  });

  final ReplaySummary summary;
  final bool dark;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    // 渐变在浅色下也是深紫粉：文字一律白色，不能在暗底上画黑字。
    final textColor = Colors.white;
    final subColor = const Color(0xB2FFFFFF);
    // 暗色下默认强调色是纯白 —— 直接铺在卡顶就是白字白底。必须给第一个
    // stop 一个**保证低亮度**的深色：亮色强调色回落到 Apple Music 的
    // 深绯红-梅色，自定义彩色则与深炭灰按 0.65 混合。这样任何主题下白字
    // 都有 >= 7:1 的对比度。
    final Color darkTop = accent.computeLuminance() > 0.45
        ? const Color(0xFF7A1C32) // rich Apple Music crimson-plum
        : Color.lerp(const Color(0xFF1C1C1E), accent, 0.65)!;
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
              ? <Color>[
                  darkTop,
                  const Color(0xFF2C2C2E),
                  const Color(0xFF0B0B0C),
                ]
              : <Color>[
                  const Color(0xFF5B5BFF),
                  const Color(0xFF8E5BFF),
                  const Color(0xFFFF6B9A),
                ],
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
    return ListTile(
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
            child: CoverArt(
              url: cover,
              size: 48,
              radius: roundCover ? 24 : 6,
            ),
          ),
        ],
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: MeiloType.headline(tracking)
            .copyWith(color: MeiloSkin.text(dark)),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: MeiloType.footnote(tracking)
            .copyWith(color: MeiloSkin.sub(dark)),
      ),
      trailing: Text(
        detail,
        style: MeiloType.withTabular(
          MeiloType.caption1(tracking)
              .copyWith(color: MeiloSkin.sub(dark)),
        ),
      ),
    );
  }
}
