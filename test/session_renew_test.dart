import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/session_renew.dart';

/// 记录一次「站方响应」，顺便把请求参数留下来给断言用。
class _Jar {
  _Jar(this.lines);

  final List<String> lines;
  Uri? lastUri;
  Map<String, String>? lastHeaders;

  Future<List<String>> get(Uri uri, Map<String, String> headers) async {
    lastUri = uri;
    lastHeaders = headers;
    return lines;
  }
}

void main() {
  group('续期：把 Set-Cookie 合并回来', () {
    test('站方写了新 __csrf：旧的其它键保留，值换新', () async {
      final jar = _Jar(<String>['__csrf=NEWcsrf; Path=/; Max-Age=1296000']);
      final r = await renewCookie(
        AccountPlatform.netease,
        'MUSIC_U=abc; __csrf=OLD',
        get: jar.get,
      );
      expect(r.changed, isTrue);
      expect(r.applied, 1);
      expect(cookieValue(r.cookie, '__csrf'), 'NEWcsrf');
      // 登录凭证不在 Set-Cookie 里，必须原样留着。
      expect(cookieValue(r.cookie, 'MUSIC_U'), 'abc');
    });

    test('请求打的是 https://loginHost/，并带上 Cookie 与 UA', () async {
      final jar = _Jar(const <String>[]);
      await renewCookie(AccountPlatform.netease, 'MUSIC_U=abc', get: jar.get);
      expect(jar.lastUri.toString(), 'https://music.163.com/');
      expect(jar.lastHeaders!['Cookie'], 'MUSIC_U=abc');
      expect(jar.lastHeaders!['User-Agent'], contains('Android'));

      // QQ 要桌面 UA（和登录页同一套），否则 y.qq.com 给的是移动页。
      final jar2 = _Jar(const <String>[]);
      await renewCookie(
        AccountPlatform.qq,
        'qqmusic_key=k; uin=1',
        get: jar2.get,
      );
      expect(jar2.lastUri.toString(), 'https://y.qq.com/');
      expect(jar2.lastHeaders!['User-Agent'], contains('Windows NT'));
    });

    test('没给 Set-Cookie：原样返回，不算变化', () async {
      final jar = _Jar(const <String>[]);
      final r = await renewCookie(
        AccountPlatform.netease,
        'MUSIC_U=abc',
        get: jar.get,
      );
      expect(r.changed, isFalse);
      expect(r.cookie, 'MUSIC_U=abc');
      expect(r.applied, 0);
    });

    test('值写成 deleted / 空值 / Max-Age=0 的一律不采纳', () async {
      final jar = _Jar(<String>[
        '__csrf=deleted; Path=/',
        'MUSIC_A=; Path=/',
        'MUSIC_B=x; Max-Age=0',
        'NMTID=keep; Path=/',
      ]);
      final r = await renewCookie(
        AccountPlatform.netease,
        'MUSIC_U=abc; __csrf=OLD',
        get: jar.get,
      );
      expect(cookieValue(r.cookie, '__csrf'), 'OLD', reason: 'deleted 不能覆盖');
      expect(cookieValue(r.cookie, 'MUSIC_A'), isNull);
      expect(cookieValue(r.cookie, 'MUSIC_B'), isNull);
      expect(cookieValue(r.cookie, 'NMTID'), 'keep');
      expect(r.applied, 1);
    });

    test('断网：不动本地登录态', () async {
      Future<List<String>> boom(Uri uri, Map<String, String> headers) async =>
          throw const SocketExceptionStub();
      final r = await renewCookie(
        AccountPlatform.netease,
        'MUSIC_U=abc',
        get: boom,
      );
      expect(r.changed, isFalse);
      expect(r.cookie, 'MUSIC_U=abc');
    });

    test('空 cookie 不发请求', () async {
      final jar = _Jar(<String>['__csrf=x']);
      final r = await renewCookie(AccountPlatform.netease, '   ', get: jar.get);
      expect(jar.lastUri, isNull);
      expect(r.changed, isFalse);
    });
  });
}

/// 测试里造一个「连不上」的异常，不引 dart:io 的构造细节。
class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}
