import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child, {Size size = const Size(320, 640)}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: size.width,
        child: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(1.3)),
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => toastMsg.value = '');

  testWidgets('容量条只按音频预算计算，不显示封面/歌词图例', (tester) async {
    await tester.pumpWidget(
      _host(
        CacheUsageRow(
          usage: const CacheUsage(400 * 1024 * 1024, 7),
          clearing: false,
          budgetMb: 512,
          onClear: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bar = tester.widget<AnimatedFractionallySizedBox>(
      find.byType(AnimatedFractionallySizedBox),
    );
    expect(bar.widthFactor, closeTo(400 / 512, 0.001));
    expect(find.text('音频 400 MB / 512 MB'), findsOneWidget);
    expect(find.text('78%'), findsOneWidget);
    expect(find.textContaining('封面'), findsNothing);
    expect(find.textContaining('歌词'), findsNothing);
  });

  testWidgets('不限时只显示音频缓存不限，不显示进度条', (tester) async {
    await tester.pumpWidget(
      _host(
        CacheUsageRow(
          usage: const CacheUsage(5 * 1024 * 1024, 12),
          clearing: false,
          budgetMb: 0,
          onClear: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('音频缓存不限'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
    expect(find.byType(AnimatedFractionallySizedBox), findsNothing);
    expect(find.textContaining('封面'), findsNothing);
    expect(find.textContaining('歌词'), findsNothing);
  });

  testWidgets('320dp / 1.3x 下音频文本与百分比不溢出', (tester) async {
    await tester.pumpWidget(
      _host(
        CacheUsageRow(
          usage: const CacheUsage(400 * 1024 * 1024, 7),
          clearing: false,
          budgetMb: 512,
          onClear: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final text = find.text('音频 400 MB / 512 MB');
    expect(text, findsOneWidget);
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(text);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(320));
    expect(find.text('78%'), findsOneWidget);
  });

  testWidgets('清空失败或仍有占用时不报已清空，成功时按差额报腾出空间', (tester) async {
    var empty = false;
    var shouldThrow = false;
    Widget row() => CacheBucketRow(
      icon: Icons.image,
      title: '封面',
      subtitle: '封面缓存',
      load: () async => CacheUsage(empty ? 0 : 100 * 1024 * 1024, 4),
      clear: () async {
        if (shouldThrow) throw StateError('boom');
        empty = true;
      },
      clearActionKey: const ValueKey<String>('cache-clear-cover'),
      unit: '张',
    );

    await tester.pumpWidget(_host(row()));
    await tester.pumpAndSettle();

    shouldThrow = true;
    await tester.tap(find.byKey(const ValueKey<String>('cache-clear-cover')));
    await tester.pumpAndSettle();
    expect(toastMsg.value, '封面未清空，请重试');

    shouldThrow = false;
    await tester.tap(find.byKey(const ValueKey<String>('cache-clear-cover')));
    await tester.pumpAndSettle();
    expect(toastMsg.value, '封面已清空，腾出 100 MB');
    await tester.pump(const Duration(seconds: 3));
    expect(toastMsg.value, isEmpty);
  });

  testWidgets('仍读到占用时只报未清空，不按差额虚报腾出', (tester) async {
    await tester.pumpWidget(
      _host(
        CacheBucketRow(
          icon: Icons.text_fields,
          title: '歌词',
          subtitle: '歌词缓存',
          load: () async => const CacheUsage(100 * 1024 * 1024, 3),
          clear: () async {},
          clearActionKey: const ValueKey<String>('cache-clear-lyric'),
          unit: '首',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('cache-clear-lyric')));
    await tester.pumpAndSettle();
    expect(toastMsg.value, '歌词未清空，请重试');
    await tester.pump(const Duration(seconds: 3));
    expect(toastMsg.value, isEmpty);
  });

  testWidgets('统计失败可重试，清空后复查失败保留旧占用', (tester) async {
    var loadCount = 0;
    Widget row() => CacheBucketRow(
      icon: Icons.image,
      title: '封面',
      subtitle: '封面缓存',
      load: () async {
        loadCount += 1;
        if (loadCount == 1 || loadCount == 3) {
          throw StateError('scan failed');
        }
        return const CacheUsage(1024, 1);
      },
      clear: () async {},
      clearActionKey: const ValueKey<String>('cache-clear-cover-retry'),
      unit: '张',
    );

    await tester.pumpWidget(_host(row()));
    await tester.pumpAndSettle();
    expect(find.textContaining('统计失败，点击重试'), findsOneWidget);

    await tester.tap(find.textContaining('统计失败，点击重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 张 · 1 KB'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('cache-clear-cover-retry')),
    );
    await tester.pumpAndSettle();
    expect(toastMsg.value, '封面未清空，请重试');
    expect(find.textContaining('1 张 · 1 KB'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(toastMsg.value, isEmpty);
  });

  testWidgets('下载与缓存页点清空弹确认，取消不清空且可再次确认', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();

    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: PlayerService(state),
            themeController: ThemeController(),
            loadCacheUsage: () async => const CacheUsage(100 * 1024 * 1024, 7),
            loadCoverUsage: () async => const CacheUsage(0, 0),
            loadLyricUsage: () async => const CacheUsage(0, 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载与缓存'));
    await tester.pumpAndSettle();

    final clear = find.descendant(
      of: find.byType(CacheUsageRow),
      matching: find.text('清空'),
    );
    expect(clear, findsOneWidget);

    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.textContaining('离线音频'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('离线音频'), findsNothing);
    expect(toastMsg.value, isEmpty);
    expect(
      find.descendant(
        of: find.byType(CacheUsageRow),
        matching: find.text('清空'),
      ),
      findsOneWidget,
    );

    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.textContaining('离线音频'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('离线音频'), findsNothing);
    expect(toastMsg.value, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    expect(toastMsg.value, isEmpty);
  });
}
