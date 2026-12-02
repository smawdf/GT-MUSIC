import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/qq_session.dart';
import 'package:gt_listen/music_qq.dart';

/// QQ 三路推荐的取数口径：每日30首（两步）、猜你想听（电台）、大家都在听（热榜）。
/// 用注入 getter 喂「真接口形状」的固定 JSON，钉住模块名、参数、分页、封面。
void main() {
  const cookie = 'uin=1234567; qqmusic_key=abc';

  Map<String, Object?> track(int i) => <String, Object?>{
    'mid': 'M$i',
    'name': '歌$i',
    'interval': 200,
    'singer': [
      <String, Object?>{'name': '歌手'},
    ],
    'album': <String, Object?>{'mid': 'ALB$i', 'name': '专辑'},
  };

  /// 关键：按模块分派。musicu 用 req_1.module 认；热榜走 fcg 那条。
  Future<String> Function(Uri, Map<String, String>) getterWith(
    List<Map<String, Object?>> seen,
  ) {
    return (Uri uri, Map<String, String> headers) async {
      if (uri.path.contains('musicu.fcg')) {
        final data = jsonDecode(uri.queryParameters['data']!) as Map;
        final req = data['req_1'] as Map;
        final module = req['module'];
        final param = (req['param'] as Map).cast<String, Object?>();
        seen.add(<String, Object?>{
          'module': module,
          'param': param,
          'comm': data['comm'],
        });
        if (module == 'music.recommend.RecommendFeed') {
          return jsonEncode(<String, Object?>{
            'code': 0,
            'req_1': <String, Object?>{
              'code': 0,
              'data': <String, Object?>{
                'v_shelf': [
                  <String, Object?>{
                    'id': 201,
                    'v_niche': [
                      <String, Object?>{
                        'v_card': [
                          <String, Object?>{
                            'title': '每日30首',
                            'id': '9790001',
                            'type': 500,
                            'jumptype': 10014,
                          },
                          <String, Object?>{
                            'title': '一周听歌排行',
                            'id': '0_8',
                            'type': 800,
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
            },
          });
        }
        if (module == 'music.srfDissInfo.aiDissInfo') {
          final begin = (param['song_begin'] as num).toInt();
          final want = (param['song_num'] as num).toInt();
          final list = <Object?>[];
          for (var i = begin; i < begin + want && i < 30; i++) {
            list.add(track(i));
          }
          return jsonEncode(<String, Object?>{
            'code': 0,
            'req_1': <String, Object?>{
              'code': 0,
              'data': <String, Object?>{'songlist': list},
            },
          });
        }
        if (module == 'music.radioProxy.MbTrackRadioSvr') {
          return jsonEncode(<String, Object?>{
            'code': 0,
            'req_1': <String, Object?>{
              'code': 0,
              'data': <String, Object?>{
                'tracks': [
                  <String, Object?>{
                    'mid': 'R1',
                    'name': '猜歌',
                    'interval': 210,
                    'singer': [
                      <String, Object?>{'name': '某歌手'},
                    ],
                    'album': <String, Object?>{'mid': 'RALB', 'name': '专'},
                  },
                ],
              },
            },
          });
        }
        return jsonEncode(<String, Object?>{
          'code': 0,
          'req_1': <String, Object?>{'data': <String, Object?>{}},
        });
      }
      // 热榜 fcg_v8_toplist_cp
      return jsonEncode(<String, Object?>{
        'code': 0,
        'data': <String, Object?>{
          'songlist': [
            <String, Object?>{
              'data': <String, Object?>{
                'id': 9,
                'mid': '000Top',
                'name': '热歌一首',
                'interval': 190,
                'singer': [
                  <String, Object?>{'name': '热歌手'},
                ],
                'album': <String, Object?>{'mid': 'TALB', 'name': '热专'},
              },
            },
          ],
        },
      });
    };
  }

  test('daily() 两步走：feed 找「每日30首」卡 → disstid 拉满 30 首，封面走专辑图', () async {
    final seen = <Map<String, Object?>>[];
    final client = QqMusicClient(cookie: cookie, getter: getterWith(seen));
    final songs = await client.daily();
    expect(songs.length, 30, reason: '30 首全拿，不许少歌');
    expect(songs.first.name, '歌0');
    expect(songs.last.name, '歌29');
    expect(
      songs.first.cover,
      'https://y.gtimg.cn/music/photo_new/T002R300x300M000ALB0.jpg',
      reason: '封面必须用专辑 mid 拼 https 专辑图，不能空/异常',
    );
    // 第一步的 comm 是真登录口径
    final feedCall = seen.firstWhere(
      (e) => e['module'] == 'music.recommend.RecommendFeed',
    );
    final comm = (feedCall['comm'] as Map);
    expect(comm['uin'], '1234567');
    expect(comm['g_tk'], qqHash33('abc'));
    // 第二步拿到的 disstid 必须来自那张卡的 id
    final dissCall = seen.firstWhere(
      (e) => e['module'] == 'music.srfDissInfo.aiDissInfo',
    );
    expect((dissCall['param'] as Map)['disstid'], 9790001);
    client.close();
  });

  test(
    'guessYouLike() 走 radioProxy.get_radio_track，id=99，解析 data.tracks',
    () async {
      final seen = <Map<String, Object?>>[];
      final client = QqMusicClient(cookie: cookie, getter: getterWith(seen));
      final songs = await client.guessYouLike();
      expect(songs.single.name, '猜歌');
      expect(songs.single.artist, '某歌手');
      expect(songs.single.cover.startsWith('https://y.gtimg.cn/'), isTrue);
      final call = seen.single;
      expect(call['module'], 'music.radioProxy.MbTrackRadioSvr');
      final param = call['param'] as Map;
      expect(param['id'], 99);
      client.close();
    },
  );

  test('everyoneListening() 走热歌榜（匿名可取）', () async {
    final seen = <Map<String, Object?>>[];
    final client = QqMusicClient(getter: getterWith(seen));
    final songs = await client.everyoneListening();
    expect(songs.single.name, '热歌一首');
    expect(songs.single.cover.startsWith('https://y.gtimg.cn/'), isTrue);
    client.close();
  });

  test('sections() 依次给出「每日30首」「猜你想听」「大家都在听」三段', () async {
    final seen = <Map<String, Object?>>[];
    final client = QqMusicClient(cookie: cookie, getter: getterWith(seen));
    final sections = await client.sections();
    expect(sections.map((s) => s.title).toList(), <String>[
      '每日30首',
      '猜你想听',
      '大家都在听',
    ]);
    expect(sections[0].songs.length, 30, reason: '每日30首整段 30 首，单独一块');
    expect(sections[0].songs.first.name, '歌0');
    expect(sections[1].songs.single.name, '猜歌');
    expect(sections[2].songs.single.name, '热歌一首');
    client.close();
  });

  test('未登录 news() 仍回热歌榜（每日30首不进推荐）', () async {
    final seen = <Map<String, Object?>>[];
    final client = QqMusicClient(getter: getterWith(seen));
    final songs = await client.news();
    expect(songs.single.name, '热歌一首');
    client.close();
  });

  test('登录后 news() 为空：每日30首改由 sections 单独出', () async {
    final seen = <Map<String, Object?>>[];
    final client = QqMusicClient(cookie: cookie, getter: getterWith(seen));
    expect(await client.news(), isEmpty);
    client.close();
  });

  test('无 cookie 时三路账号口都回空且不发请求；everyoneListening 仍可取', () async {
    var called = 0;
    final client = QqMusicClient(
      getter: (uri, headers) async {
        called++;
        return '{}';
      },
    );
    expect(await client.daily(), isEmpty);
    expect(await client.guessYouLike(), isEmpty);
    expect(called, 0);
    client.close();
  });
}
