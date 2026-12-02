import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart' show CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../local_music.dart';
import '../music_feed.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';

/// 从一份曲目列表产出随机播放顺序（Fisher–Yates，原列表不变）。
/// 传入固定种子的 [Random] 可让测试复现同一顺序。
@visibleForTesting
List<LocalTrack> shuffledLocalTracks(
  List<LocalTrack> tracks, {
  Random? random,
}) {
  final out = List<LocalTrack>.of(tracks);
  final rng = random ?? Random();
  for (var i = out.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final tmp = out[i];
    out[i] = out[j];
    out[j] = tmp;
  }
  return out;
}

/// 「本地音乐」二级页。
///
/// 视觉口径与 [MusicListPage] 一致：不透明页底、62dp 常驻顶栏、34dp 大标题、
/// 从文字左缘起画的发丝分隔线；没有玻璃、没有散色。扫描与导入由外部注入，
/// 这样单测可以完全不碰 Android 通道。
class LocalMusicPage extends StatefulWidget {
  const LocalMusicPage({
    super.key,
    required this.store,
    required this.state,
    required this.onClose,
    required this.onPlayTracks,
    this.onScan,
    this.onImport,
  });

  final LocalMusicStore store;
  final AppState state;
  final VoidCallback onClose;

  /// 把整份本地列表收编、排队列并起播。主壳负责接 PlayerService。
  final Future<void> Function(List<LocalTrack> tracks, int startIndex)?
  onPlayTracks;

  /// 扫描入口。给了就调它，否则走 store.scan()。
  final Future<void> Function()? onScan;

  /// 导入入口。传 null 时只显示扫描按钮；主壳注入 file_picker 实现。
  final Future<void> Function()? onImport;

  @override
  State<LocalMusicPage> createState() => _LocalMusicPageState();
}

class _LocalMusicPageState extends State<LocalMusicPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  final TextEditingController _query = TextEditingController();
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _query.addListener(() {
      if (!mounted) return;
      setState(() => _filter = _query.text.trim().toLowerCase());
    });
    unawaited(widget.store.load());
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _query.dispose();
    _scroll.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = (_scroll.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
    if ((p - _progress.value).abs() <= 0.004) return;
    _progress.value = p;
  }

  List<LocalTrack> get _visible {
    final all = widget.store.tracks;
    if (_filter.isEmpty) return all;
    return all
        .where(
          (t) =>
              t.title.toLowerCase().contains(_filter) ||
              t.artist.toLowerCase().contains(_filter) ||
              t.album.toLowerCase().contains(_filter),
        )
        .toList(growable: false);
  }

  Future<void> _scan() async {
    final scan = widget.onScan ?? widget.store.scan;
    await scan();
  }

  /// 下拉刷新：重读本机曲库（不主动触发整盘扫描，扫描仍走顶栏按钮）。
  Future<void> _refresh() => widget.store.load();

  Future<void> _play(LocalTrack track, List<LocalTrack> list) async {
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final play = widget.onPlayTracks;
    if (play == null) return;
    final at = list.indexWhere((t) => t.id == track.id);
    await play(list, at < 0 ? 0 : at);
  }

  Future<void> _shuffle(List<LocalTrack> list) async {
    if (list.isEmpty) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final play = widget.onPlayTracks;
    if (play == null) return;
    // 真的打乱列表再播，从 0 起播 —— 不再只换个随机起点播原顺序。
    final shuffled = shuffledLocalTracks(list);
    await play(shuffled, 0);
  }

  void _clearFilter() {
    HapticFeedback.selectionClick();
    _query.clear();
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    // 列表数据跟随 store，播放高亮跟随 state.structuralChanges —— 两者合并，
    // 保证切歌 / 暂停时行上的封面动画与高亮实时变化。
    final listenable = Listenable.merge(<Listenable>[
      widget.store,
      widget.state.structuralChanges,
    ]);
    return DecoratedBox(
      // 与主 Tab / 其他二级页同一块纸面（问题 #19）。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: AnimatedBuilder(
            animation: listenable,
            builder: (context, _) {
              final tracks = _visible;
              final hasAny = widget.store.tracks.isNotEmpty;
              final filterEmpty = hasAny && tracks.isEmpty;
              return CustomScrollView(
                controller: _scroll,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: <Widget>[
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: IosTopBarDelegate(
                      progress: _progress,
                      title: '本地音乐',
                      dark: dark,
                      leading: IconButton(
                        onPressed: widget.onClose,
                        tooltip: '返回',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: MeiloSkin.iconButton,
                          minHeight: MeiloSkin.iconButton,
                        ),
                        icon: const Icon(AppIcons.backIos, size: 18),
                        color: MeiloSkin.text(dark),
                      ),
                      actions: <Widget>[
                        IconButton(
                          key: const ValueKey<String>('local-music-scan-btn'),
                          onPressed: widget.store.scanning ? null : _scan,
                          tooltip: '扫描',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: MeiloSkin.iconButton,
                            minHeight: MeiloSkin.iconButton,
                          ),
                          icon: Icon(
                            widget.store.scanning
                                ? AppIcons.refresh
                                : AppIcons.search,
                            size: 20,
                          ),
                          color: MeiloSkin.text(dark),
                        ),
                        if (widget.onImport != null)
                          IconButton(
                            key: const ValueKey<String>(
                              'local-music-import-btn',
                            ),
                            onPressed: widget.onImport,
                            tooltip: '选文件夹/文件',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: MeiloSkin.iconButton,
                              minHeight: MeiloSkin.iconButton,
                            ),
                            icon: const Icon(AppIcons.folderMusic, size: 20),
                            color: MeiloSkin.text(dark),
                          ),
                      ],
                    ),
                  ),
                  // Apple Music 下拉刷新：重读本机曲库。放在固定顶栏**之后**，
                  // 否则刷新指示器会被顶栏盖住，下拉时看不到任何反馈。
                  CupertinoSliverRefreshControl(onRefresh: _refresh),
                  SliverToBoxAdapter(
                    child: IosFadingLargeTitle('本地音乐', collapse: _progress),
                  ),
                  // 搜索框：只要曲库里有歌就显示，哪怕当前筛选 0 命中；
                  // 这样用户永远能改 / 清掉查询，不再被「未扫描到」空态困死。
                  if (hasAny) ...<Widget>[
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: IosKit.rowInset,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _PlayActions(
                          dark: dark,
                          onPlayAll: tracks.isEmpty
                              ? null
                              : () => unawaited(_play(tracks.first, tracks)),
                          onShuffle: tracks.isEmpty
                              ? null
                              : () => unawaited(_shuffle(tracks)),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        IosKit.rowInset,
                        8,
                        IosKit.rowInset,
                        8,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _SearchField(
                          controller: _query,
                          dark: dark,
                          onClear: _clearFilter,
                        ),
                      ),
                    ),
                  ],
                  if (!hasAny)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyState(
                        dark: dark,
                        scanning: widget.store.scanning,
                        denied: widget.store.permissionDenied,
                        error: widget.store.lastError,
                        onScan: _scan,
                      ),
                    )
                  else if (filterEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _FilterEmpty(
                        dark: dark,
                        tracking: tracking,
                        onClear: _clearFilter,
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        IosKit.rowInset,
                        0,
                        IosKit.rowInset,
                        calculateBottomInset(
                              context,
                              hasActiveTrack: widget.state.hasActiveTrack,
                              measured: widget.state.bottomClusterHeight,
                            ) +
                            24,
                      ),
                      sliver: SliverList.separated(
                        itemCount: tracks.length,
                        itemBuilder: (context, i) {
                          final t = tracks[i];
                          return _TrackRow(
                            key: ValueKey<String>('local-${t.id}'),
                            track: t,
                            isActive:
                                isActiveMusicTrack(
                                  widget.state,
                                  song: MusicSong(
                                    id: 0,
                                    name: t.title,
                                    artist: t.artist,
                                    seconds: t.durationSec,
                                    rid: LocalTrack.localRidFor(t.id),
                                  ),
                                ) ||
                                isActiveMusicTrack(
                                  widget.state,
                                  bookId: LocalTrack.localRidFor(t.id),
                                ),
                            playing: widget.state.playing,
                            dark: dark,
                            tracking: tracking,
                            onTap: () => unawaited(_play(t, tracks)),
                            onDelete: () =>
                                unawaited(widget.store.remove(t.id)),
                          );
                        },
                        separatorBuilder: (_, _) => Padding(
                          padding: const EdgeInsets.only(left: 52),
                          child: SizedBox(
                            height: IosKit.hairline,
                            child: ColoredBox(color: MeiloSkin.hairline(dark)),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PlayActions extends StatelessWidget {
  const _PlayActions({
    required this.dark,
    required this.onPlayAll,
    required this.onShuffle,
  });

  final bool dark;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final accent = iosAccent(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: _PillButton(
            label: '播放',
            icon: AppIcons.play,
            color: accent,
            onTap: onPlayAll,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _PillButton(
            label: '随机播放',
            icon: AppIcons.shuffle,
            color: MeiloSkin.card(dark),
            onTap: onShuffle,
          ),
        ),
      ],
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final onColor = color == MeiloSkin.card(dark)
        ? MeiloSkin.text(dark)
        : MeiloAccent.content(color);
    return SizedBox(
      height: 42,
      child: FilledButton.icon(
        key: ValueKey<String>('local-$label'),
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: onColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
          ),
          textStyle: MeiloType.subheadline(iosTracking(context)),
        ),
        icon: Icon(icon, size: 18),
        label: Text(label),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.dark,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool dark;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        return Container(
          // 不再写死 38dp：1.3× 大字号下 TextField 的最小高度会超过它，
          // 固定高度会把文字裁掉。只给一个最小高度，让内容自己撑开。
          constraints: const BoxConstraints(minHeight: 38),
          decoration: BoxDecoration(
            color: MeiloSkin.card(dark),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
          ),
          child: TextField(
            key: const ValueKey<String>('local-music-search'),
            controller: controller,
            style: MeiloType.body(iosTracking(context))
                .copyWith(color: MeiloSkin.text(dark)),
            decoration: InputDecoration(
              hintText: '搜索歌名 / 歌手 / 专辑',
              hintStyle: MeiloType.body(iosTracking(context))
                  .copyWith(color: MeiloSkin.faint(dark)),
              prefixIcon: Icon(
                AppIcons.search,
                size: 18,
                color: MeiloSkin.faint(dark),
              ),
              suffixIcon: value.text.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey<String>('local-music-search-clear'),
                      onPressed: onClear,
                      tooltip: '清空搜索',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 38,
                      ),
                      icon: Icon(
                        AppIcons.close,
                        size: 18,
                        color: MeiloSkin.sub(dark),
                      ),
                    ),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        );
      },
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    super.key,
    required this.track,
    required this.isActive,
    required this.playing,
    required this.dark,
    required this.tracking,
    required this.onTap,
    required this.onDelete,
  });

  final LocalTrack track;
  final bool isActive;
  final bool playing;
  final bool dark;
  final double tracking;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final detail = <String>[
      if (track.artist.isNotEmpty) track.artist,
      if (track.album.isNotEmpty) track.album,
      if (track.durationSec > 0) _duration(track.durationSec),
      if (track.sizeBytes > 0) _bytes(track.sizeBytes),
    ].join(' · ');
    return Row(
      children: <Widget>[
        // 封面同属播放热区：点封面也应该起播，不能只有文字能点。
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 52,
            child: PlayingCoverOverlay(
              isActive: isActive,
              playing: playing,
              borderRadius: MeiloSkin.radiusRowCover,
              child: Center(
                child: Icon(
                  AppIcons.musicNote,
                  size: 22,
                  color: iosAccent(context),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: IosKit.iconGap),
        Expanded(
          child: Pressable(
            onTap: onTap,
            builder: (context, pressed) => AnimatedOpacity(
              opacity: pressed ? 0.6 : 1.0,
              duration: const Duration(milliseconds: 90),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      track.title.isEmpty ? '未命名' : track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.headline(tracking)
                          .copyWith(color: MeiloSkin.text(dark)),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail.isEmpty ? '本地音频' : detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey<String>('local-delete-${track.id}'),
          onPressed: onDelete,
          tooltip: '从曲库移除',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 44),
          icon: Icon(AppIcons.delete, size: 18, color: MeiloSkin.faint(dark)),
        ),
      ],
    );
  }
}

class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty({
    required this.dark,
    required this.tracking,
    required this.onClear,
  });

  final bool dark;
  final double tracking;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const ValueKey<String>('local-music-filter-empty'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.magnifierOff, size: 48, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              '没有找到匹配的本地歌曲',
              style: MeiloType.title3(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey<String>('local-music-filter-clear'),
              onPressed: onClear,
              style: FilledButton.styleFrom(
                backgroundColor: MeiloSkin.card(dark),
                foregroundColor: MeiloSkin.text(dark),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                ),
              ),
              child: const Text('清空筛选'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.dark,
    required this.scanning,
    required this.denied,
    required this.error,
    required this.onScan,
  });

  final bool dark;
  final bool scanning;
  final bool denied;
  final String? error;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final title = denied ? '需要存储/音频读取权限' : '未扫描到本地歌曲';
    final message = denied
        ? '请在系统设置里允许读取音频，再回来扫描。'
        : '点下面的按钮扫描本机音乐，或选一个文件夹/文件导入。';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(AppIcons.musicNote, size: 52, color: MeiloSkin.faint(dark)),
            const SizedBox(height: 16),
            Text(
              title,
              style: MeiloType.title3(iosTracking(context))
                  .copyWith(color: MeiloSkin.text(dark)),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: MeiloType.footnote(iosTracking(context))
                  .copyWith(color: MeiloSkin.sub(dark)),
            ),
            if (error != null && error!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                error!,
                textAlign: TextAlign.center,
                style: MeiloType.footnote(iosTracking(context))
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const ValueKey<String>('local-music-empty-scan'),
              onPressed: scanning ? null : onScan,
              style: FilledButton.styleFrom(
                backgroundColor: iosAccent(context),
                foregroundColor: MeiloAccent.content(iosAccent(context)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                ),
              ),
              icon: const Icon(AppIcons.refresh, size: 18),
              label: Text(scanning ? '正在扫描…' : '扫描本机音乐'),
            ),
          ],
        ),
      ),
    );
  }
}

String _duration(int seconds) {
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String _bytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
