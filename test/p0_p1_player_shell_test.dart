library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/failover.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/failover_sheet.dart';
import 'package:gt_listen/ui/sheet.dart';
import 'package:gt_listen/ui/sleep_sheet.dart';
import 'package:gt_listen/ui/surface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(
  Widget child, {
  Size size = const Size(390, 844),
  EdgeInsets viewInsets = EdgeInsets.zero,
}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: const EdgeInsets.only(top: 44, bottom: 34),
          viewPadding: const EdgeInsets.only(bottom: 34),
          viewInsets: viewInsets,
        ),
        child: child,
      ),
    ),
  );
}

BookAudio _book({String id = 'a', String rid = 'a:1'}) => BookAudio(
  id: id,
  albumId: 1,
  title: '测试书',
  artist: '',
  total: 1,
  cover: '',
  palette: null,
  episodes: <Episode>[
    Episode(index: 1, rid: rid, name: '第1回 首发', duration: 1200),
  ],
);

const FailoverCandidate _picked = FailoverCandidate(
  platform: 'echo',
  label: '回声',
  rid: 'x:1',
  title: '第1回 新源',
  duration: Duration(seconds: 1200),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('SleepSheet 键盘弹起后点「自定义」不溢出且输入框获焦', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const Scaffold(body: SleepSheet(minutes: 0)),
        viewInsets: const EdgeInsets.only(bottom: 300),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('自定义'));
    await tester.pump();
    await tester.pump(); // 等 addPostFrameCallback 里的 requestFocus 落地。

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
    // 300dp 键盘 + 展开输入区后仍由 SingleChildScrollView 兜底，不出现溢出条。
    expect(tester.takeException(), isNull);
  });

  testWidgets('SurfaceChip 360dp 超长文本省略，不撑破 RenderFlex', (tester) async {
    const label = 'SuperLongUnbreakableTokenSuperLongUnbreakableToken'
        'SuperLongUnbreakableTokenSuperLongUnbreakableToken';
    await tester.pumpWidget(
      _wrap(
        const Scaffold(body: Center(child: SurfaceChip(label: label))),
        size: const Size(360, 720),
      ),
    );
    await tester.pump();

    final text = tester.widget<Text>(find.text(label));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
  });

  testWidgets('P0-5 抽屉打开期间站内换源，选源不覆写新 rid', (tester) async {
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.resetViewInsets);
    final state = AppState();
    final book = _book();
    state.adoptRemote(book);
    state.bookId = 'a';
    state.epIndex = 1;
    final player = PlayerService(state);

    final search = Completer<List<FailoverCandidate>>();
    late Future<void> sheetFuture;
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const ValueKey<String>('open-failover'),
              onPressed: () => sheetFuture = showFailoverSheet(
                context: ctx,
                state: state,
                player: player,
                book: book,
                epIndex: 1,
                dark: true,
                search: (String b, String e, int i, Duration? d) =>
                    search.future,
              ),
              child: const Text('打开换源'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-failover')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    // 抽屉还开着，用户已在站内换源：当前 rid 与快照不再一致。
    state.swapEpisodeRid('a', 1, 'a:new', title: '第1回 首发');
    search.complete(const <FailoverCandidate>[_picked]);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('第1回 新源'), findsOneWidget);

    await tester.tap(find.text('第1回 新源'));
    await tester.pump();
    await sheetFuture.timeout(const Duration(seconds: 2));

    expect(state.book('a')!.episodes[0].rid, 'a:new');
  });

  testWidgets('P0-5 抽屉打开期间切书，候选不写回旧书', (tester) async {
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.resetViewInsets);
    final state = AppState();
    final book = _book();
    state.adoptRemote(book);
    state.bookId = 'a';
    state.epIndex = 1;
    final player = PlayerService(state);

    final search = Completer<List<FailoverCandidate>>();
    late Future<void> sheetFuture;
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const ValueKey<String>('open-failover-2'),
              onPressed: () => sheetFuture = showFailoverSheet(
                context: ctx,
                state: state,
                player: player,
                book: book,
                epIndex: 1,
                dark: true,
                search: (String b, String e, int i, Duration? d) =>
                    search.future,
              ),
              child: const Text('打开换源'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-failover-2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    state.bookId = 'b'; // 已切到别的书。
    search.complete(const <FailoverCandidate>[_picked]);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('第1回 新源'));
    await tester.pump();
    await sheetFuture.timeout(const Duration(seconds: 2));

    expect(state.book('a')!.episodes[0].rid, 'a:1');
  });

  testWidgets('SheetPlate 贴底且内层 SafeArea 避让 34dp 手势条', (tester) async {
    final double height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SheetPlate(
            dark: false,
            child: SizedBox(
              height: 300,
              child: SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: const Text('anchor'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final safeArea = tester.widget<SafeArea>(
      find.byWidgetPredicate((Widget w) => w is SafeArea && !w.top),
    );
    expect(safeArea.bottom, isTrue);
    expect(safeArea.minimum, EdgeInsets.zero);
    final media = MediaQuery.of(tester.element(find.byType(SheetPlate)));
    final safeBottom = (media.viewPadding.bottom - media.viewInsets.bottom)
        .clamp(media.padding.bottom, double.infinity)
        .toDouble();
    final plate = tester.renderObject<RenderBox>(find.byType(SheetPlate));
    final plateTop = plate.localToGlobal(Offset.zero).dy;
    expect(plateTop + plate.size.height, closeTo(height, 1)); // 底衬不悬空
    expect(
      tester.getBottomLeft(find.text('anchor')).dy,
      closeTo(height - safeBottom, 1),
    );
  });
}
