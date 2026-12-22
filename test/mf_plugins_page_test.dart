import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_hub.dart';
import 'package:gt_listen/mf_plugin.dart';
import 'package:gt_listen/mf_plugin_import.dart';
import 'package:gt_listen/mf_sandbox.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/book_search_surface.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/ios/sheet.dart';
import 'package:gt_listen/ui/mf_plugins_page.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 只回 __mf_load / __mf_setup / __mf_invoke 的假引擎：widget 测试不跑真 QuickJS。
class _TestEngine implements MfEngine {
  _TestEngine(this._onMessage);

  final void Function(Map<String, Object?>) _onMessage;

  @override
  String evaluate(String code) {
    if (code.startsWith('__mf_load(')) {
      return jsonEncode(<String, Object?>{
        'ok': true,
        'meta': <String, Object?>{
          'platform': '喜马拉雅',
          'version': '1.0.0',
          'srcUrl': 'https://example.com/ximalaya.js',
          'supportedSearchType': <String>['album'],
          'methods': <String>['search'],
        },
      });
    }
    if (code.startsWith('__mf_invoke(')) {
      _onMessage(<String, Object?>{
        'action': 'callResult',
        'data': <String, Object?>{
          'callId': 'x',
          'ok': true,
          'result': <String, Object?>{'isEnd': true, 'data': <Object?>[]},
        },
      });
    }
    return 'null';
  }

  @override
  void dispose() {}

  @override
  void pump() {}
}

MfEngine _engineFactory(void Function(Map<String, Object?>) onMessage) =>
    _TestEngine(onMessage);

const String _js = 'module.exports = { platform: "喜马拉雅" };';

Widget _host(
  AppState state, {
  MfUrlTextFetcher? fetchUrl,
}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MfPluginsPage(
            state: state,
            fetchUrl: fetchUrl,
            engineFactory: _engineFactory,
            preload: '// preload',
          ),
        ),
      ),
    );

/// 假时钟推不动真异步 IO：真等一下再回假时钟看画面。
Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('等待的画面没出现：$finder');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('空态清楚说明支持的听书源范围', (tester) async {
    final state = AppState();
    await tester.pumpWidget(_host(state));
    expect(find.text('从订阅链接导入'), findsOneWidget);
    expect(find.textContaining('支持 MusicFree 格式听书'), findsOneWidget);
    expect(find.textContaining('猫耳 FM'), findsOneWidget);
    expect(state.mfPlugins, isEmpty);
  });

  testWidgets('已安装插件显示版本与开关，拨动开关写回 state', (tester) async {
    final state = AppState()
      ..markMfPlugins(<MfPluginEntry>[
        MfPluginEntry(
          id: 'a',
          name: '喜马拉雅听书',
          platform: '喜马拉雅',
          version: '2.3.1',
          supportedSearchType: const <String>['album', 'music'],
        ),
      ]);
    await tester.pumpWidget(_host(state));
    expect(find.text('喜马拉雅听书  v2.3.1'), findsOneWidget);
    expect(find.textContaining('专辑/单集'), findsOneWidget);
    final switches = find.byType(IosSwitch);
    expect(switches, findsOneWidget);
    expect(state.mfPlugins.single.enabled, isTrue);
    await tester.tap(switches);
    await tester.pump();
    expect(state.mfPlugins.single.enabled, isFalse);
  });

  testWidgets('订阅链接：拉取清单 → 勾选听书源 → 确认导入', (tester) async {
    final state = AppState();
    final fetched = <Uri>[];
    Future<String> fetch(Uri uri) async {
      fetched.add(uri);
      if (uri.path.endsWith('.js')) return _js;
      return jsonEncode(<Object?>[
        <String, Object?>{
          'name': '喜马拉雅听书',
          'url': 'https://example.com/ximalaya.js',
        },
        <String, Object?>{
          'name': '普通音乐插件',
          'url': 'https://example.com/music.js',
        },
      ]);
    }

    await tester.pumpWidget(_host(state, fetchUrl: fetch));
    await tester.tap(find.text('从订阅链接导入'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/subscription.json',
    );
    await tester.tap(find.text('拉取清单'));
    await _until(tester, find.text('订阅清单（2 个）'));
    await tester.pumpAndSettle();

    // 抽屉必须包在 IosSheetPlate 里，避免透明底透出下层页面文字；浅色下抓手走暗色。
    expect(find.byType(IosSheetPlate), findsOneWidget);
    expect(tester.widget<IosSheetGrip>(find.byType(IosSheetGrip)).dark, isFalse);

    // 默认只勾「像听书源」的一条，并默认筛到「仅看听书源」。
    expect(find.text('普通音乐插件'), findsNothing);
    expect(find.text('导入选中的 1 个插件'), findsOneWidget);
    await tester.tap(find.text('导入选中的 1 个插件'));
    await tester.pumpAndSettle();
    await _until(tester, find.byType(IosSwitch));
    await tester.pumpAndSettle();

    expect(fetched, contains(Uri.parse('https://example.com/subscription.json')));
    expect(fetched, contains(Uri.parse('https://example.com/ximalaya.js')));
    expect(
      fetched.map((u) => u.toString()),
      isNot(contains('https://example.com/music.js')),
    );
    expect(state.mfPlugins, hasLength(1));
    expect(state.mfPlugins.single.name, '喜马拉雅听书');
    expect(state.mfPlugins.single.version, '1.0.0');
    // showToast 的 2.1s 收起定时器，测试结束前冲掉，免得留下 pending timer。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('编辑插件变量不崩溃且按 {key,name,hint} 正确保存', (tester) async {
    final state = AppState()
      ..markMfPlugins(<MfPluginEntry>[
        const MfPluginEntry(
          id: 'xm1',
          name: '喜马拉雅',
          platform: 'ximalaya',
          version: '1.2.6',
          enabled: true,
          supportedSearchType: <String>['album'],
          userVariables: <Map<String, String>>[
            <String, String>{'key': 'cookie', 'name': 'Cookie', 'hint': '可选登录态'},
          ],
        ),
      ]);
    await tester.pumpWidget(_host(state));
    // 点插件行内的变量图标打开抽屉
    final row = find.ancestor(
      of: find.text('喜马拉雅  v1.2.6'),
      matching: find.byType(IosListRow),
    );
    await tester.tap(find.descendant(of: row, matching: find.byType(Icon)).first);
    await tester.pumpAndSettle();
    expect(find.byType(IosSheetPlate), findsOneWidget);
    expect(tester.widget<IosSheetGrip>(find.byType(IosSheetGrip)).dark, isFalse);
    expect(find.text('Cookie'), findsOneWidget);
    expect(find.text('可选登录态'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1&_token=demo');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.mfPlugins.single.userVariableValues['cookie'], '1&_token=demo');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('深色纯白强调色下填充按钮前景色使用反差黑字（不白底白字）', (tester) async {
    final state = AppState();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(primary: Colors.white),
        ),
        home: Scaffold(
          body: SingleChildScrollView(child: MfPluginsPage(state: state)),
        ),
      ),
    );
    await tester.tap(find.text('从订阅链接导入'));
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.text('拉取清单'));
    expect(text.style?.color, isNot(Colors.white));
  });

  testWidgets('BookSearchSurface 来源筛选药丸可选单个听书插件并直达搜索', (tester) async {
    final queried = <String>[];
    final hub = MfHub(
      plugins: const <MfPluginEntry>[
        MfPluginEntry(
          id: 'lrts',
          name: '懒人听书',
          platform: 'lrts',
          version: '1.2.0',
          enabled: true,
          supportedSearchType: <String>['album'],
        ),
        MfPluginEntry(
          id: 'fq',
          name: '番茄畅听',
          platform: 'fanqie',
          version: '1.4.0',
          enabled: true,
          supportedSearchType: <String>['album'],
        ),
      ],
      loadCode: (entry) async {
        queried.add(entry.id);
        return '// ${entry.id}';
      },
      engineFactory: (onMessage) => _TestEngine(onMessage),
      preload: '',
      sandboxIdleTtl: null,
    );
    addTearDown(hub.dispose);

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BookSearchSurface(
                keyword: '',
                state: AppState(),
                onOpenBook: (_) async {},
                onPickKeyword: (_) {},
                mfHub: hub,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('book-source-picker')), findsOneWidget);
    expect(find.text('全部 ▾'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('book-source-picker')));
    await tester.pumpAndSettle();
    expect(find.byType(IosSheetPlate), findsOneWidget);
    expect(find.byKey(const ValueKey('book-source-option-lrts')), findsOneWidget);
    expect(find.byKey(const ValueKey('book-source-option-fq')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('book-source-option-lrts')));
    await tester.pumpAndSettle();
    expect(find.text('懒人听书 ▾'), findsOneWidget);

    // 换词触发搜索：只应唤醒被选中的 lrts，不碰 fq。
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BookSearchSurface(
                keyword: '凡人修仙传',
                state: AppState(),
                onOpenBook: (_) async {},
                onPickKeyword: (_) {},
                mfHub: hub,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(queried, <String>['lrts']);
  });
}
