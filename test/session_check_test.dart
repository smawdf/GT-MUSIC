import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/session_check.dart';

void main() {
  /// 假出口：记录请求次数与被请求的 uri，回固定正文。
  ({List<Uri> seen, Future<String> Function(Uri, Map<String, String>) get})
  fake(String body) {
    final seen = <Uri>[];
    Future<String> get(Uri uri, Map<String, String> headers) async {
      seen.add(uri);
      return body;
    }

    return (seen: seen, get: get);
  }

  group('网易云体检', () {
    test('account 有内容 = 有效，并且带着 MUSIC_U 打对了地址', () async {
      final f = fake(
        '{"code":200,"account":{"id":1},"profile":{"nickname":"n"}}',
      );
      final r = await checkAccountSession(
        AccountPlatform.netease,
        'MUSIC_U=abc',
        get: f.get,
      );
      expect(r.verdict, SessionVerdict.valid);
      expect(r.supported, isTrue);
      expect(f.seen.single.host, 'music.163.com');
      expect(f.seen.single.path, '/api/nuser/account/get');
    });

    test('只有 profile 也算有效（老账号没有 account 段）', () async {
      final f = fake('{"code":200,"profile":{"userId":7}}');
      final r = await checkAccountSession(
        AccountPlatform.netease,
        'MUSIC_U=abc',
        get: f.get,
      );
      expect(r.verdict, SessionVerdict.valid);
    });

    test('account 为 null = 失效（这就是 cookie 被站方丢掉的样子）', () async {
      final f = fake('{"code":200,"account":null,"profile":null}');
      final r = await checkAccountSession(
        AccountPlatform.netease,
        'MUSIC_U=deadbeef',
        get: f.get,
      );
      expect(r.verdict, SessionVerdict.expired);
      expect(r.detail, '站方回未登录');
    });

    test('code 不是 200 或不是 JSON：判不出来，不能当失效', () async {
      final f1 = fake('{"code":-460,"message":"cheating"}');
      expect(
        (await checkAccountSession(
          AccountPlatform.netease,
          'MUSIC_U=abc',
          get: f1.get,
        )).verdict,
        SessionVerdict.unknown,
      );
      final f2 = fake('<html>gateway</html>');
      expect(
        (await checkAccountSession(
          AccountPlatform.netease,
          'MUSIC_U=abc',
          get: f2.get,
        )).verdict,
        SessionVerdict.unknown,
      );
    });

    test('网络异常只是判不出来', () async {
      Future<String> boom(Uri uri, Map<String, String> headers) async =>
          throw Exception('timeout');
      final r = await checkAccountSession(
        AccountPlatform.netease,
        'MUSIC_U=abc',
        get: boom,
      );
      expect(r.verdict, SessionVerdict.unknown);
    });
  });

  group('其它平台', () {
    test('QQ / 酷狗 / B站 都标成「没有核验能力」且不发请求', () async {
      for (final p in <AccountPlatform>[
        AccountPlatform.qq,
        AccountPlatform.kugou,
        AccountPlatform.bili,
      ]) {
        final f = fake('{"code":200,"account":{"id":1}}');
        final r = await checkAccountSession(p, 'a=b', get: f.get);
        expect(r.verdict, SessionVerdict.unknown, reason: p.id);
        expect(r.supported, isFalse, reason: p.id);
        expect(f.seen, isEmpty, reason: p.id);
      }
    });

    test('空 cookie 直接给 unknown，也不发请求', () async {
      final f = fake('{"code":200,"account":{"id":1}}');
      final r = await checkAccountSession(
        AccountPlatform.netease,
        '  ',
        get: f.get,
      );
      expect(r.verdict, SessionVerdict.unknown);
      expect(f.seen, isEmpty);
    });
  });
}
