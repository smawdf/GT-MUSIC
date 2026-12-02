import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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

class _MusicListPageState extends State<MusicListPage> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  final FocusNode _filterFocus = FocusNode();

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
    super.dispose();
  }

  bool get _isPlaylists => widget.request.kind == MusicListKind.playlists;

  /// 一首歌 = 来源是任一音乐平台的单集（网易云 / QQ / 酷狗 / 酷我音乐 /
  /// 咪咕），不再只认网易云；听书的书 id 不带这些前缀。
  static bool _isSong(String id) =>
      MusicPlatform.tryOf(RemoteBook.sourceOfLocalId(id) ?? '') != null;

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
    for (final h in s.history) {
      if (h.id == b.id) {
        resumeEp = h.ep;
        break;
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
        if (b.id == s.bookId && resumeEp == s.epIndex) {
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
  List<_ListRow> _visibleRows(List<_ListRow> source) {
    final q = _filter.text.trim();
    Iterable<_ListRow> rows = source;
    if (q.isNotEmpty) {
      rows = rows.where(
        (r) =>
            matchesQuery(r.title, q) || matchesQuery(r.subtitle, q),
      );
    }
    if (_sort == LibrarySortMode.defaultOrder) {
      final out = rows.toList(growable: false);
      _syncAvailableLetters(out);
      return out;
    }
    final out = rows.toList();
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
      final headA = pinyinInitialLetter(keyA);
      final headB = pinyinInitialLetter(keyB);
      // '#' 排在 Z 之后。
      final rankA = headA == '#' ? 27 : headA.codeUnitAt(0) - 65;
      final rankB = headB == '#' ? 27 : headB.codeUnitAt(0) - 65;
      final byHead = rankA.compareTo(rankB);
      if (byHead != 0) return byHead;
      final byPinyin = _fullPinyin(keyA).compareTo(_fullPinyin(keyB));
      if (byPinyin != 0) return byPinyin;
      return keyA.compareTo(keyB);
    });
    _syncAvailableLetters(out);
    return out;
  }

  void _syncAvailableLetters(List<_ListRow> rows) {
    final letters = <String>{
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
    // 每行高 68dp（带副标），再留 62dp 顶栏；直接用 animateTo 更顺。
    const rowHeight = 68.0;
    final offset = (index * rowHeight).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.animateTo(
      offset,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  List<_ListRow> _rows() {
    final s = widget.state;
    switch (widget.request.kind) {
      case MusicListKind.recent:
        // 最近播放 = 全部播放记录：不再按网易云过滤，B 站 / 有声书 / 各平台
        // 歌曲只要播放过就进，和首页「继续聆听」同源。
        return s.history
            .map(
              (h) => _ListRow(
                key: h.id,
                cover: h.cover,
                title: h.title.isEmpty ? '未命名' : h.title,
                subtitle: h.artist,
                length: _songLength(h.id),
                swipeKind: _isSong(h.id) ? MusicListKind.recent : null,
                songBook: widget.state.book(h.id),
                onTap: widget.onOpenHistory != null
                    ? () => widget.onOpenHistory!(h.id, h.ep)
                    : () => widget.onOpenBook(h.id),
              ),
            )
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
        int lastHeard(String id) {
          for (final h in s.history) {
            if (h.id == id) return h.atMillis;
          }
          return -1;
        }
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
                subtitle: [
                  if (e.artist.isNotEmpty) e.artist,
                  if (e.date.isNotEmpty) e.date,
                  if (e.trackCount > 0) '${e.trackCount} 首',
                ].join(' · '),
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
                subtitle: [
                  if (e.aliases.isNotEmpty) e.aliases,
                  if (e.trackCount > 0) '${e.trackCount} 首歌曲',
                ].join(' · '),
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
                        final isQqMid = source == MusicSearchSource.qq &&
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

  /// Apple Music 专辑 2 列网格单元：1:1 封面 + 下方专辑名 / 艺人双行左对齐。
  Widget _albumGridCell(_ListRow row, bool dark) {
    return AppleCardPressable(
      pressedScale: 0.96,
      borderRadius: MeiloSkin.radiusCard,
      onTap: row.onTap,
      onLongPress: () => _openAlbumContextMenu(context, row, dark),
      child: Semantics(
        button: true,
        label: <String>[row.title, row.subtitle]
            .where((s) => s.isNotEmpty)
            .join('，'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 1,
              child: CoverArt(
                url: row.cover,
                size: 160,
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
    );
  }

  Future<void> _openAlbumContextMenu(
    BuildContext anchor,
    _ListRow row,
    bool dark,
  ) async {
    if (!mounted) return;
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    await showIosContextMenu(
      context: context,
      dark: dark,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      preview: IosContextPreviewCard(
        dark: dark,
        coverUrl: row.cover,
        title: row.title,
        subtitle: row.subtitle.isEmpty ? null : row.subtitle,
      ),
      actions: <IosContextAction>[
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

  bool _isCustomPlaylistRow(_ListRow row) =>
      row.key.startsWith('custom-');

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
          onTap: () {
            _filter.clear();
            _filterFocus.requestFocus();
            setState(() {});
          },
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
                style: MeiloType.subheadline(tracking).copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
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

  Widget _swipeRow(_ListRow row, int index, List<_ListRow> rows) {
    final book = row.songBook;
    final active = book != null &&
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
        size: _rowCover,
        radius: MeiloSkin.radiusRowCover,
      );
    } else {
      artwork = CoverArt(
        url: row.cover,
        size: _rowCover,
        radius: row.roundCover ? 24 : MeiloSkin.radiusRowCover,
      );
    }
    final cover = PlayingCoverOverlay(
      isActive: active,
      playing: widget.state.playing,
      borderRadius: row.roundCover ? 24 : MeiloSkin.radiusRowCover,
      child: artwork,
    );
    if (row.swipeKind == null || book == null) {
      return IosListRow(
        leading: cover,
        title: row.title,
        titleMaxLines: 1,
        titleColor: active ? activeColor : null,
        subtitle: row.subtitle.isEmpty ? null : row.subtitle,
        onTap: row.onTap,
        trailing: row.onDelete != null
            ? IconButton(
                onPressed: row.onDelete,
                tooltip: '取消收藏',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                icon: const Icon(AppIcons.delete, size: 18),
                color: MeiloSkin.faint(iosIsDark(context)),
              )
            : row.length.isEmpty
            ? null
            : Text(
                row.length,
                style: MeiloType.withTabular(
                  MeiloType.footnote(iosTracking(context))
                      .copyWith(color: MeiloSkin.sub(iosIsDark(context))),
                ),
              ),
      );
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
          trailing: row.onDelete != null
              ? IconButton(
                  onPressed: row.onDelete,
                  tooltip: '取消收藏',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  icon: const Icon(AppIcons.delete, size: 18),
                  color: MeiloSkin.faint(iosIsDark(context)),
                )
              : row.length.isEmpty
              ? null
              : Text(
                  row.length,
                  style: MeiloType.withTabular(
                    MeiloType.footnote(iosTracking(context))
                        .copyWith(color: MeiloSkin.sub(iosIsDark(context))),
                  ),
                ),
        ),
      ),
    );
  }

  /// 新建一张空歌单，写盘后由 revision 通知自动出现在列表里。
  Future<void> _createPlaylist() async {
    final name = await showDialog<String>(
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
    final books = <BookAudio>[
      for (final row in ordered) row.songBook!,
    ];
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

    return Scaffold(
      backgroundColor: MeiloSkin.page(dark),
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.state,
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
            final showIndex = hasOriginal &&
                _sort != LibrarySortMode.defaultOrder &&
                rows.isNotEmpty;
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
                icon: Icon(
                  AppIcons.swapVert,
                  size: 20,
                  color: MeiloSkin.text(dark),
                ),
              );
            }

            Widget? trailing;
            if (_isPlaylists) {
              trailing = Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (hasOriginal)
                    Text(
                      widget.request.kind.countLabel(allRows.length),
                      style: MeiloType.caption1(MeiloType.defaultTracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  const SizedBox(width: 8),
                  ?sortButton,
                  IconButton(
                    onPressed: _createPlaylist,
                    tooltip: '新建歌单',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: MeiloSkin.iconButton,
                      minHeight: MeiloSkin.iconButton,
                    ),
                    icon: Icon(AppIcons.playlistAdd, size: 20),
                    color: MeiloSkin.text(dark),
                  ),
                ],
              );
            } else if (hasOriginal) {
              trailing = Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    widget.request.kind.countLabel(allRows.length),
                    style: MeiloType.caption1(MeiloType.defaultTracking)
                        .copyWith(color: MeiloSkin.sub(dark)),
                  ),
                  const SizedBox(width: 4),
                  if (_isFavoriteAlbums)
                    IconButton(
                      key: const ValueKey<String>('albums-layout-toggle'),
                      onPressed: () {
                        _filterFocus.unfocus();
                        setState(() => _albumsGrid = !_albumsGrid);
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
                      ),
                      color: MeiloSkin.text(dark),
                    ),
                  sortButton!,
                ],
              );
            }

            return Stack(
              children: [
                CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _ListTopBar(
                        progress: _progress,
                        title: title,
                        dark: dark,
                        onClose: widget.onClose,
                        trailing: trailing,
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: ValueListenableBuilder<double>(
                        valueListenable: _progress,
                        builder: (context, p, _) => Opacity(
                          opacity: (1.0 - p * 1.45).clamp(0.0, 1.0),
                          child: IgnorePointer(
                            ignoring: p > 0.45,
                            child: IosLargeTitle(
                              title,
                              key: const ValueKey<String>(
                                'music-list-large-title',
                              ),
                            ),
                          ),
                        ),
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
                          child: TextField(
                            key: const ValueKey<String>('library-filter-input'),
                            controller: _filter,
                            focusNode: _filterFocus,
                            style: MeiloType.body(iosTracking(context))
                                .copyWith(color: MeiloSkin.text(dark)),
                            decoration: InputDecoration(
                              hintText: '在「$title」中搜索',
                              hintStyle: MeiloType.body(iosTracking(context))
                                  .copyWith(color: MeiloSkin.faint(dark)),
                              prefixIcon: Icon(
                                AppIcons.search,
                                size: 18,
                                color: MeiloSkin.faint(dark),
                              ),
                              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                                valueListenable: _filter,
                                builder: (context, value, _) {
                                  if (value.text.isEmpty) {
                                    return const SizedBox.shrink();
                                  }
                                  return IconButton(
                                    icon: Icon(
                                      AppIcons.close,
                                      size: 18,
                                      color: MeiloSkin.faint(dark),
                                    ),
                                    tooltip: '清空',
                                    onPressed: _resetFilter,
                                  );
                                },
                              ),
                              filled: true,
                              fillColor: MeiloSkin.segmentTrack(dark),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(22),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            onChanged: (_) => setState(() {}),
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
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: IosKit.rowInset,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: IosGroupedCard(
                            dark: dark,
                            children: <Widget>[
                              IosListRow(
                                key: const ValueKey<String>('create-playlist-row'),
                                leading: IosIconTile(
                                  icon: AppIcons.playlistAdd,
                                  color: accent,
                                ),
                                title: '新建歌单',
                                subtitle: '在本机建一张，无需登录',
                                onTap: _createPlaylist,
                              ),
                            ],
                          ),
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
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          IosKit.rowInset,
                          0,
                          IosKit.rowInset,
                          bottomPad,
                        ),
                        sliver: SliverGrid(
                          key: const ValueKey<String>('albums-grid-view'),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 18,
                            childAspectRatio: 0.78,
                          ),
                          delegate: SliverChildBuilderDelegate((context, i) {
                            final row = rows[i];
                            return _albumGridCell(row, dark);
                          }, childCount: rows.length),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          IosKit.rowInset,
                          0,
                          IosKit.rowInset + (showIndex ? 22 : 0),
                          bottomPad,
                        ),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate((context, i) {
                            final row = rows[i];
                            return Column(
                              children: [
                                _swipeRow(row, i, rows),
                                if (i != rows.length - 1)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: _rowCover + IosKit.iconGap,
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
                  ],
                ),
                // A–Z 索引条：仅排序态显示，右侧贴边，纵向拖擦平滑滚到首字母。
                if (showIndex)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 150, bottom: 24),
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

/// 音乐库二级页专用的「播放 / 随机播放」双胶囊。
///
/// 不复用 [DetailPlayShuffleBar]：那一版写死了白字白图标，服务详情页的深色
/// 头图；这里站在音乐库的不透明浅色页面上，必须用 skin 的 surface fill +
/// 品牌强调色，否则浅色模式下整条栏会「消失」。
class _LibraryPlayShuffleBar extends StatelessWidget {
  const _LibraryPlayShuffleBar({
    required this.onPlay,
    required this.onShuffle,
  });

  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  static const double height = 46;
  static const double gap = 12;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = MeiloSkin.musicBrandAccent(
      context,
      override: SkinScope.maybeOf(context)?.accent,
    );
    return Column(
      key: const ValueKey<String>('library-play-shuffle-bar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MeiloSkin.pagePad,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _pill(
                  key: const ValueKey<String>('library-play-all-btn'),
                  label: '播放',
                  icon: AppIcons.play,
                  dark: dark,
                  accent: accent,
                  tracking: tracking,
                  onTap: onPlay,
                ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: _pill(
                  key: const ValueKey<String>('library-shuffle-all-btn'),
                  label: '随机播放',
                  icon: AppIcons.shuffle,
                  dark: dark,
                  accent: accent,
                  tracking: tracking,
                  onTap: onShuffle,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget _pill({
    required Key key,
    required String label,
    required IconData icon,
    required bool dark,
    required Color accent,
    required double tracking,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        key: key,
        onTap: onTap,
        builder: (context, pressed) => AnimatedScale(
          scale: pressed ? 0.97 : 1.0,
          duration: Motion.fast,
          curve: Curves.easeOut,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: pressed ? MeiloSkin.card(dark) : MeiloSkin.fill(dark),
              borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
              border: Border.all(color: MeiloSkin.hairline(dark)),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 18, color: accent),
                const SizedBox(width: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.style(
                    size: 15,
                    weight: FontWeight.w600,
                    tracking: tracking,
                    color: accent,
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
    return AlertDialog(
      backgroundColor: MeiloSkin.card(dark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
      ),
      title: Text(
        '新建歌单',
        style: MeiloType.title3(iosTracking(context))
            .copyWith(color: MeiloSkin.text(dark)),
      ),
      content: TextField(
        controller: _controller,
        focusNode: _focus,
        autofocus: true,
        maxLines: 1,
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        cursorColor: accent,
        style: MeiloType.body(iosTracking(context))
            .copyWith(color: MeiloSkin.text(dark)),
        decoration: InputDecoration(
          hintText: '歌单名称',
          hintStyle: MeiloType.body(iosTracking(context))
              .copyWith(color: MeiloSkin.faint(dark)),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: MeiloSkin.sub(dark))),
        ),
        TextButton(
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

/// 行封面 54dp / 圆角 9dp（`LibraryMobileLayout.kt:696-737`）。
const double _rowCover = 54;

/// 折叠进度过半才把标题交给顶栏中间（[IosTopBar] 内部的阈值同口径）。
const double _titleFrom = 0.35;

class _ListTopBar extends SliverPersistentHeaderDelegate {
  const _ListTopBar({
    required this.progress,
    required this.title,
    required this.dark,
    required this.onClose,
    this.trailing,
  });

  final ValueListenable<double> progress;
  final String title;
  final bool dark;
  final VoidCallback onClose;
  final Widget? trailing;

  @override
  double get minExtent => IosKit.toolbarContent;

  @override
  double get maxExtent => IosKit.toolbarContent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      builder: (context, value, _) => IosTopBar(
        progress: value,
        title: value > _titleFrom ? title : null,
        leading: IconButton(
          onPressed: onClose,
          tooltip: '返回',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(
            minWidth: MeiloSkin.iconButton,
            minHeight: MeiloSkin.iconButton,
          ),
          icon: const Icon(AppIcons.backIos, size: 18),
          color: MeiloSkin.text(dark),
        ),
        actions: [
          ?trailing,
        ],
        dark: dark,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _ListTopBar old) =>
      old.progress != progress ||
      old.dark != dark ||
      old.title != title ||
      old.trailing != trailing;
}
