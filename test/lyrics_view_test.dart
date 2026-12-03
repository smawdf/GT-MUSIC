import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/active_lyric_controller.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/mini_lyric.dart';

/// 共享控制器接线：播放页与播放条同一份词 / 同一毫秒切行、不重复联网、
/// 切回歌词前可静默居中、换行不重排。
void main() {
  setUp(clearLyricFallbackCache);

  /// 只在歌词格子里找：播放条第二行也会显示同一句。
  Finder inPane(String text) => find.descendant(
    of: find.byType(LyricsPane),
    matching: find.text(text),
  );

  final traditional = LyricParser.parse(
    '[00:01.00]我們的愛\n[00:03.00]第二句',
  );

  Widget host({
    required ActiveLyricController controller,
    required Duration position,
    bool simplified = true,
    bool visible = true,
    LyricsPaneHandle? handle,
    Future<Lrc> Function(int id)? loader,
    double height = 308,
  }) {
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            SizedBox(
              width: 308,
              height: height,
              child: LyricsPane(
                rid: 'wy:1',
                controller: controller,
                simplified: simplified,
                visible: visible,
                handle: handle,
                position: position,
                tracking: 0.7,
                onTap: () {},
                loader: loader,
              ),
            ),
            SizedBox(
              width: 260,
              child: MiniLyricLine(
                rid: 'wy:1',
                title: '测试歌名',
                artist: '',
                position: position,
                fallback: '歌手',
                style: const TextStyle(fontSize: 11, color: Colors.white),
                controller: controller,
                simplified: simplified,
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('控制器驱动：播放页与播放条同一份词、同一切行', (tester) async {
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => traditional,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 9),
    );
    controller.setPosition(const Duration(seconds: 2));
    await tester.pump();

    await tester.pumpWidget(
      host(controller: controller, position: const Duration(seconds: 2)),
    );
    await tester.pumpAndSettle();

    // 繁转简由控制器统一做：播放页正文 + 播放条第二行都是简体。
    expect(find.text('我们的爱'), findsNWidgets(2));

    controller.setPosition(const Duration(seconds: 4));
    await tester.pump();

    // 同一毫秒切到第二句：播放条也同步（不是各算各的）。
    expect(find.text('第二句'), findsNWidgets(2));
    expect(find.text('我们的爱'), findsOneWidget, reason: '列表里还留着上一句');
  });

  testWidgets('有控制器时播放页不再自己取词', (tester) async {
    var loads = 0;
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => traditional,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 9),
    );
    controller.setPosition(const Duration(seconds: 2));
    await tester.pump();

    await tester.pumpWidget(
      host(
        controller: controller,
        position: const Duration(seconds: 2),
        loader: (id) async {
          loads++;
          return Lrc.empty;
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(loads, 0, reason: '共享控制器模式下取词归控制器');
    expect(find.text('我们的爱'), findsNWidgets(2));
  });

  testWidgets('控制器改偏移：播放页与播放条一起平移', (tester) async {
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => traditional,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 9),
    );
    controller.setPosition(const Duration(seconds: 4));
    await tester.pump();

    await tester.pumpWidget(
      host(controller: controller, position: const Duration(seconds: 4)),
    );
    await tester.pumpAndSettle();
    expect(find.text('第二句'), findsNWidgets(2));

    // 歌词整体延后 5 秒：4 秒时应该还停在前奏（-1），播放条退回歌手行。
    controller.setOffsetMs(5000);
    await tester.pump();
    expect(find.text('歌手'), findsOneWidget);
    expect(find.text('第二句'), findsOneWidget, reason: '只剩列表里那一行');
  });

  testWidgets('换行不重排：同一行在「当前/非当前」两种状态下的尺寸一致', (tester) async {
    final ten = LyricParser.parse(
      [
        for (var i = 0; i < 10; i++)
          '[00:${(i * 5).toString().padLeft(2, '0')}.00]第${i + 1}句',
      ].join('\n'),
    );
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => ten,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 60),
    );
    controller.setPosition(const Duration(seconds: 26));
    await tester.pump();

    await tester.pumpWidget(
      host(controller: controller, position: const Duration(seconds: 26)),
    );
    await tester.pumpAndSettle();

    final before = tester.getSize(inPane('第6句'));
    controller.setPosition(const Duration(seconds: 31));
    await tester.pump();
    final after = tester.getSize(inPane('第6句'));
    expect(after, before, reason: '字号 / 字重 / 行高统一，换行不该重排');
  });

  testWidgets('句柄：切回歌词前静默居中，不播滚动动画', (tester) async {
    final ten = LyricParser.parse(
      [
        for (var i = 0; i < 10; i++)
          '[00:${(i * 5).toString().padLeft(2, '0')}.00]第${i + 1}句',
      ].join('\n'),
    );
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => ten,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 60),
    );
    controller.setPosition(const Duration(seconds: 26));
    await tester.pump();

    final handle = LyricsPaneHandle();
    await tester.pumpWidget(
      host(
        controller: controller,
        position: const Duration(seconds: 26),
        handle: handle,
      ),
    );
    await tester.pumpAndSettle();

    // 用户手动翻到别处。
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pump();
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    final movedAway = scrollable.position.pixels;

    handle.snapToCurrent();
    await tester.pump(); // 只走一帧：说明是 jumpTo 而不是 animateTo

    expect(scrollable.position.pixels, isNot(movedAway));
    final center =
        tester.getCenter(inPane('第6句')).dy -
        tester.getTopLeft(find.byType(LyricsPane)).dy;
    final focus = AmLayout.lyricFocusY(height: 308, topFade: 20, controlsTop: null);
    expect(center, closeTo(focus, 10));
  });

  testWidgets('visible false → true：下一帧静默回到当前行', (tester) async {
    final ten = LyricParser.parse(
      [
        for (var i = 0; i < 10; i++)
          '[00:${(i * 5).toString().padLeft(2, '0')}.00]第${i + 1}句',
      ].join('\n'),
    );
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => ten,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 60),
    );
    controller.setPosition(const Duration(seconds: 26));
    await tester.pump();

    await tester.pumpWidget(
      host(controller: controller, position: const Duration(seconds: 26)),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pump();

    await tester.pumpWidget(
      host(
        controller: controller,
        position: const Duration(seconds: 26),
        visible: false,
      ),
    );
    await tester.pumpWidget(
      host(controller: controller, position: const Duration(seconds: 26)),
    );
    await tester.pump(); // post-frame 里的静默居中

    final center =
        tester.getCenter(inPane('第6句')).dy -
        tester.getTopLeft(find.byType(LyricsPane)).dy;
    final focus = AmLayout.lyricFocusY(height: 308, topFade: 20, controlsTop: null);
    expect(center, closeTo(focus, 10));
  });
}


