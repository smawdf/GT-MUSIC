import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_qq.dart';
import 'package:gt_listen/music_qq_direct.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/source.dart';

/// QQ 直连：vkey 换链的解析与退档逻辑。
///
/// 回包片段全是 2026-11-06 实测形状：
///   · get_song_detail_yqq → data.track_info.file.media_mid；
///   · CgiGetVkey → req_0.data.sip[] + midurlinfo[0].purl；
///   · 会员歌/高档位 → purl 空串 + result 104003。
void main() {
  group('qqFileNameFor', () {
    test('三档映射到 QQ 的 filename 前缀（M500 / M800 / F000）', () {
      expect(
        qqFileNameFor(MusicQuality.k128, '004FuPTN0e7m7x'),
        'M500004FuPTN0e7m7x.mp3',
      );
      expect(
        qqFileNameFor(MusicQuality.k320, '004FuPTN0e7m7x'),
        'M800004FuPTN0e7m7x.mp3',
      );
      expect(
        qqFileNameFor(MusicQuality.flac, '004FuPTN0e7m7x'),
        'F000004FuPTN0e7m7x.flac',
      );
    });

    test('表上更高的档都按无损名义去问（要会员，问不到就退）', () {
      for (final q in <MusicQuality>[
        MusicQuality.flac24bit,
        MusicQuality.hires,
        MusicQuality.master,
        MusicQuality.atmos,
      ]) {
        expect(qqFileNameFor(q, 'm1'), 'F000m1.flac', reason: q.id);
      }
    });
  });

  group('parseQqTrackFile', () {
    // 2026-11-06 实测：免费歌《城南花已开》的详情片段。
    String body({String media = '004FuPTN0e7m7x'}) =>
        jsonEncode(<String, Object?>{
          'code': 0,
          'req_0': <String, Object?>{
            'code': 0,
            'data': <String, Object?>{
              'track_info': <String, Object?>{
                'mid': '0016hfoy28wyTn',
                'name': '城南花已开',
                'file': <String, Object?>{
                  'media_mid': media,
                  'size_128mp3': 4328717,
                  'size_320mp3': 10843108,
                  'size_flac': 21266710,
                },
              },
            },
          },
        });

    test('media_mid 与三档字节数都解析出来', () {
      final f = parseQqTrackFile(body())!;
      expect(f.mid, '0016hfoy28wyTn');
      expect(f.mediaMid, '004FuPTN0e7m7x');
      expect(f.name, '城南花已开');
      expect(f.sizes['128k'], 4328717);
      expect(f.sizes['320k'], 10843108);
      expect(f.sizes['flac'], 21266710);
    });

    test('没有 media_mid 或不是 JSON 就返回 null（宁可报错不乱拼地址）', () {
      expect(parseQqTrackFile(body(media: '')), isNull);
      expect(parseQqTrackFile('not json'), isNull);
      expect(parseQqTrackFile('{"code":0}'), isNull);
    });
  });

  group('parseQqVkeyUrl', () {
    String body(String purl) => jsonEncode(<String, Object?>{
      'code': 0,
      'req_0': <String, Object?>{
        'code': 0,
        'data': <String, Object?>{
          'sip': <String>['http://aqqmusic.tc.qq.com/'],
          'midurlinfo': <Object?>[
            <String, Object?>{'songmid': '0016hfoy28wyTn', 'purl': purl},
          ],
        },
      },
    });

    test('sip + purl 拼成可播地址', () {
      final url = parseQqVkeyUrl(
        body('M5000016hfoy28wyTn.mp3?vkey=abc&guid=10000'),
      );
      expect(
        url,
        'http://aqqmusic.tc.qq.com/M5000016hfoy28wyTn.mp3?vkey=abc&guid=10000',
      );
    });

    test('purl 空串 = 这首要会员，返回 null（不拿别家顶）', () {
      expect(parseQqVkeyUrl(body('')), isNull);
      expect(parseQqVkeyUrl('oops'), isNull);
    });

    test('result 码能读出来（104003 = 要会员）', () {
      final txt = jsonEncode(<String, Object?>{
        'req_0': <String, Object?>{
          'data': <String, Object?>{
            'midurlinfo': <Object?>[
              <String, Object?>{'purl': '', 'result': 104003},
            ],
          },
        },
      });
      expect(parseQqVkeyResult(txt), 104003);
    });
  });

  group('QqDirectClient.link', () {
    /// 一个只认两件事的替身：详情给 media_mid，vkey 按 filename 前缀决定给不给链。
    QqDirectClient fake({Set<String> allowPrefix = const <String>{'M500'}}) {
      return QqDirectClient(
        poster: (uri, body) async {
          final req = jsonDecode(body) as Map<String, Object?>;
          final r0 = req['req_0']! as Map<String, Object?>;
          if (r0['module'] == 'music.pf_song_detail_svr') {
            return jsonEncode(<String, Object?>{
              'req_0': <String, Object?>{
                'data': <String, Object?>{
                  'track_info': <String, Object?>{
                    'mid': '0016hfoy28wyTn',
                    'name': '城南花已开',
                    'file': <String, Object?>{'media_mid': '004FuPTN0e7m7x'},
                  },
                },
              },
            });
          }
          final param = r0['param']! as Map<String, Object?>;
          final file = (param['filename']! as List).first as String;
          final allowed = allowPrefix.any(file.startsWith);
          return jsonEncode(<String, Object?>{
            'req_0': <String, Object?>{
              'data': <String, Object?>{
                'sip': <String>['http://aqqmusic.tc.qq.com/'],
                'midurlinfo': <Object?>[
                  <String, Object?>{
                    'purl': allowed ? '$file?vkey=v1&guid=10000' : '',
                    'result': allowed ? 0 : 104003,
                  },
                ],
              },
            },
          });
        },
      );
    }

    test('免费歌拿 128K：一条直链，档位照实回报', () async {
      final rid = qqRid('0016hfoy28wyTn', name: '城南花已开');
      final link = await fake().link(rid, quality: MusicQuality.k128);
      expect(
        link.url,
        'http://aqqmusic.tc.qq.com/M500004FuPTN0e7m7x.mp3?vkey=v1&guid=10000',
      );
      expect(link.quality, MusicQuality.k128);
    });

    test('要 320K 但只有 128K：沿阶梯退到 128K，不假装 320K', () async {
      final rid = qqRid('0016hfoy28wyTn');
      final link = await fake().link(rid, quality: MusicQuality.k320);
      expect(link.quality, MusicQuality.k128);
      expect(link.url, contains('M500004FuPTN0e7m7x.mp3'));
    });

    test('exact 时不许退档：拿不到就抛（跨平台换源靠这个语义）', () async {
      final rid = qqRid('0016hfoy28wyTn');
      await expectLater(
        fake().link(rid, quality: MusicQuality.k320, exact: true),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.copyright,
          ),
        ),
      );
    });

    test('会员歌连 128K 都不给：抛「要会员」，不返回别家的地址', () async {
      final rid = qqRid('0039MnYb0qxYhV');
      await expectLater(
        fake(allowPrefix: const <String>{}).link(rid),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.copyright,
          ),
        ),
      );
    });

    test('不是 qq: 标识直接报解析错', () async {
      await expectLater(
        fake().link('kw:51685512'),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.parse,
          ),
        ),
      );
    });
  });

  group('qqDirectSpec', () {
    test('只认 qq: 的播放链路，id 不再是代播', () {
      final spec = qqDirectSpec();
      expect(spec.id, 'qq-direct');
      expect(spec.platform, 'QQ音乐');
      expect(spec.accepts!('qq:abc'), isTrue);
      expect(spec.accepts!('kg:abc'), isFalse);
      expect(spec.accepts!('kw:123'), isFalse);
    });
  });
}
