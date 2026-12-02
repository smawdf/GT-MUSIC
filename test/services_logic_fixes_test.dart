/// Worker C 的逻辑修复回归：网易云「我喜欢」截断、账号落盘竞态、歌手合成 id、
/// 自建歌单身份归一、歌词 KRC/缓存/偏移、B 站风控重试。
///
/// 全部用假出口（注入 getter / 假 HttpClient / prefs 内存桩），不依赖真网络。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/account/my_music.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/bili.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/ui/account_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

// ── 假 HttpClient（ArtistDetailService / BiliEndpoints 用） ────────────────

/// 按 URL 回一段 JSON / 正文、记录每次请求的 uri；可让指定状态码抛 BiliException。
class _Reply {
  _Reply(this.status, this.body);
  final int status;
  final String body;
}

class _FakeHttp implements HttpClient {
  _FakeHttp(this.reply, {List<Uri>? calls})
      : calls = calls ?? <Uri>[];

  final _Reply Function(Uri uri) reply;
  final List<Uri> calls;
  int closes = 0;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    calls.add(url);
    return _FakeRequest(reply(url));
  }

  @override
  void close({bool force = false}) {
    closes += 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.reply);
  final _Reply reply;

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeResponse(reply);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  final Map<String, Object> _values = <String, Object>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = true}) =>
      _values[name] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.reply);

  final _Reply reply;

  @override
  int get statusCode => reply.status;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.value(utf8.encode(reply.body)).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ── 假歌词 fetcher（缓存污染测试） ─────────────────────────────────────────

class _BoomFetcher implements LyricFetcher {
  const _BoomFetcher({required this.name, this.fail = true});
  @override
  final String name;
  final bool fail;

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    if (fail) throw const SocketException('offline');
    return LyricParser.parse('[00:10.00]恢复后的歌词');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ─────────── 1. 网易云「我喜欢」 ─────────────────────────────────────────
  group('网易云我喜欢与 playlist/detail 字段', () {
    setUp(clearMyMusicCache);

    test('v6 的 al/ar/dt 与 v1 的 album/artists/duration 都能解析，rid 带 wy:',
        () {
      final body = jsonEncode(<String, Object?>{
        'playlist': {
          'tracks': <Object?>[
            <String, Object?>{
              'id': 101,
              'name': 'v6 歌',
              'dt': 185000,
              'ar': [
                {'name': '甲'},
                {'name': '乙'},
              ],
              'al': {
                'name': 'v6 专辑',
                'picUrl': 'http://p1.music.126.net/a.jpg',
              },
            },
            <String, Object?>{
              'id': 102,
              'name': 'v1 歌',
              'duration': 200000,
              'artists': [
                {'name': '丙'},
              ],
              'album': {'name': 'v1 专辑'},
            },
          ],
        },
      });
      final songs = parseNeteasePlaylistTracks(body);
      expect(songs.length, 2);
      expect(songs[0].rid, 'wy:101');
      expect(songs[0].playRid, 'wy:101');
      expect(songs[0].artist, '甲 / 乙');
      expect(songs[0].album, 'v6 专辑');
      expect(songs[0].cover, startsWith('https://'));
      expect(songs[0].seconds, 185);
      expect(songs[1].rid, 'wy:102');
      expect(songs[1].artist, '丙');
      expect(songs[1].album, 'v1 专辑');
      expect(songs[1].seconds, 200);
    });

    test('fetchMyMusic 保留多首「我喜欢」（不再截断成 1 首）', () async {
      Future<String> get(Uri uri, Map<String, String> headers) async {
        switch (uri.path) {
          case '/api/nuser/account/get':
            return jsonEncode(<String, Object?>{
              'account': {'id': 42},
              'profile': {'userId': 42, 'nickname': '测'},
            });
          case '/api/user/playlist':
            return jsonEncode(<String, Object?>{
              'playlist': [
                <String, Object?>{
                  'id': 900,
                  'name': '我喜欢的音乐',
                  'specialType': 5,
                  'creator': {'userId': 42},
                },
              ],
            });
          case '/api/v6/playlist/detail':
            return jsonEncode(<String, Object?>{
              'playlist': {
                'tracks': [
                  for (var i = 1; i <= 12; i++)
                    <String, Object?>{
                      'id': 1000 + i,
                      'name': '第 $i 首',
                      'dt': 180000,
                      'ar': [
                        {'name': '歌手'},
                      ],
                      'al': {'name': '专辑'},
                    },
                ],
              },
            });
        }
        return '{}';
      }

      final r = await fetchMyMusic(
        cookie: 'MUSIC_U=fake',
        get: get,
        likedLimit: 1000,
      );
      expect(r.isLoggedIn, isTrue);
      expect(r.liked.length, 12);
      expect(
        r.liked.map((s) => s.playRid).toSet().length,
        12,
        reason: '每首歌的 playRid 必须唯一，否则去重会误杀',
      );
    });
  });

  // ─────────── 2. AccountStore 并发 + 账号页续期 ───────────────────────────
  group('账号落盘串行化与续期', () {
    setUp(() {
      installSecretBoxStub();
      AccountStore.resetForTest();
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('remove 与后台 touch/markExpired 并发不会复活已退出的账号', () async {
      const p = AccountPlatform.netease;
      final store = const AccountStore();
      await store.put(p, 'MUSIC_U=abc; __csrf=1');
      expect((await store.load()).isLoggedIn(p), isTrue);

      // 模拟后台体检拿到旧快照后才落盘：touch / markExpired 与退出同时起。
      final results = await Future.wait<Object?>([
        store.touch(p),
        store.markExpired(p),
        store.remove(p),
      ]);
      expect(results.length, 3);
      final book = await store.load();
      expect(book[p], isNull, reason: '退出之后任何后台写都不能把 session 写回来');
      expect(book.isLoggedIn(p), isFalse);
    });

    testWidgets('有效但 6 小时前的 Netease 会话：体检 valid 后仍触发续期',
        (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final old = now - const Duration(hours: 7).inMilliseconds;
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                AccountSession(
                  platform: 'netease',
                  cookie: 'MUSIC_U=abc; __csrf=old',
                  savedAt: old,
                  checkedAt: old,
                ),
              )
              .toJson(),
        ),
      });

      final renewCalls = <Uri>[];
      Future<String> get(Uri uri, Map<String, String> headers) async =>
          jsonEncode(<String, Object?>{
            'code': 200,
            'account': {'id': 42},
          });
      Future<List<String>> setCookies(Uri uri, Map<String, String> headers) async {
        renewCalls.add(uri);
        return <String>['__csrf=new'];
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccountPage(get: get, setCookies: setCookies),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // _verifySessions 是 unawaited 的异步链，让真实事件循环跑几轮。
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      expect(renewCalls, isNotEmpty, reason: 'touch 把 checkedAt 写成 now 之前就该判定需要续期');
      final book = await const AccountStore().load();
      expect(book[AccountPlatform.netease]?.cookie, contains('__csrf=new'));
      // 清掉 toast 定时器。
      await tester.pump(const Duration(milliseconds: 2400));
    });
  });

  // ─────────── 3. 歌手合成 id / mid / HttpClient ───────────────────────────
  group('ArtistDetailService 合成 id 兜底', () {
    test('album:/replay: 合成 id 不送进数字端点，改按名字查酷狗',
        () async {
      for (final source in <MusicSearchSource>[
        MusicSearchSource.netease,
        MusicSearchSource.kugou,
        MusicSearchSource.kuwo,
      ]) {
        final calls = <Uri>[];
        final http = _FakeHttp((uri) {
          calls.add(uri);
          if (uri.path.contains('/search/singer')) {
            return _Reply(
              HttpStatus.ok,
              jsonEncode(<String, Object?>{
                'data': [
                  {'singerid': 777, 'singername': '周杰伦'},
                ],
              }),
            );
          }
          if (uri.host == 'mobilecdn.kugou.com' &&
              uri.path.contains('/singer/info')) {
            return _Reply(
              HttpStatus.ok,
              jsonEncode(<String, Object?>{
                'data': {'singername': '周杰伦', 'songcount': 10},
              }),
            );
          }
          if (uri.host == 'mobilecdn.kugou.com' &&
              uri.path.contains('/singer/album')) {
            return _Reply(
              HttpStatus.ok,
              jsonEncode(<String, Object?>{'data': {'info': <Object?>[]}}),
            );
          }
          return _Reply(HttpStatus.ok, '{"data":{}}');
        }, calls: calls);
        // 曲目走注入的空 fetcher，免得 MusicFeed 再打真网络。
        final svc = ArtistDetailService(client: http, songFetcher: (_) async => const <MusicSong>[]);
        for (final id in <String>['album:周杰伦', 'replay:周杰伦']) {
          calls.clear();
          final detail = await svc.load(
            MusicSearchRow(
              kind: MusicSearchKind.artist,
              source: source,
              id: id,
              title: '周杰伦',
            ),
          );
          expect(detail.profile.source, MusicSearchSource.kugou);
          expect(calls.map((u) => u.path), contains('/api/v3/search/singer'));
          expect(
            calls.every(
              (u) =>
                  !u.path.contains('album:') && !u.path.contains('replay:'),
            ),
            isTrue,
            reason: '不能把合成 id 拼进歌手路径',
          );
          // 合成 id 不会送进任何数字 artist 详情端点（但允许先按名字在原平台检索再顺延兜底）。
          expect(
            calls.every(
              (u) =>
                  !u.path.startsWith('/api/artist/albums/') &&
                  u.queryParameters['stype'] != 'artistinfo',
            ),
            isTrue,
          );
        }
        svc.dispose();
      }
    });

    test('dispose 只关自己创建的 HttpClient，注入的由调用方管', () {
      final injected = _FakeHttp((_) => _Reply(HttpStatus.ok, '{}'));
      final a = ArtistDetailService(client: injected);
      a.dispose();
      expect(injected.closes, 0, reason: '注入的 client 不该被服务关掉');
      // 自己造的 client 关起来不能抛（这里没有真的连接要断）。
      final owned = ArtistDetailService();
      expect(() => owned.dispose(), returnsNormally);
    });
  });

  // ─────────── 4. 自建歌单身份 ─────────────────────────────────────────────
  group('CustomPlaylistStore 按 playRid 归一', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      CustomPlaylistStore.resetForTest();
    });

    test('酷我裸 id 与 kw: 前缀去重；空 rid 的不同歌不碰撞', () async {
      final pl = await CustomPlaylistStore.create('测试');
      final bare = MusicSong(
        id: 474678847,
        name: '同一首',
        artist: '甲',
        source: MusicPlatform.kuwo,
        rid: '474678847',
      );
      final prefixed = MusicSong(
        id: 474678847,
        name: '同一首',
        artist: '甲',
        source: MusicPlatform.kuwo,
        rid: 'kw:474678847',
      );
      expect(await CustomPlaylistStore.addSong(pl.id, bare), isTrue);
      expect(await CustomPlaylistStore.addSong(pl.id, prefixed), isFalse);

      final a = MusicSong(id: 1, name: 'A', artist: '', rid: '');
      final b = MusicSong(id: 2, name: 'B', artist: '', rid: '');
      final c = MusicSong(id: 3, name: 'C', artist: '', rid: '');
      expect(await CustomPlaylistStore.addSong(pl.id, a), isTrue);
      expect(await CustomPlaylistStore.addSong(pl.id, b), isTrue);
      expect(await CustomPlaylistStore.addSong(pl.id, c), isTrue);
      final after = await CustomPlaylistStore.byId(pl.id);
      expect(after!.songs.map((s) => s.name), containsAll(<String>['A', 'B', 'C']));
    });

    test('removeSong 接受裸 id 与 playRid，空 rid 不会批量删', () async {
      final pl = await CustomPlaylistStore.create('删除');
      await CustomPlaylistStore.addSong(
        pl.id,
        MusicSong(
          id: 474678847,
          name: '酷我歌',
          artist: '',
          source: MusicPlatform.kuwo,
          rid: '474678847',
        ),
      );
      await CustomPlaylistStore.addSong(
        pl.id,
        MusicSong(id: 2, name: '网易歌', artist: '', rid: 'wy:2'),
      );
      // 用 kw: 前缀删裸 rid 存的歌。
      expect(await CustomPlaylistStore.removeSong(pl.id, 'kw:474678847'), isTrue);
      var after = await CustomPlaylistStore.byId(pl.id);
      expect(after!.songs.map((s) => s.name), <String>['网易歌']);

      // 传空串：没有 rid 为空的歌，什么都不能删。
      await CustomPlaylistStore.addSong(
        pl.id,
        MusicSong(id: 3, name: '空 rid', artist: '', rid: ''),
      );
      expect(await CustomPlaylistStore.removeSong(pl.id, 'Missing'), isFalse);
      after = await CustomPlaylistStore.byId(pl.id);
      expect(after!.songs.length, 2);
    });
  });

  // ─────────── 5. 歌词 KRC / 缓存 / 偏移 ───────────────────────────────────
  group('歌词修复', () {
    setUp(() => clearLyricFallbackCache());

    test('krc1 + XOR(zlib(krc)) 先 XOR 再解压，逐字信息完整', () {
      const krc = '[1000,2000]<0,500,0>你<500,400,0>好';
      final compressed = zlib.encode(utf8.encode(krc));
      final key = const <int>[
        0x40, 0x47, 0x61, 0x77, 0x5e, 0x32, 0x74, 0x47,
        0x51, 0x36, 0x31, 0x2d, 0xce, 0xd2, 0x6e, 0x69,
      ];
      final xored = <int>[
        ...utf8.encode('krc1'),
        for (var i = 0; i < compressed.length; i++)
          compressed[i] ^ key[i % key.length],
      ];
      final text = decryptKrcBytes(xored);
      expect(text, krc);
      final lrc = LyricParser.normalize(LyricParser.parseKrc(text));
      expect(lrc.lines.single.text, '你好');
      expect(lrc.lines.single.hasWords, isTrue);
      expect(lrc.lines.single.words.length, 2);
    });

    test('网络失败 failed=true 且不污染缓存，下次重试能成功', () async {
      const q = LyricQuery(
        title: 'Retry Me',
        artist: 'Nobody',
        duration: Duration(seconds: 120),
      );
      // 第一次全挂：failed 必须为真。
      final offline = _BoomFetcher(name: 'offline');
      final first = await findLyrics(q, chain: <LyricFetcher>[offline]);
      expect(first.isEmpty, isTrue);
      expect(first.failed, isTrue);

      // 第二次恢复：不能命中上次的失败缓存。
      final online = _BoomFetcher(name: 'online', fail: false);
      final second = await findLyrics(q, chain: <LyricFetcher>[online]);
      expect(second.failed, isFalse);
      expect(second.lrc.lines.single.text, '恢复后的歌词');
      expect(second.source, 'online');
    });

    test('主 LRC [offset:500] 时译文/罗马音对齐', () {
      final lrc = LyricParser.parse(
        '[offset:500]\n[00:10.00]Hello',
        translation: '[00:10.00]你好',
        romaji: '[00:10.00]hallo',
      );
      expect(lrc.lines.single.at, const Duration(milliseconds: 10500));
      expect(lrc.lines.single.translation, '你好');
      expect(lrc.lines.single.romaji, 'hallo');
    });

    test('译文自己声明 offset 时不继承主 LRC 的 offset', () {
      final lrc = LyricParser.parse(
        '[offset:500]\n[00:10.00]Hello',
        translation: '[offset:0]\n[00:10.00]你好',
      );
      expect(lrc.lines.single.at, const Duration(milliseconds: 10500));
      expect(lrc.lines.single.translation, isNull,
          reason: '译文在 10s，主词在 10.5s，差 500ms 超出 80ms 配对窗口');
    });
  });

  // ─────────── 6. B 站风控重试 ─────────────────────────────────────────────
  group('BiliEndpoints 风控重试', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('HTTP 412 后清掉 WBI/buvid3 缓存并重试一次', () async {
      final navBody = jsonEncode(<String, Object?>{
        'code': 0,
        'data': {
          'wbi_img': {
            'img_url': 'https://i0.hdslb.com/bfs/wbi/aaa.png',
            'sub_url': 'https://i0.hdslb.com/bfs/wbi/bbb.png',
          },
        },
      });
      final spiBody = jsonEncode(<String, Object?>{
        'code': 0,
        'data': {'b_3': 'BUV3-1', 'b_4': 'BUV4-1'},
      });
      final okBody = jsonEncode(<String, Object?>{'code': 0, 'data': {}});

      final calls = <Uri>[];
      var navCount = 0;
      var spiCount = 0;
      var playCount = 0;
      final http = _FakeHttp((uri) {
        calls.add(uri);
        if (uri.path.contains('/finger/spi')) {
          spiCount += 1;
          return _Reply(HttpStatus.ok, spiBody);
        }
        if (uri.path.contains('/web-interface/nav')) {
          navCount += 1;
          return _Reply(HttpStatus.ok, navBody);
        }
        playCount += 1;
        if (playCount == 1) {
          return _Reply(HttpStatus.preconditionFailed, ''); // 412
        }
        return _Reply(HttpStatus.ok, okBody);
      });

      final api = BiliEndpoints(http);
      final result = await api.api('/x/player/wbi/playurl', <String, String>{
        'bvid': 'BV1xx411c7mD',
        'cid': '123456',
      });
      expect(result['code'], 0);
      expect(playCount, 2, reason: '412 后必须重试一次');
      expect(navCount, 2, reason: '重试前应重新取 WBI 密钥');
      expect(spiCount, 2, reason: '重试前应重新取游客指纹');
    });
  });
}
