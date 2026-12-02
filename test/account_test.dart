import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/account/recommend.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('cookie 解析', () {
    test('取值：键名原样比对，值带 = 也能取全', () {
      const c = 'MUSIC_U=abc==; __csrf=xyz; 1&_token=123456';
      expect(cookieValue(c, 'MUSIC_U'), 'abc==');
      expect(cookieValue(c, '__csrf'), 'xyz');
      // 喜马拉雅的键名带 & 和 1，不能被当成分隔符切坏
      expect(cookieValue(c, '1&_token'), '123456');
      expect(cookieValue(c, 'nope'), isNull);
    });

    test('空值与没有等号的片段都算取不到', () {
      expect(cookieValue('a=; b', 'a'), isNull);
      expect(cookieValue('b', 'b'), isNull);
      expect(cookieValue('', 'a'), isNull);
    });

    test('合并：同名以新值覆盖，旧的其它键保留', () {
      final merged = mergeCookie(
        'userid=7; token=old; _xmLog=xm_1',
        'token=new; a=1',
      );
      expect(cookieValue(merged, 'token'), 'new');
      expect(cookieValue(merged, 'userid'), '7');
      expect(cookieValue(merged, '_xmLog'), 'xm_1');
      expect(cookieValue(merged, 'a'), '1');
      expect(merged.contains('token=old'), isFalse);
    });

    test('cookieHeader：空串给 null，别发一个空 Cookie 头', () {
      expect(cookieHeader('   '), isNull);
      expect(cookieHeader(' a=1 '), 'a=1');
    });
  });

  group('平台判定', () {
    test('网易云认 MUSIC_U', () {
      expect(AccountPlatform.netease.isLoggedIn('MUSIC_U=deadbeef'), isTrue);
      expect(AccountPlatform.netease.isLoggedIn('__csrf=x'), isFalse);
      expect(AccountPlatform.netease.isLoggedIn(''), isFalse);
    });

    test('酷狗要 token 与 userid 同时在', () {
      const p = AccountPlatform.kugou;
      expect(p.isLoggedIn('token=t'), isFalse);
      expect(p.isLoggedIn('userid=9'), isFalse);
      expect(p.isLoggedIn('token=t; userid=9'), isTrue);
    });

    test('QQ 认两个历史键名任一', () {
      const p = AccountPlatform.qq;
      expect(p.isLoggedIn('qqmusic_key=k'), isTrue);
      expect(p.isLoggedIn('qm_keyst=k'), isTrue);
      expect(p.isLoggedIn('uin=1'), isFalse);
    });

    test('byId 不认识的返回 null', () {
      expect(AccountPlatform.byId('netease'), AccountPlatform.netease);
      expect(AccountPlatform.byId('spotify'), isNull);
    });
  });

  group('落盘模型', () {
    test('序列化往返：cookie、昵称、时间都在', () {
      const book = AccountBook(<String, AccountSession>{});
      final s = AccountSession(
        platform: 'netease',
        cookie: 'MUSIC_U=x',
        nickname: '小柯',
        savedAt: 123,
      );
      final again = AccountBook.parse(
        '{"v":1,"sessions":[{"platform":"netease","cookie":"MUSIC_U=x","nickname":"小柯","savedAt":123}]}',
      );
      expect(again[AccountPlatform.netease]!.cookie, 'MUSIC_U=x');
      expect(again[AccountPlatform.netease]!.label, '小柯');
      expect(again.toJson()['v'], 1);
      expect(book.count, 0);
      expect(s.active, isTrue);
    });

    test('脏数据当没有：坏 JSON / 未知平台 / 缺字段', () {
      expect(AccountBook.parse('{oops').count, 0);
      expect(AccountBook.parse('[]').count, 0);
      expect(
        AccountBook.parse(
          '{"sessions":[{"platform":"spotify","cookie":"a=1"}]}',
        ).count,
        0,
      );
      expect(
        AccountBook.parse('{"sessions":[{"platform":"netease"}]}').count,
        0,
      );
      expect(AccountBook.parse(null).count, 0);
    });

    test('cookieOf 只给还活着的登录态', () {
      final book = AccountBook(<String, AccountSession>{
        'netease': const AccountSession(
          platform: 'netease',
          cookie: '__csrf=only',
        ),
        'kugou': const AccountSession(
          platform: 'kugou',
          cookie: 'token=t; userid=1',
        ),
      });
      expect(book.cookieOf(AccountPlatform.netease), isNull);
      expect(book.cookieOf(AccountPlatform.kugou), 'token=t; userid=1');
      expect(book.count, 1);
    });
  });

  group('网易云推荐解析', () {
    const body =
        '{"code":200,"result":[{"id":3136179094,"name":"华语经典丨神级Live现场",'
        '"picUrl":"https://p2.music.126.net/a.jpg","playCount":123456,'
        '"trackCount":40,"creator":{"nickname":"阿柯"}}]}';

    test('字段映射与副标题拼装', () {
      final f = parseNeteaseRecommend(body, personalized: true);
      expect(f.ok, isTrue);
      expect(f.title, '推荐给你');
      expect(f.personalized, isTrue);
      final c = f.cards.single;
      expect(c.id, '3136179094');
      expect(c.title, '华语经典丨神级Live现场');
      expect(c.subtitle, '阿柯 · 40 首');
      expect(c.cover, 'https://p2.music.126.net/a.jpg');
      expect(c.plays, 123456);
    });

    test('匿名标题是「大家都在听」', () {
      expect(parseNeteaseRecommend(body).title, '大家都在听');
    });

    test('code 非 200 / 空 result / 坏 JSON 都进 error', () {
      expect(parseNeteaseRecommend('{"code":500}').error, contains('500'));
      expect(parseNeteaseRecommend('{"code":200,"result":[]}').ok, isFalse);
      expect(parseNeteaseRecommend('nope').error, '返回不是 JSON');
    });

    test('缺 name 的条目被跳过，不塞空标题卡片', () {
      final f = parseNeteaseRecommend(
        '{"code":200,"result":[{"id":1},{"id":2,"name":"有名字"}]}',
      );
      expect(f.cards.single.title, '有名字');
    });
  });

  group('酷狗推荐解析', () {
    const body =
        '{"status":1,"data":{"info":[{"rankid":8888,"rankname":"酷狗飙升榜",'
        '"intro":"每周更新","imgurl":"http://x/b.jpg","play_times":9999}]}}';

    test('榜单字段映射', () {
      final f = parseKugouRecommend(body);
      expect(f.ok, isTrue);
      expect(f.title, '排行榜');
      expect(f.cards.single.id, '8888');
      expect(f.cards.single.subtitle, '每周更新');
      expect(f.cards.single.plays, 9999);
    });

    test('Access Deny 这种非 JSON 不会崩', () {
      expect(parseKugouRecommend('Access Deny !!!').ok, isFalse);
    });
  });

  group('酷狗每日推荐（要登录）', () {
    const dailyBody =
        '{"status":1,"error_code":0,"data":{"song_list_size":2,'
        '"cover_img_url":"http://imge.kugou.com/commendpic/2026/c.jpg",'
        '"song_list":[{"songname":"巴拉莱卡 (The Rod)(Live)","author_name":"张靓颖、陈楚生",'
        '"album_name":"天赐的声音第七季 第1期","hash":"87C4",'
        '"trans_param":{"union_cover":"http://imge.kugou.com/stdmusic/{size}/20260612/a.jpg"}},'
        '{"songname":"鸿门宴","author_name":"李荣浩","album_name":"黑马","hash":"4487"}]}}';

    test('字段映射：歌名/歌手·专辑/hash，封面 {size} 换 240', () {
      final f = parseKugouDaily(dailyBody);
      expect(f.ok, isTrue);
      expect(f.personalized, isTrue);
      expect(f.title, '每日推荐 2 首');
      expect(f.cards.length, 2);
      final first = f.cards.first;
      expect(first.id, '87C4');
      expect(first.title, '巴拉莱卡 (The Rod)(Live)');
      expect(first.subtitle, '张靓颖、陈楚生 · 天赐的声音第七季 第1期');
      expect(first.cover, 'http://imge.kugou.com/stdmusic/240/20260612/a.jpg');
    });

    test('单曲没封面时退回整块的 cover_img_url，而不是留空', () {
      final f = parseKugouDaily(dailyBody);
      expect(f.cards[1].cover, 'http://imge.kugou.com/commendpic/2026/c.jpg');
    });

    test('没有 song_list / 坏 JSON 都进 error，不抛异常', () {
      expect(parseKugouDaily('Access Deny !!!').ok, isFalse);
      expect(parseKugouDaily('{"status":1,"data":{}}').ok, isFalse);
      expect(
        parseKugouDaily('{"status":0,"error_code":20010}').error,
        contains('20010'),
      );
    });

    test('cookie 里的 token / userid 缺一段就算没登录', () {
      expect(parseKugouCookie('token=t; userid=1')?.userid, 1);
      expect(parseKugouCookie('token=t; userid=1')?.token, 't');
      expect(parseKugouCookie('token=t'), isNull);
      expect(parseKugouCookie('userid=1'), isNull);
      expect(parseKugouCookie(''), isNull);
      expect(parseKugouCookie(null), isNull);
    });

    test('带登录态才发 POST，限流到 limit 张', () async {
      String? seenToken;
      int? seenUserid;
      final f = await fetchKugouDaily(
        cookie: 'token=t; userid=99',
        limit: 1,
        fetch: (token, userid) async {
          seenToken = token;
          seenUserid = userid;
          return dailyBody;
        },
      );
      expect(seenToken, 't');
      expect(seenUserid, 99);
      expect(f.cards.length, 1);
      expect(f.title, '每日推荐 2 首');
    });

    test('没登录态时不发请求，直接给 error', () async {
      var called = false;
      final f = await fetchKugouDaily(
        fetch: (token, userid) async {
          called = true;
          return dailyBody;
        },
      );
      expect(called, isFalse);
      expect(f.ok, isFalse);
      expect(f.error, contains('没有登录态'));
    });
  });

  group('注入出口', () {
    test('网易云带 cookie 时把 Cookie 头塞进去、并把标题切成个性化', () async {
      Map<String, String>? seen;
      Uri? seenUri;
      final f = await fetchNeteaseRecommend(
        cookie: 'MUSIC_U=x',
        get: (uri, headers) async {
          seenUri = uri;
          seen = headers;
          return '{"code":200,"result":[{"id":1,"name":"n","trackCount":3}]}';
        },
      );
      expect(f.title, '推荐给你');
      expect(seen!['Cookie'], 'MUSIC_U=x');
      expect(seenUri!.host, 'music.163.com');
      expect(seenUri!.queryParameters['limit'], '6');
    });

    test('两个平台并发：一个抛异常不影响另一个', () async {
      final feeds = await fetchAllRecommend(
        accounts: AccountBook.empty,
        get: (uri, headers) async {
          if (uri.host == 'mobilecdn.kugou.com')
            throw const SocketExceptionStub();
          return '{"code":200,"result":[{"id":1,"name":"歌单","trackCount":2}]}';
        },
      );
      expect(feeds, isNotEmpty);
      final netease = feeds.firstWhere(
        (f) => f.platform == AccountPlatform.netease,
      );
      expect(netease.ok, isTrue);
      final kugou = feeds.firstWhere(
        (f) => f.platform == AccountPlatform.kugou,
      );
      expect(kugou.ok, isFalse);
    });
  });

  group('平台登记表', () {
    test('只有酷狗被标成网页登录不可用', () {
      // 酷狗把 /newuc/login/ 这类路由用 WAF 直接挡成「Access Deny !」
      // （桌面 UA 也一样），所以界面上要给「不可用」而不是「登录」。
      expect(AccountPlatform.kugou.webLoginBlocked, isTrue);
      for (final p in AccountPlatform.values) {
        if (p == AccountPlatform.kugou) continue;
        expect(p.webLoginBlocked, isFalse, reason: p.id);
      }
    });

    test('酷狗虽被标网页不可用，但走自己的扫码通道', () {
      // 网页登录被 WAF 挡死 ≠ 登不上：酷狗 App 那套登录接口是活的，
      // 扫码拿 token + userid，拼成同形状 cookie 落盘（见 kugou_qr_page.dart）。
      expect(AccountPlatform.kugou.qrLogin, isTrue);
      expect(AccountPlatform.kugou.loginHint, contains('扫码'));
      for (final p in AccountPlatform.values) {
        if (p == AccountPlatform.kugou) continue;
        expect(p.qrLogin, isFalse, reason: p.id);
      }
    });

    test('扫码回来的 token + userid 拼出来的 cookie 就是已登录态', () {
      final cookie = kugouCookie(token: 'tk_123', userid: 8899);
      expect(cookie, 'token=tk_123; userid=8899');
      expect(AccountPlatform.kugou.isLoggedIn(cookie), isTrue);
      // userid 缺了不算登录（酷狗取「我的」必须要两个都在）。
      expect(AccountPlatform.kugou.isLoggedIn('token=tk_123'), isFalse);
    });

    test('QQ / B站要桌面 UA，网易云要移动 UA', () {
      // 实探：QQ 音乐的移动站整页只有「下载APP」，登录页只在桌面路由；
      // 网易云的登录页反而在移动站（y.music.163.com/m/login，移动 UA 直接
      // 出「手机号登录」）。所以 UA 不能一刀切。
      expect(AccountPlatform.qq.desktopUa, isTrue);
      expect(AccountPlatform.netease.desktopUa, isFalse);
      expect(AccountPlatform.bili.desktopUa, isTrue);
    });

    test('QQ 登录走 QQ 互联授权（graph.qq.com），不再自拼 ptlogin 参数', () {
      final q = Uri.parse(AccountPlatform.qq.loginUrl);
      // 之前的 xui.ptlogin2.qq.com/cgi-bin/xlogin?appid=716027609... 账号密码表单
      // 一直被服务端回「提交参数错误」。QQ 音乐网页版真正的入口是 QQ 互联授权：
      // client_id=100497308，回跳 y.qq.com/portal/wx_redirect.html 写 qqmusic_key。
      expect(q.host, 'graph.qq.com');
      expect(q.path, '/oauth2.0/show');
      final p = q.queryParameters;
      expect(p['client_id'], '100497308');
      expect(p['response_type'], 'code');
      expect(
        p['redirect_uri'],
        'https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https://y.qq.com/',
      );
      // 这套自拼的 ptlogin 参数正是「提交参数错误」的来源，别再出现。
      expect(p.containsKey('pt_3rd_aid'), isFalse);
      expect(p.containsKey('s_url'), isFalse);
      expect(p.containsKey('daid'), isFalse);
    });
    test('登录地址都是 https，且落在 loginHost 或它的子域上', () {
      for (final p in AccountPlatform.values) {
        final uri = Uri.parse(p.loginUrl);
        expect(uri.scheme, 'https', reason: p.id);
        // 两个例外都能说清：
        //   · 网易云登录页在移动站 y.music.163.com，MUSIC_U 写在父域
        //     .music.163.com 上，所以按 music.163.com 读得到。
        //   · QQ 走 graph.qq.com 的 QQ 互联授权，回跳 y.qq.com 的 wx_redirect
        //     换 qqmusic_key 落盘。
        if (p == AccountPlatform.qq) continue;
        expect(
          uri.host == p.loginHost || uri.host.endsWith('.${p.loginHost}'),
          isTrue,
          reason: '${p.id}: ${uri.host} 不在 ${p.loginHost} 下',
        );
      }
    });
  });

  group('登录态失效标记', () {
    const store = AccountStore();

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('markExpired 只打标记，cookie 仍然留着', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      expect((await store.load()).expiredOf(AccountPlatform.netease), isFalse);

      final book = await store.markExpired(AccountPlatform.netease);
      expect(book.expiredOf(AccountPlatform.netease), isTrue);
      // 提示归提示，cookie 不能清 —— 否则用户看到「未登录」，不知道该重登哪个号。
      expect(book.cookieOf(AccountPlatform.netease), 'MUSIC_U=abc');
      expect((await store.load()).expiredOf(AccountPlatform.netease), isTrue);
    });

    test('重新登录（put）把标记清掉', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      await store.markExpired(AccountPlatform.netease);
      final fresh = await store.put(AccountPlatform.netease, 'MUSIC_U=new');
      expect(fresh.expiredOf(AccountPlatform.netease), isFalse);
      expect(fresh.cookieOf(AccountPlatform.netease), 'MUSIC_U=new');
    });

    test('没登录过的平台 markExpired 是空操作', () async {
      final book = await store.markExpired(AccountPlatform.qq);
      expect(book.count, 0);
      expect(book.expiredOf(AccountPlatform.qq), isFalse);
    });

    test('序列化带上 expiredAt，没标记时不写这个键', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      await store.markExpired(AccountPlatform.netease);
      final json = (await store.load()).toJson();
      final sessions = json['sessions']! as List;
      expect((sessions.single as Map)['expiredAt'], isA<int>());

      final parsed = AccountBook.parse(
        '{"v":1,"sessions":[{"platform":"netease","cookie":"MUSIC_U=x"}]}',
      );
      expect(parsed.expiredOf(AccountPlatform.netease), isFalse);
      expect(
        (parsed.toJson()['sessions']! as List).cast<Map>().single.containsKey(
          'expiredAt',
        ),
        isFalse,
      );
    });
  });
}

/// 测试里造一个「网络挂了」的异常，不引 dart:io 的 SocketException 构造细节。
class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
  @override
  String toString() => '连接被重置';
}
