import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/remote_catalog.dart';

/// 本地假网易云：按 path 回一份事先写好的 body，够钉住解析口径与请求契约。
///
/// 不起真网络也不 mock HttpClient —— 走 [HttpMusicClient] 的注入 base，接口
/// 与解析都是真的，出错的只可能是被测代码本身。
class _FakeServer {
  _FakeServer._(this._server) {
    _server.listen(_handle);
  }

  static Future<_FakeServer> start() async =>
      _FakeServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  /// path → JSON body。缺省给空对象，用来表达「这段回了但没数据」。
  final Map<String, Object?> json = <String, Object?>{};

  /// path → 原始文本，用来塞非 JSON 的脏 body。
  final Map<String, String> raw = <String, String>{};

  /// 这些 path 一律 500，用来模拟单个接口挂掉。
  final Set<String> failing = <String>{};

  /// 每个 path 最后一次收到的 query，锁「id 是怎么传的」。
  final Map<String, String> queryOf = <String, String>{};

  String? lastReferer;
  String? lastCookie;

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    queryOf[path] = req.uri.query;
    lastReferer = req.headers.value(HttpHeaders.refererHeader);
    lastCookie = req.headers.value(HttpHeaders.cookieHeader);

    final res = req.response;
    res.headers.contentType = ContentType.json;
    if (failing.contains(path)) {
      res.statusCode = HttpStatus.internalServerError;
      res.write('{"code":500}');
    } else if (raw.containsKey(path)) {
      res.write(raw[path]);
    } else {
      res.write(jsonEncode(json[path] ?? const <String, Object?>{}));
    }
    // 每条分支都必须 close：少一处客户端就一直等 body，最后走成 10 秒超时。
    await res.close();
  }
}

/// 只实现 [MusicClient] 的出口，用来验 [MusicFeed.songsOf] 把注入的 client
/// 传进去、并且不替调用方关掉它。
class _StubClient implements MusicClient {
  final List<int> asked = <int>[];
  bool closed = false;

  @override
  Future<List<MusicSong>> news() async => const <MusicSong>[];

  @override
  Future<List<MusicPlaylist>> playlists({String? cat}) async =>
      const <MusicPlaylist>[];

  @override
  Future<List<MusicPlaylist>> toplists() async => const <MusicPlaylist>[];

  @override
  MusicPlatform get platform => MusicPlatform.netease;

  /// 首页按平台取曲目走这条（三个平台的接口形状不同，但这一层的契约一样）。
  @override
  Future<List<MusicSong>> songsPage(
    MusicPlaylist playlist, {
    required int offset,
    int limit = 50,
  }) async => const <MusicSong>[];

  @override
  Future<List<MusicSong>> songs(MusicPlaylist playlist) async {
    asked.add(playlist.id);
    return const <MusicSong>[
      MusicSong(id: 1, name: '甲', artist: '乙', seconds: 60),
    ];
  }

  @override
  void close() => closed = true;
}

void main() {
  // flutter_test 默认把 HttpClient 换成一律回 400 的假实现，这里要真回环网络。
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
  });

  late _FakeServer server;
  late HttpMusicClient client;

  setUp(() async {
    MusicFeed.clearCache();
    server = await _FakeServer.start();
    client = HttpMusicClient(base: server.base);
  });

  tearDown(() async {
    MusicFeed.clearCache();
    client.close();
    await server.close();
  });

  group('接口解析', () {
    test('每日推荐：外层 picUrl 当封面，曲目信息从 song 里取', () async {
      server.json['/api/personalized/newsong'] = {
        'result': [
          {
            'picUrl': 'http://p1.music.126.net/cover.jpg',
            'name': '外层标题',
            'song': {
              'id': 1901371647,
              'name': '漠河舞厅·2022',
              'duration': 221000,
              'artists': [
                {'name': '柳爽'},
                {'name': '某'},
              ],
              'album': {'name': '漠河舞厅·2022'},
            },
          },
        ],
      };

      final songs = await client.news();

      expect(songs.length, 1);
      final s = songs.single;
      expect(s.id, 1901371647);
      expect(s.name, '漠河舞厅·2022'); // 内层名字优先，外层是编辑标题
      expect(s.artist, '柳爽 / 某'); // 多歌手用 " / " 拼
      expect(s.album, '漠河舞厅·2022');
      // 老接口（newsong）回 http，解析时统一升到 https（明文图 Android 9 起不显示）
      expect(s.cover, 'https://p1.music.126.net/cover.jpg');
      expect(s.seconds, 221); // 毫秒 ÷ 1000
      expect(s.lengthLabel, '3:41');
      expect(s.subtitle, '柳爽 / 某 · 漠河舞厅·2022');
    });

    test('副标题：专辑名与歌手同名时只留一份', () {
      const same = MusicSong(
        id: 1,
        name: '歌',
        artist: 'Wangzihui',
        album: 'wangzihui',
      );
      const onlyArtist = MusicSong(id: 2, name: '歌', artist: '尔灿');
      const onlyAlbum = MusicSong(id: 3, name: '歌', artist: '', album: 'END');
      const both = MusicSong(id: 4, name: '歌', artist: '尔灿', album: 'END');
      const none = MusicSong(id: 5, name: '歌', artist: '');

      expect(same.subtitle, 'Wangzihui'); // 大小写不同也算同名
      expect(onlyArtist.subtitle, '尔灿');
      expect(onlyAlbum.subtitle, 'END');
      expect(both.subtitle, '尔灿 · END');
      expect(none.subtitle, '');
    });

    test('推荐歌单：picUrl 当封面，copywriter 既当简介也当标签', () async {
      server.json['/api/personalized/playlist'] = {
        'result': [
          {
            'id': 10,
            'name': '深夜书房',
            'picUrl': 'http://p/10.jpg',
            'trackCount': 8,
            'copywriter': '睡前听点',
          },
        ],
      };

      final lists = await client.playlists();

      final pl = lists.single;
      expect(pl.id, 10);
      expect(pl.name, '深夜书房');
      expect(pl.cover, 'https://p/10.jpg');
      expect(pl.desc, '睡前听点');
      expect(pl.tag, '睡前听点'); // 推荐歌单没有 updateFrequency，用编辑那句话
      expect(pl.trackCount, 8);
      expect(pl.subtitle, '睡前听点 · 8 首');
    });

    test('分类歌单：走 /api/playlist/list，cat 进 query，playCount 原样落地', () async {
      server.json['/api/playlist/list'] = {
        'playlists': [
          {
            'id': 77,
            'name': '华语热歌',
            'coverImgUrl': 'http://p/77.jpg',
            'playCount': 1210987,
            'trackCount': 98,
            'description': '九十年代的回忆',
            'copywriter': null,
          },
        ],
      };

      final lists = await client.playlists(cat: '华语');

      // 分类名走 URL 编码，别直接比字符串。
      expect(
        Uri.splitQueryString(server.queryOf['/api/playlist/list']!)['cat'],
        '华语',
      );
      final pl = lists.single;
      expect(pl.id, 77);
      expect(pl.cover, 'https://p/77.jpg');
      expect(pl.playCount, 1210987);
      // 分类口没有 copywriter，简介要退回 description，否则卡片小标是空的。
      expect(pl.desc, '九十年代的回忆');
      expect(pl.tag, '');
      expect(formatPlayCount(pl.playCount), '121.1万');
    });

    test('分类名传「全部」或不传，仍走个性化推荐口', () async {
      server.json['/api/personalized/playlist'] = {
        'result': [
          {'id': 1, 'name': '推荐'},
        ],
      };

      expect((await client.playlists(cat: '全部')).single.id, 1);
      expect(server.queryOf.containsKey('/api/playlist/list'), isFalse);
    });

    test('播放量文案：万亿两位小数、边界值不四舍五入成上一档', () {
      expect(formatPlayCount(0), '0');
      expect(formatPlayCount(9999), '9999');
      expect(formatPlayCount(10000), '1.0万');
      expect(formatPlayCount(194906), '19.5万');
      expect(formatPlayCount(100000000), '1.0亿');
      expect(formatPlayCount(123456789), '1.2亿');
    });

    test('榜单：coverImgUrl 优先于 picUrl，updateFrequency 当标签，最多 8 个', () async {
      server.json['/api/toplist/detail'] = {
        'list': [
          for (var i = 0; i < 10; i++)
            {
              'id': i + 1,
              'name': '榜${i + 1}',
              'coverImgUrl': 'http://t/${i + 1}.jpg',
              'picUrl': 'http://t/${i + 1}-pic.jpg',
              'updateFrequency': '每天更新',
              'trackCount': 100,
            },
        ],
      };

      final tops = await client.toplists();

      // 接口给 65 个，界面是一排横滑，全排出来没人滑到底。
      expect(tops.length, 8);
      expect(tops.first.cover, 'http://t/1.jpg');
      expect(tops.first.tag, '每天更新');
      expect(tops.first.trackCount, 100);
      expect(tops.last.id, 8);
    });

    test('歌单详情：曲目是平字段，封面取 album.picUrl', () async {
      server.json['/api/v6/playlist/detail'] = {
        'playlist': {
          'tracks': [
            {
              'id': 7,
              'name': '起风了',
              'duration': 185000,
              'artists': [
                {'name': '买辣椒也用券'},
              ],
              'album': {'name': '起风了', 'picUrl': 'http://a/7.jpg'},
            },
          ],
        },
      };

      final songs = await client.playlistSongs(42);

      expect(server.queryOf['/api/v6/playlist/detail'], contains('id=42'));
      final s = songs.single;
      expect(s.id, 7);
      expect(s.name, '起风了');
      expect(s.artist, '买辣椒也用券');
      expect(s.album, '起风了');
      expect(s.cover, 'https://a/7.jpg');
      expect(s.seconds, 185);
      expect(s.lengthLabel, '3:05');
    });

    test('坏返回一律 MusicFeedException：非 JSON、空 body、HTTP 非 200', () async {
      server.raw['/api/personalized/playlist'] = '<html>502 Bad Gateway</html>';
      await expectLater(client.playlists(), throwsA(isA<MusicFeedException>()));

      server.raw['/api/personalized/newsong'] = '';
      await expectLater(client.news(), throwsA(isA<MusicFeedException>()));

      server.failing.add('/api/toplist/detail');
      await expectLater(
        client.toplists(),
        throwsA(
          isA<MusicFeedException>().having(
            (e) => e.message,
            'message',
            contains('HTTP 500'),
          ),
        ),
      );
    });
  });

  test('请求必须带 Referer + Cookie:os=pc —— 缺了真接口会回 code 400', () async {
    server.json['/api/personalized/newsong'] = {'result': <Object>[]};

    await client.news();

    expect(server.lastReferer, 'https://music.163.com/');
    expect(server.lastCookie, 'os=pc');
  });

  test('登录 cookie 追加在 os=pc 后面 —— 替换掉会连游客口径一起丢', () async {
    server.json['/api/personalized/newsong'] = {'result': <Object>[]};
    final authed = HttpMusicClient(base: server.base, cookie: 'MUSIC_U=abc123');

    await authed.news();
    authed.close();

    expect(server.lastCookie, 'os=pc; MUSIC_U=abc123');
  });

  test('缓存按账号区分：换号不会交出上一个人的推荐', () async {
    server.json['/api/personalized/newsong'] = {
      'result': [
        {
          'song': {'id': 1, 'name': '歌', 'duration': 60000},
        },
      ],
    };

    final mine = await MusicFeed.load(client: client, cookie: 'MUSIC_U=a');
    // 无 cookie 的便捷入口是游客口径，同样拿不到某个账号的个性化推荐。
    expect(MusicFeed.cached, isNull);
    expect(
      MusicFeed.cachedOf(MusicPlatform.netease, cookie: 'MUSIC_U=a'),
      same(mine),
    );
    // 游客与别的账号都拿不到：个性化缓存串号是最难解释的一类 bug。
    expect(MusicFeed.cachedOf(MusicPlatform.netease), isNull);
    expect(
      MusicFeed.cachedOf(MusicPlatform.netease, cookie: 'MUSIC_U=b'),
      isNull,
    );

    final other = await MusicFeed.load(client: client, cookie: 'MUSIC_U=b');
    expect(
      MusicFeed.cachedOf(MusicPlatform.netease, cookie: 'MUSIC_U=b'),
      same(other),
    );
    // 两个账号各留一份（缓存是多槽的，key 里带 cookie）：换号既不互相顶掉，
    // 也绝不会串号 —— 串号才是真 bug，顶掉只是少一次网络。
    expect(
      MusicFeed.cachedOf(MusicPlatform.netease, cookie: 'MUSIC_U=a'),
      same(mine),
    );
    expect(identical(mine, other), isFalse);
  });

  group('MusicFeed 的取数与缓存', () {
    test('三段各自取：新歌挂了不该把歌单和榜单一起拖下水', () async {
      server.failing.add('/api/personalized/newsong');
      server.json['/api/personalized/playlist'] = {
        'result': [
          {'id': 1, 'name': '歌单'},
        ],
      };
      server.json['/api/toplist/detail'] = {
        'list': [
          {'id': 2, 'name': '榜'},
        ],
      };

      final feed = await MusicFeed.load(client: client);

      expect(feed.news, isEmpty);
      expect(feed.playlists.length, 1);
      expect(feed.toplists.length, 1);
      expect(feed.isEmpty, isFalse);
      expect(feed.errors.length, 1);
      expect(feed.errors.single, startsWith('新歌：'));
    });

    test('取到内容才写进程缓存，空结果不顶掉上一份', () async {
      server.json['/api/personalized/newsong'] = {
        'result': [
          {
            'song': {'id': 1, 'name': '歌', 'duration': 60000},
          },
        ],
      };

      final first = await MusicFeed.load(client: client);
      expect(MusicFeed.cached, same(first));

      // 三个接口全挂：音乐模式的第一屏宁可留旧内容，也不要把缓存清成空。
      server.failing.addAll(const [
        '/api/personalized/newsong',
        '/api/personalized/playlist',
        '/api/toplist/detail',
      ]);
      final second = await MusicFeed.load(client: client);

      expect(second.isEmpty, isTrue);
      expect(second.errors.length, 3);
      expect(MusicFeed.cached, same(first));
    });

    test('songsOf 走注入的 client，且不替调用方关掉它', () async {
      final stub = _StubClient();

      const playlist = MusicPlaylist(id: 42, name: '深夜书房');
      final songs = await MusicFeed.songsOf(playlist, client: stub);

      expect(stub.asked, [42]);
      expect(stub.closed, isFalse);
      expect(songs.single.name, '甲');
    });
  });

  group('专辑 / 歌手曲目走对接口', () {
    test('kind=album 打 /api/album/<id>，取 album.songs[]', () async {
      // 真接口的形状：songs 挂在 album 里面，顶层没有（2026-11-03 实测）。
      server.json['/api/album/18909'] = {
        'code': 200,
        'album': {
          'name': 'Jay',
          'songs': [
            {
              'id': 1,
              'name': '可爱女人',
              'artists': [
                {'name': '周杰伦'},
              ],
              'album': {'name': 'Jay', 'picUrl': 'http://a/jay.jpg'},
              'duration': 269000,
            },
          ],
        },
      };

      const playlist = MusicPlaylist(id: 18909, name: 'Jay', kind: 'album');
      final songs = await client.songs(playlist);

      expect(server.queryOf.containsKey('/api/album/18909'), isTrue);
      expect(songs.single.name, '可爱女人');
      expect(songs.single.artist, '周杰伦');
      expect(songs.single.seconds, 269);
      expect(songs.single.playRid, 'wy:1');
    });

    test('kind=artist 打 /api/artist/<id>，取 hotSongs[]', () async {
      server.json['/api/artist/6452'] = {
        'hotSongs': [
          {
            'id': 2,
            'name': '七里香',
            'artists': [
              {'name': '周杰伦'},
            ],
            'album': {'name': '七里香', 'picUrl': 'http://a/q.jpg'},
            'duration': 299000,
          },
        ],
      };

      const playlist = MusicPlaylist(id: 6452, name: '周杰伦', kind: 'artist');
      final songs = await client.songs(playlist);

      expect(server.queryOf.containsKey('/api/artist/6452'), isTrue);
      expect(songs.single.name, '七里香');
      expect(songs.single.playRid, 'wy:2');
    });

    test('kind=playlist 走 v6 playlist/detail?id= —— 三套 id 空间别串', () async {
      server.json['/api/v6/playlist/detail'] = {
        'playlist': {
          'tracks': [
            {'id': 3, 'name': '甲'},
          ],
        },
      };

      const playlist = MusicPlaylist(id: 42, name: '深夜书房');
      final songs = await client.songs(playlist);

      expect(server.queryOf['/api/v6/playlist/detail'], contains('id=42'));
      expect(songs.single.name, '甲');
    });
  });

  group('MusicSong.toRemote', () {
    test('换成播放链路认的形状：单集、wy 源、时长进 trackSeconds', () {
      const song = MusicSong(
        id: 7,
        name: '起风了',
        artist: '买辣椒也用券',
        album: '起风了',
        cover: 'http://a/7.jpg',
        seconds: 185,
      );

      final rb = song.toRemote();

      expect(rb.id, '7');
      expect(rb.title, '起风了');
      expect(rb.artist, '买辣椒也用券');
      expect(rb.author, '起风了');
      expect(rb.cover, 'http://a/7.jpg');
      expect(rb.sourceId, RemoteBook.netease);
      expect(rb.episodeCount, 1);
      expect(rb.trackSeconds, 185);
      // 本地 id 前缀决定播放/收藏/历史走哪条链路，拼错就等于换了源。
      expect(rb.localId, 'w7');
    });
  });
}
