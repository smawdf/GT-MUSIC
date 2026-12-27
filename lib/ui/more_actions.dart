/// 播放页那颗「…」弹出来的「更多操作」表 —— 对齐 MeiloX 的 MoreActionsSheet。
///
/// 原先这里是三行 ListTile（音源 / 收藏 / 收起）。MeiloX 的「…」是一张正经的
/// 分组表：图标方片 + 分组卡 + 顶部一排排序方式，行序还能按「常用 / 低风险 /
/// 自定义」重排并记到盘上。这里把它照搬过来，但**只摆我们真能干活的行** ——
/// MeiloX 的「加到歌单 / 评论 / 歌曲百科 / 悬浮歌词 / 删除」在本 App 没有对应
/// 能力，摆上去就是点了没反应的假按钮。
library;

import 'package:flutter/material.dart';

import 'ios/app_icons.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import 'common.dart' show CoverArt;
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'pressable.dart';
import 'sheet.dart' show sheetTheme;

/// 表里能干的事。
///
/// [frequency] 越大越靠前（「常用优先」）、[risk] 越大越靠后排（「低风险优先」
/// 会把容易误触的行压到末尾）。两个数字照抄 MeiloX 的 ui/model/MoreAction.kt
/// 档位：改之前先回去看源码，否则两边的「常用」不再是同一个意思。
enum MoreAction {
  queue('queue', '播放队列', AppIcons.queue, 8, 2),
  source('source', '音源', AppIcons.source, 7, 3),
  addToPlaylist('add_to_playlist', '添加到歌单', AppIcons.playlistAdd, 7, 2),
  info('song_info', '歌曲信息', AppIcons.songInfo, 6, 1),
  lyric('lyric', '歌词显示', AppIcons.textSize, 6, 1),
  sleep('sleep', '定时关闭', AppIcons.sleep, 5, 2),
  copy('copy', '复制歌曲信息', AppIcons.copy, 4, 2),
  favorite('favorite', '收藏', AppIcons.favorite, 4, 3),
  close('close', '收起播放页', AppIcons.chevronDown, 1, 4);

  const MoreAction(this.id, this.label, this.icon, this.frequency, this.risk);

  /// 落盘用的稳定名字。**不要**改已有的 id：盘上存的就是它。
  final String id;
  final String label;
  final IconData icon;
  final int frequency;
  final int risk;

  /// 盘上的 id 认不出来时返回 null（老版本删掉的行、手改过的 json）。
  static MoreAction? fromId(String? id) {
    if (id == null) return null;
    for (final a in values) {
      if (a.id == id) return a;
    }
    return null;
  }
}

/// 三种排序方式，与 MeiloX 的 SortOrder 一一对应。
enum MoreSortOrder {
  frequency('frequency', '常用优先'),
  risk('risk', '低风险优先'),
  custom('custom', '自定义顺序');

  const MoreSortOrder(this.id, this.label);

  final String id;
  final String label;

  static MoreSortOrder parse(String? raw) {
    for (final o in values) {
      if (o.id == raw) return o;
    }
    return frequency;
  }
}

/// 算出这一张表的行序（纯函数，好测）。
///
/// 三种方式与 MeiloX 的 resolveMoreActionOrder 同义：
/// - [MoreSortOrder.frequency]：按 [MoreAction.frequency] 降序；
/// - [MoreSortOrder.risk]：按 [MoreAction.risk] 升序；
/// - [MoreSortOrder.custom]：先按 [savedIds] 的顺序，没登记的按声明顺序补在后面。
///
/// 同分要保持在枚举里的声明顺序 —— List.sort 不稳定，所以排序时把原始下标
/// 当第二关键字带上，否则同一份数据两次打开可能换位置。
List<MoreAction> resolveMoreOrder(MoreSortOrder order, List<String> savedIds) {
  if (order == MoreSortOrder.custom) {
    final picked = <MoreAction>[];
    for (final id in savedIds) {
      final a = MoreAction.fromId(id);
      if (a != null && !picked.contains(a)) picked.add(a);
    }
    for (final a in MoreAction.values) {
      if (!picked.contains(a)) picked.add(a);
    }
    return picked;
  }
  final indexed = <(int, MoreAction)>[
    for (var i = 0; i < MoreAction.values.length; i++)
      (i, MoreAction.values[i]),
  ];
  indexed.sort((a, b) {
    final cmp = order == MoreSortOrder.frequency
        ? b.$2.frequency.compareTo(a.$2.frequency)
        : a.$2.risk.compareTo(b.$2.risk);
    return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
  });
  return <MoreAction>[for (final entry in indexed) entry.$2];
}

/// 打开「更多操作」表。
///
/// 返回时表已经关掉了；用户点了哪一行由 [onPick] 回调，打开表本身不做任何事
/// 情 —— 这样「点了什么」和「表怎么画」能分开测。
Future<void> showMoreActionsSheet({
  required BuildContext context,
  required bool dark,
  required MoreSortOrder sortOrder,
  required List<String> customOrder,
  required bool liked,
  required String sourceLabel,
  required String? sleepLabel,
  required ValueChanged<MoreAction> onPick,
  required ValueChanged<MoreSortOrder> onSort,
  required ValueChanged<List<MoreAction>> onCustomOrder,
  bool Function(MoreAction action)? canRun,
  // ── 顶部快捷条（可选；全部不传时与旧版逐像素一致，不碰 MoreAction.values）──
  double? playbackSpeed,
  ValueChanged<double>? onPickSpeed,
  bool? isSpokenContent,
  bool skipIntro = false,
  bool skipOutro = false,
  ValueChanged<bool>? onToggleSkipIntro,
  ValueChanged<bool>? onToggleSkipOutro,
  VoidCallback? onDownload,
  bool isDownloaded = false,
  String? bookIntro,
  // ── Apple Music 顶部曲目卡 + 四宫格快捷动作（可选；全不传时零变化）──
  String? trackTitle,
  String? trackArtist,
  String? trackCoverUrl,
  VoidCallback? onShareLyrics,
  VoidCallback? onShareSong,
  VoidCallback? onOpenArtist,
  // ── 歌词显示 ──────────────────────────────────────────────────────────
  // 非空才摆「歌词自动转简体」开关（播放条与播放页共用同一份持久化状态）。
  bool lyricSimplified = true,
  ValueChanged<bool>? onToggleLyricSimplified,
  // ── 横屏播放快捷入口（可选；不传时表一行不多）──
  VoidCallback? onToggleLandscape,
  bool isLandscape = false,
}) {
  return showIosModalSheet<void>(
    context: context,
    // 统一走 showIosModalSheet：320ms 上 / 260ms 下的 iOS 抽屉节奏，
  // 底色与圆角交给 IosSheetPlate，不再叠一层 Material 白面。
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Theme(
            data: sheetTheme(dark),
            child: MoreActionsSheet(
              dark: dark,
              sortOrder: sortOrder,
              customOrder: customOrder,
              liked: liked,
              sourceLabel: sourceLabel,
              sleepLabel: sleepLabel,
              onPick: onPick,
              onSort: onSort,
              onCustomOrder: onCustomOrder,
              canRun: canRun,
              playbackSpeed: playbackSpeed,
              onPickSpeed: onPickSpeed,
              isSpokenContent: isSpokenContent,
              skipIntro: skipIntro,
              skipOutro: skipOutro,
              onToggleSkipIntro: onToggleSkipIntro,
              onToggleSkipOutro: onToggleSkipOutro,
              onDownload: onDownload,
              isDownloaded: isDownloaded,
              bookIntro: bookIntro,
              trackTitle: trackTitle,
              trackArtist: trackArtist,
              trackCoverUrl: trackCoverUrl,
              onShareLyrics: onShareLyrics,
              onShareSong: onShareSong,
              onOpenArtist: onOpenArtist,
              lyricSimplified: lyricSimplified,
              onToggleLyricSimplified: onToggleLyricSimplified,
              onToggleLandscape: onToggleLandscape,
              isLandscape: isLandscape,
            ),
          ),
        ),
      ),
    ),
  );
}

class MoreActionsSheet extends StatefulWidget {
  const MoreActionsSheet({
    super.key,
    required this.dark,
    required this.sortOrder,
    required this.customOrder,
    required this.onPick,
    required this.onSort,
    required this.onCustomOrder,
    this.liked = false,
    this.sourceLabel = '',
    this.sleepLabel,
    this.canRun,
    this.playbackSpeed,
    this.onPickSpeed,
    this.isSpokenContent,
    this.skipIntro = false,
    this.skipOutro = false,
    this.onToggleSkipIntro,
    this.onToggleSkipOutro,
    this.onDownload,
    this.isDownloaded = false,
    this.bookIntro,
    this.trackTitle,
    this.trackArtist,
    this.trackCoverUrl,
    this.onShareLyrics,
    this.onShareSong,
    this.onOpenArtist,
    this.lyricSimplified = true,
    this.onToggleLyricSimplified,
    this.onToggleLandscape,
    this.isLandscape = false,
  });

  final bool dark;
  final MoreSortOrder sortOrder;
  final List<String> customOrder;
  final bool liked;

  /// 音源那一行的副标（「网易云音乐」这种）；空串就不画副标。
  final String sourceLabel;

  /// 定时关闭的当前值（「25 分钟」）；null = 没在计时，行尾只留 chevron。
  final String? sleepLabel;

  final ValueChanged<MoreAction> onPick;
  final ValueChanged<MoreSortOrder> onSort;
  final ValueChanged<List<MoreAction>> onCustomOrder;

  /// 某一行现在能不能点。不传等于全都能点。
  final bool Function(MoreAction action)? canRun;

  // ── 顶部 Apple Music 快捷条 ────────────────────────────────────────────
  // 全部可选、默认 null：不传时这一整块不挂载，MoreAction.values 保持 9 项不动。

  /// 当前播放速度（1.25 时胶囊写「1.25x 倍速」）。只有 [onPickSpeed] 非空才摆。
  final double? playbackSpeed;
  final ValueChanged<double>? onPickSpeed;

  /// true = 有声书/评书（可切「跳过片头/片尾」开关）。null/false 不摆开关卡。
  final bool? isSpokenContent;
  final bool skipIntro;
  final bool skipOutro;
  final ValueChanged<bool>? onToggleSkipIntro;
  final ValueChanged<bool>? onToggleSkipOutro;

  /// 下载当前曲目/本回。非空才摆「下载」胶囊。
  final VoidCallback? onDownload;
  final bool isDownloaded;

  /// 非空时摆「简介」胶囊，点开一张干净的自适应 IosSheetPlate。
  final String? bookIntro;

  // ── Apple Music 曲目卡 + 四宫格（全部可选，默认 null 时一块都不挂）──────
  final String? trackTitle;
  final String? trackArtist;
  final String? trackCoverUrl;
  final VoidCallback? onShareLyrics;
  final VoidCallback? onShareSong;
  final VoidCallback? onOpenArtist;

  /// 歌词是否自动转简体（与设置页那一格同一份 `AppState.lyricSimplified`）。
  final bool lyricSimplified;

  /// 非空才摆这个开关：调用方没接线时整行不挂，旧调用方的表一行不多。
  final ValueChanged<bool>? onToggleLyricSimplified;

  /// 非空时在顶部快捷条摆「横屏播放 / 竖屏播放」胶囊。
  final VoidCallback? onToggleLandscape;
  final bool isLandscape;

  /// 曲目标题非空时才渲染顶部曲目卡（也是「Apple Music 版菜单」的开关）。
  bool get _hasTrackHeader => (trackTitle?.trim().isNotEmpty ?? false);

  /// 有任意一项快捷能力就渲染老版的顶部胶囊条。
  ///
  /// 只在**没有曲目头**的旧接口下用得上：给了 [trackTitle] 时走 Apple Music
  /// 那一版布局，快捷动作收进 [more-quick-tile-strip] 一排里。
  bool get _hasQuickActions =>
      onPickSpeed != null ||
      onDownload != null ||
      bookIntro != null ||
      onToggleLandscape != null ||
      (isSpokenContent == true &&
          (onToggleSkipIntro != null || onToggleSkipOutro != null));

  @override
  State<MoreActionsSheet> createState() => MoreActionsSheetState();
}

class MoreActionsSheetState extends State<MoreActionsSheet> {
  late MoreSortOrder _sort = widget.sortOrder;
  late List<MoreAction> _order = resolveMoreOrder(_sort, widget.customOrder);

  /// 拖拽重排态。null = 常态。
  List<MoreAction>? _draft;

  bool get _dark => widget.dark;

  /// 开关 / 倍速的**本地乐观副本**。
  ///
  /// 这几个值以前直接读 `widget.*`：点一下开关，回调交给宿主去改 AppState、
  /// 由宿主重建这张表 —— 中间那几帧开关仍停在旧值（子表的勾号也一样），
  /// 手感像「点了没反应」。现在先在本地 setState 翻过去，宿主回传新值后
  /// 由 [didUpdateWidget] 对齐（宿主拒绝修改时也能纠正回来）。
  late bool _skipIntro;
  late bool _skipOutro;
  late double _speed;
  late bool _lyricSimplified;

  @override
  void initState() {
    super.initState();
    _skipIntro = widget.skipIntro;
    _skipOutro = widget.skipOutro;
    _speed = widget.playbackSpeed ?? 1.0;
    _lyricSimplified = widget.lyricSimplified;
  }

  @override
  void didUpdateWidget(MoreActionsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只在宿主的入参**真的变了**时覆盖本地：否则一次父级重建就会把用户刚
    // 点下的那一下打回去。
    if (oldWidget.skipIntro != widget.skipIntro) {
      _skipIntro = widget.skipIntro;
    }
    if (oldWidget.skipOutro != widget.skipOutro) {
      _skipOutro = widget.skipOutro;
    }
    if (oldWidget.playbackSpeed != widget.playbackSpeed) {
      _speed = widget.playbackSpeed ?? 1.0;
    }
    if (oldWidget.lyricSimplified != widget.lyricSimplified) {
      _lyricSimplified = widget.lyricSimplified;
    }
  }

  void _setLyricSimplified(bool v) {
    setState(() => _lyricSimplified = v);
    widget.onToggleLyricSimplified?.call(v);
  }

  void _setSkipIntro(bool v) {
    setState(() => _skipIntro = v);
    widget.onToggleSkipIntro?.call(v);
  }

  void _setSkipOutro(bool v) {
    setState(() => _skipOutro = v);
    widget.onToggleSkipOutro?.call(v);
  }

  /// 弹层里的字形与文字一律走正文墨色（浅色黑 / 深色白），不蘸强调色。
  ///
  /// 上游 `GlassColors.content` 就是这一档：菜单是「读」的地方，强调色留给
  /// 选中态与破坏性动作，整张表刷成红的一片反而看不出哪行要紧。
  Color get _ink => MeiloSkin.text(_dark);
  Color get _chevronInk => MeiloSkin.faint(_dark);

  bool _canRun(MoreAction a) => widget.canRun?.call(a) ?? true;

  void _applySort(MoreSortOrder order) {
    setState(() {
      _sort = order;
      _order = resolveMoreOrder(order, widget.customOrder);
    });
    widget.onSort(order);
  }

  void _beginReorder() {
    setState(() => _draft = List<MoreAction>.of(_order));
  }

  void _cancelReorder() {
    setState(() => _draft = null);
  }

  void _commitReorder() {
    final draft = _draft;
    if (draft == null) return;
    setState(() {
      _order = List<MoreAction>.of(draft);
      _sort = MoreSortOrder.custom;
      _draft = null;
    });
    // 先记自定义顺序、再记「按自定义排」：反过来的话中途被杀进程会留下
    // 「排序方式是自定义、但顺序还是默认」的空状态。
    widget.onCustomOrder(draft);
    widget.onSort(MoreSortOrder.custom);
  }

  void _pick(MoreAction action) {
    // 先关表再回调：回调可能开另一张表（换源、定时），留着这张会叠在它下面。
    Navigator.of(context).pop();
    widget.onPick(action);
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    // 从播放页 `•••` 打开的（给了曲目头）走 Apple Music 那一版；
    // 旧接口（没有曲目头）以及拖拽重排态保持原样，一行不动。
    if (widget._hasTrackHeader && draft == null) return _appleMusicMenu();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSheetGrip(dark: _dark),
        _toolbar(draft != null),
        if (widget._hasQuickActions && draft == null) _quickBar(),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: draft == null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _list(_order),
                    ?_lyricDisplayCard(),
                  ],
                )
              : _reorderList(draft),
          ),
        ),
      ],
    );
  }

  /// Apple Music 版的「更多」菜单。
  ///
  /// 旧版是从 MeiloX 的 MoreActionsSheet 照搬来的：`更多操作`标题栏 + 排序栏、
  /// 曲目卡（右侧还带一颗星）、四宫格、横向胶囊条、九行全带 `>` 的平铺列表，
  /// 一层层叠在同一条竖轴上。结果是「收藏」出现三次、「加歌单」两次，读起来像
  /// 三个菜单拼的。
  ///
  /// Apple Music 播放页那颗 `•••` 没有标题栏、也没有手动排序栏，形状只有三层：
  /// **曲目卡 → 一排高频动作 → 语义分组**。这里照这个形状重排，每个动作全局只
  /// 出现一次，整块一起滚（上半截不再锁死）。
  Widget _appleMusicMenu() {
    final spoken = _spokenControlCard();
    final lyricCard = _lyricDisplayCard();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSheetGrip(dark: _dark),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 2, bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _trackHeaderCard(),
                const SizedBox(height: 10),
                _quickTileStrip(),
                const SizedBox(height: 14),
                if (spoken != null) ...[spoken, const SizedBox(height: 12)],
                _playbackCard(),
                const SizedBox(height: 12),
                _infoCard(),
                if (lyricCard != null) ...[
                  const SizedBox(height: 12),
                  lyricCard,
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 曲目卡：48dp 圆角封面 + 粗体标题 + 副标歌手。
  ///
  /// 不再带右侧那颗收藏星：播放页标题行末端的星标已经在那儿，表里再来一颗
  /// 就是同一个动作的第二份入口。
  Widget _trackHeaderCard() {
    final title = widget.trackTitle!.trim();
    final artist = (widget.trackArtist ?? '').trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Container(
        key: const ValueKey<String>('more-track-header-card'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: IosSheetPlate.cardColor(context, _dark),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: IosSheetPlate.cardDividerColor(context, _dark),
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            CoverArt(
              url: widget.trackCoverUrl ?? '',
              size: 44,
              radius: 9,
              placeholderColor: MeiloSkin.placeholder(_dark),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.style(
                      size: 16,
                      weight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    artist.isEmpty ? '未知歌手' : artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.style(
                      size: 13,
                      color: MeiloSkin.sub(_dark),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 唯一一排高频动作：加歌单 / 下载 / 分享歌词 / 查看艺人（有声内容可加简介）。
  ///
  /// 每个动作在整张表里**只出现这一次** —— 下面那些分组不再重复摆。
  Widget _quickTileStrip() {
    final tiles = <Widget>[
      _QuickTile(
        key: const ValueKey<String>('more-tile-add-playlist'),
        icon: AppIcons.playlistAdd,
        label: '加歌单',
        dark: _dark,
        onTap: () => _pick(MoreAction.addToPlaylist),
      ),
      if (widget.onDownload != null)
        _QuickTile(
          key: const ValueKey<String>('more-download'),
          icon: widget.isDownloaded ? AppIcons.downloadDone : AppIcons.restore,
          label: widget.isDownloaded ? '已下载' : '下载',
          dark: _dark,
          onTap: () {
            Navigator.of(context).pop();
            widget.onDownload!.call();
          },
        ),
      // 没有回调就是没有这个能力（有声书没有歌词分享、本地曲目没有艺人页）：
      // 早先这里退回 `_pick(copy)` / `_pick(info)`，点「分享歌词」变成复制
      // 歌曲信息、点「查看艺人」变成打开歌曲详情 —— 两个说谎的入口。现在
      // 摆着但置灰禁用：位置与四宫格形状不变，点下去不会有错误动作。
      _QuickTile(
        key: const ValueKey<String>('more-tile-share-lyrics'),
        icon: AppIcons.lyrics,
        label: '分享歌词',
        dark: _dark,
        onTap: widget.onShareLyrics == null
            ? null
            : () {
                Navigator.of(context).pop();
                widget.onShareLyrics!.call();
              },
      ),
      if (widget.onShareSong != null)
        _QuickTile(
          key: const ValueKey<String>('more-tile-share-song'),
          icon: AppIcons.share,
          label: '分享歌曲',
          dark: _dark,
          onTap: () {
            Navigator.of(context).pop();
            widget.onShareSong!.call();
          },
        ),
      _QuickTile(
        key: const ValueKey<String>('more-tile-open-artist'),
        icon: AppIcons.account,
        label: '查看艺人',
        dark: _dark,
        onTap: widget.onOpenArtist == null
            ? null
            : () {
                Navigator.of(context).pop();
                widget.onOpenArtist!.call();
              },
      ),
      if (widget.onToggleLandscape != null)
        _QuickTile(
          key: const ValueKey<String>('more-landscape'),
          icon: widget.isLandscape
              ? Icons.stay_current_portrait_rounded
              : Icons.stay_current_landscape_rounded,
          label: widget.isLandscape ? '竖屏播放' : '横屏播放',
          dark: _dark,
          onTap: () {
            Navigator.of(context).pop();
            widget.onToggleLandscape!.call();
          },
        ),
      // 有声内容的简介在「有声控制」分组里，这里只给音乐/曲目补一格。
      if (widget.isSpokenContent != true && widget.bookIntro != null)
        _QuickTile(
          key: const ValueKey<String>('more-intro'),
          icon: AppIcons.bookOpen,
          label: '简介',
          dark: _dark,
          onTap: _openIntro,
        ),
    ];
    if (tiles.length <= 4) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
        child: Row(
          key: const ValueKey<String>('more-quick-tile-strip'),
          children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: tiles[i]),
            ],
          ],
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      child: Row(
        key: const ValueKey<String>('more-quick-tile-strip'),
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            SizedBox(width: 76, child: tiles[i]),
          ],
        ],
      ),
    );
  }

  /// 播放与显示：音源 / 播放速度 / 歌词显示 / 定时关闭。
  Widget _playbackCard() {
    final source = widget.sourceLabel.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IosGroupedCard(
        dark: _dark,
        dividerInset: IosKit.dividerTextInset,
        children: [
          _actionRow(MoreAction.source, detail: source.isEmpty ? null : source),
          if (widget.onPickSpeed != null)
            IosListRow(
              key: const ValueKey<String>('more-speed'),
              leading: IosIconTile(icon: AppIcons.speed, color: _ink),
              title: '播放速度',
              trailing: _trailing(
                '${_speedLabel(_speed)}x',
              ),
              onTap: _pickSpeed,
            ),
          _actionRow(MoreAction.lyric),
          _actionRow(MoreAction.sleep, detail: widget.sleepLabel),
        ],
      ),
    );
  }

  /// 曲目与信息：歌曲信息（还有一层）+ 复制歌曲信息（即时动作，不给箭头）。
  Widget _infoCard() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IosGroupedCard(
        dark: _dark,
        dividerInset: IosKit.dividerTextInset,
        children: [
          _actionRow(MoreAction.info),
          IosListRow(
            key: const ValueKey<String>('more-copy'),
            leading: IosIconTile(icon: MoreAction.copy.icon, color: _ink),
            title: MoreAction.copy.label,
            onTap: () => _pick(MoreAction.copy),
          ),
        ],
      ),
    );
  }

  /// 有声控制：跳过片头 / 跳过片尾 / 简介。只有有声内容且真有开关时才挂。
  Widget? _spokenControlCard() {
    if (widget.isSpokenContent != true) return null;
    final rows = <Widget>[
      if (widget.onToggleSkipIntro != null)
        IosListRow(
          key: const ValueKey<String>('more-skip-intro'),
          leading: IosIconTile(icon: AppIcons.timer, color: _ink),
          title: '跳过片头 15 秒',
          trailing: _switch(value: _skipIntro, onChanged: _setSkipIntro),
        ),
      if (widget.onToggleSkipOutro != null)
        IosListRow(
          key: const ValueKey<String>('more-skip-outro'),
          leading: IosIconTile(icon: AppIcons.timer, color: _ink),
          title: '跳过片尾 20 秒',
          trailing: _switch(value: _skipOutro, onChanged: _setSkipOutro),
        ),
      if (widget.bookIntro != null)
        IosListRow(
          key: const ValueKey<String>('more-intro'),
          leading: IosIconTile(icon: AppIcons.bookOpen, color: _ink),
          title: '简介',
          trailing: _trailing(null),
          onTap: _openIntro,
        ),
    ];
    if (rows.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IosGroupedCard(
        dark: _dark,
        dividerInset: IosKit.dividerTextInset,
        children: rows,
      ),
    );
  }

  /// 歌词显示卡：目前只有「自动转简体」一项。
  ///
  /// 单独一张卡、摆在最末，而不是塞进「播放与显示」那张：那一张已经五行
  /// （音源 / 倍速 / 歌词 / 定时），再挤一行会把「歌曲信息」顶出首屏
  /// （800×600 下实测：那一行落到 y=634，点不到）。放最后一张卡，想调歌词
  /// 的人往下滑一格就到，常用动作的位置一动不动。
  Widget? _lyricDisplayCard() {
    if (widget.onToggleLyricSimplified == null) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IosGroupedCard(
        dark: _dark,
        dividerInset: IosKit.dividerTextInset,
        children: [
          IosListRow(
            key: const ValueKey<String>('more-lyric-simplified'),
            leading: IosIconTile(icon: AppIcons.textSize, color: _ink),
            title: '歌词自动转简体',
            subtitle: '关闭后保留歌词原有繁简字形',
            trailing: _switch(
              value: _lyricSimplified,
              onChanged: _setLyricSimplified,
            ),
          ),
        ],
      ),
    );
  }

  /// 一行「点进去还有一页」的动作（带 chevron + 可选的右侧当前值）。
  Widget _actionRow(MoreAction a, {String? detail}) {
    final enabled = _canRun(a);
    return IosListRow(
      key: ValueKey<String>('more-${a.id}'),
      enabled: enabled,
      leading: IosIconTile(icon: a.icon, color: _ink),
      title: a.label,
      trailing: _trailing(detail),
      onTap: enabled ? () => _pick(a) : null,
    );
  }

  /// 顶部快捷条：横排胶囊（倍速 / 下载 / 简介），有声书再跟一张双行开关卡。
  ///
  /// 形状照 Apple Music 的「Now Playing 更多」：圆角 12dp 的浅色小方块 +
  /// 一行 10sp 小字，颜色只用 MeiloSkin 语义色，深浅主题各自自洽。
  Widget _quickBar() {
    final pills = <Widget>[
      if (widget.onPickSpeed != null)
        _QuickPill(
          key: const ValueKey<String>('more-speed'),
          icon: AppIcons.speed,
          label: '${_speedLabel(_speed)}x 倍速',
          dark: _dark,
          onTap: _pickSpeed,
        ),
      if (widget.onDownload != null)
        _QuickPill(
          key: const ValueKey<String>('more-download'),
          icon: widget.isDownloaded ? AppIcons.downloadDone : AppIcons.restore,
          label: widget.isDownloaded ? '已下载' : '下载',
          dark: _dark,
          onTap: () {
            Navigator.of(context).pop();
            widget.onDownload!.call();
          },
        ),
      if (widget.bookIntro != null)
        _QuickPill(
          key: const ValueKey<String>('more-intro'),
          icon: AppIcons.bookOpen,
          label: '简介',
          dark: _dark,
          onTap: _openIntro,
        ),
      if (widget.onToggleLandscape != null)
        _QuickPill(
          key: const ValueKey<String>('more-landscape'),
          icon: widget.isLandscape
              ? Icons.stay_current_portrait_rounded
              : Icons.stay_current_landscape_rounded,
          label: widget.isLandscape ? '竖屏播放' : '横屏播放',
          dark: _dark,
          onTap: () {
            Navigator.of(context).pop();
            widget.onToggleLandscape!.call();
          },
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pills.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < pills.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    pills[i],
                  ],
                ],
              ),
            ),
          if (widget.isSpokenContent == true &&
              (widget.onToggleSkipIntro != null ||
                  widget.onToggleSkipOutro != null)) ...[
            const SizedBox(height: 10),
            IosGroupedCard(
              dark: _dark,
              children: [
                if (widget.onToggleSkipIntro != null)
                  IosListRow(
                    key: const ValueKey<String>('more-skip-intro'),
                    leading: IosIconTile(icon: AppIcons.timer, color: _ink),
                    title: '跳过片头 15 秒',
                    trailing: _switch(value: _skipIntro, onChanged: _setSkipIntro),
                  ),
                if (widget.onToggleSkipOutro != null)
                  IosListRow(
                    key: const ValueKey<String>('more-skip-outro'),
                    leading: IosIconTile(icon: AppIcons.timer, color: _ink),
                    title: '跳过片尾 20 秒',
                    trailing: _switch(value: _skipOutro, onChanged: _setSkipOutro),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _switch({
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => Switch.adaptive(
    value: value,
    onChanged: onChanged,
    // 颜色只从 MeiloSkin 取：开关跟随表主题（sheetTheme 已按 dark 配好
    // accent），这里不再塞裸颜色，深浅两套都不会出现白底白字。
    activeTrackColor: MeiloSkin.sub(_dark).withValues(alpha: 0.55),
  );

  static String _speedLabel(double v) {
    final rounded = (v * 100).round() / 100;
    if (rounded == rounded.roundToDouble()) return rounded.toStringAsFixed(0);
    return rounded.toString();
  }

  /// 倍速选择：一张轻量菜单，选完关闭并把值交回宿主（宿主负责 setSpeed + toast）。
  Future<void> _pickSpeed() async {
    final current = _speed;
    const speeds = <double>[0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    final picked = await showIosModalSheet<double>(
      context: context,
      // 统一走 showIosModalSheet：320ms 上 / 260ms 下的 iOS 抽屉节奏，
    // 底色与圆角交给 IosSheetPlate，不再叠一层 Material 白面。
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
        child: IosSheetPlate(
          dark: _dark,
          child: SafeArea(
            top: false,
            child: Theme(
              data: sheetTheme(_dark),
              child: Column(
                key: const ValueKey<String>('more-speed-sheet'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  IosSheetGrip(dark: _dark),
                  SizedBox(
                    height: 44,
                    child: Center(
                      child: Text(
                        '播放速度',
                        style: MeiloType.style(
                          size: 17,
                          weight: FontWeight.w600,
                          color: MeiloSkin.text(_dark),
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: IosGroupedCard(
                          dark: _dark,
                          children: [
                            for (final v in speeds)
                              IosListRow(
                                key: ValueKey<String>('speed-$v'),
                                title: '${_speedLabel(v)}x',
                                trailing: v == current
                                    ? Icon(
                                        AppIcons.check,
                                        size: 18,
                                        color: _ink,
                                      )
                                    : null,
                                onTap: () => Navigator.of(ctx).pop(v),
                              ),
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
      ),
    );
    if (!mounted) return;
    if (picked != null) {
      // 先落本地（子表关掉前那一帧勾号就是新值），再交回宿主。
      setState(() => _speed = picked);
      widget.onPickSpeed?.call(picked);
    }
  }

  /// 简介：一张干净的 IosSheetPlate，深浅主题都走 MeiloSkin.sheetGradient，
  /// 正文用 MeiloSkin.text(_dark)，绝不会出现浅色白底白字。
  Future<void> _openIntro() async {
    final intro = widget.bookIntro;
    if (intro == null) return;
    await showIosModalSheet<void>(
      context: context,
      // 统一走 showIosModalSheet：320ms 上 / 260ms 下的 iOS 抽屉节奏，
    // 底色与圆角交给 IosSheetPlate，不再叠一层 Material 白面。
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
        child: IosSheetPlate(
          dark: _dark,
          child: SafeArea(
            top: false,
            child: Theme(
              data: sheetTheme(_dark),
              child: Column(
                key: const ValueKey<String>('more-intro-sheet'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  IosSheetGrip(dark: _dark),
                  SizedBox(
                    height: 44,
                    child: Center(
                      child: Text(
                        '简介',
                        style: MeiloType.style(
                          size: 17,
                          weight: FontWeight.w600,
                          color: MeiloSkin.text(_dark),
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                      child: Text(
                        intro,
                        style: MeiloType.style(
                          size: 15,
                          weight: FontWeight.w400,
                          color: MeiloSkin.text(_dark),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar(bool editing) {
    final ink = MeiloSkin.text(_dark);
    if (editing) {
      return SizedBox(
        height: 44,
        child: Row(
          children: [
            _ToolbarButton(
              label: '取消',
              color: MeiloSkin.sub(_dark),
              onTap: _cancelReorder,
            ),
            Expanded(
              child: Center(
                child: Text(
                  '调整顺序',
                  style: MeiloType.style(
                    size: 16,
                    weight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
            ),
            _ToolbarButton(label: '完成', color: _ink, onTap: _commitReorder),
          ],
        ),
      );
    }
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 76),
          Expanded(
            child: Center(
              child: Text(
                '更多操作',
                style: MeiloType.style(
                  size: 17,
                  weight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ),
          ),
          _sortMenu(),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _sortMenu() {
    final items = <PopupMenuEntry<String>>[
      for (final o in MoreSortOrder.values)
        PopupMenuItem<String>(
          value: o.id,
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  o.label,
                  style: MeiloType.style(
                    size: 15,
                    weight: FontWeight.w400,
                    color: MeiloSkin.text(_dark),
                  ),
                ),
              ),
              if (o == _sort) Icon(AppIcons.check, size: 17, color: _ink),
            ],
          ),
        ),
      const PopupMenuDivider(height: IosKit.hairline),
      PopupMenuItem<String>(
        value: 'reorder',
        height: 44,
        child: Text(
          '调整顺序',
          style: MeiloType.style(
            size: 15,
            weight: FontWeight.w400,
            color: MeiloSkin.text(_dark),
          ),
        ),
      ),
    ];
    return PopupMenuButton<String>(
      tooltip: '排序方式',
      padding: EdgeInsets.zero,
      color: MeiloSkin.elevated(_dark),
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      itemBuilder: (_) => items,
      onSelected: (value) {
        if (value == 'reorder') {
          _beginReorder();
          return;
        }
        _applySort(MoreSortOrder.parse(value));
      },
      child: SizedBox(
        width: 44,
        height: 44,
        child: Icon(AppIcons.swapVert, size: 20, color: _ink),
      ),
    );
  }

  Widget _list(List<MoreAction> order) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: IosGroupedCard(
        dark: _dark,
        dividerInset: IosKit.dividerTextInset,
        children: [for (final a in order) _row(a)],
      ),
    );
  }

  Widget _row(MoreAction a) {
    final enabled = _canRun(a);
    final liked = a == MoreAction.favorite && widget.liked;
    final icon = a == MoreAction.favorite
        ? (liked ? AppIcons.favoriteFilled : AppIcons.favorite)
        : a.icon;
    final label = a == MoreAction.favorite ? (liked ? '取消收藏' : '收藏') : a.label;
    final sub = a == MoreAction.source ? widget.sourceLabel : '';
    final detail = a == MoreAction.sleep ? widget.sleepLabel : null;
    return IosListRow(
      key: ValueKey<String>('more-${a.id}'),
      enabled: enabled,
      leading: IosIconTile(icon: icon, color: _ink),
      title: label,
      subtitle: sub.isEmpty ? null : sub,
      trailing: _trailing(detail),
      onTap: enabled ? () => _pick(a) : null,
    );
  }

  Widget _trailing(String? detail) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (detail != null) ...[
          Text(
            detail,
            style: MeiloType.style(
              size: 15,
              weight: FontWeight.w400,
              color: MeiloSkin.sub(_dark),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Icon(AppIcons.chevronRight, size: 18, color: _chevronInk),
      ],
    );
  }

  Widget _reorderList(List<MoreAction> draft) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: IosGroupedCard(
        dark: _dark,
        dividerInset: IosKit.dividerTextInset,
        children: [
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: draft.length,
            // onReorderItem 已经把「移除后位移」算进 newIndex 了（老 onReorder
            // 要自己减一，新版不用），所以这里直接按 to 插入。
            onReorderItem: (from, to) {
              setState(() {
                final moved = draft.removeAt(from);
                draft.insert(to, moved);
              });
            },
            // 发丝线靠 IosGroupedCard 在「多个 children 之间」画，而编辑态整个
            // 列表是它唯一的 child —— 线得自己在行尾补一根，否则一进编辑态
            // 七行连成一片，看着像换了张卡（实机对比时一眼就看出来了）。
            itemBuilder: (context, i) {
              final a = draft[i];
              return Column(
                key: ValueKey<String>('reorder-${a.id}'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  IosListRow(
                    leading: IosIconTile(icon: a.icon, color: _ink),
                    title: a.label,
                    trailing: ReorderableDragStartListener(
                      index: i,
                      child: Icon(
                        AppIcons.dragHandle,
                        size: 20,
                        color: _chevronInk,
                      ),
                    ),
                  ),
                  if (i < draft.length - 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: IosKit.dividerTextInset,
                      ),
                      child: SizedBox(
                        height: IosKit.hairline,
                        child: ColoredBox(color: MeiloSkin.hairline(_dark)),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 四宫格里的单枚圆角方块：图标在上、小字在下。
class _QuickTile extends StatelessWidget {
  const _QuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.dark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool dark;

  /// null = 这个动作当前没有落地实现：方块照常占位但整颗压淡、点不动。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Pressable(
        onTap: onTap,
        builder: (context, pressed) => AnimatedOpacity(
          opacity: !enabled ? 0.45 : (pressed ? 0.6 : 1),
          duration: const Duration(milliseconds: 90),
          child: Container(
            // 46 → 至少 48：Apple 的最小可点尺寸。文字区加 1.3× 字号时
            // 11sp→14.3sp，46 高的方块会把下沿顶出去（Column 溢出）。
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
              color: IosSheetPlate.cardColor(context, dark),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: IosSheetPlate.cardDividerColor(context, dark),
                width: 0.5,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: MeiloSkin.text(dark)),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    label,
                    // 四颗等分一行，360dp 屏上每颗只有 ~78dp：大字号下
                    // 「分享歌词」「查看艺人」会折成两行把方块顶破。
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: MeiloType.style(
                      size: 11,
                      weight: FontWeight.w600,
                      color: MeiloSkin.text(dark),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部快捷胶囊：圆角 12dp、图标 + 小字，视觉重量低于下面的分组列表。
class _QuickPill extends StatelessWidget {
  const _QuickPill({
    super.key,
    required this.icon,
    required this.label,
    required this.dark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        onTap: onTap,
        builder: (context, pressed) => AnimatedOpacity(
          opacity: pressed ? 0.6 : 1,
          duration: const Duration(milliseconds: 90),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: IosSheetPlate.cardColor(context, dark),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: IosSheetPlate.cardDividerColor(context, dark),
                width: 0.5,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: MeiloSkin.text(dark)),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: MeiloType.style(
                    size: 12,
                    weight: FontWeight.w600,
                    color: MeiloSkin.text(dark),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 76,
        height: 44,
        child: Center(
          child: Text(
            label,
            style: MeiloType.style(
              size: 15,
              weight: FontWeight.w500,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开「歌曲信息」表：左标签右值，一行一条。
///
/// 单独一张表而不是塞回「更多操作」里：MeiloX 也是把 SongInfo 当成另一层
/// overlay。表里的值全部来自当前播放对象，没有就写「—」，不编。
Future<void> showSongInfoSheet({
  required BuildContext context,
  required bool dark,
  required Map<String, String> rows,
  VoidCallback? onOpenCredits,
}) {
  return showIosModalSheet<void>(
    context: context,
    // 统一走 showIosModalSheet：320ms 上 / 260ms 下的 iOS 抽屉节奏，
  // 底色与圆角交给 IosSheetPlate，不再叠一层 Material 白面。
    barrierColor: Colors.black.withValues(alpha: 0.35),
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Theme(
            data: sheetTheme(dark),
            child: SongInfoSheet(
              dark: dark,
              rows: rows,
              onOpenCredits: onOpenCredits,
            ),
          ),
        ),
      ),
    ),
  );
}

class SongInfoSheet extends StatelessWidget {
  const SongInfoSheet({
    super.key,
    required this.dark,
    required this.rows,
    this.onOpenCredits,
  });

  final bool dark;
  final Map<String, String> rows;

  /// 非空时在信息卡底部多放一行「查看制作人员」；缺省为 null，原有调用与
  /// 测试看到的仍是一张只有 rows 的表，一行不多。
  final VoidCallback? onOpenCredits;

  @override
  Widget build(BuildContext context) {
    final labelInk = MeiloSkin.sub(dark);
    final valueInk = MeiloSkin.text(dark);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSheetGrip(dark: dark),
        SizedBox(
          height: 44,
          child: Center(
            child: Text(
              '歌曲信息',
              style: MeiloType.style(
                size: 17,
                weight: FontWeight.w600,
                color: valueInk,
              ),
            ),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                IosGroupedCard(
                  dark: dark,
                  dividerInset: 0,
                  children: [
                    for (final entry in rows.entries)
                      Padding(
                        key: ValueKey<String>('info-${entry.key}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 13,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 76,
                              child: Text(
                                entry.key,
                                style: MeiloType.style(
                                  size: 15,
                                  weight: FontWeight.w400,
                                  color: labelInk,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                entry.value.isEmpty ? '—' : entry.value,
                                textAlign: TextAlign.right,
                                style: MeiloType.style(
                                  size: 15,
                                  weight: FontWeight.w400,
                                  color: valueInk,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (onOpenCredits != null) ...[
                  const SizedBox(height: 12),
                  _CreditsRow(dark: dark, onTap: onOpenCredits!),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 信息卡底部的 Apple Music 入口：左边人形图标 + 文案，右边 chevron。
class _CreditsRow extends StatelessWidget {
  const _CreditsRow({required this.dark, required this.onTap});

  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '查看制作人员',
      child: Pressable(
        key: const ValueKey('song-info-credits-btn'),
        onTap: () {
          // 先关掉信息表，再让宿主打开制作人员表 —— 两张表叠在一起会挡住返回。
          Navigator.of(context).pop();
          onTap();
        },
        builder: (context, pressed) => AnimatedOpacity(
          opacity: pressed ? 0.6 : 1,
          duration: const Duration(milliseconds: 90),
          child: Container(
            decoration: BoxDecoration(
              color: IosSheetPlate.cardColor(context, dark),
              borderRadius: BorderRadius.circular(IosKit.cardRadius),
            ),
            child: IosListRow(
              leading: IosIconTile(
                icon: AppIcons.account,
                color: MeiloSkin.text(dark),
              ),
              title: '查看制作人员',
              trailing: Icon(
                AppIcons.chevronRight,
                size: 18,
                color: MeiloSkin.faint(dark),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
