/// 「我的音乐」—— 登录账号里的「我喜欢」与「我的歌单」。
///
/// 和 [RecommendFeed] 的分工：那边是「推荐给你」（匿名也能取），这边是
/// 「账号自己的东西」，一律要 cookie。所以未登录时本文件只会产出一个
/// [MyMusic.loggedOut]，界面据此显示一行登录提示，而不是报错。
///
/// 实测（2026-10-28，带 MUSIC_U）：
///
/// | 区块 | 接口 | 结果 |
/// | --- | --- | --- |
/// | 我是谁 | `/api/nuser/account/get` | 匿名时 account=null；登录后给 account.id / profile.nickname |
/// | 我的歌单 | `/api/user/playlist?uid=` | 自建 + 收藏 + 「我喜欢的音乐」（specialType=5）一次全给 |
/// | 我喜欢 | `/api/v6/playlist/detail?id=` | playlist.tracks 直接带歌手、专辑、封面、时长 |
///
/// 走不通的两条（别回头再试）：`/api/song/likelist` 已下线（code 404
/// 「接口未找到！」）、`/api/v1/song/likelist` 与 `/api/song/like/get` 同样
/// 取不到；「我喜欢」在服务端本来就是一张 specialType=5 的歌单，按歌单取
/// 才是官方口径。
library;

import 'dart:convert';

import 'package:kugou_api/kugou_api.dart' as kg;

import '../music_feed.dart';
import '../music_kugou.dart' show kugouAuthOf;
import '../music_platform.dart' show MusicPlatform, secureImageUrl;
import '../music_qq.dart';
import 'account_platform.dart';
import 'qq_session.dart';
import 'recommend.dart' show RecommendGetter, httpGetText;

const String kNeteaseAccountUrl = 'https://music.163.com/api/nuser/account/get';
const String kNeteaseUserPlaylistUrl =
    'https://music.163.com/api/user/playlist';
const String kNeteasePlaylistDetailUrl =
    'https://music.163.com/api/v6/playlist/detail';

/// 一次同步拿到的账号音乐。
class MyMusic {
  const MyMusic({
    required this.platform,
    this.uid = '',
    this.nickname = '',
    this.liked = const <MusicSong>[],
    this.playlists = const <MusicPlaylist>[],
    this.subscribed = const <MusicPlaylist>[],
    this.error,
  });

  /// 未登录（或 cookie 已失效）时的空态 —— 不是错误，界面上只是少两段。
  const MyMusic.loggedOut(this.platform)
    : uid = '',
      nickname = '',
      liked = const <MusicSong>[],
      playlists = const <MusicPlaylist>[],
      subscribed = const <MusicPlaylist>[],
      error = null;

  final AccountPlatform platform;
  final String uid;
  final String nickname;

  /// 「我喜欢」里的歌（服务端一次最多给 [likedLimit] 首）。
  ///
  /// 「我喜欢」在服务端只是一张 specialType=5 的歌单，但库里不把它当歌单展示：
  /// 用户要的是「点开就听」，所以这里直接给成曲目列表。
  final List<MusicSong> liked;

  /// 自己建的歌单。
  final List<MusicPlaylist> playlists;

  /// 收藏的别人的歌单（副标带「收藏」二字区分）。
  final List<MusicPlaylist> subscribed;

  final String? error;

  bool get isLoggedIn => uid.isNotEmpty;
}

/// 账号档：我是谁。
class NeteaseAccount {
  const NeteaseAccount({required this.uid, this.nickname = ''});

  final String uid;
  final String nickname;
}

/// `/api/nuser/account/get` 的解析。未登录返回 null（服务端给 account:null）。
NeteaseAccount? parseNeteaseAccount(String body) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (raw is! Map) return null;
  final account = raw['account'];
  final profile = raw['profile'];
  final id = account is Map ? account['id'] : null;
  final pid = profile is Map ? profile['userId'] ?? profile['id'] : null;
  final uid = id ?? pid;
  if (uid == null) return null;
  final String nick;
  if (profile is Map && profile['nickname'] is String) {
    nick = (profile['nickname'] as String).trim();
  } else {
    nick = '';
  }
  return NeteaseAccount(uid: '$uid', nickname: nick);
}

/// `/api/user/playlist` 的解析结果。
class NeteasePlaylists {
  const NeteasePlaylists({
    this.likedId,
    this.playlists = const <MusicPlaylist>[],
    this.subscribed = const <MusicPlaylist>[],
  });

  /// 「我喜欢的音乐」那张歌单的 id（specialType == 5）。null = 账号没有这张表。
  final int? likedId;
  final List<MusicPlaylist> playlists;
  final List<MusicPlaylist> subscribed;
}

/// `/api/user/playlist?uid=`：一张响应里同时给出「我喜欢」与全部歌单。
///
/// 判定口径只有两条服务端字段，不看名字（用户可以把歌单改叫「我喜欢的音乐」）：
///   · `specialType == 5` → 「我喜欢的音乐」
///   · `creator.userId == uid` → 自建；否则 `subscribed == true` → 收藏的
NeteasePlaylists parseNeteasePlaylists(String body, String uid) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return const NeteasePlaylists();
  }
  if (raw is! Map) return const NeteasePlaylists();
  final list = raw['playlist'];
  if (list is! List) return const NeteasePlaylists();

  int? likedId;
  final mine = <MusicPlaylist>[];
  final subs = <MusicPlaylist>[];
  for (final e in list) {
    if (e is! Map) continue;
    final id = e['id'];
    if (id is! int) continue;
    final name = e['name'] is String ? (e['name'] as String).trim() : '';
    if (name.isEmpty) continue;
    final count = e['trackCount'] is int ? e['trackCount'] as int : 0;
    if (e['specialType'] == 5) {
      likedId = id;
      continue;
    }
    final creator = e['creator'];
    final owner = creator is Map ? creator['userId'] : null;
    final pl = MusicPlaylist(
      id: id,
      name: name,
      cover: _https(e['coverImgUrl']),
      desc: e['description'] is String ? e['description'] as String : '',
      trackCount: count,
      playCount: e['playCount'] is int ? e['playCount'] as int : 0,
      tag: '$owner' == uid ? '' : '收藏',
    );
    if ('$owner' == uid) {
      mine.add(pl);
    } else if (e['subscribed'] == true) {
      subs.add(pl);
    }
  }
  return NeteasePlaylists(likedId: likedId, playlists: mine, subscribed: subs);
}

/// `/api/v6/playlist/detail?id=` 里的曲目。形状与 [HttpMusicClient] 的
/// 歌单详情路径逐字段一致，所以点开任何一首都是同一条播放链路。
List<MusicSong> parseNeteasePlaylistTracks(String body) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    return const <MusicSong>[];
  }
  if (raw is! Map) return const <MusicSong>[];
  final pl = raw['playlist'];
  if (pl is! Map) return const <MusicSong>[];
  final tracks = pl['tracks'];
  if (tracks is! List) return const <MusicSong>[];

  final out = <MusicSong>[];
  for (final e in tracks) {
    if (e is! Map) continue;
    final id = e['id'];
    if (id is! int) continue;
    final name = e['name'] is String ? (e['name'] as String).trim() : '';
    if (name.isEmpty) continue;
    // /api/v6/playlist/detail 把专辑与歌手压成 al / ar / dt，老 v1 口给的是
    // album / artists / duration。两边都认，不能只看其中一套字段。
    final albumMap = e['al'] ?? e['album'];
    final album = albumMap is Map ? albumMap : const <String, Object?>{};
    final artists = e['ar'] ?? e['artists'];
    final durationMs = e['dt'] ?? e['duration'];
    out.add(
      MusicSong(
        id: id,
        name: name,
        artist: _artists(artists),
        album: album['name']?.toString() ?? '',
        cover: _https(album['picUrl'] ?? album['blPicUrl']),
        // 网易云给的是毫秒，换算成秒。
        seconds: durationMs is num ? (durationMs / 1000).round() : 0,
        // 必须写明 wy: 前缀：likedSeen / 歌单去重都按 playRid 走，空 rid 会让
        // 1000 首「我喜欢」只留下第一首。
        rid: 'wy:$id',
      ),
    );
  }
  return out;
}

String _artists(Object? raw) {
  if (raw is! List) return '';
  final names = <String>[];
  for (final e in raw) {
    if (e is Map && e['name'] is String) {
      final n = (e['name'] as String).trim();
      if (n.isNotEmpty) names.add(n);
    }
  }
  return names.join(' / ');
}

String _https(Object? url) {
  if (url is! String || url.isEmpty) return '';
  return url.startsWith('http://') ? 'https://${url.substring(7)}' : url;
}

/// 取一次「我的音乐」。[cookie] 为空时直接返回未登录态，不发请求。
///
/// 结果按 cookie 缓存 5 分钟：音乐库是底部 Tab，来回切一次就销毁重建成
/// 新的 State（lib/main.dart 只构建当前 Tab），不缓存等于每切一次打三个请求。
Future<MyMusic> fetchMyMusic({
  AccountPlatform platform = AccountPlatform.netease,
  String? cookie,
  RecommendGetter get = httpGetText,
  bool force = false,
  int likedLimit = 1000,
}) async {
  if (platform == AccountPlatform.qq) {
    return _fetchQqMusic(cookie: cookie, force: force, likedLimit: likedLimit);
  }
  if (platform == AccountPlatform.kugou) {
    return _fetchKugouMusic(
      cookie: cookie,
      force: force,
      likedLimit: likedLimit,
    );
  }
  if (platform != AccountPlatform.netease) {
    // 酷狗的网页登录被站方 WAF 拦死（account_platform.dart:76），喜马拉雅的
    // 收藏口还没接 —— 这两家给空态，不是错误。
    return MyMusic(platform: platform, error: '这个平台还没有同步');
  }
  if (cookie == null || cookie.trim().isEmpty) {
    return MyMusic.loggedOut(platform);
  }
  final key = '${platform.id}|$cookie|$likedLimit';
  if (!force) {
    final hit = _readCache(key);
    if (hit != null) return hit;
  }
  try {
    final me = parseNeteaseAccount(
      await get(Uri.parse(kNeteaseAccountUrl), _headers(cookie)),
    );
    if (me == null) return MyMusic.loggedOut(platform);

    final lists = parseNeteasePlaylists(
      await get(
        Uri.parse('$kNeteaseUserPlaylistUrl?uid=${me.uid}&limit=1000&offset=0'),
        _headers(cookie),
      ),
      me.uid,
    );

    // 「我喜欢」全量：按 s 偏移翻页，翻到某页不满 / 加不出新歌为止。
    // 网易云 playlist/detail 的 n 是单页条数、s 是偏移；之前只取一页 200 首。
    final liked = <MusicSong>[];
    final likedSeen = <String>{};
    final likedId = lists.likedId;
    if (likedId != null) {
      var offset = 0;
      while (offset < 10000) {
        final page = parseNeteasePlaylistTracks(
          await get(
            Uri.parse(
              '$kNeteasePlaylistDetailUrl?id=$likedId&n=$likedLimit&s=$offset',
            ),
            _headers(cookie),
          ),
        );
        if (page.isEmpty) break;
        var added = 0;
        for (final song in page) {
          if (likedSeen.add(song.playRid)) {
            liked.add(song);
            added++;
          }
        }
        if (page.length < likedLimit || added == 0) break;
        offset += page.length;
      }
    }

    final out = MyMusic(
      platform: platform,
      uid: me.uid,
      nickname: me.nickname,
      liked: liked,
      playlists: lists.playlists,
      subscribed: lists.subscribed,
    );
    _writeCache(key, out);
    return out;
  } catch (e) {
    return MyMusic(platform: platform, error: '$e');
  }
}

/// QQ 的「我的音乐」：我喜欢（服务端 dirid=201 的系统歌单）+ 歌单列表两栏。
///
/// 歌单列表走 `music.musicasset.PlaylistBaseRead / GetPlaylistByUin`
/// （music_qq.dart 的 [QqMusicClient.myPlaylists]）。QQ 的返回里没有网易云那种
/// `creator` 字段，所以「自建 / 收藏」的分栏靠 dirType/subscribed 这类标记猜；
/// 猜不出来就全归自建 —— 归错栏只是分类问题，不影响点进去听。列表拿不到
/// 不影响「我喜欢」，两栏各自容错。
///
/// 凭据不全（cookie 只有半截）时返回 loggedOut，不发请求。
Future<MyMusic> _fetchQqMusic({
  required String? cookie,
  required bool force,
  required int likedLimit,
}) async {
  if (cookie == null || cookie.trim().isEmpty) {
    return MyMusic.loggedOut(AccountPlatform.qq);
  }
  final session = QqSession.fromCookie(cookie);
  if (session == null) return MyMusic.loggedOut(AccountPlatform.qq);
  final key = 'qq|$cookie|$likedLimit';
  if (!force) {
    final hit = _readCache(key);
    if (hit != null) return hit;
  }
  final client = QqMusicClient(cookie: cookie);
  try {
    // 拉全量「我喜欢」，不再卡在 200 首（likedAll 自己翻页去重）。
    final liked = await client.likedAll();
    // 歌单列表单独容错：这个口子拿不到（没权限、改版）也不该把「我喜欢」一起
    // 判成失败，所以只有它允许吞异常。
    var lists = const QqMyPlaylists();
    try {
      lists = await client.myPlaylists();
    } catch (_) {
      // 空两栏
    }
    final out = MyMusic(
      platform: AccountPlatform.qq,
      uid: session.uin,
      liked: liked,
      playlists: lists.mine,
      subscribed: lists.subscribed,
    );
    _writeCache(key, out);
    return out;
  } catch (e) {
    return MyMusic(platform: AccountPlatform.qq, error: '$e');
  } finally {
    client.close();
  }
}

/// 酷狗的「我的歌单」：usercenter 的 /v7/get_all_list（kugou_api 的
/// [kg.UserApi.playlists]）。带真 token + userid 才有数据。
///
/// 「我喜欢（收藏歌曲）」kugou_api 没暴露收藏列表接口（只有 favoriteCount 计数），
/// 这里先只给「我的歌单」；「我喜欢」留空，等接上站内 collect 接口再补。
Future<MyMusic> _fetchKugouMusic({
  required String? cookie,
  required bool force,
  required int likedLimit,
}) async {
  final auth = kugouAuthOf(cookie);
  if (auth == null) return MyMusic.loggedOut(AccountPlatform.kugou);
  final key = 'kg|${cookie ?? ''}|$likedLimit';
  if (!force) {
    final hit = _readCache(key);
    if (hit != null) return hit;
  }
  final api = kg.KuGouApi(token: auth.token, userid: auth.userid);
  try {
    final res = await api.user.playlists(pageSize: 100);
    final lists = <MusicPlaylist>[];
    final seen = <int>{};
    for (final info in res.list ?? const <kg.PlaylistInfo>[]) {
      final id = info.specialId ?? 0;
      final name = (info.name ?? '').trim();
      if (id <= 0 || name.isEmpty || !seen.add(id)) continue;
      lists.add(
        MusicPlaylist(
          id: id,
          name: name,
          cover: secureImageUrl((info.img ?? '').trim()),
          desc: (info.intro ?? '').trim(),
          trackCount: info.songCount ?? 0,
          tag: (info.nickname ?? '').trim(),
          source: MusicPlatform.kugou,
          kind: 'playlist',
        ),
      );
    }
    final out = MyMusic(
      platform: AccountPlatform.kugou,
      uid: auth.userid.toString(),
      playlists: lists,
    );
    _writeCache(key, out);
    return out;
  } catch (e) {
    return MyMusic(platform: AccountPlatform.kugou, error: '$e');
  } finally {
    api.dispose();
  }
}

Map<String, String> _headers(String? cookie) => <String, String>{
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile',
  'Referer': 'https://music.163.com/',
  'Cookie': cookie == null || cookie.isEmpty ? 'os=pc' : 'os=pc; $cookie',
};

// ── 进程内缓存 ────────────────────────────────────────────────────────────
final Map<String, _Entry> _cache = <String, _Entry>{};
const Duration _kMyMusicTtl = Duration(minutes: 5);

class _Entry {
  const _Entry(this.value, this.at);

  final MyMusic value;
  final DateTime at;
}

MyMusic? _readCache(String key) {
  final e = _cache[key];
  if (e == null) return null;
  if (DateTime.now().difference(e.at) > _kMyMusicTtl) {
    _cache.remove(key);
    return null;
  }
  return e.value;
}

void _writeCache(String key, MyMusic value) {
  _cache[key] = _Entry(value, DateTime.now());
}

/// 退出登录、换账号、手动刷新时清掉，别把上个账号的「我喜欢」留在屏上。
void clearMyMusicCache() => _cache.clear();
