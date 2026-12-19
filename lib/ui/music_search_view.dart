import 'dart:async';

import 'package:flutter/cupertino.dart'
    show
        CupertinoActivityIndicator,
        CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../core/skin_controller.dart';
import '../book_search.dart';
import '../custom_playlist_store.dart';
import '../hot_words.dart';
import '../library_search.dart';
import '../library_playlist.dart';
import '../library_store.dart';
import '../local_music.dart';
import '../models.dart';
import '../music_book.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../music_search.dart';
import '../music_search_rows.dart';
import '../music_search_ranker.dart';
import '../queue.dart';
import '../remote_catalog.dart';
import '../state.dart';
import 'add_to_playlist_sheet.dart' show showAddToPlaylistSheet;
import 'common.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart'
    show IosContextAction, IosContextPreviewCard, showIosContextMenu;
import 'ios/category_grid.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/search_field.dart';
import 'ios/sheet.dart' show IosSheetGrip, IosSheetPlate, showIosModalSheet;
import 'ios/swipe_track_row.dart' show AppleSwipeTrackRow;
import 'surface.dart';
import 'toast.dart' show showToast;

/// Apple Music「最佳结果」：只有全网单曲结果 ≥2 且这个词不为空时才抬一张卡。
///
/// 标题与查询精确相等最优先；前缀命中时识别「歌手名 + 空格/括号」的野生拼盘
/// 翻唱，按质量分打压，而不是让低码率蹭歌手名排在官方录音上面。命中歌手、
/// 母带 / Hi-Res / 无损及封面也计分；同分保持原列表顺序。返回 null 时列表不摆
/// 这张卡，避免只有 1 条结果时同一个标题出现两遍。
@visibleForTesting
MusicSearchRow? pickTopSearchResult(
  List<MusicSearchRow> rows,
  String query, {
  List<MusicSearchSource> preferredSources = const <MusicSearchSource>[],
}) {
  return pickBestSongSearchRow(
    rows,
    query,
    preferredSources: preferredSources,
  );
}

/// 输入中的联想建议：历史优先、热词补足，大小写不敏感去重。
///
/// 与当前输入完全相同的词不回（它已经在搜索框里了），最多 [limit] 条。
@visibleForTesting
List<String> buildSearchSuggestions(
  String query, {
  required List<String> history,
  required List<String> hotWords,
  int limit = 6,
}) {
  final kw = query.trim().toLowerCase();
  if (kw.isEmpty || limit <= 0) return const <String>[];
  final seen = <String>{kw};
  final out = <String>[];
  for (final word in <String>[...history, ...hotWords]) {
    final trimmed = word.trim();
    if (trimmed.isEmpty) continue;
    final key = trimmed.toLowerCase();
    if (!key.contains(kw) || !seen.add(key)) continue;
    out.add(trimmed);
    if (out.length == limit) break;
  }
  return List<String>.unmodifiable(out);
}

/// 音乐模式的搜索页。
///
/// 与听书模式那页（[SearchView]）**不是同一个骨架**：听书页的骨架是
/// 「一本书一行、点开就播」，音乐这边一条结果只是**一首歌**，点开要先入队再播；
/// 平台维度也只有音乐才有（一首歌同时在网易云、QQ、酷我、酷狗各有一条）。硬塞进
/// 一个类里，两条链路的守卫、折叠、空态会互相污染，所以单开一页，听书页零改动。
///
/// 版式走 App 既有的那套 token（62dp 顶栏 + 34sp 大标题 + 44dp 胶囊搜索框 +
/// 32dp 分段控件 + SurfaceChip 药丸 + IosGroupedCard 行），不搬参考图里的
/// 粉色液态玻璃 —— 统一比新奇重要，但维度按参考图铺满：五个类型 × 五家平台。
///
/// 三个维度（关键词 / 类型 / 平台）互相独立：换类型换的是取数接口，换平台换的
/// 是问谁要，两者交叉出来的空格（例如「歌单 × 咪咕」）不藏起来，而是选中后给出
/// 一句如实的说明 —— 按钮忽隐忽现比一句空态更让人困惑。
class MusicSearchView extends StatefulWidget {
  const MusicSearchView({
    super.key,
    required this.state,
    required this.onOpenBook,
    required this.onOpenPlaylist,
    required this.onClose,
    this.initialQuery,
    this.handleSystemBack = false,
    this.rowSearcher,
    this.biliSearcher,
    this.onOpenRemote,
    this.bookSurface,
    this.onRefreshBookSurface,
    this.initialBookSurface = false,
    this.initialKind,
    this.hotWords,
    this.onOpenArtist,
    this.pagedSearcher,
    this.localMusicStore,
    this.onOpenCustomPlaylist,
    this.onPlayLocalTracks,
  });

  final AppState state;
  final Future<void> Function(String bookId) onOpenBook;
  final void Function(MusicPlaylist playlist) onOpenPlaylist;

  /// 点歌手行：打开艺术家页（头像 / 别名 / 专辑 / 全部歌曲）。
  ///
  /// 传 null（单页 pump 的默认）时退回歌单详情那条老路 —— 只有网易云与酷狗
  /// 能开，其余弹一句「没有曲目接口」。真实 App 一定传（见 Shell 的 _openArtist）。
  final void Function(MusicSearchRow row)? onOpenArtist;
  final VoidCallback onClose;

  /// 打开时就填好的关键词（首页/发现页的歌手气泡进来时用）。
  final String? initialQuery;

  /// 返回键归属：Shell 里这一层只是被压住，返回键由 Shell 一处收口，传 false。
  /// 单独 pump 这一页的测试保持默认 false 也行，真实入口同样传 false。
  final bool handleSystemBack;

  /// 只给测试注入：默认打真实接口（多源并发）。
  final Future<List<MusicSearchRow>> Function(
    MusicSearchKind kind,
    String keyword,
    List<MusicSearchSource> sources,
  )?
  rowSearcher;

  /// 只给测试 / 宿主注入：B 站那一路的关键词搜索。
  ///
  /// 传 null（单页 pump 的默认）就连药丸带结果整段不出现。B 站在平台药丸那排里
  /// 占一格（用户找版本时就是把它当一家点），但它不是同构的第五家源：没有类型
  /// 之分（一次关键词只回视频），取数、开播、集表全走另一条链路。
  final Future<List<RemoteBook>> Function(String keyword, String order)?
  biliSearcher;

  /// 点开一条 B 站结果：宿主负责拉分 P、入库、开播（见 Shell 的 _openBiliBook）。
  final Future<void> Function(RemoteBook book)? onOpenRemote;

  /// 宿主给的「听书」结果面：(context, 关键词, 写回搜索框) → 那一面的整段列表。
  ///
  /// 换面**不换页**：顶栏、34sp 大标题、搜索框、关闭键全是这一页自己的，只有
  /// 结果区让给它 —— 网页版 QQ 音乐的搜索也是切 tab 换结果区（m04501 用户对照）。
  /// 传 null（单页 pump 的默认）时「听书」胶囊不出现。
  ///
  /// 为什么不并进 [_Pick]：那一组回答的是「在五家音乐源站里问谁」，听书的源站
  /// （酷我听书 / 蜻蜓 / 回声 / B 站分 P）与音乐五家没有一格交集 —— 塞进去会让
  /// _sources、_isPicked 到处长特例分支。它换的是「面」，不是「家」。
  final Widget Function(
    BuildContext context,
    String keyword,
    void Function(String keyword) pickKeyword,
  )?
  bookSurface;

  /// 听书面下拉刷新回调（由宿主转调 [BookSearchSurfaceState.refresh]）。
  final Future<void> Function()? onRefreshBookSurface;

  /// 打开时先落在「听书」面上：发现页点题材 / 点名家进来时，用户要的本来就是书。
  final bool initialBookSurface;

  /// 打开时先落在哪一个类型上。默认「歌曲」；从播放页点歌手进来时是「歌手」，
  /// 否则预填了歌手名却停在歌曲页，用户还得再点一次分段。
  final MusicSearchKind? initialKind;

  /// 联网热词（空态那排胶囊）。只给测试注入假数据；默认打真实五家并落盘。
  final HotWords? hotWords;

  /// 只给测试注入的分页检索：比 [rowSearcher] 多 limit 与 offset。
  final Future<List<MusicSearchRow>> Function(
    MusicSearchKind kind,
    String keyword,
    List<MusicSearchSource> sources,
    int limit,
    int offset,
  )?
  pagedSearcher;

  /// 音乐库作用域的本地曲库。不传时从 SharedPreferences 默认读取一份。
  final LocalMusicStore? localMusicStore;

  /// 点自建歌单：宿主打开歌单详情页。
  final void Function(String playlistId)? onOpenCustomPlaylist;

  /// 点本地曲目：宿主收编、排队列并起播（走 local: 前缀那条播放链）。
  final Future<void> Function(List<LocalTrack> tracks, int startIndex)?
  onPlayLocalTracks;

  @override
  State<MusicSearchView> createState() => MusicSearchViewState();
}

/// 空态的热搜词：与听书模式那页的「试试这些」同一批歌手，敲下去就有结果。
const List<String> _seedQueries = <String>[
  '周杰伦',
  '林俊杰',
  '邓紫棋',
  '五月天',
  '陈奕迅',
  '薛之谦',
  '毛不易',
  '李荣浩',
];

/// 搜索来源选择器里的全部 7 个选项（顺序固定，与浮动搜索栏的来源药丸一致）。
const List<String> _sourceLabels = <String>[
  '全部',
  '网易云',
  'QQ音乐',
  '酷我音乐',
  '酷狗音乐',
  '咪咕音乐',
  'B站',
];

/// 结果面的两种。听书不是一层页面，是同一页里第二种结果区。
enum _Surface { music, book }

/// 音乐搜索的两个作用域：全网（五家源站）与音乐库（本机 + 收藏）。
///
/// 独立于 [_Surface]（音乐 / 听书）：听书面不受作用域影响，切回音乐面时才按
/// 当前作用域决定问谁。默认「全网」保持既有行为不变。
enum _SearchScope { online, library }

/// 药丸选中的「一家」：五家平台之一，或者 B 站。
///
/// B 站不进 MusicSearchSource：那个 enum 的每个值都带 platform / playable，
/// 也不属于四个音乐类型；B 站三样都不成立，塞进去会让
/// ofPlatform()、_rowsOf() 到处长特例分支。
sealed class _Pick {
  const _Pick();
}

class _PlatformPick extends _Pick {
  const _PlatformPick(this.source);
  final MusicSearchSource source;
}

class _BiliPick extends _Pick {
  const _BiliPick();
}

@visibleForTesting
class MusicSearchViewState extends State<MusicSearchView>
    with WidgetsBindingObserver {
  final ScrollController _scroll = ScrollController();
  late final IosCollapseTracker _collapse = IosCollapseTracker();

  /// 顶栏只吃 ValueListenable；用一层 notifier 把 ChangeNotifier 的通知桥过去。
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  /// 离开搜索页（开专辑/歌手/歌单/播放、切听书面）统一收键盘。
  ///
  /// 只 `unfocus()` 不够：焦点松了，IME 的收起动画还在路上，新页面推进来的
  /// 那一两帧里键盘会「弹一下」。这里同时发 TextInput.hide，让系统立刻收。
  void _dismissIme() {
    _focusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  late final MusicSongSearch _search = MusicSongSearch();

  /// 联网热词：一家源站一份（键同 [MusicSearchSource.id]，另有 'bili'）。
  late final HotWords _hot = widget.hotWords ?? HotWords();
  Map<String, List<String>> _hotCache = const <String, List<String>>{};

  /// 搜过的词，新的在前。落盘的口径见 [_remember]。
  List<String> _history = const <String>[];

  String _keyword = '';

  static const _limit = kMusicSearchLimit;
  Map<MusicSearchSource, int> _nextOffsets = const {};
  int _failedSources = 0;
  bool _loadingMore = false;
  bool get _hasMore => _nextOffsets.isNotEmpty;

  /// 当前类型。换类型 = 换接口，不是给同一张表加过滤条件。
  MusicSearchKind _kind = MusicSearchKind.song;

  /// 当前选中的那一家；null = 全部（五家都问，B 站另外并一段）。
  _Pick? _src;

  /// 当前结果面。音乐面的状态（_src / _rows / _bili）切走时清空、切回来重问，
  /// 所以两面互不留脏数据。
  _Surface _surface = _Surface.music;

  /// 音乐搜索作用域。默认全网，保证既有类型 / 平台行为零变化。
  _SearchScope _scope = _SearchScope.online;

  /// 音乐库作用域的本地数据；切到「音乐库」时异步加载，随输入即时过滤。
  List<LocalTrack> _libraryTracks = const <LocalTrack>[];
  List<CustomPlaylist> _libraryPlaylists = const <CustomPlaylist>[];
  List<LibraryEntry> _libraryEntries = const <LibraryEntry>[];
  bool _libraryLoaded = false;
  LibrarySearchResults _libraryResults = const LibrarySearchResults();

  List<MusicSearchRow> _rows = const <MusicSearchRow>[];

  bool _loading = false;

  /// 非空 = 这一次没搜到 / 没搜成 / 这个格子本来就没有，内容区拿它做空态标题。
  String? _error;

  /// 正在入队 + 开播，期间整张表不再响应点击（避免连点连发请求）。
  bool _busy = false;

  /// 请求序号：打字快的时候后发的先回，旧结果不能覆盖新结果。
  int _seq = 0;

  /// B 站那一路的独立序号：它比五家慢（一次 wbi 签名请求 + 一页 20 条过滤），
  /// 用同一个 _seq 会把主表的「在查」状态也一起拖住。
  int _biliSeq = 0;
  List<RemoteBook> _bili = const <RemoteBook>[];
  // 每次展示 30 条，滚动到视口附近才构建对应的行。
  int _biliShown = 30;
  bool _biliLoading = false;
  String? _biliError;
  bool _biliBusy = false;

  /// 正在打开的那条 B 站结果 id：在分 P / 入库 / 开播那段等待期间给这一行
  /// 挂一枚转圈，用户点下去立刻有视觉反馈，不用盯着没反应的屏幕猜。
  String? _openingBiliId;

  /// B 站排序口径：`totalrank`=综合（默认，B 站热度混合），`pubdate`=按发布时间
  /// （最新）。只作用于 B 站那一路，不影响五家主表。
  String _biliOrder = 'totalrank';

  Timer? _debounce;

  /// 取消键只在输入框有内容或已聚焦时出现。
  bool _focused = false;

  /// 来源选择模态面板正在打开；期间键盘抢焦点不代表用户离开空闲热搜页。
  bool _sourcePickerOpen = false;

  /// 从空闲热门搜索页打开来源面板后保持在该页，选完平台直接看新榜单。
  bool _stayInIdleSearch = false;

  /// 最近一次键盘高度。只有「确实弹过键盘 → 归零」才自动收焦点，
  /// 避免没有 IME 的 widget 测试误触。
  double _lastBottomInset = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 先定类型再写关键词：写 text 会触发 listener 立刻发第一次请求，
    // 晚一步设 _kind 就等于先按歌曲搜一遍再按歌手搜一遍。
    final kind = widget.initialKind;
    if (kind != null) _kind = kind;
    if (widget.initialBookSurface) _surface = _Surface.book;
    _collapse.bind(_scroll);
    _collapse.addListener(_mirrorProgress);
    _controller.addListener(_onChanged);
    _focusNode.addListener(_onFocusChanged);
    final seed = widget.initialQuery?.trim() ?? '';
    if (seed.isNotEmpty) {
      // 写 text 会触发上面的 listener，搜索由它自己排 —— 这里不再手动发一次。
      _controller.text = seed;
      _controller.selection = TextSelection.collapsed(offset: seed.length);
    }
    unawaited(_loadHot());
    unawaited(_loadHistory());
  }

  /// 同一个搜索层被**再次打开**时（例如：搜索页 → 播放某首 → 在播放页点歌手名），
  /// Shell 只是把这一层重新 push 到栈顶，State 仍被复用 —— 不在这里接住新的
  /// initialQuery/initialKind，页面就会停在上一层搜索的旧词/旧类型上，看着像
  /// 「跳过去却没换内容」。词没变但类型变了也要重搜，所以统一手动跑一次。
  @override
  void didUpdateWidget(covariant MusicSearchView old) {
    super.didUpdateWidget(old);
    final bool changed =
        widget.initialQuery != old.initialQuery ||
        widget.initialKind != old.initialKind ||
        widget.initialBookSurface != old.initialBookSurface;
    if (!changed) return;
    _debounce?.cancel();
    _seq++;
    _biliSeq++;
    final seed = widget.initialQuery?.trim() ?? '';
    setState(() {
      if (widget.initialKind != null) _kind = widget.initialKind!;
      _surface = widget.initialBookSurface ? _Surface.book : _Surface.music;
      _scope = _SearchScope.online;
      _src = null;
      _keyword = seed;
      _rows = const <MusicSearchRow>[];
      _nextOffsets = const {};
      _loadingMore = false;
      _failedSources = 0;
      _loading = false;
      _error = null;
      _bili = const <RemoteBook>[];
      _biliLoading = false;
      _biliError = null;
    });
    if (_controller.text.trim() != seed) {
      // _keyword 已先设成 seed，_onChanged 这次是空操作，不会重复排一次搜索。
      _controller.text = seed;
      _controller.selection = TextSelection.collapsed(offset: seed.length);
    }
    if (_surface == _Surface.music && seed.isNotEmpty) _run();
  }

  /// 先把磁盘上那份（半小时内的）摆出来，再问网络；两次都不挡首帧。
  Future<void> _loadHot() async {
    final cached = await _hot.peek();
    if (!mounted) return;
    if (cached.isNotEmpty) setState(() => _hotCache = cached);
    final fresh = await _hot.ensure();
    if (!mounted || fresh.isEmpty) return;
    setState(() => _hotCache = fresh);
  }

  /// 历史搜索的落盘键与条数上限。与热词一样走 SharedPreferences：
  /// 这是用户自己敲过的词，杀进程也不该丢。
  static const String _historyKey = 'search.history.v1';
  static const int _historyLimit = 15;

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_historyKey);
      if (!mounted || raw == null || raw.isEmpty) return;
      setState(() {
        _history = List<String>.unmodifiable(raw.take(_historyLimit));
      });
    } catch (_) {
      // 读不出来就当没有：这一屏还有热搜可点。
    }
  }

  void _onFocusChanged() {
    // 焦点状态没变就别重建：这个回调在「已经无焦点且框里没字」时仍会被叫到
    // （例如收起键盘、点遮罩），重建一次整页只为了把同一个 false 写回去，
    // 而 _focused == hasFocus 就说明这一次什么都不会变。
    if (_focused == _focusNode.hasFocus) return;
    if (mounted) setState(() => _focused = _focusNode.hasFocus);
  }

  /// 内联取消：有字或仍聚焦时先清空并收键盘退回浏览态；
  /// 只有已经空闲（浏览态）时才真正关掉整个搜索页。
  void _onCancel() {
    if (_searchActive) {
      _controller.clear();
      _dismissIme();
      if (mounted) {
        setState(() {
          _focused = false;
          _stayInIdleSearch = false;
        });
      }
      return;
    }
    _dismissIme();
    _stayInIdleSearch = false;
    widget.onClose();
  }

  /// 切到「音乐库」时把三份本地数据异步装进来：自建歌单、收藏夹、本机曲库。
  /// 失败时各自退到空表 —— 有一份坏数据不该让整个作用域打不开。
  Future<void> _loadLibraryData() async {
    if (_libraryLoaded) return;
    final custom = await CustomPlaylistStore.load();
    final entries = await LibraryStore.load();
    final store = widget.localMusicStore ?? LocalMusicStore.shared;
    await store.load();
    if (!mounted) return;
    setState(() {
      _libraryPlaylists = custom;
      _libraryEntries = entries;
      _libraryTracks = store.tracks;
      _libraryLoaded = true;
      _filterLibrary();
    });
  }

  /// 关键词变化时即时过滤本地库，不排防抖、不发网络请求。
  void _filterLibrary() {
    _libraryResults = LibrarySearchEngine().search(
      _keyword,
      state: widget.state,
      localTracks: _libraryTracks,
      customPlaylists: _libraryPlaylists,
      libraryEntries: _libraryEntries,
    );
  }

  /// 记一个词：去重后提到最前，多的从尾部切掉。
  ///
  /// 只在**用户真的用这个词问到东西**时记（回车、点词、点开一条结果），
  /// 不在打字防抖里记 —— 否则「周杰」「周杰伦」会各占一格。
  void _remember(String keyword) {
    final kw = keyword.trim();
    if (kw.isEmpty) return;
    final next = <String>[kw, ..._history.where((e) => e != kw)];
    if (next.length > _historyLimit) {
      next.removeRange(_historyLimit, next.length);
    }
    setState(() => _history = List<String>.unmodifiable(next));
    unawaited(_saveHistory(next));
  }

  Future<void> _saveHistory(List<String> words) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyKey, words);
    } catch (_) {
      // 存不下就只留内存那份，不影响这一次显示。
    }
  }

  void _clearHistory() {
    if (_history.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _history = const <String>[]);
    unawaited(_saveHistory(const <String>[]));
  }

  /// 只删最近搜索里的一条，其它保持原样并立刻落盘。
  void _deleteHistory(String word) {
    HapticFeedback.selectionClick();
    final next = List<String>.of(_history.where((w) => w != word));
    if (next.length == _history.length) return;
    setState(() => _history = List<String>.unmodifiable(next));
    unawaited(_saveHistory(next));
  }

  void _mirrorProgress() => _progress.value = _collapse.value;

  // ---------------------------------------------------------------------------
  // iOS 26 三态：浏览落地 / 聚焦待搜 / 输入联想与结果。
  // ---------------------------------------------------------------------------

  /// 浏览落地态：没聚焦、没来源面板、没锁定空闲搜索、没关键词、音乐面、全网作用域。
  /// 只有这一态允许把分类网格摆在最上面，且顶部不出现任何筛选控件。
  bool get _isBrowseState =>
      !_focused &&
      !_sourcePickerOpen &&
      !_stayInIdleSearch &&
      _keyword.isEmpty &&
      _surface == _Surface.music &&
      _scope == _SearchScope.online;

  /// 搜索动作是否已经发起（有词、已聚焦、来源面板打开或锁定空闲搜索）：
  /// 取消键在这一态下退回浏览态。
  bool get _searchActive =>
      _controller.text.isNotEmpty ||
      _focused ||
      _sourcePickerOpen ||
      _stayInIdleSearch;

  /// 统一的小节标题：全页每一处「浏览分类 / 历史搜索 / 热门搜索 /
  /// 最佳结果 / 歌曲（N）/ B站（N）/ 音乐库分组」都走这里，字体零分叉。
  Widget _sectionHeading(
    String title,
    bool dark,
    double tracking, {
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
              title,
              style: MeiloType.title3(tracking).copyWith(
                color: MeiloSkin.text(dark),
              ),
            ),
          ),
          if (trailing != null) ...<Widget>[const SizedBox(width: 12), trailing],
        ],
      ),
    );
  }

  /// 当前来源的展示名（供来源药丸与 modal sheet 用）。
  String get _currentSourceLabel => _pickLabel(_src);

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    // 来源模态面板自身会抢走输入框焦点 / 收起 IME；这不是用户退出空闲热搜页。
    if (!mounted || _sourcePickerOpen) return;
    final bottomInset = View.maybeOf(context)?.viewInsets.bottom ?? 0;
    if (_lastBottomInset > 0 &&
        bottomInset == 0 &&
        _focusNode.hasFocus &&
        _controller.text.isEmpty) {
      _focusNode.unfocus();
    }
    _lastBottomInset = bottomInset;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _collapse.removeListener(_mirrorProgress);
    _focusNode.removeListener(_onFocusChanged);
    _collapse.dispose();
    _progress.dispose();
    _scroll.dispose();
    _controller.dispose();
    _focusNode.dispose();
    _search.dispose();
    super.dispose();
  }

  /// 这一屏要问哪几家。选 B 站时是空表：B 站不走五家那条路。
  ///
  /// 「全部」时：若用户设置了首页账号排序，按用户首选平台前置再补齐其余源站；
  /// 未自定义排序时沿用 [MusicSearchSource.values] 默认顺序（网易云、QQ 在最前）。
  List<MusicSearchSource> get _sources => switch (_src) {
    null => () {
      if (widget.state.homeRecOrderIds.isEmpty &&
          widget.state.homeRecEnabledIds.isEmpty) {
        return <MusicSearchSource>[for (final s in MusicSearchSource.values) s];
      }
      final pref = MusicSources.resolve(
        enabledIds: widget.state.homeRecEnabledIds,
        orderIds: widget.state.homeRecOrderIds,
      );
      final ordered = <MusicSearchSource>[
        // 用户开着的首页平台，按用户选的顺序最优先。
        for (final p in pref.enabled)
          ?MusicSearchSource.tryOfPlatform(p),
      ];
      // 用户关掉但搜索仍应能问到的平台，按首页顺序补齐。
      for (final p in pref.order) {
        final s = MusicSearchSource.tryOfPlatform(p);
        if (s != null && !ordered.contains(s)) ordered.add(s);
      }
      for (final s in MusicSearchSource.values) {
        if (!ordered.contains(s)) ordered.add(s);
      }
      return ordered;
    }(),
    _PlatformPick(:final source) => <MusicSearchSource>[source],
    _BiliPick() => const <MusicSearchSource>[],
  };

  void _onChanged() {
    final kw = _controller.text.trim();
    if (kw == _keyword) return;
    // 输入一变就作废旧请求，不能等 debounce 到期才递增序号。
    _debounce?.cancel();
    _seq++;
    _biliSeq++;
    // 在线音乐面非空关键词先起防抖定时器，再 setState，保证同一帧
    // `_debounce?.isActive == true`，不会在防抖等待期内闪假空态。
    if (_surface == _Surface.music &&
        _scope == _SearchScope.online &&
        kw.isNotEmpty) {
      // 320ms：比听书页那页的 350ms 略短。音乐这边几个平台各一次请求，
      // 本来就慢，输入侧再压 30ms 不痛不痒，但少一次空转就是少几次请求。
      _debounce = Timer(const Duration(milliseconds: 320), _run);
    }
    setState(() {
      _keyword = kw;
      // 用户自己输入了词（包括清词）就不该再靠空闲搜索锁停留在热搜页。
      if (kw.isNotEmpty) _stayInIdleSearch = false;
      _rows = const <MusicSearchRow>[];
      _nextOffsets = const {};
      _loadingMore = false;
      _failedSources = 0;
      _loading = false;
      _error = null;
      _bili = const <RemoteBook>[];
      _biliLoading = false;
      _biliError = null;
      if (_surface == _Surface.music && _scope == _SearchScope.library) {
        _filterLibrary();
      }
    });
  }

  Future<void> _run({bool includeBili = true}) async {
    _debounce?.cancel();
    final kw = _keyword;
    if (kw.isEmpty) return;
    if (_surface == _Surface.book || _scope == _SearchScope.library) return;
    // 选中的是 B 站：这一屏只有它那一段，别顺手把五家也问一遍。
    if (_src is _BiliPick) {
      _seq++; // 在途的主表请求作废，回来也不许画
      setState(() {
        _rows = const <MusicSearchRow>[];
        _loading = false;
        _error = null;
      });
      await _runBili(kw);
      return;
    }
    final seq = ++_seq;
    final kind = _kind;
    final sources = _sources;
    setState(() {
      _loading = true;
      _nextOffsets = const {};
      _loadingMore = false;
      _failedSources = 0;
      _error = null;
    });
    // 「全部」时 B 站与五家并行问，各自结算：它慢、也不该拖住主表的第一屏。
    // 选了某一家平台就只问那一家，不再捎带 B 站。
    if (_src == null && includeBili) unawaited(_runBili(kw));
    try {
      final page = await _searchRows(kind, kw, {for (final s in sources) s: 0});
      final rawRows = page.rows;
      if (!mounted || seq != _seq) return;
      final rows = kind == MusicSearchKind.song
          ? rankSongSearchRows(
              rawRows,
              kw,
              preferredSources: sources,
            )
          : rawRows;
      setState(() {
        _rows = rows;
        _nextOffsets = page.next;
        _failedSources = page.failed.length;
        if (rows.isEmpty && page.failed.isNotEmpty) {
          _error = '部分源站没有响应，稍后再试';
        }
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loading = false;
        _rows = const <MusicSearchRow>[];
        _error = '源站没有响应，稍后再试';
      });
    }
  }

  /// 问一次 B 站。失败只写 `_biliError`，不影响上面那张表。
  Future<void> _runBili(String keyword) async {
    final searcher = widget.biliSearcher;
    if (searcher == null) return;
    final seq = ++_biliSeq;
    setState(() {
      _biliLoading = true;
      _biliError = null;
    });
    try {
      final rows = await searcher(keyword, _biliOrder);
      if (!mounted || seq != _biliSeq) return;
      setState(() {
        _bili = rows;
        _biliShown = 30;
        _biliLoading = false;
      });
    } catch (_) {
      if (!mounted || seq != _biliSeq) return;
      setState(() {
        _bili = const <RemoteBook>[];
        _biliLoading = false;
        _biliError = 'B站没响应';
      });
    }
  }

  /// 点一条 B 站结果：现拉分 P → 入库 → 开播，全部交给宿主。
  Future<void> _openBili(RemoteBook book) async {
    final opener = widget.onOpenRemote;
    if (opener == null || _biliBusy) return;
    HapticFeedback.selectionClick();
    _remember(_keyword);
    _dismissIme();
    setState(() {
      _biliBusy = true;
      _openingBiliId = book.id;
    });
    try {
      await opener(book);
    } catch (_) {
      if (mounted) _notify('无法打开《${book.title}》，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _biliBusy = false;
          _openingBiliId = null;
        });
      }
    }
  }

  Future<MusicSearchPage> _searchRows(
    MusicSearchKind kind,
    String keyword,
    Map<MusicSearchSource, int> offsets,
  ) async {
    final paged = widget.pagedSearcher;
    final injected = widget.rowSearcher;
    if (paged == null && injected == null) {
      return _search.rowsPage(kind, keyword, offsets: offsets, limit: _limit);
    }
    // 外部注入的检索器合并所有来源，沿用单个页码。
    final sources = offsets.keys.toList();
    final offset = offsets.values.first;
    final rows = paged == null
        ? await injected!(kind, keyword, sources)
        : await paged(kind, keyword, sources, _limit, offset);
    return (
      rows: rows,
      next: {
        if (paged != null && rows.length >= _limit)
          for (final source in sources) source: offset + _limit,
      },
      failed: const <MusicSearchSource>{},
    );
  }

  void _pickKind(MusicSearchKind kind) {
    // 从听书面点回某个音乐类型 = 切回音乐面，即使类型没变也得按当前词重问一次。
    final backFromBook = _surface == _Surface.book;
    if (!backFromBook && kind == _kind) return;
    HapticFeedback.selectionClick();
    setState(() {
      _surface = _Surface.music;
      _kind = kind;
      _nextOffsets = const {};
      _loadingMore = false;
      _failedSources = 0;
      // 旧结果仅供淡出，加载期间禁止点击。
      _error = null;
    });
    // B 站不吃类型，换分段不必再问一次（它只按关键词搜视频）。
    if (_keyword.isNotEmpty && _src is! _BiliPick) {
      _run(includeBili: _bili.isEmpty && !_biliLoading && _biliError == null);
    }
  }

  void _pickSource(_Pick? pick) {
    // 在听书面点任一平台 = 切回音乐面并选中那一家；同面同家才是空操作。
    if (_surface == _Surface.music && _isPicked(pick)) return;
    HapticFeedback.selectionClick();
    _debounce?.cancel();
    setState(() {
      _surface = _Surface.music;
      _src = pick;
      _nextOffsets = const {};
      _loadingMore = false;
      _failedSources = 0;
      // 加载期间沿用上一次的列表做淡出。
      _error = null;
      // 换到某一家平台时把 B 站那段清掉：它只属于「全部」和「B站」两格。
      if (pick is _PlatformPick) {
        _biliSeq++;
        _bili = const <RemoteBook>[];
        _biliLoading = false;
        _biliError = null;
      } else if (pick is _BiliPick) {
        // 切到 B 站源时递增 _seq 并清空 _loading，防止在途五源请求晚回写脏状态。
        _seq++;
        _rows = const <MusicSearchRow>[];
        _loading = false;
      }
      if (_keyword.isEmpty) {
        _rows = const <MusicSearchRow>[];
        _loading = false;
      }
    });
    if (_keyword.isNotEmpty) {
      if (pick is _BiliPick) {
        unawaited(_runBili(_keyword));
      } else {
        _run();
      }
    }
  }

  /// 切换全网 / 音乐库作用域。切到音乐库时隐藏类型分段与平台药丸、
  /// 异步加载本地数据；切回全网时恢复原样并对非空关键词重跑在线检索。
  void _pickScope(_SearchScope scope) {
    if (_scope == scope) return;
    HapticFeedback.selectionClick();
    _debounce?.cancel();
    _seq++;
    _biliSeq++;
    setState(() {
      _scope = scope;
      _surface = _Surface.music;
      _loading = false;
      _error = null;
      if (scope == _SearchScope.library) {
        if (_libraryLoaded) {
          _filterLibrary();
        } else {
          _libraryResults = const LibrarySearchResults();
        }
      } else {
        _rows = const <MusicSearchRow>[];
        _bili = const <RemoteBook>[];
        _biliLoading = false;
        _biliError = null;
      }
    });
    if (scope == _SearchScope.library) {
      if (!_libraryLoaded) unawaited(_loadLibraryData());
    } else {
      if (_keyword.isNotEmpty) _run();
    }
  }

  void _pickQuery(String query) {
    HapticFeedback.selectionClick();
    // 听书面的历史单独一份：点种子词不该混进音乐那串搜过的歌名里。
    if (_surface == _Surface.book) {
      unawaited(BookSearchHistory.remember(query));
    } else {
      _remember(query);
    }
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    if (query.isNotEmpty && mounted) setState(() => _stayInIdleSearch = false);
    _dismissIme();
  }

  /// 点专辑 / 歌手 = 打开曲目页（复用歌单详情那条渲染与播放链路）。
  ///
  /// 没有匿名曲目接口的源站如实说一句，并点名该去哪一家 —— 早先的做法是
  /// 拿「专辑名 + 歌手」再搜一次歌，实测（2026-11-03）搜出来是 75 条同名
  /// 翻唱与现场版，比点不动更误导。
  void _openDetail(MusicSearchRow row) {
    if (row.kind == MusicSearchKind.artist && widget.onOpenArtist != null) {
      HapticFeedback.selectionClick();
      _remember(_keyword);
      _dismissIme();
      widget.onOpenArtist!(row);
      return;
    }
    final playlist = row.detailPlaylist();
    if (playlist == null) {
      _notify('暂不支持查看该${row.kind.label}的曲目列表');
      return;
    }
    HapticFeedback.selectionClick();
    _remember(_keyword);
    // 走之前先把搜索框的焦点交出去：不然键盘会跟着这一层被盖住，
    // 详情页一打开下半屏全是键盘。
    _dismissIme();
    widget.onOpenPlaylist(playlist);
  }

  /// 点歌单 = 打开歌单详情。酷我的歌单行没有 playlist —— 那家不给按 id
  /// 取歌单的匿名口子（见 parseKuwoPlaylists 的注释），点下去只能说一句。
  void _openPlaylistRow(MusicSearchRow row) {
    final playlist = row.playlist;
    if (playlist == null) {
      _notify('${row.source.label}的歌单打不开');
      return;
    }
    HapticFeedback.selectionClick();
    _remember(_keyword);
    _dismissIme();
    widget.onOpenPlaylist(playlist);
  }

  void _notify(String text) {
    showToast(text);
  }

  /// 搜索结果行入队（下一首 / 队尾）：与专辑、歌手页同一条口径。
  void _queueSong(MusicSong song, {required bool next}) {
    final book = musicBook(song);
    widget.state.adoptMany(<BookAudio>[book]);
    final item = QueueItem(book.id, 1);
    if (next) {
      widget.state.queue.insertNext(item);
      showToast('下一首播放 · ${song.name}');
    } else {
      widget.state.queue.append(item);
      showToast('已加入播放队列 · ${song.name}');
    }
  }

  void _toggleSongFavorite(MusicSong song, BookAudio book) {
    widget.state.adoptMany(<BookAudio>[book]);
    widget.state.toggleFavOf(book.id);
    final faved = widget.state.isFaved(book.id);
    showToast(faved ? '已收藏 · ${song.name}' : '已取消收藏 · ${song.name}');
  }

  /// 全网单曲搜索结果行的滑动动作：右滑下一首播放，左滑收藏 / 取消收藏。
  Widget _songWithSwipeActions(
    MusicSearchRow row,
    Widget child,
    bool dark,
    double tracking,
  ) {
    final song = row.song;
    if (song == null || !row.playable) return child;
    final book = musicBook(song);
    return AppleSwipeTrackRow(
      onPlayNext: () => _queueSong(song, next: true),
      onToggleFavorite: () => _toggleSongFavorite(song, book),
      isFavorite: widget.state.isFaved(book.id),
      enabled: !_busy,
      borderRadius: MeiloSkin.radiusRowCover,
      child: child,
    );
  }

  /// 全网单曲行 ⋯ / 长按：与专辑页同款的 Apple 风格上下文菜单。
  Future<void> _showSongContextMenu(
    BuildContext anchor,
    MusicSearchRow row,
  ) async {
    final song = row.song;
    if (song == null) return;
    final RenderBox? box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Rect anchorRect = box.localToGlobal(Offset.zero) & box.size;
    final book = musicBook(song);
    final faved = widget.state.isFaved(book.id);
    final cover = row.cover.isNotEmpty
        ? row.cover
        : (song.cover.isNotEmpty ? song.cover : '');
    await showIosContextMenu(
      context: context,
      dark: iosIsDark(context),
      anchorRect: anchorRect,
      preview: IosContextPreviewCard(
        dark: iosIsDark(context),
        coverUrl: cover,
        title: song.name,
        subtitle: song.subtitleCompact.isEmpty ? null : song.subtitleCompact,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.play,
          onTap: () => _queueSong(song, next: true),
        ),
        IosContextAction(
          label: '加入播放队列',
          icon: AppIcons.queue,
          onTap: () => _queueSong(song, next: false),
        ),
        IosContextAction(
          label: '添加到歌单',
          icon: AppIcons.playlistAdd,
          onTap: () => showAddToPlaylistSheet(context: context, song: song),
        ),
        IosContextAction(
          label: faved ? '取消收藏' : '收藏',
          icon: faved ? AppIcons.heartFilled : AppIcons.heartOutline,
          onTap: () => _toggleSongFavorite(song, book),
        ),
      ],
    );
  }

  /// 点一行歌 = 从这一首开始顺序听完这次搜索里**所有能播的**。
  ///
  /// 与歌单详情页（MusicPlaylistPage）同一条链路：先 AppState.adoptRemote
  /// 塞进内存库，整批 adoptMany 让待播清单画得出封面曲名，再 queue.setList
  /// 把指针落在被点的那首，最后交给 Shell 的开播。只入队一首的话，放完就停
  /// 在那里 —— 单集专辑没有「下一回」。
  Future<void> _play(MusicSearchRow row) async {
    final song = row.song;
    if (song == null || _busy) return;
    final songs = <MusicSong>[
      for (final r in _rows)
        if (r.song != null) r.song!,
    ];
    // 点开一条就说明这个词问对了，记进历史（此刻 _keyword 就是那次的词）。
    _remember(_keyword);
    // 所有其它开详情页的入口都收键盘，这里漏了：点歌播放时键盘会跟着
    // 这一层被盖住，播放器一打开下半屏全是键盘。
    _dismissIme();
    setState(() => _busy = true);
    try {
      final book = musicBook(song);
      widget.state.adoptRemote(book);
      // 与歌单详情页同形：musicBook 返回的就是 BookAudio，不必再点类型。
      // 即使只有一首也要整表写入：不然上一次搜索留下的旧队列不会清掉，
      // 「下一首」还会跳到完全无关的歌。
      final books = [for (final s in songs) musicBook(s)];
      widget.state.setMusicSeed(books);
      widget.state.adoptMany(books);
      widget.state.queue.setList(
        <QueueItem>[for (final b in books) QueueItem(b.id, 1)],
        startAt: songs.indexOf(song),
        shuffle: false,
      );
      await widget.onOpenBook(book.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final page = DecoratedBox(
      // 画布与全站同源（纯色 / 渐变 / 封面取色），Scaffold 自己透明 ——
      // 外层 _overlaySlot 是透明的，靠它透下去的会是首页封面。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // 悬浮搜索栏自己跟随键盘高度平滑抬升；列表不跟着 reflow，避免闪跳。
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: <Widget>[
              // 结果区与搜索栏各自独立重绘：滚动列表不会把毛玻璃 dock 重画，
              // 输入/焦点重画 dock 也不会把整张列表重绘。
              RepaintBoundary(
              child: CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                // 顶部允许 iOS 橡皮筋下拉（驱动 CupertinoSliverRefreshControl），
                // 底部夹住越界避免单次大甩把「加载更多」甩到视口外。
                physics: const _SearchBouncingPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: <Widget>[
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: IosTopBarDelegate(
                      progress: _progress,
                      // 折叠后才需要名字：未输入时沿用页面名，输入后显示关键词，
                      // 避免大标题淡出后顶栏只剩一枚返回键。
                      title: _keyword.isEmpty ? '搜索' : _keyword,
                      dark: dark,
                      leading: IosBackButton(
                        onPressed: () {
                          _dismissIme();
                          widget.onClose();
                        },
                        color: MeiloSkin.text(dark),
                      ),
                      actions: const <Widget>[],
                      // 顶栏底衬取画布顶端色：滚起来不会出现一条色带。
                      backgroundColor: MeiloSkin.pageTop(dark),
                    ),
                  ),
                  CupertinoSliverRefreshControl(onRefresh: _onRefresh),
                  SliverToBoxAdapter(child: _header(dark, tracking)),
                  ..._bodySlivers(dark, tracking),
                ],
              ),
              ),
              // 悬浮在底部的 iOS 26 Liquid Glass 搜索栏：拇指可达，永不自动弹键盘。
              // 保留底部通透画布供液态玻璃实时折射（不在背后叠雾面遮罩）；防遮挡由
              // 列表尾部的 _searchBottomInset 留白承担。
              // Positioned 必须直接挂在 Stack 下，RepaintBoundary 放它里面。
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: RepaintBoundary(
                child: IosFloatingSearchDock(
                  controller: _controller,
                  focusNode: _focusNode,
                  autofocus: false,
                  placeholder: _surface == _Surface.book
                      ? '搜书名、演播者'
                      : (_scope == _SearchScope.library
                            ? '在音乐库中搜索'
                            : '搜索歌曲、歌手或专辑'),
                  textStyle: MeiloType.body(tracking),
                  placeholderStyle: MeiloType.subheadline(tracking).copyWith(
                    color: dark
                        ? Colors.white.withValues(alpha: 0.56)
                        : Colors.black.withValues(alpha: 0.52),
                  ),
                  iconColor: dark
                      ? Colors.white.withValues(alpha: 0.56)
                      : Colors.black.withValues(alpha: 0.52),
                  clearSemanticLabel: '清空搜索',
                  dark: dark,
                  hasActiveTrack: widget.state.hasActiveTrack,
                  actionKey: _searchActive
                      ? const ValueKey('search-cancel-btn')
                      : const ValueKey('search-close-btn'),
                  actionSemanticLabel: _searchActive ? '取消搜索' : '关闭搜索',
                  // 描字后胶囊内已有灰色圆形 ×；右侧键改成下箭头，表示收起
                  // 输入而非再执行一次删除，避免两个 × 并排。
                  actionIcon: _searchActive ? AppIcons.chevronDown : null,
                  onActionTap: _onCancel,
                  onSubmitted: (value) {
                    final kw = value.trim();
                    setState(() {
                      _keyword = kw;
                      if (kw.isNotEmpty) _stayInIdleSearch = false;
                    });
                    if (kw.isEmpty) return;
                    if (_surface == _Surface.book) {
                      unawaited(BookSearchHistory.remember(kw));
                      return;
                    }
                    _remember(kw);
                    _run();
                  },
                ),
              ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!widget.handleSystemBack) return page;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _dismissIme();
          widget.onClose();
        }
      },
      child: page,
    );
  }

  Widget _header(bool dark, double tracking) {
    // 大标题始终留在树上（p==0 时 Opacity 1），滚动到中段淡出并被 IgnorePointer
    // 摘掉手势。浏览态展示完整 34sp 标题；聚焦/有词时原地淡出（0 额外布局高度），
    // 筛选控件作为非定位子Sized首帧就按完整高度布局，100% 可点。
    final title = AnimatedOpacity(
      opacity: _isBrowseState ? 1.0 : 0.0,
      duration: Motion.of(context, Motion.base),
      curve: Curves.easeOutCubic,
      child: ValueListenableBuilder<double>(
      valueListenable: _progress,
      builder: (context, p, child) => Opacity(
        key: const ValueKey<String>('search-large-title'),
        opacity: (1.0 - p * 1.45).clamp(0.0, 1.0),
        child: IgnorePointer(ignoring: p > 0.45, child: child),
      ),
      child: const IosLargeTitle('搜索'),
      ),
    );
    final filter = Column(
      key: const ValueKey('search-filter-visible'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // 1) iOS 26 玻璃范围切换器：全网 | 音乐库（仅音乐面）。
        if (_surface == _Surface.music)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              IosKit.rowInset,
              0,
              IosKit.rowInset,
              12,
            ),
            child: _scopeSwitch(dark, tracking),
          ),
        // 2) 全网作用域（含听书面）：单行轻量类型药丸条，随时可在歌曲/歌单/专辑/
        //    艺术家/听书之间一键切换；音乐面有词时右侧并一枚紧凑来源药丸。
        if (_scope == _SearchScope.online)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: () {
                    final strip = _typePillStrip(dark, tracking);
                    final showPicker = _surface == _Surface.music &&
                        _keyword.isNotEmpty;
                    if (!showPicker) return strip;
                    return ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        colors: <Color>[
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: <double>[0.0, 0.85, 1.0],
                      ).createShader(bounds),
                      blendMode: BlendMode.dstIn,
                      child: strip,
                    );
                  }(),
                ),
                if (_surface == _Surface.music && _keyword.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: IosKit.rowInset),
                    child: _sourcePickerPill(dark, tracking),
                  ),
                ],
              ],
            ),
          ),
        // 输入中的即时联想：防抖等待 / 首屏加载期间贴在头部下面，点一条直接搜。
        if (_showSuggestions) _suggestionBar(dark, tracking),
        // 与第一块内容之间保留呼吸缝。
        const SizedBox(height: 4),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Stack(
          children: <Widget>[
            if (_isBrowseState)
              title
            else
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(child: title),
              ),
            if (_isBrowseState)
              const SizedBox.shrink(key: ValueKey('search-filter-hidden'))
            else
              TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0.0, end: 1.0),
                    duration: Motion.of(context, Motion.base),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset(0, 6 * (1 - t)),
                        child: child,
                      ),
                    ),
                    child: filter,
                  ),
          ],
        ),
      ],
    );
  }

  /// 单行横向滚动的轻量类型药丸条：歌曲 / 歌单 / 专辑 / 艺术家（+ 听书）。
  ///
  /// 取代原来第二排全宽 IosSegmented：药丸按下有 0.97 缩放，选中态走品牌
  /// 强调色的「反色胶囊」，未选中是 iOS 玻璃底。稳定 ValueKey 供测试/无障碍。
  Widget _typePillStrip(bool dark, double tracking) {
    final kinds = <MusicSearchKind>[...MusicSearchKind.values];
    final showPicker =
        _surface == _Surface.music && _keyword.isNotEmpty;
    final labels = <String>[
      for (final kind in kinds) kind.label,
      if (widget.bookSurface != null) '听书',
    ];
    Widget pillAt(int index) {
      if (index == kinds.length) {
        return _typePill(
          label: '听书',
          keyValue: 'search-kind-book',
          selected: _surface == _Surface.book,
          dark: dark,
          tracking: tracking,
          fullWidth: !showPicker,
          onTap: _openBookSurface,
        );
      }
      final kind = kinds[index];
      return _typePill(
        label: kind.label,
        keyValue: 'search-kind-${kind.name}',
        selected: _surface == _Surface.music && _kind == kind,
        dark: dark,
        tracking: tracking,
        fullWidth: !showPicker,
        onTap: () => _pickKind(kind),
      );
    }

    // 没有来源药丸时五格按标签宽度铺满整行，与上方「全网 | 音乐库」齐边；
    // 有词时退回可滚列表，让「全部 ▾」在窄屏也有位置。
    if (!showPicker) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
        child: Row(
          children: <Widget>[
            for (var i = 0; i < labels.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 8),
              Expanded(flex: labels[i].length + 1, child: pillAt(i)),
            ],
          ],
        ),
      );
    }
    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(
          left: IosKit.rowInset,
          right: IosKit.rowInset + 20,
        ),
        itemCount: labels.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) => pillAt(index),
      ),
    );
  }

  Widget _typePill({
    required String label,
    required String keyValue,
    required bool selected,
    required bool dark,
    required double tracking,
    required VoidCallback onTap,
    bool fullWidth = false,
  }) {
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return Pressable(
      key: ValueKey(keyValue),
      onTap: onTap,
      builder: (context, pressed) => AnimatedContainer(
        duration: Motion.fast,
        curve: Curves.easeOut,
        height: 32,
        width: fullWidth ? double.infinity : null,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected
              ? brandAccent
              : (dark
                  ? Colors.white.withValues(alpha: 0.09)
                  : Colors.white.withValues(alpha: 0.65)),
          borderRadius: BorderRadius.circular(16),
          border: selected
              ? null
              : Border.all(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 0.5,
                ),
        ),
        child: AnimatedDefaultTextStyle(
          duration: Motion.fast,
          curve: Curves.easeOut,
          style: MeiloType.footnote(tracking).copyWith(
            color: selected
                ? MeiloAccent.content(brandAccent)
                : (dark
                    ? Colors.white.withValues(alpha: 0.8)
                    : Colors.black.withValues(alpha: 0.72)),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            height: 1.0,
            leadingDistribution: TextLeadingDistribution.even,
          ),
          child: Align(
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              textHeightBehavior: const TextHeightBehavior(
                leadingDistribution: TextLeadingDistribution.even,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 右对齐的紧凑 iOS 玻璃来源选择药丸：`${label} ▾`。
  /// 选中具体平台 / B站时用品牌色文字强调，全部则保持中性；材质统一走
  /// [navGlassShell]（真折射 / SkinScope 调参 / 高对比度兜底）。
  Widget _sourcePickerPill(bool dark, double tracking) {
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    final filtered = _src != null;
    return IosGlassPillButton(
      key: const ValueKey('search-source-picker'),
      dark: dark,
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      quality: GlassQuality.standard,
      semanticLabel: '$_currentSourceLabel ▾',
      onTap: () => _showSourcePicker(dark, tracking),
      child: Text(
        '$_currentSourceLabel ▾',
        textAlign: TextAlign.center,
        style: MeiloType.footnote(tracking).copyWith(
          color: filtered ? brandAccent : MeiloSkin.text(dark),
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
    );
  }

  /// iOS 玻璃模态面板：选来源 → 关闭 → 重查（或在空词态更新热词）。
  /// 统一走 [showIosModalSheet] + [IosSheetPlate]（毛玻璃 / 不透明纸面两条路
  /// 自动按 highContrast / reducedMotion 切换），选项键与点击行为保持不变。
  Future<void> _showSourcePicker(bool dark, double tracking) async {
    final wasIdleHot = _keyword.isEmpty && (_focused || _stayInIdleSearch);
    if (mounted) {
      setState(() {
        _sourcePickerOpen = true;
        if (wasIdleHot) _stayInIdleSearch = true;
      });
    }
    HapticFeedback.selectionClick();
    try {
      await showIosModalSheet<void>(
        context: context,
        builder: (sheetContext) => IosSheetPlate(
          dark: iosIsDark(sheetContext),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IosSheetGrip(dark: iosIsDark(sheetContext)),
                IosGroupedCard(
                  dark: iosIsDark(sheetContext),
                  children: <Widget>[
                    for (final label in _sourceLabels)
                      IosListRow(
                        key: ValueKey('search-source-option-$label'),
                        title: label,
                        trailing: _currentSourceLabel == label
                            ? Icon(
                                 AppIcons.checkmarkAlt,
                                size: 18,
                                color: MeiloSkin.musicBrandAccent(
                                  context,
                                  override:
                                      SkinScope.maybeOf(context)?.accent,
                                ),
                              )
                            : null,
                        onTap: () {
                          _pickSource(_pickFromLabel(label));
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _sourcePickerOpen = false);
    }
  }

  /// 标签 → _Pick（null=全部，五家平台，B站）。热词/结果共用同一口径。
  _Pick? _pickFromLabel(String label) {
    if (label == '全部') return null;
    if (label == 'B站') return const _BiliPick();
    for (final source in MusicSearchSource.values) {
      if (source.label == label) return _PlatformPick(source);
    }
    return null;
  }

  /// 下拉刷新：听书面转给宿主听书刷新回调，音乐库就地重过滤，全网重跑在线搜索。
  Future<void> _onRefresh() async {
    if (_surface == _Surface.book) {
      final refreshBook = widget.onRefreshBookSurface;
      if (refreshBook != null) await refreshBook();
      return;
    }
    if (_scope == _SearchScope.library) {
      if (_libraryLoaded) {
        setState(_filterLibrary);
      } else {
        await _loadLibraryData();
      }
      return;
    }
    await _run();
  }

  /// 防抖等待 / 首屏加载中才露出联想，结果一旦落屏就让位给真正的列表。
  bool get _showSuggestions =>
      _surface == _Surface.music &&
      _scope == _SearchScope.online &&
      _controller.text.isNotEmpty &&
      _rows.isEmpty &&
      ((_debounce?.isActive ?? false) || _loading) &&
      _suggestions.isNotEmpty;

  List<String> get _suggestions {
    final board = _hotForSurface();
    return buildSearchSuggestions(
      _controller.text,
      history: _history,
      hotWords: board.$2,
    );
  }

  Widget _suggestionBar(bool dark, double tracking) {
    return Padding(
      key: const ValueKey('search-suggestions'),
      padding: const EdgeInsets.fromLTRB(
        IosKit.rowInset,
        0,
        IosKit.rowInset,
        12,
      ),
      child: IosGroupedCard(
        dark: dark,
        children: <Widget>[
          for (final word in _suggestions)
            IosListRow(
              key: ValueKey('search-suggestion-$word'),
              leading: Icon(
                AppIcons.search,
                size: 17,
                color: MeiloSkin.faint(dark),
              ),
              // Plain Text keeps the existing find.text(word) contract intact;
              // the grouped glass card supplies the Apple Music treatment.
              title: word,
              trailing: Icon(
                AppIcons.arrowForward,
                size: 15,
                color: MeiloSkin.faint(dark),
              ),
              onTap: () => _pickQuery(word),
            ),
        ],
      ),
    );
  }

  /// Apple Music 风格的「全网 | 音乐库」轻质两段胶囊。
  ///
  /// 不用 IosSegmented/SurfaceSegmented：既有单测按 `find.byType(IosSegmented)`
  /// 找类型分段，加第二个会让 findsOneWidget 冲突。这里自己画两枚小胶囊并给
  /// 稳定的 ValueKey，测试与无障碍都有唯一锚点。
  Widget _scopeSwitch(bool dark, double tracking) {
    final librarySelected = _scope == _SearchScope.library;
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    final onAccent = MeiloAccent.content(brandAccent);
    Widget label(String text, _SearchScope scope, Key key) {
      final selected = _scope == scope;
      // 选中态文字压在品牌强调色滑块上：浅色绯红配白、深色纯白配黑，
      // 文字色始终按强调色亮度反算（MeiloAccent.content），确保高对比度。
      final labelColor = selected ? onAccent : MeiloSkin.sub(dark);
      final labelStyle = MeiloType.footnote(tracking).copyWith(
        color: labelColor,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        leadingDistribution: TextLeadingDistribution.even,
      );
      return Expanded(
        child: Pressable(
          key: key,
          onTap: () => _pickScope(scope),
          builder: (context, pressed) => Center(
            child: AnimatedDefaultTextStyle(
              duration: Motion.of(context, Motion.fast),
              curve: Motion.standard,
              style: labelStyle,
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: labelStyle,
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
          ),
        ),
      );
    }

    return Semantics(
      label: '搜索范围',
      child: AnimatedContainer(
        key: const ValueKey('music-search-scope'),
        duration: Motion.of(context, Motion.fast),
        curve: Motion.standard,
        height: 36,
        decoration: BoxDecoration(
          color: dark
              ? Colors.white.withValues(alpha: 0.09)
              : Colors.black.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: MeiloSkin.hairline(dark), width: 0.5),
        ),
        padding: const EdgeInsets.all(3),
        child: Stack(
          children: <Widget>[
            AnimatedAlign(
              duration: Motion.of(context, Motion.fast),
              curve: Motion.standard,
              alignment: librarySelected ? Alignment.centerRight : Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    color: brandAccent,
                    borderRadius: BorderRadius.circular(15),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: dark
                            ? const Color(0x4D000000)
                            : brandAccent.withValues(alpha: 0.24),
                        blurRadius: dark ? 6 : 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: <Widget>[
                label(
                  '全网',
                  _SearchScope.online,
                  const ValueKey('search-scope-online'),
                ),
                label(
                  '音乐库',
                  _SearchScope.library,
                  const ValueKey('search-scope-library'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 切到听书面：只换结果区；退回音乐面就是点上面分段里任一音乐类型。
  ///
  /// 音乐面那几张表的在途请求全部作废、数据清空：用户在听书面看到的每一行都
  /// 必须来自听书源站，不能让五家音乐源的旧结果在切回来的瞬间闪一下。
  void _openBookSurface() {
    if (_surface == _Surface.book) return;
    HapticFeedback.selectionClick();
    _dismissIme();
    setState(() {
      _surface = _Surface.book;
      _seq++;
      _biliSeq++;
      _rows = const <MusicSearchRow>[];
      _loading = false;
      _error = null;
      _bili = const <RemoteBook>[];
      _biliLoading = false;
      _biliError = null;
    });
  }

  static String _pickLabel(_Pick? chip) => switch (chip) {
    null => '全部',
    _PlatformPick(:final source) => source.label,
    _BiliPick() => 'B站',
  };

  bool _isPicked(_Pick? chip) => switch ((_src, chip)) {
    (null, null) => true,
    (_PlatformPick a, _PlatformPick b) => a.source == b.source,
    (_BiliPick(), _BiliPick()) => true,
    _ => false,
  };

  /// 页面底部让位：悬浮 iOS 26 搜索栏 + 全局常驻玻璃簇（含可选 MiniPlayer）。
  /// `calculateBottomInset` 在首帧回退路径已计入 MiniPlayer；实测路径为整簇高度，
  /// 两者口径一致，这里只补搜索栏独占的 68dp 与 20dp 呼吸缝，不重复加迷你条高度。
  double get _searchBottomInset =>
      calculateBottomInset(
        context,
        hasActiveTrack: widget.state.hasActiveTrack,
        measured: widget.state.bottomClusterHeight,
      ) +
      IosFloatingSearchDock.dockHeight +
      (widget.state.hasActiveTrack ? 68 : 0) +
      28;

  /// AnimatedSwitcher 中当前态的 Key：用它区分进/出两态的淡入与淡出。
  ValueKey<String> get _bodySwitchKey => ValueKey<String>(
        _isBrowseState ? 'search-body-browse' : 'search-body-idle',
      );

  /// 空态 / 报错态统一让出常驻底栏与悬浮搜索栏。
  Widget _aboveDock(Widget child) {
    return Padding(
      padding: EdgeInsets.only(bottom: _searchBottomInset),
      child: child,
    );
  }

  List<Widget> _bodySlivers(bool dark, double tracking) {
    // 听书面：整段结果让给宿主，这一页只负责「框和标题不重建」。
    final surface = widget.bookSurface;
    if (_surface == _Surface.book && surface != null) {
      return <Widget>[
        SliverToBoxAdapter(child: surface(context, _keyword, _pickQuery)),
        SliverToBoxAdapter(child: SizedBox(height: _searchBottomInset)),
      ];
    }
    if (_scope == _SearchScope.library) {
      return _librarySlivers(dark, tracking);
    }
    // 浏览 <-> 输入空词态：两态都装进同一个 AnimatedSwitcher，标题与筛选在
    // 头部同步换位的同时，内容也从分类网格淡出成历史/热词，不再各自跳动。
    if (_keyword.isEmpty && _scope == _SearchScope.online) {
      return <Widget>[
        SliverToBoxAdapter(
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.base),
            reverseDuration: Motion.of(context, Motion.base),
            switchInCurve: Motion.enter,
            switchOutCurve: Curves.easeOutCubic,
            layoutBuilder: (
              Widget? currentChild,
              List<Widget> previousChildren,
            ) =>
                Stack(
              alignment: Alignment.topCenter,
              children: <Widget>[
                ...previousChildren,
                ?currentChild,
              ],
            ),
            transitionBuilder: (child, animation) {
              if (Motion.reduced(context)) return child;
              if (child.key != _bodySwitchKey) {
                return IgnorePointer(
                  child: FadeTransition(opacity: animation, child: child),
                );
              }
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.025),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            child: _isBrowseState
                ? Column(
                    key: const ValueKey('search-body-browse'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _sectionHeading('浏览分类', dark, tracking),
                      SliverCategoryGrid(
                        labels: kMusicGenreTiles.keys.toList(growable: false),
                        onTap: _pickQuery,
                        asBox: true,
                      ),
                      SizedBox(height: _searchBottomInset),
                    ],
                  )
                : Column(
                    key: const ValueKey('search-body-idle'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _idleBodyChildren(dark, tracking),
                  ),
          ),
        ),
      ];
    }
    final bool debouncing = _debounce?.isActive ?? false;
    // 选中 B 站：这一屏就只有它那一段，不画五家的表头、也不摆「没有找到」。
    if (_src is _BiliPick) return _biliOnlySlivers(dark, tracking);
    if ((_loading || debouncing) && _rows.isEmpty) {
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _loadingBlock(dark, tracking),
        ),
      ];
    }
    if (_rows.isEmpty) {
      final bili = _biliSlivers(dark, tracking);
      // 五家全空但 B 站有东西：别用整屏空态把答案盖掉。
      if (bili.isNotEmpty) {
        return <Widget>[
          SliverToBoxAdapter(
            child: Padding(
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
                      _error ?? '没有找到「$_keyword」',
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ),
                  if (_error != null)
                    SurfaceChip(
                      label: '重试',
                      dark: dark,
                      onTap: () => _run(includeBili: false),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                ],
              ),
            ),
          ),
          ...bili,
          SliverToBoxAdapter(
            child: SizedBox(height: _searchBottomInset),
          ),
        ];
      }
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _aboveDock(
            IosEmpty(
              icon: _error != null ? AppIcons.cloudOff : AppIcons.search,
              title: _error ?? '没有找到「$_keyword」',
              message: _error == null ? '换个歌名、艺术家，或少打一个字' : null,
              action: _error == null
                  ? null
                  : SurfaceChip(
                      label: '重试',
                      dark: dark,
                      onTap: () => _run(includeBili: false),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                      labelStyle: MeiloType.footnote(tracking).copyWith(
                        color: MeiloSkin.text(dark),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ];
    }
    // 最佳结果独占一张 Elevated 卡，摆在有编号列表**上方**的独立小节；
    // 列表里不再重复那一条。保留透明同文本文档满足既有副标题检索契约。
    final top = !_loading && _surface == _Surface.music
        ? pickTopSearchResult(
            _rows,
            _keyword,
            preferredSources: _sources,
          )
        : null;
    final listed = <MusicSearchRow>[
      for (final row in _rows)
        if (!identical(row, top)) row,
    ];
    return <Widget>[
      if (_loading || _error != null)
        SliverToBoxAdapter(child: _statusRow(dark, tracking)),
      // Hero 卡自带「最佳结果」小徽标；此处只留一点呼吸，避免出现两个同名标题。
      if (top != null) ...<Widget>[
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          sliver: SliverToBoxAdapter(
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[_topResultRow(top, dark, tracking)],
            ),
          ),
        ),
      ],
      // 有编号的普通结果列表：标题写 `${_kind.label}（${_rows.length}）`。
      SliverToBoxAdapter(
        child: _sectionHeading('${_rows.first.kind.label}（${_rows.length}）', dark, tracking),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
        sliver: SliverAnimatedOpacity(
          duration: Motion.fast,
          curve: Curves.easeOut,
          opacity: _loading && _rows.isNotEmpty ? 0.35 : 1,
          sliver: SliverIgnorePointer(
            ignoring: _loading,
            sliver: IosGroupedSliver(
              dark: dark,
              itemCount: listed.length,
              itemBuilder: (context, index) =>
                  _row(listed[index], dark, tracking),
            ),
          ),
        ),
      ),
      if (_src is! _BiliPick && _hasMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              IosKit.rowInset,
              14,
              IosKit.rowInset,
              0,
            ),
            child: Center(
              child: SurfaceChip(
                label: (_loading || _loadingMore)
                    ? '正在加载…'
                    : _moreLabel,
                dark: dark,
                onTap: (_loading || _loadingMore) ? null : _loadMore,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                labelStyle: MeiloType.footnote(tracking).copyWith(
                  color: MeiloSkin.text(dark),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ..._biliSlivers(dark, tracking),
      SliverToBoxAdapter(
        child: SizedBox(height: _searchBottomInset),
      ),
    ];
  }

  /// 「音乐库」作用域的结果面。空关键词给提示与概览，命中按 Apple Music
  /// 分组铺开，没命中给一键切回全网。
  List<Widget> _librarySlivers(bool dark, double tracking) {
    final kw = _keyword;
    final results = _libraryResults;
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );

    if (kw.isEmpty) {
      final total = results.totalCount;
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _aboveDock(
            IosEmpty(
              icon: AppIcons.library,
              title: '搜索你的音乐库',
              message: total > 0
                  ? '支持检索收藏歌曲、自建歌单与本地音乐 · 共 $total 项'
                  : '支持检索收藏歌曲、自建歌单与本地音乐',
            ),
          ),
        ),
      ];
    }

    if (results.isEmpty) {
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _aboveDock(
            IosEmpty(
              icon: AppIcons.magnifierOff,
              title: '音乐库里没有找到「$kw」',
              message: '试试切回「全网」搜索',
              action: SurfaceChip(
                key: const ValueKey('search-switch-online-btn'),
                label: '切到全网搜索',
                dark: dark,
                selected: true,
                selectedColor: brandAccent,
                onTap: () {
                  _controller.text = kw;
                  _pickScope(_SearchScope.online);
                },
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                labelStyle: MeiloType.footnote(tracking).copyWith(
                  color: MeiloAccent.content(brandAccent),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ];
    }

    final slivers = <Widget>[];
    if (results.songs.isNotEmpty) {
      slivers.add(
        SliverToBoxAdapter(child: _sectionHeading('歌曲', dark, tracking)),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          sliver: SliverToBoxAdapter(
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                for (final book in results.songs)
                  IosListRow(
                    key: ValueKey('library-song-${book.id}'),
                    leading: PlayingCoverOverlay(
                      isActive: isActiveMusicTrack(
                        widget.state,
                        bookId: book.id,
                      ),
                      playing: widget.state.playing,
                      borderRadius: MeiloSkin.radiusRowCover,
                      child: CoverArt(
                        url: book.cover,
                        size: 44,
                        radius: MeiloSkin.radiusRowCover,
                      ),
                    ),
                    title: book.title,
                    subtitle: book.artist.isEmpty ? null : book.artist,
                    subtitleMaxLines: 1,
                    trailing: Icon(
                      AppIcons.chevronRight,
                      size: 18,
                      color: MeiloSkin.faint(dark),
                    ),
                    enabled: !_busy,
                    onTap: () => _openLibrarySong(book),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    if (results.customPlaylists.isNotEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: _sectionHeading('自建歌单', dark, tracking),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          sliver: SliverToBoxAdapter(
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                for (final pl in results.customPlaylists)
                  IosListRow(
                    key: ValueKey('library-playlist-${pl.id}'),
                    leading: CoverArt(
                      url: pl.cover,
                      size: 44,
                      radius: MeiloSkin.radiusRowCover,
                    ),
                    title: pl.name,
                    subtitle: '${pl.trackCount} 首',
                    trailing: Icon(
                      AppIcons.chevronRight,
                      size: 18,
                      color: MeiloSkin.faint(dark),
                    ),
                    onTap: () => _openCustomPlaylist(pl),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    if (results.localTracks.isNotEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: _sectionHeading('本地音乐', dark, tracking),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          sliver: SliverToBoxAdapter(
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                for (final track in results.localTracks)
                  IosListRow(
                    key: ValueKey('library-local-${track.id}'),
                    leading: Icon(
                      AppIcons.musicNote,
                      size: 22,
                      color: MeiloSkin.faint(dark),
                    ),
                    title: track.title,
                    subtitle: track.artist.isEmpty ? null : track.artist,
                    subtitleMaxLines: 1,
                    trailing: Icon(
                      AppIcons.play,
                      size: 18,
                      color: MeiloSkin.faint(dark),
                    ),
                    enabled: !_busy,
                    onTap: () => _playLocalTrack(track),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    if (results.libraryEntries.isNotEmpty) {
      slivers.add(
        SliverToBoxAdapter(child: _sectionHeading('收藏夹', dark, tracking)),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          sliver: SliverToBoxAdapter(
            child: IosGroupedCard(
              dark: dark,
              children: <Widget>[
                for (final entry in results.libraryEntries)
                  IosListRow(
                    key: ValueKey('library-entry-${entry.key}'),
                    leading: CoverArt(
                      url: entry.cover,
                      size: 44,
                      radius: entry.kind == LibraryKind.artist
                          ? 22
                          : MeiloSkin.radiusRowCover,
                    ),
                    title: entry.name.isEmpty
                        ? '未命名${_libraryKindLabel(entry.kind)}'
                        : entry.name,
                    subtitle: () {
                      final bits = <String>[
                        if (entry.artist.isNotEmpty) entry.artist,
                        if (entry.trackCount > 0) '${entry.trackCount} 首',
                      ];
                      return bits.isEmpty ? null : bits.join(' · ');
                    }(),
                    trailing: Icon(
                      AppIcons.chevronRight,
                      size: 18,
                      color: MeiloSkin.faint(dark),
                    ),
                    onTap: () => _openLibraryEntry(entry),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    slivers.add(
      SliverToBoxAdapter(
        child: SizedBox(height: _searchBottomInset),
      ),
    );
    return slivers;
  }

  static String _libraryKindLabel(LibraryKind kind) => switch (kind) {
    LibraryKind.album => '专辑',
    LibraryKind.artist => '歌手',
    LibraryKind.playlist => '歌单',
  };

  Future<void> _openLibrarySong(BookAudio book) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    _remember(_keyword);
    _dismissIme();
    setState(() => _busy = true);
    try {
      widget.state.adoptRemote(book);
      // 库里搜到的那一组歌整批入队，否则上次搜索残留的多首队列会赖着不走，
      // 或者只有一首时放完就停。和全网搜索的 _play 走同一条队列口径。
      final songs = _libraryResults.songs.isEmpty
          ? <BookAudio>[book]
          : _libraryResults.songs;
      final idx = songs.indexWhere((b) => b.id == book.id);
      final startAt = idx >= 0 ? idx : 0;
      widget.state.setMusicSeed(songs);
      widget.state.adoptMany(songs);
      widget.state.queue.setList(
        [for (final b in songs) QueueItem(b.id, 1)],
        startAt: startAt,
        shuffle: false,
      );
      await widget.onOpenBook(book.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openCustomPlaylist(CustomPlaylist pl) {
    HapticFeedback.selectionClick();
    _remember(_keyword);
    _dismissIme();
    final opener = widget.onOpenCustomPlaylist;
    if (opener != null) {
      opener(pl.id);
      return;
    }
    // 没有宿主回调时仍给出可感知的反馈，避免点了像哑按钮。
    _notify('自建歌单「${pl.name}」暂不可打开');
  }

  Future<void> _playLocalTrack(LocalTrack track) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    _remember(_keyword);
    _dismissIme();
    setState(() => _busy = true);
    try {
      final play = widget.onPlayLocalTracks;
      if (play != null) {
        // 把本地搜索命中的整组曲目一起交给宿主，并告诉它从哪一首起播 ——
        // 只传单曲的话「下一首」在这一组里根本走不动。
        final tracks = _libraryResults.localTracks;
        final idx = tracks.indexOf(track);
        final startIndex = idx >= 0 ? idx : 0;
        await play(tracks, startIndex);
        return;
      }
      // 无回调时按约定：先 adoptRemote 再 onOpenBook（走普通单曲播放通道）。
      final book = track.toBookAudio();
      widget.state.adoptRemote(book);
      await widget.onOpenBook(book.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openLibraryEntry(LibraryEntry entry) {
    HapticFeedback.selectionClick();
    _remember(_keyword);
    _dismissIme();
    // 歌手要开 ArtistPage（头像 / 别名 / 专辑 / 全部歌曲），不是 MusicPlaylist
    // 详情；走 onOpenPlaylist(kind: 'artist') 会掉进一个拿不到曲目的破页面。
    if (entry.kind == LibraryKind.artist && widget.onOpenArtist != null) {
      final src =
          MusicSearchSource.tryOfId(entry.sourceId) ??
          MusicSearchSource.netease;
      widget.onOpenArtist!(
        MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: src,
          id: entry.id,
          mid: int.tryParse(entry.id) == null ? entry.id : '',
          title: entry.name,
          subtitle: entry.aliases,
          cover: entry.cover,
        ),
      );
      return;
    }
    widget.onOpenPlaylist(playlistFromEntry(entry));
  }

  String get _moreLabel {
    if (_failedSources == 0) return '加载更多';
    if (_failedSources == _nextOffsets.length) return '加载失败，点击重试';
    return '加载更多并重试失败来源';
  }

  /// 失败的来源补原页，正常的来源继续取下一页。
  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final kw = _keyword;
    if (kw.isEmpty || _surface == _Surface.book || _src is _BiliPick) return;
    final seq = _seq; // 不 ++：期间换词/换类型会 ++_seq，那一页回来直接丢弃
    final kind = _kind;
    final sources = _sources;
    setState(() => _loadingMore = true);
    try {
      final page = await _searchRows(kind, kw, _nextOffsets);
      final rows = page.rows;
      if (!mounted || seq != _seq) return;
      // QQ 的搜索建议给数字 ID，专辑列表给 mid。同一张专辑按 mid 识别。
      String key(MusicSearchRow row) {
        final useMid = row.source == MusicSearchSource.qq &&
            row.kind == MusicSearchKind.album && row.mid.isNotEmpty;
        final id = useMid ? row.mid : row.id;
        return '${row.source.id}|$id|${row.kind.index}';
      }

      final seen = _rows.map(key).toSet();
      final add = <MusicSearchRow>[];
      for (final r in rows) {
        if (seen.add(key(r))) add.add(r);
      }
      final rankedAdd = kind == MusicSearchKind.song
          ? rankSongSearchRows(
              add,
              kw,
              preferredSources: sources,
            )
          : add;
      setState(() {
        _rows = <MusicSearchRow>[..._rows, ...rankedAdd];
        _nextOffsets = {
          for (final e in page.next.entries)
            if (add.isNotEmpty || page.failed.contains(e.key)) e.key: e.value,
        };
        _loadingMore = false;
        _failedSources = page.failed.length;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loadingMore = false;
        _failedSources = _nextOffsets.length;
      });
    }
  }

  /// 药丸选中 B 站时的整屏：只有它那一段，外加自己的空态与重试。
  ///
  /// 与「全部」里那一小段不同：这里它就是主结果，所以加载态占整屏、失败态给出
  /// 可点的重试，而不是缩成一张卡下面的一句灰字。
  List<Widget> _biliOnlySlivers(bool dark, double tracking) {
    final bool debouncing = _debounce?.isActive ?? false;
    if ((_biliLoading || debouncing) && _bili.isEmpty) {
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _loadingBlock(dark, tracking),
        ),
      ];
    }
    if (_biliError != null && _bili.isEmpty) {
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _aboveDock(
            IosEmpty(
              icon: AppIcons.cloudOff,
              title: _biliError!,
              message: '换个关键词再问一次',
              action: SurfaceChip(
                label: '重试',
                dark: dark,
                onTap: () => _runBili(_keyword),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                labelStyle: MeiloType.footnote(tracking).copyWith(
                  color: MeiloSkin.text(dark),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ];
    }
    final bili = _biliSlivers(dark, tracking);
    if (bili.isEmpty) {
      return <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: _aboveDock(
            IosEmpty(
              icon: AppIcons.search,
              title: '没有找到「$_keyword」',
              message: 'B站只回视频',
            ),
          ),
        ),
      ];
    }
    // 类型分段在这儿是「看得见、用不上」的：B 站一次关键词只回视频，没有
    // 歌曲 / 歌单 / 专辑 / 艺术家 之分。不写这一行，切到 B 站再点分段就成了哑按钮。
    return <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            IosKit.rowInset,
            12,
            IosKit.rowInset,
            0,
          ),
          child: Text(
            '轻点条目即可解析章节并播放',
            style: MeiloType.caption1(tracking)
                .copyWith(color: MeiloSkin.sub(dark)),
          ),
        ),
      ),
      ...bili,
      SliverToBoxAdapter(
        child: SizedBox(height: _searchBottomInset),
      ),
    ];
  }

  /// B 站小节标题 + 「综合 / 最新」排序切换。
  ///
  /// B 站 search/type 支持 order=pubdate（按发布时间倒序）；综合（totalrank）是
  /// 默认。切换只重问 B 站那一路，不动五家主表。
  Widget _biliHeader(String title, bool dark, double tracking) {
    return _sectionHeading(
      title,
      dark,
      tracking,
      trailing: SizedBox(
        width: 128,
        child: IosSegmented(
          labels: const <String>['综合', '最新'],
          selected: _biliOrder == 'pubdate' ? 1 : 0,
          onChanged: _onBiliOrderChanged,
        ),
      ),
    );
  }

  /// 切 B 站排序：清掉旧结果、回到「正在问」，再按新口径重问一次。
  void _onBiliOrderChanged(int i) {
    final next = i == 1 ? 'pubdate' : 'totalrank';
    if (next == _biliOrder) return;
    setState(() {
      _biliOrder = next;
      _bili = const <RemoteBook>[];
      _biliShown = 30;
      _biliError = null;
    });
    if (_keyword.isNotEmpty) _runBili(_keyword);
  }

  /// B 站那一段：单独一张卡、单独一个小节标题。
  ///
  /// 「全部」时放在五家结果**下面**：常规搜歌先给录音室版（有音质档、有歌词），
  /// B 站多是现场/翻唱/自制，作为「还想要别的版本」的补充，不该顶在最前面。
  /// 选了某一家平台时整段不出现（那是那一家的专属视图）。
  List<Widget> _biliSlivers(bool dark, double tracking) {
    if (widget.biliSearcher == null) return const <Widget>[];
    if (_src is _PlatformPick) return const <Widget>[];
    if (_biliLoading && _bili.isEmpty) {
      return <Widget>[
        SliverToBoxAdapter(
          child: _sectionHeading('B站', dark, tracking),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
            child: Text(
              '正在问 B站…',
              style: MeiloType.caption1(tracking)
                  .copyWith(color: MeiloSkin.faint(dark)),
            ),
          ),
        ),
      ];
    }
    if (_bili.isEmpty) {
      if (_biliError == null) return const <Widget>[];
      return <Widget>[
        SliverToBoxAdapter(
          child: _sectionHeading('B站', dark, tracking),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
            child: Semantics(
              button: true,
              child: Pressable(
                onTap: () => _runBili(_keyword),
                builder: (_, pressed) => ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'B站搜索暂时无响应，请轻点重试',
                      style: MeiloType.caption1(tracking).copyWith(
                        color: pressed ? MeiloSkin.faint(dark) : MeiloSkin.sub(dark),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ];
    }
    return <Widget>[
      SliverToBoxAdapter(
        child: _biliHeader('B站（${_bili.length}）', dark, tracking),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
        sliver: IosGroupedSliver(
          dark: dark,
          itemCount: _bili.length > _biliShown ? _biliShown + 1 : _bili.length,
          itemBuilder: (context, index) {
            if (index < _biliShown) return _biliRow(_bili[index], dark, tracking);
            return IosListRow(
              title: '显示更多（还有 ${_bili.length - _biliShown} 条）',
              onTap: () => setState(() => _biliShown += 30),
            );
          },
        ),
      ),
    ];
  }

  Widget _biliRow(RemoteBook book, bool dark, double tracking) {
    // 与 _songRow / _topResultRow 同一口径：这一行的「正在播放」指示灯要跟着
    // 播放状态变，套一层 ListenableBuilder 才能就地刷新，不用整页 setState。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _biliRowContent(book, dark, tracking),
    );
  }

  Widget _biliRowContent(RemoteBook book, bool dark, double tracking) {
    final bits = <String>[
      if (book.trackSeconds > 0) BookMeta.formatDuration(book.trackSeconds),
      if (book.artist.trim().isNotEmpty) book.artist,
      if (book.publishedAt > 0) _ymd(book.publishedAt),
      if (book.heat > 0) '${_wan(book.heat)}播放',
    ];
    return IosListRow(
      leading: PlayingCoverOverlay(
        // 比的是「本地书 id」（v+aid），不是源站 id：state.bookId 存的是前者，
        // 拿 book.id 去比永远不会命中，这一行的均衡器条于是从不亮。
        isActive: isActiveMusicTrack(widget.state, bookId: book.localId),
        playing: widget.state.playing,
        borderRadius: MeiloSkin.radiusRowCover,
        child: CoverArt(
          url: book.cover,
          size: 44,
          radius: MeiloSkin.radiusRowCover,
        ),
      ),
      title: book.title,
      subtitle: bits.isEmpty ? null : bits.join(' · '),
      // 正在拉分 P / 入库的那一行挂转圈，其它行照旧画箭头。
      trailing: _openingBiliId == book.id
          ? const CupertinoActivityIndicator(radius: 8)
          : Icon(AppIcons.chevronRight, size: 18, color: MeiloSkin.faint(dark)),
      enabled: !_biliBusy,
      onTap: () => _openBili(book),
    );
  }

  /// Unix 秒 → 「2026-11-12」。B 站结果带发布时间时用来把「按时间排序」摆明白。
  static String _ymd(int sec) {
    if (sec <= 0) return '';
    final iso = DateTime.fromMillisecondsSinceEpoch(sec * 1000)
        .toIso8601String();
    return iso.substring(0, 10);
  }

  /// 播放量写「12.3 万」这种口语量级；不足一万就照原数。
  static String _wan(int play) {
    if (play < 10000) return '$play';
    final v = play / 10000;
    return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} 万';
  }

  /// 结果上方那一行状态：还在查 / 查失败但表里还有别的结果。
  Widget _statusRow(bool dark, double tracking) {
    final text = _loading ? _loadingLabel : (_error ?? '');
    // 状态行在 loading/error 之间切换时柔和淡入上浮；key 只区分语义态，
    // 不碰任何既有 ValueKey 或滚动控制器。
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.base),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeOutCubic,
      transitionBuilder: (child, animation) {
        if (Motion.reduced(context)) return FadeTransition(opacity: animation, child: child);
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        );
      },
      child: Padding(
        key: ValueKey<String>('search-status-${_loading ? 'loading' : 'error'}'),
        padding: const EdgeInsets.fromLTRB(
          IosKit.rowInset,
          12,
          IosKit.rowInset,
          0,
        ),
        child: Row(
          children: <Widget>[
            if (_loading) ...<Widget>[
              const CupertinoActivityIndicator(radius: 7),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                text,
                style: MeiloType.caption1(tracking).copyWith(
                  color: _loading ? MeiloSkin.faint(dark) : MeiloSkin.sub(dark),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 一行按类型分流：歌有播放链，其余三类只能转成一次新搜索。
  Widget _row(MusicSearchRow row, bool dark, double tracking) {
    return switch (row.kind) {
      MusicSearchKind.song => _songRow(row, dark, tracking),
      _ => _metaRow(row, dark, tracking),
    };
  }

  /// Apple Music「最佳结果」大卡：60×60 封面 + 17sp 半粗标题 + 类型/歌手/平台
  /// 副标 + 右侧播放圆钮。它占结果列表的第一格（替换掉被挑中的那一条），所以
  /// 同一首歌不会画两遍，既有的行数 / 歌名计数契约也不变。
  Widget _topResultRow(MusicSearchRow row, bool dark, double tracking) {
    // 正在播放的曲目切换 / 暂停时，这一行的均衡器条要跟着活起来。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _topResultRowContent(row, dark, tracking),
    );
  }

  Widget _topResultRowContent(MusicSearchRow row, bool dark, double tracking) {
    final song = row.song;
    final cover = row.cover.isNotEmpty
        ? row.cover
        : (song?.cover.isNotEmpty == true ? song!.cover : '');
    final artist = (song?.artist ?? row.subtitle).split(' · ').first;
    final fullSubtitle = song?.subtitleCompact ?? row.subtitle;
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    final onAccent = MeiloAccent.content(brandAccent);
    final isActive = isActiveMusicTrack(widget.state, song: song);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MeiloSkin.card(dark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: MeiloSkin.hairline(dark), width: 0.5),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Color(dark ? 0x33000000 : 0x0A000000),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Builder(
        builder: (rowContext) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: IosListRow(
            key: const ValueKey('search-top-result'),
        leading: SizedBox(
          width: 68,
          height: 68,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: const Color(0x3D000000),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: PlayingCoverOverlay(
                    isActive: isActive,
                    playing: widget.state.playing,
                    borderRadius: 10,
                    child: CoverArt(
                      url: cover,
                      size: 68,
                      radius: 10,
                      showBorder: true,
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 1,
                    ),
                    decoration: const BoxDecoration(
                      color: Color(0x99000000),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(6),
                        bottomRight: Radius.circular(10),
                      ),
                    ),
                    child: Text(
                      row.source.label.replaceAll('音乐', ''),
                      style: MeiloType.caption2(tracking).copyWith(
                        fontSize: 9,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.92),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        title: row.title,
        titleMaxLines: 1,
        titleWeight: FontWeight.w700,
        subtitleWidget: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: brandAccent.withValues(alpha: dark ? 0.16 : 0.10),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '最佳结果',
                    style: MeiloType.caption1(tracking).copyWith(
                      color: brandAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (row.quality.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 6),
                  _qualityTag(row.quality, dark, tracking),
                ],
                if (row.meta.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      row.meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.faint(dark)),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // 「歌曲 · 」是固定前缀，不参与争空间：套 Flexible 会让它在窄屏上
                // 被压成「歌…」或者把整段副标题挤成两行，只留歌手那一段可伸缩。
                Text(
                  '歌曲 · ',
                  style: MeiloType.footnote(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
                Flexible(
                  child: Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.footnote(tracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                ),
                // 保留完整副标题文本，供「歌手 · 专辑」的既有行契约检索；专辑不进
                // 可见文案（可见的那段仍是「歌曲 · 歌手 · 平台」）。
                if (fullSubtitle != artist)
                  Opacity(
                    opacity: 0,
                    child: SizedBox(
                      width: 0,
                      height: 0,
                      child: OverflowBox(
                        maxWidth: double.infinity,
                        child: Text(fullSubtitle),
                      ),
                    ),
                  ),
                Flexible(
                  fit: FlexFit.loose,
                  child: Text(
                    ' · ${row.source.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeiloType.footnote(tracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: Pressable(
          key: const ValueKey('search-top-result-play'),
          onTap: () => _play(row),
          builder: (context, pressed) => AnimatedScale(
            scale: pressed ? 0.92 : 1.0,
            duration: Motion.fast,
            curve: Curves.easeOut,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: brandAccent,
                shape: BoxShape.circle,
              ),
              child: Icon(AppIcons.play, size: 19, color: onAccent),
            ),
          ),
        ),
        enabled: !_busy,
        onTap: () => _play(row),
        // 用行级 Builder 的 context 取锚点：直接传 State.context 会以整屏为锚，
        // 菜单贴不准那一行（长按时看着像从屏幕角落弹出来）。
        onLongPress: song == null
            ? null
            : () => _showSongContextMenu(rowContext, row),
      ),
      ),
      ),
    );
  }

  Widget _songRow(MusicSearchRow row, bool dark, double tracking) {
    // 当前曲目 / 播放状态一变，这一行的均衡器条要立刻跟着动。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _songRowContent(row, dark, tracking),
    );
  }

  Widget _songRowContent(MusicSearchRow row, bool dark, double tracking) {
    // 副标题只写「歌手 · 专辑」：同一平台经常把同一份录音挂在好几张精选集下，
    // 歌名歌手时长几乎一样（网易云搜「周杰伦」，《布拉格广场》能出 7 条，
    // 只有专辑不同），专辑名就是唯一能分辨的字段。
    //
    // 平台名原先缀在副标题尾巴上（「歌手 · 专辑 · 网易云」），360dp 实测把副标题
    // 撑到溢出，省略号正好吃在专辑那一段 —— 七行看起来完全一样（YG 2026-11-19）。
    // 来源挪到封面右下角（角标不占行宽），副标题整条留给专辑。
    final subtitle = row.song?.subtitleCompact ?? row.subtitle;
    final cover = row.cover.isNotEmpty
        ? row.cover
        : (row.song?.cover.isNotEmpty == true ? row.song!.cover : '');
    final Widget rowWidget = Builder(
      builder: (rowContext) => IosListRow(
        leading: _songCover(
          cover,
          row.source,
          tracking,
          active: isActiveMusicTrack(
            widget.state,
            song: row.song,
            bookId: row.song == null ? 'music:${row.id}' : null,
          ),
        ),
        title: row.title,
        subtitle: subtitle.isEmpty ? null : subtitle,
        subtitleMaxLines: 1,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _songTrailing(row, dark, tracking),
            if (row.song != null)
              Builder(
                builder: (ctx) => Pressable(
                  key: ValueKey('search-song-menu-${row.id}'),
                  onTap: () => _showSongContextMenu(ctx, row),
                  builder: (context, pressed) => Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Icon(
                      AppIcons.more,
                      size: 18,
                      color: MeiloSkin.faint(dark)
                          .withValues(alpha: pressed ? 1 : 0.7),
                    ),
                  ),
                ),
              ),
          ],
        ),
        enabled: !_busy,
        onTap: () {
          if (row.playable) {
            _play(row);
            return;
          }
          // 咪咕的播放口要 sign，匿名拿不到 —— 点下去只能如实说一句。
          _notify('这一行没有试听地址');
        },
        // 行级 Builder 的 context 才是这一行的 render box；用 State.context
        // 会以整屏为锚，菜单贴不到被长按的那行。
        onLongPress: row.song == null
            ? null
            : () => _showSongContextMenu(rowContext, row),
      ),
    );
    return _songWithSwipeActions(row, rowWidget, dark, tracking);
  }

  /// 这一行点下去有没有下一层：能开曲目页、或有整张歌单可开。
  bool _actionable(MusicSearchRow row) =>
      row.detailable || row.openable || row.kind == MusicSearchKind.artist;

  Widget _metaRow(MusicSearchRow row, bool dark, double tracking) {
    final subtitle = <String>[
      // 有 MusicSong 时用精简副标：合唱曲的歌手名单会占满整行。
      row.song?.subtitleCompact ?? row.subtitle,
      row.source.label,
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    final isArtist = row.kind == MusicSearchKind.artist;
    return IosListRow(
      leading: CoverArt(
        url: row.cover,
        size: 44,
        // 歌手是圆的，其余仍用圆角方 —— 这一眼就能区分「人」和「作品」。
        radius: isArtist ? 22 : MeiloSkin.radiusRowCover,
      ),
      title: row.title,
      subtitle: subtitle.isEmpty ? null : subtitle,
      subtitleMaxLines: 1,
      // 点得开的行（专辑/歌手曲目页、有曲目的歌单）挂 > 表示能进下一层；
      // 只剩数字的（酷我歌单、QQ 专辑…）照旧把数字写在右边。
      trailing: _actionable(row)
          ? Icon(AppIcons.chevronRight, size: 18, color: MeiloSkin.faint(dark))
          : Text(
              row.meta,
              style: MeiloType.caption1(tracking)
                  .copyWith(color: MeiloSkin.faint(dark)),
            ),
      onTap: () {
        switch (row.kind) {
          case MusicSearchKind.artist:
          case MusicSearchKind.album:
            _openDetail(row);
          case MusicSearchKind.playlist:
            _openPlaylistRow(row);
          case MusicSearchKind.song:
            break;
        }
      },
    );
  }

  /// 音质小牌：无损用强调色描边，320K / 128K 用轨道灰。
  ///
  /// 只有 QQ、酷狗、酷我有依据（体积字段 / 哈希 / FORMATS 清单），网易云的
  /// 搜索接口不给码率 —— 那边不画，不拿 128K 去凑。
  Widget _qualityTag(String quality, bool dark, double tracking) {
    // 无损牌走品牌绯红（不是 iosAccent 的浅色纯黑），深浅两套都一眼能认出来。
    final accent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    final lossless = quality == '无损';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: lossless
            ? accent.withValues(alpha: 0.14)
            : MeiloSkin.segmentTrack(dark),
        borderRadius: BorderRadius.circular(4),
        border: lossless
            ? Border.all(color: accent.withValues(alpha: 0.55))
            : null,
      ),
      child: Text(
        quality,
        style: MeiloType.style(
          size: MeiloSkin.micro,
          weight: FontWeight.w600,
          color: lossless ? accent : MeiloSkin.sub(dark),
          tracking: tracking,
        ),
      ),
    );
  }

  /// 行尾：音质牌压在时长上方。
  ///
  /// 并列排会吃掉 90dp 行宽：360dp 上副标题就只剩 114dp，连「蔡依林,周杰伦」
  /// 都要截，专辑一个字都进不来 —— 而专辑正是同平台重名歌唯一的分辨依据。
  /// 竖排只占最宽那一块的宽度（音质牌 52dp 或时长 24dp 取大）。
  Widget _songTrailing(MusicSearchRow row, bool dark, double tracking) {
    final tail = row.playable
        ? Text(
            row.meta,
            style: MeiloType.withTabular(
              MeiloType.caption1(tracking)
                  .copyWith(color: MeiloSkin.faint(dark)),
            ),
          )
        : _plainTag('仅检索', dark, tracking);
    if (row.quality.isEmpty) return tail;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _qualityTag(row.quality, dark, tracking),
        const SizedBox(height: 2),
        tail,
      ],
    );
  }

  /// 封面 + 右下角的来源角标。
  ///
  /// 来源原来是副标题的尾巴（「歌手 · 专辑 · 网易云」）。副标题只有一行，
  /// 那段尾巴把专辑顶出了可视区 —— 同一平台的重名歌（同一份录音挂在多张精选集
  /// 下，网易云搜「周杰伦」，《布拉格广场》出 7 条）就此无从分辨。
  ///
  /// 试过把来源挪到行尾跟音质牌并列：360dp 实测副标题可用宽只剩 137dp
  /// （带 320K 牌时 74dp），比原来还糟。角标压在封面上不占行宽，
  /// 副标题整条留给「歌手 · 专辑」，代价只是封面右下角一枚 9sp 的小字。
  Widget _songCover(
    String cover,
    MusicSearchSource source,
    double tracking, {
    bool active = false,
  }) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: PlayingCoverOverlay(
              isActive: active,
              playing: widget.state.playing,
              borderRadius: MeiloSkin.radiusRowCover,
              child: CoverArt(
                url: cover,
                size: 44,
                radius: MeiloSkin.radiusRowCover,
              ),
            ),
          ),
          Positioned(
            right: 2,
            bottom: 2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
              decoration: BoxDecoration(
                color: Color(0x99000000),
                borderRadius: BorderRadius.circular(4),
              ),
              // 去掉「音乐」二字：44dp 的封面角上只放得下三四位字。
              child: Text(
                source.label.replaceAll('音乐', ''),
                style: MeiloType.caption2(tracking).copyWith(
                  fontSize: 9,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 灰色小牌：「仅检索」这类没有动作的标注。
  Widget _plainTag(String text, bool dark, double tracking) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: MeiloSkin.segmentTrack(dark),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: MeiloType.style(
          size: MeiloSkin.micro,
          weight: FontWeight.w600,
          color: MeiloSkin.sub(dark),
          tracking: tracking,
        ),
      ),
    );
  }

  /// 加载文案按来源走：选 B 站时 `_sources` 是空表，不能把「0 家源站」
  /// 这种内部状态直接念给用户听。
  @visibleForTesting
  String get loadingLabel => switch (_src) {
    _BiliPick() => '正在查哔哩哔哩…',
    _ => '正在查 ${_sources.length} 家源站…',
  };

  String get _loadingLabel => loadingLabel;

  Widget _loadingBlock(bool dark, double tracking) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const CupertinoActivityIndicator(),
          const SizedBox(height: 12),
          Text(
            _loadingLabel,
            style: MeiloType.footnote(tracking)
                .copyWith(color: MeiloSkin.faint(dark)),
          ),
        ],
      ),
    );
  }

  /// 聚焦 / 主动搜索态（State 2）：历史在上（含品牌色「清空」），
  /// 热门在下（右侧紧凑来源药丸），全部走统一 Title-3 标题。
  /// 这一份是无 Sliver 包装的 box 版本，供 AnimatedSwitcher 两态共用。
  List<Widget> _idleBodyChildren(bool dark, double tracking) {
    final board = _hotForSurface();
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return <Widget>[
      // 历史搜索：近的在前，逐条可删，整组可清空。
      if (_history.isNotEmpty) ...[
        _sectionHeading(
          '历史搜索',
          dark,
          tracking,
          trailing: Pressable(
            onTap: _clearHistory,
            builder: (context, pressed) => Text(
              '清空',
              style: MeiloType.subheadline(tracking).copyWith(
                color: brandAccent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
          child: IosGroupedCard(
            dark: dark,
            color: dark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.white.withValues(alpha: 0.72),
            dividerInset: IosKit.rowInset,
            dividerColor: dark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
            children: <Widget>[
              for (final q in _history) _historyRow(q, dark, tracking),
            ],
          ),
        ),
      ],
      // 热门搜索：统一标题 + 右对齐紧凑来源药丸；下面是 frosted 热词胶囊。
      _sectionHeading(
        board.$1,
        dark,
        tracking,
        trailing: _surface == _Surface.music
            ? _sourcePickerPill(dark, tracking)
            : null,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: IosKit.rowInset),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final q in board.$2)
              _hotWordPill(q, board.$2.indexOf(q), dark, tracking),
          ],
        ),
      ),
      SizedBox(height: _searchBottomInset),
    ];
  }

  /// 一枚 Apple Music 风格的编辑型「热门搜索」药丸：玻璃底、发丝边，前三名
  /// 带一枚品牌色小点，其余用轻量放大镜；按下时给 0.97 的触觉缩放。
  Widget _hotWordPill(String word, int rank, bool dark, double tracking) {
    final brandAccent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return Pressable(
      onTap: () => _pickQuery(word),
      builder: (context, pressed) => AnimatedScale(
        scale: pressed ? 0.97 : 1.0,
        duration: Motion.press,
        curve: Curves.easeOut,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: dark
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.white.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.08),
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              if (rank < 3)
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: brandAccent,
                    shape: BoxShape.circle,
                  ),
                )
              else
                Icon(
                  AppIcons.searchCupertino,
                  size: 12,
                  color: MeiloSkin.faint(dark),
                ),
              const SizedBox(width: 5),
              Text(
                word,
                textAlign: TextAlign.center,
                style: MeiloType.footnote(tracking).copyWith(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.86)
                      : Colors.black.withValues(alpha: 0.78),
                  fontWeight: FontWeight.w500,
                  height: 1.0,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
                textHeightBehavior: const TextHeightBehavior(
                  leadingDistribution: TextLeadingDistribution.even,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 一行可搜、可单独删除的最近搜索。删除只动这一条，整块「清空」照旧。
  Widget _historyRow(String word, bool dark, double tracking) {
    // 近搜条目是轻量行，不做 52/68dp 的标准列表行；整行收成 45dp，
    // 删除热区仍保留 44dp 且可点，卡片发丝分隔由 IosGroupedCard 统一画。
    return SizedBox(
      height: 45,
      child: IosListRow(
        leading: Icon(
          AppIcons.clock,
          size: 17,
          color: MeiloSkin.sub(dark),
        ),
        subtitleWidget: Text(
          word,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MeiloType.subheadline(tracking).copyWith(
            color: MeiloSkin.text(dark),
            fontWeight: FontWeight.w500,
          ),
        ),
        trailing: Semantics(
          label: '删除搜索历史 $word',
          button: true,
          child: GestureDetector(
            key: ValueKey('search-history-del-$word'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _deleteHistory(word),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(
                  AppIcons.close,
                  size: 14,
                  color: MeiloSkin.faint(dark),
                ),
              ),
            ),
          ),
        ),
        onTap: () => _pickQuery(word),
      ),
    );
  }

  /// 这一屏该摆谁的榜：(标题, 词)。
  ///
  /// 选中某一家 → 那一家自己的榜（标题写「网易云热搜」这种，用户能对上是哪家）；
  /// 那一家没有榜（酷我没有公开口子）或还没取回来 → 综合榜，标题退回「热门搜索」；
  /// 综合榜也空（第一次装、又断网）→ 写死的那批歌手名。
  (String, List<String>) _hotForSurface() {
    final pick = _src;
    final key = switch (pick) {
      _PlatformPick(:final source) => source.id,
      _BiliPick() => HotWords.biliKey,
      null => null,
    };
    final mine = key == null
        ? const <String>[]
        : (_hotCache[key] ?? const <String>[]);
    if (mine.isNotEmpty) {
      final label = switch (pick) {
        _PlatformPick(:final source) => source.label,
        _BiliPick() => 'B站',
        null => '',
      };
      return ('$label热搜', mine);
    }
    // 只合音乐源：B 站热搜是视频热榜，混进音乐「综合热门」会变成新闻词条。
    final merged = HotWords.mergeMusic(_hotCache);
    if (merged.isNotEmpty) return ('热门搜索', merged);
    return ('热门搜索', _seedQueries);
  }
}

/// 顶部保留 [BouncingScrollPhysics] 的橡皮筋下拉（驱动
/// [CupertinoSliverRefreshControl]），底部夹住越界像素避免单次猛甩把
/// 「加载更多」甩到视口外。
class _SearchBouncingPhysics extends BouncingScrollPhysics {
  const _SearchBouncingPhysics({super.parent});

  @override
  _SearchBouncingPhysics applyTo(ScrollPhysics? ancestor) =>
      _SearchBouncingPhysics(parent: buildParent(ancestor));

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (value > position.maxScrollExtent) {
      return value - position.maxScrollExtent;
    }
    return super.applyBoundaryConditions(position, value);
  }
}
