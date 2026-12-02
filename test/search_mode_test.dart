import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/category_grid.dart';
import 'package:gt_listen/ui/search.dart';

/// 搜索空态的三个入口必须跟着内容模式走。
///
/// 背景（2026-10-29 用户问「我怎么只有听书了，音乐没了吗」）：音乐模式下
/// 「试试这些」还是单田芳/郭德纲，「按题材」还是听书 12 栏目，点哪个都只出书，
/// 于是看起来像这个 App 只剩听书。这里把两套入口都锁住。
Future<void> _pump(WidgetTester tester, AppMode mode) async {
  final state = AppState();
  await tester.runAsync(state.load);
  await tester.pumpWidget(
    ModeScope(
      controller: ModeController(mode),
      child: MaterialApp(
        home: Scaffold(
          body: SearchView(
            state: state,
            palette: CoverPalette.fallback,
            onOpenBook: (id) async {},
            onClose: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('音乐模式：按曲风 + 歌手种子词，不给听书栏目', (tester) async {
    await _pump(tester, AppMode.music);

    expect(find.text('按曲风'), findsOneWidget);
    expect(find.text('按题材'), findsNothing);
    // 曲风磁贴（GridView.count 一律 eager 建，屏外的也能找到）。
    expect(find.text('华语'), findsOneWidget);
    expect(find.text('摇滚'), findsOneWidget);
    expect(find.text('有声小说'), findsNothing);
    // 种子词换成歌手，不再出现演播者。
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('单田芳'), findsNothing);
  });

  testWidgets('听书模式：按题材 + 演播者种子词，不给曲风', (tester) async {
    await _pump(tester, AppMode.book);

    expect(find.text('按题材'), findsOneWidget);
    expect(find.text('按曲风'), findsNothing);
    expect(find.text('有声小说'), findsOneWidget);
    expect(find.text('华语'), findsNothing);
    expect(find.text('单田芳'), findsOneWidget);
    expect(find.text('周杰伦'), findsNothing);
  });

  testWidgets('点曲风磁贴：词写进搜索框，按曲风搜源站', (tester) async {
    await _pump(tester, AppMode.music);

    await tester.ensureVisible(find.text('华语'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('华语'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final field = tester.widget<CupertinoTextField>(
      find.byType(CupertinoTextField),
    );
    expect(field.controller!.text, '华语');
  });

  test('两张磁贴表：曲风有自己的配色，粤语两边同色', () {
    expect(kMusicGenreTiles.length, 12);
    expect(kEchoCategoryTiles.length, 12);
    final hua = categoryTileOf('华语');
    final shu = categoryTileOf('有声小说');
    expect(hua.start, isNot(shu.start));
    // 粤语是唯一重叠项：两表给的渐变对必须一致，否则换模式会跳色。
    expect(kMusicGenreTiles['粤语']!.start, kEchoCategoryTiles['粤语']!.start);
    expect(kMusicGenreTiles['粤语']!.end, kEchoCategoryTiles['粤语']!.end);
    // 没登记的题材退到中性靛蓝，不炸。
    expect(categoryTileOf('源站新栏目').start, kFallbackCategoryTile.start);
  });
}
