import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/ui/account_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues({});
  });

  Widget host(Widget child) => MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  // 假出口：三家都回一个空对象。三个解析器对空对象各自给一条「读不出来」
  // 的错误 feed，不会抛、也不会起真实的 HttpClient（后者在测试里会留下
  // 悬着的超时定时器，让 pumpAndSettle 之后报 timersPending）。
  Future<String> fakeGet(Uri uri, Map<String, String> headers) async => '{}';

  // 续期出口：回空表 = 站方没写新 cookie。测试里绝不能去打真网络，
  // 否则 pumpAndSettle 之后会留下悬着的连接定时器。
  Future<List<String>> noCookies(Uri uri, Map<String, String> headers) async =>
      const <String>[];

  group('平台登记表', () {
    test('音乐三个平台，顺序按声明顺序；听书域已无平台', () {
      final music = AccountPlatform.forDomain(AccountDomain.music);
      final book = AccountPlatform.forDomain(AccountDomain.book);
      expect(music.map((p) => p.id).toList(), ['netease', 'qq', 'kugou']);
      expect(book, isEmpty);
    });

    test('每个平台都有登录提示语', () {
      for (final p in AccountPlatform.values) {
        expect(p.loginHint.trim(), isNotEmpty, reason: p.id);
      }
    });
  });

  group('账号页', () {
    testWidgets('未登录：三行音乐平台都在，行尾是「登录」', (tester) async {
      await tester.pumpWidget(
        host(AccountPage(get: fakeGet, setCookies: noCookies)),
      );
      await tester.pumpAndSettle();

      expect(find.text('网易云音乐'), findsOneWidget);
      expect(find.text('QQ 音乐'), findsOneWidget);
      expect(find.text('酷狗音乐'), findsOneWidget);
      expect(find.text('哔哩哔哩'), findsNothing);
      expect(find.text('视频与有声'), findsNothing);
      // 网易云 / QQ 行尾是「登录」；酷狗是「扫码登录」——
      // 它的网页登录被站方 WAF 挡死（webLoginBlocked），但登录接口是活的，
      // 所以行能点，走 lib/account/kugou_qr_page.dart 的二维码通道。
      expect(find.text('登录'), findsNWidgets(2));
      expect(find.text('扫码登录'), findsOneWidget);
      expect(find.text('不可用'), findsNothing);
      // 推荐已移出账号页（归首页「每日推荐」），这里任何登录态都不再摆
      // 「账号推荐」区，也不再有那行引导文案。
      expect(find.text('账号推荐'), findsNothing);
      expect(find.textContaining('登录任意一个平台之后'), findsNothing);
    });

    testWidgets('已登录：行内出现「退出」，点它先弹确认，确认后才落盘', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                const AccountSession(
                  platform: 'netease',
                  cookie: 'MUSIC_U=abc; __csrf=1',
                  savedAt: 1,
                ),
              )
              .toJson(),
        ),
      });

      await tester.pumpWidget(
        host(AccountPage(get: fakeGet, setCookies: noCookies)),
      );
      await tester.pumpAndSettle();

      expect(find.text('已登录'), findsOneWidget);
      // 剩下一个网页登录（QQ）+ 酷狗的「扫码登录」。
      expect(find.text('登录'), findsOneWidget);

      // 整行点不动（登录态没有详情页可进），退出是行尾一个明写的动作。
      await tester.tap(find.text('退出'));
      await tester.pumpAndSettle();
      expect(find.text('退出网易云？'), findsOneWidget);
      expect(find.text('登录'), findsOneWidget);

      await tester.tap(find.text('退出登录'));
      await tester.pumpAndSettle();

      expect(find.text('登录'), findsNWidgets(2));
      // 退出时会弹一条 toast，2.1 秒后自己收；把那段定时器推掉，
      // 否则测试结束时会报 timersPending。
      await tester.pump(const Duration(milliseconds: 2400));
      final prefs = await SharedPreferences.getInstance();
      // 落盘走 v2；测试环境没有 Keystore，值带 plain: 前缀仍可读。
      expect(
        prefs.getString(AccountStore.sealedKey),
        isNot(contains('MUSIC_U')),
      );
    });

    testWidgets('打开账号页会体检：站方回未登录就提示「可能已失效」', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                const AccountSession(
                  platform: 'netease',
                  cookie: 'MUSIC_U=deadbeef',
                  savedAt: 1,
                ),
              )
              .toJson(),
        ),
      });

      Future<String> get(Uri uri, Map<String, String> headers) async {
        if (uri.host == 'music.163.com')
          return '{"code":200,"account":null,"profile":null}';
        return '{}';
      }

      await tester.pumpWidget(
        host(AccountPage(get: get, setCookies: noCookies)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('登录可能已失效'), findsOneWidget);
      // 标记落盘：下次进来不用再等体检就知道（落盘是密文，所以按语义查）。
      expect(
        (await const AccountStore().load()).expiredOf(AccountPlatform.netease),
        isTrue,
      );

      // 让底下的推荐请求（已经是空对象）与 toast 定时器收干净。
      await tester.pump(const Duration(milliseconds: 2400));
    });

    testWidgets('登录态变化会通过 onChanged 回传', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                const AccountSession(
                  platform: 'kugou',
                  cookie: 'token=t; userid=7',
                  savedAt: 1,
                ),
              )
              .toJson(),
        ),
      });

      var last = -1;
      await tester.pumpWidget(
        host(
          AccountPage(
            get: fakeGet,
            setCookies: noCookies,
            onChanged: (book) => last = book.count,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(last, 1);
    });
  });
}
