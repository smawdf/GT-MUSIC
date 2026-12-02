import 'models.dart';
import 'music_feed.dart';
import 'music_book.dart';
import 'queue.dart';
import 'state.dart';

/// 把「一整份现成列表」排进待播队列，指针落在用户点的那一首。
///
/// 为什么点一首歌也要整列表入队：[PlayerService.next] 先问队列
/// （`_followQueue` → `PlayQueue.hasMultiple`），队列里只有一首时它会退回
/// 到「这本书的下一回」；歌是单集专辑，`total` 恒为 1，于是「下一首」点了
/// 完全没反应 —— 用户看到的就是功能坏了。
///
/// 搜索结果的「歌曲 N」、首页的「每日推荐」、歌单，都是从一份列表里点进来
/// 的，那份列表就是天然的播放队列。歌单页（`lib/ui/music_playlist.dart`）
/// 早就这么做了，这里把同一套写法抽出来，三个入口共用，免得再漏一处。
void enqueueSongs(AppState state, List<MusicSong> songs, MusicSong picked) {
  if (songs.isEmpty) return;
  final books = <BookAudio>[for (final s in songs) musicBook(s)];
  var at = songs.indexOf(picked);
  if (at < 0) at = 0;
  // 顺手把这份列表记成「音乐首页那份」：冷启动恢复出来的播放只有一条队列，
  // 用户按「下一首」时引擎要靠它补出目标（见 player.dart 的 _promoteMusicSeed）。
  state.setMusicSeed(books);
  enqueueBooks(state, books, books[at].id);
}

/// 把「同一本书的 N 回」整份排成待播队列（B 站分 P、整本有声书）。
///
/// 为什么不用 [enqueueBooks]：那个函数把列表里每一项都当成**另一首歌**
/// （`epIndex` 恒为 1），而分 P 是同一本书的不同回。写成 `QueueItem(id, i)`
/// 之后，「下一集」由队列接管；队列走完 `peekNext` 返回 null，又交回播放器
/// 默认的「这本书下一回」，两种语义正好接上。
///
/// 单回不塞：`total == 1` 时队列里只有一条，`peekNext` 对长度 ≤1 恒返回
/// null，与不塞等价，省掉一次无意义的状态写入。
///
/// 这里不是唯一闸门：[AppState.setBook] / [AppState.setEpisode] 在队列被
/// 折成单条时也会补回整本回目 —— 历史行、迷你条、选集跳集都不经过本函数，
/// 靠那一层兜底才不会「播放列表只剩一集」。
void enqueueEpisodes(AppState state, BookAudio book, {int? startAt}) {
  // 回数以「真正拿到的回目数」兜底：有些源站的 total 字段缺失/为 0，
  // 但 episodes 是齐的。直接信 total 会把整本书当成单集，队列里只剩一条，
  // 上下一首又回到按不动的老样子（口径与 AppState.totalOf 一致）。
  final int total = book.total > 0 ? book.total : book.episodes.length;
  if (total <= 1) return;
  state.queue.setList(<QueueItem>[
    for (var i = 1; i <= total; i++) QueueItem(book.id, i),
  ], startAt: startAt ?? 0);
}

/// [enqueueBooks] 的歌曲版：列表里已有拼好的单集专辑，按 id 定位起点。
///
/// 用 id 而不是对象相等来定位，是因为搜索页拿到的是一份 [RemoteBook]，
/// 而队列里存的是 [BookAudio] —— 中间隔着一次 `neteaseBook` 的转换，
/// 对象引用早就不是同一个了。
void enqueueBooks(AppState state, List<BookAudio> books, String startId) {
  if (books.isEmpty) return;
  // 整列表一起收编进内存库：待播清单要画封面和曲名，查的是 db，不是这份列表。
  state.adoptMany(books);
  var at = books.indexWhere((b) => b.id == startId);
  if (at < 0) at = 0;
  state.queue.setList(<QueueItem>[
    for (final b in books) QueueItem(b.id, 1),
  ], startAt: at);
}
