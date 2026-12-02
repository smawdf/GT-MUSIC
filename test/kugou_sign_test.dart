import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/kugou_sign.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_kugou.dart';
import 'package:gt_listen/music_platform.dart';

void main() {
  group('kugouSignature', () {
    // 期望值来自 LX-N（lx-x-music v1.8.85）kg/util.js 的 signatureParams，
    // 用 node 跑同一组参数算出来的 —— 换实现时这组向量必须原地不变。
    const q1 =
        'appid=1058&specialid=0&global_specialid=8268942&format=jsonp'
        '&srcappid=2919&clientver=20000&clienttime=1586163242519'
        '&mid=1586163242519&uuid=1586163242519&dfid=-';
    const q2 =
        'appid=1058&global_specialid=8268942&specialid=0&plat=0'
        '&version=8000&page=2&pagesize=30&srcappid=2919&clientver=20000'
        '&clienttime=1586163263991&mid=1586163263991&uuid=1586163263991'
        '&dfid=-';

    test('三组固定向量与 LX 一致', () {
      expect(kugouSignature(q1), 'fabbdcbeab0772028c824ce5c66963a8');
      expect(kugouSignature(q2), '44f1ff05e69a213e6f73fd6dc6191658');
      expect(
        kugouSignature(
          'dfid=-&appid=1005&mid=0&clientver=20109'
          '&clienttime=640612895&uuid=-',
        ),
        '820a6ae93f80bc7edaf4590c89954893',
      );
    });

    test('参数顺序不影响签名（服务端按参数名排序）', () {
      final shuffled = q1.split('&').reversed.join('&');
      expect(kugouSignature(shuffled), kugouSignature(q1));
    });

    test('body 参与签名，空 body 与有 body 结果不同', () {
      expect(kugouSignature(q1, body: '{"a":1}'), isNot(kugouSignature(q1)));
    });

    test('kugouSignedQuery 在尾部追加 signature', () {
      final signed = kugouSignedQuery(q1);
      expect(signed, q1 + '&signature=' + kugouSignature(q1));
      expect(signed, startsWith(q1));
    });
  });

  group('酷狗档位牌', () {
    test('sqhash / 320hash / hash 三级判定', () {
      expect(kugouQualityOf({'sqhash': 'A', 'hash': 'B'}), '无损');
      expect(kugouQualityOf({'320hash': 'C', 'hash': 'B'}), '320K');
      expect(kugouQualityOf({'hash': 'B'}), '128K');
      expect(kugouQualityOf(const {}), '');
    });

    test('parseRankSongs 出来的歌自带档位', () {
      final json = jsonDecode('''
{"data":{"info":[
 {"hash":"H1","sqhash":"S1","filename":"张三 - 甲","timelen":215000,"album_id":"9"},
 {"hash":"H2","320hash":"T2","filename":"李四 - 乙","timelen":180000}
]}}''');
      final songs = parseRankSongs(json);
      expect(songs.length, 2);
      expect(songs[0].quality, '无损');
      expect(songs[1].quality, '320K');
    });
  });

  group('歌单曲目取数', () {
    const v2Body = '''
{"data":{"total":2,"info":[
 {"hash":"AA","sqhash":"SS","filename":"甲 - 一","timelen":100000},
 {"hash":"BB","320hash":"TT","filename":"乙 - 二","timelen":120000}
]}}''';
    const legacyBody = '''
{"data":{"total":1,"info":[
 {"hash":"CC","filename":"丙 - 三","timelen":90000}
]}}''';

    test('签名口有数据时不碰老口子', () async {
      final uris = <String>[];
      final client = KugouMusicClient(
        getter: (uri, headers) async {
          uris.add(uri.toString());
          return v2Body;
        },
      );
      final songs = await client.songs(
        const MusicPlaylist(
          id: 8268942,
          name: '伤感情歌',
          source: MusicPlatform.kugou,
          kind: 'playlist',
        ),
      );
      expect(uris.length, 1);
      expect(uris.first, contains('/api/v5/special/song_v2?'));
      expect(uris.first, contains('signature='));
      expect(uris.first, contains('global_specialid=8268942'));
      expect(songs.length, 2);
      expect(songs.map((s) => s.quality), ['无损', '320K']);
    });

    test('签名口失败回退老口子（老口子不需要签名）', () async {
      final uris = <String>[];
      final client = KugouMusicClient(
        getter: (uri, headers) async {
          final u = uri.toString();
          uris.add(u);
          if (u.contains('song_v2')) return '{"errcode":20028}';
          return legacyBody;
        },
      );
      final songs = await client.songs(
        const MusicPlaylist(
          id: 1,
          name: 'gs',
          source: MusicPlatform.kugou,
          kind: 'playlist',
        ),
      );
      expect(uris.length, 2);
      expect(uris.last, contains('/api/v3/special/song?'));
      expect(songs.length, 1);
    });

    test('第二页签名口被频控时，老口子照样按 page=2 翻', () async {
      final uris = <String>[];
      final client = KugouMusicClient(
        getter: (uri, headers) async {
          final u = uri.toString();
          uris.add(u);
          if (u.contains('song_v2')) throw StateError('20028');
          return legacyBody;
        },
      );
      final songs = await client.songsPage(
        const MusicPlaylist(
          id: 1,
          name: 'gs',
          source: MusicPlatform.kugou,
          kind: 'playlist',
        ),
        offset: 40,
      );
      expect(songs.length, 1);
      expect(uris.length, 2);
      expect(uris.last, contains('/api/v3/special/song?'));
      expect(uris.last, contains('page=2'));
    });
  });
}
