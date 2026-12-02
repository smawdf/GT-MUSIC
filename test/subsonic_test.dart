import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/subsonic.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 固定的 salt + 外部算好的向量（md5("sesamec19b2d")，用 openssl/Node 独立算过）。
///
/// salt 定死，token 就被一串常数钉住了：实现哪天改成 md5(salt+密码) 或者漏了
/// 小写，这里立刻红，而不是等真机上「密码明明对却一直 401」。
const String _salt = 'c19b2d';
const String _pass = 'sesame';
const String _token = '26719a1196d2a940705a59634eb18eab';

SubsonicConfig _config({String base = '192.168.1.10:4533'}) =>
    SubsonicConfig(baseUrl: base, user: 'yeye', password: _pass);

/// 一份 Navidrome getAlbum 的形状：里面故意混了两条没有 id 的杂项行，
/// 用来验证「没有 id 的条目不进回目表」。
const String _albumBody = r'''
{"subsonic-response":{"status":"ok","version":"1.16.1","album":{
"id":"al-77","name":"三体 · 广播剧","artist":"刘慈欣","coverArt":"al-77",
"songCount":5,"duration":5400,
"song":[
 {"id":"101","title":"第1回 科学边界","duration":1800,"coverArt":"sc-9"},
 {"id":"102","title":"第2回 台球","duration":1750},
 {"id":"","title":"没有 id 的行"},
 {"title":"连 id 字段都没有"},
 {"id":"103","title":"第3回 射手与农场主","duration":1850}]}}}
''';

Map<String, dynamic> _albumOf(String body) {
  final json = jsonDecode(body) as Map<String, dynamic>;
  final node = json['subsonic-response'] as Map<String, dynamic>;
  return node['album'] as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('认证参数', () {
    test('token = md5(密码 + salt)，用外部向量钉住', () {
      expect(SubsonicAuth.token(_pass, _salt), _token);
      // 空 salt 就是 md5(密码) 本身：协议允许，客户端也照算。
      expect(SubsonicAuth.token('abc', ''), '900150983cd24fb0d6963f7d28e17f72');
    });

    test('salt 每次现取：16 位小写 hex', () {
      final a = SubsonicAuth.salt();
      final b = SubsonicAuth.salt();
      expect(a.length, 16);
      expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(a), isTrue, reason: a);
      // 固定 salt 等于把密码变成 URL 里的确定值，所以必须每次不同。
      expect(a == b, isFalse, reason: '两次取到同一个 salt: $a / $b');
    });

    test('六个协议参数一个不少，u 会 trim 掉用户多打的空格', () {
      final params = SubsonicAuth.params(
        const SubsonicConfig(
          baseUrl: 'nas:4533',
          user: '  yeye ',
          password: _pass,
        ),
        salt: _salt,
      );
      expect(params['u'], 'yeye');
      expect(params['s'], _salt);
      expect(params['t'], _token);
      expect(params['v'], '1.16.1');
      expect(params['c'], 'GTListen');
      expect(params['f'], 'json');
    });
  });

  group('query 拼装', () {
    test('按参数名排序，值用 encodeComponent 转义', () {
      expect(
        SubsonicUrl.encodeSorted({'z': '第一回', 'q': 'a b+c&d=e'}),
        'q=a%20b%2Bc%26d%3De&z=%E7%AC%AC%E4%B8%80%E5%9B%9E',
      );
      expect(SubsonicUrl.encodeSorted(const {}), '');
    });

    test('ping.view 的完整 URL 逐字节对齐', () {
      final url = SubsonicUrl.build(_config(), 'ping.view', salt: _salt);
      expect(
        url,
        'http://192.168.1.10:4533/rest/ping.view'
        '?c=GTListen&f=json&s=c19b2d&t=$_token&u=yeye&v=1.16.1',
      );
    });

    test('业务参数与认证参数同名时以认证为准', () {
      final url = SubsonicUrl.build(
        _config(),
        'stream.view',
        params: {'id': '42', 'u': '别人的账号'},
        salt: _salt,
      );
      final q = Uri.parse(url).queryParameters;
      expect(q['id'], '42');
      expect(q['u'], 'yeye');
      expect(q['t'], _token);
    });
  });

  group('baseUrl 归一', () {
    test('只填 IP:端口时补 http：局域网 Navidrome 基本没证书', () {
      expect(
        SubsonicConfig.normalizeBase('192.168.1.10:4533'),
        'http://192.168.1.10:4533',
      );
    });

    test('末尾斜杠全部收掉', () {
      expect(
        SubsonicConfig.normalizeBase('http://nas.local:4533/'),
        'http://nas.local:4533',
      );
      expect(
        SubsonicConfig.normalizeBase('  http://nas.local:4533///  '),
        'http://nas.local:4533',
      );
    });

    test('带 /rest 后缀也能回到基地址，子路径部署要保住', () {
      expect(
        SubsonicConfig.normalizeBase(
          'https://music.example.com/navidrome/rest',
        ),
        'https://music.example.com/navidrome',
      );
      // 整条示例链接粘进来：query 必须被切掉，否则会粘在路径后面变成 404。
      expect(
        SubsonicConfig.normalizeBase(
          'https://music.example.com/navidrome/rest/ping.view?u=x&t=y',
        ),
        'https://music.example.com/navidrome',
      );
      expect(
        SubsonicConfig.normalizeBase('https://music.example.com/navidrome/'),
        'https://music.example.com/navidrome',
      );
    });

    test('三种输入拼出同一个端点', () {
      for (final raw in const [
        '192.168.1.10:4533',
        'http://192.168.1.10:4533/',
        'http://192.168.1.10:4533/rest/ping.view?u=x',
      ]) {
        final url = SubsonicUrl.build(
          SubsonicConfig(baseUrl: raw, user: 'yeye', password: _pass),
          'ping.view',
          salt: _salt,
        );
        expect(
          url,
          startsWith('http://192.168.1.10:4533/rest/ping.view?'),
          reason: raw,
        );
      }
    });

    test('空地址归一成空串，usable 跟着变 false', () {
      expect(SubsonicConfig.normalizeBase('   '), '');
      expect(
        const SubsonicConfig(baseUrl: '  ', user: 'u', password: 'p').usable,
        isFalse,
      );
      // 密码为空同样不可用：token 认证没有密码一个字节都签不出来。
      expect(
        const SubsonicConfig(
          baseUrl: 'nas:4533',
          user: 'u',
          password: '',
        ).usable,
        isFalse,
      );
    });
  });

  group('rid 编解码', () {
    test('sub: 加歌 id 是本源 rid，别的源不认', () {
      expect(SubsonicRid.accepts('sub:123'), isTrue);
      expect(SubsonicRid.accepts('sub:abc-DEF_09'), isTrue);
      expect(SubsonicRid.accepts('kw:42'), isFalse);
      expect(SubsonicRid.accepts('sub:'), isFalse);
      expect(SubsonicRid.accepts('sub:12 3'), isFalse);
      expect(SubsonicRid.accepts('Sub:1'), isFalse);
    });

    test('songIdOf 只对本源的 rid 给值', () {
      expect(SubsonicRid.songIdOf('sub:123'), '123');
      expect(SubsonicRid.songIdOf('sub:al-77'), 'al-77');
      expect(SubsonicRid.songIdOf('kw:42'), isNull);
      expect(SubsonicRid.of('123'), 'sub:123');
    });
  });

  group('getAlbum 回包 → BookAudio', () {
    late SubsonicClient client;
    setUp(() => client = SubsonicClient(_config()));
    tearDown(() => client.dispose());

    test('专辑名当书名、artist 当作者、歌当回目', () {
      final book = client.bookFromAlbum(_albumOf(_albumBody));
      expect(book.id, 'sal-77');
      expect(book.title, '三体 · 广播剧');
      expect(book.artist, '刘慈欣');
      expect(book.total, 3);
      expect(book.episodes.length, 3);
      expect(book.episodes.map((e) => e.index).toList(), [1, 2, 3]);
      expect(book.episodes.map((e) => e.rid).toList(), [
        'sub:101',
        'sub:102',
        'sub:103',
      ]);
      expect(book.episodes.map((e) => e.duration).toList(), [1800, 1750, 1850]);
      expect(book.episodes.first.name, '第1回 科学边界');
    });

    test('没有 id 的条目被丢掉，不占回次', () {
      // 回包里有 5 条 song，两条没有合法 id。
      final book = client.bookFromAlbum(_albumOf(_albumBody));
      expect(book.episodes.length, 3);
      expect(book.total, 3);
    });

    test('封面优先用专辑自己的，缺了退回第一首的，再缺用专辑 id', () {
      final own = client.bookFromAlbum(_albumOf(_albumBody));
      expect(own.cover, contains('/rest/getCoverArt.view?'));
      expect(Uri.parse(own.cover).queryParameters['id'], 'al-77');
      expect(Uri.parse(own.cover).queryParameters['size'], '500');

      final fallback = client.bookFromAlbum({
        ..._albumOf(_albumBody),
        'coverArt': null,
      });
      expect(Uri.parse(fallback.cover).queryParameters['id'], 'sc-9');

      final none = client.bookFromAlbum({
        'id': 'al-9',
        'name': '没封面',
        'song': [
          {'id': '1', 'title': '第1回'},
        ],
      });
      expect(Uri.parse(none.cover).queryParameters['id'], 'al-9');
    });

    test('缺 duration 记为 0，界面显示「时长未知」', () {
      final book = client.bookFromAlbum({
        'id': 'al-1',
        'name': '缺时长',
        'song': [
          {'id': '9', 'title': '第1回'},
        ],
      });
      expect(book.episodes.first.duration, 0);
    });

    test('一条能播的都没有时抛 SubsonicException，不给一部空书', () {
      expect(
        () => client.bookFromAlbum({
          'id': 'x',
          'name': '空专辑',
          'song': [
            {'title': '没有 id'},
          ],
        }),
        throwsA(isA<SubsonicException>()),
      );
    });
  });

  group('ping 三分类', () {
    const String okBody =
        '{"subsonic-response":{"status":"ok","version":"1.16.1"}}';

    test('正常：带上协议版本', () {
      final ping = SubsonicPing.classify(200, okBody);
      expect(ping.kind, SubsonicPingKind.ok);
      expect(ping.ok, isTrue);
      expect(ping.version, '1.16.1');
      expect(ping.message, contains('连接正常'));
    });

    test('认证失败：401/403 与错误码 40/41 都归 denied，不能报成网络错', () {
      for (final status in const [401, 403]) {
        expect(
          SubsonicPing.classify(status, '').kind,
          SubsonicPingKind.denied,
          reason: '$status',
        );
      }
      final wrongPass = SubsonicPing.classify(
        200,
        '{"subsonic-response":{"status":"failed","error":{"code":40,'
        '"message":"Wrong username or password"}}}',
      );
      expect(wrongPass.kind, SubsonicPingKind.denied);
      expect(wrongPass.message, contains('账号或密码不对'));
      // 41 = 服务端不支持 token 认证，用户要改的同样是账号侧的东西。
      expect(
        SubsonicPing.classify(
          200,
          '{"subsonic-response":{"status":"failed","error":{"code":41}}}',
        ).kind,
        SubsonicPingKind.denied,
      );
    });

    test('连不上/地址填错：非 200、非 JSON、缺包体都归 offline', () {
      expect(SubsonicPing.classify(500, '').kind, SubsonicPingKind.offline);
      expect(
        SubsonicPing.classify(200, '<html>路由器登录页</html>').kind,
        SubsonicPingKind.offline,
      );
      expect(
        SubsonicPing.classify(200, '{"foo":1}').kind,
        SubsonicPingKind.offline,
      );
    });

    test('三项没填全时直接判离线，不发请求', () async {
      final client = SubsonicClient(
        const SubsonicConfig(baseUrl: '', user: '', password: ''),
      );
      addTearDown(client.dispose);
      final ping = await client.ping();
      expect(ping.kind, SubsonicPingKind.offline);
      expect(ping.message, contains('没填全'));
    });
  });

  group('subsonicSourceSpec', () {
    setUp(() {
      activeSubsonicConfig = null;
      // 未配置的路径会退回磁盘读一次，给它一个空盘。
      SharedPreferences.setMockInitialValues({});
    });

    test('元数据：id / platform / name / seed / 信任母带', () {
      final spec = subsonicSourceSpec(config: () => _config());
      expect(spec.id, 'subsonic');
      expect(spec.platform, 'Subsonic');
      expect(spec.name, '自建库');
      expect(spec.seed, 130);
      expect(spec.label, 'Subsonic·自建库');
      // 用户自己的完整文件，关掉 1.5MB 字节探测，免得片头小段被当试听残片。
      expect(spec.trustedMaster, isTrue);
    });

    test('accepts 只认本源 rid', () {
      final spec = subsonicSourceSpec(config: () => _config());
      expect(spec.accepts!('sub:42'), isTrue);
      expect(spec.accepts!('kw:42'), isFalse);
      expect(spec.handles('sub:42'), isTrue);
      expect(spec.handles('kw:42'), isFalse);
    });

    test('没配置时抛 SourceException(parse)，不是网络错', () async {
      // 不给 config 闭包 + 进程缓存清空 + 空盘：这就是冷启动还没配过的样子。
      final spec = subsonicSourceSpec();
      await expectLater(
        spec.fetch('sub:42'),
        throwsA(
          isA<SourceException>()
              .having((e) => e.kind, 'kind', SourceErrorKind.parse)
              .having((e) => e.message, 'message', contains('未配置自建库')),
        ),
      );
    });

    test('配置后 fetch 直接拼 stream.view 直链：含 id=42、t=、s=，且不发请求', () async {
      final spec = subsonicSourceSpec(config: () => _config());
      final url = await spec.fetch('sub:42');
      expect(url, startsWith('http://192.168.1.10:4533/rest/stream.view?'));
      final q = Uri.parse(url).queryParameters;
      expect(q['id'], '42');
      expect(q['s']?.length, 16);
      expect(q['t'], SubsonicAuth.token(_pass, q['s']!));
      expect(q['u'], 'yeye');
      expect(q['f'], 'json');
    });

    test('不是本源的 rid 抛 SourceException(parse)', () async {
      final spec = subsonicSourceSpec(config: () => _config());
      await expectLater(
        spec.fetch('kw:42'),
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

  group('专辑列表行', () {
    test('id 是唯一硬要求，其它字段缺了给安全默认值', () {
      expect(SubsonicAlbum.tryFrom({'name': '没有 id'}), isNull);
      final a = SubsonicAlbum.tryFrom({
        'id': 'al-1',
        'album': '旧字段名',
        'songCount': 12,
        'duration': 3600,
      });
      expect(a!.name, '旧字段名');
      expect(a.songCount, 12);
      expect(a.duration, 3600);
      expect(a.coverArtId, isNull);
      expect(SubsonicAlbum.tryFrom({'id': 'al-2'})!.displayName, '未命名专辑');
    });
  });

  group('设置页那行', () {
    test('副标题只报本地能确定的事实，不谎报「已连接」', () {
      expect(subsonicStatusLabel(configured: false, books: 0), contains('未配置'));
      expect(subsonicStatusLabel(configured: true, books: 8), contains('8 本'));
      expect(subsonicStatusLabel(configured: true, books: 0), contains('还没入库'));
    });

    test('书数按 rid 前缀数，不按 book id 首字母猜', () {
      BookAudio book(String id, String rid) => BookAudio.fromJson(id, {
        'albumId': 0,
        'title': id,
        'artist': '',
        'total': 1,
        'cover': '',
        'palette': null,
        'episodes': [
          {'index': 1, 'rid': rid, 'name': '第1回', 'duration': 600},
        ],
      });
      final books = <BookAudio>[
        book('s1', 'sub:1'),
        book('s2', 'sub:2'),
        book('k9', '123'),
        book('s3', ''),
      ];
      expect(subsonicBookCount(books), 2);
    });
  });

  group('设置页接线', () {
    Widget harness(AppState state) => MaterialApp(
      home: Scaffold(
        body: SettingsView(
          state: state,
          palette: CoverPalette.fallback,
          player: PlayerService(state),
        ),
      ),
    );

    testWidgets('「扩展」里那一行报配置状态，点进去是三项表单', (tester) async {
      SharedPreferences.setMockInitialValues({});
      activeSubsonicConfig = null;
      await tester.pumpWidget(harness(AppState()));
      await tester.pumpAndSettle();

      // 自建库现在收在「音源」二级页里：先进音源，再滚到它。
      await tester.dragUntilVisible(
        find.text('音源').last,
        find.byType(CustomScrollView),
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('音源').last);
      await tester.pumpAndSettle();
      final row = find.text('连接自建库');
      await tester.scrollUntilVisible(
        row,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // 未配置时标题写成邀请「连接自建库」，不再摆一个「未配置」的坏消息。
      expect(find.text('连接自建库'), findsOneWidget);
      expect(find.text('Subsonic / Navidrome'), findsOneWidget);

      await tester.tap(row);
      await tester.pumpAndSettle();

      // 三格各自的标签必须是可见文字：只靠 hint 里的示例 IP，用户说不出这格填什么。
      expect(find.text('服务器地址'), findsOneWidget);
      expect(find.text('用户名'), findsOneWidget);
      expect(find.text('密码'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.text('测试连接'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      // 没保存过就不去碰网络：书库区只剩一句引导。
      expect(find.textContaining('保存之后'), findsOneWidget);
    });

    testWidgets('存过配置后副标题改成「已配置」，不再说未配置', (tester) async {
      SharedPreferences.setMockInitialValues({
        'sub.base': '192.168.1.10:4533',
        'sub.user': 'yeye',
        'sub.pass': 'sesame',
      });
      activeSubsonicConfig = null;
      await tester.pumpWidget(harness(AppState()));
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('音源').last,
        find.byType(CustomScrollView),
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('音源').last);
      await tester.pumpAndSettle();
      final row = find.text('自建库');
      await tester.scrollUntilVisible(
        row,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('已配置'), findsOneWidget);
      expect(find.textContaining('还没入库'), findsOneWidget);
    });
  });
}
