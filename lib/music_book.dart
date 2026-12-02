import 'models.dart';
import 'music_feed.dart';
import 'music_netease.dart';
import 'music_platform.dart';
import 'remote_catalog.dart';

/// 一首歌 → 单集 [BookAudio]。
///
/// 和 [neteaseBook] 的分工：那边只认网易云的整数 id（rid 现场拼成 `wy:<id>`），
/// 这里认三个平台 —— QQ 的 rid 是带着歌名歌手的 base64、酷狗的是 hash，都拼
/// 不出来，只能从 [MusicSong.rid] 原样搬。所以新代码一律走这里，neteaseBook
/// 只留给「从落盘 RemoteBook 恢复」这一条老路径。
BookAudio musicBook(MusicSong song) {
  final rb = song.toRemote();
  return BookAudio(
    id: rb.localId,
    albumId: song.id,
    title: song.name,
    artist: song.artist,
    total: 1,
    cover: song.cover,
    palette: null,
    episodes: [
      Episode(
        index: 1,
        rid: song.playRid,
        name: song.name,
        duration: song.seconds,
      ),
    ],
  );
}

/// 从落盘的 [RemoteBook] 还原成单集专辑（历史、收藏、队列恢复走这条）。
///
/// rid 优先用书里存的（新数据都有）；老数据没有，就按源站编号现拼 —— 只有
/// 网易云拼得回来（`wy:<id>`），QQ/酷狗的老记录拼不出播放标识，此时 rid 留空，
/// 播放时由调度器如实报「没有能处理该标识的链路」，而不是播到奇怪的地址上。
BookAudio musicBookOfRemote(RemoteBook book) {
  final platform = MusicPlatform.tryOf(book.sourceId);
  // rid 归一化。两处老数据会在这里掉链子：
  // · 酷我音乐：kw: 前缀是后来才加的，更早存下的历史/收藏/队列里 rid 是裸数字，
  //   原样搬出去会被听书那几条数字 rid 链路抢走（只能拿 128K），胶囊也认不出平台，
  //   于是退化成源名。这里补回前缀。
  // · 网易云：老 RemoteBook 干脆不存 rid，只能按源站编号现拼 wy:<id>。
  var rid = book.rid;
  if (platform == MusicPlatform.kuwo) {
    final raw = rid.isNotEmpty ? rid : book.id;
    rid = raw.isEmpty || raw.startsWith(MusicPlatform.kuwo.ridPrefix)
        ? raw
        : '${MusicPlatform.kuwo.ridPrefix}$raw';
  } else if (rid.isEmpty && platform == MusicPlatform.netease) {
    rid = neteaseRid(int.tryParse(book.id) ?? 0);
  }
  return BookAudio(
    id: book.localId,
    albumId: int.tryParse(book.id) ?? 0,
    title: book.title,
    artist: book.artist,
    total: 1,
    cover: book.cover,
    palette: null,
    episodes: [
      Episode(
        index: 1,
        rid: rid,
        name: book.title,
        duration: book.trackSeconds,
      ),
    ],
  );
}

/// 这本书是不是「一首歌」（单集、且源是音乐平台）。
bool isMusicBook(RemoteBook book) =>
    MusicPlatform.tryOf(book.sourceId) != null && book.episodeCount == 1;

/// 通知 / 锁屏 / 超级岛**第二行**写什么。
///
/// 音乐书里 [BookAudio.title] 存的就是歌名（见 [musicBook]），拿它当第二行等于
/// 把歌名印两遍：大标题是歌名，下面那行小字还是歌名 —— 用户看到的「歌手位置
/// 上没有歌手」（YG 2026-11-23 实测）。音乐要写的是**歌手**，歌手缺失时退回
/// 平台名（「咪咕音乐」），至少说明这声音从哪来。
///
/// 听书反过来：大标题是回目名，第二行写书名才回答得了「在听哪一部」，
/// 所以文字书（rid 认不出音乐平台）保持原名不动。
///
/// 单 P 的 B 站视频 / 单集书例外：[episodeTitle] 与书名相同（或它自己为空）时
/// 大标题已经有了书名，第二行再印一遍就是纯重复；这时落到 [bookArtist]，让
/// 「书名 / UP 主（演播者）」两行各有分工。
String? notifySubtitleOf({
  required String rid,
  required String bookTitle,
  required String bookArtist,
  String? episodeTitle,
}) {
  final platform = MusicPlatform.fromRid(rid);
  final title = bookTitle.trim();
  final artist = bookArtist.trim();
  if (platform != null) return artist.isNotEmpty ? artist : platform.label;
  final ep = episodeTitle?.trim() ?? '';
  if (ep.isNotEmpty && ep == title) {
    return artist.isNotEmpty ? artist : null;
  }
  return title.isEmpty ? null : title;
}

/// 通知 / 锁屏 / 超级岛的**三行**怎么填（大标题 / 第二行 / 第三行）。
///
/// 系统模板只认三个字段：`title` → 大标题、`artist` → 第二行、`album` → 第三行
/// （见 `docs/android-island.md`）。取值集中在这里，播放器只负责搬 ——
/// 判断留在 `player.dart` 的闭包里就没人测得到，第一版正是那样错的。
({String title, String? subtitle, String? album}) notifyLineOf({
  required String rid,
  required String episodeTitle,
  required String bookTitle,
  required String bookArtist,
}) {
  final music = MusicPlatform.fromRid(rid) != null;
  final artist = bookArtist.trim();
  return (
    title: episodeTitle,
    subtitle: notifySubtitleOf(
      rid: rid,
      bookTitle: bookTitle,
      bookArtist: bookArtist,
      episodeTitle: episodeTitle,
    ),
    // 第三行只有听书有意义（主播）。音乐的专辑名不在 BookAudio 里，
    // 拿歌名去顶第三行又是同一个重复。
    album: music || artist.isEmpty ? null : artist,
  );
}
