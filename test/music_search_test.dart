import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_kugou.dart';
import 'package:gt_listen/music_netease.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_qq.dart';
import 'package:gt_listen/music_feed.dart' show MusicFeedException;
import 'package:gt_listen/music_search.dart';
import 'package:gt_listen/music_search_rows.dart';

/// 换源搜歌的契约。
///
/// 这张表判错一首的代价是往歌库里塞进别人的歌，所以两件事必须锁住：
/// 解析出来的 rid 能不能被播放链路认（QQ 要带歌名歌手、酷狗只存 128k hash），
/// 以及任何一家挂掉时只能退成空列表、不能把异常冒到表上。
const String _qqBody =
    '{"code":0,"data":{"song":{"list":['
    '{"songmid":"003XCSJ32AN5od","songname":"透明","interval":217,'
    '"albumname":"摩天动物园",'
    '"singer":[{"name":"G.E.M.邓紫棋"}]},'
    '{"songmid":"002second","songname":"透明 (Live)","interval":233,'
    '"albumname":"现场",'
    '"singer":[{"name":"G.E.M.邓紫棋"},{"name":"某人"}]},'
    '{"songmid":"","songname":"没 mid 的条目","interval":100},'
    '{"songmid":"003third","songname":"透明 (伴奏)","interval":217}'
    ']}}}';

const String _kugouBody =
    '{"status":1,"data":{"info":['
    '{"hash":"27fc1629","songname":"透明","singername":"G.E.M.邓紫棋",'
    '"album_name":"摩天动物园","duration":217,"album_id":35503028,'
    '"audio_id":889911},'
    '{"hash":"","songname":"空 hash","duration":10}'
    ']}}';

/// 带体积字段的 QQ 响应：音质与封面都从这几个字段推出来。
const String _qqRichBody =
    '{"code":0,"data":{"song":{"list":['
    '{"songid":1001,"songmid":"003flac","songname":"发如雪","interval":299,'
    '"albummid":"004Z8Ihr0JIu5s","albumname":"十一月的萧邦",'
    '"singer":[{"name":"周杰伦"}],'
    '"size128":4789176,"size320":11972641,"sizeflac":36226753,"sizeape":0},'
    '{"songid":1002,"songmid":"003320","songname":"夜曲","interval":226,'
    '"albummid":"","singer":[{"name":"周杰伦"}],"size320":9000000},'
    '{"songid":1003,"songmid":"003128","songname":"晴天","interval":269,'
    '"singer":[{"name":"周杰伦"}],"size128":3000000}'
    ']}}}';

/// 带三个哈希与 union_cover 的酷狗响应。
const String _kugouRichBody =
    '{"status":1,"data":{"info":['
    '{"hash":"h128a","sqhash":"hsq1","320hash":"h320a","songname":"发如雪",'
    '"singername":"周杰伦","album_name":"十一月的萧邦","duration":299,'
    '"album_id":1,"audio_id":11,'
    '"trans_param":{"union_cover":'
    '"http://imge.kugou.com/stdmusic/{size}/20250125/a.jpg"}},'
    '{"hash":"h128b","songname":"夜曲","singername":"周杰伦","duration":226,'
    '"trans_param":{"union_cover":'
    '"http://imge.kugou.com/stdmusic/{size}/b.jpg"}},'
    '{"hash":"h128c","320hash":"h320c","songname":"晴天","duration":269}'
    ']}}';

void main() {
  group('QQ 搜索解析', () {
    test('字段逐项对上，rid 用 qqRid 带上歌名歌手', () {
      final songs = parseQqSongSearch(_qqBody);
      expect(songs, hasLength(3));
      final s = songs.first;
      expect(s.name, '透明');
      expect(s.artist, 'G.E.M.邓紫棋');
      expect(s.album, '摩天动物园');
      expect(s.seconds, 217);
      expect(s.source, MusicPlatform.qq);
      expect(
        s.rid,
        qqRid('003XCSJ32AN5od', name: '透明', artist: 'G.E.M.邓紫棋', seconds: 217),
      );
    });

    test('多歌手用「 / 」连；缺 songmid 的条目被跳过', () {
      final songs = parseQqSongSearch(_qqBody);
      expect(songs[1].artist, 'G.E.M.邓紫棋 / 某人');
      // 第三条缺 songmid，被跳过；最后一条没有 singer，歌手为空串。
      expect(songs[2].name, '透明 (伴奏)');
      expect(songs[2].artist, '');
    });

    test('limit 截断在解析阶段就生效', () {
      expect(parseQqSongSearch(_qqBody, limit: 2), hasLength(2));
      expect(parseQqSongSearch(_qqBody, limit: 0), isEmpty);
    });

    test('结构不对回空列表，不抛', () {
      expect(parseQqSongSearch('{}'), isEmpty);
      expect(parseQqSongSearch('[]'), isEmpty);
    });
  });

  group('QQ 搜索解析：new_json 嵌套格式', () {
    const body =
        '{"code":0,"req":{"code":0,"data":{"body":{"song":{"list":['
        '{"mid":"003hires","name":"发如雪","id":1001,"interval":299,'
        '"album":{"mid":"004Z8Ihr0JIu5s","name":"十一月的萧邦"},'
        '"singer":[{"mid":"003SINGER","name":"周杰伦"}],'
        '"file":{"size_hires":90000000,"size_flac":36000000,'
        '"size_320mp3":11000000,"size_128mp3":4000000}},'
        '{"mid":"003flac","name":"夜曲","id":1002,"interval":226,'
        '"album":{"mid":"004FLAC","name":"我很忙"},'
        '"singer":[{"name":"周杰伦"}],'
        '"file":{"size_flac":35000000,"size_320mp3":10000000,'
        '"size_128mp3":3800000}},'
        '{"mid":"003320","name":"晴天","id":1003,"interval":269,'
        '"album":{"mid":"004320","name":"叶惠美"},'
        '"singer":[{"name":"周杰伦"}],'
        '"file":{"size_320mp3":9000000,"size_128mp3":3000000}},'
        '{"mid":"003128","name":"稻香","id":1004,"interval":223,'
        '"album":{"mid":"004128","name":"魔杰座"},'
        '"singer":[{"name":"周杰伦"}],'
        '"file":{"size_128mp3":2800000}}'
        ']}}}}}';

    test('req.data.body.song.list + 嵌套 album/file 全部认得', () {
      final hits = parseQqSongHits(body);
      expect(hits, hasLength(4));
      final first = hits.first.song;
      expect(first.name, '发如雪');
      expect(first.artist, '周杰伦');
      expect(first.album, '十一月的萧邦');
      expect(first.seconds, 299);
      expect(first.id, 1001);
      expect(
        first.cover,
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000004Z8Ihr0JIu5s.jpg',
      );
      expect(
        first.rid,
        qqRid('003hires', name: '发如雪', artist: '周杰伦', seconds: 299),
      );
      expect(hits.map((h) => h.quality), <String>['Hi-Res', '无损', '320K', '128K']);
    });
  });

  group('QQ 歌单解析：client_music_search_songlist', () {
    test('data.list[] 与字符串/数字 dissid 都能解析', () {
      const body = '''
      {"code":0,"data":{"list":[
        {"dissid":"7039749142","dissname":"夜跑","creator":{"name":"小张"},
         "imgurl":"http://qpic.y.qq.com/a.jpg","song_count":90,"listennum":12345},
        {"dissid":42,"dissname":"通勤","creator":{"name":"小李"},
         "imgurl":"http://qpic.y.qq.com/b.jpg","song_count":30}
      ]}}
      ''';
      final rows = parseQqPlaylists(body);
      expect(rows, hasLength(2));
      expect(rows.first.id, '7039749142');
      expect(rows.first.title, '夜跑');
      expect(rows.first.subtitle, '小张');
      expect(rows.first.cover, 'https://qpic.y.qq.com/a.jpg');
      expect(rows.first.meta, '90 首');
      expect(rows.last.id, '42');
    });
  });

  group('酷狗搜索解析', () {
    test('rid 只存 kg:<128k hash>，albumId 单独带出', () {
      final songs = parseKugouSongSearch(_kugouBody);
      expect(songs, hasLength(1));
      final s = songs.single;
      expect(s.name, '透明');
      expect(s.artist, 'G.E.M.邓紫棋');
      expect(s.album, '摩天动物园');
      expect(s.seconds, 217);
      expect(s.rid, kugouRid('27fc1629'));
      expect(kugouHashOf(s.rid), '27fc1629');
      expect(s.albumId, 35503028);
      expect(s.id, 889911);
      expect(s.source, MusicPlatform.kugou);
    });
  });

  group('网易云搜索映射', () {
    test('rid 现拼 wy:<id>，毫秒折算成秒', () {
      final songs = parseNeteaseSongs(const <NeteaseSong>[
        NeteaseSong(
          id: 1901371647,
          name: '透明',
          artist: 'G.E.M.邓紫棋',
          album: '摩天动物园',
          durationMs: 217000,
        ),
      ]);
      expect(songs, hasLength(1));
      expect(songs.single.rid, 'wy:1901371647');
      expect(songs.single.seconds, 217);
      expect(songs.single.source, MusicPlatform.netease);
    });

    test('空歌名跳过，limit 截断', () {
      final songs = parseNeteaseSongs(const <NeteaseSong>[
        NeteaseSong(id: 1, name: '  ', artist: '', album: '', durationMs: 0),
        NeteaseSong(id: 2, name: 'A', artist: '', album: '', durationMs: 0),
        NeteaseSong(id: 3, name: 'B', artist: '', album: '', durationMs: 0),
      ], limit: 1);
      expect(songs, hasLength(1));
      expect(songs.single.name, 'A');
    });
  });

  group('MusicSongSearch', () {
    test('QQ 走 soso 口子，关键词与条数进 query', () async {
      final seen = <Uri>[];
      final search = MusicSongSearch(
        getter: (uri, _) async {
          seen.add(uri);
          return _qqBody;
        },
      );
      addTearDown(search.dispose);
      final songs = await search.search(MusicPlatform.qq, ' 透明 G.E.M.邓紫棋 ');
      expect(songs, hasLength(3));
      final q = seen.single.queryParameters;
      expect(q['w'], '透明 G.E.M.邓紫棋');
      expect(q['n'], '3');
      expect(q['format'], 'json');
      expect(seen.single.host, 'shc.y.qq.com');
    });

    test('酷狗走 mobilecdn 口子，pagesize 跟 limit', () async {
      final seen = <Uri>[];
      final search = MusicSongSearch(
        getter: (uri, _) async {
          seen.add(uri);
          return _kugouBody;
        },
      );
      addTearDown(search.dispose);
      final songs = await search.search(MusicPlatform.kugou, '透明', limit: 5);
      expect(songs, hasLength(1));
      expect(seen.single.host, 'mobilecdn.kugou.com');
      expect(seen.single.queryParameters['pagesize'], '5');
      expect(seen.single.queryParameters['keyword'], '透明');
    });

    test('空关键词不发请求', () async {
      var called = 0;
      final search = MusicSongSearch(
        getter: (uri, _) async {
          called++;
          return _qqBody;
        },
      );
      addTearDown(search.dispose);
      expect(await search.search(MusicPlatform.qq, '   '), isEmpty);
      expect(called, 0);
    });

    test('取文失败吞成空列表', () async {
      final search = MusicSongSearch(
        getter: (uri, _) async => throw const SocketException('boom'),
      );
      addTearDown(search.dispose);
      expect(await search.search(MusicPlatform.kugou, '透明'), isEmpty);
    });

    test('响应不是 JSON 也吞成空列表', () async {
      final search = MusicSongSearch(getter: (uri, _) async => '<html>');
      addTearDown(search.dispose);
      expect(await search.search(MusicPlatform.qq, '透明'), isEmpty);
    });
  });

  // ── 搜索页新增：音质、封面、跨源合并、歌单 ──────────────────────────
  //
  // 这几条锁的是「列表上那一行说得对不对」：音质标签来自体积字段和哈希，
  // 封面靠 albummid / union_cover 现拼，合并时**不许**跨源去重。
  group('QQ 音质与封面', () {
    test('flac/ape 体积 → 无损，320 / 128 依次落档', () {
      final hits = parseQqSongHits(_qqRichBody);
      expect(hits.map((h) => h.quality), <String>['无损', '320K', '128K']);
    });

    test('albummid 拼 T002 封面，缺 albummid 就留空', () {
      final hits = parseQqSongHits(_qqRichBody);
      expect(
        hits.first.song.cover,
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000'
        '004Z8Ihr0JIu5s.jpg',
      );
      expect(hits[1].song.cover, isEmpty);
    });

    test('hits 默认每平台十五首，比换源那档宽', () {
      expect(kMusicSearchLimit, 15);
      expect(parseQqSongHits(_qqRichBody), hasLength(3));
      expect(parseQqSongHits(_qqRichBody, limit: 1), hasLength(1));
    });

    test('size_new / size_hires：母带与全景声不被低档体积抢先匹配', () {
      String badge(String song) => parseQqSongHits(
        '{"code":0,"data":{"song":{"list":[$song]}}}',
      ).single.quality;

      // ZQ24 出现在 ZPLY 之前也不能把母带误报成 24bit/128K。
      expect(
        badge(
          '{"songmid":"m1","songname":"母带","interval":200,'
          '"file":{"size_new":[123456,0,0],"sizehires":999}}',
        ),
        '母带',
      );
      expect(
        badge(
          '{"songmid":"m2","songname":"全景声","interval":200,'
          '"size_new":[0,123456,0]}',
        ),
        '全景声',
      );
      expect(
        badge(
          '{"songmid":"m3","songname":"Hi-Res","interval":200,'
          '"size_hires":123456}',
        ),
        'Hi-Res',
      );
      // 老字段仍然有效：无损不能被新字段抢先吞掉。
      expect(
        badge(
          '{"songmid":"m4","songname":"无损","interval":200,'
          '"sizeflac":36226753}',
        ),
        '无损',
      );
    });
  });

  group('酷狗音质与封面', () {
    test('sqhash → 无损，只剩 320hash → 320K，只剩 hash → 128K', () {
      final hits = parseKugouSongHits(_kugouRichBody);
      expect(hits.map((h) => h.quality), <String>['无损', '128K', '320K']);
    });

    test('union_cover 的 {size} 换成 240，http 升 https', () {
      final hits = parseKugouSongHits(_kugouRichBody);
      expect(
        hits.first.song.cover,
        'https://imge.kugou.com/stdmusic/240/20250125/a.jpg',
      );
      // 没有 trans_param 的条目不给封面，也不抛。
      expect(hits[2].song.cover, isEmpty);
    });
  });

  group('searchAll 跨源合并', () {
    test('按平台顺序拼、同歌名不同源各留一条', () async {
      final seen = <String>[];
      final search = MusicSongSearch(
        getter: (uri, _) async {
          seen.add(uri.host);
          return switch (uri.host) {
            'shc.y.qq.com' => _qqRichBody,
            'mobilecdn.kugou.com' => _kugouRichBody,
            _ => throw const SocketException('no netease'),
          };
        },
      );
      addTearDown(search.dispose);

      final hits = await search.searchAll(
        '发如雪',
        platforms: const <MusicPlatform>[MusicPlatform.qq, MusicPlatform.kugou],
      );
      expect(hits, hasLength(6));
      // 「发如雪」两家各一条 —— 搜索页要回答「哪家有什么」，去重就把另一家藏了。
      expect(hits.where((h) => h.song.name == '发如雪'), hasLength(2));
      expect(
        hits.take(3).every((h) => h.song.source == MusicPlatform.qq),
        isTrue,
      );
      expect(seen, <String>['shc.y.qq.com', 'mobilecdn.kugou.com']);
    });

    test('一家挂住只退成空表，另一家照常返回', () async {
      final search = MusicSongSearch(
        getter: (uri, _) async {
          if (uri.host == 'mobilecdn.kugou.com') {
            throw const SocketException('boom');
          }
          return _qqRichBody;
        },
      );
      addTearDown(search.dispose);
      final hits = await search.searchAll(
        '发如雪',
        platforms: const <MusicPlatform>[MusicPlatform.qq, MusicPlatform.kugou],
      );
      expect(hits, hasLength(3));
      expect(hits.every((h) => h.song.source == MusicPlatform.qq), isTrue);
    });

    test('空关键词不发任何请求', () async {
      var called = 0;
      final search = MusicSongSearch(
        getter: (uri, _) async {
          called++;
          return _qqRichBody;
        },
      );
      addTearDown(search.dispose);
      expect(await search.searchAll('   '), isEmpty);
      expect(called, 0);
    });
  });

  group('歌单搜索结果', () {
    test('parseNeteasePlaylists：tag 留空，创建者进 desc', () {
      final rows = parseNeteasePlaylists(const <NeteasePlaylistRow>[
        NeteasePlaylistRow(
          id: 123,
          name: '华语流行',
          cover: 'https://p1.music.126.net/a.jpg',
          trackCount: 90,
          playCount: 12000,
          creator: '小张',
        ),
      ]);
      final pl = rows.single;
      expect(pl.subtitle, '90 首');
      expect(pl.desc, '小张');
      expect(pl.cover, 'https://p1.music.126.net/a.jpg');
      expect(pl.playCount, 12000);
      expect(pl.source, MusicPlatform.netease);
    });

    test('parseNeteasePlaylists 按 limit 截断，空表原样返回', () {
      const rows = <NeteasePlaylistRow>[
        NeteasePlaylistRow(id: 1, name: 'A', trackCount: 1),
        NeteasePlaylistRow(id: 2, name: 'B', trackCount: 2),
      ];
      expect(parseNeteasePlaylists(rows, limit: 1), hasLength(1));
      expect(parseNeteasePlaylists(const <NeteasePlaylistRow>[]), isEmpty);
    });

    test('parsePlaylist：http 封面升 https，creator.nickname 取出来', () {
      final row = NeteaseClient.parsePlaylist(<String, dynamic>{
        'id': 7,
        'name': '夜跑',
        'coverImgUrl': 'http://p1.music.126.net/x.jpg',
        'trackCount': 30,
        'playCount': 999,
        'creator': <String, dynamic>{'nickname': '阿伟'},
      });
      expect(row, isNotNull);
      expect(row!.cover, 'https://p1.music.126.net/x.jpg');
      expect(row.creator, '阿伟');
      expect(row.trackCount, 30);
      expect(row.playCount, 999);
    });

    test('parsePlaylist：缺 id / 缺名字回 null', () {
      expect(
        NeteaseClient.parsePlaylist(<String, dynamic>{'name': 'A'}),
        isNull,
      );
      expect(
        NeteaseClient.parsePlaylist(<String, dynamic>{'id': 0, 'name': 'A'}),
        isNull,
      );
      expect(
        NeteaseClient.parsePlaylist(<String, dynamic>{'id': 5, 'name': ' '}),
        isNull,
      );
    });
  });

  // ── 四类型 × 五平台：每家一份解析契约 ──────────────────────────────
  //
  // 这一层的判错代价是「表上多一行假的」或「少一行真的」，所以每条都拿真实
  // 响应里能出现的最小片段来钉字段映射（包括酷我那套单引号 JS 字面量）。
  group('网易云专辑 / 艺术家', () {
    test('专辑：artist.name 进副标题，size 折成 N 首', () {
      final rows = parseNeteaseAlbums(
        '{"code":200,"result":{"albums":[{"id":1,"name":"魔杰座",'
        '"picUrl":"http://p1.music.126.net/a.jpg","size":10,'
        '"artist":{"name":"周杰伦"}}]}}',
      );
      final row = rows.single;
      expect(row.kind, MusicSearchKind.album);
      expect(row.title, '魔杰座');
      expect(row.subtitle, '周杰伦');
      expect(row.meta, '10 首');
      // 封面统一升 https：http 的图在 Android 9+ 会被拦。
      expect(row.cover, 'https://p1.music.126.net/a.jpg');
      expect(row.song, isNull);
    });

    test('歌手：alias 用「 / 」连，albumSize 优先于 musicSize', () {
      final rows = parseNeteaseArtists(
        '{"result":{"artists":[{"id":2,"name":"周杰伦",'
        '"picUrl":"http://p1.music.126.net/b.jpg","albumSize":30,'
        '"musicSize":400,"alias":["Jay","周董"]}]}}',
      );
      final row = rows.single;
      expect(row.kind, MusicSearchKind.artist);
      expect(row.subtitle, 'Jay / 周董');
      expect(row.meta, '30 张专辑');
    });
  });

  group('QQ 专辑 / 艺术家', () {
    const String smartbox =
        '{"code":0,"data":{"album":{"count":1,"itemlist":['
        '{"id":11,"mid":"002mid","name":"魔杰座","singer":"周杰伦"}]},'
        '"singer":{"count":1,"itemlist":['
        '{"id":22,"mid":"003mid","name":"周杰伦","pic":""}]}}}';

    test('smartbox 的专辑取 data.album.itemlist', () {
      final rows = parseQqSmartbox(smartbox, kind: MusicSearchKind.album);
      expect(rows.single.title, '魔杰座');
      expect(rows.single.subtitle, '周杰伦');
      // 专辑封面靠 albummid 现拼 T002 那张。
      expect(rows.single.cover, contains('002mid'));
    });

    test('smartbox 的歌手取 data.singer.itemlist', () {
      final rows = parseQqSmartbox(smartbox, kind: MusicSearchKind.artist);
      expect(rows.single.id, '22');
      expect(rows.single.kind, MusicSearchKind.artist);
    });

    test('歌单：dissid 是字符串也要认，挂上 playlist 才能点开', () {
      final rows = parseQqPlaylists(
        '{"code":0,"req":{"data":{"body":{"songlist":{"list":['
        '{"dissid":"7039749142","dissname":"百听不厌的周杰伦",'
        '"imgurl":"http://qpic.y.qq.com/music_cover/a/300?n=1",'
        '"creator":{"name":"今晚月色很美","encrypt_uin":"encHost123"},'
        '"songnum":99,"listennum":417505573}]}}}}}',
      );
      final row = rows.single;
      expect(row.id, '7039749142');
      expect(row.title, '百听不厌的周杰伦');
      expect(row.subtitle, '今晚月色很美');
      expect(row.meta, '99 首');
      // http 封面统一升 https：Android 9+ 明文会被拦。
      expect(row.cover, startsWith('https://qpic.y.qq.com/'));
      expect(row.playlist, isNotNull);
      expect(row.playlist!.kind, 'playlist');
      expect(row.playlist!.mid, 'encHost123');
      expect(row.playlist!.trackCount, 99);
      expect(row.playlist!.source, MusicPlatform.qq);
    });

    test('歌手专辑列表：albumMid 拼 T002 封面，publishDate 取年份', () {
      final rows = parseQqAlbumList(
        '{"code":0,"req":{"data":{"albumList":['
        '{"albumMid":"003RMaRI1iFoYd","albumName":"周杰伦的床边故事",'
        '"albumTranName":"Jay Chou\'s Bedtime Stories",'
        '"publishDate":"2016-06-24","albumType":"录音室专辑",'
        '"singerName":"周杰伦"}]}}}',
      );
      final row = rows.single;
      expect(row.id, '003RMaRI1iFoYd');
      expect(row.title, '周杰伦的床边故事');
      expect(row.subtitle, '周杰伦');
      expect(row.meta, '2016');
      expect(row.cover, contains('T002R300x300M000003RMaRI1iFoYd'));
    });

    test('smartbox 与专辑列表合并时按标题去重，先到的留着', () {
      final rows = mergeAlbumRows(
        const <MusicSearchRow>[
          MusicSearchRow(
            kind: MusicSearchKind.album,
            source: MusicSearchSource.qq,
            id: '11',
            title: '七里香',
          ),
        ],
        const <MusicSearchRow>[
          MusicSearchRow(
            kind: MusicSearchKind.album,
            source: MusicSearchSource.qq,
            id: '002mid',
            title: ' 七里香 ',
          ),
          MusicSearchRow(
            kind: MusicSearchKind.album,
            source: MusicSearchSource.qq,
            id: '003mid',
            title: '我很忙',
          ),
        ],
        15,
      );
      expect(<String>[for (final r in rows) r.title], <String>['七里香', '我很忙']);
      expect(rows.first.id, '11');
    });
  });

  group('酷狗歌单 / 专辑 / 艺术家', () {
    test('歌单只认 special：带上 playlist 以便点开', () {
      final rows = parseKugouPlaylists(
        '{"status":1,"data":{"info":[{"specialid":123,"specialname":"夜跑",'
        '"nickname":"小张","songcount":90,"playcount":12000,'
        '"imgurl":"http://imge.kugou.com/soft/collection/{size}/x.jpg"}]}}',
      );
      final row = rows.single;
      expect(row.meta, '90 首');
      expect(row.cover, 'https://imge.kugou.com/soft/collection/240/x.jpg');
      // openable：酷狗详情页走 /special/song?specialid=，所以 kind 必须是 special。
      expect(row.playlist, isNotNull);
      expect(row.playlist!.kind, 'special');
      expect(row.playlist!.source, MusicPlatform.kugou);
    });

    test('专辑：songcount 进右侧，缺 albumid 跳过', () {
      final rows = parseKugouAlbums(
        '{"status":1,"data":{"info":[{"albumid":7,"albumname":"魔杰座",'
        '"singername":"周杰伦","songcount":10},'
        '{"albumid":0,"albumname":"坏数据"}]}}',
      );
      expect(rows, hasLength(1));
      expect(rows.single.meta, '10 首');
    });

    test('歌手：data 是数组，只有名字与 id', () {
      final rows = parseKugouArtists(
        '{"status":1,"data":[{"singername":"周杰伦","singerid":3520}]}',
      );
      expect(rows.single.title, '周杰伦');
      expect(rows.single.cover, isEmpty);
    });
  });

  group('酷我四类（单引号 JS 字面量）', () {
    const String songs =
        "{'TOTAL':'2','SHOW':'1','HITMODE':'av','abslist':["
        "{'NAME':'花海&nbsp;','ARTIST':'周杰伦','ALBUM':'魔杰座',"
        "'DURATION':'210','DC_TARGETID':'474678847',"
        "'MUSICRID':'MUSIC_474678847','FORMATS':'MP3128|MP3H|FLAC|AAC48'},"
        "{'NAME':'没有 rid 的条目','ARTIST':'某人'}]}";

    test('歌曲：rid 只留数字，FORMATS 推音质，实体被剥掉', () {
      final rows = parseKuwoSongs(songs);
      final row = rows.single;
      expect(row.title, '花海');
      expect(row.subtitle, '周杰伦');
      expect(row.quality, '无损');
      expect(row.meta, '3:30');
      expect(row.song, isNotNull);
      expect(row.song!.rid, '474678847');
      expect(row.song!.source, MusicPlatform.kuwo);
    });

    test('歌单：挂上 playlist（nplserver pl.svc 按 id 拉曲目）', () {
      final rows = parseKuwoPlaylists(
        "{'abslist':[{'name':'夜跑','DC_TARGETID':'99',"
        "'DC_TARGETTYPE':'songlist','nickname':'小张','songnum':'90',"
        "'hts_pic':'http://img1.kuwo.cn/p.jpg'}]}",
      );
      final row = rows.single;
      expect(row.meta, '90 首');
      expect(row.cover, 'https://img1.kuwo.cn/p.jpg');
      expect(row.playlist, isNotNull);
      expect(row.playlist!.kind, 'playlist');
      expect(row.playlist!.id, 99);
      expect(row.playable, isFalse);
    });

    test('专辑：name 兜底到 albumname，musiccnt 折成 N 首', () {
      final rows = parseKuwoAlbums(
        "{'albumlist':[{'albumname':'魔杰座','albumid':'55','artist':'周杰伦',"
        "'musiccnt':'10'}]}",
      );
      expect(rows.single.title, '魔杰座');
      expect(rows.single.meta, '10 首');
    });

    test('专辑：艺人里的 \\u0026 转义要还原成 &', () {
      final rows = parseKuwoAlbums(
        "{'albumlist':[{'albumname':'Six Degrees','albumid':'77',"
        "'artist':'派伟俊"
        r'\u0026'
        "周杰伦','musiccnt':'1'}]}",
      );
      expect(rows.single.subtitle, '派伟俊&周杰伦');
    });

    test('歌手：封面是 BASEPICPATH + PICPATH', () {
      final rows = parseKuwoArtists(
        "{'BASEPICPATH':'http://img1.kuwo.cn/star/starheads/',"
        "'abslist':[{'ARTIST':'周杰伦','ARTISTID':'336','COUNTRY':'中国',"
        "'ALBUMNUM':'30','SONGNUM':'400','PICPATH':'336.jpg'}]}",
      );
      final row = rows.single;
      expect(row.title, '周杰伦');
      expect(row.meta, '30 张专辑');
      // 封面统一升 https（http 的图在 Android 9+ 会被拦）。
      expect(row.cover, 'https://img1.kuwo.cn/star/starheads/336.jpg');
    });

    test('kuwoItems 跳过字符串里的括号与转义引号', () {
      final items = kuwoItems(
        "{'abslist':[{'NAME':'a)b','ARTIST':'x'},"
            "{'NAME':'c','ARTIST':'y'}]}",
        'abslist',
      );
      expect(items, hasLength(2));
      expect(items.first['NAME'], 'a)b');
    });
  });

  group('咪咕歌曲 / 专辑 / 歌手', () {
    test('歌曲：id 优先 contentId，副标题是「歌手 · 专辑」，不挂 song', () {
      final rows = parseMiguSongs(
        '{"code":"000000","songResultData":{"totalCount":1,"result":['
        '{"id":"6200","contentId":"C1","name":"花海",'
        '"singers":[{"id":"s1","name":"周杰伦"}],'
        '"albums":[{"id":"a1","name":"魔杰座"}],'
        '"imgItems":[{"imgSizeType":"01","img":"https://d.migu.cn/x.webp"}]}'
        ']}}',
      );
      final row = rows.single;
      expect(row.id, 'C1');
      expect(row.subtitle, '周杰伦 · 魔杰座');
      expect(row.cover, 'https://d.migu.cn/x.webp');
      // 播放口要 sign：匿名拿不到试听地址，所以这一行只检索。
      expect(row.song, isNull);
      expect(row.playable, isFalse);
    });

    test('专辑：publishDate 放进右侧小字', () {
      final rows = parseMiguAlbums(
        '{"albumResultData":{"result":[{"id":"a1","name":"魔杰座",'
        '"singer":"周杰伦","publishDate":"2008-10-15"}]}}',
      );
      expect(rows.single.meta, '2008-10-15');
      expect(rows.single.subtitle, '周杰伦');
    });

    test('歌单：从广场渲染树里抠卡片，命中词的排前面', () {
      const body =
          '{"code":"000000","data":{"contents":[{"contents":['
          '{"view":"ZJ-SongList-Item","txt":"慢歌精选","img":"https://d/x.png",'
          '"action":"mgmusic://song-list-info?id=111"},'
          '{"view":"ZJ-SongList-Item","txt":"周杰伦金曲","img":"https://d/y.png",'
          '"action":"mgmusic://song-list-info?id=222"}]}]}}';
      final rows = parseMiguSquarePlaylists(body, keyword: '周杰伦', limit: 5);
      expect(
        <String>[for (final r in rows) r.title],
        <String>['周杰伦金曲', '慢歌精选'],
      );
      expect(rows.first.id, '222');
      expect(rows.first.meta, '命中');
      expect(rows.last.meta, '推荐');
      expect(rows.first.cover, 'https://d/y.png');
    });

    test('歌手：只有 id / name', () {
      final rows = parseMiguArtists(
        '{"singerResultData":{"result":[{"id":"s1","name":"周杰伦"}]}}',
      );
      expect(rows.single.id, 's1');
      expect(rows.single.title, '周杰伦');
    });
  });

  group('咪咕 PC 新口', () {
    test('歌曲：裸数组、补全封面、取最高档位', () {
      final rows = parseMiguPcSongs(
        '[{"resourceType":"2","contentId":"C1","songId":"1140",'
        '"songName":"圣诞星","duration":182,"album":"圣诞星",'
        '"img1":"/data/oss/a.jpg",'
        '"singerList":[{"id":"112","name":"周杰伦"}],'
        '"audioFormats":[{"formatType":"PQ"},{"formatType":"SQ"}]}]',
      );
      final row = rows.single;
      expect(row.id, 'C1');
      expect(row.title, '圣诞星');
      expect(row.subtitle, '周杰伦 · 圣诞星');
      expect(row.cover, 'https://d.musicapp.migu.cn/data/oss/a.jpg');
      expect(row.meta, '3:02');
      expect(row.quality, '无损');
      // 咪咕歌现在可播：挂 mg rid，走 lx-mg 音源。
      expect(row.playable, isTrue);
      expect(row.song, isNotNull);
      expect(row.song!.source, MusicPlatform.migu);
      expect(row.song!.rid, 'mg:C1');
      expect(row.song!.seconds, 182);
    });

    test('歌曲：带 copyrightId 时 rid 是 mg:<contentId>:<copyrightId>', () {
      final rows = parseMiguPcSongs(
        '[{"contentId":"C1","copyrightId":"60054704965","songName":"花海",'
        '"duration":200,"album":"魔杰座",'
        '"singerList":[{"name":"周杰伦"}]}]',
      );
      expect(rows.single.playable, isTrue);
      expect(rows.single.song!.rid, 'mg:C1:60054704965');
    });

    test('专辑：data.result 取 id / 歌手 / 日期 / imgItems', () {
      final rows = parseMiguPcAlbums(
        '{"code":"000000","data":{"totalCount":1,"result":['
        '{"id":"A1","name":"太阳之子","singer":"周杰伦",'
        '"publishDate":"2026-03-25","imgItems":['
        '{"imgSizeType":"01","img":"https://d/x.png"}]}]}}',
      );
      final row = rows.single;
      expect(row.id, 'A1');
      expect(row.title, '太阳之子');
      expect(row.subtitle, '周杰伦');
      expect(row.cover, 'https://d/x.png');
      expect(row.meta, '2026-03-25');
    });

    test('音质徽章：ZPLY 母带、Z3D 全景声，都不被低档格式抢先', () {
      String badge(String formats) => parseMiguPcSongs(
        '[{"contentId":"C1","songName":"测试","duration":200,'
        '"audioFormats":$formats}]',
      ).single.quality;

      // ZQ24 排在 ZPLY 前面：按 rank 取最高档，母带不能被 24bit 抢走。
      expect(
        badge(
          '[{"formatType":"ZQ24"},{"formatType":"ZPLY"},'
          '{"formatType":"SQ"},{"formatType":"PQ"}]',
        ),
        '母带',
      );
      // 只有 Z3D 时必须报全景声，不能落到 PQ/128K。
      expect(badge('[{"formatType":"PQ"},{"formatType":"Z3D"}]'), '全景声');
    });

    test('歌手：data[] 取 singerId / singer / imgs，粉丝数折成万', () {
      final rows = parseMiguPcArtists(
        '{"code":"000000","data":[{"singerId":"112","singer":"周杰伦",'
        '"followNums":5990389,"imgs":[{"img":"https://d/s.png"}]}]}',
      );
      final row = rows.single;
      expect(row.id, '112');
      expect(row.title, '周杰伦');
      expect(row.subtitle, '599万 粉丝');
      expect(row.cover, 'https://d/s.png');
    });

    test('歌单：songListResultData.result 取 id / 名称 / 曲目数 / 封面', () {
      final rows = parseMiguPcPlaylists(
        '{"code":"000000","songListResultData":{"totalCount":1,"result":['
        '{"id":"233754996","name":"周杰伦精选100首","musicNum":"100",'
        '"playNum":"2155918","musicListPicUrl":"https://d/p.png"}]}}',
      );
      final row = rows.single;
      expect(row.id, '233754996');
      expect(row.title, '周杰伦精选100首');
      expect(row.subtitle, '咪咕歌单');
      expect(row.meta, '100 首');
      expect(row.cover, 'https://d/p.png');
    });

    test('rows() 咪咕歌曲走 PC 新口，不是旧的 search_all.do', () async {
      final uris = <Uri>[];
      final search = MusicSongSearch(
        getter: (uri, _) async {
          uris.add(uri);
          return '[{"contentId":"C1","songName":"圣诞星",'
              '"singerList":[{"name":"周杰伦"}]}]';
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.song,
        '周杰伦',
        sources: const <MusicSearchSource>[MusicSearchSource.migu],
      );
      expect(uris.single.host, 'app.u.nf.migu.cn');
      expect(uris.single.path, '/pc/resource/song/item/search/v1.0');
      expect(uris.single.queryParameters['text'], '周杰伦');
      expect(rows.single.title, '圣诞星');

      final hits = await search.hits(MusicPlatform.migu, '周杰伦', offset: 15);
      expect(hits, hasLength(1));
      expect(uris.last.queryParameters['pageNo'], '2');
    });
  });

  group('rows()：一个类型问多家', () {
    test('QQ 歌单走 POST：body 递给 musicu，dissid 认字符串', () async {
      final bodies = <String>[];
      final search = MusicSongSearch(
        poster: (uri, _, body) async {
          bodies.add(body);
          return '{"code":0,"req":{"data":{"body":{"songlist":{"list":['
              '{"dissid":"123","dissname":"夜跑","creator":{"name":"小张"},'
              '"imgurl":"http://qpic.y.qq.com/a.jpg","song_count":90}]}}}}}';
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.playlist,
        '夜跑',
        sources: const <MusicSearchSource>[MusicSearchSource.qq],
      );
      expect(rows.single.title, '夜跑');
      expect(rows.single.id, '123');
      expect(rows.single.meta, '90 首');
      expect(bodies.single, contains('DoSearchForQQMusicDesktop'));
      expect(bodies.single, contains('"search_type":3'));
    });

    test('musicu 回 req.code 2001 空列表时退到 shc 歌单兜底口', () async {
      final seen = <Uri>[];
      final search = MusicSongSearch(
        poster: (uri, _, body) async {
          seen.add(uri);
          return '{"code":0,"req":{"code":2001}}';
        },
        getter: (uri, _) async {
          seen.add(uri);
          return '{"code":0,"data":{"list":['
              '{"dissid":"888","dissname":"夜跑","creator":{"name":"小张"},'
              '"imgurl":"http://qpic.y.qq.com/fallback.jpg","song_count":66}]}}';
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.playlist,
        '夜跑',
        sources: const <MusicSearchSource>[MusicSearchSource.qq],
      );
      expect(seen, hasLength(2));
      expect(seen.first.host, 'u.y.qq.com');
      expect(seen.last.host, 'shc.y.qq.com');
      expect(seen.last.path, '/soso/fcgi-bin/client_music_search_songlist');
      expect(seen.last.queryParameters['remoteplace'], 'txt.yqq.playlist');
      expect(seen.last.queryParameters['query'], '夜跑');
      expect(seen.last.queryParameters['num_per_page'], '15');
      expect(rows.single.title, '夜跑');
      expect(rows.single.id, '888');
    });

    test('QQ 专辑：smartbox 不够时用歌手专辑列表补齐并去重', () async {
      final search = MusicSongSearch(
        getter: (uri, _) async =>
            '{"code":0,"data":{"album":{"itemlist":['
            '{"id":11,"mid":"002mid","name":"七里香","singer":"周杰伦"}]},'
            '"singer":{"itemlist":[{"id":22,"mid":"003SINGER","name":"周杰伦"}]}}}',
        poster: (uri, _, body) async {
          expect(body, contains('GetAlbumList'));
          expect(body, contains('003SINGER'));
          return '{"code":0,"req":{"data":{"albumList":['
              '{"albumMid":"002mid","albumName":"七里香","singerName":"周杰伦",'
              '"publishDate":"2004-08-03"},'
              '{"albumMid":"003mid","albumName":"我很忙","singerName":"周杰伦",'
              '"publishDate":"2007-11-02"}]}}}';
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.album,
        '周杰伦',
        sources: const <MusicSearchSource>[MusicSearchSource.qq],
      );
      expect(<String>[for (final r in rows) r.title], <String>['七里香', '我很忙']);
    });

    test('QQ 专辑首屏有独立建议时，第二页接上被挤出的专辑', () async {
      final search = MusicSongSearch(
        getter: (uri, _) async =>
            '{"data":{"album":{"itemlist":[{"id":11,"mid":"rec","name":"精选"}]},'
            '"singer":{"itemlist":[{"mid":"singer"}]}}}',
        poster: (uri, _, body) async {
          final params = jsonDecode(body)['req']['param'];
          final albums = [
            for (final name in ['甲', '乙', '丙', '丁'])
              {'albumMid': name, 'albumName': name},
          ];
          final page = albums.skip(params['begin']).take(params['num']);
          return jsonEncode({
            'req': {
              'data': {'albumList': page.toList()},
            },
          });
        },
      );
      addTearDown(search.dispose);
      final first = await search.rowsPage(
        MusicSearchKind.album,
        '歌手',
        offsets: const {MusicSearchSource.qq: 0},
        limit: 3,
      );
      final second = await search.rowsPage(
        MusicSearchKind.album,
        '歌手',
        offsets: first.next,
        limit: 3,
      );
      expect(first.rows.map((r) => r.title), ['精选', '甲', '乙']);
      expect(second.rows.map((r) => r.title), ['丙', '丁']);
      expect(second.next, isEmpty);
    });

    test('问到的源各自按自己的口子解析，顺序跟 sources', () async {
      final hosts = <String>[];
      final search = MusicSongSearch(
        getter: (uri, _) async {
          hosts.add(uri.host);
          return switch (uri.host) {
            'search.kuwo.cn' =>
              "{'abslist':[{'NAME':'花海','ARTIST':'周杰伦',"
                  "'DURATION':'210','DC_TARGETID':'474678847'}]}",
            _ => _qqRichBody,
          };
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.song,
        '花海',
        sources: const <MusicSearchSource>[
          MusicSearchSource.qq,
          MusicSearchSource.kuwo,
        ],
      );
      expect(rows, hasLength(4));
      expect(
        rows.take(3).every((r) => r.source == MusicSearchSource.qq),
        isTrue,
      );
      expect(rows.last.source, MusicSearchSource.kuwo);
      // 酷我的歌不带封面，解析完会再向 artistpicserver 按 rid 补一次。
      expect(hosts, <String>[
        'shc.y.qq.com',
        'search.kuwo.cn',
        'artistpicserver.kuwo.cn',
      ]);
    });

    test('酷我的歌没带封面，按 rid 去 artistpicserver 补一张', () async {
      final search = MusicSongSearch(
        getter: (uri, _) async {
          if (uri.host == 'search.kuwo.cn') {
            return "{'abslist':[{'NAME':'花海','ARTIST':'周杰伦',"
                "'DURATION':'210','DC_TARGETID':'474678847'}]}";
          }
          // 酷我老图床只有 http，回来还要换成 *.kuwo.cn 的 https。
          return 'http://img1.kwcdn.kuwo.cn/star/albumcover/500/a.jpg';
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.song,
        '花海',
        sources: const <MusicSearchSource>[MusicSearchSource.kuwo],
      );
      expect(
        rows.single.cover,
        'https://img1.kuwo.cn/star/albumcover/500/a.jpg',
      );
      expect(rows.single.song!.cover, rows.single.cover);
    });

    test('所有请求都失败时让页面重试，不能当作正常空页', () async {
      final search = MusicSongSearch(
        getter: (_, _) async => throw const SocketException('offline'),
      );
      addTearDown(search.dispose);
      for (final offset in [0, 15]) {
        await expectLater(
          search.rows(
            MusicSearchKind.song,
            '透明',
            sources: const [MusicSearchSource.qq, MusicSearchSource.kugou],
            offset: offset,
          ),
          throwsA(isA<MusicFeedException>()),
        );
      }
    });

    test('某来源暂时失败后补回原页，成功来源按各自进度翻页', () async {
      final qqPages = <String?>[];
      final kgPages = <String?>[];
      final search = MusicSongSearch(getter: (uri, _) async {
        if (uri.host == 'shc.y.qq.com') {
          qqPages.add(uri.queryParameters['p']);
          if (qqPages.length == 1) throw const SocketException('offline');
          return _qqBody;
        }
        kgPages.add(uri.queryParameters['page']);
        return _kugouBody;
      });
      addTearDown(search.dispose);
      const qq = MusicSearchSource.qq;
      const kg = MusicSearchSource.kugou;
      final first = await search.rowsPage(
        MusicSearchKind.song, '透明', offsets: {qq: 0, kg: 0}, limit: 1,
      );
      expect(first.failed, {qq});
      expect(first.next, {qq: 0, kg: 1});
      final second = await search.rowsPage(
        MusicSearchKind.song, '透明', offsets: first.next, limit: 1,
      );
      expect(second.failed, isEmpty);
      expect(qqPages, ['1', '1']);
      expect(kgPages, ['1', '2']);
      expect(second.rows.map((r) => r.platformRank), [0, 1]);
    });

    test('分类搜索第 2 页分别使用网易偏移、酷狗与咪咕页码、酷我零基页码', () async {
      final uris = <Uri>[];
      final search = MusicSongSearch(getter: (uri, _) async {
        uris.add(uri);
        return '{}';
      });
      addTearDown(search.dispose);
      await search.rows(MusicSearchKind.album, '夜曲', sources: const [
        MusicSearchSource.netease, MusicSearchSource.kugou,
        MusicSearchSource.migu, MusicSearchSource.kuwo,
      ], offset: 15, limit: 15);
      expect(uris, hasLength(4));
      expect(uris[0].queryParameters['offset'], '15');
      expect(uris[1].queryParameters['page'], '2');
      expect(uris[2].queryParameters['pageNo'], '2');
      expect(uris[3].queryParameters['pn'], '1');
    });

    test('一家挂了只退空这一家', () async {
      final search = MusicSongSearch(
        getter: (uri, _) async {
          if (uri.host == 'shc.y.qq.com') throw const SocketException('boom');
          return _kugouBody;
        },
      );
      addTearDown(search.dispose);
      final rows = await search.rows(
        MusicSearchKind.song,
        '透明',
        sources: const <MusicSearchSource>[
          MusicSearchSource.qq,
          MusicSearchSource.kugou,
        ],
      );
      expect(rows, hasLength(1));
      expect(rows.single.source, MusicSearchSource.kugou);
    });
  });

  test('歌手搜索：官方歌手排在用户自建同名歌手之前', () {
    final rows = parseNeteaseArtists(
      '{"result":{"artists":['
      '{"id":122200643,"name":"Jay","albumSize":65,"musicSize":71,'
      '"accountId":10050130380,"alias":["周杰伦","林俊杰","权志龙","章若楠"]},'
      '{"id":6452,"name":"周杰伦","albumSize":45,"musicSize":591,'
      '"alias":["Jay Chou","周董"]}'
      ']}}',
    );
    expect(rows.first.title, '周杰伦');
    expect(rows.first.subtitle, 'Jay Chou / 周董');
    expect(rows.last.title, 'Jay');
  });

  group('歌手搜索收口', () {
    MusicSearchRow ar(String name, {String alias = ''}) => MusicSearchRow(
      kind: MusicSearchKind.artist,
      source: MusicSearchSource.netease,
      id: '1',
      title: name,
      subtitle: alias,
    );

    test('搜「周杰伦」只留同名歌手，林俊杰/别名堆明星的假号都不出现', () {
      final out = filterArtistRows(<MusicSearchRow>[
        ar('周杰伦', alias: 'Jay Chou / 周董'),
        ar('林俊杰', alias: 'JJ Lin'),
        ar('Jay', alias: '周杰伦 / 林俊杰 / 权志龙'),
        ar('周杰伦👑'),
      ], '周杰伦');
      expect(out.map((e) => e.title).toList(), <String>['周杰伦', '周杰伦👑']);
    });

    test('英文关键词允许别名命中（Jay → 周杰伦）', () {
      final out = filterArtistRows(<MusicSearchRow>[
        ar('周杰伦', alias: 'Jay Chou / 周董'),
        ar('林俊杰', alias: 'JJ Lin'),
        ar('Jay'),
      ], 'Jay');
      expect(out.map((e) => e.title).toSet(), <String>{'周杰伦', 'Jay'});
    });

    test('没有标题命中时退到别名；别名也没有就原样返回', () {
      expect(
        filterArtistRows(<MusicSearchRow>[
          ar('周杰伦', alias: 'Jay Chou'),
          ar('林俊杰'),
        ], 'Chou').map((e) => e.title).toList(),
        <String>['周杰伦'],
      );
      final all = <MusicSearchRow>[ar('A'), ar('B')];
      expect(filterArtistRows(all, '不存在').length, 2);
    });
  });

  group('咪咕也能进 hits()：换源与「历史旧歌补 rid」都靠这条路', () {
    MusicSongSearch fake(String body) => MusicSongSearch(
      getter: (uri, headers) async {
        // 走的是 PC 新口，不是旧的 search_all.do。
        expect(uri.path, contains('/pc/resource/song/item/search'));
        return body;
      },
    );

    test('有 contentId 的行交回来，rid 是 mg:<contentId>[:<copyrightId>]', () async {
      final s = fake(
        '[{"contentId":"C1","copyrightId":"6005","songName":"花海",'
        '"duration":200,"album":"魔杰座","singerList":[{"name":"周杰伦"}],'
        '"audioFormats":[{"formatType":"SQ"}]}]',
      );
      try {
        final songs = await s.search(MusicPlatform.migu, '花海', limit: 5);
        expect(songs, hasLength(1));
        expect(songs.single.rid, 'mg:C1:6005');
        expect(songs.single.artist, '周杰伦');
        expect(songs.single.source, MusicPlatform.migu);
      } finally {
        s.dispose();
      }
    });

    test('没有 contentId 的行丢掉：交出去也播不了', () async {
      final s = fake('[{"songName":"没 id 的歌"}]');
      try {
        expect(await s.search(MusicPlatform.migu, '没 id 的歌'), isEmpty);
      } finally {
        s.dispose();
      }
    });
  });
}
