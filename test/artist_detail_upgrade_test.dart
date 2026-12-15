/// Stage 1 艺术家数据层升级回归：排序、服务端 order、原地换源、跨端相似艺人。
///
/// 全部走假 HttpClient / 注入 getter，不打真实网络。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_kugou.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_qq.dart';
import 'package:gt_listen/music_search_rows.dart';

class _Reply {
  const _Reply(this.status, this.body);

  final int status;
  final String body;
}

typedef _Responder = _Reply Function(Uri uri);

class _FakeHttp implements HttpClient {
  _FakeHttp(this._responder, {List<Uri>? calls}) : calls = calls ?? <Uri>[];

  final _Responder _responder;
  final List<Uri> calls;
  int closes = 0;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    calls.add(url);
    return _FakeRequest(_responder(url));
  }

  @override
  void close({bool force = false}) => closes++;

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
  }) => Stream<List<int>>.value(utf8.encode(reply.body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

_Reply _ok(Object? body) => _Reply(HttpStatus.ok, jsonEncode(body));

String _payloadOf(Uri uri) {
  final data = uri.queryParameters['data'];
  if (data == null || data.isEmpty) return '';
  return Uri.decodeQueryComponent(data);
}

MusicSong _song(int id, String name, String album) =>
    MusicSong(id: id, name: name, artist: '测试歌手', album: album);

void main() {
  // flutter_test 的默认 HttpOverrides 会让真实 HttpClient 一律回 400；
  // 本文件全部用假实现，这里与 music_feed_test.dart 一样关掉它。
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
  });

  group('纯排序工具', () {
    test('normalizeReleaseDate 去空白并统一分隔符', () {
      expect(normalizeReleaseDate(' 2026-03-26 '), '2026.03.26');
      expect(normalizeReleaseDate('2026/03/26'), '2026.03.26');
      expect(normalizeReleaseDate('2026.03.26'), '2026.03.26');
      expect(normalizeReleaseDate('   '), '');
    });

    test('pickLatestRelease 归一化后再比较：QQ 的横杠日期不会输给点号日期', () {
      // 修复前按字面量比较：'-' (45) < '.' (46)，2025.12.31 会「赢」2026-10-01。
      final albums = <ArtistAlbum>[
        const ArtistAlbum(id: 1, name: '新专辑', date: '2026-10-01'),
        const ArtistAlbum(id: 2, name: '旧专辑', date: '2025.12.31'),
      ];
      expect(pickLatestRelease(albums)?.name, '新专辑');
      // 全是空日期时退回第一张（源站顺序），不硬造日期。
      expect(
        pickLatestRelease(const <ArtistAlbum>[
          ArtistAlbum(id: 3, name: '甲'),
          ArtistAlbum(id: 4, name: '乙'),
        ])?.name,
        '甲',
      );
      expect(pickLatestRelease(const <ArtistAlbum>[]), isNull);
    });

    test('sortArtistAlbums：hot 保序，latest 降序、无日期垫底且同日稳定', () {
      final albums = <ArtistAlbum>[
        const ArtistAlbum(id: 1, name: '旧', date: '2025-01-02'),
        const ArtistAlbum(id: 2, name: '无日期'),
        const ArtistAlbum(id: 3, name: '新', date: '2026/03/26'),
        const ArtistAlbum(id: 4, name: '同日甲', date: '2026.03.26'),
        const ArtistAlbum(id: 5, name: '同日乙', date: '2026.03.26'),
      ];
      expect(
        sortArtistAlbums(albums, ArtistSort.hot).map((a) => a.id),
        orderedEquals(<int>[1, 2, 3, 4, 5]),
      );
      expect(
        sortArtistAlbums(albums, ArtistSort.latest).map((a) => a.id),
        orderedEquals(<int>[3, 4, 5, 1, 2]),
      );
      // hot 返回的是新列表，改它不能动到入参。
      final hot = sortArtistAlbums(albums, ArtistSort.hot);
      hot.clear();
      expect(albums, hasLength(5));
    });

    test('isArtistSingleOrEp 只认 1~3 首', () {
      for (final n in <int>[1, 2, 3]) {
        expect(
          isArtistSingleOrEp(ArtistAlbum(id: n, name: 'x', trackCount: n)),
          isTrue,
        );
      }
      for (final n in <int>[0, 4, 12]) {
        expect(
          isArtistSingleOrEp(ArtistAlbum(id: n, name: 'x', trackCount: n)),
          isFalse,
        );
      }
    });

    test('sortArtistSongsByDateFallback 按专辑日期排，未匹配的留在末尾', () {
      final songs = <MusicSong>[
        _song(1, '未匹配一', '未知专辑一'),
        _song(2, '旧', '旧专辑'),
        _song(3, '新', ' 新专辑 '),
        _song(4, '未匹配二', '未知专辑二'),
      ];
      final albums = <ArtistAlbum>[
        const ArtistAlbum(id: 1, name: '旧专辑', date: '2025-01-02'),
        const ArtistAlbum(id: 2, name: '新专辑', date: '2026/03/26'),
        // 重名取最新那张。
        const ArtistAlbum(id: 3, name: '旧专辑', date: '2026-04-01'),
      ];
      expect(
        sortArtistSongsByDateFallback(songs, albums).map((s) => s.id),
        orderedEquals(<int>[2, 3, 1, 4]),
      );
    });
  });

  group('songsBySort', () {
    test('网易云 latest 把 order=time 送到服务端', () async {
      final calls = <Uri>[];
      final http = _FakeHttp((uri) {
        calls.add(uri);
        return _ok(<String, Object?>{
          'songs': <Object?>[
            <String, Object?>{'id': 9, 'name': '新歌', 'dt': 1000},
          ],
        });
      });
      final svc = ArtistDetailService(client: http);
      final rows = await svc.songsBySort(
        const ArtistProfile(
          id: '6452',
          source: MusicSearchSource.netease,
          name: '周杰伦',
        ),
        sort: ArtistSort.latest,
        offset: 50,
      );
      expect(rows.single.name, '新歌');
      expect(calls.single.path, startsWith('/api/v1/artist/songs'));
      final rawPath = calls.single.path.replaceFirst(
        '/api/v1/artist/songs%3F',
        '/api/v1/artist/songs?',
      );
      final query = Uri.parse('https://music.163.com$rawPath').queryParameters;
      expect(query['order'], 'time');
      expect(query['offset'], '50');
    });

    test('QQ singerSongs order=0 与默认 1 都进 musicu 的 JSON payload', () async {
      final payloads = <Object?>[];
      final client = QqMusicClient(
        getter: (uri, headers) async {
          payloads.add(jsonDecode(_payloadOf(uri)));
          return jsonEncode(<String, Object?>{
            'req': <String, Object?>{
              'data': <String, Object?>{'totalNum': 0, 'songList': <Object?>[]},
            },
          });
        },
      );
      await client.singerSongs('mid-x', order: 0);
      await client.singerSongs('mid-x');
      await client.songsPage(
        MusicPlaylist(
          id: 0,
          mid: 'mid-x',
          name: 'x',
          source: MusicPlatform.qq,
          kind: 'artist',
        ),
        offset: 0,
        order: 'time',
      );
      Object? paramOf(Object? payload) =>
          (payload as Map)['req']['param']['order'];
      expect(payloads.map(paramOf), orderedEquals(<int>[0, 1, 0]));

      final playlist = MusicPlaylist(
        id: 0,
        mid: 'mid-x',
        name: 'x',
        source: MusicPlatform.qq,
        kind: 'artist',
      );
      final seen = <Uri>[];
      final qq = QqMusicClient(
        getter: (uri, headers) async {
          seen.add(uri);
          return '{}';
        },
      );
      // 同时验 MusicFeed 的具名分发确实把 order 传到了 QQ 客户端。
      await MusicFeed.songsPage(playlist, offset: 0, client: qq, order: 'time');
      expect(
        (jsonDecode(_payloadOf(seen.single)) as Map)['req']['param']['order'],
        0,
      );
    });

    test('酷狗 songsPage order=time 发 sorttype=1，默认发 2', () async {
      final uris = <Uri>[];
      final client = KugouMusicClient(
        getter: (uri, headers) async {
          uris.add(uri);
          return '{"data":{"info":[]}}';
        },
      );
      final playlist = MusicPlaylist(
        id: 42,
        name: 'x',
        source: MusicPlatform.kugou,
        kind: 'artist',
      );
      await client.songsPage(playlist, offset: 0, order: 'time');
      await client.songsPage(playlist, offset: 0);
      await MusicFeed.songsPage(
        playlist,
        offset: 0,
        client: client,
        order: 'time',
      );
      expect(
        uris.map((u) => u.queryParameters['sorttype']),
        orderedEquals(<String>['1', '2', '1']),
      );
    });

    test('酷我 latest 用专辑日期在客户端兜底，order 不进 URL', () async {
      final calls = <Uri>[];
      final http = _FakeHttp((uri) {
        calls.add(uri);
        return _ok(<String, Object?>{
          'musiclist': <Object?>[
            <String, Object?>{'name': '旧歌', 'id': 1, 'album': '旧专辑'},
            <String, Object?>{'name': '新歌', 'id': 2, 'album': '新专辑'},
          ],
        });
      });
      final svc = ArtistDetailService(client: http);
      final rows = await svc.songsBySort(
        const ArtistProfile(
          id: '88',
          source: MusicSearchSource.kuwo,
          name: '测试歌手',
        ),
        sort: ArtistSort.latest,
        offset: 0,
        albums: const <ArtistAlbum>[
          ArtistAlbum(id: 1, name: '旧专辑', date: '2025-01-01'),
          ArtistAlbum(id: 2, name: '新专辑', date: '2026-03-26'),
        ],
      );
      expect(rows.map((s) => s.name), orderedEquals(<String>['新歌', '旧歌']));
      final songCall = calls.firstWhere(
        (u) => u.queryParameters['stype'] == 'artist2music',
      );
      expect(songCall.queryParameters['order'], isNull);
    });

    test('sortedSongsFetcher 优先于其它路径', () async {
      var seen = 0;
      final svc = ArtistDetailService(
        client: _FakeHttp((_) => _ok(const <String, Object?>{})),
        sortedSongsFetcher: (profile, sort, offset) async {
          seen++;
          expect(sort, ArtistSort.latest);
          return <MusicSong>[_song(1, '注入', 'x')];
        },
      );
      final rows = await svc.songsBySort(
        const ArtistProfile(
          id: '1',
          source: MusicSearchSource.netease,
          name: 'x',
        ),
        sort: ArtistSort.latest,
        offset: 0,
      );
      expect(rows.single.name, '注入');
      expect(seen, 1);
    });
  });

  group('findArtistOnSource / switchSource', () {
    test('switchableSources 正好是四家可换的平台', () {
      expect(
        ArtistDetailService.switchableSources,
        orderedEquals(<MusicSearchSource>[
          MusicSearchSource.netease,
          MusicSearchSource.qq,
          MusicSearchSource.kugou,
          MusicSearchSource.kuwo,
        ]),
      );
    });

    test('Netease 精确名优先，命中后 load 出详情', () async {
      final http = _FakeHttp((uri) {
        if (uri.path == '/api/search/get/web') {
          return _ok(<String, Object?>{
            'result': <String, Object?>{
              'artists': <Object?>[
                <String, Object?>{
                  'id': 111,
                  'name': '同名翻唱',
                  'picUrl': 'http://p/1.jpg',
                },
                <String, Object?>{
                  'id': 6452,
                  'name': '周杰伦',
                  'picUrl': 'http://p/2.jpg',
                },
              ],
            },
          });
        }
        if (uri.path.contains('/api/artist/albums/')) {
          return _ok(<String, Object?>{
            'artist': <String, Object?>{'name': '周杰伦', 'musicSize': 7},
            'hotAlbums': <Object?>[],
          });
        }
        if (uri.path == '/api/simi/artist') {
          return _ok(<String, Object?>{'artists': <Object?>[]});
        }
        return _ok(<String, Object?>{'songs': <Object?>[]});
      });
      final svc = ArtistDetailService(
        client: http,
        songFetcher: (_) async => const <MusicSong>[],
      );
      final hit = await svc.findArtistOnSource(
        ' 周杰伦 ',
        MusicSearchSource.netease,
      );
      expect(hit?.id, '6452');
      expect(hit?.cover, 'https://p/2.jpg');
      final detail = await svc.switchSource('周杰伦', MusicSearchSource.netease);
      expect(detail.profile.id, '6452');
      expect(detail.profile.name, '周杰伦');
      expect(http.calls.any((u) => u.path == '/api/search/get/web'), isTrue);
    });

    test('QQ 返回 singerMid 且 mid/id 一致', () async {
      final http = _FakeHttp(
        (uri) => _ok(<String, Object?>{
          'data': <String, Object?>{
            'singer': <String, Object?>{
              'itemlist': <Object?>[
                <String, Object?>{'mid': 'wrong', 'name': '别的歌手'},
                <String, Object?>{
                  'mid': 'exact-mid',
                  'name': '周杰伦',
                  'pic': 'http://q/1.jpg',
                },
              ],
            },
          },
        }),
      );
      final svc = ArtistDetailService(client: http);
      final hit = await svc.findArtistOnSource('周杰伦', MusicSearchSource.qq);
      expect(hit?.id, 'exact-mid');
      expect(hit?.mid, 'exact-mid');
      expect(hit?.cover, 'https://q/1.jpg');
      expect(http.calls.single.host, 'c.y.qq.com');
      expect(http.calls.single.queryParameters['key'], '周杰伦');
    });

    test('Kugou 走 singer 搜索并返回数字 id', () async {
      final http = _FakeHttp((uri) {
        if (uri.path.contains('/search/singer')) {
          return _ok(<String, Object?>{
            'data': <Object?>[
              <String, Object?>{'singerid': 1, 'singername': '相似'},
              <String, Object?>{'singerid': 777, 'singername': '周杰伦'},
            ],
          });
        }
        return _ok(<String, Object?>{'data': <String, Object?>{}});
      });
      final svc = ArtistDetailService(
        client: http,
        songFetcher: (_) async => const <MusicSong>[],
      );
      final hit = await svc.findArtistOnSource('周杰伦', MusicSearchSource.kugou);
      expect(hit?.id, '777');
      expect(
        http.calls.single.queryParameters['pagesize'],
        '5',
        reason: '要取几条才能优先精确匹配',
      );
      final detail = await svc.switchSource('周杰伦', MusicSearchSource.kugou);
      expect(detail.profile.id, '777');
      expect(detail.profile.name, '周杰伦');
    });

    test('Kuwo 解析 JS 字面量 abslist，switchSource 能 load', () async {
      final http = _FakeHttp((uri) {
        if (uri.path == '/r.s' && uri.queryParameters['ft'] == 'artist') {
          return _Reply(
            HttpStatus.ok,
            "{'abslist':[{'ARTISTID':'2','ARTIST':'别人'},"
            "{'ARTISTID':'99','ARTIST':'周杰伦','hts_img':'http://k/1.jpg'}]}",
          );
        }
        if (uri.queryParameters['stype'] == 'artistinfo') {
          return _Reply(HttpStatus.ok, "{'name':'周杰伦','songnum':3}");
        }
        if (uri.queryParameters['stype'] == 'albumlist') {
          return _Reply(HttpStatus.ok, "{'albumlist':[]}");
        }
        return _ok(<String, Object?>{'musiclist': <Object?>[]});
      });
      final svc = ArtistDetailService(
        client: http,
        songFetcher: (_) async => const <MusicSong>[],
      );
      final hit = await svc.findArtistOnSource('周杰伦', MusicSearchSource.kuwo);
      expect(hit?.id, '99');
      expect(hit?.cover, 'https://k/1.jpg');
      final detail = await svc.switchSource('周杰伦', MusicSearchSource.kuwo);
      expect(detail.profile.source, MusicSearchSource.kuwo);
      expect(detail.profile.id, '99');
    });

    test('空白名 / 未命中 / 不支持的源都回 null 或抛 ArtistUnavailable', () async {
      final http = _FakeHttp((uri) => _ok(<String, Object?>{}));
      final svc = ArtistDetailService(client: http);
      expect(
        await svc.findArtistOnSource('  ', MusicSearchSource.netease),
        isNull,
      );
      expect(
        await svc.findArtistOnSource('没人', MusicSearchSource.migu),
        isNull,
      );
      expect(
        await svc.findArtistOnSource('没人', MusicSearchSource.netease),
        isNull,
      );
      await expectLater(
        svc.switchSource('没人', MusicSearchSource.netease),
        throwsA(isA<ArtistUnavailable>()),
      );
    });

    test('artistFinder 注入口优先于 HTTP', () async {
      final http = _FakeHttp((_) => _ok(const <String, Object?>{}));
      final svc = ArtistDetailService(
        client: http,
        artistFinder: (name, target) async => MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: target,
          id: 'injected',
          title: name,
        ),
      );
      final hit = await svc.findArtistOnSource('X', MusicSearchSource.qq);
      expect(hit?.id, 'injected');
      expect(http.calls, isEmpty);
    });
  });

  group('loadSimilar', () {
    test('QQ / 酷狗：静默解析网易云同名歌手后取 /api/simi/artist', () async {
      for (final source in <MusicSearchSource>[
        MusicSearchSource.qq,
        MusicSearchSource.kugou,
      ]) {
        final calls = <Uri>[];
        final http = _FakeHttp((uri) {
          calls.add(uri);
          if (uri.path == '/api/search/get/web') {
            return _ok(<String, Object?>{
              'result': <String, Object?>{
                'artists': <Object?>[
                  <String, Object?>{'id': 6452, 'name': '周杰伦'},
                ],
              },
            });
          }
          return _ok(<String, Object?>{
            'artists': <Object?>[
              <String, Object?>{'id': 1, 'name': '类似歌手'},
            ],
          });
        });
        final svc = ArtistDetailService(client: http);
        final rows = await svc.loadSimilar(
          ArtistProfile(id: 'x', source: source, name: '周杰伦'),
        );
        expect(rows.single.name, '类似歌手');
        expect(rows.single.source, 'wy');
        expect(
          calls.map((u) => u.path),
          orderedEquals(<String>['/api/search/get/web', '/api/simi/artist']),
        );
      }
    });

    test('网络错误 404 静默回空表，不抛出', () async {
      final http = _FakeHttp((_) => _Reply(HttpStatus.notFound, 'not found'));
      final svc = ArtistDetailService(client: http);
      await expectLater(
        svc.loadSimilar(
          const ArtistProfile(
            id: '6452',
            source: MusicSearchSource.netease,
            name: '周杰伦',
          ),
        ),
        completion(isEmpty),
      );
    });

    test('simFetcher 出错也静默回空表', () async {
      final svc = ArtistDetailService(
        client: _FakeHttp((_) => _ok(const <String, Object?>{})),
        similarFetcher: (_) async => throw const SocketException('offline'),
      );
      await expectLater(
        svc.loadSimilar(
          const ArtistProfile(
            id: '1',
            source: MusicSearchSource.netease,
            name: 'x',
          ),
        ),
        completion(isEmpty),
      );
    });
  });

  group('平台元数据补齐', () {
    test('酷我 artistinfo 用 musicnum 而不是 songnum', () async {
      final http = _FakeHttp((uri) {
        if (uri.queryParameters['stype'] == 'artistinfo') {
          return _Reply(
            HttpStatus.ok,
            "{'name':'测试歌手','musicnum':'1705','songnum':0}",
          );
        }
        if (uri.queryParameters['stype'] == 'albumlist') {
          return _Reply(HttpStatus.ok, "{'albumlist':[]}");
        }
        return _ok(<String, Object?>{'musiclist': <Object?>[]});
      });
      final svc = ArtistDetailService(
        client: http,
        songFetcher: (_) async => const <MusicSong>[],
      );
      final detail = await svc.load(
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.kuwo,
          id: '99',
          title: '测试歌手',
        ),
      );
      expect(detail.profile.songCount, 1705);
    });

    test('酷我 musicnum/songnum 都缺时用曲目数兜底', () async {
      final http = _FakeHttp((uri) {
        if (uri.queryParameters['stype'] == 'artistinfo') {
          return _Reply(HttpStatus.ok, "{'name':'测试歌手'}");
        }
        if (uri.queryParameters['stype'] == 'albumlist') {
          return _Reply(HttpStatus.ok, "{'albumlist':[]}");
        }
        return _ok(<String, Object?>{
          'musiclist': <Object?>[
            <String, Object?>{'name': '歌一', 'id': 1, 'album': 'x'},
          ],
        });
      });
      final svc = ArtistDetailService(client: http);
      final detail = await svc.load(
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.kuwo,
          id: '7',
          title: '测试歌手',
        ),
      );
      expect(detail.profile.songCount, 1);
    });

    test('咪咕歌手档案解析 resource[0]', () {
      final p = parseMiguArtistProfile(<String, Object?>{
        'resource': <Object?>[
          <String, Object?>{
            'singer': '周杰伦',
            'summary': '华语歌手',
            'imgs': <Object?>[<String, Object?>{'img': '//p/1.jpg'}],
          },
        ],
      });
      expect(p.name, '周杰伦');
      expect(p.desc, '华语歌手');
      expect(p.cover, isNotEmpty);
      expect(
        parseMiguArtistProfile(<String, Object?>{'resource': <Object?>[]}).name,
        '',
      );
    });

    test('咪咕热门曲目解析 data.songItems[] 的 rid / 时长 / 封面', () {
      final songs = parseMiguArtistSongs(<String, Object?>{
        'data': <String, Object?>{
          'songItems': <Object?>[
            <String, Object?>{
              'songId': '1143501713',
              'contentId': '600927015009001083',
              'copyrightId': '69075000319',
              'songName': '即兴曲',
              'singer': '周杰伦',
              'album': '即兴曲',
              'albumImgs': <Object?>[
                <String, Object?>{'img': '/data/oss/a.webp'},
              ],
              'duration': 210,
            },
            <String, Object?>{
              'songName': '无 contentId',
              'singer': '周杰伦',
            },
          ],
        },
      });
      expect(songs, hasLength(1));
      expect(songs.single.source, MusicPlatform.migu);
      expect(songs.single.rid, 'mg:600927015009001083:69075000319');
      expect(songs.single.seconds, 210);
      expect(songs.single.cover, contains('a.webp'));
    });

    test('咪咕歌手专辑解析按歌手过滤，空则保留全部', () {
      final root = <String, Object?>{
        'albumResultData': <String, Object?>{
          'result': <Object?>[
            <String, Object?>{
              'albumId': '1',
              'name': '甲',
              'singer': '周杰伦',
              'totalCount': '10',
              'publishDate': '2025-01-02',
            },
            <String, Object?>{
              'albumId': '2',
              'name': '乙',
              'singer': '别人',
              'totalCount': '3',
              'publishDate': '2026-03-04',
            },
          ],
        },
      };
      final filtered = parseMiguArtistAlbums(root, name: '周杰伦');
      expect(filtered.map((a) => a.name), orderedEquals(<String>['甲']));
      expect(filtered.single.date, '2025.01.02');
      final all = parseMiguArtistAlbums(root, name: '没人');
      expect(all, hasLength(2));
    });

    test('咪咕歌手原生加载：档案 + 曲目 + 专辑', () async {
      final http = _FakeHttp((uri) {
        if (uri.path.contains('resourceinfo.do')) {
          return _ok(<String, Object?>{
            'resource': <Object?>[
              <String, Object?>{
                'singer': '周杰伦',
                'miguSingerPicItems': <Object?>[
                  <String, Object?>{'img': '//p/singer.jpg'},
                ],
              },
            ],
          });
        }
        if (uri.path.contains('singer/song')) {
          return _ok(<String, Object?>{
            'data': <String, Object?>{
              'songItems': <Object?>[
                <String, Object?>{
                  'songId': '1143501713',
                  'contentId': '600927015009001083',
                  'songName': '即兴曲',
                  'singer': '周杰伦',
                  'length': 256,
                },
              ],
            },
          });
        }
        if (uri.path.contains('search_all.do')) {
          return _ok(<String, Object?>{
            'albumResultData': <String, Object?>{
              'result': <Object?>[
                <String, Object?>{
                  'albumId': '1',
                  'name': '即兴曲',
                  'singer': '周杰伦',
                  'totalCount': '1',
                  'publishDate': '2025-01-02',
                },
              ],
            },
          });
        }
        return _ok(<String, Object?>{});
      });
      final svc = ArtistDetailService(client: http);
      final detail = await svc.load(
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.migu,
          id: '112',
          title: '周杰伦',
        ),
      );
      expect(detail.profile.source, MusicSearchSource.migu);
      expect(detail.profile.name, '周杰伦');
      expect(detail.songs.single.rid, 'mg:600927015009001083');
      expect(detail.albums.single.name, '即兴曲');
      expect(
        http.calls.map((u) => u.host),
        contains('pd.musicapp.migu.cn'),
      );
    });

    test('咪咕档案与曲目都空时解析器回空，交给跨源兜底', () {
      final empty = <String, Object?>{};
      expect(parseMiguArtistProfile(empty).name, '');
      expect(parseMiguArtistSongs(empty), isEmpty);
    });
  });

  group('动态兜底顺序（不再固定酷狗）', () {
    test('fallbackOrderFor 优先原平台，再按首选顺序，最后补齐其余平台', () {
      expect(
        ArtistDetailService.fallbackOrderFor(
          MusicSearchSource.netease,
          preferredSources: const <MusicSearchSource>[
            MusicSearchSource.qq,
            MusicSearchSource.kugou,
          ],
        ),
        orderedEquals(const <MusicSearchSource>[
          MusicSearchSource.netease,
          MusicSearchSource.qq,
          MusicSearchSource.kugou,
          MusicSearchSource.kuwo,
        ]),
      );
      expect(
        ArtistDetailService.fallbackOrderFor(
          MusicSearchSource.migu,
          preferredSources: const <MusicSearchSource>[
            MusicSearchSource.qq,
            MusicSearchSource.netease,
          ],
        ),
        orderedEquals(const <MusicSearchSource>[
          MusicSearchSource.qq,
          MusicSearchSource.netease,
          MusicSearchSource.kugou,
          MusicSearchSource.kuwo,
        ]),
      );
    });

    test('合成 id 从网易云专辑进入时优先在网易云找人，不默认落到酷狗', () async {
      final tried = <MusicSearchSource>[];
      final http = _FakeHttp((uri) {
        if (uri.path.contains('/api/artist/albums/6452')) {
          return _ok(<String, Object?>{
            'artist': <String, Object?>{
              'id': 6452,
              'name': '周杰伦',
              'picUrl': 'https://p1.music.126.net/jay.jpg',
              'musicSize': 100,
              'albumSize': 15,
            },
            'hotAlbums': <Object?>[],
          });
        }
        return _ok(const <String, Object?>{});
      });
      final svc = ArtistDetailService(
        client: http,
        songFetcher: (_) async => const <MusicSong>[],
        preferredSources: const <MusicSearchSource>[
          MusicSearchSource.qq,
          MusicSearchSource.netease,
        ],
        artistFinder: (name, target) async {
          tried.add(target);
          if (target == MusicSearchSource.netease) {
            return const MusicSearchRow(
              kind: MusicSearchKind.artist,
              source: MusicSearchSource.netease,
              id: '6452',
              title: '周杰伦',
            );
          }
          return null;
        },
      );
      final detail = await svc.load(
        const MusicSearchRow(
          kind: MusicSearchKind.artist,
          source: MusicSearchSource.netease,
          id: 'album:周杰伦',
          title: '周杰伦',
        ),
      );
      expect(detail.profile.source, MusicSearchSource.netease);
      expect(detail.profile.id, '6452');
      expect(
        tried,
        orderedEquals(const <MusicSearchSource>[MusicSearchSource.netease]),
      );
    });
  });
}
