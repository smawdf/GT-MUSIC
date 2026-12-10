import 'dart:async';

import 'package:flutter/cupertino.dart'
    show
        CupertinoAlertDialog,
        CupertinoDialogAction,
        CupertinoTextField,
        showCupertinoDialog;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:lpinyin/lpinyin.dart';

import '../core/meilo_skin.dart';
import '../core/motion.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import '../custom_playlist_store.dart';
import '../downloaded_library.dart';
import '../library_store.dart';
import '../models.dart';
import '../music_book.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../music_search_rows.dart';
import '../pinyin_search.dart';
import '../queue.dart';
import '../local_music.dart';
import '../remote_catalog.dart';
import '../song_queue.dart';
import '../state.dart';
import 'common.dart';
import 'downloaded_library_page.dart';
import 'ios/alphabet_index_bar.dart';
import 'ios/app_icons.dart';
import 'ios/context_menu.dart';
import 'ios/kit.dart';
import 'ios/nav.dart';
import 'ios/swipe_track_row.dart';
import 'local_music_page.dart';
import 'replay_page.dart';
import 'toast.dart';

/// 音乐库页上的四个入口。库页本身不再铺歌，只留这四行；点哪一行进来
/// 看哪一份列表（2026-11-02 用户要求：歌曲不要列在外面）。
enum MusicListKind {
  recent,

  /// Apple Music Replay：个人听歌统计。放在第二行，冷启动第一屏就能看到。
  replay,
  liked,
  playlists,
  favorites,

  /// 收藏的有声书 / B 站合集（播放页那颗星，且不是音乐平台的单曲）。
  /// 与 [favorites] 分两档：书的行是「艺人 · 共 N 回」、点开按断点续播，
  /// 歌的行是「歌手」、点开就放 —— 混在一页里两套口径都别扭。
  favoriteBooks,

  /// 专辑页/艺术家页/歌单页点「收藏」进的那三个夹子。
  favoriteAlbums,
  favoriteArtists,
  favoritePlaylists,

  /// 离线收听：本机已下载的音频。
  downloaded,

  /// 本机扫描/导入的音频。
  localMusic,
}

extension MusicListKindTitle on MusicListKind {
  /// 二级页大标题，同时也是库页那行的标题。
  String get title => switch (this) {
    MusicListKind.recent => '最近播放',
    MusicListKind.liked => '我喜欢',
    MusicListKind.playlists => '我的歌单',
    MusicListKind.favorites => '我的收藏',
    MusicListKind.favoriteBooks => '我的书库',
    MusicListKind.favoriteAlbums => '收藏的专辑',
    MusicListKind.favoriteArtists => '收藏的歌手',
    MusicListKind.favoritePlaylists => '收藏的歌单',
    MusicListKind.downloaded => '已下载',
    MusicListKind.localMusic => '本地音乐',
    MusicListKind.replay => '音乐回忆',
  };

  /// 右上角那枚计数：歌论「首」，歌单论「个」。
  String countLabel(int n) => switch (this) {
    MusicListKind.playlists => '$n 个',
    MusicListKind.favoriteAlbums => '$n 张',
    MusicListKind.favoriteArtists => '$n 位',
    MusicListKind.favoritePlaylists => '$n 个',
    MusicListKind.favoriteBooks => '$n 本',
    MusicListKind.downloaded => '$n 首',
    MusicListKind.localMusic => '$n 首',
    MusicListKind.replay => '$n 项',
    _ => '$n 首',
  };
}

/// 二级曲库页的排序方式（Task 17）。默认顺序 100% 保留旧行为，
/// 另两档用全拼做稳定排序（'#' 排在 Z 之后）。
enum LibrarySortMode {
  defaultOrder('默认顺序'),
  titleAsc('按标题 A–Z'),
  artistAsc('按歌手 A–Z');

  const LibrarySortMode(this.label);

  final String label;
}

/// 点开某一档时带给二级页的载荷。
///
/// 只有账号那两档需要带内容：它们的来源是 `MyMusic`（登录态 + 缓存），
/// 抓在 [ShelfView] 里，不在 [AppState]。本地两档（最近播放 / 收藏）反正
/// 只有 id，二级页自己问 state 就行，不必让 Shell 存一份快照。
class MusicListRequest {
  const MusicListRequest(
    this.kind, {
    this.liked = const <MusicSong>[],
    this.lists = const <MusicPlaylist>[],
    this.titleOverride,
  });

  final MusicListKind kind;
  final List<MusicSong> liked;
  final List<MusicPlaylist> lists;

  /// 覆盖二级页大标题（每日推荐复用「我喜欢」那套歌曲列表时用）。
  final String? titleOverride;
}

/// 音乐库的二级列表页（最近播放 / 我喜欢 / 我的歌单 / 我的收藏）。
///
/// 视觉照 [AllBooksView] 那一套二级页（`IosPinnedListPage`）：整页不透明、
/// 62dp 返回栏钉在顶上、大标题随滚动折叠、行间一条从文字左缘起画的发丝线。
/// 不透明是硬要求：二级页是「一叠纸」，让主壳的极光透上来会把正文对比度
/// 交给「光刚好滚到哪」（docs/ui-design.md 的铁律）。
class MusicListPage extends StatefulWidget {
  const MusicListPage({
    super.key,
    required this.request,
    required this.state,
    required this.onOpenBook,
    required this.onOpenPlaylist,
    required this.onClose,
    this.onOpenArtist,
    this.onOpenHistory,
    this.onOpenCustomPlaylist,
    this.localMusicStore,
    this.downloadedLibraryStore,
    this.onPlayLocalTracks,
    this.onPlayDownloadedTracks,
    this.onImportLocalFiles,
  });

  final MusicListRequest request;
  final AppState state;
  final Future<void> Function(String bookId) onOpenBook;
  final void Function(MusicPlaylist playlist)? onOpenPlaylist;

  /// 收藏的歌手点开时交给宿主（和搜索页的歌手行同一条路）。
  final void Function(MusicSearchRow row)? onOpenArtist;

  /// 最近播放里点一条（可能是有声书）：按记录的回次续播；没给就退回
  /// [onOpenBook]（单曲 ep=1 时两者等价）。
  final Future<void> Function(String bookId, int ep)? onOpenHistory;

  /// 打开一张自建歌单。由主壳注入，页面自己 Navigator.push，返回键顺滑。
  final void Function(String playlistId)? onOpenCustomPlaylist;

  /// 本地 / 已下载两档的可选依赖。直接在 widget 树里 pump 时会自动建空 store，
  /// 接进主壳时再注入共享实例。
  final LocalMusicStore? localMusicStore;
  final DownloadedLibraryStore? downloadedLibraryStore;

  final Future<void> Function(List<LocalTrack> tracks, int startIndex)?
  onPlayLocalTracks;
  final Future<void> Function(List<DownloadedEntry> entries, int startIndex)?
  onPlayDownloadedTracks;
  final Future<void> Function()? onImportLocalFiles;

  final VoidCallback onClose;

  @override
  State<MusicListPage> createState() => _MusicListPageState();
}

class _MusicListPageState extends State<MusicListPage>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  final FocusNode _filterFocus = FocusNode();

  /// 收藏专辑的网格 / 列表切换过渡：先柔和淡出，换布局后再淡入。
  late final AnimationController _layoutFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    value: 1,
  );

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = (_scroll.offset / IosKit.collapseDistance).clamp(0.0, 1.0);
    // 顶栏里有 BackdropFilter，0.3dp 级的抖动不值得每帧重建一次。
    if ((p - _progress.value).abs() <= 0.004) return;
    _progress.value = p;
  }

  /// 收藏夹里的那一份（专辑 + 歌手）。收藏页只读本地这份，不问源站。
  List<LibraryEntry> _library = const <LibraryEntry>[];

  /// 本机自建歌单。写盘成功会通知 revision，这里订阅后自动重读。
  List<CustomPlaylist> _custom = const <CustomPlaylist>[];

  /// 二级页搜索 / 排序（Task 17）。默认不过滤、不排序，行为与旧版一致。
  final TextEditingController _filter = TextEditingController();
  LibrarySortMode _sort = LibrarySortMode.defaultOrder;

  /// 收藏的专辑二级页：默认 2 列封面网格，点顶栏钮切回列表。
  bool _albumsGrid = true;

  bool get _isFavoriteAlbums =>
      widget.request.kind == MusicListKind.favoriteAlbums;

  bool get _isFavoriteArtists =>
      widget.request.kind == MusicListKind.favoriteArtists;

  /// 网格 ⇄ 列表：换布局的同时从 0 柔和淡入，避免「啪」地换一屏。
  void _toggleAlbumsLayout() {
    setState(() => _albumsGrid = !_albumsGrid);
    _layoutFade.forward(from: 0);
  }

  /// 歌曲列表页才画 Apple Music 的「播放 / 随机播放」双胶囊。
  ///
  /// 宿主现实用 liked + titleOverride='每日推荐' 传每日推荐，这里一并认出来，
  /// 免得视觉上「每日推荐」反而少了这条操作栏。
  bool get _isSongListKind {
    final kind = widget.request.kind;
    return kind == MusicListKind.recent ||
        kind == MusicListKind.liked ||
        kind == MusicListKind.favorites;
  }

  /// 当前列表里实际出现的首字母集合（A–Z + '#'），供索引条淡显不可用字母。
  Set<String> _availableLetters = <String>{};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    CustomPlaylistStore.revision.addListener(_loadCustom);
    // 收藏可能在别处发生（歌手页 / 专辑页 / 首页 ❤️）：订阅版本号自动重读。
    LibraryStore.revision.addListener(_onLibraryRevision);
    _loadLibrary();
    _loadCustom();
  }

  /// 收藏夹变了就重读一次：这一页是常驻的 IndexedStack 子页，没有这条通知
  /// 用户会看到「刚收藏完，我的收藏里还是没有」。
  void _onLibraryRevision() {
    if (!mounted) return;
    unawaited(_loadLibrary());
  }

  Future<void> _loadCustom() async {
    if (widget.request.kind != MusicListKind.playlists) return;
    final list = await CustomPlaylistStore.load();
    if (!mounted) return;
    setState(() => _custom = list);
  }

  Future<void> _loadLibrary() async {
    final kind = widget.request.kind;
    if (kind != MusicListKind.favoriteAlbums &&
        kind != MusicListKind.favoriteArtists &&
        kind != MusicListKind.favoritePlaylists) {
      return;
    }
    try {
      final all = await LibraryStore.load();
      if (!mounted) return;
      setState(() => _library = all);
    } catch (_) {
      // 读不出来就当空夹子。
    }
  }

  @override
  void dispose() {
    CustomPlaylistStore.revision.removeListener(_loadCustom);
    LibraryStore.revision.removeListener(_onLibraryRevision);
    _scroll.removeListener(_onScroll);
    _filter.dispose();
    _filterFocus.dispose();
    _scroll.dispose();
    _progress.dispose();
    _layoutFade.dispose();
    super.dispose();
  }

  bool get _isPlaylists => widget.request.kind == MusicListKind.playlists;

  /// 一首歌 = 来源是任一音乐平台的单集（网易云 / QQ / 酷狗 / 酷我音乐 /
  /// 咪咕），不再只认网易云；听书的书 id 不带这些前缀。
  static bool _isSong(String id) =>
      MusicPlatform.tryOf(RemoteBook.sourceOfLocalId(id) ?? '') != null;

  /// 「最近播放」里一首歌的书目视图。
  ///
  /// 优先运行时库（有完整集表）；冷启动库里没有时退回收藏快照 / 历史条目自带的
  /// 轻量快照 —— 随机播放、左滑起播、长按菜单都要求 `songBook` 非空，
  /// 只认 `db` 会让冷启动后的最近播放整页失去这些能力。
  BookAudio? _recentSongBook(HistoryEntry h) {
    final s = widget.state;
    final inDb = s.book(h.id);
    if (inDb != null) return inDb;
    final fav = s.favBookOf(h.id);
    if (fav != null) return fav;
    return BookAudio(
      id: h.id,
      albumId: int.tryParse(h.remoteId) ?? 0,
      title: h.title,
      artist: h.artist,
      total: h.total > 0 ? h.total : 1,
      cover: h.cover,
      palette: null,
      episodes: const <Episode>[],
    );
  }

  /// 「我的收藏 / 我的书库」里的一行：有声书与单曲共用（库里两者都是 [BookAudio]）。
  ///
  /// 有声书副标报「艺人 · 共 N 回」、点开按历史断点续播（否则会从第 1 回重来）；
  /// 单曲副标报歌手、点开就放。时长只给单曲：拿第一回的时长冒充整本很误导。
  _ListRow _favoriteRow(BookAudio b, AppState s) {
    final total = s.totalOf(b.id);
    final multi = total > 1;
    final artist = b.artist.trim();
    final subtitle = multi
        ? <String>[if (artist.isNotEmpty) artist, '共 $total 回'].join(' · ')
        : artist;
    int? resumeEp;
    // 逐书断点是**优先**的真值：它带「第几回 + 第几秒」，而 history 只有回次。
    // 早先只读 history，于是「听到第 2 回第 5 分钟」在书库行上会被换算成
    // 「第 2 回第 0 秒」重开。
    final saved = s.resumeOf(b.id);
    if (saved != null) {
      resumeEp = saved.ep;
    } else {
      for (final h in s.history) {
        if (h.id == b.id) {
          resumeEp = h.ep;
          break;
        }
      }
    }
    return _ListRow(
      key: b.id,
      cover: b.cover,
      title: b.title.isEmpty ? '未命名' : b.title,
      subtitle: subtitle,
      length: multi ? '' : _songLength(b.id),
      swipeKind: _isSong(b.id) ? MusicListKind.favorites : null,
      songBook: b,
      onTap: () {
        final openHistory = widget.onOpenHistory;
        // 当前正在放的这本：直接开。走 onOpenBook 时 Shell 认得出「同一本书
        // 且已有活音轨」，只会 play() 而不会重新 switchBook —— 当前回次与
        // 秒数原样保留。早先这里要先对 `resumeEp == epIndex` 才算，断点表里
        // 没写这一条时就会误走 onOpenHistory(jumpTo) 把秒数清零。
        if (b.id == s.bookId) {
          widget.onOpenBook(b.id);
          return;
        }
        // 「我的书库」统一走 onOpenBook：它绑的是 _openBookFromLibrary
        // （resumeSaved: true），内部按 pending → resumeOf(ep + seconds) →
        // history(ep) → startEp 精准续播，并自动 enqueueEpisodes 把整本回目
        // 铺进待播队列。早先这里传 onOpenHistory(bookId, ep) 只带回次、不带
        // 秒数，有声书从书库点开永远从那一回的第 0 秒重来。
        if (widget.request.kind == MusicListKind.favoriteBooks) {
          widget.onOpenBook(b.id);
          return;
        }
        if (multi && resumeEp != null && openHistory != null) {
          openHistory(b.id, resumeEp);
        } else {
          widget.onOpenBook(b.id);
        }
      },
    );
  }

  /// 单曲时长：真值在 AppState 的播放真值表里，问不到就不显示，
  /// 不拿「0:00」占位。
  String _songLength(String id) {
    final ep = widget.state.episode(id, 1);
    final secs = ep == null ? 0 : widget.state.epSecondsOf(ep);
    return secs <= 0 ? '' : BookMeta.formatDuration(secs);
  }

  /// 拼音全拼（小写、无分隔符）：按标题/歌手 A–Z 排序用。
  /// lpinyin 遇到生僻字可能抛 PinyinException，降级用原文。
  static String _fullPinyin(String text) {
    if (text.isEmpty) return '';
    try {
      return PinyinHelper.getPinyin(text, separator: '').toLowerCase();
    } catch (_) {
      return text.toLowerCase();
    }
  }

  /// 搜索 + 排序（Task 17）。默认模式且无关键词时返回原列表（同一实例），
  /// 保证旧行为与空态、计数 100% 不变。
  List<_ListRow>? _visibleRowsCache;
  String? _visibleRowsCacheKey;

  List<_ListRow> _visibleRows(List<_ListRow> source) {
    final q = _filter.text.trim();
    // structuralChanges 也会因为播放进度等无关变化重跑 build。列表内容、
    // 查询和排序都没变时直接复用上次结果，避免每帧重做 O(N) 拼音转换 + 排序。
    // _ListRow 每次 _rows() 都会新建闭包，只有 key/title/subtitle/length 是
    // 真正决定过滤与排序结果的内容；key 相同而内容变化时签名也跟着变。
    final signature = StringBuffer()
      ..write(q)
      ..write('\u{0}')
      ..write(_sort.index)
      ..write('\u{0}');
    for (final r in source) {
      signature
        ..write(r.key.length)
        ..write(':')
        ..write(r.key)
        ..write(r.title.length)
        ..write(':')
        ..write(r.title)
        ..write(r.subtitle.length)
        ..write(':')
        ..write(r.subtitle)
        ..write(r.length.length)
        ..write(':')
        ..write(r.length)
        ..write(r.cover.length)
        ..write(':')
        ..write(r.cover)
        ..write('\u{1}');
    }
    final cacheKey = signature.toString();
    final cached = _visibleRowsCache;
    if (cached != null && cacheKey == _visibleRowsCacheKey) {
      if (!identical(cached, _availableLetterRows)) {
        _availableLetters = _availableLetterRowsLetters;
        _availableLetterRows = cached;
      }
      return cached;
    }
    Iterable<_ListRow> rows = source;
    if (q.isNotEmpty) {
      rows = rows.where(
        (r) => matchesQuery(r.title, q) || matchesQuery(r.subtitle, q),
      );
    }
    List<_ListRow> out;
    Set<String>? sortedLetters;
    if (_sort == LibrarySortMode.defaultOrder) {
      out = rows.toList(growable: false);
    } else {
      out = rows.toList();
      // 预构建拼音/首字母缓存：把 sort 比较器里 O(N log N) 次重复转换
    // 降为 O(N) 次，消除大曲库排序与结构变更时的卡顿。
    final pinyinCache = <String, String>{};
    final letterCache = <String, String>{};
      for (final r in out) {
        final key = _sort == LibrarySortMode.titleAsc
            ? r.title
            : r.subtitle.isEmpty
            ? r.title
            : r.subtitle;
        pinyinCache[key] ??= _fullPinyin(key);
        letterCache[key] ??= pinyinInitialLetter(key);
      }
      // Dart 的 List.sort 在 Dart 3 是稳定排序；键相同时保持原序。
      out.sort((a, b) {
        final keyA = _sort == LibrarySortMode.titleAsc
            ? a.title
            : a.subtitle.isEmpty
            ? a.title
            : a.subtitle;
        final keyB = _sort == LibrarySortMode.titleAsc
            ? b.title
            : b.subtitle.isEmpty
            ? b.title
            : b.subtitle;
        final headA = letterCache[keyA]!;
        final headB = letterCache[keyB]!;
        // '#' 排在 Z 之后。
        final rankA = headA == '#' ? 27 : headA.codeUnitAt(0) - 65;
        final rankB = headB == '#' ? 27 : headB.codeUnitAt(0) - 65;
        final byHead = rankA.compareTo(rankB);
        if (byHead != 0) return byHead;
        final byPinyin = pinyinCache[keyA]!.compareTo(pinyinCache[keyB]!);
        if (byPinyin != 0) return byPinyin;
        return keyA.compareTo(keyB);
      });
      // 只用 O(N) 建缓存时算过的首字母重建可用字母集合：默认态仍需逐行算。
      sortedLetters = letterCache.values.toSet();
    }
    _syncAvailableLetters(out, sortedLetters: sortedLetters);
    _visibleRowsCache = out;
    _visibleRowsCacheKey = cacheKey;
    _availableLetterRows = out;
    _availableLetterRowsLetters = _availableLetters;
    return out;
  }

  /// 命中缓存时用来恢复 [_availableLetters] 的快照。
  List<_ListRow>? _availableLetterRows;
  Set<String> _availableLetterRowsLetters = <String>{};

  void _syncAvailableLetters(
    List<_ListRow> rows, {
    Set<String>? sortedLetters,
  }) {
    final letters = sortedLetters ?? <String>{
      for (final r in rows)
        pinyinInitialLetter(
          _sort == LibrarySortMode.artistAsc && r.subtitle.isNotEmpty
              ? r.subtitle
              : r.title,
        ),
    };
    if (letters.length != _availableLetters.length ||
        !letters.containsAll(_availableLetters)) {
      _availableLetters = letters;
    }
  }

  /// 拖擦索引条：找到第一项首字母 >= 目标的偏移量并滚过去。
  void _scrollToLetter(String letter, List<_ListRow> rows) {
    if (rows.isEmpty) return;
    // 还没挂上 viewport（或正在换页）时没有 position，直接返回，
    // 否则 `_scroll.position` 会断言失败。
    if (!_scroll.hasClients) return;
    final targetRank = letter == '#' ? 27 : letter.codeUnitAt(0) - 65;
    var index = rows.indexWhere((r) {
      final head = pinyinInitialLetter(
        _sort == LibrarySortMode.artistAsc && r.subtitle.isNotEmpty
            ? r.subtitle
            : r.title,
      );
      final rank = head == '#' ? 27 : head.codeUnitAt(0) - 65;
      return rank >= targetRank;
    });
    if (index < 0) index = rows.length - 1;
    // 每行 68dp（带副标）。索引条定位必须扣掉顶栏上方的大标题 / 搜索框 /
    // 播放按钮条：以前直接 index*68，字母越靠后偏得越远（问题 #19）。
    const rowHeight = 68.0;
    final scaler = MediaQuery.textScalerOf(context);
    // 大标题：状态栏 + 上下 10 + gapTight + 41dp 行高。
    var header =
        MediaQuery.paddingOf(context).top +
        10 +
        scaler.scale(41) +
        MeiloSkin.gapTight;
    // 二级页搜索框（原始列表非空才出现）：36dp 紧凑框 + 底部 10dp 间距。
    if (_rows().isNotEmpty) header += scaler.scale(36) + 10;
    // 歌曲类二级页的「播放 / 随机播放」双胶囊：上下各 10 + 46 高。
    if (_isSongListKind) header += 10 + _LibraryPlayShuffleBar.height + 10;
    // 歌单页顶部还有一张「新建歌单」分组卡（一行 68dp）。
    if (_isPlaylists) header += 68;
    final rowStep = _isFavoriteAlbums && _albumsGrid
        ? _gridRowStep(scaler)
        : rowHeight;
    // 双列网格：每两格才占一行。
    final rowIndex = _isFavoriteAlbums && _albumsGrid ? index ~/ 2 : index;
    final offset = (header + rowIndex * rowStep).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.animateTo(
      offset,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  /// 收藏专辑网格的单行步进（格子高 + mainAxisSpacing 18）。
  ///
  /// 与 [SliverGrid] 里的算法保持同一把尺子：格子宽 = (可用宽 - 12) / 2。
  double _gridRowStep(TextScaler scaler) {
    // 索引条只在排序态出现，此时网格右侧还让出了 22dp。
    final width = MediaQuery.sizeOf(context).width - IosKit.rowInset * 2 - 22;
    final cellWidth = ((width - 12) / 2).clamp(1.0, double.infinity);
    final cellHeight = cellWidth + 6 + scaler.scale(18) + scaler.scale(16);
    return cellHeight + 18;
  }

  List<_ListRow> _rows() {
    final s = widget.state;
    switch (widget.request.kind) {
      case MusicListKind.recent:
        // 最近播放 = 全部播放记录：不再按网易云过滤，B 站 / 有声书 / 各平台
        // 歌曲只要播放过就进，和首页「继续聆听」同源。
        return s.history
            .map((h) {
              final song = _isSong(h.id);
              return _ListRow(
                key: h.id,
                cover: h.cover,
                title: h.title.isEmpty ? '未命名' : h.title,
                subtitle: h.artist,
                length: _songLength(h.id),
                swipeKind: song ? MusicListKind.recent : null,
                // 冷启动时运行时库是空的：只认 db 的话，最近播放里的单曲
                // 随机播放 / 左滑 / 长按菜单全都不可用。这里退回收藏快照，
                // 再退一步用历史条目本身拼一份轻量书目快照。
                songBook: song ? _recentSongBook(h) : s.book(h.id),
                onTap: widget.onOpenHistory != null
                    ? () => widget.onOpenHistory!(h.id, h.ep)
                    : () => widget.onOpenBook(h.id),
              );
            })
            .toList(growable: false);
      case MusicListKind.liked:
        final liked = widget.request.liked;
        return liked
            .map(
              (song) => _ListRow(
                key: 'song-${song.id}',
                cover: song.cover,
                title: song.name.isEmpty ? '未命名' : song.name,
                // 跨平台混排：副标一律带上平台，用户才知道这首来自网易云/QQ/酷狗。
                subtitle: song.subtitleCompact.trim().isEmpty
                    ? song.source.label
                    : '${song.subtitleCompact} · ${song.source.label}',
                length: song.lengthLabel,
                swipeKind: MusicListKind.liked,
                songBook: musicBook(song),
                // 与歌单页一致：整份列表入队，指针落在点的那首，
                // 否则单集专辑放完这首就没有「下一首」了。
                onTap: () => _playLiked(liked, song),
              ),
            )
            .toList(growable: false);
      case MusicListKind.favorites:
        // 这一档只放歌：书的收藏有独立入口「我的书库」，两边的行口径不同
        // （歌是一行一首、点开就放；书是一行一本、点开按断点续播），混排两边都别扭。
        final songs = <BookAudio>[];
        for (final id in s.favIds) {
          if (!_isSong(id)) continue;
          final b = s.favBookOf(id);
          if (b != null) songs.add(b);
        }
        return <_ListRow>[for (final b in songs) _favoriteRow(b, s)];
      case MusicListKind.favoriteBooks:
        // 书按「最后听到」倒序：这一页多半是继续上次那本；从没听过的（刚收藏）
        // 排在后面。没有收藏时间戳，就用历史的 atMillis 当序。
        // 预扫描历史：原 lastHeard() 取的是「第一条 id 匹配」的 atMillis，
        // 故 putIfAbsent 保留首次出现的值，语义与旧逐条循环完全一致。
        final Map<String, int> lastHeardById = <String, int>{};
        for (final h in s.history) {
          lastHeardById.putIfAbsent(h.id, () => h.atMillis);
        }
        int lastHeard(String id) => lastHeardById[id] ?? -1;
        // 库是运行时抓的，收藏是长期的：库里没有的由收藏快照顶上，
        // 否则「收藏过一天、首页又换了推荐位」这一页就空了。
        final books = <BookAudio>[];
        for (final id in s.favIds) {
          if (_isSong(id)) continue;
          final b = s.favBookOf(id);
          if (b != null) books.add(b);
        }
        books.sort((a, b) => lastHeard(b.id).compareTo(lastHeard(a.id)));
        return <_ListRow>[for (final b in books) _favoriteRow(b, s)];
      case MusicListKind.favoriteAlbums:
        final openAlbum = widget.onOpenPlaylist;
        return _library
            .where((e) => e.kind == LibraryKind.album)
            .map(
              (e) => _ListRow(
                key: e.key,
                cover: e.cover,
                title: e.name.isEmpty ? '未命名专辑' : e.name,
                // 网格副标题只留艺人名：日期 + 首数挤在一起会被截成半截。
                subtitle: e.artist,
                length: '',
                onTap: openAlbum == null
                    ? null
                    : () => openAlbum(_playlistOf(e)),
                onDelete: () => _removeFavorite(e.key),
              ),
            )
            .toList(growable: false);
      case MusicListKind.favoriteArtists:
        final openArtist = widget.onOpenArtist;
        return _library
            .where((e) => e.kind == LibraryKind.artist)
            .map(
              (e) => _ListRow(
                key: e.key,
                cover: e.cover,
                title: e.name.isEmpty ? '未命名艺术家' : e.name,
                // 单行歌手名：副标只留别名，不再塞「N 首歌曲」。
                subtitle: e.aliases,
                length: '',
                roundCover: true,
                onDelete: () => _removeFavorite(e.key),
                onTap: openArtist == null
                    ? null
                    : () {
                        final source =
                            MusicSearchSource.tryOfId(e.sourceId) ??
                            MusicSearchSource.netease;
                        // QQ 歌手只认 singerMid；_entry 落盘时把 mid 写进了 id。
                        // 这里认出非数字 id 后原样带回 mid，别再当数字歌手 id 用。
                        final isQqMid =
                            source == MusicSearchSource.qq &&
                            e.id.isNotEmpty &&
                            int.tryParse(e.id) == null;
                        openArtist(
                          MusicSearchRow(
                            kind: MusicSearchKind.artist,
                            source: source,
                            id: e.id,
                            mid: isQqMid ? e.id : '',
                            title: e.name,
                            subtitle: e.aliases,
                            cover: e.cover,
                          ),
                        );
                      },
              ),
            )
            .toList(growable: false);
      case MusicListKind.favoritePlaylists:
        final openList = widget.onOpenPlaylist;
        return _library
            .where((e) => e.kind == LibraryKind.playlist)
            .map(
              (e) => _ListRow(
                key: e.key,
                cover: e.cover,
                title: e.name.isEmpty ? '未命名歌单' : e.name,
                subtitle: <String>[
                  if (e.artist.isNotEmpty) e.artist,
                  if (e.trackCount > 0) '${e.trackCount} 首',
                  if ((MusicSearchSource.tryOfId(e.sourceId)?.label ?? '') !=
                      '')
                    MusicSearchSource.tryOfId(e.sourceId)!.label,
                ].join(' · '),
                length: '',
                onDelete: () => _removeFavorite(e.key),
                onTap: openList == null
                    ? null
                    : () => openList(_playlistOf(e, kind: 'playlist')),
              ),
            )
            .toList(growable: false);
      case MusicListKind.playlists:
        final open = widget.onOpenPlaylist;
        final openCustom = widget.onOpenCustomPlaylist;
        // 自建歌单在前：没登录也有它们；账号歌单登录后追加在后面。
        final rows = <_ListRow>[
          for (final pl in _custom)
            _ListRow(
              key: 'custom-${pl.id}',
              cover: pl.cover,
              title: pl.name.isEmpty ? '未命名歌单' : pl.name,
              subtitle: '自建 · ${pl.trackCount} 首',
              length: '',
              onTap: openCustom == null ? null : () => openCustom(pl.id),
            ),
          for (final pl in widget.request.lists)
            _ListRow(
              key: 'pl${pl.id}',
              cover: pl.cover,
              title: pl.name,
              // 平台 + 首数，跨平台合并后才分得清这张是谁家的。
              subtitle: <String>[
                pl.source.label,
                if (pl.trackCount > 0) '${pl.trackCount} 首',
              ].join(' · '),
              length: '',
              onTap: open == null ? null : () => open(pl),
            ),
        ];
        return rows;
      // 这三档在 build 里直接换成独立页面，不会走到列表构造。
      case MusicListKind.downloaded:
      case MusicListKind.localMusic:
      case MusicListKind.replay:
        return const <_ListRow>[];
    }
  }

  /// 取消收藏：从本地夹子里删掉这一条，然后重读（列表立刻少一行）。
  Future<void> _removeFavorite(String key) async {
    await LibraryStore.remove(key);
    await _loadLibrary();
  }

  /// 收藏条目 → 能点开的歌单对象（专辑页认 kind 'album'，QQ 专辑还要 mid）。
  MusicPlaylist _playlistOf(LibraryEntry e, {String kind = 'album'}) {
    final platform =
        MusicSearchSource.tryOfId(e.sourceId)?.platform ??
        MusicPlatform.netease;
    final numeric = int.tryParse(e.id);
    return MusicPlaylist(
      id: numeric ?? 0,
      mid: numeric == null ? e.id : '',
      name: e.name,
      cover: e.cover,
      trackCount: e.trackCount,
      source: platform,
      kind: kind,
      quality: e.quality,
    );
  }

  Future<void> _playLiked(List<MusicSong> list, MusicSong song) async {
    enqueueSongs(widget.state, list, song);
    await widget.onOpenBook(musicBook(song).id);
  }

  void _queueSong(BookAudio book, {required bool next}) {
    widget.state.adoptMany(<BookAudio>[book]);
    final item = QueueItem(book.id, 1);
    if (next) {
      widget.state.queue.insertNext(item);
      showToast('已设为下一首播放');
    } else {
      widget.state.queue.append(item);
      showToast('已添加到待播队列');
    }
  }

  void _toggleSongFavorite(BookAudio book) {
    // 播放页之外的收藏也要落快照；adoptMany 保证 favMetas 有书名/封面可取。
    widget.state.adoptMany(<BookAudio>[book]);
    widget.state.toggleFavOf(book.id);
    final fav = widget.state.isFaved(book.id);
    showToast(fav ? '已收藏 · ${book.title}' : '已取消收藏 · ${book.title}');
  }

  /// 收藏行外包一层左滑取消收藏。没有 onDelete 的行原样返回。
  Widget _withFavoriteDismissible(_ListRow row, bool dark, Widget child) {
    if (row.onDelete == null) return child;
    return Dismissible(
      key: ValueKey<String>('library-favorite-dismiss-${row.key}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: MeiloSkin.destructive(dark),
        child: const Icon(AppIcons.delete, size: 20, color: Colors.white),
      ),
      // 删除本身是异步重读收藏夹：先让 Dismissible 回弹，等 revision 通知
      // 把这一行从列表里拿掉，避免「已 dismiss 但还挂在树上」的断言。
      confirmDismiss: (_) async {
        row.onDelete!.call();
        return false;
      },
      child: child,
    );
  }

  /// 收藏行的长按菜单：置顶 / 取消收藏（Apple Music 收藏列表的同一组动作）。
  Future<void> _openFavoriteContextMenu(
    BuildContext anchor,
    _ListRow row,
    bool dark,
  ) async {
    if (!mounted) return;
    LibraryEntry? entry;
    for (final e in _library) {
      if (e.key == row.key) {
        entry = e;
        break;
      }
    }
    if (entry == null) return;
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    final anchorRect = box.localToGlobal(Offset.zero) & box.size;
    final pinned = await LibraryPinsStore.isPinned(entry.key);
    if (!mounted) return;
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: anchorRect,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: row.cover,
        title: row.title,
        subtitle: row.subtitle.isEmpty ? null : row.subtitle,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: pinned ? '取消置顶' : '置顶到音乐库',
          icon: pinned ? AppIcons.pinFilled : AppIcons.pin,
          onTap: () => unawaited(_toggleFavoritePin(entry!, pinned)),
        ),
        if (row.onTap != null)
          IosContextAction(
            label: '打开',
            icon: AppIcons.chevronRight,
            onTap: () => row.onTap!.call(),
          ),
        IosContextAction(
          label: '取消收藏',
          icon: AppIcons.delete,
          destructive: true,
          onTap: () => row.onDelete!.call(),
        ),
      ],
    );
  }

  Future<void> _toggleFavoritePin(LibraryEntry entry, bool pinned) async {
    final PinToggle result;
    try {
      result = await LibraryPinsStore.toggle(LibraryPin.ofEntry(entry));
    } catch (_) {
      if (mounted) showToast('置顶没存下来，再试一次');
      return;
    }
    if (!mounted) return;
    switch (result) {
      case PinToggle.pinned:
        HapticFeedback.selectionClick();
        showToast('已置顶到音乐库');
      case PinToggle.unpinned:
        HapticFeedback.selectionClick();
        showToast('已取消置顶');
      case PinToggle.limitReached:
        showToast('最多置顶 ${LibraryPinsStore.maxPins} 项');
      case PinToggle.invalid:
        break;
    }
  }

  /// Apple Music 专辑 2 列网格单元：1:1 封面 + 下方专辑名 / 艺人双行左对齐。
  Widget _albumGridCell(_ListRow row, bool dark, double cellWidth) {
    return Builder(
      builder: (cardContext) => AppleCardPressable(
        pressedScale: 0.96,
        borderRadius: MeiloSkin.radiusCard,
        onTap: row.onTap,
        onLongPress: () => _openAlbumContextMenu(cardContext, row, dark),
        child: Semantics(
          button: true,
          label: <String>[
            row.title,
            row.subtitle,
          ].where((s) => s.isNotEmpty).join('，'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AspectRatio(
                aspectRatio: 1,
                child: CoverArt(
                  url: row.cover,
                  size: cellWidth,
                  radius: MeiloSkin.radiusCard,
                  expand: true,
                  showBorder: true,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                row.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.style(
                  size: 14,
                  lineHeight: 18,
                  weight: FontWeight.w600,
                  color: MeiloSkin.text(dark),
                ),
              ),
              Text(
                row.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.style(
                  size: 12,
                  lineHeight: 16,
                  color: MeiloSkin.sub(dark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAlbumContextMenu(
    BuildContext anchor,
    _ListRow row,
    bool dark,
  ) async {
    if (!mounted) return;
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    final anchorRect = box.localToGlobal(Offset.zero) & box.size;
    LibraryEntry? entry;
    for (final e in _library) {
      if (e.key == row.key) {
        entry = e;
        break;
      }
    }
    final pinned = entry == null
        ? false
        : await LibraryPinsStore.isPinned(entry.key);
    if (!mounted) return;
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: anchorRect,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: row.cover,
        title: row.title,
        subtitle: row.subtitle.isEmpty ? null : row.subtitle,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '播放',
          icon: AppIcons.play,
          onTap: () {
            if (entry != null) unawaited(_playAlbumEntry(entry, next: false));
          },
        ),
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.queue,
          onTap: () {
            if (entry != null) unawaited(_playAlbumEntry(entry, next: true));
          },
        ),
        if (entry != null)
          IosContextAction(
            label: pinned ? '取消置顶' : '置顶到音乐库',
            icon: pinned ? AppIcons.pinFilled : AppIcons.pin,
            onTap: () => unawaited(_toggleFavoritePin(entry!, pinned)),
          ),
        IosContextAction(
          label: '打开专辑',
          icon: AppIcons.chevronRight,
          onTap: () => row.onTap?.call(),
        ),
        if (row.onDelete != null)
          IosContextAction(
            label: '取消收藏',
            icon: AppIcons.delete,
            destructive: true,
            onTap: () => row.onDelete!.call(),
          ),
      ],
    );
  }

  /// 收藏专辑的「播放 / 下一首播放」：拉一页曲目后整张入队。
  Future<void> _playAlbumEntry(LibraryEntry e, {required bool next}) async {
    try {
      final songs = await MusicFeed.songsOf(_playlistOf(e));
      if (!mounted) return;
      if (songs.isEmpty) {
        showToast('这张专辑暂时没有可播放的歌曲');
        return;
      }
      final books = <BookAudio>[for (final s in songs) musicBook(s)];
      widget.state.adoptMany(books);
      if (next) {
        widget.state.queue.insertNext(QueueItem(books.first.id, 1));
        showToast('已设为下一首播放');
        return;
      }
      widget.state.setMusicSeed(books);
      enqueueBooks(widget.state, books, books.first.id);
      await widget.onOpenBook(books.first.id);
    } catch (_) {
      if (mounted) showToast('这张专辑暂时打不开');
    }
  }

  bool _isCustomPlaylistRow(_ListRow row) => row.key.startsWith('custom-');

  /// 行的 Apple Music 长按菜单：预览卡 + 下一首 / 入队 / 收藏三颗动作。
  Future<void> _showRowContextMenu(
    BuildContext anchor,
    _ListRow row,
    BookAudio book,
  ) async {
    final RenderBox? box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final dark = iosIsDark(context);
    final faved = widget.state.isFaved(book.id);
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: rect,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: row.cover,
        title: row.title,
        subtitle: row.subtitle.isEmpty ? null : row.subtitle,
      ),
      actions: <IosContextAction>[
        IosContextAction(
          label: '下一首播放',
          icon: AppIcons.queue,
          onTap: () => _queueSong(book, next: true),
        ),
        IosContextAction(
          label: '添加到队列末尾',
          icon: AppIcons.listBulleted,
          onTap: () => _queueSong(book, next: false),
        ),
        IosContextAction(
          label: faved ? '取消收藏' : '收藏',
          icon: faved ? AppIcons.heartFilled : AppIcons.heartOutline,
          onTap: () => _toggleSongFavorite(book),
        ),
      ],
    );
  }

  /// 搜索无结果专用空态：告诉用户是「没搜到」而不是「库里没有」。
  Widget _filterEmpty(String query, bool dark, double tracking) {
    return Center(
      child: IosEmpty(
        key: const ValueKey<String>('library-filter-empty'),
        icon: AppIcons.search,
        title: '没有找到“$query”',
        message: '换个关键词试试',
        action: Pressable(
          key: const ValueKey<String>('library-filter-clear-btn'),
          onTap: _resetFilter,
          builder: (context, pressed) => AnimatedScale(
            scale: pressed ? 0.97 : 1.0,
            duration: Motion.fast,
            curve: Curves.easeOut,
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: MeiloSkin.musicBrandAccent(
                  context,
                  override: SkinScope.maybeOf(context)?.accent,
                ),
                borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
              ),
              alignment: Alignment.center,
              child: Text(
                '清空搜索',
                style: MeiloType.subheadline(tracking)
                    .copyWith(color: Colors.white, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 让「清空搜索」把焦点交回输入框，键盘状态和过滤状态一起复位。
  void _resetFilter() {
    _filter.clear();
    _filterFocus.requestFocus();
    setState(() {});
  }

  /// 搜索框的「取消」：清空并收键盘，不把焦点塞回去。
  void _cancelSearch() {
    _filter.clear();
    _filterFocus.unfocus();
    setState(() {});
  }

  Widget _swipeRow(_ListRow row, int index, List<_ListRow> rows) {
    final dark = iosIsDark(context);
    final book = row.songBook;
    final active =
        book != null &&
        isActiveMusicTrack(widget.state, bookId: book.id) &&
        (widget.request.kind == MusicListKind.recent ||
            widget.request.kind == MusicListKind.liked ||
            widget.request.kind == MusicListKind.favorites);
    final activeColor = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    Widget artwork;
    if (_isCustomPlaylistRow(row)) {
      final pl = _custom.firstWhere(
        (p) => row.key == 'custom-${p.id}',
        orElse: () => const CustomPlaylist(
          id: '',
          name: '',
          songs: <MusicSong>[],
          createdAtMs: 0,
          updatedAtMs: 0,
        ),
      );
      artwork = PlaylistMosaicCover(
        covers: pl.mosaicCovers,
        size: _songCover,
        radius: _songRadius,
      );
    } else if (row.roundCover) {
      // 歌手头像必须是**正圆**：以前 54dp 封面配 radius:24 是个圆角矩形。
      artwork = ClipOval(
        child: CoverArt(url: row.cover, size: _artistCover, radius: 23),
      );
    } else {
      artwork = CoverArt(url: row.cover, size: _songCover, radius: _songRadius);
    }
    final coverRadius = row.roundCover ? 23.0 : _songRadius;
    final cover = PlayingCoverOverlay(
      isActive: active,
      playing: widget.state.playing,
      borderRadius: coverRadius,
      child: artwork,
    );
    if (row.swipeKind == null || book == null) {
      final rowWidget = Builder(
        builder: (rowContext) => IosListRow(
          leading: cover,
          title: row.title,
          titleMaxLines: 1,
          titleColor: active ? activeColor : null,
          subtitle: row.subtitle.isEmpty ? null : row.subtitle,
          onTap: row.onTap,
          onLongPress: row.onDelete == null
              ? null
              : () => _openFavoriteContextMenu(rowContext, row, dark),
          trailing: row.length.isNotEmpty && row.onDelete == null
              ? Text(
                  row.length,
                  style: MeiloType.withTabular(
                    MeiloType.footnote(iosTracking(context))
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                )
              : row.onTap == null
              ? null
              // Apple Music 的「我的歌单 / 我的收藏」行尾是一颗细披露箭头。
              : Icon(
                  AppIcons.chevronRight,
                  size: 18,
                  color: MeiloSkin.faint(dark),
                ),
        ),
      );
      return _withFavoriteDismissible(row, dark, rowWidget);
    }

    return Builder(
      builder: (rowContext) => AppleSwipeTrackRow(
        key: ValueKey<String>('library-swipe-${row.songBook?.id ?? row.key}'),
        onPlayNext: () => _queueSong(book, next: true),
        onPlayLast: () => _queueSong(book, next: false),
        isFavorite: widget.state.isFaved(book.id),
        onToggleFavorite: () => _toggleSongFavorite(book),
        onLongPress: () => _showRowContextMenu(rowContext, row, book),
        child: IosListRow(
          leading: cover,
          title: row.title,
          titleMaxLines: 1,
          titleColor: active ? activeColor : null,
          subtitle: row.subtitle.isEmpty ? null : row.subtitle,
          onTap: row.onTap,
          trailing: IconButton(
            key: ValueKey<String>('library-more-${book.id}'),
            tooltip: '更多',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 44),
            onPressed: () => _showRowContextMenu(rowContext, row, book),
            icon: Icon(AppIcons.more, size: 18, color: MeiloSkin.faint(dark)),
          ),
        ),
      ),
    );
  }

  /// 新建一张空歌单，写盘后由 revision 通知自动出现在列表里。
  Future<void> _createPlaylist() async {
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => const _CreatePlaylistDialog(),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final pl = await CustomPlaylistStore.create(name);
    if (mounted) showToast('已新建「${pl.name}」');
  }

  (String, String) get _empty => switch (widget.request.kind) {
    MusicListKind.recent => ('还没有听过的歌', '去发现页挑一张歌单，点开就听'),
    MusicListKind.liked => ('还没有红心的歌', '在网易云里点红心，这里就会同步'),
    MusicListKind.playlists => ('还没有歌单', '点右上角「新建歌单」建一张，无需登录'),
    MusicListKind.favorites => ('还没有收藏的歌', '播放页点 ❤️ 就会出现在这里'),
    MusicListKind.favoriteBooks => ('还没有收藏的书', '有声书的播放页点 ⭐ 就会出现在这里'),
    MusicListKind.favoriteAlbums => ('还没有收藏的专辑', '专辑页点「收藏到音乐库」就会出现在这里'),
    MusicListKind.favoriteArtists => ('还没有收藏的歌手', '艺术家页点「收藏歌手」就会出现在这里'),
    MusicListKind.favoritePlaylists => ('还没有收藏的歌单', '歌单页点「收藏歌单」就会出现在这里'),
    MusicListKind.downloaded => ('还没有已下载的音频', '在歌单、专辑或播放页下载后即可离线收听'),
    MusicListKind.localMusic => ('未扫描到本地歌曲', '点右上角扫描本机音乐'),
    MusicListKind.replay => ('还没有听歌统计', '听几首歌，这里就会生成你的音乐回忆'),
  };

  /// 列表底部的 Apple Music 式计数脚注。
  String _countFooter(int n) => switch (widget.request.kind) {
    MusicListKind.favoriteAlbums => '共 $n 张专辑',
    MusicListKind.favoriteArtists => '共 $n 位艺人',
    MusicListKind.playlists || MusicListKind.favoritePlaylists => '共 $n 个歌单',
    MusicListKind.favoriteBooks => '共 $n 本',
    _ => '共 $n 首歌曲',
  };

  /// 排序态下每一行该不该出现 A / B / C 字母分段头；不需要时返回空表。
  List<String?> _letterHeaders(List<_ListRow> rows) {
    if (!_isSongListKind || _sort == LibrarySortMode.defaultOrder) {
      return const <String?>[];
    }
    final out = <String?>[];
    // 首字母缓存：同一标题/艺人只转换一次。
    final initialCache = <String, String>{};
    String? last;
    for (final r in rows) {
      final key = _sort == LibrarySortMode.artistAsc && r.subtitle.isNotEmpty
          ? r.subtitle
          : r.title;
      final letter = initialCache.putIfAbsent(key, () => pinyinInitialLetter(key));
      out.add(letter == last ? null : letter);
      last = letter;
    }
    return out;
  }

  Widget _letterHeader(String letter, bool dark, double tracking) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        IosKit.rowInset,
        14,
        IosKit.rowInset,
        2,
      ),
      child: Text(
        letter,
        style: MeiloType.footnote(tracking).copyWith(
          fontWeight: FontWeight.w700,
          color: MeiloSkin.musicBrandAccent(context),
        ),
      ),
    );
  }

  List<_ListRow> _playAllRows(List<_ListRow> rows) => rows
      .where((row) => row.songBook != null && row.swipeKind != null)
      .toList(growable: false);

  Future<void> _openQueueHead(List<_ListRow> rows) async {
    if (rows.isEmpty) return;
    final head = rows.first;
    final id = head.songBook?.id ?? head.key;
    final openHistory = widget.onOpenHistory;
    if (widget.request.kind == MusicListKind.recent && openHistory != null) {
      await openHistory(id, 1);
    } else {
      await widget.onOpenBook(id);
    }
  }

  /// 「播放全部 / 随机播放」：按当前过滤 + 排序后的可见歌曲入队，
  /// 再打开队首。随机播放既打乱列表，也把队列设为 shuffle 模式，
  /// 这样接下来一路「下一首」都沿打乱后的顺序走。
  Future<void> _playAll(List<_ListRow> rows, {required bool shuffle}) async {
    final songs = _playAllRows(rows);
    if (songs.isEmpty) {
      if (rows.isNotEmpty) rows.first.onTap?.call();
      return;
    }
    final ordered = shuffle ? (List<_ListRow>.of(songs)..shuffle()) : songs;
    final books = <BookAudio>[for (final row in ordered) row.songBook!];
    widget.state.setMusicSeed(books);
    enqueueBooks(widget.state, books, books.first.id);
    if (shuffle) {
      widget.state.queue.setList(
        <QueueItem>[for (final b in books) QueueItem(b.id, 1)],
        startAt: 0,
        shuffle: true,
      );
    }
    await _openQueueHead(shuffle ? ordered : songs);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.request.kind == MusicListKind.replay) {
      return ReplayPage(
        key: const ValueKey<String>('replay-page'),
        state: widget.state,
        onClose: widget.onClose,
        onOpenBook: widget.onOpenBook,
        onOpenArtist: widget.onOpenArtist,
      );
    }
    if (widget.request.kind == MusicListKind.localMusic) {
      return LocalMusicPage(
        key: const ValueKey<String>('local-music-page'),
        store: widget.localMusicStore ?? LocalMusicStore(),
        state: widget.state,
        onClose: widget.onClose,
        onPlayTracks: widget.onPlayLocalTracks,
        onImport: widget.onImportLocalFiles,
      );
    }
    if (widget.request.kind == MusicListKind.downloaded) {
      return DownloadedLibraryPage(
        key: const ValueKey<String>('downloaded-library-page'),
        store: widget.downloadedLibraryStore ?? DownloadedLibraryStore(),
        state: widget.state,
        onClose: widget.onClose,
        onPlayTracks: widget.onPlayDownloadedTracks,
        onOpenHistory: widget.onOpenHistory,
        onOpenBook: (id) => widget.onOpenBook(id),
      );
    }
    final dark = iosIsDark(context);
    final title = widget.request.titleOverride ?? widget.request.kind.title;

    return DecoratedBox(
      // 与首页 / 发现 / 设置同一块纸面（问题 #19）：二级页不再只有平色，
      // 渐变 / 封面取色主题下也不会出现色差。
      decoration: MeiloSkin.pageDecoration(dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // 顶栏吃状态栏，滚动内容延伸到状态栏下方做自然模糊（Apple Music iOS）。
        body: ListenableBuilder(
          // 只听结构性变更：以前绑在原始 state 上，播放时每 200ms 就重跑
          // 一遍整张列表的拼音排序（Issue #2）。
          listenable: widget.state.structuralChanges,
          builder: (context, _) {
            final allRows = _rows();
            // 计数与空态只看「原始列表」：搜索过滤后右上角仍报总数，
            // 旧测试里的 '2 个' / '1 首' / 空态不画计数全部保持原样。
            final rows = _visibleRows(allRows);
            final hasOriginal = allRows.isNotEmpty;
            final accent = MeiloSkin.musicBrandAccent(
              context,
              override: SkinScope.maybeOf(context)?.accent,
            );
            final showIndex =
                hasOriginal &&
                _sort != LibrarySortMode.defaultOrder &&
                rows.isNotEmpty;
            final topInset = MediaQuery.paddingOf(context).top;
            final headers = _letterHeaders(rows);
            final bottomPad =
                calculateBottomInset(
                  context,
                  hasActiveTrack: widget.state.hasActiveTrack,
                  measured: widget.state.bottomClusterHeight,
                ) +
                24;

            Widget? sortButton;
            if (hasOriginal) {
              sortButton = PopupMenuButton<LibrarySortMode>(
                key: const ValueKey<String>('library-sort-btn'),
                requestFocus: false,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                  minWidth: MeiloSkin.iconButton,
                  minHeight: MeiloSkin.iconButton,
                ),
                color: MeiloSkin.elevated(dark),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
                ),
                onSelected: (mode) {
                  if (mode == _sort) return;
                  setState(() => _sort = mode);
                  _filterFocus.unfocus();
                },
                itemBuilder: (ctx) => [
                  for (final mode in LibrarySortMode.values)
                    // 收藏的歌手没有副标题，「按歌手 A–Z」等于按标题排，
                    // 是颗无意义的重复项，直接不出。
                    if (!(_isFavoriteArtists &&
                        mode == LibrarySortMode.artistAsc))
                      PopupMenuItem<LibrarySortMode>(
                        value: mode,
                        height: 44,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                mode.label,
                                style: MeiloType.body(iosTracking(ctx))
                                    .copyWith(color: MeiloSkin.text(dark)),
                              ),
                            ),
                            if (mode == _sort)
                              Builder(
                                builder: (menuContext) => Icon(
                                  AppIcons.check,
                                  size: 18,
                                  color: MeiloSkin.musicBrandAccent(
                                    menuContext,
                                    override: SkinScope.maybeOf(menuContext)
                                        ?.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                ],
                icon: Icon(AppIcons.swapVert, size: 20, color: accent),
              );
            }

            Widget? trailing;
            if (_isPlaylists) {
              trailing = Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ?sortButton,
                  IconButton(
                    onPressed: _createPlaylist,
                    tooltip: '新建歌单',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: MeiloSkin.iconButton,
                      minHeight: MeiloSkin.iconButton,
                    ),
                    icon: Icon(AppIcons.playlistAdd, size: 20, color: accent),
                  ),
                ],
              );
            } else if (hasOriginal) {
              trailing = Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  // 计数移到列表底部的浅灰脚注（Apple Music 不在导航栏报数）。
                  if (_isFavoriteAlbums)
                    IconButton(
                      key: const ValueKey<String>('albums-layout-toggle'),
                      onPressed: () {
                        _filterFocus.unfocus();
                        _toggleAlbumsLayout();
                      },
                      tooltip: _albumsGrid ? '列表视图' : '网格视图',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: MeiloSkin.iconButton,
                        minHeight: MeiloSkin.iconButton,
                      ),
                      icon: Icon(
                        _albumsGrid ? AppIcons.listArticle : AppIcons.dock,
                        key: const ValueKey<String>('albums-grid-toggle-icon'),
                        size: 20,
                        color: accent,
                      ),
                    ),
                  sortButton!,
                ],
              );
            }

            return Stack(
              children: [
                RepaintBoundary(
                  child: CustomScrollView(
                  controller: _scroll,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(500),
                  // Apple Music 二级页的橡皮筋惯性；短列表也能下拉回弹。
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _ListTopBar(
                        progress: _progress,
                        title: title,
                        dark: dark,
                        onClose: widget.onClose,
                        statusBarInset: topInset,
                        includeStatusBar: true,
                        trailing: trailing,
                      ),
                    ),
                    SliverToBoxAdapter(
                      // 与本地 / 已下载 / 音乐回忆同一套折叠大标题。
                      child: IosFadingLargeTitle(
                        title,
                        key: const ValueKey<String>(
                          'music-list-large-title-wrap',
                        ),
                        titleKey: const ValueKey<String>(
                          'music-list-large-title',
                        ),
                        collapse: _progress,
                      ),
                    ),
                    // 搜索框：只在原始列表非空时出现，占位文案带大标题。
                    if (hasOriginal)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          IosKit.rowInset,
                          0,
                          IosKit.rowInset,
                          10,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: IosCompactSearchField(
                            controller: _filter,
                            focusNode: _filterFocus,
                            dark: dark,
                            placeholder: '在「$title」中搜索',
                            onChanged: (_) => setState(() {}),
                            onCancel: _cancelSearch,
                            textFieldKey: const ValueKey<String>(
                              'library-filter-input',
                            ),
                          ),
                        ),
                      ),
                    if (_isSongListKind && rows.isNotEmpty)
                      SliverToBoxAdapter(
                        child: _LibraryPlayShuffleBar(
                          onPlay: () => _playAll(rows, shuffle: false),
                          onShuffle: () => _playAll(rows, shuffle: true),
                        ),
                      ),
                    if (_isPlaylists)
                      SliverToBoxAdapter(
                        // 与下方歌单行平铺对齐：不再套 26dp 大圆角分组卡。
                        child: IosListRow(
                          key: const ValueKey<String>('create-playlist-row'),
                          leading: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: MeiloSkin.fill(dark),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(
                              AppIcons.playlistAdd,
                              size: 22,
                              color: accent,
                            ),
                          ),
                          title: '新建歌单',
                          subtitle: '在本机建一张，无需登录',
                          onTap: _createPlaylist,
                        ),
                      ),
                    if (allRows.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: IosEmpty(
                          icon: _isPlaylists
                              ? AppIcons.playlistPlay
                              : AppIcons.musicNote,
                          title: _empty.$1,
                          message: _empty.$2,
                        ),
                      )
                    else if (rows.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _filterEmpty(
                          _filter.text.trim(),
                          dark,
                          iosTracking(context),
                        ),
                      )
                    else if (_isFavoriteAlbums && _albumsGrid)
                      SliverFadeTransition(
                        opacity: _layoutFade,
                        sliver: SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            IosKit.rowInset,
                            0,
                            // 排序态右侧让出索引条的 22dp，否则第二列会被字母压住。
                            // 底部避让统一交由下方计数脚注承担，避免双重 bottomPad 断层。
                            IosKit.rowInset + (showIndex ? 22 : 0),
                            0,
                          ),
                          sliver: SliverLayoutBuilder(
                            builder: (context, constraints) {
                              // 格子高度随系统字号走：封面 1:1 + 两行文字。
                              // 固定 0.78 在大字号下会把第二行裁掉。
                              final scaler = MediaQuery.textScalerOf(context);
                              final cellWidth =
                                  ((constraints.crossAxisExtent - 12) / 2)
                                      .clamp(1.0, double.infinity);
                              final cellHeight =
                                  cellWidth +
                                  6 +
                                  scaler.scale(18) +
                                  scaler.scale(16);
                              return SliverGrid(
                                key: const ValueKey<String>('albums-grid-view'),
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      crossAxisSpacing: 12,
                                      mainAxisSpacing: 18,
                                      childAspectRatio: cellWidth / cellHeight,
                                    ),
                                delegate: SliverChildBuilderDelegate((
                                  context,
                                  i,
                                ) {
                                  final row = rows[i];
                                  return _albumGridCell(row, dark, cellWidth);
                                }, childCount: rows.length),
                              );
                            },
                          ),
                        ),
                      )
                    else
                      SliverFadeTransition(
                        opacity: _layoutFade,
                        sliver: SliverPadding(
                          // 左侧 0：IosListRow 自己已经按 IosKit.rowInset 内缩，
                          // 再包一层就是 32dp 双缩进 —— 大标题与搜索框对不齐。
                          // 右侧只在索引条出现时让出 22dp，别让字母压住行尾。
                          // 底部避让统一交由下方计数脚注承担，避免双重 bottomPad 断层。
                          padding: EdgeInsets.fromLTRB(
                            0,
                            0,
                            showIndex ? 22 : 0,
                            0,
                          ),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate((context, i) {
                              final row = rows[i];
                              final header = i < headers.length
                                  ? headers[i]
                                  : null;
                              return Column(
                                children: [
                                  if (header != null)
                                    _letterHeader(
                                      header,
                                      dark,
                                      iosTracking(context),
                                    ),
                                  _swipeRow(row, i, rows),
                                  if (i != rows.length - 1)
                                    Padding(
                                      // 发丝线从行首文字左缘起画（封面右缘），
                                      // 右端与行内 trailing 对齐，不再切进封面。
                                      padding: const EdgeInsets.only(
                                        left:
                                            IosKit.rowInset +
                                            _rowCover +
                                            IosKit.iconGap,
                                        right: IosKit.rowInset,
                                      ),
                                      child: SizedBox(
                                        height: IosKit.hairline,
                                        child: ColoredBox(
                                          color: MeiloSkin.hairline(dark),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            }, childCount: rows.length),
                          ),
                        ),
                      ),
                    // Apple Music 的计数在列表底部：一行居中浅灰脚注。
                    // 底部安全留白只由此处 SliverPadding 承担一次，避免与上方列表重复叠加。
                    if (rows.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          IosKit.rowInset,
                          16,
                          IosKit.rowInset,
                          bottomPad,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Center(
                            child: Text(
                              // 报原始总数：搜索过滤时仍告诉用户库里有多少。
                              _countFooter(allRows.length),
                              key: const ValueKey<String>(
                                'library-count-footer',
                              ),
                              style: MeiloType.footnote(iosTracking(context))
                                  .copyWith(color: MeiloSkin.faint(dark)),
                            ),
                          ),
                        ),
                      ),
                  ],
                  ),
                ),
                // A–Z 索引条：仅排序态显示，右侧贴边，纵向拖擦平滑滚到首字母。
                // SafeArea 不吞上下安全区（top/bottom: false），改为显式内距：
                // 顶部让开搜索框/大标题，底部让开常驻的 Dock + 迷你播放条，
                // 否则索引条最后几个字母永远压在玻璃下面点不到。
                if (showIndex)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    child: SafeArea(
                      top: false,
                      bottom: false,
                      child: Padding(
                        padding: EdgeInsets.only(top: 150, bottom: bottomPad),
                        child: AlphabetIndexBar(
                          key: const ValueKey<String>('library-alphabet-bar'),
                          availableLetters: _availableLetters,
                          dark: dark,
                          accent: accent,
                          onSelectLetter: (letter) =>
                              _scrollToLetter(letter, rows),
                        ),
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
}

/// 音乐库二级页专用的「播放 / 随机播放」双按钮。
///
/// 与本地 / 已下载两页共用 [IosPlayShuffleButtons]：44dp 高、12dp 圆角、
/// 浅底 + 品牌红图标与文字，不再画一圈生硬外框。
class _LibraryPlayShuffleBar extends StatelessWidget {
  const _LibraryPlayShuffleBar({required this.onPlay, required this.onShuffle});

  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  static const double height = 44;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey<String>('library-play-shuffle-bar'),
      padding: const EdgeInsets.fromLTRB(
        MeiloSkin.pagePad,
        10,
        MeiloSkin.pagePad,
        10,
      ),
      child: IosPlayShuffleButtons(
        playKey: const ValueKey<String>('library-play-all-btn'),
        shuffleKey: const ValueKey<String>('library-shuffle-all-btn'),
        onPlay: onPlay,
        onShuffle: onShuffle,
      ),
    );
  }
}

/// 新建歌单对话框：controller 的生命周期必须活到退场动画结束，
/// 所以放进一个 StatefulWidget 里，由它自己 dispose。早先在 showDialog 的
/// builder 里建 controller 再靠外部 finally dispose，弹窗退场那一帧还在读
/// 已释放的 controller，测试里会抛 "A TextEditingController was used after
/// being disposed"。
class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog();

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final accent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    void submit() => Navigator.of(context).pop(_controller.text.trim());
    return CupertinoAlertDialog(
      title: Text('新建歌单'),
      content: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: CupertinoTextField(
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          maxLines: 1,
          placeholder: '歌单名称',
          cursorColor: accent,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        ),
      ),
      actions: <Widget>[
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: MeiloSkin.sub(dark))),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: submit,
          child: Text('创建', style: TextStyle(color: accent)),
        ),
      ],
    );
  }
}

/// 一行要画的东西：本地两档从 history / db 来，账号两档从 [MusicSong] /
/// [MusicPlaylist] 来，落到界面之前先归一成这个形状。
class _ListRow {
  const _ListRow({
    required this.key,
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.length,
    required this.onTap,
    this.swipeKind,
    this.songBook,
    this.onDelete,
    this.roundCover = false,
  });

  final String key;
  final String cover;
  final String title;
  final String subtitle;
  final String length;
  final VoidCallback? onTap;

  /// 仅「最近播放 / 我喜欢 / 我的收藏」中的单曲行带这个，用来决定是否接入
  /// Apple 滑动手势；书 / 歌单 / 艺术家行不接。
  final MusicListKind? swipeKind;

  /// 滑动入队 / 切换收藏需要的单曲书本体。
  final BookAudio? songBook;

  /// 收藏夹里的行才带这个：行尾一枚删除按钮，点掉就从本地夹子里删。
  final VoidCallback? onDelete;

  /// 歌手行用正圆头像（Apple Music 艺人列表）。
  final bool roundCover;
}

/// 歌曲行封面 48dp / 圆角 6dp（Apple Music 紧凑行）。
const double _songCover = 48;
const double _songRadius = 6;

/// 歌手行头像：46dp 正圆（[ClipOval]）。
const double _artistCover = 46;

/// 行封面（与 [_songCover] 同尺，发丝线内距也用它）。
const double _rowCover = _songCover;

/// 折叠进度过半才把标题交给顶栏中间（[IosTopBar] 内部的阈值同口径）。
const double _titleFrom = 0.35;

class _ListTopBar extends SliverPersistentHeaderDelegate {
  const _ListTopBar({
    required this.progress,
    required this.title,
    required this.dark,
    required this.onClose,
    this.trailing,
    this.includeStatusBar = true,
    this.statusBarInset = 0,
  });

  final ValueListenable<double> progress;
  final String title;
  final bool dark;
  final VoidCallback onClose;
  final Widget? trailing;

  /// 顶栏把状态栏那一段也算进来：滚动内容从状态栏下方穿过并自然模糊。
  final bool includeStatusBar;
  final double statusBarInset;

  @override
  double get minExtent =>
      IosKit.toolbarContent + (includeStatusBar ? statusBarInset : 0.0);

  @override
  double get maxExtent => minExtent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    // 返回按钮不随折叠进度变化：在 ValueListenableBuilder 外构建一次，
    // 滚动折叠每帧只更新 progress，不再重建液态玻璃返回按钮。
    final leading = IosBackButton(label: '资料库', onPressed: onClose);
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      builder: (context, value, child) => IosTopBar(
        progress: value,
        title: value > _titleFrom ? title : null,
        leading: child as Widget,
        actions: [?trailing],
        dark: dark,
        includeStatusBar: includeStatusBar,
        softEdgeExtend: 0.0,
      ),
      child: leading,
    );
  }

  @override
  bool shouldRebuild(covariant _ListTopBar old) =>
      old.progress != progress ||
      old.dark != dark ||
      old.title != title ||
      old.trailing != trailing ||
      old.includeStatusBar != includeStatusBar ||
      old.statusBarInset != statusBarInset;
}
