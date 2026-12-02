import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_qq.dart';

void main() {
  group('parseQqMyPlaylists', () {
    test('req_1.data.v_playlist[]（dirId 一族字段）', () {
      final json = <String, Object?>{
        'code': 0,
        'req_1': <String, Object?>{
          'code': 80030,
          'data': <String, Object?>{
            'total': 1,
            'v_playlist': [
              <String, Object?>{
                'dirId': 8851,
                'dirName': '通勤循环',
                'dirPicUrl': 'http://p.qpic.cn/a.jpg',
                'songCnt': 42,
              },
            ],
          },
        },
      };
      final lists = parseQqMyPlaylists(json);
      expect(lists.mine.length, 1);
      expect(lists.subscribed, isEmpty);
      final pl = lists.mine.single;
      expect(pl.id, 8851);
      expect(pl.name, '通勤循环');
      expect(pl.cover, 'http://p.qpic.cn/a.jpg');
      expect(pl.trackCount, 42);
      expect(pl.source, MusicPlatform.qq);
    });

    test('tid/name 一族 + subscribed → 收藏栏', () {
      final json = <String, Object?>{
        'req_1': <String, Object?>{
          'data': <String, Object?>{
            'v_playlist': [
              <String, Object?>{'tid': 77, 'name': '别人的歌单', 'subscribed': true},
              <String, Object?>{'tid': 78, 'name': '我建的', 'songnum': 3},
            ],
          },
        },
      };
      final lists = parseQqMyPlaylists(json);
      expect(lists.subscribed.single.name, '别人的歌单');
      expect(lists.mine.single.name, '我建的');
      expect(lists.mine.single.trackCount, 3);
    });

    test('dirType == 2 视为收藏', () {
      final json = <String, Object?>{
        'req_1': <String, Object?>{
          'data': <String, Object?>{
            'v_playlist': [
              <String, Object?>{'dirId': 1, 'dirName': 'A', 'dirType': 0},
              <String, Object?>{'dirId': 2, 'dirName': 'B', 'dirType': 2},
            ],
          },
        },
      };
      final lists = parseQqMyPlaylists(json);
      expect(lists.mine.single.name, 'A');
      expect(lists.subscribed.single.name, 'B');
    });

    test('容器叫 playlist 也认，同 id 只留一条', () {
      final json = <String, Object?>{
        'req_1': <String, Object?>{
          'data': <String, Object?>{
            'playlist': [
              <String, Object?>{'tid': 5, 'name': 'X'},
            ],
            'v_playlist': [
              <String, Object?>{'tid': 5, 'name': 'X'},
            ],
          },
        },
      };
      final lists = parseQqMyPlaylists(json);
      expect(lists.mine.length, 1);
      expect(lists.mine.single.name, 'X');
    });

    test('缺 id 或缺名、空表、脏输入都只回空（不抛）', () {
      expect(parseQqMyPlaylists(null).isEmpty, isTrue);
      expect(parseQqMyPlaylists('nope').isEmpty, isTrue);
      expect(parseQqMyPlaylists(<String, Object?>{'code': -1}).isEmpty, isTrue);
      expect(
        parseQqMyPlaylists(<String, Object?>{
          'req_1': <String, Object?>{
            'data': <String, Object?>{
              'v_playlist': [
                <String, Object?>{'dirId': 0, 'dirName': '假的'},
                <String, Object?>{'dirId': 9, 'dirName': ''},
              ],
            },
          },
        }).isEmpty,
        isTrue,
      );
    });
  });

  group('QqMusicClient.myPlaylists', () {
    const cookie = 'uin=1234567; qqmusic_key=abc';

    test('打 musicu.fcg，模块/方法/param 对得上', () async {
      Uri? seen;
      final client = QqMusicClient(
        cookie: cookie,
        getter: (uri, headers) async {
          seen = uri;
          return jsonEncode(<String, Object?>{
            'req_1': <String, Object?>{
              'data': <String, Object?>{
                'v_playlist': [
                  <String, Object?>{'dirId': 3, 'dirName': '收藏夹', 'songCnt': 7},
                ],
              },
            },
          });
        },
      );
      final lists = await client.myPlaylists(size: 30);
      expect(lists.mine.single.name, '收藏夹');
      expect(seen!.path, '/cgi-bin/musicu.fcg');
      final data = jsonDecode(seen!.queryParameters['data']!) as Map;
      final req = data['req_1'] as Map;
      expect(req['module'], 'music.musicasset.PlaylistBaseRead');
      expect(req['method'], 'GetPlaylistByUin');
      final param = req['param'] as Map;
      expect(param['uin'], '1234567');
      expect(param['sin'], 0);
      expect(param['size'], 30);
      client.close();
    });

    test('没有 cookie 时不发请求，回空两栏', () async {
      var called = 0;
      final client = QqMusicClient(
        getter: (uri, headers) async {
          called++;
          return '{}';
        },
      );
      final lists = await client.myPlaylists();
      expect(lists.isEmpty, isTrue);
      expect(called, 0);
      client.close();
    });
  });
}
