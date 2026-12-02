import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/qq_session.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_qq.dart';

void main() {
  group('parseQqSongListTolerant', () {
    Map<String, Object?> track(int id, String name, String singer) =>
        <String, Object?>{
          'id': id,
          'mid': '000Abc$id',
          'name': name,
          'interval': 200,
          'singer': [
            <String, Object?>{'name': singer},
          ],
          'album': <String, Object?>{'mid': '000Alb', 'name': '专辑'},
        };

    test('req_1.data.songlist[]（歌单 / 我喜欢口径）', () {
      final json = <String, Object?>{
        'code': 0,
        'req_1': <String, Object?>{
          'code': 0,
          'data': <String, Object?>{
            'songlist': [track(1, '夜曲', '周杰伦')],
          },
        },
      };
      final songs = parseQqSongListTolerant(json);
      expect(songs.length, 1);
      expect(songs.single.name, '夜曲');
      expect(songs.single.artist, '周杰伦');
      expect(songs.single.source, MusicPlatform.qq);
    });

    test('req_1.data.v_song[].track_info（推荐流口径）', () {
      final json = <String, Object?>{
        'code': 0,
        'req_1': <String, Object?>{
          'data': <String, Object?>{
            'v_song': [
              <String, Object?>{'track_info': track(2, '晴天', '周杰伦')},
            ],
          },
        },
      };
      final songs = parseQqSongListTolerant(json);
      expect(songs.single.name, '晴天');
    });

    test('少一层 data、或 songlist 直接在根上也能吃', () {
      final flat = <String, Object?>{
        'songlist': [track(3, '稻香', '周杰伦')],
      };
      expect(parseQqSongListTolerant(flat).single.name, '稻香');
    });

    test('不认识的结构回空表（不抛）', () {
      expect(parseQqSongListTolerant(null), isEmpty);
      expect(parseQqSongListTolerant('nope'), isEmpty);
      expect(parseQqSongListTolerant(<String, Object?>{'code': -1}), isEmpty);
      expect(
        parseQqSongListTolerant(<String, Object?>{
          'req_1': <String, Object?>{
            'data': <String, Object?>{'songlist': <Object?>[]},
          },
        }),
        isEmpty,
      );
    });
  });

  group('QqMusicClient 账号口', () {
    const cookie = 'uin=1234567; qqmusic_key=abc';

    test('liked 打 musicu.fcg，comm 带真实 uin 与 hash33(skey)', () async {
      Uri? seen;
      final client = QqMusicClient(
        cookie: cookie,
        getter: (uri, headers) async {
          seen = uri;
          return jsonEncode(<String, Object?>{
            'code': 0,
            'req_1': <String, Object?>{
              'data': <String, Object?>{
                'songlist': [
                  <String, Object?>{
                    'id': 9,
                    'mid': '000Xyz',
                    'name': '退后',
                    'interval': 260,
                    'singer': [
                      <String, Object?>{'name': '周杰伦'},
                    ],
                  },
                ],
              },
            },
          });
        },
      );
      final songs = await client.liked(limit: 5);
      expect(songs.single.name, '退后');
      expect(seen!.path, '/cgi-bin/musicu.fcg');
      final data = jsonDecode(seen!.queryParameters['data']!) as Map;
      final comm = data['comm'] as Map;
      expect(comm['uin'], '1234567');
      expect(comm['g_tk'], qqHash33('abc'));
      final req = data['req_1'] as Map;
      expect(req['module'], 'music.srfDissInfo.aiDissInfo');
      expect(req['method'], 'uniform_get_Dissinfo');
      expect((req['param'] as Map)['dirid'], 201);
      client.close();
    });

    test('likedAll 按 song_begin 翻页并去重，翻到底就停', () async {
      final begins = <int>[];
      final client = QqMusicClient(
        cookie: cookie,
        getter: (uri, headers) async {
          final data = jsonDecode(uri.queryParameters['data']!) as Map;
          final param = (data['req_1'] as Map)['param'] as Map;
          final begin = param['song_begin'] as int;
          final num = param['song_num'] as int;
          begins.add(begin);
          final songs = <Object?>[];
          for (var i = begin; i < begin + num && i < 3; i++) {
            songs.add(<String, Object?>{
              'id': 100 + i,
              'mid': 'M' + i.toString(),
              'name': '曲' + i.toString(),
              'interval': 200,
              'singer': [
                <String, Object?>{'name': '周杰伦'},
              ],
            });
          }
          return jsonEncode(<String, Object?>{
            'code': 0,
            'req_1': <String, Object?>{
              'data': <String, Object?>{'songlist': songs},
            },
          });
        },
      );
      final songs = await client.likedAll(pageSize: 2);
      expect(songs.map((s) => s.name).toList(), <String>['曲0', '曲1', '曲2']);
      // 第一页 2 首（满页）→ 再要 begin=2；第二页只剩 1 首 → 停。
      expect(begins, <int>[0, 2]);
      client.close();
    });

    test('lyric 走 musicu，lyric/trans 是 base64，解出并配上译文', () async {
      final client = QqMusicClient(
        cookie: cookie,
        getter: (uri, headers) async => jsonEncode(<String, Object?>{
          'code': 0,
          'req_1': <String, Object?>{
            'data': <String, Object?>{
              'lyric': base64Encode(utf8.encode('[00:01.00]hello')),
              'trans': base64Encode(utf8.encode('[00:01.00]你好')),
            },
          },
        }),
      );
      final lrc = await client.lyric('0027oMO61wWi55');
      expect(lrc.lines.single.translation, '你好');
      client.close();
    });

    test('没有 cookie 时账号口直接回空表，不发请求', () async {
      var called = 0;
      final client = QqMusicClient(
        getter: (uri, headers) async {
          called++;
          return '{}';
        },
      );
      expect(await client.liked(), isEmpty);
      expect(await client.daily(), isEmpty);
      expect(called, 0);
      client.close();
    });

    test('登录后 news() 为空：每日30首不再进推荐（改由 sections 单独出）', () async {
      var called = 0;
      final client = QqMusicClient(
        cookie: cookie,
        getter: (uri, headers) async {
          called++;
          return '{}';
        },
      );
      expect(await client.news(), isEmpty);
      expect(called, 0, reason: '登录态 news() 直接空，不再打每日30首/榜单');
      client.close();
    });
  });
}
