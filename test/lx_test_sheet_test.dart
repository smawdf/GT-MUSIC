import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/lx_source.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/ui/lx_test_sheet.dart';

import 'lx_fake_engine.dart';

LxScript scriptOf(String name, {String author = '本地'}) =>
    LxScript.parse('/* @name $name\n * @author $author */\n// body')!;

MusicSong sampleOf() => const MusicSong(
  id: 186016,
  name: '晴天',
  artist: '周杰伦',
  source: MusicPlatform.netease,
  rid: 'wy:186016',
);

void main() {
  testWidgets('给出样本后逐条脚本冒结果，成功行带复制', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final engine = FakeEngine();
    final scripts = <LxScript>[scriptOf('甲源'), scriptOf('乙源')];
    final hub = LxSourceHub(
      scripts: scripts,
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: scripts,
                  findSample: (platform, keyword) async => sampleOf(),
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

    // 能力表还空着时默认档落在无损（不是母带），否则每条脚本都会回「不支持这一档」。
    expect(find.text('无损'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '晴天');
    await tester.tap(find.text('开始测试'));
    await tester.pumpAndSettle();

    expect(find.text('晴天 · 周杰伦'), findsOneWidget);
    expect(find.textContaining('成功 · '), findsNWidgets(2));
    expect(find.text('复制'), findsNWidgets(2));
    expect((engine.requests.first['info'] as Map)['type'], 'flac');
  });

  testWidgets('没搜到样本时说清楚，不摆一排「还没测」', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final scripts = <LxScript>[scriptOf('甲源')];
    final hub = LxSourceHub(scripts: scripts);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: scripts,
                  findSample: (platform, keyword) async => null,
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
    await tester.enterText(find.byType(TextField), '不存在的歌');
    await tester.tap(find.text('开始测试'));
    await tester.pumpAndSettle();

    expect(find.text('没搜到样本，换个关键词再试'), findsOneWidget);
    expect(find.text('甲源'), findsNothing);
  });
  testWidgets('能力表还空时默认档落在无损，不会一开口就母带', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final engine = FakeEngine();
    final scripts = <LxScript>[scriptOf('甲源')];
    final hub = LxSourceHub(
      scripts: scripts,
      engineFactory: (onMessage) => engine..onMessage = onMessage,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: scripts,
                  findSample: (platform, keyword) async => sampleOf(),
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

    // 网易云默认档是无损；一上来就母带会让每条脚本都回「不支持这一档」。
    expect(find.text('无损'), findsOneWidget);

    // 默认档就是弹层上显示的那一档，不用真发请求去验。
  });

  testWidgets('支持切换到 B站 音源并输入 BV 号测试脚本', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final engine = FakeEngine(
      sources: const <String, Object?>{
        'bili': {
          'actions': ['musicUrl'],
          'qualitys': ['128k', '320k', 'flac', 'hires'],
        },
      },
    );
    final scripts = <LxScript>[scriptOf('CIT 源')];
    final hub = LxSourceHub(
      scripts: scripts,
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      preload: '// preload',
      mediaProbe: (_) async => const MediaProbe(bytes: 4000000, format: 'm4a'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: scripts,
                  findSample: (platform, keyword) async => sampleOf(),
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

    await tester.tap(find.text('B站'));
    await tester.pumpAndSettle();
    expect(find.text('320k'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'BV1GJ411x7h7');
    await tester.tap(find.text('开始测试'));
    await tester.pumpAndSettle();

    expect(find.text('BV1GJ411x7h7 · B站'), findsOneWidget);
    expect(hub.healthOf(scripts.single.id)?.ok, isTrue);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.textContaining('成功 · '), findsOneWidget);
    expect((engine.requests.single['source']), 'bili');
    expect((engine.requests.single['info'] as Map)['type'], '320k');
  });

  testWidgets('360dp 窄屏下 6 个平台芯片完整显示无溢出且可切换', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final scripts = <LxScript>[scriptOf('甲源')];
    final hub = LxSourceHub(scripts: scripts, preload: '// preload');
    addTearDown(hub.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: scripts,
                  findSample: (platform, keyword) async => sampleOf(),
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

    for (final label in kLxSourceLabels.values) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('B站'));
    await tester.pumpAndSettle();
    expect(find.text('320k'), findsOneWidget);
  });

  testWidgets('无启用脚本时不发搜索也不渲染空卡片', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    var searchCalls = 0;
    final disabled = scriptOf('甲源').copyWith(enabled: false);
    final hub = LxSourceHub(scripts: <LxScript>[disabled], preload: '// preload');
    addTearDown(hub.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: <LxScript>[disabled],
                  findSample: (platform, keyword) async {
                    searchCalls++;
                    return sampleOf();
                  },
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

    expect(find.text('没有启用的脚本'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '晴天');
    await tester.tap(find.text('开始测试'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));

    expect(searchCalls, 0);
  });

  testWidgets('运行中锁定平台切换且忽略重复回车提交，不串台', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final sampleCompleter = Completer<MusicSong?>();
    var searchCalls = 0;
    final engine = FakeEngine();
    final scripts = <LxScript>[scriptOf('甲源')];
    final hub = LxSourceHub(
      scripts: scripts,
      engineFactory: (onMessage) => engine..onMessage = onMessage,
      preload: '// preload',
    );
    addTearDown(hub.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showLxTestSheet(
                  ctx,
                  hub: hub,
                  scripts: scripts,
                  findSample: (platform, keyword) {
                    searchCalls++;
                    return sampleCompleter.future;
                  },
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

    await tester.enterText(find.byType(TextField), '晴天');
    await tester.tap(find.text('开始测试'));
    await tester.pump();
    expect(find.text('正在测…'), findsOneWidget);

    // 运行中尝试切到 B站 和再次回车，都不应生效。
    await tester.tap(find.text('B站'));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(searchCalls, 1);

    sampleCompleter.complete(sampleOf());
    await tester.pumpAndSettle();

    expect(engine.requests.single['source'], 'wy');
    expect(find.text('晴天 · 周杰伦'), findsOneWidget);
  });
}
