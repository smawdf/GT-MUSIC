/// 音乐库内的独立检索引擎。
///
/// 线上搜索（[MusicSongSearch]）按类型问五家源站；这一层只回答「我自己的东西
/// 里有没有」：App 内 ❤️ 与最近播放的单曲、本机媒体库、自建歌单、收藏夹里的
/// 专辑/歌手/歌单。四类结果各自成组，切到「音乐库」作用域后零网络延迟。
///
/// 刻意做成纯函数：输入全部由调用方传入，便于单测，也不让它偷偷依赖某个全局
/// Store 的加载时机。匹配口径复用 [matchesQuery]，中文原文 / 全拼 / 首字母
/// 三路都通。
library;

import 'custom_playlist_store.dart';
import 'library_store.dart';
import 'local_music.dart';
import 'models.dart';
import 'pinyin_search.dart';
import 'state.dart';

/// 音乐库里的一类命中行。
class LibrarySongHit {
  const LibrarySongHit({
    required this.book,
    required this.isFavorite,
    required this.atMillis,
  });

  /// 库里的单曲本体（收藏快照或最近播放的记录拼出来的单集书）。
  final BookAudio book;

  /// 是不是用户点过 ❤️ 的收藏（收藏排在最近播放前面）。
  final bool isFavorite;

  /// 收藏 / 播放的时间戳，用于组内排序。
  final int atMillis;
}

/// 一次库内检索的完整结果。
class LibrarySearchResults {
  const LibrarySearchResults({
    this.songs = const <BookAudio>[],
    this.localTracks = const <LocalTrack>[],
    this.customPlaylists = const <CustomPlaylist>[],
    this.libraryEntries = const <LibraryEntry>[],
  });

  /// 收藏与最近播放中的音乐单曲，去重（收藏优先），收藏在前、最近在后。
  final List<BookAudio> songs;

  /// 本机媒体库里的曲目。
  final List<LocalTrack> localTracks;

  /// 自建歌单（名字、描述或其曲目名命中）。
  final List<CustomPlaylist> customPlaylists;

  /// 收藏夹里的专辑 / 歌手 / 歌单。
  final List<LibraryEntry> libraryEntries;

  bool get isEmpty =>
      songs.isEmpty &&
      localTracks.isEmpty &&
      customPlaylists.isEmpty &&
      libraryEntries.isEmpty;

  int get totalCount =>
      songs.length +
      localTracks.length +
      customPlaylists.length +
      libraryEntries.length;
}

/// 纯函数式的库内检索引擎。无状态、无 IO，直接 [LibrarySearchEngine.search]。
class LibrarySearchEngine {
  const LibrarySearchEngine();

  /// 本库里的一条收藏 / 最近播放能不能进「歌曲」结果组。
  ///
  /// 音乐平台的单曲排在最前；B 站视频（`v…`）与有声书（`e…` / `t…` / `q…` /
  /// `b…`…）同样是用户自己收藏或听过的内容，不该被一刀切丢掉 —— 否则切到
  /// 「音乐库」搜一个 B 站歌名会一无所获，明明它就在收藏里。
  static bool isMusicSongId(String id) => id.trim().isNotEmpty;

  /// 从 AppState 的收藏与历史里收集所有单曲 / B 站视频 / 听书单本：收藏优先、同 id 去重。
  ///
  /// 只从 [AppState.favIds] / [AppState.history] 拿元数据，不依赖库里是否恰好
  /// 还有这本书（冷启动时 db 是空的，收藏快照和历史自带歌名/歌手/封面）。
  static List<LibrarySongHit> collectSongs(AppState state) {
    final out = <LibrarySongHit>[];
    final seen = <String>{};

    // 收藏优先：同 id 先在收藏里落位，后面历史里再遇到就跳过。
    for (final id in state.favIds) {
      if (!isMusicSongId(id) || !seen.add(id)) continue;
      final book = state.favBookOf(id);
      if (book == null) continue;
      final at = state.favMetas[id]?.atMillis ?? 0;
      out.add(LibrarySongHit(book: book, isFavorite: true, atMillis: at));
    }

    // 最近播放里没收藏过的单曲：用历史记录自己拼一个单集 BookAudio。
    for (final h in state.history) {
      if (!isMusicSongId(h.id) || !seen.add(h.id)) continue;
      out.add(
        LibrarySongHit(
          book: BookAudio(
            id: h.id,
            albumId: 0,
            title: h.title,
            artist: h.artist,
            total: h.total > 0 ? h.total : 1,
            cover: h.cover,
            palette: null,
            episodes: const <Episode>[],
          ),
          isFavorite: false,
          atMillis: h.atMillis,
        ),
      );
    }
    return out;
  }

  /// 按关键词检索四个来源。
  ///
  /// [query] 为空视为不过滤（返回全部已加载的库内容），方便空态概览使用。
  LibrarySearchResults search(
    String query, {
    required AppState state,
    required List<LocalTrack> localTracks,
    required List<CustomPlaylist> customPlaylists,
    required List<LibraryEntry> libraryEntries,
  }) {
    final hits = collectSongs(state);

    // 收藏在前、最近在后；组内按时间倒序。isFavorite 是稳定的第一关键字。
    final ranked = hits.toList()
      ..sort((a, b) {
        if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
        return b.atMillis.compareTo(a.atMillis);
      });
    final songs = <BookAudio>[];
    final songIds = <String>{};
    for (final hit in ranked) {
      if (!songIds.add(hit.book.id)) continue;
      final b = hit.book;
      if (!_match(query, b.title, b.artist)) continue;
      songs.add(b);
    }

    final tracks = <LocalTrack>[];
    final trackIds = <String>{};
    for (final t in localTracks) {
      if (!trackIds.add(t.id)) continue;
      if (!_match(query, t.title, '${t.artist} ${t.album}')) continue;
      tracks.add(t);
    }

    final playlists = <CustomPlaylist>[];
    final playlistIds = <String>{};
    for (final pl in customPlaylists) {
      if (!playlistIds.add(pl.id)) continue;
      final trackNames = pl.songs.map((s) => s.name).join(' ');
      if (!_match(query, '${pl.name} ${pl.description}', trackNames)) continue;
      playlists.add(pl);
    }

    final entries = <LibraryEntry>[];
    final entryKeys = <String>{};
    for (final e in libraryEntries) {
      if (!entryKeys.add(e.key)) continue;
      if (!_match(query, e.name, '${e.artist} ${e.aliases}')) continue;
      entries.add(e);
    }

    return LibrarySearchResults(
      songs: List<BookAudio>.unmodifiable(songs),
      localTracks: List<LocalTrack>.unmodifiable(tracks),
      customPlaylists: List<CustomPlaylist>.unmodifiable(playlists),
      libraryEntries: List<LibraryEntry>.unmodifiable(entries),
    );
  }

  /// 标题 / 副标（歌手、描述）/ 扩展字段三路命中；空 query 全部放行。
  static bool _match(String query, String title, String subtitle) {
    if (query.trim().isEmpty) return true;
    return matchesQuery(title, query) ||
        (subtitle.trim().isNotEmpty && matchesQuery(subtitle, query));
  }
}
