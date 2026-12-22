import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback, SystemChannels;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassQuality;

import '../book_search.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import '../home_feed.dart';
import '../mf_hub.dart';
import '../mf_plugin.dart';
import '../query.dart';
import '../remote_catalog.dart';
import '../state.dart';
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/nav.dart' show IosGlassPillButton;
import 'ios/sheet.dart' show IosSheetGrip, IosSheetPlate, showIosModalSheet;
import 'surface.dart';
import 'toast.dart' show showToast;

/// 音乐搜索页里的「听书」结果面（子 Tab，与音乐面共用顶栏、大标题、搜索框与返回键）。
///
/// - 支持来源筛选（`全部` / `内置听书源` / 单个已启用听书插件），交互样式与音乐面
///   右侧的 `全部 ▾` 玻璃药丸保持一致。
/// - 「全部」模式下采用**增量上屏**：内置听书源先返回立即可见，听书插件在后台 Isolate
///   并发搜完后平滑合并去重，不再被慢插件拖住整屏。
class BookSearchSurface extends StatefulWidget {
  const BookSearchSurface({
    super.key,
    required this.keyword,
    required this.state,
    required this.onOpenBook,
    required this.onPickKeyword,
    this.onOpenRemote,
    this.service,
    this.mfHub,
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

  /// 宿主持有的听书插件运行时；不归本页关闭。
  final MfHub? mfHub;

  @override
  State<BookSearchSurface> createState() => BookSearchSurfaceState();
}

/// 空态种子：全是演播者与经典评书。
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

const String _kFilterAll = '__all__';
const String _kFilterBuiltin = '__builtin__';

class BookSearchSurfaceState extends State<BookSearchSurface> {
  BookSearchService? _owned;

  BookSearchService get _svc =>
      widget.service ?? (_owned ??= BookSearchService(mfHub: widget.mfHub));

  MfHub? get _hub => widget.mfHub ?? widget.service?.mfHub;

  List<String> _history = const <String>[];
  List<String> _hot = const <String>[];

  /// 当前选中的听书来源：`_kFilterAll` / `_kFilterBuiltin` / 具体插件 id。
  String _sourceFilter = _kFilterAll;

  List<RemoteBook> _hits = const <RemoteBook>[];
  int _shown = 30;
  bool _loading = false;
  bool _loadingPlugins = false;
  String? _error;
  bool _networkFailed = false;
  int _seq = 0;
  Timer? _debounce;
  String? _openingId;

  List<String> get _dictionary => <String>[
        ...HomeFeed.cachedKeywords,
        ...HomeFeed.artistNames,
      ];

  List<MfPluginEntry> get _enabledPlugins =>
      _hub?.enabledPlugins ?? const <MfPluginEntry>[];

  MfPluginEntry? get _selectedPlugin {
    if (_sourceFilter == _kFilterAll || _sourceFilter == _kFilterBuiltin) {
      return null;
    }
    for (final p in _enabledPlugins) {
      if (p.id == _sourceFilter) return p;
    }
    return null;
  }

  String get _sourceLabel {
    if (_sourceFilter == _kFilterAll) return '全部';
    if (_sourceFilter == _kFilterBuiltin) return '内置源';
    return _selectedPlugin?.name ?? '全部';
  }

  bool get _isFiltered => _sourceLabel != '全部';

  @override
  void initState() {
    super.initState();
    if (widget.keyword.trim().length >= 2) {
      unawaited(_run(widget.keyword));
    }
    unawaited(_loadBoards());
    BookSearchHistory.notifier.addListener(_onHistoryChanged);
  }

  void _onHistoryChanged() {
    if (mounted) setState(() => _history = BookSearchHistory.notifier.value);
  }

  Future<void> _loadBoards() async {
    final cached = BookHotWords.peek();
    if (mounted && cached.isNotEmpty) setState(() => _hot = cached);
    final history = await BookSearchHistory.load();
    if (mounted) setState(() => _history = history);
    final fresh = await BookHotWords.ensure();
    if (mounted && fresh.isNotEmpty) setState(() => _hot = fresh);
  }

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
    BookSearchHistory.notifier.removeListener(_onHistoryChanged);
    _debounce?.cancel();
    _owned?.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final kw = widget.keyword.trim();
    if (kw.length < 2) return;
    await _run(kw);
  }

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
      _loadingPlugins = false;
      _error = null;
      _networkFailed = false;
    });
  }

  String _headTerm(String kw) {
    final terms = Query.terms(kw);
    final queries = <String>{...terms, ...Query.expand(kw, _dictionary)}
        .where((t) => t.trim().isNotEmpty)
        .take(Query.maxTerms + 1)
        .toList(growable: false);
    return queries.firstWhere(
      (t) => RegExp(r'[\u4e00-\u9fa5]').hasMatch(t),
      orElse: () => kw.trim(),
    );
  }

  List<RemoteBook> _mergeBooks(
    String kw,
    List<RemoteBook> first,
    List<RemoteBook> second,
  ) {
    final queries = <String>{
      ...Query.terms(kw),
      ...Query.expand(kw, _dictionary),
    }.where((t) => t.trim().isNotEmpty).toList(growable: false);
    final seen = <String>{};
    final out = <RemoteBook>[];
    for (final list in <List<RemoteBook>>[first, second]) {
      for (final r in list) {
        if (!seen.add(Query.bookKey(r.title, r.artist))) continue;
        out.add(r);
      }
    }
    out.sort((a, b) {
      final byScore = Query.score(b.title, b.artist, queries)
          .compareTo(Query.score(a.title, a.artist, queries));
      if (byScore != 0) return byScore;
      return b.heat.compareTo(a.heat);
    });
    return out;
  }

  Future<void> _run(String kw) async {
    _debounce?.cancel();
    final seq = ++_seq;
    // 若先前选中的插件已被禁用或删掉，自动回退到「全部」。
    if (_sourceFilter != _kFilterAll &&
        _sourceFilter != _kFilterBuiltin &&
        _selectedPlugin == null) {
      _sourceFilter = _kFilterAll;
    }

    final selectedPlugin = _selectedPlugin;
    final hub = _hub;
    final hasPlugins = hub != null && hub.enabledPlugins.isNotEmpty;

    setState(() {
      _loading = true;
      _loadingPlugins =
          _sourceFilter == _kFilterAll && hasPlugins && widget.service == null;
      _error = null;
      _networkFailed = false;
    });

    // 1) 选中单个听书插件：只查这一个，不唤醒其他插件也不等内置源。
    if (selectedPlugin != null && hub != null) {
      try {
        final head = _headTerm(kw);
        final books = await hub.searchSinglePlugin(
          selectedPlugin,
          head,
          limit: 20,
          timeout: const Duration(seconds: 6),
        );
        if (!mounted || seq != _seq) return;
        setState(() {
          _hits = books;
          _shown = 30;
          _loading = false;
          _loadingPlugins = false;
          _networkFailed = false;
          _error = books.isEmpty
              ? '「${selectedPlugin.name}」未找到与「$kw」相关的内容'
              : null;
        });
      } catch (_) {
        if (!mounted || seq != _seq) return;
        setState(() {
          _hits = const <RemoteBook>[];
          _loading = false;
          _loadingPlugins = false;
          _networkFailed = true;
          _error = '「${selectedPlugin.name}」响应超时，请稍后重试';
        });
      }
      return;
    }

    // 2) 仅查内置听书源（或外部注入了测试 service）。
    if (_sourceFilter == _kFilterBuiltin || !hasPlugins || widget.service != null) {
      try {
        final hits = _sourceFilter == _kFilterBuiltin && widget.service == null
            ? await _svc.searchBuiltin(kw, dictionary: _dictionary)
            : await _svc.search(kw, dictionary: _dictionary);
        if (!mounted || seq != _seq) return;
        setState(() {
          _hits = hits.books;
          _shown = 30;
          _loading = false;
          _loadingPlugins = false;
          _networkFailed = false;
          _error = hits.books.isEmpty ? '未找到与「$kw」相关的内容' : null;
        });
      } catch (_) {
        if (!mounted || seq != _seq) return;
        setState(() {
          _hits = const <RemoteBook>[];
          _loading = false;
          _loadingPlugins = false;
          _networkFailed = true;
          _error = '网络响应超时，请稍后重试';
        });
      }
      return;
    }

    // 3) 「全部」模式（有已启用听书插件）：内置源与插件并行，先到先上屏，绝不死等慢插件。
    final head = _headTerm(kw);
    var builtinDone = false;
    var pluginDone = false;
    var builtinBooks = const <RemoteBook>[];
    var pluginBooks = const <RemoteBook>[];
    var builtinFailed = false;

    void syncMerged() {
      if (!mounted || seq != _seq) return;
      final merged = _mergeBooks(kw, builtinBooks, pluginBooks);
      final allDone = builtinDone && pluginDone;
      setState(() {
        _hits = merged;
        if (_shown < 30) _shown = 30;
        _loading = !allDone && merged.isEmpty;
        _loadingPlugins = !pluginDone;
        if (allDone) {
          _networkFailed = merged.isEmpty && builtinFailed;
          _error = merged.isEmpty
              ? (builtinFailed ? '网络响应超时，请稍后重试' : '未找到与「$kw」相关的内容')
              : null;
        }
      });
    }

    final builtinFuture = _svc
        .searchBuiltin(kw, dictionary: _dictionary)
        .then((hits) {
      builtinBooks = hits.books;
      builtinDone = true;
      syncMerged();
    }).catchError((Object _) {
      builtinFailed = true;
      builtinDone = true;
      syncMerged();
    });

    final pluginFuture = hub
        .searchBooks(
      head,
      limitPerPlugin: 10,
      perPluginTimeout: const Duration(milliseconds: 3000),
      totalBudget: const Duration(milliseconds: 4000),
    )
        .then((books) {
      pluginBooks = books;
      pluginDone = true;
      syncMerged();
    }).catchError((Object _) {
      pluginDone = true;
      syncMerged();
    });

    await Future.wait<void>(<Future<void>>[builtinFuture, pluginFuture]);
  }

  void _pickSourceFilter(String next) {
    if (_sourceFilter == next) return;
    HapticFeedback.selectionClick();
    setState(() => _sourceFilter = next);
    final kw = widget.keyword.trim();
    if (kw.length >= 2) {
      unawaited(_run(kw));
    }
  }

  Future<void> _showSourcePicker(bool dark, double tracking) async {
    final plugins = _enabledPlugins;
    final options = <({String id, String title, String? subtitle})>[
      (
        id: _kFilterAll,
        title: '全部',
        subtitle: plugins.isEmpty
            ? '内置听书源'
            : '内置源 + ${plugins.length} 个已启用插件',
      ),
      (
        id: _kFilterBuiltin,
        title: '内置源',
        subtitle: '酷我 / 蜻蜓 / 回声 / B站',
      ),
      for (final p in plugins)
        (
          id: p.id,
          title: p.name,
          subtitle: p.version.isNotEmpty ? '听书插件 v${p.version}' : '听书插件',
        ),
    ];

    HapticFeedback.selectionClick();
    await showIosModalSheet<void>(
      context: context,
      builder: (sheetContext) {
        final sheetDark = iosIsDark(sheetContext);
        final brandAccent = MeiloSkin.musicBrandAccent(
          sheetContext,
          override: SkinScope.maybeOf(sheetContext)?.accent,
        );
        return IosSheetPlate(
          dark: sheetDark,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IosSheetGrip(dark: sheetDark),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.56,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      IosKit.rowInset,
                      4,
                      IosKit.rowInset,
                      12,
                    ),
                    child: IosGroupedCard(
                      dark: sheetDark,
                      children: <Widget>[
                        for (final opt in options)
                          IosListRow(
                            key: ValueKey('book-source-option-${opt.id}'),
                            title: opt.title,
                            subtitle: opt.subtitle,
                            trailing: _sourceFilter == opt.id
                                ? Icon(
                                    AppIcons.checkmarkAlt,
                                    size: 18,
                                    color: brandAccent,
                                  )
                                : null,
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              _pickSourceFilter(opt.id);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sourcePickerPill(bool dark, double tracking) {
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return IosGlassPillButton(
      key: const ValueKey('book-source-picker'),
      dark: dark,
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      quality: GlassQuality.standard,
      semanticLabel: '$_sourceLabel ▾',
      onTap: () => _showSourcePicker(dark, tracking),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 120),
        child: Text(
          '$_sourceLabel ▾',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: MeiloType.footnote(tracking).copyWith(
            color: _isFiltered ? brandAccent : MeiloSkin.text(dark),
            fontWeight: FontWeight.w600,
            leadingDistribution: TextLeadingDistribution.even,
          ),
          strutStyle: const StrutStyle(
            fontSize: 13,
            height: 1.2,
            leadingDistribution: TextLeadingDistribution.even,
            forceStrutHeight: true,
          ),
          textHeightBehavior: const TextHeightBehavior(
            leadingDistribution: TextLeadingDistribution.even,
          ),
        ),
      ),
    );
  }

  Future<void> _open(RemoteBook rb) async {
    if (_openingId != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    final biliOpener = widget.onOpenRemote;
    setState(() => _openingId = rb.id);
    try {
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
        RemoteBook.mf => _hub != null
            ? await _hub!.loadBook(rb)
            : throw const RemoteCatalogException('未启用听书插件运行时'),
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
    if (kw.length < 2) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          12,
          IosKit.rowInset,
          0,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '至少输入 2 个字开始搜索',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ),
            if (_hub != null) _sourcePickerPill(dark, tracking),
          ],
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
            const SizedBox(
              width: 12,
              height: 12,
              child: CupertinoActivityIndicator(radius: 7),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _selectedPlugin != null
                    ? '正在搜索「${_selectedPlugin!.name}」…'
                    : '正在搜索各平台内容…',
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.faint(dark)),
              ),
            ),
            if (_hub != null) _sourcePickerPill(dark, tracking),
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
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _error ?? '源站没找到「$kw」',
                    style: MeiloType.caption1(tracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                ),
                if (_hub != null) _sourcePickerPill(dark, tracking),
              ],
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
        if (_loadingPlugins || _loading || _error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              IosKit.rowInset,
              12,
              IosKit.rowInset,
              0,
            ),
            child: Row(
              children: <Widget>[
                if (_loadingPlugins || _loading) ...<Widget>[
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CupertinoActivityIndicator(radius: 6),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    _loadingPlugins
                        ? '正在补充听书插件结果…'
                        : (_loading ? '正在补问源站…' : (_error ?? '')),
                    style: MeiloType.caption1(tracking)
                        .copyWith(color: MeiloSkin.faint(dark)),
                  ),
                ),
              ],
            ),
          ),
        _sectionHeader(
          '有声书（${_hits.length}）',
          tracking,
          dark,
          trailing: _hub != null ? _sourcePickerPill(dark, tracking) : null,
        ),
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

  /// 与 MusicSearchView._sectionHeading 完全对齐的分组标题与左右边距。
  Widget _sectionHeader(
    String text,
    double tracking,
    bool dark, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        IosKit.rowInset,
        20,
        IosKit.rowInset,
        8,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              text,
              style: MeiloType.title3(tracking).copyWith(
                color: MeiloSkin.text(dark),
                fontWeight: FontWeight.w700,
                letterSpacing: -0.35,
              ),
            ),
          ),
          if (trailing != null) ...<Widget>[const SizedBox(width: 12), trailing],
        ],
      ),
    );
  }

  /// 空态布局与音乐搜索面保持一致：历史在上，热门在下（右侧挂来源筛选药丸）。
  Widget _idle(bool dark, double tracking) {
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  labelStyle: MeiloType.footnote(tracking).copyWith(
                    color: MeiloSkin.text(dark),
                    fontWeight: FontWeight.w500,
                  ),
                  onTap: () => widget.onPickKeyword(q),
                ),
            ],
          ),
        );
    final hasHot = _hot.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_history.isNotEmpty) ...[
          _sectionHeader(
            '历史搜索',
            tracking,
            dark,
            trailing: Pressable(
              onTap: _clearHistory,
              builder: (context, pressed) => Text(
                '清空',
                style: MeiloType.subheadline(tracking).copyWith(
                  color: pressed ? MeiloSkin.text(dark) : brandAccent,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                for (final q in _history)
                  IosListRow(
                    leading: Icon(
                      AppIcons.clock,
                      size: 17,
                      color: MeiloSkin.sub(dark),
                    ),
                    title: q,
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
        ],
        if (hasHot) ...[
          _sectionHeader(
            '热门搜索',
            tracking,
            dark,
            trailing: _hub != null ? _sourcePickerPill(dark, tracking) : null,
          ),
          chips(_hot),
        ],
        _sectionHeader(
          '试试这些',
          tracking,
          dark,
          trailing: !hasHot && _hub != null
              ? _sourcePickerPill(dark, tracking)
              : null,
        ),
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
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CupertinoActivityIndicator(radius: 8),
            )
          : Icon(AppIcons.chevronRight, size: 18, color: MeiloSkin.faint(dark)),
      enabled: _openingId == null,
      onTap: () => _open(rb),
    );
  }

  static String _wan(int play) {
    if (play < 10000) return '$play';
    final v = play / 10000;
    return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} 万';
  }
}
