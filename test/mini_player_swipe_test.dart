import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 迷你播放条的横滑切歌（Apple Music 手感）：
/// * 左滑 = 下一首，右滑 = 上一首；
/// * 走够 48dp（或松手甩得够快）才触发，短拖只回弹；
/// * `onPrev == null` 时右滑只做边界阻尼，绝不误触发下一首；
/// * 播放页展开中（sheetProgress > 0.01）把手势让出去；
/// * 垂直上拉展开的既有回调不受影响。
void main() {
  late int nextCount;
  late int prevCount;

  setUp(() {
    nextCount = 0;
    prevCount = 0;
  });

  AppState seeded() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['b1'] = BookAudio(
      id: 'b1',
      albumId: 1,
      title: '乱世枭雄',
      artist: '单田芳',
      total: 300,
      cover: '',
      palette: null,
      episodes: const [
        Episode(index: 1, rid: 'kw:1', name: '第1回', duration: 1200),
      ],
    );
    state.bookId = 'b1';
    state.epIndex = 7;
    return state;
  }

  Future<void> pumpCapsule(
    WidgetTester tester, {
    VoidCallback? onPrev,
    ValueListenable<double> compact = const AlwaysStoppedAnimation<double>(0),
    ValueListenable<double>? sheetProgress,
    GestureDragStartCallback? onVerticalDragStart,
    GestureDragUpdateCallback? onVerticalDragUpdate,
    GestureDragEndCallback? onVerticalDragEnd,
  }) async {
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: seeded(),
              bookId: 'b1',
              compact: compact,
              sheetProgress: sheetProgress,
              onVerticalDragStart: onVerticalDragStart,
              onVerticalDragUpdate: onVerticalDragUpdate,
              onVerticalDragEnd: onVerticalDragEnd,
              onOpen: () {},
              onToggle: () {},
              onNext: () => nextCount++,
              onPrev: onPrev,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder swipeArea() => find.byKey(const ValueKey<String>('mini-swipe'));

  /// 分段移动并留出时间戳，让速度轨迹接近真实手指（而不是一步甩到位）。
  Future<void> swipeBy(
    WidgetTester tester,
    double dx, {
    int steps = 4,
    int stepMs = 40,
  }) async {
    final gesture = await tester.startGesture(tester.getCenter(swipeArea()));
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(dx / steps, 0));
      await tester.pump(Duration(milliseconds: stepMs));
    }
    await gesture.up();
    // 松手后的滑出 / 回弹最多 280ms，多给一帧收尾。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pump();
  }

  testWidgets('左滑超过阈值：只触发下一首', (tester) async {
    await pumpCapsule(tester, onPrev: () => prevCount++);

    await swipeBy(tester, -80);

    expect(nextCount, 1);
    expect(prevCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('右滑超过阈值：只触发上一首', (tester) async {
    await pumpCapsule(tester, onPrev: () => prevCount++);

    await swipeBy(tester, 80);

    expect(prevCount, 1);
    expect(nextCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有 onPrev：右滑只回弹，不误触发下一首', (tester) async {
    await pumpCapsule(tester);

    await swipeBy(tester, 120);

    expect(nextCount, 0);
    expect(prevCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('短距离拖拽：跟手位移后回弹归零，两边都不触发', (tester) async {
    await pumpCapsule(tester, onPrev: () => prevCount++);
    final startX = tester.getTopLeft(find.byType(CoverArt)).dx;

    // 24dp / 320ms ≈ 75px/s：距离和速度都在阈值以下。
    final gesture = await tester.startGesture(tester.getCenter(swipeArea()));
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(-6, 0));
      await tester.pump(const Duration(milliseconds: 80));
    }
    final draggedX = tester.getTopLeft(find.byType(CoverArt)).dx;
    // 拖动中内容真的跟手走了（只动内容区，不是整条玻璃）。
    expect(draggedX, lessThan(startX - 10));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pump();

    expect(nextCount, 0);
    expect(prevCount, 0);
    // 回弹后回到原位。
    expect(tester.getTopLeft(find.byType(CoverArt)).dx, closeTo(startX, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('紧凑态（compact = 1）左右滑照常切歌', (tester) async {
    await pumpCapsule(
      tester,
      onPrev: () => prevCount++,
      compact: const AlwaysStoppedAnimation<double>(1),
    );

    await swipeBy(tester, -80);
    expect(nextCount, 1);
    expect(prevCount, 0);

    await swipeBy(tester, 80);
    expect(nextCount, 1);
    expect(prevCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页展开中（sheetProgress > 0.01）：横滑不切歌', (tester) async {
    await pumpCapsule(
      tester,
      onPrev: () => prevCount++,
      sheetProgress: const AlwaysStoppedAnimation<double>(0.5),
    );
    final startX = tester.getTopLeft(find.byType(CoverArt)).dx;

    await swipeBy(tester, -120);
    await swipeBy(tester, 120);

    expect(nextCount, 0);
    expect(prevCount, 0);
    // 也不产生跟手位移：手势整个让给正在展开的播放页。
    expect(tester.getTopLeft(find.byType(CoverArt)).dx, closeTo(startX, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('垂直上拉回调不回归', (tester) async {
    var starts = 0;
    var updates = 0;
    var ends = 0;
    await pumpCapsule(
      tester,
      onPrev: () => prevCount++,
      onVerticalDragStart: (_) => starts++,
      onVerticalDragUpdate: (_) => updates++,
      onVerticalDragEnd: (_) => ends++,
    );

    await tester.drag(swipeArea(), const Offset(0, -80));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));

    expect(starts, greaterThan(0));
    expect(updates, greaterThan(0));
    expect(ends, 1);
    // 上拉不是切歌。
    expect(nextCount, 0);
    expect(prevCount, 0);
    expect(tester.takeException(), isNull);
  });
}
