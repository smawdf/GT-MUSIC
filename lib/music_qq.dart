import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'account/qq_session.dart';
import 'music_feed.dart';
import 'music_lyrics.dart';
import 'music_platform.dart';

/// QQ 歌词缓存（mid → 带译文的 Lrc）。
final Map<String, Lrc> _qqLyricCache = <String, Lrc>{};

/// QQ 音乐的公开 web 接口（全部匿名可用，实测 2026-10-30）。
///
/// 四个口子分别给：榜单索引 / 榜单歌曲 / 歌单广场 / 歌单歌曲。为什么不能只留
/// 一个：QQ 把「榜单」和「歌单」放在两个完全不同的域下（c.y.qq.com 的 fcg 系列
/// 与 u.y.qq.com 的 musicu 系列），id 也不共用一个空间。
///
/// **播放链路不在这里**：QQ 走官方 vkey 直连（见 lib/music_qq_direct.dart），
/// 不借酷我代播 —— 「什么平台就是什么平台」。匿名 vkey 只给免费歌的 128K，
/// 会员档要登录（账号页的 QQ cookie）。rid 里仍带歌名/歌手/时长，不是因为
/// 换链要用，而是 LX 的 tx 脚本要（见 lx_source.dart 的 `_infoOf`）。
class QqMusicClient implements MusicClient {
  QqMusicClient({
    HttpClient? client,
    this.getter,
    this.cookie,
    this.timeout = const Duration(seconds: 8),
    this.songLimit = 40,
    this.playlistLimit = 12,
    this.toplistLimit = 8,
    this.homeSongLimit = 12,
  }) : _client = client ?? HttpClient();

  /// 注入 HTTP 出口，单测塞假响应即可，不必起服务器。
  final QqGetter? getter;

  /// 登录态 cookie（设置 → 账号 登录 QQ 音乐后落盘的那一段）。
  ///
  /// 只有它才让「我喜欢」「每日30首」成立 —— 匿名口拿不到这两样。
  /// 凭据不全时 [QqSession.fromCookie] 返回 null，所有账号口自动退化为空表，
  /// 调用方（首页、我的音乐）于是回落到匿名榜单，不会出现半截数据。
  final String? cookie;
  final HttpClient _client;
  final Duration timeout;

  /// 一张表最多取多少首。QQ 的榜单返回全量（TOP500 是 500 首，一次 6MB），
  /// 40 首足够列表页，也不至于把内存和等待时间拉爆。
  final int songLimit;
  final int playlistLimit;
  final int toplistLimit;

  /// 首页「推荐」那一栏取几首。
  final int homeSongLimit;

  static const String _fcg = 'https://c.y.qq.com';
  static const String _musicu = 'https://u.y.qq.com';

  /// 官方/AI 歌单（如 dissid=211113「国风 | 今日私藏」）取曲目时必须带
  /// `enc_host_uin`；列表接口没下发时用它兜底，否则 uniform_get_Dissinfo
  /// 回 req_1.code=80120、歌曲列表为空。
  static const String officialEncHostUinForTest = 'owSFoivANKnioz**';
  static const String _officialEncHostUin = officialEncHostUinForTest;

  @override
  MusicPlatform get platform => MusicPlatform.qq;

  @override
  Future<List<MusicSong>> news() async {
    // 每日30首不再进「推荐」：它单独作为 sections 的一块出（见 [sections]）。
    // 登录后首页「每日推荐」里不放 QQ —— 内容全在 sections；未登录仍给热歌榜
    // 前 N 首，等同「大家都在听」，别让 QQ 这一栏直接空掉。
    if (QqSession.fromCookie(cookie) != null) return const <MusicSong>[];
    return _topSongs(kHotTopId, limit: homeSongLimit);
  }

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async {
    // QQ 歌单广场按它自己的 categoryId 分类（2026-11-08 从 fcg_get_diss_tag_conf
    // 实测拿到的「中文名→id」表，见 [_kQqCategoryIds]）。认不出的分类退回全站。
    final int categoryId = (cat == null || cat.isEmpty)
        ? 10000000
        : (_kQqCategoryIds[cat] ?? 10000000);
    final int end = playlistLimit - 1;
    final json = await _getJson(
      Uri.parse(
        '$_fcg/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg'
        '?picmid=1&rnd=0.1&g_tk=5381&loginUin=0&hostUin=0&format=json'
        '&inCharset=utf8&outCharset=utf-8&notice=0&platform=yqq.json'
        '&needNewCode=0&categoryId=$categoryId&sortId=5&sin=0&ein=$end',
      ),
    );
    return parsePlaylists(json, limit: playlistLimit);
  }

  @override
  Future<List<MusicPlaylist>> toplists() async {
    final json = await _getJson(
      Uri.parse(
        '$_fcg/v8/fcg-bin/fcg_myqq_toplist.fcg'
        '?format=json&inCharset=utf8&outCharset=utf-8'
        '&platform=yqq.json&needNewCode=0',
      ),
    );
    return parseToplists(json, limit: toplistLimit);
  }

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) {
    // 搜索页的 QQ 专辑行：id 是 albumMid（字符串），走老口子 fcg_v8_album_detail_cp
    // —— 2026-11-04 实测匿名可取，曲目全在 data.getSongInfo[]。
    if (playlist.kind == 'album') return albumSongs(playlist.mid);
    final total = playlist.trackCount > 0
        ? playlist.trackCount.clamp(songLimit, 1000).toInt()
        : songLimit;
    if (playlist.isToplist) return _topSongs(playlist.id, limit: total);
    return _dissSongs(
      playlist.id,
      limit: total,
      encHostUin: playlist.mid,
    );
  }

  /// QQ 歌词（含翻译）：musicu 的 `PlayLyricInfo.GetPlayLyricInfo`。
  ///
  /// 关键：param 里带 `trans: 1` 才回译文，且 **lyric/trans 都是 base64**（实测
  /// 2026-11-09）。不带 trans 时 trans 恒空 —— 这就是以前 QQ 歌「没有翻译」的原因。
  Future<Lrc> lyric(String mid) async {
    if (mid.isEmpty) return Lrc.empty;
    final cached = _qqLyricCache[mid];
    if (cached != null) return cached;
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{'ct': 24, 'cv': 0},
      'req_1': <String, Object?>{
        'module': 'music.musichallSong.PlayLyricInfo',
        'method': 'GetPlayLyricInfo',
        'param': <String, Object?>{
          'songMID': mid,
          'songID': 0,
          'trans': 1,
          'roma': 1,
        },
      },
    });
    final enc = Uri.encodeQueryComponent(body);
    final json = await _getJson(
      Uri.parse('$_musicu/cgi-bin/musicu.fcg?format=json&data=$enc'),
    );
    final data = _map(_map(json)?['req_1']) != null
        ? _map(_map(_map(json)?['req_1'])?['data'])
        : null;
    String dec(Object? v) {
      final s = _str(v);
      if (s.isEmpty) return '';
      try {
        return utf8.decode(base64.decode(s));
      } catch (_) {
        return s;
      }
    }

    final trans = dec(data?['trans']);
    final roma = dec(data?['roma']);
    // 译文与罗马音各占一行：罗马音不再冒充译文，中文歌也不摆译文第二行。
    final sub = trans.isEmpty ? null : trans;
    final pron = roma.isEmpty ? null : roma;
    final lrc = LyricParser.parse(
      dec(data?['lyric']),
      translation: sub,
      romaji: pron,
    );
    if (_qqLyricCache.length >= 128) {
      _qqLyricCache.remove(_qqLyricCache.keys.first);
    }
    _qqLyricCache[mid] = lrc;
    return lrc;
  }

  /// 一张 QQ 专辑的全部曲目：`fcg_v8_album_detail_cp.fcg?albummid=`。
  ///
  /// 曲目条数由接口决定（叶惠美 11 首全给），不需要翻页参数。
  Future<List<MusicSong>> albumSongs(String albumMid) async {
    if (albumMid.isEmpty) return const <MusicSong>[];
    final json = await _getJson(
      Uri.parse(
        '$_fcg/v8/fcg-bin/fcg_v8_album_detail_cp.fcg'
        '?albummid=$albumMid&format=json&newsong=1',
      ),
    );
    final songs = parseAlbumSongs(json);
    final fallbackCover = qqAlbumCover(albumMid);
    return [
      for (final s in songs)
        s.cover.isNotEmpty ? s : s.copyWith(cover: fallbackCover),
    ];
  }

  /// 歌手曲目：`musichall.song_list_server / GetSingerSongList`（2026-11-04
  /// 实测匿名可用，singerMid 取 smartbox 的 mid）。艺术家页的首屏与「加载
  /// 更多」都走这一条。
  Future<(int, List<MusicSong>)> singerSongs(
    String singerMid, {
    int offset = 0,
    int limit = 50,
    int order = 1,
  }) async {
    if (singerMid.isEmpty) return (0, const <MusicSong>[]);
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{'ct': '24', 'cv': '0'},
      'req': <String, Object?>{
        'module': 'musichall.song_list_server',
        'method': 'GetSingerSongList',
        'param': <String, Object?>{
          'singerMid': singerMid,
          'begin': offset,
          'num': limit,
          'order': order,
        },
      },
    });
    final enc = Uri.encodeQueryComponent(body);
    final json = await _getJson(
      Uri.parse('$_musicu/cgi-bin/musicu.fcg?format=json&data=$enc'),
    );
    final total = parseSingerSongTotal(json);
    final songs = parseSingerSongs(json);
    final fallbackCover = singerMid.isNotEmpty
        ? 'https://y.gtimg.cn/music/photo_new/T001R300x300M000$singerMid.jpg'
        : '';
    return (
      total,
      [
        for (final s in songs)
          s.cover.isNotEmpty ? s : s.copyWith(cover: fallbackCover),
      ],
    );
  }

  /// QQ 歌手曲目分页：艺术家页的「加载更多」靠这里。
  ///
  /// [order] 沿用歌手接口的口径：1 = 平台热度（默认），0 = 最新发布。
  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
    String order = 'hot',
  }) async {
    if (playlist.kind == 'artist') {
      if (playlist.mid.isEmpty) return const <MusicSong>[];
      return artistSongsPage(
        playlist.mid,
        offset: offset,
        limit: limit,
        order: order,
      );
    }
    // 专辑接口一次给全，不需要翻页。
    if (playlist.kind == 'album') return const <MusicSong>[];
    if (playlist.isToplist) {
      return _topSongs(playlist.id, offset: offset, limit: limit);
    }
    return _dissSongs(
      playlist.id,
      offset: offset,
      limit: limit,
      encHostUin: playlist.mid,
    );
  }

  /// 歌手曲目分页的便捷出口：直接收 singerMid，不必先包 [MusicPlaylist]。
  Future<List<MusicSong>> artistSongsPage(
    String singerMid, {
    required int offset,
    int limit = 50,
    String order = 'hot',
  }) async {
    final songs = await singerSongs(
      singerMid,
      offset: offset,
      limit: limit,
      order: order == 'time' ? 0 : 1,
    );
    return songs.$2;
  }

  /// 这位歌手一共多少首（艺术家页档案行的口径）。
  Future<int> singerSongTotal(String singerMid) async {
    if (singerMid.isEmpty) return 0;
    return (await singerSongs(singerMid, limit: 1)).$1;
  }

  @override
  void close() => _client.close(force: true);

  /// 热歌榜的 topid。用索引接口也能问出来，但那要多打一次网络；这个 id 很稳。
  static const int kHotTopId = 26;

  Future<List<MusicSong>> _topSongs(
    int topId, {
    int offset = 0,
    int? limit,
  }) async {
    final int num = limit ?? songLimit;
    final json = await _getJson(
      Uri.parse(
        '$_fcg/v8/fcg-bin/fcg_v8_toplist_cp.fcg?topid=$topId&format=json'
        '&inCharset=utf8&outCharset=utf-8&platform=yqq.json&needNewCode=0'
        '&tpl=3&page=detail&type=top&song_begin=$offset&song_num=$num',
      ),
    );
    return parseTopSongs(json);
  }

  Future<List<MusicSong>> _dissSongs(
    int disstid, {
    int offset = 0,
    int? limit,
    String encHostUin = '',
  }) async {
    // 老口子 fcg_ucc_getcdinfo_byids_cp.fcg 现在回 subcode 4000
    // 「check privacy error!」（实测 2026-10-30），musicu 这个倒是匿名通。
    Future<List<MusicSong>> fetch({required String hostUin}) async {
      final json = await _uniformDissInfo(
        disstid,
        offset: offset,
        limit: limit,
        encHostUin: hostUin,
      );
      final songs = parseDissSongs(json);
      if (songs.isNotEmpty || hostUin == _officialEncHostUin) return songs;

      final req = _map(_map(json)?['req_1']);
      if (req == null) return songs;
      final code = _int(req['code']);
      final needRetry =
          code == 80120 || (hostUin.isEmpty && code != 0);
      if (!needRetry) return songs;

      final retryJson = await _uniformDissInfo(
        disstid,
        offset: offset,
        limit: limit,
        encHostUin: _officialEncHostUin,
      );
      return parseDissSongs(retryJson);
    }

    return fetch(hostUin: encHostUin);
  }

  Future<Object?> _uniformDissInfo(
    int disstid, {
    required int offset,
    required int? limit,
    required String encHostUin,
  }) {
    final body = jsonEncode(<String, Object?>{
      'comm': <String, Object?>{'ct': 24, 'cv': 0},
      'req_1': <String, Object?>{
        'module': 'music.srfDissInfo.aiDissInfo',
        'method': 'uniform_get_Dissinfo',
        'param': <String, Object?>{
          'disstid': disstid,
          'song_begin': offset,
          'song_num': limit ?? songLimit,
          if (encHostUin.isNotEmpty) 'enc_host_uin': encHostUin,
        },
      },
    });
    final enc = Uri.encodeQueryComponent(body);
    return _getJson(
      Uri.parse('$_musicu/cgi-bin/musicu.fcg?format=json&data=$enc'),
    );
  }

  /// 账号口：所有请求都走 musicu.fcg，comm 里必须带真实 uin + g_tk。
  ///
  /// 「我喜欢」= 服务端那张 dirid=201 的系统歌单（网易云是 specialType=5，
  /// QQ 是 dirid 201），模块用 `music.srfDissInfo.aiDissInfo` 的
  /// uniform_get_Dissinfo —— 与匿名取歌单同一个模块（music_qq.dart 的
  /// _dissSongs 已在实测中确认它通），只是 comm 升成登录口径、param 带上
  /// dirid、disstid 置 0。
  Future<List<MusicSong>> liked({int limit = 200}) => _loginSongs(
    module: 'music.srfDissInfo.aiDissInfo',
    method: 'uniform_get_Dissinfo',
    param: <String, Object?>{
      'disstid': 0,
      'dirid': 201,
      'song_begin': 0,
      'song_num': limit,
      'onlysonglist': 1,
    },
  );

  /// 「我喜欢」全量：按 song_begin 翻页，直到某一页不满、加不出新歌、或到 [max]。
  ///
  /// 之前只取 200 首（一次 song_num=200），超过就截断。QQ 单次 song_num 上限
  /// 不固定，分页比一次要一大把更稳；按 rid 去重，服务端若忽略 song_begin
  /// 返回同一页也能靠「加不出新歌」及时收手。
  Future<List<MusicSong>> likedAll({int pageSize = 300, int max = 5000}) async {
    final out = <MusicSong>[];
    final seen = <String>{};
    var begin = 0;
    while (begin < max) {
      final page = await _loginSongs(
        module: 'music.srfDissInfo.aiDissInfo',
        method: 'uniform_get_Dissinfo',
        param: <String, Object?>{
          'disstid': 0,
          'dirid': 201,
          'song_begin': begin,
          'song_num': pageSize,
          'onlysonglist': 1,
        },
      );
      if (page.isEmpty) break;
      var added = 0;
      for (final song in page) {
        if (seen.add(song.rid)) {
          out.add(song);
          added++;
        }
      }
      if (page.length < pageSize || added == 0) break;
      begin += page.length;
    }
    return out;
  }

  /// 账号口：每日30首（QQ 网页版首页第一栏）。
  ///
  /// 两步走（2026-11-10 实测）：
  ///   1. 打首页推荐流 `music.recommend.RecommendFeed / get_recommend_feed`，
  ///      在楼层里找标题是「每日30首」的那张卡（songlist 卡，type 500 /
  ///      jumptype 10014），取它的 id —— 那就是当天的 disstid；
  ///   2. 拿这个 disstid 打 `music.srfDissInfo.aiDissInfo / uniform_get_Dissinfo`，
  ///      `data.songlist[]` 就是 30 首（[parseDissSongs] 解析）。
  ///
  /// 旧实现直接拿 get_recommend_feed 当歌曲列表解析 —— 它回的是 v_shelf /
  /// v_card（歌单卡），根本没有 v_song/songlist，于是恒为空，登录用户其实
  /// 一直没看到「每日30首」。分页拉满，不截断。
  Future<List<MusicSong>> daily({int limit = 500}) async {
    final s = QqSession.fromCookie(cookie);
    if (s == null) return const <MusicSong>[];
    final feed = await _postMusicu(
      _loginComm(s),
      'music.recommend.RecommendFeed',
      'get_recommend_feed',
      <String, Object?>{
        'direction': 0,
        'page': 1,
        's_num': 0,
        'v_cache': <String>[],
      },
    );
    final disstid = _dailyDisstidOf(feed);
    if (disstid <= 0) return const <MusicSong>[];
    return _dissSongsAll(disstid, cap: limit);
  }

  /// 从首页推荐 Feed 里挑「每日30首」那张卡的 disstid。
  ///
  /// 先按卡片标题（每日30/每日三十/每日推荐）认；真实账号的楼层会变，找不到
  /// 标题就退回第一张 songlist 卡（type 500 && jumptype 10014 && 数字 id）。
  int _dailyDisstidOf(Object? json) {
    final data = _map(_map(_map(json)?['req_1'])?['data']);
    int? firstListCard;
    for (final rawShelf in _list(data?['v_shelf'])) {
      final shelf = _map(rawShelf);
      if (shelf == null) continue;
      for (final rawNiche in _list(shelf['v_niche'])) {
        final niche = _map(rawNiche);
        if (niche == null) continue;
        for (final rawCard in _list(niche['v_card'])) {
          final card = _map(rawCard);
          if (card == null) continue;
          final id = _int(card['id']);
          final isList =
              _int(card['type']) == 500 &&
              _int(card['jumptype']) == 10014 &&
              id > 0;
          if (!isList) continue;
          final title = _str(card['title']);
          if (title.contains('每日30') ||
              title.contains('每日三十') ||
              title.contains('每日推荐')) {
            return id;
          }
          firstListCard ??= id;
        }
      }
    }
    return firstListCard ?? 0;
  }

  /// 一张歌单的全部曲目：按 song_begin 翻页，直到不满页 / 加不出新歌 / 到 cap。
  /// 「每日30首」一页 30 首，账号歌单可能更长 —— 全部拉齐，绝不截断少歌。
  Future<List<MusicSong>> _dissSongsAll(
    int disstid, {
    int cap = 500,
    int pageSize = 100,
  }) async {
    final out = <MusicSong>[];
    final seen = <String>{};
    var begin = 0;
    while (begin < cap) {
      final page = await _dissSongs(disstid, offset: begin, limit: pageSize);
      if (page.isEmpty) break;
      var added = 0;
      for (final song in page) {
        if (seen.add(song.rid)) {
          out.add(song);
          added++;
        }
      }
      if (page.length < pageSize || added == 0) break;
      begin += page.length;
    }
    return out;
  }

  /// 账号口：猜你想听 / 猜你喜欢（个性化电台，radioId=99）。
  ///
  /// 模块 `music.radioProxy.MbTrackRadioSvr` 的 `get_radio_track`，参数
  /// `{id:99, num, from:0, scene:0, song_ids:[]}`。要真登录态（匿名回
  /// rc=1000、tracks 为空）。曲目在 `data.tracks[]`，[parseQqSongListTolerant]
  /// 已补认这个容器。
  Future<List<MusicSong>> guessYouLike({int limit = 100}) async {
    final s = QqSession.fromCookie(cookie);
    if (s == null) return const <MusicSong>[];
    final json = await _postMusicu(
      _loginComm(s),
      'music.radioProxy.MbTrackRadioSvr',
      'get_radio_track',
      <String, Object?>{
        'id': 99,
        'num': limit,
        'from': 0,
        'scene': 0,
        'song_ids': <int>[],
      },
    );
    return parseQqSongListTolerant(json);
  }

  /// 大家都在听：热歌榜（topid 26）。公共热榜，匿名可取；站内「大家都在听」
  /// 就是这个口径。全量拉，点开就是整段可播放列表。
  Future<List<MusicSong>> everyoneListening({int limit = 100}) =>
      _topSongs(kHotTopId, limit: limit);

  /// 首页 QQ 的两段个性化推荐流。每日30首走 [news]（首页「每日推荐」），
  /// 这两段在本平台上另起两块。任一段失败只少那一块，不拖累另一块。
  Future<List<MusicSection>> sections() async {
    final out = <MusicSection>[];
    // 只在登录态出这几段：未登录时 news() 本身就是热榜，再出一段「大家都在听」
    // 会把同一批歌在首页摆两遍；「猜你想听」也要登录。登录后「推荐」清空，
    // 三块各归各、互不重复。
    if (QqSession.fromCookie(cookie) == null) return out;
    // 每日30首：单独一块，不进「推荐」。
    try {
      final daily = await this.daily();
      if (daily.isNotEmpty) {
        out.add(MusicSection(title: '每日30首', songs: daily));
      }
    } catch (_) {}
    try {
      final guess = await guessYouLike();
      if (guess.isNotEmpty) {
        out.add(MusicSection(title: '猜你想听', songs: guess));
      }
    } catch (_) {}
    try {
      final everyone = await everyoneListening();
      if (everyone.isNotEmpty) {
        out.add(MusicSection(title: '大家都在听', songs: everyone));
      }
    } catch (_) {}
    return out;
  }

  /// 账号口：我创建 / 我收藏的歌单列表。
  ///
  /// 模块 `music.musicasset.PlaylistBaseRead` 的 `GetPlaylistByUin`。2026-11-05
  /// 实测（uin=0 匿名）：`req_1.code == 80030` 且 `data.v_playlist[]` 容器在，
  /// 说明模块名、方法与「列表装在 v_playlist 里」这三件事都成立；条目本身要
  /// 登录态才给。字段名 QQ 有两套在流传（dirId/dirName/dirPicUrl/songCnt 与
  /// tid/name/cover/songnum），[parseQqMyPlaylists] 双写容错，取到哪套用哪套。
  Future<QqMyPlaylists> myPlaylists({int size = 100}) async {
    final s = QqSession.fromCookie(cookie);
    if (s == null) return const QqMyPlaylists();
    final json = await _callLogin(
      module: 'music.musicasset.PlaylistBaseRead',
      method: 'GetPlaylistByUin',
      param: <String, Object?>{'uin': s.uin, 'sin': 0, 'size': size},
    );
    return parseQqMyPlaylists(json);
  }

  Future<List<MusicSong>> _loginSongs({
    required String module,
    required String method,
    required Map<String, Object?> param,
  }) async {
    final json = await _callLogin(module: module, method: method, param: param);
    if (json == null) return const <MusicSong>[];
    return parseQqSongListTolerant(json);
  }

  /// comm 升成登录口径（uin + g_tk）后打 musicu；凭据不全回 null。
  Future<Object?> _callLogin({
    required String module,
    required String method,
    required Map<String, Object?> param,
  }) async {
    final s = QqSession.fromCookie(cookie);
    if (s == null) return null;
    return _postMusicu(_loginComm(s), module, method, param);
  }

  /// 登录口径的 comm：真实 uin + hash33(skey) 当 g_tk。
  Map<String, Object?> _loginComm(QqSession s) => <String, Object?>{
    'ct': 24,
    'cv': 0,
    'uin': s.uin,
    'g_tk': s.gTk,
    'format': 'json',
  };

  /// 打 musicu.fcg 的通用出口（GET + data= 查询串）。comm 由调用方给，
  /// 匿名 / 登录两种口径共用同一段拼装。
  Future<Object?> _postMusicu(
    Map<String, Object?> comm,
    String module,
    String method,
    Map<String, Object?> param,
  ) {
    final body = jsonEncode(<String, Object?>{
      'comm': comm,
      'req_1': <String, Object?>{
        'module': module,
        'method': method,
        'param': param,
      },
    });
    final enc = Uri.encodeQueryComponent(body);
    return _getJson(
      Uri.parse('$_musicu/cgi-bin/musicu.fcg?format=json&data=$enc'),
    );
  }

  Future<Object?> _getJson(Uri uri) async {
    final text = await _getText(uri);
    try {
      return jsonDecode(text);
    } on FormatException catch (e) {
      throw MusicFeedException('QQ 返回的不是 JSON：$e');
    }
  }

  Future<String> _getText(Uri uri) async {
    final QqGetter? g = getter;
    if (g != null) return g(uri, _reqHeaders);
    final req = await _client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.refererHeader, 'https://y.qq.com/');
    final resp = await req.close().timeout(timeout);
    final body = await resp
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(timeout);
    if (resp.statusCode != HttpStatus.ok) {
      final int code = resp.statusCode;
      throw MusicFeedException('QQ HTTP $code');
    }
    return body;
  }

  static const Map<String, String> _headers = <String, String>{
    HttpHeaders.userAgentHeader: _ua,
    HttpHeaders.refererHeader: 'https://y.qq.com/',
  };

  /// 发请求时的真实头：静态那三行 + 登录态 cookie（有才加）。
  Map<String, String> get _reqHeaders => <String, String>{
    ..._headers,
    if (cookie != null && cookie!.trim().isNotEmpty)
      HttpHeaders.cookieHeader: cookie!.trim(),
  };

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
}

/// 可注入的 HTTP 出口（返回响应体原文）。
typedef QqGetter = Future<String> Function(
  Uri uri,
  Map<String, String> headers,
);

// ── 纯解析（单测直接喂真实响应片段） ──────────────────────────────────────

/// 榜单索引 → 榜单列表。字段：data.topList[{id, topTitle, picUrl}]。
List<MusicPlaylist> parseToplists(Object? json, {int limit = 8}) {
  final data = _map(_map(json)?['data']);
  final out = <MusicPlaylist>[];
  for (final raw in _list(data?['topList'])) {
    final m = _map(raw);
    if (m == null) continue;
    final id = _int(m['id']);
    final title = _str(m['topTitle']);
    if (id <= 0 || title.isEmpty) continue;
    out.add(
      MusicPlaylist(
        id: id,
        name: title,
        cover: _secure(_str(m['picUrl'])),
        playCount: _int(m['listenCount']),
        tag: 'QQ榜单',
        source: MusicPlatform.qq,
        kind: 'toplist',
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

/// 榜单歌曲。曲目在 `songlist[].data` 里（多包了一层）。
///
/// **songlist 在顶层，不在 data 下面**：装机实测（2026-10-30）真实响应是
/// `{code, date, songlist:[…]}`，早先照文档写成 `data.songlist` 会把热歌榜读成
/// 零首 —— 首页于是整段「每日推荐 · QQ音乐」消失，却不报任何错。两种形状都认，
/// 免得哪天接口又挪回去。
List<MusicSong> parseTopSongs(Object? json) {
  final root = _map(json);
  final wrapped = _map(root?['data']);
  final rows = _list(wrapped?['songlist']).isNotEmpty
      ? _list(wrapped?['songlist'])
      : _list(root?['songlist']);
  final out = <MusicSong>[];
  for (final raw in rows) {
    final outer = _map(raw);
    if (outer == null) continue;
    final m = _map(outer['data']) ?? outer;
    final song = _songOf(m);
    if (song != null) out.add(song);
  }
  return out;
}

/// 播放量 →「855.6 万播放」。
///
/// 歌单广场只给 listennum（没有 songnum），卡片那行若留空，同一排里就比别家
/// 矮一截、还显得数据缺失。这里印源站自己的播放量：数字只描述这一张歌单，
/// 不跨源比较，所以不算把两种量纲混着排序。
String qqPlayCountLabel(Object? raw) {
  final n = _int(raw);
  if (n <= 0) return '';
  if (n >= 100000000) return '${_oneDecimal(n / 100000000)} 亿播放';
  if (n >= 10000) return '${_oneDecimal(n / 10000)} 万播放';
  return '$n 播放';
}

String _oneDecimal(double v) {
  final s = v.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// 发现页分类名 → QQ 歌单广场 categoryId。
///
/// 来源：`fcg_get_diss_tag_conf.fcg` 的 `data.categories[].items[]`（2026-11-08
/// 实测，utf-8）。只有这张表里的名字才对得上 QQ 自己的 id 空间；认不出的分类
/// 回落到 10000000（全部），不猜。
const Map<String, int> _kQqCategoryIds = <String, int>{
  '华语': 165, // 国语
  '欧美': 167, // 英语
  '日语': 169,
  '韩语': 168,
  '粤语': 166,
  '流行': 6,
  '摇滚': 11,
  '民谣': 28,
  '电子': 24,
  '说唱': 153, // 嘻哈
  '轻音乐': 15,
  '爵士': 21,
  '古典': 27,
  '古风': 194,
  '影视原声': 133, // 影视
  'ACG': 39,
};

/// 歌单广场 → 歌单列表。字段：data.list[{dissid, dissname, imgurl}]。
///
/// **dissid 是字符串**（'7707261125'），先按字符串读再转 int：直接当数字读会
/// 在超大 id 上丢精度，拼回去就变成另一个歌单了。
List<MusicPlaylist> parsePlaylists(Object? json, {int limit = 12}) {
  final data = _map(_map(json)?['data']);
  final out = <MusicPlaylist>[];
  for (final raw in _list(data?['list'])) {
    final m = _map(raw);
    if (m == null) continue;
    final id = int.tryParse(_str(m['dissid']));
    final name = _str(m['dissname']);
    if (id == null || name.isEmpty) continue;
    final creator = _map(m['creator']);
    final encHostUin = _str(creator?['encrypt_uin']);
    final listenNum = _int(m['listennum']);
    final play = qqPlayCountLabel(listenNum);
    out.add(
      MusicPlaylist(
        id: id,
        name: name,
        cover: _secure(_str(m['imgurl'])),
        desc: _str(creator?['name']),
        tag: play.isEmpty ? 'QQ歌单' : play,
        trackCount: _int(m['songnum']),
        playCount: listenNum,
        source: MusicPlatform.qq,
        kind: 'playlist',
        mid: encHostUin,
      ),
    );
    if (out.length >= limit) break;
  }
  return out;
}

/// musicu 的统一下发结构 → 歌单曲目。曲目在 req_1.data.songlist。
List<MusicSong> parseDissSongs(Object? json) {
  final req = _map(_map(json)?['req_1']);
  final data = _map(req?['data']);
  final out = <MusicSong>[];
  for (final raw in _list(data?['songlist'])) {
    final m = _map(raw);
    if (m == null) continue;
    final song = _songOf(m);
    if (song != null) out.add(song);
  }
  return out;
}

/// 账号口的曲目：形状各家模块不统一，按可能性从窄到宽找一遍。
///
/// 认这几种（都见过或从结构上等价）：
///   · `req_1.data.songlist[]`                     —— 歌单/我喜欢
///   · `req_1.data.v_song[].track_info`            —— 推荐流
///   · `data.songlist[]` / `songlist[]`           —— 外层可能少一层
///   · 每项再套一层 `track_info` / `track` / `data`
///
/// 找不到就回空表：调用方据此回落到匿名口径，不抛异常。
List<MusicSong> parseQqSongListTolerant(Object? json) {
  final root = _map(json);
  if (root == null) return const <MusicSong>[];
  final req = _map(root['req_1']) ?? _map(root['req']);
  final data = _map(req?['data']) ?? _map(root['data']);
  final candidates = <Object?>[
    data?['songlist'],
    data?['v_song'],
    // 猜你喜欢电台（get_radio_track）曲目在 data.tracks[]，个别口写作 songs[]。
    data?['tracks'],
    data?['songs'],
    req?['songlist'],
    root['songlist'],
    _map(root['data'])?['songlist'],
    _map(root['data'])?['v_song'],
  ];
  for (final cand in candidates) {
    final list = _list(cand);
    if (list.isEmpty) continue;
    final out = <MusicSong>[];
    for (final raw in list) {
      final m = _map(raw);
      if (m == null) continue;
      final inner =
          _map(m['track_info']) ?? _map(m['track']) ?? _map(m['data']) ?? m;
      final song = _songOf(inner);
      if (song != null) out.add(song);
    }
    if (out.isNotEmpty) return out;
  }
  return const <MusicSong>[];
}

/// 「我的歌单」两栏：自建 / 收藏。
class QqMyPlaylists {
  const QqMyPlaylists({
    this.mine = const <MusicPlaylist>[],
    this.subscribed = const <MusicPlaylist>[],
  });

  final List<MusicPlaylist> mine;
  final List<MusicPlaylist> subscribed;

  bool get isEmpty => mine.isEmpty && subscribed.isEmpty;
}

/// `PlaylistBaseRead/GetPlaylistByUin` → 歌单列表。
///
/// 容器名：实测在的是 `req_1.data.v_playlist[]`；`playlist` / `v_favPlaylist`
/// / `list` 在同族接口里见过等价结构，一并试，谁先出条目用谁的内容（同 id 去重）。
///
/// 字段双写容错：id 取 `tid|dirId|dissid`，名取 `dirName|name|title`，
/// 封面取 `dirPicUrl|picUrl|coverUrl|cover`，条数取 `songCnt|songnum|total|
/// trackCount`。「自建还是收藏」没有任何字段明说，只能按 `dirType == 2` /
/// `subscribed` / `isFav` 判；三样都没有时一律归「自建」—— 分错栏只影响归类，
/// 不影响点进去听。
QqMyPlaylists parseQqMyPlaylists(Object? json) {
  final root = _map(json);
  if (root == null) return const QqMyPlaylists();
  final req = _map(root['req_1']) ?? _map(root['req']);
  final data = _map(req?['data']) ?? _map(root['data']);
  final containers = <Object?>[
    data?['v_playlist'],
    data?['playlist'],
    data?['v_favPlaylist'],
    data?['list'],
    req?['v_playlist'],
    root['v_playlist'],
  ];
  final mine = <MusicPlaylist>[];
  final subs = <MusicPlaylist>[];
  final seen = <int>{};
  for (final cand in containers) {
    for (final raw in _list(cand)) {
      final m = _map(raw);
      if (m == null) continue;
      final pl = _qqPlaylistOf(m);
      if (pl == null || !seen.add(pl.id)) continue;
      final fav =
          _int(m['dirType']) == 2 ||
          m['subscribed'] == true ||
          m['isFav'] == true;
      (fav ? subs : mine).add(pl);
    }
  }
  return QqMyPlaylists(mine: mine, subscribed: subs);
}

MusicPlaylist? _qqPlaylistOf(Map<String, Object?> m) {
  int id = _int(m['tid']);
  if (id <= 0) id = _int(m['dirId']);
  if (id <= 0) id = _int(m['dissid']);
  String name = _str(m['dirName']);
  if (name.isEmpty) name = _str(m['name']);
  if (name.isEmpty) name = _str(m['title']);
  if (id <= 0 || name.isEmpty) return null;
  String cover = _str(m['dirPicUrl']);
  if (cover.isEmpty) cover = _str(m['picUrl']);
  if (cover.isEmpty) cover = _str(m['coverUrl']);
  if (cover.isEmpty) cover = _str(m['cover']);
  int count = _int(m['songCnt']);
  if (count <= 0) count = _int(m['songnum']);
  if (count <= 0) count = _int(m['total']);
  if (count <= 0) count = _int(m['trackCount']);
  var encHostUin = _str(m['encrypt_uin']);
  if (encHostUin.isEmpty) encHostUin = _str(m['enc_host_uin']);
  if (encHostUin.isEmpty) encHostUin = _str(_map(m['creator'])?['encrypt_uin']);
  return MusicPlaylist(
    id: id,
    name: name,
    cover: cover,
    trackCount: count,
    tag: 'QQ',
    source: MusicPlatform.qq,
    mid: encHostUin,
  );
}

/// fcg_v8_album_detail_cp 的 `data.getSongInfo[]` → 曲目。
///
/// 形状与 musicu 的 songlist 项接近（name/mid/interval/singer/album），
/// 所以复用 [_songOf]；只有专辑块叫 `album` 且带 mid，正好是它要的。
List<MusicSong> parseAlbumSongs(Object? json) {
  final data = _map(_map(json)?['data']);
  final out = <MusicSong>[];
  for (final raw in _list(data?['getSongInfo'])) {
    final m = _map(raw);
    if (m == null) continue;
    final song = _songOf(m);
    if (song != null) out.add(song);
  }
  return out;
}

/// 歌手曲目总数：`req.data.totalNum`。
int parseSingerSongTotal(Object? json) {
  final data = _map(_map(_map(json)?['req'])?['data']);
  return _int(data?['totalNum']);
}

/// 歌手曲目：`req.data.songList[].songInfo`，字段与专辑曲目同一套。
List<MusicSong> parseSingerSongs(Object? json) {
  final data = _map(_map(_map(json)?['req'])?['data']);
  final out = <MusicSong>[];
  for (final raw in _list(data?['songList'])) {
    final info = _map(_map(raw)?['songInfo']);
    if (info == null) continue;
    final song = _songOf(info);
    if (song != null) out.add(song);
  }
  return out;
}

MusicSong? _songOf(Map<String, Object?> m) {
  final mid = _str(m['mid']).isEmpty ? _str(m['songmid']) : _str(m['mid']);
  final name = _str(m['name']).isEmpty ? _str(m['songname']) : _str(m['name']);
  if (mid.isEmpty || name.isEmpty) return null;
  // 曲目标识：老形状给 id，fcg_v8_toplist_cp 的真实响应只给 songid
  // （2026-11-12 实测 topid=26，50 首全是 songid/songmid/songname，没有 id）。
  // 少了这步回落，每首 id 都是 0 → localId 全撞成 'n0'：点哪首都在放队列
  // 最后一首，待播清单里也只剩那首错的。
  var songId = _int(m['id']);
  if (songId <= 0) songId = _int(m['songid']);
  final album = _map(m['album']);
  final albumMid = _str(album?['mid']).isEmpty
      ? _str(m['albummid'])
      : _str(album?['mid']);
  final albumName = _str(album?['name']).isEmpty
      ? _str(m['albumname'])
      : _str(album?['name']);
  final artist = _singerOf(m['singer']);
  final seconds = _int(m['interval']);
  var cover = qqAlbumCover(albumMid);
  if (cover.isEmpty) {
    final singers = _list(m['singer']);
    final firstSinger = singers.isNotEmpty ? _map(singers.first) : null;
    final singerMid = _str(firstSinger?['mid']);
    if (singerMid.isNotEmpty) {
      cover =
          'https://y.gtimg.cn/music/photo_new/T001R300x300M000$singerMid.jpg';
    }
  }
  return MusicSong(
    id: songId,
    name: name,
    artist: artist,
    album: albumName,
    cover: cover,
    seconds: seconds,
    source: MusicPlatform.qq,
    rid: qqRid(mid, name: name, artist: artist, seconds: seconds),
  );
}

String _singerOf(Object? raw) {
  final names = <String>[];
  for (final a in _list(raw)) {
    final m = _map(a);
    final n = _str(m?['name']);
    if (n.isNotEmpty) names.add(n);
  }
  return names.join(' / ');
}

/// 专辑封面（QQ 的图片 CDN 按尺寸分档，300 够用且比 500 小一半）。
String qqAlbumCover(String albumMid) => albumMid.isEmpty
    ? ''
    : 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg';

/// 一首 QQ 歌的 rid：把「mid + 歌名 + 歌手 + 时长」打包进 base64url。
///
/// 直连换链只要 mid（media_mid 由 QQ 详情接口现问）。歌名/歌手/时长是给 LX 的
/// tx 脚本用的：那类脚本靠 `name + singer` 去站内搜，只给 mid 它不认。
String qqRid(
  String mid, {
  String name = '',
  String artist = '',
  int seconds = 0,
}) {
  final raw = jsonEncode(<String, Object?>{
    'm': mid,
    'n': name,
    'a': artist,
    's': seconds,
  });
  final packed = base64Url.encode(utf8.encode(raw)).replaceAll('=', '');
  return 'qq:$packed';
}

/// 反解 [qqRid]；不是 QQ 标识或解不开返回 null。
QqTrack? qqTrackOf(String rid) {
  if (!rid.startsWith('qq:')) return null;
  final body = rid.substring(3).trim();
  if (body.isEmpty) return null;
  try {
    final rem = body.length % 4;
    final pad = rem == 0 ? '' : '=' * (4 - rem);
    final text = utf8.decode(base64Url.decode(body + pad));
    final m = _map(jsonDecode(text));
    if (m == null) return null;
    final mid = _str(m['m']);
    if (mid.isEmpty) return null;
    return QqTrack(
      mid: mid,
      name: _str(m['n']),
      artist: _str(m['a']),
      seconds: _int(m['s']),
    );
  } catch (_) {
    return null;
  }
}

/// [qqRid] 里装的那点信息。
class QqTrack {
  const QqTrack({
    required this.mid,
    this.name = '',
    this.artist = '',
    this.seconds = 0,
  });

  final String mid;
  final String name;
  final String artist;
  final int seconds;
}

String _secure(String url) =>
    url.startsWith('http://') ? url.replaceFirst('http://', 'https://') : url;

Map<String, Object?>? _map(Object? v) {
  if (v is Map<String, Object?>) return v;
  if (v is Map) return v.map((k, val) => MapEntry(k.toString(), val));
  return null;
}

List<Object?> _list(Object? v) => v is List ? v : const <Object?>[];

String _str(Object? v) => v == null ? '' : v.toString().trim();

int _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(_str(v)) ?? 0;
}
