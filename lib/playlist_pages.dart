import 'music_book.dart';
import 'music_feed.dart';
import 'queue.dart';
import 'state.dart';

typedef PlaylistPageFetcher = Future<List<MusicSong>> Function(
  MusicPlaylist playlist,
  int offset,
);

/// 详情页查找、下载和播放共享同一游标和在途请求。歌曲过滤后不一定与
/// 原始行一一对应，带游标的源站以原始行推进，其他源站以去重前条数推进。
class PlaylistPages {
  PlaylistPages(this.playlist, List<MusicSong> first, {this.fetchPage})
    : songs = [...first],
      offset = first is MusicSongPage ? first.nextOffset : first.length,
      _done = _isLast(playlist, first);

  // 已知总数时，短包不能提前结束整单下载。空页仍有缺口时保留重试游标。
  static bool _isLast(MusicPlaylist playlist, List<MusicSong> page) =>
      page is MusicSongPage &&
      !page.hasMore &&
      (playlist.trackCount <= 0 || page.nextOffset >= playlist.trackCount);

  final MusicPlaylist playlist;
  final PlaylistPageFetcher? fetchPage;
  final List<MusicSong> songs;
  late final _seen = songs.map((song) => song.playRid).toSet();
  int offset;
  bool _done;
  bool failed = false;
  Future<bool>? _pending;
  bool get busy => _pending != null;
  void Function()? onChanged;

  bool get hasMore =>
      !_done &&
      songs.isNotEmpty &&
      (playlist.trackCount <= 0 || offset < playlist.trackCount);

  Future<bool> loadMore() {
    if (_pending case final pending?) return pending;
    if (!hasMore) return Future.value(false);
    failed = false;
    final future = _pending = _fetch().whenComplete(() {
      _pending = null;
      onChanged?.call();
    });
    onChanged?.call();
    return future;
  }

  Future<bool> _fetch() async {
    try {
      final next =
          await (fetchPage?.call(playlist, offset) ??
              MusicFeed.songsPage(playlist, offset: offset));
      final cursor = next is MusicSongPage
          ? next.nextOffset
          : offset + next.length;
      if (next.isEmpty &&
          (next is! MusicSongPage || !next.hasMore) &&
          (playlist.trackCount <= 0 || cursor >= playlist.trackCount)) {
        _done = true;
        offset = cursor;
        return false;
      }
      if (cursor <= offset) {
        failed = true;
        return false;
      }
      final added = next.where((song) => _seen.add(song.playRid)).toList();
      if (added.isEmpty) {
        failed = true;
        return false;
      }
      offset = cursor;
      songs.addAll(added);
      _done = _isLast(playlist, next);
      return true;
    } catch (_) {
      failed = true;
      return false;
    }
  }

  /// 首批曲目立即开播。后续只追加到原队列，绝不重设当前歌曲或启动播放。
  Future<void> appendToQueue(AppState state) async {
    final queue = state.queue;
    var version = queue.contentRevision;
    var count = songs.length;
    bool active() => !state.isDisposed && version == queue.contentRevision;
    while (hasMore && active()) {
      if (!await loadMore() || !active()) return;
      final books = [for (final song in songs.skip(count)) musicBook(song)];
      count = songs.length;
      if (queue.shuffle) books.shuffle();
      state.adoptMany(books);
      if (!active()) return;
      queue.appendItems([for (final book in books) QueueItem(book.id, 1)]);
      // 只计入本次追加。同步监听器若又编辑了队列，下一轮会立即退出。
      version++;
    }
  }
}
