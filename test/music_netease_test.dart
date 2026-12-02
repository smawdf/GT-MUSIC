import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_netease.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';

/// 本地起一个假源站：搜索、详情、换链三条路径，行为按测试需要改。
class _FakeServer {
  _FakeServer(this._server) {
    _server.listen(_handle);
  }

  final HttpServer _server;
  int get port => _server.port;
  String get base => 'http://127.0.0.1:$port';

  /// 换链接口返回的 code（200 / 403 / 429 / 500…）。
  int musicCode = 200;

  /// 换链接口收到过的 quality，按顺序记下来，用来验证降级阶梯。
  final List<String> requestedQualities = [];

  /// 只有这些音质能取到链，其它一律 500 —— 模拟「这首没有 flac」。
  Set<String> availableQualities = {'master', 'atmos', 'flac', '320k', '128k'};

  /// 服务端**实际给**的档位。真接口不是「要什么给什么」：ikun 会自己降级，
  /// 回包里 `quality` 字段才是真话（实测请求 flac、只有 320k 母带的歌回 320k）。
  /// 设成非空即模拟这种降级。
  String? servedQuality;

  /// 详情接口收到的 query 与 Cookie，用来锁住「必须带 pc 标识」这条口径。
  String detailQuery = '';
  String detailCookie = '';

  /// 歌词接口返回的整行 LRC 与译文；接口被打过几次也记下来。
  String lyricBody = '[00:01.00]第一句\n[00:05.00]第二句';
  String lyricTrans = '[00:01.20]first line';

  /// 逐字 yrc / 逐字译文。真接口没有逐字的曲子这两条都是空串。
  String lyricYrc = '';
  String lyricYtlrc = '';
  int lyricHits = 0;

  /// 歌词接口收到的 query，用来锁住「必须打 v1 + yv=-1」这条口径。
  String lyricQuery = '';

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    req.response.headers.contentType = ContentType.json;
    if (path == '/api/search/get/web') {
      req.response.write(
        jsonEncode({
          'result': {
            'songCount': 2,
            'songs': [
              {
                'id': 1901371647,
                'name': '漠河舞厅·2022',
                'artists': [
                  {'name': '柳爽'},
                ],
                'album': {'id': 1, 'name': '漠河舞厅·2022'},
                'duration': 221000,
                'fee': 0,
              },
              {'id': 0, 'name': '坏数据'},
            ],
          },
        }),
      );
    } else if (path == '/api/song/detail/') {
      detailQuery = req.uri.query;
      detailCookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
      // 真接口只要缺 appver/os 就对任何 id 回空表（HTTP 还是 200），这里照抄。
      if (!detailQuery.contains('appver=2.0.2') ||
          !detailCookie.contains('os=pc')) {
        req.response.write(jsonEncode({'songs': <dynamic>[]}));
        return;
      }
      final ids = req.uri.queryParameters['ids'] ?? '[]';
      req.response.write(
        jsonEncode({
          'songs': [
            {
              'id': 1901371647,
              'album': {'picUrl': 'http://p1.music.126.net/cover.jpg'},
            },
            {'id': int.tryParse(ids), 'album': const <String, dynamic>{}},
          ],
        }),
      );
    } else if (path == '/api/song/lyric' || path == '/api/song/lyric/v1') {
      // 真接口回 {"lrc":{"lyric":"..."},"tlyric":{"lyric":"..."}}；
      // 没有词的曲子两者都是空串。缺 os=pc 时照旧回空（与详情接口同一条口径）。
      lyricHits++;
      lyricQuery = req.uri.query;
      if (!(req.uri.query).contains('os=pc')) {
        req.response.write(
          jsonEncode({
            'lrc': {'lyric': ''},
          }),
        );
        return;
      }
      req.response.write(
        jsonEncode({
          'lrc': {'lyric': lyricBody},
          'tlyric': {'lyric': lyricTrans},
          'yrc': {'lyric': lyricYrc},
          'ytlrc': {'lyric': lyricYtlrc},
        }),
      );
    } else if (path == '/music/url') {
      final body = jsonDecode(
        await utf8.decoder.bind(req).join(),
      ) as Map<String, dynamic>;
      final q = '${body['quality']}';
      requestedQualities.add(q);
      if (!availableQualities.contains(q)) {
        req.response.write(jsonEncode({'code': 500, 'message': '取链失败'}));
      } else if (musicCode != 200) {
        req.response.write(jsonEncode({'code': musicCode, 'message': '拒绝'}));
      } else {
        final served = (servedQuality ?? '').trim();
        final body = <String, dynamic>{
          'code': 200,
          // 空串 = 老接口不带这个字段，用来验证回落。
          'url': 'http://m801.test/${served.isEmpty ? q : served}.mp3',
        };
        if (served.isNotEmpty) body['quality'] = served;
        req.response.write(jsonEncode(body));
      }
    } else {
      req.response.statusCode = 404;
      req.response.write('{}');
    }
    await req.response.close();
  }
}

void main() {
  group('网易云返回解析', () {
    test('搜索结果：字段齐全时歌手用顿号拼、时长换算成秒', () {
      final song = NeteaseClient.parseSong({
        'id': 1901371647,
        'name': '漠河舞厅·2022',
        'artists': [
          {'name': '柳爽'},
        ],
        'album': {'name': '漠河舞厅·2022'},
        'duration': 221000,
        'fee': 0,
      });
      expect(song, isNotNull);
      expect(song!.id, 1901371647);
      expect(song.seconds, 221);
      expect(song.subtitle, '柳爽 · 漠河舞厅·2022');
    });

    test('多歌手按源站的 & 拼法清洗成顿号', () {
      final song = NeteaseClient.parseSong({
        'id': 1,
        'name': '合唱',
        'artists': [
          {'name': '甲'},
          {'name': '乙'},
        ],
        'duration': 0,
      });
      expect(song!.artist, '甲、乙');
      expect(song.seconds, 0);
    });

    test('id 不成立或没名字的一律丢弃，不做占位', () {
      expect(NeteaseClient.parseSong({'id': 0, 'name': 'x'}), isNull);
      expect(NeteaseClient.parseSong({'id': 'abc', 'name': 'x'}), isNull);
      expect(NeteaseClient.parseSong({'id': 5, 'name': '   '}), isNull);
    });
  });

  group('网易云客户端', () {
    late _FakeServer server;
    late NeteaseClient client;

    setUp(() async {
      server = _FakeServer(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      client = NeteaseClient(searchBase: server.base, apiBase: server.base);
    });

    tearDown(() async {
      client.dispose();
      await server.close();
    });

    test('搜歌：坏条目被丢掉，好的留下来', () async {
      final songs = await client.search('漠河舞厅');
      expect(songs.length, 1);
      expect(songs.single.name, '漠河舞厅·2022');
      expect(songs.single.artist, '柳爽');
    });

    test('空关键词不发请求', () async {
      expect(await client.search('   '), isEmpty);
    });

    test('批量封面：只认 http 地址', () async {
      final covers = await client.covers([1901371647, 2]);
      expect(covers[1901371647], 'http://p1.music.126.net/cover.jpg');
      expect(covers.containsKey(2), isFalse);
      // 不带 appver=2.0.2&os=pc，真接口对任何 id 都回空表 —— 锁住这两个参数。
      expect(server.detailQuery, contains('appver=2.0.2'));
      expect(server.detailCookie, contains('os=pc'));
    });

    test('换链：同一条歌第一次就拿 flac', () async {
      final url = await client.resolveUrl(1901371647);
      expect(url, 'http://m801.test/flac.mp3');
      expect(server.requestedQualities, ['flac']);
    });

    test('换链：选了母带就先要 master 参数，回报也是母带', () async {
      final link = await client.resolveUrlLink(
        1901371647,
        quality: MusicQuality.master,
      );
      expect(link.url, 'http://m801.test/master.mp3');
      expect(link.quality, MusicQuality.master);
      expect(server.requestedQualities, ['master']);
    });

    test('换链：选了全景声就要 atmos 参数，回报也是全景声', () async {
      final link = await client.resolveUrlLink(
        1901371647,
        quality: MusicQuality.atmos,
      );
      expect(link.url, 'http://m801.test/atmos.mp3');
      expect(link.quality, MusicQuality.atmos);
      expect(server.requestedQualities, ['atmos']);
    });

    test('换链：母带取不到就退无损，不会去试全景声', () async {
      // 全景声比无损大三倍还要下混，拿它垫背只会让退档更糟。
      server.availableQualities = {'flac', '320k', '128k'};
      final link = await client.resolveUrlLink(
        1901371647,
        quality: MusicQuality.master,
      );
      expect(link.quality, MusicQuality.flac);
      expect(server.requestedQualities, ['master', 'flac']);
    });

    test('换链：服务端降级时回报它真给的档，不是我们要的档', () async {
      // 真接口的口径：请求 master，上游只有 flac 就回 quality=flac。
      server.servedQuality = 'flac';
      final link = await client.resolveUrlLink(
        1901371647,
        quality: MusicQuality.master,
      );
      expect(link.url, 'http://m801.test/flac.mp3');
      expect(link.quality, MusicQuality.flac);
      expect(server.requestedQualities, ['master']);
    });

    test('换链：回包里没有 quality 字段就按请求档回报（老接口兼容）', () async {
      server.servedQuality = '';
      final link = await client.resolveUrlLink(
        1901371647,
        quality: MusicQuality.flac,
      );
      expect(link.quality, MusicQuality.flac);
    });

    test('换链：没有 flac 就往 320k 退，不是直接失败', () async {
      server.availableQualities = {'320k', '128k'};
      final url = await client.resolveUrl(1901371647);
      expect(url, 'http://m801.test/320k.mp3');
      expect(server.requestedQualities, ['flac', '320k']);
    });

    test('换链：全部档位都取不到才抛，错误种类是解析失败', () async {
      server.availableQualities = {};
      await expectLater(
        client.resolveUrl(1901371647),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.parse,
          ),
        ),
      );
      expect(server.requestedQualities, ['flac', '320k', '128k']);
    });

    test('换链：429 是风控，不降级再打一轮', () async {
      server.musicCode = 429;
      await expectLater(
        client.resolveUrl(1901371647),
        throwsA(
          isA<SourceException>()
              .having((e) => e.kind, 'kind', SourceErrorKind.riskControl)
              .having((e) => e.retryAfter, 'retryAfter', isNotNull),
        ),
      );
      expect(server.requestedQualities, ['flac']);
    });

    test('换链：一首歌 id 走 rid 前缀，才有资格被这条链路接手', () async {
      final spec = neteaseSourceSpec(client: client);
      expect(spec.accepts!(neteaseRid(1901371647)), isTrue);
      expect(spec.accepts!('1901371647'), isFalse);
      expect(spec.accepts!('331:1'), isFalse);
      final url = await spec.fetch(neteaseRid(1901371647));
      expect(url, startsWith('http://m801.test/'));
    });
  });

  group('单曲进库', () {
    test('一首歌 = 单集专辑，rid 带 wy: 前缀', () {
      final song = NeteaseClient.parseSong({
        'id': 1901371647,
        'name': '漠河舞厅·2022',
        'artists': [
          {'name': '柳爽'},
        ],
        'album': {'name': '漠河舞厅·2022'},
        'duration': 221000,
      })!;
      final book = neteaseBook(
        RemoteBook(
          id: '${song.id}',
          title: song.name,
          artist: song.artist,
          author: song.album,
          cover: 'http://p1.music.126.net/cover.jpg',
          desc: song.subtitle,
          categoryId: '',
          sourceId: RemoteBook.netease,
          episodeCount: 1,
          trackSeconds: song.seconds,
        ),
      );
      expect(book.total, 1);
      expect(book.episodes.length, 1);
      expect(book.episodes.single.rid, 'wy:1901371647');
      expect(book.episodes.single.duration, 221);
      expect(book.id, 'w1901371647');
      expect(neteaseIdOf(book.episodes.single.rid), 1901371647);
      expect(neteaseIdOf('1901371647'), isNull);
    });
  });

  group('接进调度器', () {
    test('只听 wy: 前缀，且没测过时权重是中性的 0.5', () {
      final router = SourceRouter(
        customSpecs: const <SourceSpec>[],
        extraSpecs: [neteaseSourceSpec(client: NeteaseClient())],
      );
      final spec = router.order().firstWhere((s) => s.id == kNeteaseSourceId);
      expect(spec.handles('wy:1901371647'), isTrue);
      expect(router.stat(kNeteaseSourceId).availability, 0.5);
      // 听书的纯数字 rid 一条链路都不认（customSpecs 空），不会误记到音乐账上。
      expect(router.order().where((s) => s.handles('1901371647')).length, 0);
    });
  });

  group('歌词', () {
    late _FakeServer server;
    late NeteaseClient client;

    setUp(() async {
      server = _FakeServer(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      client = NeteaseClient(searchBase: server.base, apiBase: server.base);
    });

    tearDown(() async {
      client.dispose();
      await server.close();
    });

    test('拿到整行 LRC 与译文，时间轴按毫秒对齐', () async {
      final lrc = await client.lyric(1901371647);
      expect(lrc.lines.length, 2);
      expect(lrc.lines.first.text, '第一句');
      expect(lrc.lines.first.at, const Duration(seconds: 1));
      // 译文时间戳 1.20s 与正文 1.00s 差 200ms —— 超过 80ms 的配对窗口，
      // 宁可不显示译文，也不把别的句子塞到这一行。
      expect(lrc.lines.first.translation, isNull);
      expect(lrc.indexAt(const Duration(milliseconds: 900)), -1);
      expect(lrc.indexAt(const Duration(milliseconds: 1000)), 0);
      expect(lrc.indexAt(const Duration(seconds: 9)), 1);
    });

    test('译文时间戳贴近正文时才挂上', () async {
      server.lyricBody = '[00:10.00]third line';
      server.lyricTrans = '[00:10.03]第三句';
      final lrc = await client.lyric(1901371647);
      expect(lrc.lines.single.translation, '第三句');
    });

    test('没有词的曲子回空表，不当异常', () async {
      server.lyricBody = '';
      server.lyricTrans = '';
      final lrc = await client.lyric(1901371647);
      expect(lrc.isEmpty, isTrue);
      expect(server.lyricHits, 1);
    });

    test('纯音乐占位句归一成空表', () async {
      server.lyricBody = '[00:00.00]纯音乐，请欣赏';
      final lrc = await client.lyric(1901371647);
      expect(lrc.isEmpty, isTrue);
    });

    test('共享入口按 id 缓存，同一首只打一次网络', () async {
      clearLyricCache();
      final a = await neteaseLyric(1901371647, client: client);
      final b = await neteaseLyric(1901371647, client: client);
      expect(server.lyricHits, 1);
      expect(identical(a, b), isTrue);
      clearLyricCache();
    });

    test('有逐字 yrc 就走逐字，并打 v1 接口把 yv/ytv 都要上', () async {
      server.lyricBody = '[00:01.00]fallback line';
      server.lyricYrc = '[1000,2000](1000,1000,0)Hello(2000,1000,0) world';
      server.lyricYtlrc = '[00:01.00]你好';
      final lrc = await client.lyric(1901371647);

      expect(lrc.hasWords, isTrue);
      expect(lrc.lines.single.text, 'Hello world');
      expect(lrc.lines.single.translation, '你好');
      expect(lrc.lines.single.glyphs.map((g) => g.ch).join(), 'Hello world');
      // 接口口径：v1 + cp=false + 逐字参数 yv/ytv
      expect(server.lyricQuery, contains('yv=-1'));
      expect(server.lyricQuery, contains('ytv=-1'));
      expect(server.lyricQuery, contains('cp=false'));
    });

    test('没有 yrc 的曲子回落整行 LRC，不因为没逐字就变空', () async {
      server.lyricYrc = '';
      final lrc = await client.lyric(1901371647);
      expect(lrc.isEmpty, isFalse);
      expect(lrc.hasWords, isFalse);
      expect(lrc.lines.first.text, '第一句');
    });

    test('听书的 rid 不是 wy: 前缀，neteaseIdOf 直接拦掉', () {
      expect(neteaseIdOf('1901371647'), isNull);
      expect(neteaseIdOf('k:12345'), isNull);
    });
  });
}
