import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/pressable.dart';
import 'package:gt_listen/ui/ios/category_grid.dart';

void main() {
  const labels = <String>['有声小说', '广播剧', '音乐'];

  Future<void> pumpGrid(
    WidgetTester tester, {
    required ValueChanged<String> onTap,
    bool reducedMotion = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: Scaffold(
            body: CustomScrollView(
              slivers: <Widget>[
                SliverCategoryGrid(labels: labels, onTap: onTap),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// The outer AnimatedScale of the first card (the icon micro-scale is a
  /// descendant, so it cannot be the first one listed under the Pressable).
  double cardScale(WidgetTester tester) => tester
      .widgetList<AnimatedScale>(
        find.descendant(
          of: find.byType(Pressable).first,
          matching: find.byType(AnimatedScale),
        ),
      )
      .first
      .scale;

  testWidgets('SliverCategoryGrid renders labels and reports the tapped label', (
    tester,
  ) async {
    final tapped = <String>[];
    await pumpGrid(tester, onTap: tapped.add);

    expect(find.byType(SliverCategoryGrid), findsOneWidget);
    for (final label in labels) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    await tester.tap(find.text('有声小说'));
    await tester.pump();
    expect(tapped, <String>['有声小说']);
  });

  testWidgets('pressing a tile scales it to 0.96 and release restores 1.0', (
    tester,
  ) async {
    await pumpGrid(tester, onTap: (_) {});
    expect(cardScale(tester), 1.0);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(Pressable).first),
    );
    // Pressable waits for kPressTimeout before reporting a press; then the
    // 130ms AnimatedScale needs time to settle at its target.
    await tester.pump(const Duration(milliseconds: 300));
    expect(cardScale(tester), closeTo(0.96, 0.001));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(cardScale(tester), closeTo(1.0, 0.001));
  });

  testWidgets('reduced motion keeps the tile scale at 1.0 while pressed', (
    tester,
  ) async {
    await pumpGrid(tester, onTap: (_) {}, reducedMotion: true);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(Pressable).first),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(cardScale(tester), 1.0);

    await gesture.up();
    await tester.pump();
    expect(cardScale(tester), 1.0);
  });

  test('categoryTileOf resolves known Echo/Music tiles and falls back', () {
    final echo = categoryTileOf('有声小说');
    expect(echo.label, '有声小说');
    expect(echo.icon, kEchoCategoryTiles['有声小说']!.icon);

    final genre = categoryTileOf('摇滚');
    expect(genre.label, '摇滚');
    expect(genre.icon, kMusicGenreTiles['摇滚']!.icon);

    final unknown = categoryTileOf('完全未知的分类');
    expect(unknown.label, '完全未知的分类');
    expect(unknown.icon, kFallbackCategoryTile.icon);
    expect(unknown.start, kFallbackCategoryTile.start);
    expect(unknown.end, kFallbackCategoryTile.end);
  });
}
