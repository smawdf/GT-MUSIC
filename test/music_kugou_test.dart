import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_kugou.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/music_search.dart' show parseKugouPlaylists;
import 'package:gt_listen/source.dart';

/// 酷狗的纯解析：榜单索引 / 曲目（rank 与 special 同形）/ 精选歌单 / 封面尺寸位。
void main() {
  group('parseToplists', () {
    test('data.info → 榜单，图片尺寸占位换成 240', () {
      final json = {
        'status': 1,
        'data': {
          'info': [
            {
              'rankid': 8888,
              'rankname': 'TOP500',
              'imgurl': 'http://imge.kugou.com/mobile/yueku/2015-11-23/{size}/xxx.jpg',
              'intro': '每天更新的总榜',
              'play_times': 123,
            },
            {
              'rankid': 6666,
              'rankname': '飙升榜',
              'imgurl': 'http://imge.kugou.com/mobile/yueku/6666.jpg',
            },
            {'rankname': '没有 rankid'},
          ],
        },
      };
      final list = parseToplists(json);
      expect(list.length, 2);
      expect(list.first.id, 8888);
      expect(list.first.name, 'TOP500');
      expect(list.first.cover.contains('/240/'), isTrue);
      expect(list.first.desc, '每天更新的总榜');
      expect(list.first.tag, '酷狗榜单');
      expect(list.first.isToplist, isTrue);
      // 没有 {size} 的图也统一升 https（http 在 Android 上会被明文策略拦掉）。
      expect(list[1].cover, 'https://imge.kugou.com/mobile/yueku/6666.jpg');
    });

    test('limit 截断与坏结构', () {
      final json = {
        'data': {
          'info': [
            for (var i = 1; i <= 4; i++) {'rankid': i, 'rankname': '榜$i'},
          ],
        },
      };
      expect(parseToplists(json, limit: 2).length, 2);
      expect(parseToplists({'data': 'x'}), isEmpty);
    });
  });

  test('榜单从 40 首首包切换为 50 首分页时只交回未读曲目', () async {
    final client = KugouMusicClient(
      coverLimit: 0,
      getter: (uri, _) async {
        final page = int.parse(uri.queryParameters['page']!);
        final size = int.parse(uri.queryParameters['pagesize']!);
        final start = (page - 1) * size;
        return jsonEncode({
          'data': {
            'info': [
              for (var i = start; i < start + size; i++)
                {'hash': 'H$i', 'songname': '歌曲 $i', 'timelen': 180000},
            ],
          },
        });
      },
    );
    addTearDown(client.close);
    const chart = MusicPlaylist(id: 1, name: '热歌', kind: 'toplist');
    final first = await client.songs(chart);
    final second = await client.songsPage(chart, offset: first.length);
    final third = await client.songsPage(chart, offset: first.length + second.length);
    expect(first, hasLength(40));
    expect(second, hasLength(10));
    expect([...first, ...second, ...third].map((s) => s.name),
        List.generate(100, (i) => '歌曲 $i'));
  });

  test('榜单过滤第 45 条无效数据后继续取到第 100 条', () async {
    final calls = <(int, int)>[];
    final client = KugouMusicClient(
      coverLimit: 0,
      getter: (uri, _) async {
        final page = int.parse(uri.queryParameters['page']!);
        final size = int.parse(uri.queryParameters['pagesize']!);
        calls.add((page, size));
        final start = (page - 1) * size;
        return jsonEncode({
          'data': {
            'info': [
              for (var i = start; i < start + size && i < 100; i++)
                {'hash': i == 44 ? '' : 'H$i', 'songname': '歌曲 $i', 'timelen': 180000},
            ],
          },
        });
      },
    );
    addTearDown(client.close);
    const chart = MusicPlaylist(id: 1, name: '热歌', kind: 'toplist');
    var page = await client.songs(chart) as MusicSongPage;
    final tracks = [...page];
    while (page.hasMore) {
      expect(calls.length, lessThan(5));
      page = await client.songsPage(chart, offset: page.nextOffset) as MusicSongPage;
      tracks.addAll(page);
    }
    expect(tracks.map((s) => s.name), [for (var i = 0; i < 100; i++) if (i != 44) '歌曲 $i']);
    expect(calls, [(1,40),(1,50),(2,50),(3,50)]);
  });

  test('从搜索打开的 special 歌单可翻页，整页无效时继续前进', () async {
    final playlist = parseKugouPlaylists(
      '{"status":1,"data":{"info":[{"specialid":123,"specialname":"夜跑","songcount":90}]}}',
    ).single.playlist!;
    final pages = <int>[];
    final client = KugouMusicClient(getter: (uri, _) async {
      final page = int.parse(uri.queryParameters['page']!);
      pages.add(page);
      return jsonEncode({'data':{'total':90, 'info':[
        for (var i = 0; i < (page == 2 ? 40 : 10); i++)
          {'hash':page == 2 ? '' : 'H$i','songname':'歌曲 $i'},
      ]}});
    });
    addTearDown(client.close);
    final result = await client.songsPage(playlist, offset: 40) as MusicSongPage;
    expect(pages, [2,3]);
    expect(result, hasLength(10));
    expect(result.nextOffset, 90);
    expect(result.hasMore, isFalse);
  });

  test('榜单业务失败向上抛出，不把失败当作末页', () async {
    final client = KugouMusicClient(getter: (_,_) async => '{"status":0,"errcode":20028}');
    addTearDown(client.close);
    await expectLater(client.songsPage(const MusicPlaylist(id: 1, name: '榜', kind: 'toplist'), offset: 50), throwsA(isA<MusicFeedException>()));
  });

  group('parseRankSongs', () {
    test('timelen 毫秒换算成秒，authors 优先、hash 变 rid', () {
      final json = {
        'status': 1,
        'data': {
          'info': [
            {
              'hash': '16FA2967EED5167DF55A5E7B54EF017B',
              'filename': '曾春年 - 爱情是伤感的',
              'authors': [
                {'author_name': '曾春年'},
              ],
              'timelen': 240000,
              'album_name': '爱情是伤感的',
              'album_id': 200513752,
              'audio_id': 998877,
            },
            {'filename': '没有 hash 的脏条目'},
          ],
        },
      };
      final songs = parseRankSongs(json);
      expect(songs.length, 1);
      final s = songs.first;
      expect(s.name, '爱情是伤感的');
      expect(s.artist, '曾春年');
      expect(s.seconds, 240);
      expect(s.album, '爱情是伤感的');
      expect(s.albumId, 200513752);
      expect(s.source, MusicPlatform.kugou);
      expect(s.rid, 'kg:16FA2967EED5167DF55A5E7B54EF017B');
      expect(s.playRid, 'kg:16FA2967EED5167DF55A5E7B54EF017B');
    });

    test('authors 为空时拆 filename 的「歌手 - 歌名」', () {
      final json = {
        'data': {
          'info': [
            {
              'hash': 'AABB',
              'filename': '群星 - 难忘今宵',
              'authors': <Object?>[],
              'timelen': 180000,
            },
          ],
        },
      };
      final s = parseRankSongs(json).single;
      expect(s.artist, '群星');
      expect(s.name, '难忘今宵');
    });

    test('只有 duration（秒）时也认', () {
      final json = {
        'data': {
          'info': [
            {'hash': 'CCDD', 'filename': '甲 - 乙', 'duration': 95},
          ],
        },
      };
      expect(parseRankSongs(json).single.seconds, 95);
    });
  });

  group('parsePlaylists', () {
    test('plist.list.info → 歌单，首曲 album_id 借来当封面 id', () {
      final json = {
        'plist': {
          'list': {
            'total': 600,
            'info': [
              {
                'specialid': 8304355,
                'specialname': '华语伤感',
                'playcount': 52000,
                'songcount': 30,
                'songs': [
                  {'album_id': 200513752},
                ],
              },
              {'specialid': 0, 'specialname': '坏条目'},
            ],
          },
        },
      };
      final list = parsePlaylists(json);
      expect(list.length, 1);
      final p = list.first;
      expect(p.id, 8304355);
      expect(p.name, '华语伤感');
      expect(p.trackCount, 30);
      expect(p.playCount, 52000);
      expect(p.albumId, 200513752);
      expect(p.desc, '听过 52000 次');
      expect(p.tag, '酷狗歌单');
      expect(p.isToplist, isFalse);
    });

    test('封面取 info.imgurl 的 {size} 档，别再把整排歌单留成占位音符', () {
      final json = {
        'plist': {
          'list': {
            'info': [
              {
                'specialid': 8304355,
                'specialname': '华语伤感',
                'imgurl':
                    'https://imgessl.kugou.com/custom/{size}/20210819/x.jpg',
                'songs': <Object?>[],
              },
              {'specialid': 8304356, 'specialname': '没有图'},
            ],
          },
        },
      };
      final list = parsePlaylists(json);
      expect(
        list.first.cover,
        'https://imgessl.kugou.com/custom/240/20210819/x.jpg',
      );
      expect(list[1].cover, '');
    });

    test('没有 specialname 时给个带 id 的默认名，不出现空卡片', () {
      final json = {
        'plist': {
          'list': {
            'info': [
              {'specialid': 12, 'songs': <Object?>[]},
            ],
          },
        },
      };
      expect(parsePlaylists(json).single.name, '酷狗精选 12');
      expect(parsePlaylists(json).single.albumId, 0);
    });
  });

  group('分类歌单（按名检索）', () {
    test('parseSpecialSearchPlaylists 读 data.info，封面换 240 档', () {
      final json = {
        'data': {
          'total': 1,
          'info': [
            {
              'specialid': 8304355,
              'specialname': '华语精选',
              'playcount': 100,
              'songcount': 20,
              'imgurl': 'https://imgessl.kugou.com/custom/{size}/x.jpg',
            },
            {'specialid': 0, 'specialname': '坏条目'},
          ],
        },
      };
      final list = parseSpecialSearchPlaylists(json);
      expect(list.length, 1);
      expect(list.first.name, '华语精选');
      expect(list.first.trackCount, 20);
      expect(list.first.playCount, 100);
      expect(list.first.cover, 'https://imgessl.kugou.com/custom/240/x.jpg');
    });

    test('cat=华语 走 search/special（keyword=华语），全部走 plist/index', () async {
      final uris = <Uri>[];
      Future<String> get(Uri uri, Map<String, String> h) async {
        uris.add(uri);
        if (uri.toString().contains('search/special')) {
          return '{"data":{"info":[{"specialid":1,"specialname":"华语精选","songcount":3}]}}';
        }
        return '{"plist":{"list":{"info":[]}}}';
      }

      final c = KugouMusicClient(getter: get);
      final rows = await c.playlists(cat: '华语');
      expect(rows.single.name, '华语精选');
      expect(uris.last.queryParameters['keyword'], '华语');
      expect(uris.last.toString(), contains('search/special'));

      await c.playlists();
      expect(uris.last.toString(), contains('plist/index'));
    });
  });

  group('kugouSongOf', () {
    test('缺 hash 或标题都返回 null', () {
      expect(kugouSongOf({'hash': '', 'filename': '甲 - 乙'}), isNull);
      expect(kugouSongOf({'hash': 'AA'}), isNull);
    });
  });

  group('kugouCover', () {
    test('空串给空串，无 {size} 原样返回，有则换 240', () {
      expect(kugouCover(''), '');
      // 统一升 https：http 图在 Android 9+ 会被系统拦掉（封面空白）。
      expect(kugouCover('http://a/b.jpg'), 'https://a/b.jpg');
      expect(
        kugouCover('http://imge.kugou.com/stdmusic/{size}/2026/x.jpg'),
        'https://imge.kugou.com/stdmusic/240/2026/x.jpg',
      );
    });
  });

  group('kugouRid / kugouHashOf', () {
    test('往返，非酷狗标识返回 null', () {
      expect(kugouRid('ABC'), 'kg:ABC');
      expect(kugouHashOf('kg:ABC'), 'ABC');
      expect(kugouHashOf('qq:ABC'), isNull);
      expect(kugouHashOf('kg:  '), isNull);
    });
  });

  group('kugouSourceSpec', () {
    test('官方直链只认 kg: 标识', () {
      final spec = kugouSourceSpec();
      expect(spec.id, 'kugou-direct');
      expect(spec.platform, '酷狗');
      expect(spec.accepts!('kg:ABC'), isTrue);
      expect(spec.accepts!('qq:ABC'), isFalse);
      expect(spec.trustedMaster, isTrue);
    });
  });

  group('resolveKugouRidLink 分档', () {
    test('320k：换 hash 走 trackercdn，不再拿 playInfo 那条 128k', () async {
      final urls = <Uri>[];
      final link = await resolveKugouRidLink(
        'kg:H128',
        quality: MusicQuality.k320,
        client: _JsonHttp(_tierReplies(), calls: urls),
      );
      expect(link.url, 'https://cdn/320.mp3');
      expect(link.quality, MusicQuality.k320);
      expect(
        urls.map((u) => u.queryParameters['hash']),
        contains('H320'),
        reason: '档位开关是 hash，不是 br 参数',
      );
    });

    test('Hi-Res/24Bit：取 highhash，回报实测 24Bit 档', () async {
      final link = await resolveKugouRidLink(
        'kg:H128',
        quality: MusicQuality.hires,
        client: _JsonHttp(_tierReplies()),
      );
      // highhash 那份就是 24bit flac，按实测回报 flac24bit（不是虚报 hires）。
      expect(link.url, 'https://cdn/hires.flac');
      expect(link.quality, MusicQuality.flac24bit);
    });

    test('全景声是网易云那一侧的档：在酷狗只退到无损，不跳档升级', () async {
      // 档位是 rank 比大小：全景声(4) 低于 24Bit(5)/Hi-Res(6)，所以连它们都不会试
      // —— 设置页根本不给酷狗出全景声这一项，这里只锁「越界档位不会悄悄升级」。
      final link = await resolveKugouRidLink(
        'kg:H128',
        quality: MusicQuality.atmos,
        client: _JsonHttp(_tierReplies()),
      );
      expect(link.url, 'https://cdn/flac.flac');
      expect(link.quality, MusicQuality.flac);
    });

    test('无损拿不到就往 320k 退，如实报 320k', () async {
      final link = await resolveKugouRidLink(
        'kg:H128',
        quality: MusicQuality.flac,
        client: _JsonHttp(_tierReplies(sqDenied: true)),
      );
      expect(link.url, 'https://cdn/320.mp3');
      expect(
        link.quality,
        MusicQuality.k320,
        reason: 'tracker 回 320043 bps mp3，不能把请求档位当结果',
      );
    });

    test('128k：只打一次 playInfo，用自带的直链', () async {
      final urls = <Uri>[];
      final link = await resolveKugouRidLink(
        'kg:H128',
        quality: MusicQuality.k128,
        client: _JsonHttp(_tierReplies(), calls: urls),
      );
      expect(urls.length, 1);
      expect(link.url, 'https://cdn/128.mp3');
      expect(link.quality, MusicQuality.k128);
    });

    test('单位要认对：playInfo 的 bitRate 是 kbps（1825 + flac = 24Bit）', () async {
      final link = await resolveKugouRidLink(
        'kg:H128',
        quality: MusicQuality.k128,
        client: _JsonHttp(_tierReplies(infoBitRate: 1825, infoExt: 'flac')),
      );
      expect(link.quality, MusicQuality.flac24bit);
    });

    test('版权曲一路被拒：抛 copyright 交给调度器换源', () async {
      await expectLater(
        resolveKugouRidLink(
          'kg:H128',
          quality: MusicQuality.hires,
          client: _JsonHttp(_tierReplies(allDenied: true)),
        ),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.copyright,
          ),
        ),
      );
    });

    test('标识解不开：报 invalidUrl，不去请求', () async {
      final urls = <Uri>[];
      await expectLater(
        resolveKugouRidLink(
          'qq:1',
          client: _JsonHttp(_tierReplies(), calls: urls),
        ),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.invalidUrl,
          ),
        ),
      );
      expect(urls, isEmpty);
    });
  });

  group('专辑 / 歌手曲目走对接口', () {
    String infoBody() => jsonEncode({
      'status': 1,
      'data': {
        'info': [
          {
            'hash': 'ABCDEF0123456789',
            'filename': '周杰伦 - 可爱女人',
            'timelen': 269000,
            'album_id': 0,
            'audio_id': 1,
          },
        ],
      },
    });

    test('kind=album 打 album/song?albumid=，hash 变 kg: rid', () async {
      final urls = <Uri>[];
      final client = KugouMusicClient(
        getter: (uri, _) async {
          urls.add(uri);
          return infoBody();
        },
      );
      const playlist = MusicPlaylist(id: 960399, name: 'Jay', kind: 'album');
      final songs = await client.songs(playlist);
      client.close();

      expect(urls.single.path, '/api/v3/album/song');
      expect(urls.single.queryParameters['albumid'], '960399');
      // 必须 http：https 的证书跟 mobilecdn 的域名对不上，握手就失败。
      expect(urls.single.scheme, 'http');
      expect(songs.single.name, '可爱女人');
      expect(songs.single.artist, '周杰伦');
      expect(songs.single.playRid, startsWith('kg:'));
    });

    test('kind=artist 打 singer/song?singerid=', () async {
      final urls = <Uri>[];
      final client = KugouMusicClient(
        getter: (uri, _) async {
          urls.add(uri);
          return infoBody();
        },
      );
      const playlist = MusicPlaylist(id: 3520, name: '周杰伦', kind: 'artist');
      final songs = await client.songs(playlist);
      client.close();

      expect(urls.single.path, '/api/v3/singer/song');
      expect(urls.single.queryParameters['singerid'], '3520');
      expect(songs.single.playRid, startsWith('kg:'));
    });

    test('kind=playlist 先走签名口 special/song_v2（带 signature）', () async {
      final urls = <Uri>[];
      final client = KugouMusicClient(
        getter: (uri, _) async {
          urls.add(uri);
          return infoBody();
        },
      );
      const playlist = MusicPlaylist(id: 21, name: '精选');
      await client.songs(playlist);
      client.close();

      expect(urls.single.host, 'mobiles.kugou.com');
      expect(urls.single.path, '/api/v5/special/song_v2');
      expect(urls.single.queryParameters['global_specialid'], '21');
      expect(urls.single.queryParameters['signature'], isNotEmpty);
    });

    test('签名口挂了退回 mobilecdn 的 special/song（老口子不带签名）', () async {
      final urls = <Uri>[];
      final client = KugouMusicClient(
        getter: (uri, _) async {
          urls.add(uri);
          // 频控/签名被改时服务端回的是一个没有 data.info 的 JSON。
          if (uri.path.contains('song_v2')) return '{"errcode":20028}';
          return infoBody();
        },
      );
      const playlist = MusicPlaylist(id: 21, name: '精选');
      final songs = await client.songs(playlist);
      client.close();

      expect(urls.length, 2);
      expect(urls.last.path, '/api/v3/special/song');
      expect(urls.last.queryParameters['specialid'], '21');
      expect(songs.single.playRid, startsWith('kg:'));
    });
  });

  group('首页每日推荐（酷狗要登录）', () {
    final daily = <String, Object?>{
      'status': 1,
      'data': {
        'song_list_size': 2,
        'song_list': [
          {
            'songname': '巴拉莱卡 (The Rod)(Live)',
            'author_name': '张靓颖、陈楚生',
            'album_name': '天赐的声音第七季 第1期',
            'hash': '87C41383E68111E5DA342E770BD8B3C5',
            'album_id': 195193434,
            'album_audio_id': 908571878,
            'time_length': 243,
            'hash_flac': 'FLACHASH',
            'trans_param': {
              'union_cover':
                  'http://imge.kugou.com/stdmusic/{size}/20260612/a.jpg',
            },
          },
          {
            'songname': '鸿门宴',
            'author_name': '李荣浩',
            'album_name': '黑马',
            'hash': '44874695DC04ECC07948471C1D372D35',
            'album_id': 106374641,
            'time_length': 260,
            'hash_320': 'H320',
          },
        ],
      },
    };

    test('parseKugouDailySongs：歌名/歌手/专辑/秒数/封面 240/档位', () {
      final songs = parseKugouDailySongs(daily);
      expect(songs.length, 2);
      final first = songs.first;
      expect(first.name, '巴拉莱卡 (The Rod)(Live)');
      expect(first.artist, '张靓颖、陈楚生');
      expect(first.album, '天赐的声音第七季 第1期');
      expect(first.seconds, 243);
      expect(first.cover, contains('/240/'));
      expect(first.quality, '无损');
      expect(first.playRid, 'kg:87C41383E68111E5DA342E770BD8B3C5');
      expect(first.albumId, 195193434);
      // 第二首没封面但有 320 档。
      expect(songs[1].cover, '');
      expect(songs[1].quality, '320K');
    });

    test('cookie 拆得出 token/userid 才走每日推荐，且不碰匿名榜', () async {
      final rankCalls = <Uri>[];
      final client = KugouMusicClient(
        cookie: 'token=tk; userid=99',
        getter: (uri, _) async {
          rankCalls.add(uri);
          return '{"data":{"info":[]}}';
        },
        dailySongs: (token, userid) async {
          expect(token, 'tk');
          expect(userid, 99);
          return parseKugouDailySongs(daily);
        },
      );
      final songs = await client.news();
      client.close();
      expect(songs.length, 2);
      expect(rankCalls, isEmpty);
    });

    test('每日推荐挂了就退回匿名 TOP500，不把首页留空', () async {
      final rankCalls = <Uri>[];
      final client = KugouMusicClient(
        cookie: 'token=tk; userid=99',
        getter: (uri, _) async {
          rankCalls.add(uri);
          return _oneRank('热歌', '歌手 - 热歌');
        },
        dailySongs: (token, userid) async => throw StateError('token 过期'),
      );
      final songs = await client.news();
      client.close();
      expect(rankCalls.single.path, '/api/v3/rank/song');
      expect(songs.single.name, '热歌');
    });

    test('没登录态直接用匿名榜，不去试每日推荐', () async {
      var dailyTried = false;
      final client = KugouMusicClient(
        getter: (uri, _) async => _oneRank('热歌', null),
        dailySongs: (token, userid) async {
          dailyTried = true;
          return const <MusicSong>[];
        },
      );
      await client.news();
      client.close();
      expect(dailyTried, isFalse);
    });

    test('kugouAuthOf：缺 token 或缺 userid 都算没登录', () {
      expect(kugouAuthOf('token=t; userid=1')?.userid, 1);
      expect(kugouAuthOf('token=t'), isNull);
      expect(kugouAuthOf('userid=1'), isNull);
      expect(kugouAuthOf(null), isNull);
    });
  });

  group('MusicClient 契约', () {
    test('KugouMusicClient 认自己是酷狗', () {
      final client = KugouMusicClient();
      expect(client.platform, MusicPlatform.kugou);
      expect(client, isA<MusicClient>());
      client.close();
    });
  });
}

/// 一条 rank/song 回包（App 里首页酷狗段的匿名兜底就是这个口子）。
String _oneRank(String name, String? filename) => jsonEncode(<String, Object?>{
  'data': <String, Object?>{
    'info': <Object?>[
      <String, Object?>{
        'hash': 'H1',
        'songname': name,
        'timelen': 180000,
        'filename': ?filename,
      },
    ],
  },
});

/// 假 HttpClient：按 URL 里的 hash 回不同档的 trackercdn 结果，playInfo 回固定
/// 一份。把 HttpClient 也假掉，是因为这一层真正的坑（哪个 hash 对应哪档、回报
/// 的是实测还是请求档）只有走完整条链才看得见。
class _JsonHttp implements HttpClient {
  _JsonHttp(this.reply, {List<Uri>? calls}) : calls = calls ?? <Uri>[];

  final String Function(Uri uri) reply;
  final List<Uri> calls;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    calls.add(url);
    return _Req(reply(url));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Req implements HttpClientRequest {
  _Req(this.body);

  final String body;

  @override
  HttpHeaders get headers => _Headers();

  @override
  Future<HttpClientResponse> close() async => _Resp(body);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Resp extends Stream<List<int>> implements HttpClientResponse {
  _Resp(this.body);

  final String body;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// playInfo 里带全四档 hash；trackercdn 按 hash 回对应的那一档。
String Function(Uri) _tierReplies({
  bool sqDenied = false,
  bool allDenied = false,
  int infoBitRate = 128,
  String infoExt = 'mp3',
  String infoUrl = 'https://cdn/128.mp3',
}) {
  const denied = '{"status":2}';
  final info = <String, Object?>{
    'status': allDenied ? 0 : 1,
    'url': allDenied ? '' : infoUrl,
    'bitRate': infoBitRate,
    'extName': infoExt,
    if (allDenied) 'error': '该歌曲没有可播放的版权',
    'extra': <String, Object?>{
      '128hash': 'H128',
      '320hash': 'H320',
      'sqhash': 'HSQ',
      'highhash': 'HHIGH',
    },
  };
  final trackers = <String, String>{
    'H320':
        '{"status":1,"bitRate":320043,"extName":"mp3",'
        '"url":["https://cdn/320.mp3"]}',
    'HSQ': sqDenied
        ? denied
        : '{"status":1,"bitRate":999391,"extName":"flac",'
              '"url":["https://cdn/flac.flac"]}',
    'HHIGH':
        '{"status":1,"bitRate":1824787,"extName":"flac",'
        '"url":["https://cdn/hires.flac"]}',
  };
  return (uri) {
    if (uri.path.contains('getSongInfo')) return jsonEncode(info);
    if (allDenied) return denied;
    return trackers[uri.queryParameters['hash']] ?? denied;
  };
}
