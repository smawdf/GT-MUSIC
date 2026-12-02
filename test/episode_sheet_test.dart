import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/downloads.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState state;

  setUp(() {
    // setBook/setEpisode 会顺手把历史写进 SharedPreferences，测试环境没有宿主
    // 插件会抛 MissingPluginException，且异常要到下一次 await 才浮出来，表现
    // 成「另一条用例莫名失败」。给个内存实现把这条路堵死。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    state = AppState();
    // 注入符合 lib/models.dart 规范的 BookAudio 与 Episode 实例
    state.db['b1'] = BookAudio(
      id: 'b1',
      albumId: 1001,
      title: '白眉大侠',
      artist: '单田芳',
      total: 50,
      cover: '',
      palette: CoverPalette.fallback,
      episodes: List.generate(
        50,
        (i) => Episode(
          index: i + 1,
          rid: 'rid_${i + 1}',
          name: '第${i + 1}回 细说安良',
          duration: 1200,
        ),
      ),
    );
    state.dbReady = true;
    state.setBook('b1');
    state.setEpisode(5);
  });

  group('EpisodeSheetContent 自动定位与滚动偏移测试', () {
    test('首回目 (epIndex=1) 初始滚动偏移为 0.0', () {
      state.setEpisode(1);
      final offsetAsc = EpisodeSheetContentState.calculateInitialScrollOffset(
        state: state,
        isAsc: true,
      );
      expect(offsetAsc, 0.0);
    });

    test('深层回目 (epIndex=20) 正序正向计算偏移，保留前置行可见上下文', () {
      state.setEpisode(20);
      final offset = EpisodeSheetContentState.calculateInitialScrollOffset(
        state: state,
        isAsc: true,
      );
      // episodes 是 0-indexed，回目20对应的 index 是 19
      // offset = listVerticalPadding (8.0) + 19 * 70.0 - 2 * 70.0 = 8.0 + 17 * 70 = 1198.0
      expect(offset, greaterThan(0.0));
      expect(offset, equals(8.0 + (19 * 70.0) - (2 * 70.0)));
    });

    test('倒序排列时正确映射回目在倒序列表中的相对位置', () {
      final total = state.book('b1')?.total ?? 50;
      state.setEpisode(total); // 最后一回在倒序中排第一位
      final offsetDesc = EpisodeSheetContentState.calculateInitialScrollOffset(
        state: state,
        isAsc: false,
      );
      expect(offsetDesc, 0.0);
    });
  });

  group('EpisodeSheetContent 播放态均衡器动效与生命周期测试', () {
    testWidgets('playing=true 时 EqualizerBars active 保持活跃', (tester) async {
      state.markPlaying(true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSheetContent(state: state, onPick: (_) {}),
          ),
        ),
      );
      await tester.pump();

      final eqFinder = find.byType(EqualizerBars);
      expect(eqFinder, findsOneWidget);
      final eqWidget = tester.widget<EqualizerBars>(eqFinder);
      expect(eqWidget.active, isTrue);
    });

    testWidgets('playing=false 时 EqualizerBars active 置为 false (动画静止省电)', (
      tester,
    ) async {
      state.markPlaying(false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSheetContent(state: state, onPick: (_) {}),
          ),
        ),
      );
      await tester.pump();

      final eqFinder = find.byType(EqualizerBars);
      expect(eqFinder, findsOneWidget);
      final eqWidget = tester.widget<EqualizerBars>(eqFinder);
      expect(eqWidget.active, isFalse);
    });

    testWidgets('运行时播放态切换：实时通知更新 EqualizerBars active', (tester) async {
      state.markPlaying(false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSheetContent(state: state, onPick: (_) {}),
          ),
        ),
      );
      await tester.pump();

      expect(
        tester.widget<EqualizerBars>(find.byType(EqualizerBars)).active,
        isFalse,
      );

      state.markPlaying(true);
      await tester.pump();

      expect(
        tester.widget<EqualizerBars>(find.byType(EqualizerBars)).active,
        isTrue,
      );
    });
  });

  group('EpisodeSheetContent 切集交互测试', () {
    testWidgets('抽屉顶部不再有「继续播放」药丸，续播只走底部播放条', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSheetContent(state: state, onPick: (_) {}),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('继续播放'), findsNothing);
    });

    testWidgets('点击当前可见回目行触发 onPick', (tester) async {
      int? pickedIndex;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSheetContent(
              state: state,
              onPick: (index) => pickedIndex = index,
            ),
          ),
        ),
      );
      await tester.pump();

      final currentRow = find.textContaining('第5回');
      expect(currentRow, findsOneWidget);

      await tester.tap(currentRow);
      await tester.pumpAndSettle();

      expect(pickedIndex, equals(5));
    });
  });

  group('抽屉底色与可读性（选集列表不能透明到看不清）', () {
    /// 相对亮度对比度，WCAG 口径：(L1+0.05)/(L2+0.05)。
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    test('墨底 + 白字 / 纸底 + 深字 的对比度都过 4.5:1', () {
      for (final dark in [true, false]) {
        final text = SheetPlate.textColor(dark);
        final muted = SheetPlate.mutedTextColor(dark);
        for (final bg in SheetPlate.colorsFor(dark)) {
          final solid = Color.alphaBlend(
            bg,
            dark ? Colors.black : Colors.white,
          );
          expect(
            contrast(text, solid),
            greaterThan(4.5),
            reason: '${dark ? '暗场' : '亮场'}正文对比度不足：text=$text bg=$solid',
          );
          expect(
            contrast(muted, solid),
            greaterThan(3.0),
            reason: '${dark ? '暗场' : '亮场'}次要文字对比度不足：muted=$muted bg=$solid',
          );
        }
      }
    });

    testWidgets('dark 抽屉挂墨底 + 白字，浅色主题也一样', (tester) async {
      // 故意用浅色主题：播放页是暗场，抽屉不能跟主题走。
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: EpisodeSheetContent(state: state, onPick: (_) {}, dark: true),
          ),
        ),
      );
      await tester.pump();

      final title = tester.widget<Text>(find.textContaining('选集 · '));
      expect(title.style?.color, equals(Colors.white));
    });

    testWidgets('浅场抽屉保持深字（设置页那种纸底）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: EpisodeSheetContent(
              state: state,
              onPick: (_) {},
              dark: false,
            ),
          ),
        ),
      );
      await tester.pump();

      final title = tester.widget<Text>(find.textContaining('选集 · '));
      // 浅场抽屉的正文色现在由 MeiloSkin 决定，断言跟着令牌走，别再钉死一个手调墨色。
      expect(title.style?.color, equals(MeiloSkin.text(false)));
    });

    testWidgets('showEpisodeSheet(dark: true) 实弹弹出墨底抽屉', (tester) async {
      final ctxKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: ctxKey,
          home: const Scaffold(body: SizedBox.expand()),
        ),
      );
      await tester.pumpAndSettle();

      showEpisodeSheet(
        context: ctxKey.currentContext!,
        state: state,
        onPick: (_) {},
        dark: true,
      );
      await tester.pumpAndSettle();

      expect(find.byType(SheetPlate), findsOneWidget);
      expect(tester.widget<SheetPlate>(find.byType(SheetPlate)).dark, isTrue);
    });
  });

  group('继续听：已听口径 / 已下角标 / 整本下载入口', () {
    /// 起一张抽屉。首帧之后才会去扫盘，扫完还要 setState，所以要多 pump 几次
    /// 把这几跳走完 —— 不用 pumpAndSettle，扫盘里的 await 不是动画帧。
    Future<void> pumpSheet(
      WidgetTester tester, {
      DownloadManager? downloads,
      CachedProbe? cachedProbe,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSheetContent(
              state: state,
              onPick: (_) {},
              dark: true,
              downloads: downloads,
              cachedProbe: cachedProbe,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    DownloadManager newManager() => DownloadManager(
      state: state,
      sources: SourceRouter(customSpecs: const <SourceSpec>[]),
    );

    testWidgets('header 报「已听 X 回 · 已下 Y 回」，听到哪回以历史记录为准', (tester) async {
      state.setEpisode(12);
      await pumpSheet(tester);

      expect(find.text('已听 12 回 · 已下 0 回'), findsOneWidget);
    });

    testWidgets('已缓存的回目行尾挂「已下」角标，当前回仍然有均衡器', (tester) async {
      await pumpSheet(
        tester,
        cachedProbe: (bookId, rid) async => rid == 'rid_5',
      );

      expect(find.text('已听 5 回 · 已下 1 回'), findsOneWidget);

      final currentRow = find.widgetWithText(FlatListRow, '第5回 细说安良');
      expect(
        find.descendant(of: currentRow, matching: find.text('已下')),
        findsOneWidget,
        reason: '已缓存的当前回应该同时有角标和均衡器',
      );
      expect(
        find.descendant(of: currentRow, matching: find.byType(EqualizerBars)),
        findsOneWidget,
      );

      final plainRow = find.widgetWithText(FlatListRow, '第4回 细说安良');
      expect(
        find.descendant(of: plainRow, matching: find.text('已下')),
        findsNothing,
        reason: '没缓存的行不该有角标',
      );
    });

    testWidgets('听过的回目行尾挂「已听」，当前回与后面的回都没有', (tester) async {
      await pumpSheet(tester); // setUp 里停在第五回

      final heardRow = find.widgetWithText(FlatListRow, '第4回 细说安良');
      expect(
        find.descendant(of: heardRow, matching: find.text('已听')),
        findsOneWidget,
        reason: '排在当前回前面的回目就是听过的',
      );

      final currentRow = find.widgetWithText(FlatListRow, '第5回 细说安良');
      expect(
        find.descendant(of: currentRow, matching: find.text('已听')),
        findsNothing,
        reason: '当前回正在听，不算听过',
      );

      final laterRow = find.widgetWithText(FlatListRow, '第6回 细说安良');
      expect(
        find.descendant(of: laterRow, matching: find.text('已听')),
        findsNothing,
      );
    });

    testWidgets('既听过又已下时只挂「已下」，两个角标不堆在一起', (tester) async {
      await pumpSheet(
        tester,
        cachedProbe: (bookId, rid) async => rid == 'rid_4',
      );

      final row = find.widgetWithText(FlatListRow, '第4回 细说安良');
      expect(
        find.descendant(of: row, matching: find.text('已下')),
        findsOneWidget,
      );
      expect(find.descendant(of: row, matching: find.text('已听')), findsNothing);
    });

    testWidgets('没有注入下载器就不画下载入口（别画一个点不动的按钮）', (tester) async {
      await pumpSheet(tester);

      expect(find.text('下载整本'), findsNothing);
    });

    testWidgets('注入下载器后 header 下出现「下载整本」', (tester) async {
      await pumpSheet(
        tester,
        downloads: newManager(),
        cachedProbe: (bookId, rid) async => false,
      );

      expect(find.text('下载整本'), findsOneWidget);
      expect(find.text('已全部缓存'), findsNothing);
    });

    testWidgets('整本都在盘上时入口变成「已全部缓存」', (tester) async {
      await pumpSheet(
        tester,
        downloads: newManager(),
        cachedProbe: (bookId, rid) async => true,
      );

      expect(find.text('已全部缓存'), findsOneWidget);
      expect(find.text('下载整本'), findsNothing);
      // 50 回全在，header 的已下数也要跟上。
      expect(find.text('已听 5 回 · 已下 50 回'), findsOneWidget);
    });

    testWidgets('「继续听」摘要说明接下来放哪几回，且不抢行标题的写法', (tester) async {
      await pumpSheet(tester);

      expect(find.text('接下来 · 第 6–8 回'), findsOneWidget);
      // 摘要里用带空格的「第 6 回」，行标题用「第5回」；两者不能混，否则
      // 点集数的选择器会撞上第二条文案。
      expect(find.textContaining('第5回'), findsOneWidget);
    });

    testWidgets('点「继续听」把列表滚回当前回', (tester) async {
      state.setEpisode(40);
      await pumpSheet(tester);

      // 先往上滚远，让当前回从树上消失。
      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(find.text('第40回 细说安良'), findsNothing);

      await tester.tap(find.text('接下来 · 第 41–43 回'));
      await tester.pumpAndSettle();

      expect(find.text('第40回 细说安良'), findsOneWidget);
    });

    testWidgets('最后一回与倒数第二回各有自己的说法', (tester) async {
      state.setEpisode(50);
      await pumpSheet(tester);
      expect(find.text('已到最后一回'), findsOneWidget);

      state.setEpisode(49);
      await tester.pump();
      expect(find.text('从第 49 回继续'), findsOneWidget);
    });
  });
}
