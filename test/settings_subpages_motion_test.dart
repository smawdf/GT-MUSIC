import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/account_page.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/data_page.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/lyric_rows.dart';
import 'package:gt_listen/ui/sleep_sheet.dart';
import 'package:gt_listen/ui/source_priority_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

Widget _host(Widget child, {bool reduced = false}) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );

Future<String> _fakeGet(Uri uri, Map<String, String> headers) async => '{}';
Future<List<String>> _noCookies(Uri uri, Map<String, String> headers) async =>
    const <String>[];

LxScript _script(String raw) {
  final script = LxScript.parse(raw);
  expect(script, isNotNull);
  return script!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('1. 歌词实时预览与滑杆标签', () {
    testWidgets('state 改动实时反映到预览卡与 valueLabel', (tester) async {
      final state = AppState();
      state.markLyricScale(lyricScaleForFontSize(34));
      state.markLyricOffset(300);
      await tester.pumpWidget(_host(Column(
        children: <Widget>[
          LyricLivePreviewCard(state: state, dark: false),
          LyricFontSizeRow(state: state),
          LyricOffsetRow(state: state),
        ],
      )));
      await tester.pumpAndSettle();

      expect(find.text('偏移 +0.3s'), findsOneWidget);
      final sizes = tester
          .widgetList<Text>(find.text('让每一个字都落在心跳上'))
          .map((text) => text.style?.fontSize)
          .toList();
      expect(sizes, contains(34.0));
      final previewText = tester.widget<Text>(find.text('让每一个字都落在心跳上'));
      expect(previewText.maxLines, isNull);
      expect(previewText.style?.height, closeTo(1.34, 0.0001));
      final sample = tester.widget<Text>(find.text('这一句唱完，下一句就会亮起'));
      expect(sample.maxLines, isNull);
      expect(sample.style?.height, closeTo(1.35, 0.0001));

      final sliders = find.byType(IosSlider);
      expect(sliders, findsNWidgets(2));
      expect(tester.widget<IosSlider>(sliders.at(0)).valueLabel!(34),
          contains('sp'));
      expect(tester.widget<IosSlider>(sliders.at(1)).valueLabel!(300),
          '+0.3s');
    });

    testWidgets('窄屏大字号下预览样例自然换行且不裁切', (tester) async {
      final state = AppState();
      state.markLyricScale(lyricScaleForFontSize(40));
      await tester.pumpWidget(_host(MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 700),
          textScaler: TextScaler.linear(1.5),
        ),
        child: SizedBox(
          width: 288,
          child: LyricLivePreviewCard(state: state, dark: false),
        ),
      )));
      await tester.pumpAndSettle();

      final first = find.text('让每一个字都落在心跳上');
      final second = find.text('这一句唱完，下一句就会亮起');
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      for (final finder in <Finder>[first, second]) {
        final paragraph = tester.renderObject<RenderParagraph>(finder);
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      final firstBottom = tester.getBottomRight(first).dy;
      final secondTop = tester.getTopLeft(second).dy;
      expect(secondTop, greaterThan(firstBottom));
    });

    testWidgets('减动效下偏移胶囊直接落终态，无 pending 动画', (tester) async {
      final state = AppState();
      state.markLyricOffset(300);
      await tester.pumpWidget(
        _host(LyricLivePreviewCard(state: state, dark: false), reduced: true),
      );
      await tester.pumpAndSettle();

      expect(find.text('偏移 +0.3s'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('2. 预加载 valueLabel 与缓存分段容量条', (tester) async {
    await tester.pumpWidget(_host(Column(
      children: <Widget>[
        PreloadSlider(ahead: 0, onChanged: (_) {}),
        CacheUsageRow(
          usage: const CacheUsage(5 * 1024 * 1024, 12),
          clearing: false,
          onClear: () {},
        ),
        CacheBucketRow(
          icon: Icons.image,
          title: '封面',
          subtitle: '封面缓存',
          load: () async => const CacheUsage(1024 * 1024, 2),
          clear: () async {},
          clearActionKey: const ValueKey<String>('cache-clear-cover'),
        ),
        CacheBucketRow(
          icon: Icons.music_note,
          title: '歌词',
          subtitle: '歌词缓存',
          load: () async => const CacheUsage(1024 * 1024, 3),
          clear: () async {},
          clearActionKey: const ValueKey<String>('cache-clear-lyric'),
        ),
      ],
    )));
    await tester.pumpAndSettle();

    final slider = tester.widget<IosSlider>(find.byType(IosSlider));
    expect(slider.valueLabel!(0), '关闭');
    expect(slider.valueLabel!(3), matches(RegExp(r'^\d+\s*\S+$')));
    expect(find.byType(AnimatedFractionallySizedBox), findsWidgets);
    for (final label in <String>['音频', '封面', '歌词']) {
      expect(find.textContaining(label), findsWidgets, reason: label);
    }
  });

  group('3. 数据统计数字滚动入场', () {
    DataSummaryCard card() => const DataSummaryCard(
          historyCount: 12,
          favCount: 4,
          libraryCount: 8,
          episodeCount: 3,
        );

    testWidgets('正常模式挂 TweenAnimationBuilder<double> 并显示终值',
        (tester) async {
      await tester.pumpWidget(_host(card()));
      expect(
        find.byWidgetPredicate((w) => w is TweenAnimationBuilder<double>),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(find.text('12 条'), findsOneWidget);
      expect(find.text('4 条'), findsOneWidget);
      expect(find.text('8 项 · 3 首'), findsOneWidget);
    });

    testWidgets('disableAnimations 时 duration 为 0 且直接渲染终值',
        (tester) async {
      await tester.pumpWidget(_host(card(), reduced: true));
      final tween = tester.widget<TweenAnimationBuilder<double>>(
        find.byWidgetPredicate((w) => w is TweenAnimationBuilder<double>),
      );
      expect(tween.duration, Duration.zero);
      await tester.pumpAndSettle();
      expect(find.text('12 条'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('4. 音源优先级页拖拽手柄与 onReorder 写回 state', (tester) async {
    final state = AppState();
    state.markLxScripts(<LxScript>[
      _script('/* @name 甲源\n * @author 本地\n */\n// a'),
      _script('/* @name 乙源\n * @author 本地\n */\n// b'),
      _script('/* @name 丙源\n * @author 本地\n */\n// c'),
    ]);
    final router = SourceRouter(customSpecs: const <SourceSpec>[]);
    await tester.pumpWidget(
      _host(SourcePriorityPage(state: state, router: router)),
    );
    await tester.pumpAndSettle();

    final list = find.byType(ReorderableListView);
    expect(list, findsOneWidget);
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(6));

    // ignore: deprecated_member_use
    tester.widget<ReorderableListView>(list).onReorder!(0, 2);
    await tester.pumpAndSettle();
    expect(
      state.lxScripts.map((script) => script.name).toList(),
      <String>['乙源', '甲源', '丙源'],
    );
  });

  group('5. 账号页登录态点阵灯与失效胶囊', () {
    Widget sessionHost(AccountSession session) {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty.withSession(session).toJson(),
        ),
      });
      return _host(AccountPage(get: _fakeGet, setCookies: _noCookies));
    }

    testWidgets('已登录平台渲染 10×10 点阵灯', (tester) async {
      await tester.pumpWidget(sessionHost(const AccountSession(
        platform: 'netease',
        cookie: 'MUSIC_U=test; __csrf=1',
        savedAt: 1,
      )));
      await tester.pumpAndSettle();

      expect(find.text('已登录'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) =>
            w is SizedBox &&
            w.width == 10 &&
            w.height == 10 &&
            w.child is CustomPaint),
        findsWidgets,
      );
    });

    testWidgets('stale 平台保留副标并渲染需重登胶囊', (tester) async {
      await tester.pumpWidget(sessionHost(const AccountSession(
        platform: 'netease',
        cookie: 'MUSIC_U=test; __csrf=1',
        savedAt: 1,
        expiredAt: 1760000000000,
      )));
      await tester.pumpAndSettle();

      expect(find.textContaining('登录可能已失效，点此重登'), findsOneWidget);
      expect(find.text('需重登'), findsOneWidget);
      expect(find.text('重新登录'), findsOneWidget);
    });
  });

  testWidgets('6. 定时关闭液态滚轮与自定义分钟同步且可提交', (tester) async {
    int? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () async {
            result = await Navigator.of(context).push<int>(
              MaterialPageRoute<int>(
                builder: (_) =>
                    const Scaffold(body: SleepSheet(minutes: 0)),
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();

    final wheel = find.byType(ListWheelScrollView);
    expect(wheel, findsOneWidget);
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();

    expect(find.text('开始计时：30 分钟后停止'), findsOneWidget);
    final controller =
        tester.widget<ListWheelScrollView>(wheel).controller as FixedExtentScrollController;
    expect(controller.selectedItem, 5);

    await tester.tap(find.text('开始计时：30 分钟后停止'));
    await tester.pumpAndSettle();
    expect(result, 30);
  });
}
