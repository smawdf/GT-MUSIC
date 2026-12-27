// Apple Music / MeiloX 风格的待播队列页组件。

import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import 'ios/nav.dart';
import '../core/am_layout.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../models.dart';
import '../music_platform.dart';
import '../player.dart';
import '../queue.dart';
import '../state.dart';
import 'common.dart';
import 'ios/context_menu.dart'
    show IosContextAction, IosContextPreviewCard, showIosContextMenu;
import 'marquee_text.dart';
import 'tap_pop.dart';
import 'toast.dart';

/// 从曲库里挑出「无限播放」可续播的相似歌曲。
///
/// 纯函数，方便单测锁边界：
/// * 只认音乐单曲（`total <= 1` 且首集 rid 能反查到音乐平台）；
/// * 已在 [queue.items] 里的、已在 [dismissed] 里的都不再推荐；
/// * 当前曲同歌手优先，其余随后；每组内保持曲库顺序，稳定可预期。
List<BookAudio> buildAutoPlayPreviewSongs(
  AppState state,
  PlayQueue queue, {
  int limit = 5,
  Set<String> dismissed = const <String>{},
}) {
  if (limit <= 0) return const <BookAudio>[];
  final inQueue = queue.items.map((e) => e.bookId).toSet();
  final current = queue.current;
  final currentArtist = current == null
      ? ''
      : (state.db[current.bookId]?.artist ?? '').trim();

  final sameArtist = <BookAudio>[];
  final others = <BookAudio>[];
  for (final book in state.db.values) {
    if (inQueue.contains(book.id) || dismissed.contains(book.id)) continue;
    if (book.total > 1 || book.episodes.isEmpty) continue;
    final firstRid = book.episodes.first.rid;
    if (MusicPlatform.fromRid(firstRid) == null) continue;
    if (currentArtist.isNotEmpty && book.artist.trim() == currentArtist) {
      sameArtist.add(book);
    } else {
      others.add(book);
    }
  }
  final picked = <BookAudio>[...sameArtist, ...others];
  if (picked.length <= limit) return picked;
  return picked.sublist(0, limit);
}

/// MeiloX 对齐的可复用音乐待播队列视图。
///
/// 视觉与交互规范严格对齐 MeiloX `PlayerQueuePage.kt`：
/// 1. 当前曲头部槽位（68dp 高，左侧预留 68dp 封面位，文字带 coverSlot68）；
/// 2. [onHeaderOffsetChanged] 上报头部相对视口顶部的 signed offset，供父级在
///    `(x: 28.5, y: headerTop + offset)` 绘制共享封面。注意它不是「负的滚动量」：
///    历史区插在 header 之上以后，滚动量为 0 时 header 其实在 `headerTop + 历史高度`
///    的位置，所以上报 `历史高度 − 滚动量`（初始为历史区高度，向上滑到历史区滚出
///    屏幕顶端时归零）；
/// 3. 模式控制排（36dp 高度胶囊按钮：随机播放、循环模式切换）；
/// 4. 即将播放与历史播放分组（当前项存在时按索引清晰切分当前/待播/已播）；
/// 5. 待播列表拖拽重排（基于 [PlayQueue.move] 并精确映射下标）；
/// 6. 点击切歌（支持 [player]、[onPlayItem] 与 [PlayQueue.commitTo]）；
/// 7. 安全删除：清空待播按钮（[PlayQueue.clearUpcoming]）与非当前项侧滑移除（[PlayQueue.removeAt]）；
/// 8. 优雅的空队列与空待播状态呈现。
class MusicQueuePage extends StatefulWidget {
  const MusicQueuePage({
    super.key,
    required this.state,
    this.player,
    this.onPlayItem,
    this.currentHeader,
    this.headerBuilder,
    this.revealCurrentOnOpen = false,
    this.revealSignal,
    this.onHeaderOffsetChanged,
    this.queueTitle,
    this.onOpenEpisodes,
    this.dark = true,
    this.tracking = 0.0,
    this.accent,
    this.palette,
    this.padding,
    this.scrollController,
  });

  /// 应用全局状态（提供 [state.queue] 及曲目元数据）。
  final AppState state;

  /// 播放服务（点击曲目时调用 [PlayerService.playQueueItem]）。
  final PlayerService? player;

  /// 自定义切歌回调（若提供则优先于 [player]）。
  final ValueChanged<QueueItem>? onPlayItem;

  /// 顶层传入的正在播放卡片插槽（固定高度 68dp，左侧预留 68dp 封面位）。
  final Widget? currentHeader;

  /// 带有当前滚动 offset 参数的 header 构造器，用于共享封面透明度交接。
  final Widget Function(BuildContext context, double offset)? headerBuilder;

  /// 打开时是否自动把「正在播放」这一条滚到视口顶部。
  ///
  /// 队列按时间轴排「已播放 → 当前 → 待播」，历史多了之后如果从 0 偏移
  /// 打开，用户先看到的是一大段已播放，当前集还在屏外。播放页打开待播清单
  /// 时必须落在当前这一条；独立预览/测试保持 false。
  final bool revealCurrentOnOpen;

  /// 每次父级打开队列时 bump 一次，让已经建好的页面重新滚到当前曲。
  final Listenable? revealSignal;

  /// 队列头部相对视口顶部的 signed 位移（初始 0.0，列表上滑时为负值）。
  final ValueChanged<double>? onHeaderOffsetChanged;

  /// 队列来源标题（如「来自 歌单」）。
  final String? queueTitle;

  /// 「选集」入口（多回目书 / B 站合集才有）：队列里已经是整本回目，
  /// 这张表补的是列表本身给不了的能力 —— 下载整本、已缓存角标、正倒序。
  /// 为空 = 不摆这一项（纯歌曲队列）。
  final VoidCallback? onOpenEpisodes;

  /// 是否为深色模式。
  final bool dark;

  /// 字间距微调。
  final double tracking;

  /// 强调色（为空时取当前皮肤强调色）。
  final Color? accent;

  /// 封面提取色板（未指定时尝试从当前曲目元数据读取）。
  final CoverPalette? palette;

  /// 列表内边距（默认底部预留 56dp，避开播放控制条）。
  final EdgeInsets? padding;

  /// 外部传入的滚动控制器。
  final ScrollController? scrollController;

  @override
  State<MusicQueuePage> createState() => _MusicQueuePageState();
}

class _MusicQueuePageState extends State<MusicQueuePage>
    with SingleTickerProviderStateMixin {
  ScrollController? _internalScrollController;
  double _lastHeaderOffset = 0.0;

  /// 用户点 ✕ 手动划掉的自动播放候选，不再出现在预览里。
  final Set<String> _dismissedAutoPlay = <String>{};

  /// 历史区（「已播放 · N 首」那一块）的实测高度，用来把 header 的真实位移算对。
  /// 由 [MeasureSize] 在布局后回报；初始 0（没有历史时它就是 0）。
  double _historyHeight = 0.0;

  /// 模式控制排是否已滚出视口顶部 —— 决定吸顶条是否出现。
  bool _showStickyControls = false;

  /// 模式控制排 + 「即将播放」标题行 + 底缝的实测高度。
  /// 未量出前按常规单行（36 + 12 + 44 + 12 = 104）兜底，由 MeasureSize
  /// 在原位与吸顶两态持续同步，保证交接零跳动且遮罩严丝合缝。
  double _controlsBlockHeight = 104.0;

  /// 吸顶栏里的「待播 / 历史」切换。默认待播，既有界面逐像素不变。
  bool _showHistory = false;

  bool _initialRevealDone = false;
  bool _revealInFlight = false;
  int _revealToken = 0;
  bool _isReordering = false;
  bool _isSnapping = false;
  bool _userSettlePending = false;
  double _gestureStartOffset = 0;

  /// 历史区虚拟窗口（仅 historyItems.length > 24 时启用）。按 4 行步进量化，
  /// 普通滚动只有跨步才 setState；进入下方待播区后窗口不再变化。
  int _historyWindowStart = 0;
  int _historyWindowEnd = 0;

  ScrollController get _scrollController =>
      widget.scrollController ??
      (_internalScrollController ??= ScrollController());

  AppState get _s => widget.state;
  PlayQueue get _q => _s.queue;

  /// 当前这本是不是多回目（有声书 / B 站合集）：列表标题的单位要用「回」
  /// 而不是「首」，否则 300 回的书会写成「即将播放 · 299 首」。
  bool get _multiEpisode => _s.totalOf(_s.bookId) > 1;

  /// 当前播的确实是音乐单曲（非多回目、rid 能反查到音乐平台）。
  /// 只有这种情形才显示「无限播放已开启 · 播完自动续播相似歌曲」，
  /// 多集有声书 / B 站合集即使开了 autoPlay 也不会续播相似歌曲。
  bool get _currentIsMusicSingle {
    final item = _q.current;
    if (item == null) return true;
    final bookId = item.bookId;
    final epIndex = item.epIndex;
    final total = _s.totalOf(bookId);
    if (total > 1) return false;
    final rid = _s.episode(bookId, epIndex)?.rid ?? '';
    return MusicPlatform.fromRid(rid) != null;
  }

  /// 切「播放历史」时把上报的 header 位移平滑推到 [_hiddenHeaderOffset] 的
  /// 那一小段过渡：父级的共享封面是按 offset 算位置与 alpha 的，一次性跳变
  /// 会让它凭空消失。
  late final AnimationController _headerFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(_onHeaderFadeTick);

  double _headerFadeFrom = 0;
  double _headerFadeTo = 0;

  /// 「历史视图下把左上角共享封面推到多高」。给足够大的负值：父级按
  /// offset 裁出可见高度，-168 直接把它移出视口顶端（alpha → 0）。
  static const double _hiddenHeaderOffset = -(AmLayout.lyricHeaderSize + 100);

  void _onHeaderFadeTick() {
    if (!mounted) return;
    final t = Curves.easeOutCubic.transform(_headerFade.value);
    final v = _headerFadeFrom + (_headerFadeTo - _headerFadeFrom) * t;
    _lastHeaderOffset = v;
    widget.onHeaderOffsetChanged?.call(v);
  }

  void _animateHeaderTo(double to) {
    _headerFade.stop();
    if (mounted && Motion.reduced(context)) {
      _headerFadeFrom = to;
      _headerFadeTo = to;
      _lastHeaderOffset = to;
      widget.onHeaderOffsetChanged?.call(to);
      return;
    }
    _headerFadeFrom = _lastHeaderOffset;
    _headerFadeTo = to;
    _headerFade.forward(from: 0);
  }

  @override
  void initState() {
    super.initState();
    _s.structuralChanges.addListener(_onStateChanged);
    _q.addListener(_onQueueChanged);
    _scrollController.addListener(_onScroll);
    widget.revealSignal?.addListener(_onRevealSignal);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _lastHeaderOffset = 0.0;
        widget.onHeaderOffsetChanged?.call(0.0);
        // 历史区量到高度后要立刻改报一次，否则父级的共享封面会停在上沿。
        _publishHeaderOffset();
        _revealCurrentIfNeeded();
      }
    });
  }

  @override
  void didUpdateWidget(MusicQueuePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.structuralChanges.removeListener(_onStateChanged);
      oldWidget.state.queue.removeListener(_onQueueChanged);
      _s.structuralChanges.addListener(_onStateChanged);
      _q.addListener(_onQueueChanged);
    }
    if (oldWidget.scrollController != widget.scrollController) {
      if (oldWidget.scrollController != null) {
        oldWidget.scrollController!.removeListener(_onScroll);
      } else {
        _internalScrollController?.removeListener(_onScroll);
      }
      if (widget.scrollController != null) {
        widget.scrollController!.addListener(_onScroll);
      } else {
        (_internalScrollController ??= ScrollController()).addListener(
          _onScroll,
        );
      }
    }
    // revealSignal 换了一条（外壳每次打开队列都可能给一个新的 Listenable）：
    // 不在这里换绑，新信号永远叫不动这一页，「每次打开都滚到当前曲」只在
    // 第一次生效。
    if (oldWidget.revealSignal != widget.revealSignal) {
      oldWidget.revealSignal?.removeListener(_onRevealSignal);
      widget.revealSignal?.addListener(_onRevealSignal);
    }
  }

  void _onRevealSignal() {
    if (!widget.revealCurrentOnOpen) return;
    _initialRevealDone = false;
    _revealInFlight = false;
    // 作废上一次还没跑的 reveal 回调（父级连续打开两次队列时）。
    _revealToken++;
    _revealCurrentIfNeeded();
  }

  @override
  void dispose() {
    widget.revealSignal?.removeListener(_onRevealSignal);
    _s.structuralChanges.removeListener(_onStateChanged);
    _q.removeListener(_onQueueChanged);
    if (widget.scrollController != null) {
      widget.scrollController!.removeListener(_onScroll);
    } else {
      _internalScrollController?.removeListener(_onScroll);
    }
    _internalScrollController?.dispose();
    _headerFade.dispose();
    // 不在 dispose 回调 onHeaderOffsetChanged，避免父级 ValueNotifier 先于本组件销毁引发异常。
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  void _onQueueChanged() {
    if (!mounted) return;
    if ((_q.items.isEmpty || _q.orderPosition <= 0) && _historyHeight != 0.0) {
      _historyHeight = 0.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _publishHeaderOffset();
        _syncStickyControls();
        _revealCurrentIfNeeded();
      });
    }
    setState(() {});
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    _publishHeaderOffset();
    _syncStickyControls();
    _syncHistoryWindow();
  }

  /// 按当前滚动位置刷新历史区可见行窗口；只在窗口量化值变化时重建。
  void _syncHistoryWindow() {
    final ctx = _historyWindowContext;
    if (ctx == null) return;
    final (start, end) = _historyWindow(ctx.$1, ctx.$2, ctx.$3);
    if (start == _historyWindowStart && end == _historyWindowEnd) return;
    if (!mounted) return;
    setState(() {
      _historyWindowStart = start;
      _historyWindowEnd = end;
    });
  }

  /// 记录最近一次 build 里的历史行数 / reveal 配置，供滚动回调计算窗口。
  (int, bool, double)? _historyWindowContext;

  /// 可见窗口：上下各留 6 行缓冲，起点按 4 行步进向下取整。
  (int, int) _historyWindow(int count, bool revealCurrent, double fallbackHeight) {
    if (count <= 24) return (0, count);
    final rowH = AmLayout.queueRowHeight;
    final offset = _scrollController.hasClients
        ? _scrollController.offset
        : (revealCurrent ? count * rowH : 0.0);
    final viewport = _scrollController.hasClients &&
            _scrollController.position.hasViewportDimension
        ? _scrollController.position.viewportDimension
        : fallbackHeight;
    final first = (offset / rowH).floor() - 6;
    final last = ((offset + (viewport > 0 ? viewport : 600)) / rowH).ceil() + 6;
    // 步进 4：起点向下取到 4 的倍数，终点向上取到 4 的倍数，减少 setState。
    var start = (first > 0 ? first : 0) ~/ 4 * 4;
    if (start > count) start = count;
    var end = ((last + 3) ~/ 4) * 4;
    if (end > count) end = count;
    if (end < start) end = start;
    return (start, end);
  }

  /// 控制排（含「即将播放」标题行）滚到视口顶部时切到吸顶态。
  ///
  /// 吸顶玻璃从视口顶端开始绘制，所以要等当前曲头部完整滚出：
  /// 「顶部内边距 + 历史区高度 + 68dp 当前曲槽 + 16dp 间隔」。
  void _syncStickyControls() {
    if (!_scrollController.hasClients) return;
    final topPad = widget.padding?.top ?? 0.0;
    const currentHeaderEnd = AmLayout.lyricHeaderSize + 16;
    final threshold = topPad + _historyHeight + currentHeaderEnd;
    final shouldShow = _scrollController.offset >= threshold;
    if (_showStickyControls != shouldShow && mounted) {
      setState(() => _showStickyControls = shouldShow);
    }
  }

  void _onControlsBlockMeasured(Size size) {
    if ((_controlsBlockHeight - size.height).abs() < 0.5) return;
    _controlsBlockHeight = size.height;
    if (_showStickyControls && mounted) {
      setState(() {});
    }
  }

  /// 首次打开时把当前曲 header 滚到视口顶部（历史区高度就是需要滚过的距离）。
  void _revealCurrentIfNeeded() {
    if (!widget.revealCurrentOnOpen ||
        _initialRevealDone ||
        _revealInFlight ||
        !mounted) {
      return;
    }
    if (!_scrollController.hasClients) return;
    if (_historyHeight <= 0) {
      // 没有历史区（当前就是第一条）才收工；否则等 MeasureSize 报高度。
      // 必须看 orderPosition：随机模式下 _index 是 raw 下标，可能是任意值，
      // 拿它判断「是不是第一条」会漏掉真实的历史区高度。
      if (_q.orderPosition <= 0) _initialRevealDone = true;
      return;
    }
    _revealInFlight = true;
    final token = ++_revealToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (token != _revealToken) return;
      _revealInFlight = false;
      if (!mounted || !_scrollController.hasClients) return;
      final target = _historyHeight.clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );
      if ((_scrollController.offset - target).abs() > 0.5) {
        _scrollController.jumpTo(target);
      }
      // 定位完成之后才允许往外报真实位移：这一帧之前报出去的是「历史区把
      // header 顶下去」的那个值，父级会据此把播放页顶部封面和标题向下拽一
      // 大段，下一帧又弹回 0（首帧猛拽一下再弹回）。修法是这段时间只报 0.0。
      _initialRevealDone = true;
      _publishHeaderOffset();
      _syncStickyControls();
    });
  }

  /// 首次定位是否还没完成 —— 完成前一律对外报 0，见 [_publishHeaderOffset]。
  bool get _revealPending => widget.revealCurrentOnOpen && !_initialRevealDone;

  void _publishHeaderOffset() {
    if (!_scrollController.hasClients) return;
    // 过渡动画正跑着：这一帧的「真值」没有意义（历史视图里根本没有滚动），
    // 交给 [_onHeaderFadeTick] 报，别在这里把曲线打断。
    if (_headerFade.isAnimating) return;
    // 首次定位（`revealCurrentOnOpen`）还没落位：保持 0.0，别把父级的共享封面
    // 和标题先向下拽一大段再弹回来。
    if (_revealPending) {
      if (_lastHeaderOffset != 0.0) {
        _lastHeaderOffset = 0.0;
        widget.onHeaderOffsetChanged?.call(0.0);
      }
      return;
    }
    // 历史区在 header 之上，所以 header 的真实位移是「历史高度 − 滚动量」：
    // 滚动量为 0 时它被历史区顶下去一整段，历史区滚出屏幕顶端时才回到 0。
    final offset = _historyHeight - _scrollController.offset;
    if ((_lastHeaderOffset - offset).abs() > 0.001) {
      _lastHeaderOffset = offset;
      widget.onHeaderOffsetChanged?.call(offset);
    }
  }

  void _settleHeader() {
    if (!mounted ||
        _isReordering ||
        _isSnapping ||
        !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (position.maxScrollExtent <= 0) return;

    // MeiloX collapses the 68dp cover plus its 16dp trailing gap.
    //
    // 吸附区间锚定在**队列头部真实的位置**上：历史区（已播放 · N 首）在
    // header 之上，把 header 顶下去 `_historyHeight`。早先按 [0, headerSlot]
    // 判吸附，有历史时一滚就被拉回 0 —— 共享封面会从历史区中间窜出来，视觉
    // 上像「滚到一半自己弹回去」。
    const headerSlot = AmLayout.lyricHeaderSize + 16;
    final topPad = widget.padding?.top ?? 0.0;
    final current = position.pixels;
    final headerTop = topPad + _historyHeight;
    final headerEnd = headerTop + headerSlot;
    if (current <= headerTop || current >= headerEnd) return;
    final collapsePoint = headerTop + headerSlot * 0.5;
    final travel = current - _gestureStartOffset;
    final collapse = travel >= 8 || (travel > -8 && current >= collapsePoint);
    final target = !collapse
        ? headerTop.clamp(0.0, position.maxScrollExtent)
        : headerEnd.clamp(0.0, position.maxScrollExtent);
    if ((current - target).abs() < 0.5) return;

    _isSnapping = true;
    _scrollController
        .animateTo(
          target,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isSnapping = false;
          if (mounted) _publishHeaderOffset();
        });
  }

  Color _resolveAccent(BuildContext context) {
    if (widget.accent != null) return widget.accent!;
    final palette = widget.palette ?? _s.book(_s.bookId)?.palette;
    if (palette != null) {
      return MeiloSkin.accent(context, palette.accent);
    }
    return widget.dark ? const Color(0xFFFA586A) : const Color(0xFFE82845);
  }

  void _playItem(QueueItem item) {
    if (widget.onPlayItem != null) {
      widget.onPlayItem!(item);
    } else if (widget.player != null) {
      widget.player!.playQueueItem(item);
    } else {
      _q.commitTo(item);
    }
  }

  /// 播放顺序里的视觉下标 → raw `_q.items` 下标。
  ///
  /// 随机播放时两者不是一回事：`playOrder` 是打乱后的顺序，把它当 raw 下标拿去
  /// `removeAt` / `move` 会删错歌，落在末尾还会越界（Dismissible 直接抛异常）。
  int _rawIndexOf(
    QueueItem item, {
    Map<QueueItem, int>? identityIndex,
  }) {
    final exact = identityIndex?[item] ??
        _q.items.indexWhere((x) => identical(x, item));
    if (exact >= 0) return exact;
    return _q.items.indexOf(item);
  }

  bool _removeItem(QueueItem item, [int? preferredIndex]) {
    final idx = preferredIndex ?? _rawIndexOf(item);
    if (idx >= 0 && idx < _q.items.length && idx != _q.index) {
      _q.removeAt(idx);
      return true;
    }
    return false;
  }

  /// 长按一行 → 贴着这一行弹出条目菜单（MeiloX PlayerQueuePage.kt:1214
  /// 的 openEntryMenu(key, bounds)：锚点是行的 window 矩形，菜单从行左侧
  /// 下方展开，单项「移除」destructive；队列只剩一首时上游是 Toast 拒绝）。
  Future<void> _showRowMenu(
    BuildContext rowContext,
    QueueItem item,
  ) async {
    final box = rowContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    if (_q.items.length <= 1) {
      showToast('队列里只剩这一首了');
      return;
    }
    final title = _s.book(item.bookId)?.title ?? _s.metaOf(item.bookId).title;
    await showIosContextMenu(
      context: context,
      dark: widget.dark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: widget.dark,
        coverUrl: _s.book(item.bookId)?.cover ?? '',
        title: title.isEmpty ? '未知曲目' : title,
        subtitle: _s.book(item.bookId)?.artist ?? _s.metaOf(item.bookId).artist,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '立即播放',
          icon: AppIcons.play,
          onTap: () => _playItem(item),
        ),
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.queue,
          onTap: () => _q.insertNext(item),
        ),
        IosContextAction(
          label: '移除',
          icon: AppIcons.delete,
          destructive: true,
          onTap: () {
            if (_removeItem(item, _rawIndexOf(item))) {
              showToast('已移出队列');
            }
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = _resolveAccent(context);
    final items = _q.items;
    final currentIndex = _q.index;
    final hasValidCurrent =
        currentIndex >= 0 && currentIndex < items.length && items.isNotEmpty;
    final currentItem = hasValidCurrent ? items[currentIndex] : null;

    // 随机模式下播放顺序由 _q.playOrder 决定：直接按 raw index 切片会在
    // shuffle 命中末尾时变成空表。显示顺序 = 实际播放顺序，索引再映射回 raw
    // 供 removeAt / move 使用。
    final displayOrder = _q.shuffle ? _q.playOrder : items;
    // 随机模式下视觉顺序与 raw 下标不一致：一次性建身份映射，让这一帧里
    // 每一行拿到的 raw 下标都是 O(1)。非随机模式下行本身就是 raw 切片，
    // 用算术即可，连 map 都不用建。
    final Map<QueueItem, int>? identityIndex = _q.shuffle
        ? Map<QueueItem, int>.identity()
        : null;
    if (identityIndex != null) {
      for (var i = 0; i < items.length; i++) {
        identityIndex[items[i]] = i;
      }
    }
    final displayPos = _q.orderPosition;
    final historyItems = hasValidCurrent && displayPos > 0
        ? displayOrder.sublist(0, displayPos)
        : const <QueueItem>[];
    if (historyItems.isEmpty && _historyHeight != 0.0) {
      _historyHeight = 0.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _publishHeaderOffset();
        _syncStickyControls();
        _revealCurrentIfNeeded();
      });
    }
    final upcomingItems = hasValidCurrent && displayPos + 1 < displayOrder.length
        ? displayOrder.sublist(displayPos + 1)
        : (hasValidCurrent ? <QueueItem>[] : displayOrder);

    final contentPadding = widget.padding ?? const EdgeInsets.only(bottom: 56);

    if (_showHistory) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildBrowseControls(context, accent),
          Expanded(child: _buildBrowseHistory(context)),
        ],
      );
    }

    return Stack(
      children: [
        _TopEdgeFadeMask(
          maskHeight: _showStickyControls ? _controlsBlockHeight : 0.0,
          fadeSpan: 12.0,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth == 0) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _userSettlePending = true;
                  _gestureStartOffset = notification.metrics.pixels;
                } else if (notification is ScrollEndNotification &&
                    _userSettlePending) {
                  _userSettlePending = false;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _settleHeader();
                  });
                }
              }
              return false;
            },
            child: ReorderableListView.builder(
              scrollController: _scrollController,
              buildDefaultDragHandles: false,
              padding: contentPadding,
              proxyDecorator: (child, index, animation) =>
                  _buildProxyDecorator(child, animation),
              onReorderStart: (_) => _isReordering = true,
              onReorderEnd: (_) {
                _isReordering = false;
                _settleHeader();
              },
              // 已播放区在「当前曲 header」之前，与上游 MeiloX 一致：
              // `PlayerQueuePage.kt:705-720` 把 history 行排在 current header 之前
              // （`currentHeaderIndex = historyEntries.size + ...`），整条队列是一条
              // 从上到下「听过 → 在听 → 待播」的时间轴。此前我们把历史挂在 footer，
              // 读起来是「待播之后又冒出一段已播放」，方向是反的。
              header: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (historyItems.isNotEmpty)
                    MeasureSize(
                      onChange: (size) {
                        if ((_historyHeight - size.height).abs() < 0.5) return;
                        _historyHeight = size.height;
                        _publishHeaderOffset();
                        _syncStickyControls();
                        _revealCurrentIfNeeded();
                      },
                      child: _buildHistorySection(
                        context: context,
                        historyItems: historyItems,
                        accent: accent,
                        identityIndex: identityIndex,
                      ),
                    ),
                  _buildHeader(
                    context: context,
                    currentItem: currentItem,
                    upcomingCount: upcomingItems.length,
                    accent: accent,
                    isEmpty: items.isEmpty,
                  ),
                ],
              ),
              itemCount: upcomingItems.length,
              onReorderItem: (from, to) {
                if (_q.shuffle) return; // 随机播放顺序由 shuffle 自身维护，禁止手动重排
                final startIndex = hasValidCurrent ? currentIndex + 1 : 0;
                final actualFrom = startIndex + from;
                final actualTo = startIndex + to;
                _q.move(actualFrom, actualTo);
                HapticFeedback.mediumImpact();
              },
              itemBuilder: (context, index) {
                final item = upcomingItems[index];
                final actualIndex = !_q.shuffle
                    ? (hasValidCurrent ? currentIndex + 1 : 0) + index
                    : _rawIndexOf(item, identityIndex: identityIndex);
                return _buildSongRow(
                  context: context,
                  key: ValueKey(
                    'queue_${item.bookId}#${item.epIndex}#$actualIndex',
                  ),
                  item: item,
                  index: index,
                  actualIndex: actualIndex,
                  isCurrent: false,
                  accent: accent,
                  canReorder: !_q.shuffle,
                  identityIndex: identityIndex,
                );
              },
              // 无限播放开启时，在待播列表尾部给一行柔和提示 + 相似歌曲预览。
              footer: _q.autoPlay && _currentIsMusicSingle
                  ? _buildAutoPlayFooter(accent)
                  : null,
            ),
          ),
        ),
        // 吸顶控制条：原地控制排滚出视口后叠加在顶部，保证切随机/循环/无限
        // 播放的手永远够得着；列表顶部由 [_TopEdgeFadeMask] 淡出隐藏，彻底避免
        // 滚动中的曲目文字与吸顶标题互相穿插。
        if (_showStickyControls)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildStickyControls(
              context,
              accent,
              upcomingItems.length,
              items.isEmpty,
            ),
          ),
      ],
    );
  }

  /// AutoPlay 尾部：保留原有「无限播放已开启」提示（键与文案都不动），
  /// 下面挂一张紧凑的「自动播放 · 相似音乐」预览列表。
  Widget _buildAutoPlayFooter(Color accent) {
    final suggestions = buildAutoPlayPreviewSongs(
      _s,
      _q,
      dismissed: _dismissedAutoPlay,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          key: const ValueKey('queue-autoplay-hint'),
          padding: const EdgeInsets.fromLTRB(
            AmLayout.lyricHeaderInset,
            12,
            AmLayout.lyricHeaderInset,
            24,
          ),
          child: Row(
            children: [
              Icon(
                AppIcons.infinity,
                size: 18,
                color: AmColors.faint(widget.dark),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '无限播放已开启 · 播完自动续播相似歌曲',
                  style: MeiloType.style(
                    size: 13,
                    color: AmColors.faint(widget.dark),
                    tracking: widget.tracking,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (suggestions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AmLayout.lyricHeaderInset,
            ),
            child: Text(
              '自动播放 · 相似音乐',
              style: MeiloType.style(
                size: 13,
                weight: FontWeight.w600,
                color: MeiloSkin.sub(widget.dark),
                tracking: widget.tracking,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AmLayout.lyricHeaderInset,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                key: const ValueKey('queue-autoplay-preview-list'),
                // 半透明叠层，不用不透明的 [MeiloSkin.card]：这张预览挂在
                // 队列尾部，卡片底色和上面的行完全一致时读起来像「列表断成
                // 两截」；8% 的墨/白刚好托住圆角又不抢行。
                color: (widget.dark ? Colors.white : Colors.black).withValues(
                  alpha: 0.08,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < suggestions.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 60,
                          color: MeiloSkin.hairline(widget.dark),
                        ),
                      _autoPlayPreviewRow(suggestions[i], accent),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _autoPlayPreviewRow(BookAudio song, Color accent) {
    final ink = MeiloSkin.text(widget.dark);
    final sub = MeiloSkin.sub(widget.dark);
    return Row(
      children: [
        // 整行点：立刻入队并切过去播。
        Expanded(
          child: InkWell(
            onTap: () {
              final item = QueueItem(song.id, 1);
              // 必须先让 song 进入 state.db，_playQueueItem 才能解析到它的 rid；
              // 但绝不能先 setBook —— 那会让 state.bookId 变成新歌，_playQueueItem
              // 看到 same == true 就只重头播旧轨，永远 load 不了这首 AutoPlay 歌。
              _s.adoptRemote(song);
              _q.appendItems([item]);
              _playItem(item);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  CoverArt(
                    url: song.cover,
                    size: 40,
                    radius: 8,
                    placeholderColor: song.palette?.accent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.style(
                            size: 14,
                            weight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeiloType.style(size: 12, color: sub),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // +：只追加到队尾，不切歌。
        IconButton(
          key: ValueKey<String>('queue-autoplay-add-${song.id}'),
          tooltip: '加入队列',
          icon: Icon(AppIcons.add, size: 20, color: accent),
          onPressed: () => _q.appendItems([QueueItem(song.id, 1)]),
        ),
        // ✕：从预览里划掉这一条推荐。
        IconButton(
          key: ValueKey<String>('queue-autoplay-dismiss-${song.id}'),
          tooltip: '不感兴趣',
          icon: Icon(AppIcons.close, size: 18, color: sub),
          onPressed: () => setState(() => _dismissedAutoPlay.add(song.id)),
        ),
      ],
    );
  }

  Widget _buildProxyDecorator(Widget child, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) => Material(
        color: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black38,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            // 拖起来那张卡：抬一档的面颜色，跟着主题走（不再写死 0xFF2C2C2E /
            // 0xFFF2F2F7 —— 换主题时它会留在旧配色里，像贴上去的一块）。
            color: MeiloSkin.elevated(widget.dark),
            borderRadius: BorderRadius.circular(10),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildHeader({
    required BuildContext context,
    required QueueItem? currentItem,
    required int upcomingCount,
    required Color accent,
    required bool isEmpty,
  }) {
    return Column(
      key: const ValueKey('music_queue_header_root'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. 当前曲插槽（固定高度 68dp，左侧预留 68dp 封面位）
        _buildCurrentHeaderSlot(context, currentItem),
        const SizedBox(height: 16),

        // 2. 模式控制排 + 即将播放标题行：
        //    吸顶后由顶层 [_buildStickyControls] 唯一渲染，原地只保留等高占位盒，
        //    避免滚动经过吸顶区时出现两份「即将播放 / 清空待播 / 历史」重影。
        if (_showStickyControls)
          SizedBox(height: _controlsBlockHeight)
        else
          MeasureSize(
            onChange: _onControlsBlockMeasured,
            child: _buildPinnedControlsContent(
              context,
              upcomingCount: upcomingCount,
              isEmpty: isEmpty,
            ),
          ),

        // 3. 若队列为空或无待播时的说明
        if (isEmpty)
          _buildEmptyQueueState()
        else if (upcomingCount == 0)
          _buildEmptyUpcomingState(),
      ],
    );
  }

  Widget _buildCurrentHeaderSlot(BuildContext context, QueueItem? currentItem) {
    if (widget.headerBuilder != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AmLayout.lyricHeaderInset,
        ),
        child: SizedBox(
          height: AmLayout.lyricHeaderSize,
          child: widget.headerBuilder!(context, _lastHeaderOffset),
        ),
      );
    }
    if (widget.currentHeader != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AmLayout.lyricHeaderInset,
        ),
        child: SizedBox(
          height: AmLayout.lyricHeaderSize,
          child: widget.currentHeader!,
        ),
      );
    }
    if (currentItem != null) {
      final book = _s.book(currentItem.bookId);
      final meta = _s.metaOf(currentItem.bookId);
      final title = book?.title ?? meta.title;
      final artist = book?.artist ?? meta.artist;
      final cover = book?.cover ?? '';
      // 多回目（B 站分 P / 有声书）副标给「这一回的名字」，单集歌曲仍是歌手。
      final ep = _s.episode(currentItem.bookId, currentItem.epIndex);
      final epTitle = ep?.displayTitle.trim() ?? '';
      final subtitle =
          (_s.totalOf(currentItem.bookId) > 1 && epTitle.isNotEmpty)
          ? epTitle
          : (artist.isEmpty ? '未知艺人' : artist);

      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AmLayout.lyricHeaderInset,
        ),
        child: SizedBox(
          height: AmLayout.lyricHeaderSize,
          child: Row(
            children: [
              ListenableBuilder(
                listenable: widget.state.structuralChanges,
                builder: (context, _) => PlayingCoverOverlay(
                  isActive: isActiveMusicTrack(
                    widget.state,
                    bookId: currentItem.bookId,
                  ),
                  playing: widget.state.playing,
                  borderRadius: AmLayout.lyricHeaderCorner,
                  child: CoverArt(
                    url: cover,
                    size: AmLayout.lyricHeaderSize,
                    radius: AmLayout.lyricHeaderCorner,
                    placeholderColor: MeiloSkin.placeholder(widget.dark),
                  ),
                ),
              ),
              const SizedBox(width: AmLayout.lyricHeaderGap),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MarqueeText(
                      text: title.isEmpty ? '未知曲目' : title,
                      style: MeiloType.style(
                        size: AmLayout.lyricHeaderTitleSize,
                        weight: FontWeight.w600,
                        color: AmColors.title(widget.dark),
                        tracking: widget.tracking,
                      ),
                    ),
                    const SizedBox(height: 3),
                    MarqueeText(
                      text: subtitle,
                      style: MeiloType.style(
                        size: AmLayout.lyricHeaderArtistSize,
                        color: AmColors.subtitle(widget.dark),
                        tracking: widget.tracking,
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
    return const SizedBox(height: AmLayout.lyricHeaderSize);
  }

  Widget _buildModeControls(BuildContext context) {
    final shuffleActive = _q.shuffle;
    final repeatActive = _q.repeat != RepeatMode.off;

    return Row(
      children: [
        Expanded(
          child: _QueueModeButton(
            dark: widget.dark,
            selected: shuffleActive,
            icon: AppIcons.shuffle,
            label: shuffleActive ? '随机播放 (开启)' : '随机播放 (关闭)',
            onTap: _q.toggleShuffle,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _QueueModeButton(
            dark: widget.dark,
            selected: repeatActive,
            icon: _q.repeat == RepeatMode.one
                ? AppIcons.repeatOne
                : AppIcons.repeat,
            label: repeatModeLabel(_q.repeat),
            onTap: _q.cycleRepeat,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _QueueModeButton(
            key: const ValueKey<String>('queue-autoplay-btn'),
            dark: widget.dark,
            selected: _q.autoPlay,
            icon: AppIcons.infinity,
            label: _q.autoPlay ? '无限播放 (开启)' : '无限播放 (关闭)',
            onTap: _q.toggleAutoPlay,
          ),
        ),
      ],
    );
  }

  /// 模式控制排 + 「即将播放」标题行：原位与吸顶共用同一布局与间距，
  /// 保证越过吸顶阈值时 0dp 跳动、高度严格一致。
  Widget _buildPinnedControlsContent(
    BuildContext context, {
    required int upcomingCount,
    required bool isEmpty,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AmLayout.lyricHeaderInset,
        0,
        AmLayout.lyricHeaderInset,
        12,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildModeControls(context),
          const SizedBox(height: 12),
          _buildUpcomingTitleRow(context, upcomingCount, isEmpty),
        ],
      ),
    );
  }

  /// 吸顶控制条（Sticky Controls）：模式三胶囊 + 「即将播放」标题行。
  ///
  /// 滚动列表本身由 [_TopEdgeFadeMask] 在吸顶栏底缘之前淡出到透明，彻底杜绝
  /// 曲目文字穿透叠加到吸顶标题上；底层柔边模糊不再额外叠黑/白底色（maxTint 0），
  /// 避免在播放页抓手下沿切出一条硬水平色带接缝。
  Widget _buildStickyControls(
    BuildContext context,
    Color accent,
    int upcomingCount,
    bool isEmpty,
  ) {
    final padLeft = widget.padding?.left ?? 0.0;
    final padRight = widget.padding?.right ?? 0.0;
    return Stack(
      key: const ValueKey<String>('queue-sticky-controls'),
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: -10,
          child: IgnorePointer(
            child: IosScrollEdgeBackdrop(
              surfaceKey: const ValueKey<String>('queue-sticky-glass'),
              blurSigma: 18,
              progress: 1.0,
              color: widget.dark ? Colors.black : Colors.white,
              dark: widget.dark,
              maxTint: 0.0,
              featherStart: 0.68,
              featherMid: 0.88,
            ),
          ),
        ),
        // 拦截吸顶栏区域内的指针命中，避免点击标题/空白处误触背后已隐藏的曲目行；
        // 左右外距与列表 contentPadding 对齐，确保横屏带内边距时零横向跳动。
        Listener(
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: EdgeInsets.only(left: padLeft, right: padRight),
            child: MeasureSize(
              onChange: _onControlsBlockMeasured,
              child: _buildPinnedControlsContent(
                context,
                upcomingCount: upcomingCount,
                isEmpty: isEmpty,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 历史视图下的柔边顶栏：只有「播放历史」标题与一键切回待播的胶囊。
  Widget _buildBrowseControls(BuildContext context, Color accent) {
    final padLeft = widget.padding?.left ?? 0.0;
    final padRight = widget.padding?.right ?? 0.0;
    return Stack(
      key: const ValueKey<String>('queue-sticky-controls'),
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: -14,
          child: IgnorePointer(
            child: IosScrollEdgeBackdrop(
              progress: 1.0,
              color: widget.dark ? Colors.black : Colors.white,
              dark: widget.dark,
              maxTint: 0.0,
              featherStart: 0.68,
              featherMid: 0.88,
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            padLeft + AmLayout.lyricHeaderInset,
            10,
            padRight + AmLayout.lyricHeaderInset,
            10,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '播放历史',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: 17,
                    weight: FontWeight.w600,
                    color: AmColors.title(widget.dark),
                    tracking: widget.tracking,
                    tabular: true,
                  ),
                ),
              ),
              _buildHistoryToggle(),
            ],
          ),
        ),
      ],
    );
  }

  /// 「待播 / 播放历史」一键切换胶囊。
  ///
  /// key 固定在 toggle 上供测试与无障碍定位；图标随模式变化，语义标签始终说
  /// 清「点一下会切到哪一边」。
  Widget _buildHistoryToggle() {
    return Semantics(
      button: true,
      label: _showHistory ? '返回待播清单' : '查看播放历史',
      child: Pressable(
        key: const ValueKey<String>('queue-history-toggle'),
        onTap: _toggleHistory,
        builder: (context, pressed) => AnimatedScale(
          scale: pressed ? 0.94 : 1,
          duration: Motion.fast,
          curve: Curves.easeOut,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: (widget.dark ? Colors.white : Colors.black).withValues(
                alpha: _showHistory ? 0.20 : 0.10,
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: (widget.dark ? Colors.white : Colors.black).withValues(
                  alpha: 0.16,
                ),
                width: 0.5,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _showHistory ? AppIcons.queue : AppIcons.history,
                  size: 16,
                  color: AmColors.title(widget.dark),
                ),
                const SizedBox(width: 5),
                Text(
                  _showHistory ? '待播' : '历史',
                  style: MeiloType.style(
                    size: 13,
                    weight: FontWeight.w600,
                    color: AmColors.title(widget.dark),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 「待播 ⇄ 播放历史」切换。
  ///
  /// 两个方向都要和父级的共享封面打招呼：
  ///  - 进历史：历史列表盖住了队列头部，播放页左上那颗 68dp 悬浮封面还停在
  ///    原处，就会压在历史第一行上。上报一个足够大的负 offset，父级按它把
  ///    封面淡出（偏移越小越淡），不再重叠。
  ///  - 回待播：列表在这一帧重建完才重新拥有 scroll controller，所以必须等
  ///    post-frame 再按真实滚动量报一次，把封面放回原位。
  void _toggleHistory() {
    final next = !_showHistory;
    setState(() {
      _showHistory = next;
      // 切换历史/待播视图时先清掉旧的吸顶标志；返回待播后在 post-frame 按
      // 真实滚动偏移重新同步，避免回到顶部后吸顶栏错误压在当前曲头部上。
      _showStickyControls = false;
    });
    if (next) {
      _animateHeaderTo(_hiddenHeaderOffset);
      return;
    }
    // 列表在这一帧重建完才重新拥有 scroll controller，所以必须等 post-frame
    // 再按真实滚动量算 header 的位置，然后平滑推回去。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_scrollController.hasClients) {
        _syncStickyControls();
        _animateHeaderTo(0);
        return;
      }
      if (widget.revealCurrentOnOpen &&
          _historyHeight > 0 &&
          _scrollController.offset < 0.5) {
        final target = _historyHeight.clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        if (target > 0.5) {
          _scrollController.jumpTo(target);
        }
      }
      _syncStickyControls();
      _animateHeaderTo(_historyHeight - _scrollController.offset);
    });
  }

  /// 真正的播放历史（`AppState.history`，最近在前）。
  Widget _buildBrowseHistory(BuildContext context) {
    final entries = _s.history;
    if (entries.isEmpty) {
      return Center(
        key: const ValueKey<String>('queue-history-empty'),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.history,
                size: 40,
                color: AmColors.faint(widget.dark),
              ),
              const SizedBox(height: 12),
              Text(
                '还没有播放历史',
                style: MeiloType.style(
                  size: 16,
                  weight: FontWeight.w600,
                  color: AmColors.title(widget.dark),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '听过的曲目会出现在这里',
                style: MeiloType.style(
                  size: 13,
                  color: AmColors.faint(widget.dark),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      key: const ValueKey<String>('queue-history-list'),
      padding: const EdgeInsets.only(bottom: 56),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final h = entries[index];
        return _buildHistoryRow(h);
      },
    );
  }

  Widget _buildHistoryRow(HistoryEntry h) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AmLayout.lyricHeaderInset - 5,
        vertical: 2,
      ),
      child: Pressable(
        onTap: () {
          final item = QueueItem(h.id, h.ep);
          if (_s.db.containsKey(h.id)) {
            // 历史行点下去必须真的出声：以前只 _s.setBook()，状态写了但播放器
            // 没动，用户看到的是一行高亮、耳朵里还是上一首。
            // [_playItem] 走播放器的队列切歌路径，队列指针与状态一起对齐。
            _playItem(item);
          } else {
            // 本地库还没有这首歌（冷启动后的历史）：不能悄悄什么都不做。
            showToast('「${h.title}」暂不在曲库中，请先搜索后再播放');
          }
        },
        builder: (context, pressed) => AnimatedScale(
          scale: pressed ? 0.98 : 1,
          duration: Motion.fast,
          curve: Curves.easeOut,
          child: InkWell(
            onTap: null,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              constraints: const BoxConstraints(
                minHeight: AmLayout.queueRowHeight,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: pressed
                    ? (widget.dark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.05))
                    : Colors.transparent,
              ),
              child: Row(
                children: [
                  CoverArt(
                    url: h.cover,
                    size: 46,
                    radius: 5,
                    placeholderColor: MeiloSkin.placeholder(widget.dark),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MarqueeText(
                          text: h.title.isEmpty ? '未知曲目' : h.title,
                          style: MeiloType.style(
                            size: 16,
                            lineHeight: 20,
                            color: AmColors.title(widget.dark),
                            tracking: widget.tracking,
                          ),
                        ),
                        if (h.artist.isNotEmpty)
                          MarqueeText(
                            text: h.artist,
                            style: MeiloType.style(
                              size: 13,
                              lineHeight: 17,
                              color: AmColors.subtitle(widget.dark),
                              tracking: widget.tracking,
                            ),
                          ),
                      ],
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

  Widget _buildUpcomingTitleRow(
    BuildContext context,
    int upcomingCount,
    bool isEmpty,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                // 多回目书按「回」计数：一本 300 回的书写成「299 首」很怪。
                _multiEpisode
                    ? (upcomingCount <= 0
                          ? '即将播放 · 暂无待播内容'
                          : '即将播放 · $upcomingCount 回')
                    : AmLayout.upcomingLabel(upcomingCount),
                // 360dp 屏 + 1.3× 字号时这一行会折成两行，把「来自 …」挤下去、
                // 顶破吸顶条高度。单行省略，完整信息在语义标签里。
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.style(
                  size: 17,
                  weight: FontWeight.w600,
                  color: AmColors.title(widget.dark),
                  tracking: widget.tracking,
                  tabular: true,
                ),
              ),
              if (widget.queueTitle != null && widget.queueTitle!.isNotEmpty)
                Flexible(
                  child: Text(
                    '来自 ${widget.queueTitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.style(
                      size: 13,
                      color: AmColors.subtitle(widget.dark),
                      tracking: widget.tracking,
                    ),
                  ),
                ),
            ],
          ),
        ),
        // 选集：整本回目已经在下面的列表里，这里补的是「下载整本 / 已缓存 /
        // 正倒序」这些队列行给不了的。多回目书才有，纯歌曲队列不摆。
        if (widget.onOpenEpisodes != null)
          Pressable(
            onTap: widget.onOpenEpisodes,
            builder: (context, pressed) => AnimatedScale(
              scale: pressed ? 0.94 : 1,
              duration: Motion.fast,
              curve: Curves.easeOut,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      AppIcons.listBulleted,
                      size: 16,
                      color: AmColors.subtitle(widget.dark),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '选集',
                      style: MeiloType.style(
                        size: 14,
                        weight: FontWeight.w500,
                        color: AmColors.subtitle(widget.dark),
                        tracking: widget.tracking,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (widget.onOpenEpisodes != null && !isEmpty && upcomingCount > 0)
          const SizedBox(width: 4),
        if (!isEmpty && upcomingCount > 0)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
              child: TapPop(
                pressedScale: 0.95,
                onTap: () {
                  HapticFeedback.selectionClick();
                  _q.clearUpcoming();
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    '清空待播',
                    style: MeiloType.style(
                      size: 14,
                      weight: FontWeight.w500,
                      color: AmColors.subtitle(widget.dark),
                      tracking: widget.tracking,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (widget.onOpenEpisodes == null && (isEmpty || upcomingCount <= 0))
          const SizedBox(width: 4),
        _buildHistoryToggle(),
      ],
    );
  }

  Widget _buildEmptyQueueState() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.queue, size: 48, color: AmColors.faint(widget.dark)),
            const SizedBox(height: 12),
            Text(
              '待播清单是空的',
              style: MeiloType.style(
                size: 16,
                weight: FontWeight.w600,
                color: AmColors.title(widget.dark),
                tracking: widget.tracking,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '从歌单、搜索或发现中添加歌曲',
              style: MeiloType.style(
                size: 13,
                color: AmColors.faint(widget.dark),
                tracking: widget.tracking,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyUpcomingState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AmLayout.lyricHeaderInset,
        16,
        AmLayout.lyricHeaderInset,
        24,
      ),
      child: Text(
        '没有即将播放的曲目',
        style: MeiloType.style(
          size: 14,
          color: AmColors.faint(widget.dark),
          tracking: widget.tracking,
        ),
      ),
    );
  }

  /// 已播放区：排在当前曲 header 之上（历史 → 在听 → 待播）。
  ///
  /// 行仍然是普通队列行，但不参与拖动排序（`canReorder: false`）——
  /// 已经播过的不该被拖进待播区。
  Widget _buildHistorySection({
    required BuildContext context,
    required List<QueueItem> historyItems,
    required Color accent,
    Map<QueueItem, int>? identityIndex,
  }) {
    // 历史区直接铺在 ReorderableListView 的 header 中：外层滚动条决定视口，
    // 这里按 [start, end) 只实例化可见行，前后用等高 SizedBox 撑住总高度。
    // MeasureSize 读到的仍是完整历史高度，向上滚到任意一行都是真实可交互行。
    const bottomPad = 12.0;
    final rowH = AmLayout.queueRowHeight;
    final count = historyItems.length;
    final canvasHeight = switch (_historyWindowContext) {
      // 尚未在 build 中记录时（首帧）也按同口径兜底。
      _ => MediaQuery.sizeOf(context).height,
    };
    _historyWindowContext = (count, widget.revealCurrentOnOpen, canvasHeight);
    final (start, end) = _historyWindow(count, widget.revealCurrentOnOpen, canvasHeight);
    // 首帧滚动控制器还没 attach：窗口按 offset=0 / reveal 算，但必须在 build
    // 内同步缓存，否则 _onScroll 第一次触发时会用陈旧的 0 覆盖真实窗口。
    _historyWindowStart = start;
    _historyWindowEnd = end;

    Widget row(int i) => _buildSongRow(
          context: context,
          key: ValueKey(
            'history_${historyItems[i].bookId}#${historyItems[i].epIndex}#$i',
          ),
          item: historyItems[i],
          index: i,
          actualIndex: _q.shuffle
              ? _rawIndexOf(historyItems[i], identityIndex: identityIndex)
              : i,
          identityIndex: identityIndex,
          isCurrent: false,
          accent: accent,
          canReorder: false,
        );

    return Column(
      key: const ValueKey('music_queue_history'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AmLayout.lyricHeaderInset,
          ),
          child: Text(
            '已播放 · $count ${_multiEpisode ? '回' : '首'}',
            style: MeiloType.style(
              size: 17,
              weight: FontWeight.w600,
              color: AmColors.title(widget.dark),
              tracking: widget.tracking,
              tabular: true,
            ),
          ),
        ),
        if (start > 0) SizedBox(height: start * rowH),
        for (var i = start; i < end; i++)
          SizedBox(height: rowH, child: row(i)),
        if (end < count) SizedBox(height: (count - end) * rowH),
        const SizedBox(height: bottomPad),
      ],
    );
  }

  Widget _buildSongRow({
    required BuildContext context,
    required Key key,
    required QueueItem item,
    required int index,
    required int? actualIndex,
    required bool isCurrent,
    required Color accent,
    required bool canReorder,
    Map<QueueItem, int>? identityIndex,
  }) {
    // 只在真正需要时（删行回调没有预编译好的下标）才走线性查找。
    final rawIndex = actualIndex ??
        _rawIndexOf(item, identityIndex: identityIndex);
    final book = _s.book(item.bookId);
    final meta = _s.metaOf(item.bookId);
    final title = book?.title ?? meta.title;
    final artist = book?.artist ?? meta.artist;
    final cover = book?.cover ?? '';

    // 多回目（B 站分 P / 有声书）副标给「这一回的名字」：否则同一视频的每个
    // 分 P 主标相同、副标又都是 UP 主名，整列看着一模一样还都被截断。单集
    // 歌曲没有回目名，副标仍是歌手。
    final ep = _s.episode(item.bookId, item.epIndex);
    final epTitle = ep?.displayTitle.trim() ?? '';
    final multi = _s.totalOf(item.bookId) > 1;
    final subtitle = multi && epTitle.isNotEmpty ? epTitle : artist;

    // 行文字透明度对齐 MeiloX PlayerQueuePage.kt：标题 0.92、副标题 0.50
    // （此前用 AmColors.title/.subtitle 的 1.00/0.60，队列在深色底上偏亮）。
    final Color baseInk = widget.dark ? Colors.white : Colors.black;

    final rowContent = Container(
      constraints: const BoxConstraints(minHeight: AmLayout.queueRowHeight),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: isCurrent
            ? (widget.dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05))
            : Colors.transparent,
      ),
      child: Row(
        children: [
          ListenableBuilder(
            listenable: widget.state.structuralChanges,
            builder: (context, _) => PlayingCoverOverlay(
              isActive: isActiveMusicTrack(
                widget.state,
                bookId: item.bookId,
                epIndex: item.epIndex,
              ),
              playing: widget.state.playing,
              borderRadius: 5,
              child: CoverArt(
                url: cover,
                size: 46,
                radius: 5,
                placeholderColor: MeiloSkin.placeholder(widget.dark),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MarqueeText(
                  text: title.isEmpty ? '未知曲目' : title,
                  style: MeiloType.style(
                    size: 16,
                    lineHeight: 20,
                    weight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                    color: isCurrent ? accent : baseInk.withValues(alpha: 0.92),
                    tracking: widget.tracking,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  MarqueeText(
                    text: subtitle,
                    style: MeiloType.style(
                      size: 13,
                      lineHeight: 17,
                      color: baseInk.withValues(alpha: 0.50),
                      tracking: widget.tracking,
                    ),
                  ),
              ],
            ),
          ),
          if (canReorder)
            // Apple Music 手感：手指落在手柄上就 1:1 跟手重排，不再苦等长按。
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                button: true,
                label: '拖动排序',
                child: Container(
                  width: 32,
                  height: 46,
                  alignment: Alignment.centerRight,
                  child: Icon(
                    AppIcons.dragHandle,
                    // MeiloX PlayerQueuePage 的拖柄是 24dp、白 0.30（深色）。
                    size: 24,
                    color: baseInk.withValues(alpha: AmLayout.handleAlpha),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    Widget rowWidget = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AmLayout.lyricHeaderInset - 5,
      ),
      // Builder 只为拿这一行的 RenderBox 当菜单锚点（当前曲不给长按菜单，
      // 与侧滑删除的适用范围一致：当前曲只能在播放页处理）。
      child: Builder(
        builder: (rowContext) => Pressable(
          onTap: () => _playItem(item),
          onLongPress: isCurrent
              ? null
              : () => _showRowMenu(rowContext, item),
          builder: (context, pressed) => AnimatedScale(
            scale: pressed ? 0.985 : 1,
            duration: Motion.fast,
            curve: Curves.easeOut,
            // 保留一个无回调的 InkWell 节点：旧测试按 widget 类型找行点击目标。
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: null,
              child: rowContent,
            ),
          ),
        ),
      ),
    );

    // 非当前曲目支持侧滑删除
    if (!isCurrent) {
      rowWidget = Dismissible(
        key: ValueKey('dismiss_${item.bookId}#${item.epIndex}#$rawIndex'),
        direction: DismissDirection.endToStart,
        onDismissed: (_) {
          HapticFeedback.lightImpact();
          _removeItem(item, rawIndex);
        },
        resizeDuration: const Duration(milliseconds: 220),
        movementDuration: const Duration(milliseconds: 200),
        background: Container(
          margin: const EdgeInsets.symmetric(
            horizontal: AmLayout.lyricHeaderInset - 5,
          ),
          decoration: BoxDecoration(
            color: Colors.redAccent.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 16),
          child: const Icon(AppIcons.delete, color: Colors.white, size: 22),
        ),
        child: rowWidget,
      );
    }

    return SizedBox(key: key, child: rowWidget);
  }
}

/// MeiloX 胶囊模式切换按钮。
class _QueueModeButton extends StatelessWidget {
  const _QueueModeButton({
    super.key,
    required this.dark,
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final bool dark;
  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Apple Music 标志性的高对比反镂：选中态是近实底 + 反色字形；未选只留
    // 一层极浅玻璃底。没有 Material 水波纹，按下走轻量 AnimatedScale。
    final Color ink = dark ? Colors.white : Colors.black;
    final Color cut = dark ? Colors.black : Colors.white;
    final bg = selected
        ? ink.withValues(alpha: dark ? 0.88 : 0.85)
        : ink.withValues(alpha: 0.10);
    final fg = selected ? cut : ink.withValues(alpha: 0.80);

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Pressable(
          onTap: onTap,
          builder: (context, pressed) => AnimatedScale(
            scale: pressed ? 0.94 : 1,
            duration: Motion.fast,
            curve: Curves.easeOut,
            child: Container(
              height: 36,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ink.withValues(alpha: 0.10), width: 0.5),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 22, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

/// 列表顶缘条件柔化遮罩：仅在 [maskHeight] > 0（吸顶栏激活）时启用
/// [ShaderMaskLayer]，未吸顶时直通绘制（零离屏开销、且不改变子树身份，
/// 滚动手势跨吸顶边界绝不断裂）。
class _TopEdgeFadeMask extends SingleChildRenderObjectWidget {
  const _TopEdgeFadeMask({
    required this.maskHeight,
    required this.fadeSpan,
    super.child,
  });

  final double maskHeight;
  final double fadeSpan;

  @override
  _RenderTopEdgeFadeMask createRenderObject(BuildContext context) =>
      _RenderTopEdgeFadeMask(maskHeight, fadeSpan);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTopEdgeFadeMask renderObject,
  ) {
    renderObject
      ..maskHeight = maskHeight
      ..fadeSpan = fadeSpan;
  }
}

class _RenderTopEdgeFadeMask extends RenderProxyBox {
  _RenderTopEdgeFadeMask(this._maskHeight, this._fadeSpan);

  double _maskHeight;
  double get maskHeight => _maskHeight;
  set maskHeight(double value) {
    if (_maskHeight == value) return;
    final wasActive = _maskHeight > 0;
    _maskHeight = value;
    if (wasActive != (_maskHeight > 0)) {
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  double _fadeSpan;
  double get fadeSpan => _fadeSpan;
  set fadeSpan(double value) {
    if (_fadeSpan == value) return;
    _fadeSpan = value;
    markNeedsPaint();
  }

  ui.Shader? _cachedShader;
  Size? _cachedSize;
  double? _cachedMaskHeight;
  double? _cachedFadeSpan;

  @override
  bool get alwaysNeedsCompositing => child != null && _maskHeight > 0;

  @override
  void dispose() {
    _cachedShader = null;
    super.dispose();
  }

  ui.Shader _resolveShader() {
    if (_cachedShader != null &&
        _cachedSize == size &&
        _cachedMaskHeight == _maskHeight &&
        _cachedFadeSpan == _fadeSpan) {
      return _cachedShader!;
    }
    final h = size.height;
    final end = _maskHeight.clamp(0.0, h);
    final start = (end - _fadeSpan).clamp(0.0, end);
    final s0 = (start / h).clamp(0.0, 1.0);
    final s1 = (end / h).clamp(s0, 1.0);
    final shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const <Color>[
        Colors.transparent,
        Colors.transparent,
        Colors.white,
        Colors.white,
      ],
      stops: <double>[0.0, s0, s1, 1.0],
    ).createShader(Offset.zero & size);
    _cachedShader = shader;
    _cachedSize = size;
    _cachedMaskHeight = _maskHeight;
    _cachedFadeSpan = _fadeSpan;
    return shader;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) {
      layer = null;
      return;
    }
    if (_maskHeight <= 0 || size.isEmpty) {
      layer = null;
      context.paintChild(child!, offset);
      return;
    }
    assert(needsCompositing);
    final ShaderMaskLayer maskLayer = layer is ShaderMaskLayer
        ? layer! as ShaderMaskLayer
        : ShaderMaskLayer();
    maskLayer
      ..shader = _resolveShader()
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    layer = maskLayer;
    context.pushLayer(maskLayer, super.paint, offset);
  }
}
