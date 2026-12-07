import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/account/kugou_qr_page.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/source_audit.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/account_page.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/lx_scripts_page.dart';
import 'package:gt_listen/ui/lx_test_sheet.dart';
import 'package:gt_listen/ui/source_audit_page.dart';
import 'package:gt_listen/ui/source_priority_page.dart';
import 'package:gt_listen/ui/subsonic_page.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';
import 'lx_fake_engine.dart';

const String _rawA = '/* @name 甲源\n * @author 本地\n */\n// a';

Widget _lightHost(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

Future<String> _fakeGet(Uri uri, Map<String, String> headers) async => '{}';
Future<List<String>> _noCookies(Uri uri, Map<String, String> headers) async =>
    const <String>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') return null;
      return null;
    });
  });

  // ------------------------- 1. AccountPage -------------------------
  group('AccountPage 过期账号重登', () {
    testWidgets('expiredOf 为真时「重新登录」可点，转圈用 Cupertino', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                const AccountSession(
                  platform: 'netease',
                  cookie: 'MUSIC_U=abc; __csrf=1',
                  savedAt: 1,
                  expiredAt: 1760000000000,
                ),
              )
              .toJson(),
        ),
      });

      await tester.pumpWidget(
        _lightHost(
          AccountPage(get: _fakeGet, setCookies: _noCookies),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('登录可能已失效'), findsOneWidget);
      expect(find.text('重新登录'), findsOneWidget);

      // 行本身有 onTap（过期状态优先于 ok 的「不可点」契约）。
      final row = find.ancestor(
        of: find.text('网易云音乐'),
        matching: find.byType(IosListRow),
      );
      expect(row, findsOneWidget);
      expect(tester.widget<IosListRow>(row).onTap, isNotNull);

      // 行尾「重新登录」包在 Pressable 里，也有一条可点的手势。
      // 不真的点开登录页（那会把 WebView 拉起来，单测里没有平台实现）。
      final relogin = find.ancestor(
        of: find.text('重新登录'),
        matching: find.byType(GestureDetector),
      );
      expect(relogin, findsWidgets);
      expect(
        tester.widget<GestureDetector>(relogin.last).onTap,
        isNotNull,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

  });

  // ------------------------- 2. KugouLoginPage -------------------------
  Widget darkPage(Widget child) => MaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    home: child,
  );

  group('KugouLoginPage 深色模式对比度', () {
    testWidgets('填充「登录」按钮的字色是 MeiloAccent.content(accent)（非白）',
        (tester) async {
      await tester.pumpWidget(darkPage(const KugouLoginPage()));
      await tester.pump();

      final Text button = tester.widget<Text>(find.text('登录'));
      final Color? fg = button.style?.color;
      expect(fg, isNotNull);
      expect(fg, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(fg, isNot(Colors.white));

      // 收掉 QR 流的重试定时器（kugou_api 最多重试 3 次，每次 2 秒）。
      await tester.pump(const Duration(seconds: 12));
    });

    testWidgets('二维码框的 spinner 是 CupertinoActivityIndicator 且为深灰',
        (tester) async {
      await tester.pumpWidget(darkPage(const KugouLoginPage()));
      await tester.pump();
      // 切到扫码页签（默认手机号页签会把 QR 流停掉）。
      await tester.tap(find.text('扫码登录'));
      await tester.pump();

      final spinner = find.byType(CupertinoActivityIndicator);
      expect(spinner, findsOneWidget);
      final indicator = tester.widget<CupertinoActivityIndicator>(spinner);
      expect(indicator.color, const Color(0xFF3C3C43));
      expect(indicator.radius, 11);

      await tester.pump(const Duration(seconds: 12));
    });
  });

  // ------------------------- 3. LxTestSheet -------------------------
  group('LxTestSheet 深色模式按钮', () {
    testWidgets('「开始测试」字色是 MeiloAccent.content(accent)（非白）',
        (tester) async {
      final scripts = <LxScript>[
        LxScript.parse(_rawA)!,
      ];
      final hub = LxSourceHub(scripts: scripts, engineFactory: (onMessage) => FakeEngine()..onMessage = onMessage);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showLxTestSheet(
                    ctx,
                    hub: hub,
                    scripts: scripts,
                    findSample: (p, k) async => null,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final Text button = tester.widget<Text>(find.text('开始测试'));
      expect(button.style?.color, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(button.style?.color, isNot(Colors.white));
      // ListView 用 iOS 回弹物理。
      expect(
        tester.widget<ListView>(find.byType(ListView)).physics,
        isA<BouncingScrollPhysics>(),
      );
    });
  });

  // ------------------------- 4. SourceAuditPage -------------------------
  SourceAuditRow auditRow({
    required String sourceId,
    required String groupId,
    bool ok = true,
  }) =>
      SourceAuditRow(
        groupId: groupId,
        group: '网易云',
        sourceId: sourceId,
        sourceName: '测试链路',
        tier: 'FLAC',
        ok: ok,
        format: 'flac',
        bytes: 1000000,
        ms: 100,
        sample: '晴天 · 周杰伦',
        url: ok ? 'http://fake/1.flac' : null,
      );

  Widget auditHost(AppState state, SourceAuditService svc) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SourceAuditPage(
          router: SourceRouter(customSpecs: const <SourceSpec>[]),
          state: state,
          service: svc,
        ),
      ),
    ),
  );

  Future<SourceAuditService> serviceWithReport({
    required List<SourceAuditRow> rows,
  }) async {
    final rep = SourceAuditReport(
      startedAt: DateTime(2026, 1, 1),
      finishedAt: DateTime(2026, 1, 1, 0, 1),
      complete: true,
      rows: rows,
    );
    SharedPreferences.setMockInitialValues(<String, Object>{
      SourceAuditService.prefsKey: jsonEncode(rep.toJson()),
    });
    final svc = SourceAuditService();
    await svc.load();
    return svc;
  }

  testWidgets('复制报告走 showToast，不出 Material SnackBar', (tester) async {
    final svc = await serviceWithReport(
      rows: <SourceAuditRow>[auditRow(sourceId: 'a', groupId: 'wy')],
    );
    await tester.pumpWidget(auditHost(AppState(), svc));
    await tester.pumpAndSettle();

    expect(find.text('复制报告'), findsOneWidget);
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsNothing);
    expect(toastMsg.value, '报告已复制');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('清理托管死链先弹 confirmDestructive，确认后才删', (tester) async {
    final state = AppState();
    final script = LxScript.parse(_rawA)!;
    state.markLxScripts(<LxScript>[script]);
    final svc = await serviceWithReport(
      rows: <SourceAuditRow>[
        auditRow(sourceId: 'lx-${script.id}', groupId: 'wy', ok: false),
      ],
    );
    // 标记为托管。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'lx.catalog.managed.v1',
      jsonEncode(<String>[script.id]),
    );

    await tester.pumpWidget(auditHost(state, svc));
    await tester.pumpAndSettle();

    expect(find.text('清理失效音源'), findsOneWidget);
    await tester.tap(find.text('清理'));
    await tester.pumpAndSettle();

    // 先弹确认表，脚本还在。
    expect(find.textContaining('个失效音源？'), findsOneWidget);
    expect(state.lxScripts.length, 1);

    await tester.tap(find.text('清理失效音源').last);
    await tester.pumpAndSettle();
    expect(state.lxScripts, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    expect(toastMsg.value, contains('已删除'));
    await tester.pump(const Duration(seconds: 3));
  });

  // ------------------------- 5. SourcePriorityPage -------------------------
  SourceSpec spec(String id) => SourceSpec(
    id: id,
    platform: 'test',
    name: id,
    desc: '测试链路',
    seed: 50,
    fetch: (rid) async => 'http://cdn.test/$rid',
  );

  Widget prioHost(AppState state, SourceRouter router) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SourcePriorityPage(state: state, router: router),
      ),
    ),
  );

  testWidgets('点「优先使用扩展音源」文字即可切换', (tester) async {
    final state = AppState();
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[spec('kuwo.music')],
    );
    await tester.pumpWidget(prioHost(state, router));
    expect(state.scriptsFirst, isTrue);

    await tester.tap(find.text('优先使用扩展音源'));
    await tester.pumpAndSettle();
    expect(state.scriptsFirst, isFalse);
    expect(router.scriptsFirst, isFalse);
  });

  testWidgets('外部 state.markLxScripts 后页面自动刷新', (tester) async {
    final state = AppState();
    final router = SourceRouter(customSpecs: const <SourceSpec>[]);
    await tester.pumpWidget(prioHost(state, router));
    expect(find.text('还没有导入音乐扩展音源'), findsOneWidget);

    state.markLxScripts(<LxScript>[LxScript.parse(_rawA)!]);
    await tester.pumpAndSettle();

    expect(find.text('还没有导入音乐扩展音源'), findsNothing);
    expect(find.text('1. 甲源'), findsOneWidget);
  });

  // ------------------------- 6. LxScriptsPage -------------------------
  testWidgets('粘贴框紧跟「收起粘贴框」行，取消会清空文本', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_lightHost(LxScriptsPage(state: state)));

    await tester.tap(find.text('就地粘贴'));
    await tester.pumpAndSettle();

    expect(find.text('收起粘贴框'), findsOneWidget);
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    // 字段在「测试音源」行之前（即紧跟粘贴行）。
    final fieldOffset = tester.getTopLeft(field).dy;
    final testRowOffset = tester.getTopLeft(find.text('测试音源')).dy;
    expect(fieldOffset, lessThan(testRowOffset));

    await tester.enterText(field, '/* @name 半截脚本');
    expect(tester.widget<TextField>(field).controller!.text, contains('半截脚本'));

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);

    // 再打开时框是空的。
    await tester.tap(find.text('就地粘贴'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
  });

  // ------------------------- 7. SubsonicPage -------------------------
  testWidgets('不使用 Material CircularProgressIndicator', (tester) async {
    final state = AppState();
    await tester.pumpWidget(
      _lightHost(
        SubsonicPage(state: state),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    // 源码层面钉住两处 CupertinoActivityIndicator（loading + opening）。
    final src = File('lib/ui/subsonic_page.dart').readAsStringSync();
    final matches = RegExp(r'CupertinoActivityIndicator\(').allMatches(src);
    expect(matches.length, 2);
    expect(src, isNot(contains('CircularProgressIndicator(')));
  });
}
