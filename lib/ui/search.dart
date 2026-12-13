import 'ios/app_icons.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;

import '../app_mode.dart';
import '../bili_catalog.dart';
import '../book_search.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../echo_categories.dart';
import '../home_feed.dart';
import '../kuwo_catalog.dart';
import '../models.dart';
import '../music_book.dart';
import '../music_netease.dart';
import '../qtfm_catalog.dart';
import '../remote_catalog.dart';
import '../song_queue.dart';
import '../state.dart';
import 'common.dart';
import 'ios/category_grid.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/search_field.dart';
import 'surface.dart';
import 'toast.dart' show showToast;

/// 独立全屏搜索页
/// 结构：
/// - 62dp 顶栏（IosTopBarDelegate，pinned）+ 34sp 大标题「搜索」+ 右侧关闭 ✕
/// - 大标题、搜索框、分类药丸都随内容滚走，只有顶栏留在屏上
/// - 横滑分类 `SurfaceChip` 药丸：全部 + 源站当前热词
/// - 未输入时：历史搜索 + 「试试这些」种子词 + 「按题材」源站 12 个顶级栏目
/// - 热搜词榜单：纯平行（等宽灰序号 + 发丝线，无卡片）
/// - 实时匹配结果流：行内 44dp 封面 + 书名 + 「播讲人 · N 回全」，行间发丝线，
///   点击整行直接开播
class SearchView extends StatefulWidget {
  final AppState state;
  final CoverPalette palette;
  final Future<void> Function(String bookId) onOpenBook;
  final void Function(String bookId, int episodeIndex)? onOpenEpisode;
  final VoidCallback onClose;

  /// 打开时就填好的关键词（点「名家」气泡进来时用演播者名，落地即是他全部作品）。
  final String? initialQuery;

  /// 打开时就选中的分类（点发现页题材胶囊进来时用）：空关键词 + 分类过滤
  /// 就是这个类别的全部书目，无需用户再敲字。
  final String? initialCategory;

  /// 是否自己接管系统返回键。Shell 里搜索页与播放页可能同时挂载（点开一本
  /// 书时搜索页只是被盖住），返回键必须由 Shell 一处收口，那里传 false。
  /// 单独 pump 这个页面的测试保持默认 true，行为不变。
  final bool handleSystemBack;

  /// 有声书优先：同一份结果里，「有声书」铺在上面、「歌曲」折成一行。
  ///
  /// 默认 false（听书那页一直是有声书在前，音乐 App 里点「听书」胶囊进来也
  /// 该是有声书在前）。这里不读 [ModeScope] —— 内容模式已经收口成音乐，
  /// 再用模式推断「谁在前」只会得到「歌在前」，与这一页的用途相反。
  final bool bookFirst;

  /// 测试可注入受控的搜索服务，验证防抖与在途请求作废逻辑。
  final BookSearchService? searchService;

  const SearchView({
    super.key,
    required this.state,
    required this.palette,
    required this.onOpenBook,
    this.onOpenEpisode,
    required this.onClose,
    this.initialQuery,
    this.initialCategory,
    this.handleSystemBack = true,
    this.bookFirst = false,
    this.searchService,
  });

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final ScrollController _scroll = ScrollController();
  late final IosCollapseTracker _collapse = IosCollapseTracker();
  // 顶栏只吃 ValueListenable；用一层 notifier 把 ChangeNotifier 的通知桥过去。
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  void _mirrorProgress() => _progress.value = _collapse.value;

  /// 聚焦状态变化驱动「取消」滑入/滑出；IosSearchField 本身也监听同一个节点
  /// 来渲染胶囊的聚焦态，两处都只在这一处 setState。
  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  String _keyword = '';
  int _categoryIndex = 0;

  /// 五路并行取数 + 去重 + 排序（与音乐搜索页的「听书」结果面共用同一份实现）。
  /// 注入服务时完全不碰下面五路客户端：它们既不该被创建，也不该由本页关闭。
  late final BookSearchService _books =
      widget.searchService ?? _createOwnedSearchService();

  BookSearchService _createOwnedSearchService() {
    final remote = RemoteCatalog(HttpClient());
    final kuwo = KuwoCatalog(HttpClient());
    final qtfm = QtfmCatalog(HttpClient());
    final bili = BiliCatalog(HttpClient());
    final netease = NeteaseCatalog(NeteaseClient());
    _ownedRemote = remote;
    _ownedKuwo = kuwo;
    _ownedQtfm = qtfm;
    _ownedBili = bili;
    _ownedNetease = netease;
    return BookSearchService(
      remote: remote,
      kuwo: kuwo,
      qtfm: qtfm,
      bili: bili,
      netease: netease,
    );
  }

  /// 只有本页自己建的客户端才记在这里（注入 service 时全是 null）。
  RemoteCatalog? _ownedRemote;
  KuwoCatalog? _ownedKuwo;
  QtfmCatalog? _ownedQtfm;
  BiliCatalog? _ownedBili;
  NeteaseCatalog? _ownedNetease;

  /// 点开在线书目时仍需要各源自己的 loadBook；拿本页拥有的那份，拿不到就
  /// 复用注入 service 暴露的那一份，不再为此新建 HttpClient。
  RemoteCatalog get _remote => _ownedRemote ?? _books.remote;
  KuwoCatalog get _kuwo => _ownedKuwo ?? _books.kuwo;
  QtfmCatalog get _qtfm => _ownedQtfm ?? _books.qtfm;
  BiliCatalog get _bili => _ownedBili ?? _books.bili;
  NeteaseCatalog get _netease => _ownedNetease ?? _books.netease;
  List<RemoteBook> _songHits = const [];
  List<RemoteBook> _remoteHits = const [];
  bool _remoteLoading = false;
  String? _remoteFailed;
  String? _openingRemoteId; // 正在拉集表的那本（行尾显示转圈）
  Timer? _remoteDebounce;
  int _remoteSeq = 0;

  /// 这次搜索实际发给源站的词（原词 + 拆词 + 拼音扩展），表头如实回显。
  List<String> _sentTerms = const [];

  /// 次要那一段是否展开（音乐模式折书 / 听书模式折歌）。
  ///
  /// 默认折叠：搜「周杰伦」时用户要的是歌，把 8 部同名有声书铺在上面等于让
  /// 他去翻；但也不能藏起来消失 —— 折成一行「还有 N 部有声书」，点一下就在
  /// 下面接着展开。词一变就折回去，免得上一次的展开状态带到新结果里。
  bool _secondaryOpen = false;

  /// 拼音扩展用的词表：本应用已知的检索词与演播者名。
  ///
  /// 只有这些词能被拼音翻回汉字 —— 没有通用「拼音→汉字」词典，
  /// 也不该为了一次搜索塞一个进来。打 sxj / stf 这类首字母时，
  /// 命中谁就把谁翻出来再去问源站。
  List<String> get _dictionary => [
    ...HomeFeed.cachedKeywords,
    ...HomeFeed.artistNames,
  ];

  final List<String> _history = [];

  /// 胶囊 = 交给源站的**检索词**，不是源站分类。
  ///
  /// 这些词取自源站首页的栏目名（[HomeFeed.cachedKeywords]，首页加载时抓回
  /// 来），但点一下仍然是「拿这个词再搜一次」—— 源站没开放「按栏目列书」
  /// 的接口（回声带 classid 但传进去会被忽略，酷我听书响应里压根没有分类
  /// 字段），所以界面文案不该让人以为在切分类。首页还没加载完时只剩「全部」。
  List<String> get _quickQueries => ['全部', ...HomeFeed.cachedKeywords];

  /// 听书模式的空态种子词：常见演播者与书目，敲下去源站就有结果。
  static const List<String> _seedQueriesBook = [
    '单田芳',
    '郭德纲',
    '白眉大侠',
    '岳飞传',
    '隋唐演义',
    '三侠五义',
    '三国演义',
    '西游记',
  ];

  /// 音乐模式的空态种子词：全填歌手名。歌名差一个字就搜不到，歌手名在网易云、
  /// QQ、酷狗三个源上都能命中一串 —— 空态点一下就该有东西，不能点完还是空的。
  static const List<String> _seedQueriesMusic = [
    '周杰伦',
    '李荣浩',
    '邓紫棋',
    '五月天',
    '林俊杰',
    '陈奕迅',
    '薛之谦',
    '毛不易',
  ];

  static List<String> _seedQueries(bool music) =>
      music ? _seedQueriesMusic : _seedQueriesBook;

  /// 听书模式的 12 个源站顶级栏目，顺序即源站顺序（[EchoCategories.tops]）。
  static List<String> get _bookCategories =>
      EchoCategories.tops.values.map((c) => c.name).toList(growable: false);

  /// 音乐模式的 12 个曲风（键与 [kMusicGenreTiles] 一致）。源站没开放「按曲风
  /// 列歌」的接口，点一下就是拿这个词再搜一次，与听书栏目同样的玩法。
  static List<String> get _musicCategories =>
      kMusicGenreTiles.keys.toList(growable: false);

  /// 两种模式各一套题材格 —— 音乐模式还给听书栏目，用户就会以为点哪都只有书。
  static List<String> _topCategories(bool music) =>
      music ? _musicCategories : _bookCategories;

  @override
  void initState() {
    super.initState();
    _collapse.bind(_scroll);
    _collapse.addListener(_mirrorProgress);
    _focusNode.addListener(_onFocusChanged);
    // 带关键词进来（点「名家」气泡）：首帧就该有结果，不用等用户再敲一次。
    final seed = widget.initialQuery?.trim() ?? '';
    if (seed.isNotEmpty) {
      _controller.text = seed;
      _keyword = seed;
    }
    // 带分类进来（点发现页题材）：直接选中那一档，空关键词即列出该类别全部。
    final seedCategory = widget.initialCategory?.trim() ?? '';
    if (seedCategory.isNotEmpty) {
      final index = _quickQueries.indexOf(seedCategory);
      if (index > 0) _categoryIndex = index;
      // 题材名直接当关键词交给源站：本地库已经不参与搜索结果了。
      _controller.text = seedCategory;
      _keyword = seedCategory;
    }
    _controller.addListener(() {
      final kw = _controller.text.trim();
      if (kw == _keyword) return;
      setState(() {
        _keyword = kw;
        _secondaryOpen = false;
      });
      _scheduleRemote(kw);
    });
    // 打开时不自动弹键盘：搜索框已浮在底部，落地先让用户看清
    // 「按题材 / 按曲风」分类格与热词；带词进来时只把光标放到末尾，
    // 用户轻点胶囊才聚焦。按分类浏览本来就不抢焦点。
    if (seed.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _controller.selection = TextSelection.collapsed(offset: seed.length);
      });
    }
    // 带词 / 带分类进来要真的搜一次。
    //
    // 为什么不能只靠上面那两行 `_controller.text = ...`：listener 是在它们之后
    // 才挂上的（见上面），写 text 触发不到 `_scheduleRemote`，于是 `_keyword`
    // 非空、结果表却是空的，首屏直接落进「没有找到结果」的假空态。
    // 等一帧再发：让首帧先把搜索框与大标题画出来，别让一次网络往返挡住开场。
    final seeded = _keyword;
    if (seeded.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // 这一帧之内用户可能已经改了词：只有在还是同一个词时才补发，
        // 否则会拿旧词盖掉 listener 刚排下的那次新搜索。
        if (mounted && _keyword == seeded && _remoteHits.isEmpty) {
          _fetchRemote(seeded);
        }
      });
    }
  }

  @override
  void dispose() {
    _remoteDebounce?.cancel();
    if (widget.searchService == null) {
      // 只有本页创建的 service 才归本页关；注入的 service 由持有者负责。
      _books.dispose();
    }
    _controller.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _collapse.removeListener(_mirrorProgress);
    _collapse.dispose();
    _progress.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _search(String kw) {
    _controller.text = kw;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: kw.length),
    );
    if (kw.isNotEmpty && !_history.contains(kw)) {
      setState(() => _history.insert(0, kw));
    }
  }

  /// 关键词停下 350ms 再去问源站：打字过程中每敲一个字都发请求既浪费也容易被打回。
  void _scheduleRemote(String kw) {
    _remoteDebounce?.cancel();
    _remoteSeq++;
    if (kw.length < 2) {
      if (_remoteHits.isNotEmpty ||
          _songHits.isNotEmpty ||
          _remoteLoading ||
          _remoteFailed != null ||
          _sentTerms.isNotEmpty) {
        setState(() {
          _songHits = const [];
          _remoteHits = const [];
          _sentTerms = const [];
          _remoteLoading = false;
          _remoteFailed = null;
        });
      }
      return;
    }
    _remoteDebounce = Timer(
      const Duration(milliseconds: 350),
      () => _fetchRemote(kw),
    );
    setState(() {
      _songHits = const [];
      _remoteHits = const [];
      _sentTerms = const [];
      _remoteLoading = false;
      _remoteFailed = null;
    });
  }

  Future<void> _fetchRemote(String kw) async {
    final seq = ++_remoteSeq;
    setState(() {
      _remoteLoading = true;
      _remoteFailed = null;
    });
    // 拆词、拼音回填、五路并行、去重、排序、单集补名全在 BookSearchService 里：
    // 音乐搜索页的「听书」结果面用的是同一份实现，名次与条数必须完全对得上。
    try {
      final hits = await _books.search(
        kw,
        dictionary: _dictionary,
        includeSongs: true,
      );
      if (!mounted || seq != _remoteSeq) return;
      _sentTerms = hits.terms;
      setState(() {
        _songHits = hits.songs;
        _remoteHits = hits.books;
        _remoteLoading = false;
        // 两个源都没给东西才提失败：单源沉默是常事，不该吓用户。
        _remoteFailed = hits.books.isEmpty ? '源站暂时没响应' : null;
      });
    } catch (_) {
      if (!mounted || seq != _remoteSeq) return;
      setState(() {
        _songHits = const [];
        _remoteHits = const [];
        _remoteLoading = false;
        _remoteFailed = '源站暂时没响应';
      });
    }
  }

  /// 点在线书目：现拉整本集表，收进内存库，再走原有的开播链路。
  Future<void> _openRemote(RemoteBook rb) async {
    if (_openingRemoteId != null) return;
    _focusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    setState(() => _openingRemoteId = rb.localId);
    try {
      if (rb.sourceId == RemoteBook.t78) {
        throw const RemoteCatalogException('该听书源已下线，请改用其他听书源');
      }
      final book = switch (rb.sourceId) {
        RemoteBook.kuwo => await _kuwo.loadBook(rb),
        RemoteBook.kuwoTs => await _kuwo.loadTingshuBook(rb),
        RemoteBook.qtfm => await _qtfm.loadBook(rb),
        RemoteBook.bili => await _bili.loadBook(rb),
        // 歌的单集表本地拼（不打网络），直链等开播才换。
        RemoteBook.netease => await _netease.loadBook(rb),
        // 三平台里只有网易云有整本目录接口；QQ/酷狗的「书」是单曲，集表本地
        // 拼（一首歌一条音轨），直链等开播那一刻才去换。
        RemoteBook.qq || RemoteBook.kugou => musicBookOfRemote(rb),
        _ => await _remote.loadBook(rb),
      };
      widget.state.adoptRemote(book);
      // 从「歌曲 N」里点的一首：那一整段就是本次的播放队列。搜索页拿到的是
      // RemoteBook，队列里存 BookAudio，所以按 id 定位起点（见 song_queue.dart）。
      if (rb.sourceId == RemoteBook.netease && _songHits.isNotEmpty) {
        enqueueBooks(widget.state, <BookAudio>[
          for (final s in _songHits) musicBookOfRemote(s),
        ], book.id);
      }
      if (!mounted) return;
      await widget.onOpenBook(book.id);
    } catch (_) {
      if (!mounted) return;
      showToast('无法打开《${rb.title}》，请稍后重试');
    } finally {
      if (mounted) setState(() => _openingRemoteId = null);
    }
  }

  /// 结果区的状态行：只报「在查 / 失败 / 按哪些词搜」，不报条数 ——
  /// 条数已经由分段头「歌曲（N）」如实说了，同一屏说两遍是噪音。
  /// 结果区状态行：只说「在查什么 / 查失败 / 按哪些词搜」。
  /// 条数交给分段头「歌曲 N」——同一屏里把同一个数字说两遍只是噪音。
  Widget _resultStatus(
    bool dark,
    double tracking, {
    bool debouncing = false,
  }) {
    final total = _songHits.length + _remoteHits.length;
    final waiting = _remoteLoading || debouncing;
    final String note;
    if (waiting) {
      note = total == 0 ? '正在向源站查询…' : '还在查别的源站…';
    } else if (_remoteFailed != null && total == 0) {
      note = _remoteFailed!;
    } else if (_sentTerms.length > 1) {
      note = '按「${_sentTerms.join(" / ")}」搜';
    } else {
      note = '';
    }
    if (note.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        IosKit.rowInset,
        8,
        IosKit.rowInset,
        2,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.footnote(tracking)
                  .copyWith(color: MeiloSkin.sub(dark)),
            ),
          ),
          if (waiting) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 12,
              height: 12,
              child: const CupertinoActivityIndicator(radius: 7),
            ),
          ],
        ],
      ),
    );
  }

  /// 分段小标题用 iOS 分组头：条数进标题，省掉单独的数字行。
  Widget _groupHeader(String label, int count) {
    return IosSectionHeader(
      '$label（$count）',
      padding: const EdgeInsets.fromLTRB(
        IosKit.rowInset,
        20,
        IosKit.rowInset,
        8,
      ),
    );
  }

  Widget _foldRow(String label, bool dark, double tracking) {
    return Pressable(
      onTap: () => setState(() => _secondaryOpen = !_secondaryOpen),
      builder: (context, pressed) {
        final color = pressed ? MeiloSkin.sub(dark) : iosAccent(context);
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: IosKit.rowInset,
            vertical: 14,
          ),
          child: Row(
            children: [
              Icon(
                _secondaryOpen
                    ? AppIcons.chevronUp
                    : AppIcons.chevronDown,
                size: 15,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.subheadline(tracking)
                      .copyWith(color: color, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _remoteRow(RemoteBook rb, bool dark) {
    final named = rb.trackTitle.isNotEmpty;
    final singleLabel = rb.sourceId == RemoteBook.netease ? '单曲' : '单集';
    final parts = <String>[
      if (named) rb.title,
      if (rb.artist.isNotEmpty) rb.artist,
      rb.sourceId == RemoteBook.netease ? rb.sourceLabel : '${rb.sourceLabel}源',
      if (named || rb.isSingle)
        rb.trackSeconds > 0
            ? '$singleLabel ${BookMeta.formatDuration(rb.trackSeconds)}'
            : singleLabel
      else if (rb.episodeCount > 0)
        '${rb.episodeCount} 集',
    ];
    return IosListRow(
      leading: CoverArt(url: rb.cover, size: 44, radius: 7),
      title: named ? rb.trackTitle : rb.title,
      subtitle: parts.join(' · '),
      trailing: _openingRemoteId == rb.localId
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CupertinoActivityIndicator(radius: 8),
            )
          : Icon(
              AppIcons.arrowUpRight,
              size: 15,
              color: MeiloSkin.faint(dark),
            ),
      onTap: () => _openRemote(rb),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final quickQueries = _quickQueries;
    if (_categoryIndex >= quickQueries.length) _categoryIndex = 0;
    final selectedCategory = _categoryIndex == 0
        ? null
        : quickQueries[_categoryIndex];
    final hasKeyword = _keyword.isNotEmpty;
    final isShowingResults = hasKeyword || selectedCategory != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && widget.handleSystemBack) widget.onClose();
      },
      child: DecoratedBox(
        decoration: MeiloSkin.pageDecoration(dark),
        child: Scaffold(
          // 搜索页是**整页**，不是盖在内容上的浮层：画布由外层
          // pageDecoration 铺满（纯色 / 渐变 / 封面取色三种模式同源），
          // Scaffold 自己透明 —— 否则首页封面、设置页行文字会从缝里透上来。
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          body: SafeArea(
          bottom: false,
          // 顶栏与大标题进滚动流；搜索框钉在底部悬浮玻璃 Dock 上，
          // 内容滚到它下面去（真玻璃要有东西可折射），末尾留白保证不遮挡。
          child: Stack(
            children: <Widget>[
              CustomScrollView(
                controller: _scroll,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: IosTopBarDelegate(
                      progress: _progress,
                      // 折叠后才需要名字：写死「搜索」会和下面 34sp 大标题撞成两个同名标题。
                      title: _keyword.isEmpty ? null : _keyword,
                      dark: dark,
                      actions: [_closeButton(dark)],
                      // 顶栏底衬取画布最顶端的颜色：渐变风格下不会比背景差一档。
                      backgroundColor: MeiloSkin.pageTop(dark),
                    ),
                  ),
                  SliverToBoxAdapter(child: _searchHeader(dark, tracking)),
                  // 空态第一屏让分类格「按题材 / 按曲风」干净呈现；
                  // 聚焦或有内容时再露出横滑热词药丸，方便快速改词。
                  if (isShowingResults || _focusNode.hasFocus)
                    SliverToBoxAdapter(
                      child: _categoryStrip(dark, tracking, quickQueries),
                    ),
                  if (isShowingResults)
                    ..._resultSlivers(
                      dark,
                      tracking,
                      hasKeyword: hasKeyword,
                      selectedCategory: selectedCategory,
                    )
                  else
                    ..._preStateSlivers(dark, tracking),
                ],
              ),
              // iOS 26 悬浮玻璃搜索栏：键盘弹起贴键盘，平时浮在迷你条上方。
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IosFloatingSearchDock(
                  controller: _controller,
                  focusNode: _focusNode,
                  placeholder: '搜索书名、演播者或拼音',
                  autofocus: false,
                  textStyle: MeiloType.body(tracking),
                  placeholderStyle: MeiloType.subheadline(tracking),
                  iconColor: MeiloSkin.faint(dark),
                  clearSemanticLabel: '清空搜索',
                  dark: dark,
                  hasActiveTrack: widget.state.hasActiveTrack,
                  onSubmitted: (kw) {
                    _search(kw.trim());
                    _focusNode.unfocus();
                  },
                  actionKey: (_controller.text.isNotEmpty || _focusNode.hasFocus)
                      ? const ValueKey('search-cancel-btn')
                      : const ValueKey('search-close-btn'),
                  actionSemanticLabel:
                      (_controller.text.isNotEmpty || _focusNode.hasFocus)
                          ? '取消搜索'
                          : '关闭搜索',
                  onActionTap: () {
                    if (_controller.text.isNotEmpty || _focusNode.hasFocus) {
                      _search('');
                      _focusNode.unfocus();
                    } else {
                      widget.onClose();
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _closeButton(bool dark) {
    // 与 MusicSearchView 一致：38×38 液态玻璃圆钮，外套 44×44 命中区。
    // 沿用 Material 的圆头 ✕：既有测试用 AppIcons.close 认关闭按钮。
    return SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: Semantics(
          label: '关闭搜索',
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onClose,
            child: IosGlassPillButton(
              dark: dark,
              width: 38,
              height: 38,
              haptic: false,
              onTap: widget.onClose,
              child: Icon(
                AppIcons.close,
                size: 19,
                color: MeiloSkin.text(dark),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchHeader(bool dark, double tracking) {
    // 顶部只剩随滚动淡出的大标题；搜索框已移到屏幕底部悬浮玻璃 Dock。
    return ValueListenableBuilder<double>(
      valueListenable: _progress,
      builder: (context, p, child) => Opacity(
        key: const ValueKey<String>('book-search-large-title'),
        opacity: (1.0 - p * 1.45).clamp(0.0, 1.0),
        child: IgnorePointer(ignoring: p > 0.45, child: child),
      ),
      child: const IosLargeTitle('搜索'),
    );
  }

  Widget _categoryStrip(bool dark, double tracking, List<String> quickQueries) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
        scrollDirection: Axis.horizontal,
        itemCount: quickQueries.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final isSelected = _categoryIndex == i;
          final selectedColor = iosAccent(context);
          return Center(
            child: SurfaceChip(
              label: quickQueries[i],
              selected: isSelected,
              selectedColor: selectedColor,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              labelStyle: MeiloType.footnote(tracking).copyWith(
                color: isSelected
                    ? MeiloAccent.content(selectedColor)
                    : MeiloSkin.text(dark),
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
              dark: dark,
              onTap: () {
                setState(() => _categoryIndex = i);
                if (i == 0) {
                  _search('');
                } else {
                  _search(quickQueries[i]);
                }
              },
            ),
          );
        },
      ),
    );
  }

  /// 末尾留白 / 空态底部让位的高度。
  ///
  /// `calculateBottomInset` 已按全站口径计入常驻底栏、安全区与可选 MiniPlayer
  /// （实测路径为整簇高度，回退路径含迷你条），这里只补悬浮搜索 Dock 的净空。
  double get _bottomInset => calculateBottomInset(
        context,
        hasActiveTrack: widget.state.hasActiveTrack,
        measured: widget.state.bottomClusterHeight,
      ) +
      IosFloatingSearchDock.dockHeight +
      (widget.state.hasActiveTrack ? 60 : 16);

  List<Widget> _preStateSlivers(bool dark, double tracking) {
    // 空态的三个入口（试试这些 / 按题材）都得跟着模式走：音乐模式下还给听书的
    // 演播者与栏目，用户点哪个都只出书 —— 这正是「音乐是不是没了」的来源。
    final music = ModeScope.maybeOf(context)?.isMusic ?? false;

    Widget chipRow(Iterable<String> words) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          0,
          IosKit.rowInset,
          4,
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final word in words)
              SurfaceChip(
                label: word,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                labelStyle: MeiloType.footnote(tracking)
                    .copyWith(color: MeiloSkin.text(dark)),
                dark: dark,
                onTap: () => _search(word),
              ),
          ],
        ),
      );
    }

    return [
      SliverList(
        delegate: SliverChildListDelegate([
          if (_history.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                IosKit.rowInset,
                20,
                IosKit.rowInset,
                8,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '历史搜索',
                      style: MeiloType.footnote(tracking).copyWith(
                        color: MeiloSkin.sub(dark),
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  Pressable(
                    onTap: () => setState(_history.clear),
                    builder: (context, pressed) {
                      final color = pressed
                          ? MeiloSkin.text(dark)
                          : MeiloSkin.faint(dark);
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              AppIcons.deleteLeft,
                              size: 14,
                              color: color,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '清空',
                              style: MeiloType.caption1(tracking)
                                  .copyWith(color: color),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            chipRow(_history),
          ],
          IosSectionHeader('试试这些'),
          chipRow(_seedQueries(music)),
          IosSectionHeader(music ? '按曲风' : '按题材'),
        ]),
      ),
      // 12 个题材摊成两列色块（照 MeiloX 的「浏览分类」），比一排横滑药丸好点。
      SliverCategoryGrid(labels: _topCategories(music), onTap: _search),
      // 底部留白给悬浮胶囊底栏，免得最后一行被盖住。
      SliverToBoxAdapter(child: SizedBox(height: _bottomInset + 24)),
    ];
  }

  List<Widget> _resultSlivers(
    bool dark,
    double tracking, {
    required bool hasKeyword,
    required String? selectedCategory,
  }) {
    final music =
        !widget.bookFirst && (ModeScope.maybeOf(context)?.isMusic ?? false);
    final songs = hasKeyword ? _songHits : const <RemoteBook>[];
    final primary = music ? songs : _remoteHits;
    final secondary = music ? _remoteHits : songs;

    final bool debouncing = _remoteDebounce?.isActive ?? false;
    if (primary.isEmpty && secondary.isEmpty && (_remoteLoading || debouncing)) {
      return [
        SliverList(
          delegate: SliverChildListDelegate([
            _resultStatus(dark, tracking, debouncing: debouncing),
            SizedBox(height: _bottomInset + 24),
          ]),
        ),
      ];
    }

    if (primary.isEmpty && secondary.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          // 空态是居中的：底下不让出就落进常驻底栏的覆盖带里，
          // 「换个词试试」这句小字会被玻璃压掉半行。
          child: Padding(
            padding: EdgeInsets.only(bottom: _bottomInset),
            child: IosEmpty(
              icon: AppIcons.searchCupertino,
              title: hasKeyword
                  ? '没有找到结果'
                  : selectedCategory != null
                  ? '这个题材还没有结果'
                  : '搜点什么',
              message: hasKeyword
                  ? '未找到与「$_keyword」相关的内容'
                  : selectedCategory != null
                  ? '暂无「$selectedCategory」相关内容'
                  : '输入书名、演播者或题材开始搜索',
            ),
          ),
        ),
      ];
    }

    Widget carded(List<RemoteBook> books) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
        child: IosGroupedCard(
          children: [for (final rb in books) _remoteRow(rb, dark)],
        ),
      );
    }

    final ownLabel = music ? '歌曲' : '有声书';
    final otherLabel = music ? '有声书' : '歌曲';
    final children = <Widget>[_resultStatus(dark, tracking)];

    if (primary.isEmpty) {
      children
        ..add(_groupHeader(otherLabel, secondary.length))
        ..add(carded(secondary));
    } else {
      children
        ..add(_groupHeader(ownLabel, primary.length))
        ..add(carded(primary));
      if (secondary.isNotEmpty) {
        children.add(
          _foldRow(
            music ? '还有 ${secondary.length} 部有声书' : '还有 ${secondary.length} 首歌',
            dark,
            tracking,
          ),
        );
        if (_secondaryOpen) children.add(carded(secondary));
      }
    }
    children.add(SizedBox(height: _bottomInset + 24));

    return [SliverList(delegate: SliverChildListDelegate(children))];
  }
}
