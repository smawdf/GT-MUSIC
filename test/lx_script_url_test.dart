// URL 导入与无头（headerless）LX 脚本的回归测试。
//
// 覆盖三层：元数据 parse/upsert、URL 规范化与下载、整页 widget 交互。
// 网络全部走注入的假 fetcher，不碰真实 HTTP；错误行一律检查 key 不泄漏。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_sandbox.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_script_store.dart';
import 'package:gt_listen/lx_script_url.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/lx_scripts_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kCitRaw = 'const SCRIPT_BRAND = "lx-cit"; '
    'const SCRIPT_VER = "1.5.6"; '
    'const { EVENT_NAMES, on, send } = globalThis.lx; '
    'send(EVENT_NAMES.inited, { status: true, sources: {} });';
const String kCitUrl = 'https://music.qingjiucx.com/plugin/cit/lx?key=cit_abc123';
const String kNamedRaw = '''
/*!
 * @name 某源
 * @version 1.2.0
 * @author somebody
 */
globalThis.lx.on('request', async () => 'http://x')
''';
const String kCitHeadedRaw = '''
/*!
 * @name lx-cit
 * @version 1.5.7
 * @author 惜缘惜梦
 */
const { EVENT_NAMES, on, send } = globalThis.lx;
send(EVENT_NAMES.inited, { status: true, sources: {} });
''';

LxHttpResponse _ok(String body) =>
    LxHttpResponse(statusCode: 200, body: body);

Widget _host(AppState state, LxUrlTextFetcher fetch) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: LxScriptsPage(state: state, fetchUrlScript: fetch),
        ),
      ),
    );

/// 假引擎：init 时立刻上报一条 showUpdateAlert，让 checkUpdate 不必等 4 秒。
class _UpdateEngine implements LxEngine {
  _UpdateEngine(this.updateUrl);

  final String updateUrl;

  late void Function(Map<String, Object?> message) onMessage;

  @override
  String evaluate(String code) {
    if (code.trim().isEmpty || !code.contains('__lx_native__')) {
      onMessage(<String, Object?>{
        'action': 'init',
        'data': <String, Object?>{
          'status': true,
          'info': <String, Object?>{
            'sources': <String, Object?>{
              'wy': <String, Object?>{
                'actions': <String>['musicUrl'],
                'qualitys': <String>['128k'],
              },
            },
          },
        },
      });
      onMessage(<String, Object?>{
        'action': 'showUpdateAlert',
        'data': <String, Object?>{'updateUrl': updateUrl, 'log': '新版本'},
      });
    }
    return 'undefined';
  }

  @override
  void pump() {}

  @override
  void dispose() {}
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 3));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('无头脚本解析', () {
    test('lx-cit 常量给出名字、版本、来源与稳定 id', () {
      final script = LxScript.parse(kCitRaw, sourceUrl: kCitUrl);
      expect(script, isNotNull);
      expect(script!.name, 'lx-cit');
      expect(script.version, '1.5.6');
      expect(script.sourceUrl, kCitUrl);
      expect(script.id, LxScript.idOf(name: 'lx-cit'));
      expect(script.raw, kCitRaw);
    });

    test('没有品牌常量时依次用 fallbackName、URL 兜底，且不泄漏 query', () {
      final headless = 'const { EVENT_NAMES, send } = globalThis.lx; '
          'send(EVENT_NAMES.inited, { status: true, sources: {} });';
      expect(
        LxScript.parse(headless, fallbackName: '粘贴的源', sourceUrl: kCitUrl)!
            .name,
        '粘贴的源',
      );
      final fromUrl = LxScript.parse(headless, sourceUrl: kCitUrl)!;
      expect(fromUrl.name, 'music.qingjiucx.com · cit/lx');
      expect(fromUrl.name, isNot(contains('secret')));
      expect(fromUrl.name, isNot(contains('key=')));
      expect(
        LxScript.nameFromUrl('https://music.qingjiucx.com/plugin/cit/lx?key=secret'),
        'music.qingjiucx.com · cit/lx',
      );
    });

    test('空 SCRIPT_NAME 落到 SCRIPT_BRAND', () {
      final raw = kCitRaw.replaceFirst(
        'const SCRIPT_BRAND',
        'const SCRIPT_NAME = ""; const SCRIPT_BRAND',
      );
      expect(LxScript.parse(raw)!.name, 'lx-cit');
    });

    test('普通 JS、HTML、半截注释仍被拒', () {
      expect(LxScript.parse('console.log(1)'), isNull);
      expect(
        LxScript.parse(
          '<!DOCTYPE html><html><body>globalThis.lx EVENT_NAMES</body></html>',
        ),
        isNull,
      );
      expect(LxScript.parse('/* @version 1.0 */'), isNull);
    });

    test('upsert 保留 enabled 与老 sourceUrl', () {
      final script = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      var table = LxScriptStore.upsert(<LxScript>[], script);
      table = LxScriptStore.setEnabled(table, script.id, false);
      final updated = LxScript.parse(
        kCitRaw.replaceFirst('1.5.6', '1.5.7'),
        sourceUrl: '',
      )!;
      final merged = LxScriptStore.upsert(table, updated).single;
      expect(merged.enabled, isFalse);
      expect(merged.sourceUrl, kCitUrl);
      expect(merged.version, '1.5.7');
    });
  });

  group('URL 规范化与识别', () {
    test('query 原样保留；引号、零宽字符、中文标点与聊天后缀被清掉', () {
      expect(
        LxScriptUrlImport.normalizeUrl(kCitUrl),
        kCitUrl,
      );
      expect(LxScriptUrlImport.normalizeUrl('"$kCitUrl"'), kCitUrl);
      expect(LxScriptUrlImport.normalizeUrl("'$kCitUrl'"), kCitUrl);
      expect(
        LxScriptUrlImport.normalizeUrl('\uFEFF\u200B$kCitUrl\u200C\u2060'),
        kCitUrl,
      );
      expect(LxScriptUrlImport.normalizeUrl('$kCitUrl，。'), kCitUrl);
      expect(
        LxScriptUrlImport.extractUrls(
          '"链接：$kCitUrl，这个链接应该可以直接导入吧"',
        ),
        <String>[kCitUrl],
      );
    });

    test('GitHub / Gitee blob 改写为 raw，大小写 host 亦可', () {
      expect(
        LxScriptUrlImport.normalizeUrl(
          'https://GitHub.com/owner/repo/blob/main/lx/source.js',
        ),
        'https://raw.githubusercontent.com/owner/repo/main/lx/source.js',
      );
      expect(
        LxScriptUrlImport.normalizeUrl(
          'https://gitee.com/owner/repo/blob/master/source.js',
        ),
        'https://gitee.com/owner/repo/raw/master/source.js',
      );
    });

    test('looksLikeUrlInput 区分聊天文本与脚本正文', () {
      expect(LxScriptUrlImport.looksLikeUrlInput(kCitUrl), isTrue);
      expect(
        LxScriptUrlImport.looksLikeUrlInput('$kCitUrl\nhttps://example.com/a.js'),
        isTrue,
      );
      expect(
        LxScriptUrlImport.looksLikeUrlInput('这个 $kCitUrl 可以导入吗'),
        isTrue,
      );
      expect(
        LxScriptUrlImport.looksLikeUrlInput(
          'const API_URL = "https://example.com/api";',
        ),
        isFalse,
      );
      expect(
        LxScriptUrlImport.looksLikeUrlInput(
          '/* @name 源\n * @repository https://github.com/o/r\n */\n// body',
        ),
        isFalse,
      );
    });

    test('displayLabel 去掉 query，密钥不出现在错误行', () {
      expect(LxScriptUrlImport.displayLabel(kCitUrl),
          'music.qingjiucx.com/plugin/cit/lx');
      expect(LxScriptUrlImport.displayLabel(kCitUrl), isNot(contains('key=')));
    });
  });

  group('下载与批量导入', () {
    test('LxFetcher 注入路径：403 / 超时 / 超限给出中文原因', () async {
      await expectLater(
        downloadLxScriptFromUrl(
          kCitUrl,
          fetch: (req) async => LxHttpResponse(statusCode: 403, body: 'no'),
        ),
        throwsA(isA<LxUrlImportException>().having(
          (e) => e.message,
          'message',
          contains('HTTP 403'),
        )),
      );
      await expectLater(
        downloadLxScriptFromUrl(
          kCitUrl,
          fetch: (req) async => throw TimeoutException('late'),
        ),
        throwsA(isA<LxUrlImportException>().having(
          (e) => e.message,
          'message',
          contains('下载超时'),
        )),
      );
      await expectLater(
        downloadLxScriptFromUrl(
          kCitUrl,
          fetch: (req) async =>
              _ok(List<String>.filled(512 * 1024 + 1, 'x').join()),
        ),
        throwsA(isA<LxUrlImportException>().having(
          (e) => e.message,
          'message',
          contains('512 KB'),
        )),
      );
      await expectLater(
        downloadLxScriptFromUrl(
          kCitUrl,
          fetch: (req) async => _ok('<!DOCTYPE html><html>error</html>'),
        ),
        throwsA(isA<LxUrlImportException>().having(
          (e) => e.message,
          'message',
          contains('网页'),
        )),
      );
      await expectLater(
        downloadLxScriptFromUrl(
          kCitUrl,
          fetch: (req) async => _ok('   '),
        ),
        throwsA(isA<LxUrlImportException>().having(
          (e) => e.message,
          'message',
          contains('空的'),
        )),
      );
    });

    test('一批里同时收下带 @name 与无头脚本，并记下 sourceUrl', () async {
      const namedUrl = 'https://example.com/named.js?key=named_secret';
      final result = await LxScriptUrlImport.run(
        urls: <String>[namedUrl, kCitUrl],
        existing: const <LxScript>[],
        fetchText: (String url) async {
          final value = <String, Object>{
            namedUrl: kNamedRaw,
            kCitUrl: kCitRaw,
          }[url]!;
          return value as String;
        },
      );
      expect(result.added, <String>['某源', 'lx-cit']);
      expect(result.skipped, isEmpty);
      expect(result.scripts.map((s) => s.name), containsAll(<String>['某源', 'lx-cit']));
      expect(
        result.scripts.firstWhere((s) => s.name == 'lx-cit').sourceUrl,
        kCitUrl,
      );
    });

    test('更新已有脚本保留 enabled: false，空 sourceUrl 延用旧值', () async {
      final original = LxScript.parse(
        kCitRaw.replaceFirst('1.5.6', '1.5.5'),
        sourceUrl: kCitUrl,
      )!;
      final existing = LxScriptStore.setEnabled(
        LxScriptStore.upsert(<LxScript>[], original),
        original.id,
        false,
      );
      final result = await LxScriptUrlImport.run(
        urls: <String>[kCitUrl],
        existing: existing,
        fetchText: (String url) async => kCitRaw,
      );
      expect(result.updated, <String>['lx-cit']);
      expect(result.scripts.single.enabled, isFalse);
      expect(result.scripts.single.sourceUrl, kCitUrl);
      expect(result.scripts.single.version, '1.5.6');
    });

    test('失败逐条记 skipped：网页、空、超限、403/404、超时、非 LX', () async {
      _n = 0;
      const bad = 'https://example.com/bad.js?key=cit_abc123';
      final result = await LxScriptUrlImport.run(
        urls: List<String>.filled(7, bad),
        existing: const <LxScript>[],
        fetchText: (String url) async {
          switch (_n++) {
            case 0:
              return '<!DOCTYPE html><html><body>404</body></html>';
            case 1:
              return '  ';
            case 2:
              return List<String>.filled(512 * 1024 + 1, 'x').join();
            case 3:
              throw const LxUrlImportException('链接拒绝访问（HTTP 403），请检查 key 或权限');
            case 4:
              throw const LxUrlImportException('链接不存在（HTTP 404）');
            case 5:
              throw const LxUrlImportException('下载超时，请检查网络或稍后再试');
            default:
              return 'console.log(1)';
          }
        },
      );
      expect(result.changed, 0);
      expect(result.skipped, hasLength(7));
      for (final skip in result.skipped) {
        expect(skip.fileName, 'example.com/bad.js');
        expect(skip.fileName, isNot(contains('cit_abc123')));
        expect(skip.reason, isNot(contains('cit_abc123')));
      }
      expect(result.skipped.map((s) => s.reason),
          contains('链接拒绝访问（HTTP 403），请检查 key 或权限'));
      expect(result.skipped.map((s) => s.reason), contains('下载超时，请检查网络或稍后再试'));
      expect(result.skipped.map((s) => s.reason), contains('链接内容不像是 LX 脚本'));
    });
  });

  group('整页 widget 导入', () {
    testWidgets('从链接导入：中文聊天文本里的链接也能解析并落盘', (tester) async {
      final state = AppState();
      Future<String> fetch(String url) async => kCitRaw;
      await tester.pumpWidget(_host(state, fetch));
      await tester.tap(find.text('从链接导入'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        '链接：$kCitUrl，这个应该可以直接导入吧',
      );
      await tester.tap(find.text('导入'));
      await _settle(tester);

      expect(state.lxScripts.single.name, 'lx-cit');
      expect(state.lxScripts.single.version, '1.5.6');
      expect(state.lxScripts.single.sourceUrl, kCitUrl);
      expect(find.text('lx-cit'), findsOneWidget);
      expect(find.text('v1.5.6'), findsWidgets);
      final prefs = await SharedPreferences.getInstance();
      expect(LxScriptStore.decode(prefs.getString('set.lxScripts')).single.sourceUrl,
          kCitUrl);
    });

    testWidgets('失败链接保留输入，原因写在没导入的且不泄漏 key', (tester) async {
      final state = AppState();
      Future<String> fetch(String url) async =>
          throw LxUrlImportException('链接不存在（HTTP 404）');
      await tester.pumpWidget(_host(state, fetch));
      await tester.tap(find.text('从链接导入'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), kCitUrl);
      await tester.tap(find.text('导入'));
      await _settle(tester);

      expect(state.lxScripts, isEmpty);
      expect(find.text('没导入的'), findsOneWidget);
      expect(find.text('music.qingjiucx.com/plugin/cit/lx'), findsOneWidget);
      expect(find.textContaining('HTTP 404'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first),
        isA<TextField>().having(
          (f) => f.controller!.text,
          'controller text',
          kCitUrl,
        ),
      );
    });

    testWidgets('就地粘贴里的链接被自动识别并导入', (tester) async {
      final state = AppState();
      Future<String> fetch(String url) async => kCitRaw;
      await tester.pumpWidget(_host(state, fetch));
      await tester.tap(find.text('就地粘贴'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), kCitUrl);
      await tester.tap(find.text('导入'));
      await _settle(tester);

      expect(state.lxScripts.single.name, 'lx-cit');
      expect(state.lxScripts.single.sourceUrl, kCitUrl);
    });

    testWidgets('从剪贴板导入自动识别 URL 并下载', (tester) async {
      final state = AppState();
      Future<String> fetch(String url) async => kCitRaw;
      Future<Object?> fakeClipboard(MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, Object?>{
            'text': '链接：$kCitUrl，帮我导入',
          };
        }
        return null;
      }

      final messenger = TestDefaultBinaryMessengerBinding.instance;
      const channel = SystemChannels.platform;
      messenger.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fakeClipboard);
      addTearDown(() => messenger.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(_host(state, fetch));
      await tester.tap(find.text('从剪贴板导入'));
      await _settle(tester);

      expect(state.lxScripts.single.name, 'lx-cit');
      expect(state.lxScripts.single.sourceUrl, kCitUrl);
    });
  });

  group('无头→有头脚本升级兼容', () {
    test('canUpdateTo 允许同 id、无头→同名有头；拒绝不同名与已有作者变更', () {
      final headless = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      final headed = LxScript.parse(kCitHeadedRaw, sourceUrl: kCitUrl)!;

      // 同 id 直接放行。
      expect(headless.canUpdateTo(headless), isTrue);

      // 无头（空作者）→ 同名有头：允许。
      expect(headed.author, '惜缘惜梦');
      expect(headed.name, headless.name);
      expect(headed.id, isNot(headless.id));
      expect(headless.canUpdateTo(headed), isTrue);

      // 无头 → 不同名的有头脚本：拒绝。
      final otherName = LxScript.parse(kCitHeadedRaw.replaceFirst(
        '@name lx-cit',
        '@name other-cit',
      ))!;
      expect(headless.canUpdateTo(otherName), isFalse);

      // 已有作者 → 另一作者：拒绝。
      final otherAuthor = LxScript.parse(kCitHeadedRaw.replaceFirst(
        '@author 惜缘惜梦',
        '@author 别的作者',
      ))!;
      expect(headed.canUpdateTo(otherAuthor), isFalse);
      expect(headless.canUpdateTo(otherAuthor), isTrue);

      // 已有作者 → 空作者（无头）：拒绝。
      expect(headed.canUpdateTo(headless), isFalse);
    });

    test('replace 原位替换无头脚本，保序/保留 enabled 与 sourceUrl 且去重', () {
      final headless = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      final headed = LxScript.parse(kCitHeadedRaw, sourceUrl: '')!;
      final other = LxScript.parse(kNamedRaw)!;

      var list = <LxScript>[other, headless];
      list = LxScriptStore.setEnabled(list, headless.id, false);

      final result = LxScriptStore.replace(list, headless.id, headed);
      expect(result, hasLength(2));
      expect(result[0].id, other.id);
      expect(result[1].id, headed.id);
      expect(result[1].enabled, isFalse);
      expect(result[1].sourceUrl, kCitUrl);
      expect(result[1].version, '1.5.7');
      expect(result[1].author, '惜缘惜梦');
      expect(result.map((s) => s.id), isNot(contains(headless.id)));
    });

    test('replace 去除列表中已存在的目标 id，避免重复', () {
      final headless = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      final headed = LxScript.parse(kCitHeadedRaw)!;
      final other = LxScript.parse(kNamedRaw)!;
      // 目标 id 已作为另一条出现在列表后面。
      final list = <LxScript>[headless, other, headed];

      final result = LxScriptStore.replace(list, headless.id, headed);
      expect(result, hasLength(2));
      expect(result.map((s) => s.id), <String>[headed.id, other.id]);
    });

    testWidgets('检查更新→更新：无头 lx-cit 升级为有头版本，原位替换不重复', (tester) async {
      final state = AppState();
      final headless = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      state.markLxScripts(<LxScript>[headless]);

      const updateUrl = 'https://cdn.test/lx-cit-headed.js';
      final hub = LxSourceHub(
        scripts: <LxScript>[headless],
        engineFactory: (onMessage) =>
            _UpdateEngine(updateUrl)..onMessage = onMessage,
        fetch: (req) async =>
            LxHttpResponse(statusCode: 200, body: kCitHeadedRaw),
        preload: '// preload',
      );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LxScriptsPage(state: state, hub: hub),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await _settle(tester);

      expect(find.text('更新'), findsOneWidget);
      await tester.ensureVisible(find.text('更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更新'));
      await _settle(tester);

      expect(state.lxScripts, hasLength(1));
      final updated = state.lxScripts.single;
      expect(updated.id, LxScript.idOf(name: 'lx-cit', author: '惜缘惜梦'));
      expect(updated.name, 'lx-cit');
      expect(updated.author, '惜缘惜梦');
      expect(updated.version, '1.5.7');
      expect(updated.sourceUrl, kCitUrl);
      hub.dispose();
    });

    testWidgets('全部更新：checkUpdate 返回不同 updateUrl 的有头脚本也能原位升级',
        (tester) async {
      final state = AppState();
      final headless = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      state.markLxScripts(<LxScript>[headless]);

      const updateUrl = 'https://cdn.test/lx-cit-headed.js';
      final hub = LxSourceHub(
        scripts: <LxScript>[headless],
        engineFactory: (onMessage) =>
            _UpdateEngine(updateUrl)..onMessage = onMessage,
        fetch: (req) async =>
            LxHttpResponse(statusCode: 200, body: kCitHeadedRaw),
        preload: '// preload',
      );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LxScriptsPage(state: state, hub: hub),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await _settle(tester);

      expect(find.textContaining('全部更新'), findsOneWidget);
      await tester.ensureVisible(find.textContaining('全部更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('全部更新'));
      await _settle(tester);

      expect(state.lxScripts, hasLength(1));
      expect(state.lxScripts.single.author, '惜缘惜梦');
      expect(state.lxScripts.single.version, '1.5.7');
      expect(state.lxScripts.single.sourceUrl, kCitUrl);
      hub.dispose();
    });
  });

  group('页面缺陷修复回归', () {
    test('versionLabel 不产生 vv 前缀，compareVersion 正确判定升降级', () {
      final withV = LxScript.parse(
        '/* @name 源\n * @version v1.5.6\n */\n// body',
      )!;
      final plain = LxScript.parse(
        '/* @name 源\n * @version 1.5.6\n */\n// body',
      )!;
      expect(withV.versionLabel, 'v1.5.6');
      expect(plain.versionLabel, 'v1.5.6');
      expect(LxScript.compareVersion('1.5.7', 'v1.5.6'), greaterThan(0));
      expect(LxScript.compareVersion('1.5.5', '1.5.6'), lessThan(0));
      expect(LxScript.compareVersion('v1.5.6', '1.5.6'), 0);
    });

    test('AppState.markLxScripts 在仅 sourceUrl 变更时也写回落盘', () async {
      final state = AppState();
      final local = LxScript.parse(kCitRaw, sourceUrl: '')!;
      state.markLxScripts(<LxScript>[local]);
      expect(state.lxScripts.single.sourceUrl, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final linked = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      state.markLxScripts(<LxScript>[linked]);
      expect(state.lxScripts.single.sourceUrl, kCitUrl);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final prefs = await SharedPreferences.getInstance();
      expect(
        LxScriptStore.decode(prefs.getString('set.lxScripts')).single.sourceUrl,
        kCitUrl,
      );
    });

    testWidgets('检出更新后删除脚本，不再残留全部更新入口也不会复活已删脚本',
        (tester) async {
      final state = AppState();
      final headless = LxScript.parse(kCitRaw, sourceUrl: kCitUrl)!;
      state.markLxScripts(<LxScript>[headless]);

      const updateUrl = 'https://cdn.test/lx-cit-headed.js';
      final hub = LxSourceHub(
        scripts: <LxScript>[headless],
        engineFactory: (onMessage) =>
            _UpdateEngine(updateUrl)..onMessage = onMessage,
        fetch: (req) async =>
            LxHttpResponse(statusCode: 200, body: kCitHeadedRaw),
        preload: '// preload',
      );
      addTearDown(hub.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LxScriptsPage(state: state, hub: hub),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await _settle(tester);

      expect(find.textContaining('全部更新'), findsOneWidget);

      await tester.ensureVisible(find.bySemanticsLabel('删除 lx-cit'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('删除 lx-cit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除脚本'));
      await _settle(tester);

      expect(state.lxScripts, isEmpty);
      expect(find.textContaining('全部更新'), findsNothing);
    });

    testWidgets('sourceUrl 指向更旧版本时，检查更新不会误报降级', (tester) async {
      final state = AppState();
      final newer = LxScript.parse(kCitHeadedRaw, sourceUrl: kCitUrl)!;
      final olderHeaded = kCitHeadedRaw.replaceFirst('1.5.7', '1.5.6');
      state.markLxScripts(<LxScript>[newer]);

      var fetchedSourceUrl = 0;
      final hub = LxSourceHub(
        scripts: <LxScript>[newer],
        engineFactory: (onMessage) => _NoUpdateEngine()..onMessage = onMessage,
        preload: '// preload',
      );
      addTearDown(hub.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LxScriptsPage(
              state: state,
              hub: hub,
              fetchUrlScript: (_) async {
                fetchedSourceUrl++;
                return olderHeaded;
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      await _settle(tester);

      expect(fetchedSourceUrl, 1);
      expect(find.text('更新'), findsNothing);
      expect(find.textContaining('全部更新'), findsNothing);
    });

    testWidgets('外部修改 AppState.lxScripts 时页面自动刷新，打开开关触发试跑',
        (tester) async {
      final state = AppState();
      final disabled = LxScript.parse(kNamedRaw)!.copyWith(enabled: false);
      final hub = LxSourceHub(
        scripts: <LxScript>[],
        engineFactory: (onMessage) => _NoUpdateEngine()..onMessage = onMessage,
        preload: '// preload',
      );
      addTearDown(hub.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LxScriptsPage(state: state, hub: hub),
          ),
        ),
      ));
      expect(find.text('还没有音乐扩展音源'), findsOneWidget);

      state.markLxScripts(<LxScript>[disabled]);
      hub.setScripts(<LxScript>[disabled]);
      await tester.pumpAndSettle();
      expect(find.text('某源'), findsOneWidget);
      expect(find.textContaining('wy 最高'), findsNothing);

      // 打开开关后自动试跑并展示能力摘要。
      await tester.ensureVisible(find.text('某源'));
      await tester.pumpAndSettle();
      final switchFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'IosSwitch',
      );
      await tester.tap(switchFinder);
      await _settle(tester);

      expect(state.lxScripts.single.enabled, isTrue);
      expect(find.textContaining('wy 最高 128k'), findsOneWidget);
    });
  });
}

class _NoUpdateEngine implements LxEngine {
  late void Function(Map<String, Object?> message) onMessage;

  @override
  String evaluate(String code) {
    if (code.trim().isEmpty || !code.contains('__lx_native__')) {
      onMessage(<String, Object?>{
        'action': 'init',
        'data': <String, Object?>{
          'status': true,
          'info': <String, Object?>{
            'sources': <String, Object?>{
              'wy': <String, Object?>{
                'actions': <String>['musicUrl'],
                'qualitys': <String>['128k'],
              },
            },
          },
        },
      });
    }
    return 'undefined';
  }

  @override
  void pump() {}

  @override
  void dispose() {}
}

int _n = 0;
