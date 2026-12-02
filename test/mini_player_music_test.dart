import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/core/meilo_skin.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/marquee_text.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 迷你播放条在两种内容模式下的差异：
/// 1. 音乐模式那颗键叫「下一首」，听书模式叫「下一集」；
/// 2. 副标：音乐只写歌手，听书写「演播者 · 第 N 回」。
///
/// 都不是审美选择而是语义选择 —— 歌没有回目概念，多挂一个字段只会挤掉歌手名。
/// 药丸底部曾经有一条 1.5dp 细进度线，已按设计意见撤掉（进度交给播放页），
/// 这里用 findsNothing 把它锁死，免得又被加回来。
void main() {
  BookAudio song(String id, String title, String artist, String rid) =>
      BookAudio(
        id: id,
        albumId: 1,
        title: title,
        artist: artist,
        total: 1,
        cover: '',
        palette: null,
        episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
      );

  AppState seeded() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['m1'] = song('m1', '晴天', '周杰伦', 'kw:1');
    state.setBook('m1');
    state.position = const Duration(seconds: 50);
    state.duration = const Duration(seconds: 200);
    return state;
  }

  Future<void> pump(WidgetTester tester, AppMode mode, AppState state) async {
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: ModeScope(
          controller: ModeController(mode),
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
      ),
    );
    await tester.pump();
  }

  testWidgets('音乐模式：键叫「下一首」，且不再画进度线', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, AppMode.music, seeded());

    expect(find.bySemanticsLabel('下一首'), findsOneWidget);
    expect(find.bySemanticsLabel('下一集'), findsNothing);
    expect(find.byKey(const ValueKey<String>('mini-progress')), findsNothing);
    handle.dispose();
  });

  testWidgets('听书模式：键还是「下一集」', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, AppMode.book, seeded());

    expect(find.bySemanticsLabel('下一集'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('播放中也不画进度线：进度只由播放页交代', (tester) async {
    final state = seeded();
    state.duration = const Duration(seconds: 200);
    state.position = const Duration(seconds: 100);
    await pump(tester, AppMode.music, state);

    expect(find.byKey(const ValueKey<String>('mini-progress')), findsNothing);
  });

  testWidgets('紧凑态（184dp）：下一首收起，文字区把那一格吃回来', (tester) async {
    // 合并成一行时药丸只有 184dp（320 − 两侧各 68），「下一首」按进度收成 0 宽，
    // 文字区拿到剩下的全部 —— 这里钉住三件事：不报溢出、键真的收掉、文字区够宽。
    final state = seeded();
    // 「下一首」收掉之后文字区会变宽，这里要真的量到歌词那一段，所以用带网易云
    // 前缀的 rid（`kw:` 那本走兜底链，测试里没有可查的源）。
    state.db['m1'] = song('m1', '晴天', '周杰伦', 'wy:1');
    state.duration = const Duration(seconds: 200);
    state.position = const Duration(seconds: 50);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: ModeScope(
          controller: ModeController(AppMode.music),
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 184,
                  height: MeiloSkin.dockMiniHeight,
                  child: MiniPlayerCapsule(
                    state: state,
                    bookId: state.bookId,
                    compact: const AlwaysStoppedAnimation<double>(1),
                    height: MeiloSkin.dockMiniHeight,
                    coverSize: 32,
                    onOpen: () {},
                    onToggle: () {},
                    onNext: () {},
                    lyricChain: const [],
                    lyricLoader: (id) async =>
                        LyricParser.parse('[00:01.00]多希望每天能收到你的短信'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey<String>('mini-next')), findsNothing);
    // 取词是异步的：先确认第二行真的是词，再量文字区宽度（不然量到的是歌手行，
    // 那时 MarqueeText 放得下就是普通 Text，宽度等于字宽）。
    expect(find.text('多希望每天能收到你的短信'), findsOneWidget);
    final line = tester.getRect(find.byType(MarqueeText).last);
    // 184 − 8 − 36 − 10 − 8 − 40 − 0 − 8 = 74。
    expect(line.width, closeTo(74, 2));
  });
}
