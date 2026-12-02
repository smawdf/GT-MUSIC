import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_netease.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/song_queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_transport.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 运输键（播放/暂停、上一首/下一首）是从 MeiloX 的 Apple Music 那套抄来的
/// 自绘原语：字形比例、按下洗色、三连击动画全部按源码里的采样值还原。
/// 这些数一旦漂了，实机上第一眼就能看出「不像 AM」，所以逐项锁进测试。
void main() {
  group('字形几何', () {
    test('play.fill 的包围盒就是源码里的 0.635×0.720，右移 0.045', () {
      final box = amPlayGlyph(100).getBounds();
      expect(box.width, closeTo(100 * AmGlyph.playInkWidth, 0.01));
      expect(box.height, closeTo(100 * AmGlyph.playInkHeight, 0.01));
      // 字形在 box 里水平居中，再按 playShiftX 右移（光学校正）。
      expect(box.center.dx, closeTo(50 + 100 * AmGlyph.playShiftX, 0.01));
    });

    test('三角切片留在给定的三个顶点之间', () {
      final path = amRoundedTriangle(
        const Offset(0, 0),
        const Offset(50, 100),
        const Offset(100, 0),
        12,
      );
      final b = path.getBounds();
      expect(b.left, closeTo(0, 0.01));
      expect(b.top, closeTo(0, 0.01));
      expect(b.right, closeTo(100, 0.01));
      expect(b.bottom, closeTo(100, 0.01));
    });
  });

  group('播放/暂停字形', () {
    testWidgets('切换 playing 只换字形，不换控件也不报错', (tester) async {
      var playing = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                AppleMusicPlayPauseIcon(playing: playing, color: Colors.black),
                TextButton(
                  onPressed: () => setState(() => playing = !playing),
                  child: const Text('flip'),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(AppleMusicPlayPauseIcon), findsOneWidget);

      await tester.tap(find.text('flip'));
      await tester.pump(const Duration(milliseconds: 160));
      // 形变中：两个字形同时挂着（旧的在淡出、新的在淡入）。
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(find.byType(AppleMusicPlayPauseIcon), findsOneWidget);
    });
  });

  group('命中区与洗色', () {
    testWidgets('点一下只触发一次，命中区是 targetSize 的方块', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppleMusicTransportButton(
              targetSize: 64,
              semanticLabel: '播放',
              onPressed: () => taps++,
              child: const AppleMusicPlayPauseIcon(
                playing: false,
                color: Colors.black,
              ),
            ),
          ),
        ),
      );
      final size = tester.getSize(find.byType(AppleMusicTransportButton));
      expect(size.width, 64);
      expect(size.height, 64);
      await tester.tap(find.byType(AppleMusicTransportButton));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('enabled: false 时点下去什么都不发生，字形半透明', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppleMusicTransportButton(
              enabled: false,
              onPressed: () => taps++,
              child: const AppleMusicPlayPauseIcon(
                playing: false,
                color: Colors.black,
              ),
            ),
          ),
        ),
      );
      await tester.tap(
        find.byType(AppleMusicTransportButton),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(taps, 0);
      // MaterialApp 自己也挂了 Opacity，所以只看包着字形的那一层。
      final ops = tester.widgetList<Opacity>(
        find.ancestor(
          of: find.byType(AppleMusicPlayPauseIcon),
          matching: find.byType(Opacity),
        ),
      );
      expect(ops.map((o) => o.opacity), contains(AmGlyph.disabledAlpha));
    });
  });

  group('上一首/下一首', () {
    testWidgets('按一下先换歌再放动画，520ms 后回到静止帧', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppleMusicSkipButton(
              forward: true,
              color: Colors.black,
              onPressed: () => taps++,
              semanticLabel: '下一首',
            ),
          ),
        ),
      );
      await tester.tap(find.byType(AppleMusicSkipButton));
      await tester.pump(const Duration(milliseconds: 120));
      expect(taps, 1);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('镜像版（上一首）也画得出来', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppleMusicSkipButton(
              forward: false,
              color: Colors.white,
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CustomPaint), findsWidgets);
    });
  });

  group('点一首歌要把整份列表排进队列', () {
    MusicSong song(int id) => MusicSong(
      id: id,
      name: '歌 $id',
      artist: '歌手',
      album: '专辑',
      seconds: 200,
    );

    test('否则单集专辑的「下一首」会直接 return，用户看到的就是按键没反应', () {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      final songs = <MusicSong>[song(1), song(2), song(3)];

      enqueueSongs(state, songs, songs[1]);

      final pickedId = neteaseBook(songs[1].toRemote()).id;
      expect(state.queue.length, 3);
      expect(state.queue.index, 1);
      expect(state.queue.hasMultiple, isTrue);
      expect(state.queue.current, QueueItem(pickedId, 1));
      expect(state.queue.peekNext()?.epIndex, 1);
      // 整列表都进了内存库，待播清单才画得出封面与曲名。
      for (final s in songs) {
        expect(state.book(neteaseBook(s.toRemote()).id), isNotNull);
      }
      // 同一份列表顺手记成「音乐首页那份」：冷启动恢复出来的单曲队列，
      // 「下一首」就靠它补目标（见 player.dart 的 _promoteMusicSeed）。
      expect(state.musicSeed.length, 3);
      expect(state.musicSeed.map((b) => b.id).toList(), [
        for (final s in songs) neteaseBook(s.toRemote()).id,
      ]);
    });

    test('空列表不动队列', () {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      enqueueSongs(state, const <MusicSong>[], song(9));
      expect(state.queue.isEmpty, isTrue);
    });
  });
}
