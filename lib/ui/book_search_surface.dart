import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;

import '../book_search.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../home_feed.dart';
import '../remote_catalog.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'surface.dart';
import 'toast.dart' show showToast;

/// 音乐搜索页里的「听书」结果面。
///
/// 它不是一层页面：宿主（[MusicSearchView]）只把结果区换成它，顶栏、大标题、
/// 搜索框、关闭键全是同一套 —— 网页版 QQ 音乐的搜索也是一根 tab 换结果区，
/// 换的只是列表，页面不重建（见 m04501 用户的对照）。
///
/// 取数与排序复用 [BookSearchService]（与听书那一页同一份实现），这里只负责
/// 一段列表该有的四件事：加载态、空态、失败态、点开播。
class BookSearchSurface extends StatefulWidget {
  const BookSearchSurface({
    super.key,
    required this.keyword,
    required this.state,
    required this.onOpenBook,
    required this.onPickKeyword,
    this.onOpenRemote,
    this.service,
  });

  /// 宿主搜索框里的当前词。宿主不在这里放 TextField —— 换面不换框。
  final String keyword;

  final AppState state;

  /// 集表到手、收进内存库之后交给宿主开播（Shell 的 _openBook）。
  final Future<void> Function(String bookId) onOpenBook;

  /// 空态种子词（演播者）点一下：把词写回宿主的搜索框。
  final void Function(String keyword) onPickKeyword;

  /// B 站那一条的宿主实现：它要现拉分 P、把分 P 拼成播放列表（Shell 的
  /// _openBiliBook）。null 时就在本地拉集表。
  final Future<void> Function(RemoteBook book)? onOpenRemote;

  /// 测试可注入受控请求，验证输入防抖期间的旧响应不会回写。
  final BookSearchService? service;

  @override
  State<BookSearchSurface> createState() => BookSearchSurfaceState();
}

/// 空态种子：全是演播者。搜书时人名比书名好使 —— 单田芳、郭德纲这种
/// 一搜就是一整串，书名差一个字就落空。
const List<String> _seedQueries = <String>[
  '单田芳',
  '郭德纲',
  '白眉大侠',
  '岳飞传',
  '隋唐演义',
  '三侠五义',
  '三国演义',
  '西游记',
];

class BookSearchSurfaceState extends State<BookSearchSurface> {
  /// 本页自建的 service（只在 `widget.service == null` 时才有）。
  ///
  /// 特意不写成 `late final _svc = widget.service ?? BookSearchService()`：
  /// 那个写法是懒初始化的，于是「一次都没搜过就关页」的路径会在 dispose 里
  /// 现建 6 个 HttpClient 再立刻关掉。存下来才分得清「谁建的」。
  BookSearchService? _owned;

  /// 宿主注入了就用宿主的，否则用自己这份。
  BookSearchService get _svc =>
      widget.service ?? (_owned ??= BookSearchService());

  List<String> _history = const <String>[];
  List<String> _hot = const <String>[];

  List<RemoteBook> _hits = const <RemoteBook>[];
  // 结果（尤其 B站上千条）先只建前 30 行，点「显示更多」再加，避免首帧铺满。
  int _shown = 30;
  bool _loading = false;
  String? _error;
  bool _networkFailed = false;
  int _seq = 0;
  Timer? _debounce;
  String? _openingId;

  /// 拼音扩展用的词表，与听书页同一份（本应用已知检索词 + 演播者名）。
  List<String> get _dictionary => <String>[
    ...HomeFeed.cachedKeywords,
    ...HomeFeed.artistNames,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.keyword.trim().length >= 2) {
      // 从发现页题材 / 名家直接带词进来：首帧就该有结果。
      unawaited(_run(widget.keyword));
    }
    unawaited(_loadBoards());
    BookSearchHistory.notifier.addListener(_onHistoryChanged);
  }

  void _onHistoryChanged() {
    if (mounted) setState(() => _history = BookSearchHistory.notifier.value);
  }

  /// 热搜 + 历史。两次都不挡首帧：先摆缓存，再补网络。
  Future<void> _loadBoards() async {
    final cached = BookHotWords.peek();
    if (mounted && cached.isNotEmpty) setState(() => _hot = cached);
    final history = await BookSearchHistory.load();
    if (mounted) setState(() => _history = history);
    final fresh = await BookHotWords.ensure();
    if (mounted && fresh.isNotEmpty) setState(() => _hot = fresh);
  }

  /// 宿主回车 / 点种子词时调一下，把当前词记进听书历史。
  void remember(String keyword) {
    unawaited(
      BookSearchHistory.remember(keyword).then((list) {
        if (mounted) setState(() => _history = list);
      }),
    );
  }

  Future<void> _clearHistory() async {
    await BookSearchHistory.clear();
    if (mounted) setState(() => _history = const <String>[]);
  }

  @override
  void didUpdateWidget(BookSearchSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyword == widget.keyword) return;
    _schedule(widget.keyword);
  }

  @override
  void dispose() {
    // 顺序：先停掉还在跑的东西（订阅、防抖计时器），最后才关 service。
    // 反过来的话，计时器在 service 关掉之后触发一次 search，就是拿已关的连接
    // 打请求（行为取决于各 catalog 的兜底，不该靠它）。
    BookSearchHistory.notifier.removeListener(_onHistoryChanged);
    _debounce?.cancel();
    // 只关自己建的那一个：传进来的 service 是宿主的（音乐搜索页里由宿主持有），
    // 这里关掉等于替别人收口，宿主下一次搜索会撞上已关闭的连接池。
    _owned?.dispose();
    super.dispose();
  }

  /// 宿主下拉刷新或失败态重试入口。
  Future<void> refresh() async {
    final kw = widget.keyword.trim();
    if (kw.length < 2) return;
    await _run(kw);
  }

  /// 宿主每敲一个字都会把新词传下来，这里自己压 350ms —— 与听书页一致。
  void _schedule(String kw) {
    _debounce?.cancel();
    _seq++;
    final trimmed = kw.trim();
    if (trimmed.length >= 2) {
      _debounce = Timer(const Duration(milliseconds: 350), () => _run(trimmed));
    }
    setState(() {
      _hits = const <RemoteBook>[];
      _loading = false;
      _error = null;
      _networkFailed = false;
    });
  }

  Future<void> _run(String kw) async {
    _debounce?.cancel();
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
      _networkFailed = false;
    });
    try {
      final hits = await _svc.search(kw, dictionary: _dictionary);
      if (!mounted || seq != _seq) return;
      setState(() {
        _hits = hits.books;
        _shown = 30;
        _loading = false;
        _networkFailed = false;
        _error = hits.books.isEmpty ? '未找到与「$kw」相关的内容' : null;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _hits = const <RemoteBook>[];
        _loading = false;
        _networkFailed = true;
        _error = '网络响应超时，请稍后重试';
      });
    }
  }

  Future<void> _open(RemoteBook rb) async {
    if (_openingId != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    final biliOpener = widget.onOpenRemote;
    setState(() => _openingId = rb.id);
    try {
      // B 站的分 P 就是播放列表，只有宿主知道要怎么入队。
      if (rb.sourceId == RemoteBook.bili && biliOpener != null) {
        remember(widget.keyword);
        await biliOpener(rb);
        return;
      }
      if (rb.sourceId == RemoteBook.t78) {
        throw const RemoteCatalogException('该听书源已下线，请改用其他听书源');
      }
      final book = switch (rb.sourceId) {
        RemoteBook.kuwo => await _svc.kuwo.loadBook(rb),
        RemoteBook.kuwoTs => await _svc.kuwo.loadTingshuBook(rb),
        RemoteBook.qtfm => await _svc.qtfm.loadBook(rb),
        RemoteBook.bili => await _svc.bili.loadBook(rb),
        _ => await _svc.remote.loadBook(rb),
      };
      widget.state.adoptRemote(book);
      remember(widget.keyword);
      if (!mounted) return;
      await widget.onOpenBook(book.id);
    } catch (_) {
      if (!mounted) return;
      showToast('无法打开《${rb.title}》，请稍后重试');
    } finally {
      if (mounted) setState(() => _openingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final kw = widget.keyword.trim();
    if (kw.isEmpty) return _idle(dark, tracking);
    // 1 个字就搜：源站对单字基本只回噪声（见 _schedule 的 2 字门槛）。但这一屏
    // 不能落进下面那句「源站没找到」—— 那句是「问过了、没结果」，这里根本没问，
    // 写出来会让人以为源站连一个字都搜不到。
    if (kw.length < 2) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          12,
          IosKit.rowInset,
          0,
        ),
        child: Text(
          '至少输入 2 个字开始搜索',
          style: MeiloType.caption1(tracking)
              .copyWith(color: MeiloSkin.sub(dark)),
        ),
      );
    }
    final bool debouncing = _debounce?.isActive ?? false;
    if ((_loading || debouncing) && _hits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          12,
          IosKit.rowInset,
          0,
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 12,
              height: 12,
              child: const CupertinoActivityIndicator(radius: 7),
            ),
            const SizedBox(width: 8),
            Text(
              '正在搜索各平台内容…',
              style: MeiloType.caption1(tracking)
                  .copyWith(color: MeiloSkin.faint(dark)),
            ),
          ],
        ),
      );
    }
    if (_hits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          12,
          IosKit.rowInset,
          0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _error ?? '源站没找到「$kw」',
              style: MeiloType.caption1(tracking)
                  .copyWith(color: MeiloSkin.sub(dark)),
            ),
            if (_networkFailed) ...<Widget>[
              const SizedBox(height: 12),
              SurfaceChip(
                key: const ValueKey<String>('book-search-retry'),
                label: '重试',
                dark: dark,
                onTap: () => unawaited(_run(kw)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                labelStyle: MeiloType.footnote(tracking).copyWith(
                  color: MeiloSkin.text(dark),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_loading || _error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              IosKit.rowInset,
              12,
              IosKit.rowInset,
              0,
            ),
            child: Text(
              _loading ? '正在补问源站…' : (_error ?? ''),
              style: MeiloType.caption1(tracking)
                  .copyWith(color: MeiloSkin.faint(dark)),
            ),
          ),
        _sectionHeader('有声书（${_hits.length}）', tracking, dark),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          child: IosGroupedCard(
            dark: dark,
            children: <Widget>[
              for (final rb in _hits.take(_shown)) _row(rb, dark, tracking),
              if (_hits.length > _shown)
                IosListRow(
                  title: '显示更多（还有 ${_hits.length - _shown} 条）',
                  onTap: () => setState(
                    () =>
                        _shown = (_shown + 30).clamp(30, _hits.length).toInt(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Apple Music Title-3 分组标题：20 / w700 / -0.35 字距 / 正文墨色。
  ///
  /// 热门搜索、历史搜索、试试这些、有声书（N）全走这一处，空态与结果面
  /// 不再出现「小灰 footnote」与「粗标题」混排。
  Widget _sectionHeader(String text, double tracking, bool dark) {
    return Text(
      text,
      style: MeiloType.title3(tracking).copyWith(
        color: MeiloSkin.text(dark),
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
      ),
    );
  }

  /// 空态：热搜 + 历史 + 演播者种子。热搜是真的（酷我听书接口），历史是
  /// 用户自己搜过的；两样都取不到时才只剩种子。
  Widget _idle(bool dark, double tracking) {
    // Apple Music 的空态种子词：带一枚细小搜索字形 + 发丝玻璃边的胶囊。
    Widget chips(List<String> words) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          for (final q in words)
            SurfaceChip(
              label: q,
              dark: dark,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              labelStyle: MeiloType.footnote(tracking).copyWith(
                color: MeiloSkin.text(dark),
                fontWeight: FontWeight.w500,
              ),
              onTap: () => widget.onPickKeyword(q),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_hot.isNotEmpty) ...[
          _sectionHeader('热门搜索', tracking, dark),
          chips(_hot),
          const SizedBox(height: 18),
        ],
        if (_history.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              IosKit.rowInset,
              2,
              IosKit.rowInset,
              10,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _sectionHeader('历史搜索', tracking, dark),
                ),
                Pressable(
                  onTap: _clearHistory,
                  builder: (context, pressed) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      '清空',
                      style: MeiloType.subheadline(tracking).copyWith(
                        color: pressed
                            ? MeiloSkin.text(dark)
                            : MeiloSkin.musicBrandAccent(context),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 干净的历史行：28×28 淡色时计圆片 + 15/w500 词 + 尾部细箭头。
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                for (final q in _history)
                  IosListRow(
                    leading: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: MeiloSkin.segmentTrack(dark),
                      ),
                      child: Center(
                        child: Icon(
                          CupertinoIcons.clock,
                          size: 16,
                          color: MeiloSkin.faint(dark),
                        ),
                      ),
                    ),
                    title: q,
                    // IosListRow 的正文就是 15sp；这里只定 w500 与文字色。
                    titleColor: MeiloSkin.text(dark),
                    titleWeight: FontWeight.w500,
                    trailing: Icon(
                      AppIcons.chevronRight,
                      size: 16,
                      color: MeiloSkin.faint(dark),
                    ),
                    onTap: () => widget.onPickKeyword(q),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        _sectionHeader('试试这些', tracking, dark),
        chips(_seedQueries),
      ],
    );
  }

  Widget _row(RemoteBook rb, bool dark, double tracking) {
    final bits = <String>[
      if (rb.artist.trim().isNotEmpty) rb.artist,
      if (rb.episodeCount > 0) '${rb.episodeCount} 回',
      if (rb.heat > 0) '${_wan(rb.heat)}播放',
    ];
    final opening = _openingId == rb.id;
    return IosListRow(
      leading: CoverArt(
        url: rb.cover,
        size: 44,
        radius: MeiloSkin.radiusRowCover,
      ),
      title: rb.title,
      subtitle: bits.isEmpty ? null : bits.join(' · '),
      trailing: opening
          ? SizedBox(
              width: 16,
              height: 16,
              child: const CupertinoActivityIndicator(radius: 8),
            )
          : Icon(AppIcons.chevronRight, size: 18, color: MeiloSkin.faint(dark)),
      enabled: _openingId == null,
      onTap: () => _open(rb),
    );
  }

  /// 播放量写「12.3 万」；不足一万照原数。
  static String _wan(int play) {
    if (play < 10000) return '$play';
    final v = play / 10000;
    return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} 万';
  }
}
