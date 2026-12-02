import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/surface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 书库顶部分段控件：滑动胶囊 + 内容淡入 + 与设置页同一把尺子的位置。
void main() {
  Future<void> pumpShelf(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: ShelfView(
              state: state,
              palette: CoverPalette.fallback,
              onOpenBook: (id) async {},
              onOpenDiscover: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  AnimatedAlign thumbOf(WidgetTester tester) =>
      tester.widget<AnimatedAlign>(find.byType(AnimatedAlign));

  Finder thumbRect(WidgetTester tester) => find
      .descendant(
        of: find.byType(AnimatedAlign),
        matching: find.byType(Container),
      )
      .first;

  testWidgets('胶囊停在选中的那一档，换档时是滑过去的', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    await pumpShelf(tester, state);

    // 默认在第一档：胶囊贴左。
    expect(thumbOf(tester).alignment, const Alignment(-1, 0));
    // 滑动时长不能短到看不出动，也不能长到拖沓。
    // 源码 spring(ζ=1.0, k=1000) 落定约 220ms；范围留宽一点，别把调参锁死。
    expect(thumbOf(tester).duration.inMilliseconds, inInclusiveRange(180, 320));

    final startLeft = tester.getRect(thumbRect(tester)).left;
    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    // 中途位置必须真在相邻两档之间 —— 直接读控件属性只看得到目标值，
    // 所以要读渲染出来的矩形。
    final midLeft = tester.getRect(thumbRect(tester)).left;
    expect(midLeft, greaterThan(startLeft));

    await tester.pumpAndSettle();
    expect(thumbOf(tester).alignment, const Alignment(1, 0));
    expect(tester.getRect(thumbRect(tester)).left, greaterThan(midLeft));
  });

  testWidgets('胶囊宽度正好是一档的槽位，不越界', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    await pumpShelf(tester, state);

    final barWidth = tester.getSize(find.byType(SurfaceSegmented)).width;
    // 控件内缩 2 两遍（Glasmio 分段控件内距）-> 槽位 = (barWidth - 4) / 2。
    final slot = (barWidth - 4) / 2;
    final thumb = tester.getSize(thumbRect(tester));
    expect(thumb.width, moreOrLessEquals(slot, epsilon: 3));
  });

  testWidgets('换档后内容淡入一次，落定后完全不透明', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    await pumpShelf(tester, state);

    await tester.tap(find.textContaining('收藏 ('));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final fades = tester.widgetList<SliverFadeTransition>(
      find.byType(SliverFadeTransition),
    );
    expect(fades, isNotEmpty);
    expect(fades.first.opacity.value, lessThan(1));

    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
          .opacity
          .value,
      1,
    );
  });

  testWidgets('页头在分段控件之上，行首与设置页对齐', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    await pumpShelf(tester, state);

    expect(find.text('书库'), findsOneWidget);
    final title = tester.getRect(find.text('书库'));
    final bar = tester.getRect(find.byType(SurfaceSegmented));
    expect(title.bottom, lessThan(bar.top));
    // 设置页的正文行左右都是 16，书库控件不能比它更靠边。
    expect(bar.left, moreOrLessEquals(16, epsilon: 0.5));
    // MeiloX/Glasmio 分段控件轨道 32dp（GlassControls.kt），早先纸面版是 44dp。
    expect(bar.height, moreOrLessEquals(32, epsilon: 0.5));
  });

  testWidgets('计数变化时标签整体做一次过渡，不是硬跳', (tester) async {
    final state = AppState();
    await tester.runAsync(state.load);
    state.db['b1'] = BookAudio(
      id: 'b1',
      albumId: 1,
      title: '白眉大侠',
      artist: '单田芳',
      total: 1,
      cover: '',
      palette: null,
      episodes: [Episode(index: 1, rid: 'r1', name: '第一回', duration: 100)],
    );
    await pumpShelf(tester, state);
    expect(find.text('收藏 (0)'), findsOneWidget);

    state.toggleFavOf('b1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    // 过渡期间新旧两段文字共存，这正是「淡过去」而不是「替换掉」的证据。
    expect(find.text('收藏 (1)'), findsWidgets);
    await tester.pumpAndSettle();
    expect(find.text('收藏 (0)'), findsNothing);
    expect(find.text('收藏 (1)'), findsOneWidget);
  });
}
