import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 底部播放条是「上次听」唯一的常驻位（首屏那张收听座舱已撤）。
/// 冷启动时断点书还没进内存库，标题与封面必须从历史里补上，
/// 否则底部会立起一条只有按钮、没有字的空条。
void main() {
  testWidgets('冷启动：书还没进库时，播放条用历史里的标题立起来', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.history.add(
      HistoryEntry(
        id: 'b1',
        sourceId: 'kwts',
        remoteId: '1',
        title: '乱世枭雄',
        artist: '单田芳',
        cover: '',
        total: 300,
        ep: 7,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    state.bookId = 'b1';
    state.epIndex = 7;

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: state.bookId,
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('乱世枭雄'), findsOneWidget);
    expect(find.text('单田芳 · 第7回'), findsOneWidget);
  });

  /// 冷启动的真实情形：App 不带目录，断点书恢复不出来，[AppState.bookId]
  /// 是空串。此时 Shell 把历史第一条的 id 传进来，播放条照样成立 ——
  /// 标题、演播者、回次全取历史，播放键停留在「播放」。
  testWidgets('冷启动：bookId 还是空串时，用传入的历史 id 立起常驻条', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.history.add(
      HistoryEntry(
        id: 'b1',
        sourceId: 'kwts',
        remoteId: '1',
        title: '乱世枭雄',
        artist: '单田芳',
        cover: '',
        total: 300,
        ep: 7,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: state.history.first.id,
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('乱世枭雄'), findsOneWidget);
    expect(find.text('单田芳 · 第7回'), findsOneWidget);
    // 播放键不再是 Material 图标，而是自绘的 Apple Music 字形（play.fill）；
    // 定位靠 key，字形本身在 am_transport_test 里单独锁几何。
    expect(find.byKey(const ValueKey<String>('mini-play')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('mini-next')), findsOneWidget);
  });

  /// 播放条是「一整条」：玻璃只画一层、一个圆角轮廓，封面 + 两行字 +
  /// 两颗键全长在同一条胶囊里。锁三件事：条只有一条（宽度 = 父级给的可用
  /// 宽度，自己不加水平内边距）、高度是 44dp 的迷你尺寸、文字与两颗键都
  /// 落在条的矩形之内。
  testWidgets('播放条是一整条玻璃：文字与两颗键都在同一条胶囊里', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.history.add(
      HistoryEntry(
        id: 'b1',
        sourceId: 'kwts',
        remoteId: '1',
        title: '乱世枭雄',
        artist: '单田芳',
        cover: '',
        total: 300,
        ep: 7,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    state.bookId = 'b1';
    state.epIndex = 7;

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: state.bookId,
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final strip = tester.getRect(
      find.byKey(const ValueKey<String>('mini-strip')),
    );
    final screen = tester.getSize(find.byType(Scaffold));
    // 胶囊自己不吃水平内边距：留白由父级统一给（普通态 0 + 页面 Padding、
    // 紧凑态 dockCompactMiniBounds），这样它和底栏整簇永远同宽。以前它自己
    // 再吃一道 dockSide，实机上就比整簇窄了一圈（右端差 25dp）。
    expect(strip.left, closeTo(0, 0.01));
    expect(strip.width, closeTo(screen.width, 0.01));
    expect(strip.height, closeTo(MeiloSkin.miniHeight, 0.01));

    final title = tester.getRect(find.text('乱世枭雄'));
    final sub = tester.getRect(find.text('单田芳 · 第7回'));
    final play = tester.getRect(
      find.byKey(const ValueKey<String>('mini-play')),
    );
    final next = tester.getRect(
      find.byKey(const ValueKey<String>('mini-next')),
    );
    for (final r in <Rect>[title, sub, play, next]) {
      expect(strip.contains(r.topLeft), isTrue);
      expect(strip.contains(r.bottomRight), isTrue);
    }
    // 从左到右读作「放的是什么 → 怎么控制」，中间没有第二块玻璃。
    // 命中区是 40dp 的方块，图标只有 16/18/26dp —— 两键可以紧贴（left == 上一个的
    // right），所以这里只锁「不重叠、不倒退」，不要求留缝。
    expect(play.left, greaterThanOrEqualTo(title.right));
    expect(next.left, greaterThanOrEqualTo(play.right));
  });

  /// 紧凑态把宽度还给文字：MeiloX 的 `showNextButton = 1 − compactProgress > 0.001`，
  /// 我们连原来的尺寸常量都一致（44 / 28 / 40），差的就是这一颗键 ——
  /// 用户 2026-10-29 报「缩小状的播放只有暂停按钮」，说的正是这个形态。
  testWidgets('紧凑态收掉下一首、留下暂停键', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.history.add(
      HistoryEntry(
        id: 'b1',
        sourceId: 'kwts',
        remoteId: '1',
        title: '乱世枭雄',
        artist: '单田芳',
        cover: '',
        total: 300,
        ep: 7,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    state.bookId = 'b1';
    state.epIndex = 7;

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: state.bookId,
              compact: const AlwaysStoppedAnimation<double>(1),
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey<String>('mini-next')), findsNothing);
    expect(find.byKey(const ValueKey<String>('mini-play')), findsOneWidget);
    expect(find.text('乱世枭雄'), findsOneWidget);
  });

  test('下一首的退场是三条一起走，不是突然消失', () {
    expect(miniNextVisibility(0), 1);
    expect(miniNextWidth(0), MeiloSkin.miniHit);
    expect(miniNextScale(0), closeTo(1, 0.0001));
    // 中途：宽度收到一半、alpha 一半、缩放走到 0.91。
    expect(miniNextWidth(0.5), closeTo(MeiloSkin.miniHit * 0.5, 0.0001));
    expect(miniNextScale(0.5), closeTo(0.91, 0.0001));
    // 到点归零，越界也夹住（形变 tween 可能给出 1.0001）。
    expect(miniNextVisibility(1), 0);
    expect(miniNextWidth(1.5), 0);
    expect(miniNextScale(1.5), closeTo(0.82, 0.0001));
  });

  testWidgets('放进底栏时比导航栏矮一档：height = dockMiniHeight', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.history.add(
      HistoryEntry(
        id: 'b1',
        sourceId: 'kwts',
        remoteId: '1',
        title: '乱世枭雄',
        artist: '单田芳',
        cover: '',
        total: 300,
        ep: 7,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    state.bookId = 'b1';
    state.epIndex = 7;

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(
            body: MiniPlayerCapsule(
              state: state,
              bookId: state.bookId,
              height: MeiloSkin.dockMiniHeight,
              coverSize: 32,
              onOpen: () {},
              onToggle: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final strip = tester.getRect(
      find.byKey(const ValueKey<String>('mini-strip')),
    );
    // 2026-11-18 曾与导航栏同为 60；2026-11-19 YG 反馈「播放条太高」压到 56；
    // 2026-11-23 再压到 50：同一行里读作次级控件，而不是第二根底栏。
    expect(strip.height, closeTo(MeiloSkin.dockMiniHeight, 0.01));
    expect(strip.height, closeTo(50, 0.01));
    expect(MeiloSkin.dockMiniHeight, lessThan(MeiloSkin.dockHeight));

    // 封面不许压到胶囊左端的半圆上（2026-11-23 YG：「封面不要超出了」）。
    // 判定用封面左上角到左端圆心的距离：> 半径就是画到玻璃外面去了。
    final cover = tester.getRect(find.byType(CoverArt));
    expect(cover.size.width, closeTo(32, 0.01));
    expect(cover.center.dy, closeTo(strip.center.dy, 0.01)); // 垂直居中
    final r = strip.height / 2;
    final dx = (strip.left + r) - cover.left;
    final dy = strip.center.dy - cover.top;
    expect(math.sqrt(dx * dx + dy * dy), lessThanOrEqualTo(r - 3));
  });

  testWidgets('高度认父级紧约束，松约束回到名义值 50', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    state.history.add(
      HistoryEntry(
        id: 'b1',
        sourceId: 'kwts',
        remoteId: '1',
        title: '乱世枭雄',
        artist: '单田芳',
        cover: '',
        total: 300,
        ep: 7,
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    state.bookId = 'b1';
    state.epIndex = 7;

    Widget capsule() => MiniPlayerCapsule(
      state: state,
      bookId: state.bookId,
      height: MeiloSkin.dockMiniHeight,
      coverSize: 32,
      onOpen: () {},
      onToggle: () {},
      onNext: () {},
    );

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          // 紧约束优先：外壳给多高就长多高（这里故意用 60 当探针）。
          home: Scaffold(
            body: Center(
              child: SizedBox(width: 300, height: 60, child: capsule()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    var strip = tester.getRect(find.byKey(const ValueKey<String>('mini-strip')));
    expect(strip.height, closeTo(MeiloSkin.dockHeight, 0.01));

    // 松约束（裸放进 Scaffold.body，拿到的是整屏高度）：回到名义值 50，
    // 不许被拉成一条通栏玻璃。
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: MaterialApp(
          home: Scaffold(body: capsule()),
        ),
      ),
    );
    await tester.pump();
    strip = tester.getRect(find.byKey(const ValueKey<String>('mini-strip')));
    expect(strip.height, closeTo(MeiloSkin.dockMiniHeight, 0.01));
  });
}
