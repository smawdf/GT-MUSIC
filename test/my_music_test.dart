import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/my_music.dart';

/// 「我的音乐」这层的测试只做两件事：把服务端字段口径钉死（谁是「我喜欢」、
/// 谁算自建、谁算收藏），以及钉住「未登录不发请求、有缓存不重打」这两条
/// 界面依赖的行为。HTTP 出口用注入的假 getter，不起服务器。
void main() {
  setUp(clearMyMusicCache);

  String accountBody({int? accountId, int? profileUserId, String? nickname}) =>
      jsonEncode({
        'account': accountId == null ? null : {'id': accountId},
        'profile': profileUserId == null
            ? null
            : {'userId': profileUserId, 'nickname': nickname ?? '阿彪'},
      });

  Map<String, Object?> playlistJson({
    required int id,
    required String name,
    int? creator,
    int trackCount = 0,
    int specialType = 0,
    bool subscribed = false,
  }) => {
    'id': id,
    'name': name,
    'coverImgUrl': 'http://p1.music.126.net/$id.jpg',
    'trackCount': trackCount,
    'specialType': specialType,
    'creator': creator == null ? null : {'userId': creator},
    'subscribed': subscribed,
  };

  group('parseNeteaseAccount', () {
    test('登录态取 account.id 与 profile.nickname', () {
      final me = parseNeteaseAccount(
        accountBody(accountId: 42, profileUserId: 42, nickname: ' 阿彪 '),
      );
      expect(me, isNotNull);
      expect(me!.uid, '42');
      // 昵称两端空白要削掉：界面会直接把它当副标铺。
      expect(me.nickname, '阿彪');
    });

    test('只有 profile 时退回 profile.userId', () {
      final me = parseNeteaseAccount(accountBody(profileUserId: 7));
      expect(me?.uid, '7');
    });

    test('匿名（account 为 null）返回 null —— 这是常态，不是错误', () {
      expect(parseNeteaseAccount('{"account":null,"profile":null}'), isNull);
    });

    test('脏 body 不抛，返回 null', () {
      expect(parseNeteaseAccount('<html>502</html>'), isNull);
      expect(parseNeteaseAccount('[]'), isNull);
    });
  });

  group('parseNeteasePlaylists', () {
    test('specialType == 5 抽成 likedId，不留在歌单列表里', () {
      final body = jsonEncode({
        'playlist': [
          playlistJson(id: 900, name: '我喜欢的音乐', creator: 42, specialType: 5),
          playlistJson(id: 901, name: '夜里开车', creator: 42, trackCount: 12),
        ],
      });
      final r = parseNeteasePlaylists(body, '42');
      expect(r.likedId, 900);
      expect(r.playlists.map((p) => p.id), [901]);
      expect(r.playlists.single.subtitle, '12 首');
    });

    test('自建 / 收藏按 creator.userId 分，收藏的带「收藏」tag', () {
      final body = jsonEncode({
        'playlist': [
          playlistJson(id: 1, name: '自建', creator: 42, trackCount: 3),
          playlistJson(id: 2, name: '别人的', creator: 7, subscribed: true),
          playlistJson(id: 3, name: '别人的但没订阅', creator: 7),
        ],
      });
      final r = parseNeteasePlaylists(body, '42');
      expect(r.playlists.single.tag, '');
      expect(r.subscribed.single.id, 2);
      expect(r.subscribed.single.tag, '收藏');
      // 既不是自建又没订阅的那张不属于「我的」，丢掉。
      expect(r.playlists.length + r.subscribed.length, 2);
    });

    test('名字叫「我喜欢的音乐」但 specialType 不是 5，就当普通歌单', () {
      final body = jsonEncode({
        'playlist': [
          playlistJson(id: 5, name: '我喜欢的音乐', creator: 42, trackCount: 1),
        ],
      });
      final r = parseNeteasePlaylists(body, '42');
      expect(r.likedId, isNull);
      expect(r.playlists.single.id, 5);
    });

    test('脏 body / 缺字段一律跳过，不抛', () {
      expect(parseNeteasePlaylists('oops', '42').playlists, isEmpty);
      final body = jsonEncode({
        'playlist': [
          {'id': '900', 'name': 'id 是字符串'},
          {'id': 901},
          'not-a-map',
        ],
      });
      final r = parseNeteasePlaylists(body, '42');
      expect(r.playlists, isEmpty);
      expect(r.subscribed, isEmpty);
    });
  });

  group('parseNeteasePlaylistTracks', () {
    test('歌手用 / 连、封面转 https、时长由毫秒折成秒', () {
      final body = jsonEncode({
        'playlist': {
          'tracks': [
            {
              'id': 300,
              'name': '歌名',
              'duration': 245000,
              'artists': [
                {'name': '甲'},
                {'name': '乙'},
              ],
              'album': {
                'name': '专辑',
                'picUrl': 'http://p1.music.126.net/a.jpg',
              },
            },
          ],
        },
      });
      final s = parseNeteasePlaylistTracks(body).single;
      expect(s.id, 300);
      expect(s.artist, '甲 / 乙');
      expect(s.album, '专辑');
      expect(s.cover, startsWith('https://'));
      expect(s.seconds, 245);
    });

    test('没名字 / 没 id 的曲目跳过', () {
      final body = jsonEncode({
        'playlist': {
          'tracks': [
            {'id': 1, 'name': '  '},
            {'name': '没有 id'},
            {'id': 2, 'name': '留下的'},
          ],
        },
      });
      expect(parseNeteasePlaylistTracks(body).single.name, '留下的');
    });

    test('没有 playlist 时给空表', () {
      expect(parseNeteasePlaylistTracks('{"code":200}'), isEmpty);
      expect(parseNeteasePlaylistTracks('null'), isEmpty);
    });
  });

  group('fetchMyMusic', () {
    /// 记录每次请求的 uri，并按 path 回预先写好的 body。
    ({
      List<Uri> calls,
      Future<String> Function(Uri, Map<String, String>) getter,
    })
    fake({String account = '', String playlists = '', String tracks = ''}) {
      final calls = <Uri>[];
      Future<String> getter(Uri uri, Map<String, String> headers) async {
        calls.add(uri);
        switch (uri.path) {
          case '/api/nuser/account/get':
            return account;
          case '/api/user/playlist':
            return playlists;
          case '/api/v6/playlist/detail':
            return tracks;
        }
        return '{}';
      }

      return (calls: calls, getter: getter);
    }

    test('没 cookie 直接未登录，不发任何请求', () async {
      final f = fake();
      final r = await fetchMyMusic(cookie: null, get: f.getter);
      expect(r.isLoggedIn, isFalse);
      expect(r.error, isNull);
      expect(f.calls, isEmpty);
      expect(
        (await fetchMyMusic(cookie: '  ', get: f.getter)).isLoggedIn,
        isFalse,
      );
      expect(f.calls, isEmpty);
    });

    test('QQ 的 cookie 里没有 uin / skey 时当未登录，不冒充成功', () async {
      // QQ 走自己的 musicu 通道（my_music.dart 的 _fetchQqMusic），不经过这里
      // 注入的 getter；凭据不全时它必须在发请求前就停下。
      final r = await fetchMyMusic(
        platform: AccountPlatform.qq,
        cookie: 'x=1',
        get: fake().getter,
      );
      expect(r.isLoggedIn, isFalse);
      expect(r.liked, isEmpty);
      expect(r.error, isNull);
    });

    test('B站这类还没接的平台给一行「还没有同步」', () async {
      final f = fake();
      final r = await fetchMyMusic(
        platform: AccountPlatform.bili,
        cookie: 'x=1',
        get: f.getter,
      );
      expect(r.isLoggedIn, isFalse);
      expect(r.error, isNotNull);
      expect(f.calls, isEmpty);
    });

    test('酷狗 cookie 缺 token/userid 时当未登录（不再报「没有同步」）', () async {
      final r = await fetchMyMusic(
        platform: AccountPlatform.kugou,
        cookie: 'x=1',
      );
      expect(r.isLoggedIn, isFalse);
      expect(r.error, isNull);
    });

    test('三步顺序：我是谁 → 我的歌单 → 我喜欢', () async {
      final f = fake(
        account: accountBody(accountId: 42, profileUserId: 42),
        playlists: jsonEncode({
          'playlist': [
            playlistJson(id: 900, name: '我喜欢的音乐', creator: 42, specialType: 5),
            playlistJson(id: 901, name: '自建', creator: 42, trackCount: 2),
          ],
        }),
        tracks: jsonEncode({
          'playlist': {
            'tracks': [
              {
                'id': 300,
                'name': '一首',
                'duration': 180000,
                'artists': [
                  {'name': '甲'},
                ],
                'album': {'name': '专辑'},
              },
            ],
          },
        }),
      );
      final r = await fetchMyMusic(cookie: 'MUSIC_U=abc', get: f.getter);
      expect(f.calls.map((u) => u.path), [
        '/api/nuser/account/get',
        '/api/user/playlist',
        '/api/v6/playlist/detail',
      ]);
      // uid 与 likedId 都得走 query 出去，错了服务端只会回空。
      expect(f.calls[1].queryParameters['uid'], '42');
      expect(f.calls[2].queryParameters['id'], '900');
      expect(r.uid, '42');
      expect(r.liked.single.name, '一首');
      expect(r.playlists.single.id, 901);
    });

    test('cookie 挂在头里，并且带 os=pc 与 Referer', () async {
      late Map<String, String> seen;
      Future<String> getter(Uri uri, Map<String, String> headers) async {
        seen = headers;
        return accountBody();
      }

      await fetchMyMusic(cookie: 'MUSIC_U=abc', get: getter);
      expect(seen['Cookie'], contains('MUSIC_U=abc'));
      expect(seen['Cookie'], contains('os=pc'));
      expect(seen['Referer'], startsWith('https://music.163.com'));
    });

    test('5 分钟内重复取走缓存（音乐库是 Tab，切一次就重建）', () async {
      final f = fake(account: accountBody(accountId: 42));
      await fetchMyMusic(cookie: 'MUSIC_U=abc', get: f.getter);
      final first = f.calls.length;
      expect(first, greaterThan(0));
      await fetchMyMusic(cookie: 'MUSIC_U=abc', get: f.getter);
      expect(f.calls.length, first);
      // force 要真的重打一次 —— 失败重试靠它。
      await fetchMyMusic(cookie: 'MUSIC_U=abc', get: f.getter, force: true);
      expect(f.calls.length, greaterThan(first));
    });

    test('接口炸了给 error，不把页面拖下水', () async {
      Future<String> boom(Uri uri, Map<String, String> headers) async =>
          throw const _Boom();
      final r = await fetchMyMusic(cookie: 'MUSIC_U=abc', get: boom);
      expect(r.isLoggedIn, isFalse);
      expect(r.error, isNotNull);
    });

    test('cookie 失效（account 为 null）落回未登录态，不是错误', () async {
      final f = fake(account: '{"account":null,"profile":null}');
      final r = await fetchMyMusic(cookie: 'MUSIC_U=abc', get: f.getter);
      expect(r.isLoggedIn, isFalse);
      expect(r.error, isNull);
      expect(r.liked, isEmpty);
    });
  });
}

class _Boom implements Exception {
  const _Boom();

  @override
  String toString() => 'Boom';
}
