import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/audio_cache.dart';
import 'package:gt_listen/preload.dart';
import 'package:gt_listen/ui/cache_page.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  // 「模式一切换」那条会走 ModeController.set（它顺手落盘）。不装 mock，
  // getInstance() 在测试环境等不到平台回包，整条用例就挂在 await 上。
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('格式化', () {
    test('字节数说人话：B / KB / MB / GB', () {
      expect(formatCacheBytes(0), '0 B');
      expect(formatCacheBytes(512), '512 B');
      expect(formatCacheBytes(2048), '2 KB');
      expect(formatCacheBytes(3 * 1024 * 1024), '3.0 MB');
      expect(formatCacheBytes(120 * 1024 * 1024), '120 MB');
      expect(formatCacheBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });

    test('档位标签：0 是关闭，单位跟着内容模式走（听书「回」/ 音乐「首」）', () {
      expect(preloadLabel(0), '关闭');
      expect(preloadLabel(1), '1 回');
      expect(preloadLabel(5), '5 回');
      expect(preloadLabel(1, music: true), '1 首');
      expect(preloadLabel(5, music: true), '5 首');
      expect(preloadLabel(0, music: true), '关闭');
    });
  });

  group('预加载滑块', () {
    testWidgets('滑块上限等于 kMaxPreloadAhead，拖动只落到整数档位', (tester) async {
      // 上层必须把回调值喂回去（真实链路里是 markPreloadAhead + 重建），
      // 否则滑杆一直拿旧值比对，测出来的「重复上报」是假象。
      final picked = <int>[];
      var ahead = 2;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => PreloadSlider(
              ahead: ahead,
              onChanged: (value) {
                picked.add(value);
                setState(() => ahead = value);
              },
            ),
          ),
        ),
      );

      // 没有 ModeScope 时按默认（音乐）走：这一档说的是「下面几首」。
      expect(find.text('预加载后面几首'), findsOneWidget);
      expect(find.text('2 首'), findsOneWidget);

      // 版式换成 iOS 滑杆后，「档位」这件事由 step + 回调里的取整保证，
      // 不再是 Material Slider 的 divisions；这里钉的是可滑到哪、落几档。
      final slider = tester.widget<IosSlider>(find.byType(IosSlider));
      expect(slider.max, kMaxPreloadAhead.toDouble());
      expect(slider.min, 0);
      expect(slider.step, 1);
      expect(slider.value, 2);

      // 点在轨道正中 = 2.5 档，必须落到整数 3，而且只上报一次。
      final center = tester.getCenter(find.byType(IosSlider));
      await tester.tapAt(center);
      await tester.pump();
      expect(picked, [3]);

      // 已经停在 3 档上再点同一点不该重复上报（连续回调会让上层反复落盘）。
      await tester.tapAt(center);
      await tester.pump();
      expect(picked, [3]);

      // 拖到最右：上一次上报必须是上限，且每一档都在合法区间内。
      await tester.drag(find.byType(IosSlider), const Offset(600, 0));
      await tester.pump();
      expect(picked.last, kMaxPreloadAhead);
      expect(picked.every((v) => v >= 0 && v <= kMaxPreloadAhead), isTrue);

      // 拖回最左是「关闭」，不是 0 回。
      await tester.drag(find.byType(IosSlider), const Offset(-600, 0));
      await tester.pump();
      expect(picked.last, 0);
      expect(preloadLabel(picked.last), '关闭');
    });

    // 纯函数那两条只证明「给了 music=false 就出回」；这里钉的是**页面真的
    // 去问了 ModeScope**。少写这一步的话，把 PreloadSlider 里的 music 变量
    // 写死成 true，函数测试照样全绿，界面上听书模式却永远说「首」。
    testWidgets('听书模式下标题、值、右端上限都说「回」', (tester) async {
      await tester.pumpWidget(
        ModeScope(
          controller: ModeController(AppMode.book),
          child: _wrap(PreloadSlider(ahead: 2, onChanged: (_) {})),
        ),
      );

      expect(find.text('预加载后面几回'), findsOneWidget);
      expect(find.text('2 回'), findsOneWidget);
      expect(find.text('$kMaxPreloadAhead 回'), findsOneWidget);
      expect(find.textContaining('首'), findsNothing);

      // 读屏念的那一句也必须跟着换，否则视障用户听到的还是「几首」。
      final semantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byType(IosSlider),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(semantics.properties.label, '预加载后面几回');
      expect(semantics.properties.value, '2 回');
    });

    testWidgets('模式一切换，同一个滑块就地重建（不需要重进页面）', (tester) async {
      final ctrl = ModeController(AppMode.music);
      await tester.pumpWidget(
        ModeScope(
          controller: ctrl,
          child: _wrap(PreloadSlider(ahead: 3, onChanged: (_) {})),
        ),
      );
      expect(find.text('3 首'), findsOneWidget);

      await ctrl.set(AppMode.book);
      await tester.pump();
      expect(find.text('3 回'), findsOneWidget);
      expect(find.text('3 首'), findsNothing);
    });

    testWidgets('0 档显示「关闭」', (tester) async {
      await tester.pumpWidget(
        _wrap(PreloadSlider(ahead: 0, onChanged: (_) {})),
      );
      expect(find.text('关闭'), findsOneWidget);
    });
  });

  group('占用行', () {
    testWidgets('显示数与大小，点清空回调一次（默认音乐模式说「首」）', (tester) async {
      var cleared = 0;
      await tester.pumpWidget(
        _wrap(
          CacheUsageRow(
            usage: const CacheUsage(5 * 1024 * 1024, 7),
            clearing: false,
            onClear: () => cleared++,
          ),
        ),
      );

      expect(find.text('7 首 · 5.0 MB'), findsOneWidget);
      await tester.tap(find.text('清空'));
      await tester.pump();
      expect(cleared, 1);
    });

    testWidgets('听书模式下同一行说「集」', (tester) async {
      await tester.pumpWidget(
        ModeScope(
          controller: ModeController(AppMode.book),
          child: _wrap(
            CacheUsageRow(
              usage: const CacheUsage(5 * 1024 * 1024, 7),
              clearing: false,
              onClear: () {},
            ),
          ),
        ),
      );

      expect(find.text('7 集 · 5.0 MB'), findsOneWidget);
      expect(find.text('7 首 · 5.0 MB'), findsNothing);
    });

    testWidgets('统计中显示占位，没有缓存时清空点不动', (tester) async {
      await tester.pumpWidget(
        _wrap(CacheUsageRow(usage: null, clearing: false, onClear: () {})),
      );
      expect(find.text('统计中…'), findsOneWidget);

      // 「不可点」不再靠 Material 按钮的 onPressed 是不是 null 来判断：
      // 换掉 TextButton 之后，行为本身（点了不回调）才是要钉的东西。
      var cleared = 0;
      await tester.pumpWidget(
        _wrap(
          CacheUsageRow(
            usage: CacheUsage.empty,
            clearing: false,
            onClear: () => cleared++,
          ),
        ),
      );
      await tester.tap(find.text('清空'), warnIfMissed: false);
      await tester.pump();
      expect(cleared, 0);
    });

    testWidgets('清空中按钮改名且不可点', (tester) async {
      var cleared = 0;
      await tester.pumpWidget(
        _wrap(
          CacheUsageRow(
            usage: const CacheUsage(1024, 1),
            clearing: true,
            onClear: () => cleared++,
          ),
        ),
      );
      expect(find.text('正在清空…'), findsOneWidget);
      await tester.tap(find.text('正在清空…'), warnIfMissed: false);
      await tester.pump();
      expect(cleared, 0);
    });
  });
}
