import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_qq.dart';

/// QQ 音乐的纯解析 + 封面 + rid 打包 + 酷我兜底选版本。
///
/// 用的 JSON 全是 2026-10-30 实测返回的片段形状（字段名一个不差，值裁短），
/// 所以这些用例钉的是真接口，不是想象出来的结构。
void main() {
  group('parseToplists', () {
    test('data.topList → 榜单，http 图片升 https，打 QQ 榜单标签', () {
      final json = {
        'code': 0,
        'data': {
          'topList': [
            {
              'id': 4,
              'listenCount': 7953220,
              'picUrl': 'http://y.gtimg.cn/music/photo_new/T003R300x300M000001Fm4DY338swV.jpg',
              'topTitle': '巅峰榜·流行指数',
              'type': 0,
            },
            {'id': 26, 'topTitle': '巅峰榜·热歌', 'type': 0},
            // 没 id 的脏条目要跳过，不能让整排塌掉。
            {'topTitle': '空 id'},
          ],
        },
      };
      final list = parseToplists(json);
      expect(list.length, 2);
      expect(list.first.id, 4);
      expect(list.first.name, '巅峰榜·流行指数');
      expect(list.first.cover.startsWith('https://'), isTrue);
      expect(list.first.playCount, 7953220);
      expect(list.first.tag, 'QQ榜单');
      expect(list.first.source, MusicPlatform.qq);
      expect(list.first.isToplist, isTrue);
      expect(list[1].cover, '');
    });

    test('limit 截断', () {
      final json = {
        'data': {
          'topList': [
            for (var i = 1; i <= 5; i++) {'id': i, 'topTitle': '榜单$i'},
          ],
        },
      };
      expect(parseToplists(json).length, 5);
      expect(parseToplists(json, limit: 2).length, 2);
    });

    test('结构不对只回空表，不抛异常', () {
      expect(parseToplists(null), isEmpty);
      expect(parseToplists({'code': 0}), isEmpty);
    });
  });

  group('parseTopSongs', () {
    test('曲目在 data.songlist[].data 里（多包一层），带出专辑与封面', () {
      final json = {
        'code': 0,
        'data': {
          'songlist': [
            {
              'data': {
                'songmid': '003aAYrm3GE0Ac',
                'songname': '夜曲',
                'singer': [
                  {'name': '周杰伦'},
                ],
                'interval': 226,
                'albumname': '十一月的萧邦',
                'albummid': '001fNHEf1SFEFN',
                'size128': 3619000,
              },
            },
            {
              'data': {'songname': '没有 mid'},
            },
          ],
        },
      };
      final songs = parseTopSongs(json);
      expect(songs.length, 1);
      final s = songs.first;
      expect(s.name, '夜曲');
      expect(s.artist, '周杰伦');
      expect(s.album, '十一月的萧邦');
      expect(s.seconds, 226);
      expect(
        s.cover,
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000001fNHEf1SFEFN.jpg',
      );
      expect(s.source, MusicPlatform.qq);
      expect(s.playRid.startsWith('qq:'), isTrue);
      final track = qqTrackOf(s.playRid)!;
      expect(track.mid, '003aAYrm3GE0Ac');
      expect(track.name, '夜曲');
      expect(track.artist, '周杰伦');
      expect(track.seconds, 226);
    });

    test('多位歌手用 · 之外的分隔（这里按「 / 」拼）', () {
      final json = {
        'data': {
          'songlist': [
            {
              'data': {
                'songmid': 'm1',
                'songname': '合唱',
                'singer': [
                  {'name': '甲'},
                  {'name': '乙'},
                ],
                'interval': 100,
              },
            },
          ],
        },
      };
      expect(parseTopSongs(json).first.artist, '甲 / 乙');
    });

    test('真实响应把 songlist 放在顶层（没有 data 包一层），照样读得出', () {
      // 2026-10-30 装机实测：首页「每日推荐 · QQ音乐」整段消失，根因就是这里 ——
      // 接口返回的是 {code, date, songlist:[…]}，按 data.songlist 读会得到零首，
      // 而且不抛异常，看起来像「QQ 今天没有推荐」。
      final json = {
        'code': 0,
        'date': '2026-10-29',
        'songlist': [
          {
            'cur_count': '1',
            'data': {
              'songmid': '004VBMk71TdUuR',
              'songname': '我好像在哪见过你',
              'singer': [
                {'name': '薛之谦'},
              ],
              'interval': 279,
              'albumname': '初学者',
              'albummid': '000dcZ9I1nzO62',
            },
          },
        ],
      };
      final songs = parseTopSongs(json);
      expect(songs.length, 1);
      expect(songs.first.name, '我好像在哪见过你');
      expect(songs.first.artist, '薛之谦');
    });

    test('两种形状同时存在时以 data.songlist 为准', () {
      final json = {
        'songlist': [
          {
            'data': {'songmid': 'top', 'songname': '顶层那首'},
          },
        ],
        'data': {
          'songlist': [
            {
              'data': {'songmid': 'wrapped', 'songname': '包着那首'},
            },
          ],
        },
      };
      expect(parseTopSongs(json).single.name, '包着那首');
    });
  });

  group('parseDissSongs', () {
    test('musicu 的 req_1.data.songlist，album.mid 优先于 albummid', () {
      final json = {
        'code': 0,
        'req_1': {
          'code': 0,
          'data': {
            'dirinfo': {'id': 7707261125, 'title': '深夜书房', 'songnum': 3},
            'songlist': [
              {
                'mid': '001Qu4I30eVFYb',
                'name': '漠河舞厅',
                'title': '漠河舞厅',
                'interval': 221,
                'singer': [
                  {'name': '柳爽'},
                ],
                'album': {'mid': '002KW3gG2krCqu', 'name': '漠河舞厅·2022'},
                'file': {'size_128mp3': 8840000},
              },
            ],
            'total_song_num': 3,
            'hasmore': 0,
          },
        },
      };
      final songs = parseDissSongs(json);
      expect(songs.length, 1);
      expect(songs.first.name, '漠河舞厅');
      expect(songs.first.album, '漠河舞厅·2022');
      expect(songs.first.cover.contains('002KW3gG2krCqu'), isTrue);
      expect(songs.first.seconds, 221);
    });
  });

  group('parsePlaylists', () {
    test('dissid 是字符串，按字符串读再转 int（否则大 id 会丢精度）', () {
      final json = {
        'code': 0,
        'data': {
          'sum': 11617,
          'list': [
            {
              'dissid': '7707261125',
              'dissname': '深夜书房',
              'imgurl': 'http://p.qpic.cn/aaa/bbb/',
              'listennum': 123456,
              'songnum': 42,
              'creator': {'name': '某个用户', 'encrypt_uin': 'creatorEncUin'},
            },
            {'dissid': '不是数字', 'dissname': '坏条目'},
          ],
        },
      };
      final list = parsePlaylists(json);
      expect(list.length, 1);
      expect(list.first.id, 7707261125);
      expect(list.first.name, '深夜书房');
      expect(list.first.desc, '某个用户');
      expect(list.first.mid, 'creatorEncUin');
      expect(list.first.trackCount, 42);
      expect(list.first.playCount, 123456);
      expect(list.first.cover.startsWith('https://'), isTrue);
      expect(list.first.isToplist, isFalse);
      // songnum 在时优先报曲目数：这一排和网易云/酷狗读同一列。
      expect(list.first.subtitle, '12.3 万播放 · 42 首');
    });

    test('没有 songnum 时用播放量当副标（卡片不留空行）', () {
      final json = {
        'data': {
          'list': [
            {
              'dissid': '7578943835',
              'dissname': '丧系Rap',
              'listennum': 1815031,
              'creator': {'name': '某人'},
            },
          ],
        },
      };
      final list = parsePlaylists(json);
      expect(list.first.trackCount, 0);
      expect(list.first.playCount, 1815031);
      expect(list.first.mid, isEmpty);
      expect(list.first.subtitle, '181.5 万播放');
    });
  });

  group('QQ 官方歌单 enc_host_uin', () {
    Map<String, Object?> dissBody({
      required int code,
      required List<Object?> songs,
      bool includeData = true,
    }) {
      return <String, Object?>{
        'code': 0,
        'req_1': <String, Object?>{
          'code': code,
          if (includeData)
            'data': <String, Object?>{'songlist': songs},
        },
      };
    }

    Map<String, Object?> song() => <String, Object?>{
      'mid': '001Qu4I30eVFYb',
      'name': '漠河舞厅',
      'interval': 221,
      'singer': [
        {'name': '柳爽'},
      ],
    };

    Future<List<MusicSong>> fetchSongs({
      required MusicPlaylist playlist,
      required List<Map<String, Object?>> bodies,
      List<Uri>? uris,
    }) async {
      var index = 0;
      final client = QqMusicClient(
        getter: (uri, headers) async {
          uris?.add(uri);
          return jsonEncode(bodies[index++]);
        },
      );
      try {
        return await client.songs(playlist);
      } finally {
        client.close();
      }
    }

    Map<String, Object?> requestPayload(Uri uri) {
      final data = jsonDecode(uri.queryParameters['data']!) as Map;
      final req = data['req_1'] as Map;
      expect(req['module'], 'music.srfDissInfo.aiDissInfo');
      expect(req['method'], 'uniform_get_Dissinfo');
      return req['param'] as Map<String, Object?>;
    }

    test('songs() 在 playlist.mid 非空时带 enc_host_uin', () async {
      final uris = <Uri>[];
      final songs = await fetchSongs(
        playlist: const MusicPlaylist(
          id: 211113,
          name: '国风 | 今日私藏',
          mid: 'fromCreator',
        ),
        bodies: [dissBody(code: 0, songs: [song()])],
        uris: uris,
      );
      expect(songs.single.name, '漠河舞厅');
      expect(uris, hasLength(1));
      final param = requestPayload(uris.single);
      expect(param['disstid'], 211113);
      expect(param['song_begin'], 0);
      expect(param['song_num'], 40);
      expect(param['enc_host_uin'], 'fromCreator');
    });

    test('歌单续页也带首包的创建者标识和指定偏移', () async {
      final uris = <Uri>[];
      final client = QqMusicClient(
        getter: (uri, _) async {
          uris.add(uri);
          return jsonEncode(dissBody(code: 0, songs: [song()]));
        },
      );
      addTearDown(client.close);
      await client.songsPage(
        const MusicPlaylist(id: 211113, name: '日推', mid: 'fromCreator'),
        offset: 40,
      );
      final param = requestPayload(uris.single);
      expect(param['song_begin'], 40);
      expect(param['enc_host_uin'], 'fromCreator');
    });

    test('没 mid 且 req_1.code=80120 时重试官方 uin 并解析曲目', () async {
      final uris = <Uri>[];
      final songs = await fetchSongs(
        // 未从列表带下 mid：第一发没有 enc_host_uin，正是 80120 的场景。
        playlist: const MusicPlaylist(id: 211113, name: '国风 | 今日私藏'),
        bodies: [
          dissBody(code: 80120, songs: const <Object?>[]),
          dissBody(code: 0, songs: [song()]),
        ],
        uris: uris,
      );
      expect(uris, hasLength(2));
      expect(requestPayload(uris[0]).containsKey('enc_host_uin'), isFalse);
      expect(
        requestPayload(uris[1])['enc_host_uin'],
        QqMusicClient.officialEncHostUinForTest,
      );
      expect(songs.single.name, '漠河舞厅');
    });

    test('已有非官方 mid 但回 80120 时，也重试官方 uin', () async {
      final uris = <Uri>[];
      final songs = await fetchSongs(
        playlist: const MusicPlaylist(id: 211113, name: 'X', mid: 'stale'),
        bodies: [
          dissBody(code: 80120, songs: const <Object?>[]),
          dissBody(code: 0, songs: [song()]),
        ],
        uris: uris,
      );
      expect(uris, hasLength(2));
      expect(requestPayload(uris[0])['enc_host_uin'], 'stale');
      expect(
        requestPayload(uris[1])['enc_host_uin'],
        QqMusicClient.officialEncHostUinForTest,
      );
      expect(songs, hasLength(1));
    });

    test('已有官方 uin 且空表时不再重试（避免死循环）', () async {
      final uris = <Uri>[];
      final songs = await fetchSongs(
        playlist: MusicPlaylist(
          id: 211113,
          name: 'X',
          mid: QqMusicClient.officialEncHostUinForTest,
        ),
        bodies: [dissBody(code: 80120, songs: const <Object?>[])],
        uris: uris,
      );
      expect(songs, isEmpty);
      expect(uris, hasLength(1));
    });
  });

  group('playlists 分类', () {
    test('cat=华语 请求 categoryId=165；认不出/不传回落 10000000', () async {
      final uris = <Uri>[];
      Future<String> get(Uri uri, Map<String, String> h) async {
        uris.add(uri);
        return '{"code":0,"data":{"list":[]}}';
      }

      final c = QqMusicClient(getter: get);
      await c.playlists(cat: '华语');
      await c.playlists(cat: '不存在的分类');
      await c.playlists();

      expect(uris[0].queryParameters['categoryId'], '165');
      expect(uris[1].queryParameters['categoryId'], '10000000');
      expect(uris[2].queryParameters['categoryId'], '10000000');
    });
  });

  group('qqPlayCountLabel', () {
    test('万 / 亿 / 个位，小数只留一位且不吃掉整十的 .0', () {
      expect(qqPlayCountLabel(8556376), '855.6 万播放');
      expect(qqPlayCountLabel(20000), '2 万播放');
      expect(qqPlayCountLabel(180000000), '1.8 亿播放');
      expect(qqPlayCountLabel(1234), '1234 播放');
    });

    test('空值 / 非数字 / 负数都给空串，让调用方回落成标签', () {
      expect(qqPlayCountLabel(null), '');
      expect(qqPlayCountLabel('abc'), '');
      expect(qqPlayCountLabel(-1), '');
    });
  });

  group('qqAlbumCover', () {
    test('空 mid 给空串（比给一条 404 的 URL 强）', () {
      expect(qqAlbumCover(''), '');
      expect(qqAlbumCover('abc'), endsWith('T002R300x300M000abc.jpg'));
    });
  });

  group('qqRid / qqTrackOf', () {
    test('往返一致，且不带 = 填充', () {
      final rid = qqRid('mid1', name: '起风了', artist: '买辣椒也用券', seconds: 325);
      expect(rid.startsWith('qq:'), isTrue);
      expect(rid.contains('='), isFalse);
      final t = qqTrackOf(rid)!;
      expect(t.mid, 'mid1');
      expect(t.name, '起风了');
      expect(t.artist, '买辣椒也用券');
      expect(t.seconds, 325);
    });

    test('不是 QQ 标识 / 空体 / 坏 base64 都返回 null', () {
      expect(qqTrackOf('kg:abc'), isNull);
      expect(qqTrackOf('qq:'), isNull);
      expect(qqTrackOf('qq:!!!!'), isNull);
    });
  });

  group('MusicClient 契约', () {
    test('QqMusicClient 认自己是 QQ，且实现同一个接口', () {
      final client = QqMusicClient();
      expect(client.platform, MusicPlatform.qq);
      expect(client, isA<MusicClient>());
      client.close();
    });
  });
  group('parseAlbumSongs', () {
    // 2026-11-04 实测 fcg_v8_album_detail_cp.fcg?albummid=000MkMni19ClKG 的片段形状。
    test('data.getSongInfo[] → 曲目，专辑块带 mid 时封面跟着出', () {
      final json = {
        'code': 0,
        'data': {
          'getAlbumInfo': {
            'Falbum_name': 'Partners 拍档',
            'Fpublic_time': '2002-04-26',
          },
          'getSongInfo': [
            {
              'id': 1001,
              'mid': '000Abc123',
              'name': '刀马旦',
              'interval': 213,
              'singer': [
                {'name': '周杰伦'},
                {'name': '李玟'},
              ],
              'album': {'mid': '000MkMni19ClKG', 'name': 'Partners 拍档'},
            },
            // 没有 mid 的脏条目要跳过。
            {'id': 1002, 'name': '空 mid'},
          ],
        },
      };
      final songs = parseAlbumSongs(json);
      expect(songs.length, 1);
      final song = songs.single;
      expect(song.name, '刀马旦');
      expect(song.artist, '周杰伦 / 李玟');
      expect(song.album, 'Partners 拍档');
      expect(song.seconds, 213);
      expect(song.source, MusicPlatform.qq);
      expect(
        song.cover,
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000000MkMni19ClKG.jpg',
      );
      expect(song.rid.startsWith('qq:'), isTrue);
      expect(qqTrackOf(song.rid)!.mid, '000Abc123');
    });

    test('结构不对只回空表，不抛异常', () {
      expect(parseAlbumSongs(null), isEmpty);
      expect(parseAlbumSongs({'code': 0}), isEmpty);
    });
  });

  group('parseSingerSongs', () {
    // 2026-11-04 实测 musichall.song_list_server GetSingerSongList 的片段形状。
    final json = {
      'code': 0,
      'req': {
        'data': {
          'totalNum': 1013,
          'songList': [
            {
              'songInfo': {
                'id': 2001,
                'mid': '003aAYrm3GE0Ac',
                'name': '晴天',
                'interval': 269,
                'singer': [
                  {'name': '周杰伦'},
                ],
                'album': {'mid': '000MkMni19ClKG', 'name': '叶惠美'},
              },
            },
            {
              'songInfo': {'id': 2002, 'name': '空 mid'},
            },
          ],
        },
      },
    };

    test('songList[].songInfo → 曲目，totalNum 单独抠', () {
      final songs = parseSingerSongs(json);
      expect(songs.length, 1);
      final song = songs.single;
      expect(song.name, '晴天');
      expect(song.artist, '周杰伦');
      expect(song.album, '叶惠美');
      expect(song.seconds, 269);
      expect(song.source, MusicPlatform.qq);
      expect(song.cover, contains('000MkMni19ClKG'));
      expect(parseSingerSongTotal(json), 1013);
    });

    test('结构不对回 0 / 空表，不抛', () {
      expect(parseSingerSongTotal(null), 0);
      expect(parseSingerSongs(null), isEmpty);
      expect(
        parseSingerSongs({
          'req': {'data': {}},
        }),
        isEmpty,
      );
    });
  });
}
