import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:gt_listen/ui/player_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

Rect _paintedRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return Rect.fromPoints(
    box.localToGlobal(Offset.zero),
    box.localToGlobal(box.size.bottomRight(Offset.zero)),
  );
}

void main() {
  for (final compact in [false, true]) {
    testWidgets('cover follows the shell back to the '
        '${compact ? 'compact' : 'expanded'} dock', (tester) async {
      const screen = Size(390, 844);
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});

      final state = AppState();
      state.db['song'] = BookAudio(
        id: 'song',
        albumId: 1,
        title: 'Song',
        artist: 'Artist',
        total: 1,
        cover: '',
        palette: null,
        episodes: const [
          Episode(index: 1, rid: 'kw:1', name: 'Song', duration: 215),
        ],
      );
      state.setBook('song');
      final player = PlayerService(state);
      final controller = AnimationController(vsync: tester, value: 1);
      addTearDown(controller.dispose);
      addTearDown(state.dispose);

      // 胶囊矩形只是这台架子的输入（真机上由 `_capsuleKey` 实测），尺寸跟
      // 当前底栏对号：高 50（`dockMiniHeight`）、封面 32 上下各留 9dp，
      // 左内距 11.4（`miniCoverInset`，弧内留 4dp 呼吸）。
      final capsule = compact
          ? const Rect.fromLTWH(92, 744, 206, 50)
          : const Rect.fromLTWH(24, 680, 342, 50);
      final miniCover = Rect.fromLTWH(
        capsule.left + 11.4,
        capsule.top + 9,
        32,
        32,
      );
      final target = Offset.zero & screen;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: screen,
              padding: EdgeInsets.only(top: 24, bottom: 24),
            ),
            child: PlayerSheetTransition(
              progress: controller,
              source: capsule,
              target: target,
              backdrop: const Color(0xFF606060),
              background: const ColoredBox(color: Color(0xFF606060)),
              childOwnsContentFade: true,
              reduced: false,
              child: NowPlaying(
                state: state,
                player: player,
                palette: CoverPalette.fallback,
                dark: true,
                onClose: () {},
                sheetProgress: controller,
                sheetContainerSource: capsule,
                sheetArtworkSource: miniCover,
                showBackground: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final cover = find
          .descendant(
            of: find.byType(NowPlaying),
            matching: find.byType(CoverArt),
          )
          .first;
      final original = tester.element(cover);
      final fullCover = _paintedRect(tester, cover);

      // Sample both directions and interrupt the exit before it lands.
      for (final p in [0.8, 0.5, 0.2, 0.05, 0.4, 1.0, 0.5, 0.0]) {
        controller.value = p;
        await tester.pump();
        final painted = _paintedRect(tester, cover);
        final shell = playerContainerRect(capsule, target, p);
        expect(
          painted.top,
          closeTo(miniCover.top + (fullCover.top - miniCover.top) * p, 0.01),
          reason: 'p=$p: the shell and cover must share a vertical path',
        );
        expect(painted.top, greaterThanOrEqualTo(shell.top - 0.01));
        expect(painted.bottom, lessThanOrEqualTo(shell.bottom + 0.01));
        expect(painted.left, greaterThanOrEqualTo(shell.left - 0.01));
        expect(painted.right, lessThanOrEqualTo(shell.right + 0.01));
        expect(tester.element(cover), same(original));
        expect(tester.takeException(), isNull);
      }
      final landed = _paintedRect(tester, cover);
      expect(landed.left, closeTo(miniCover.left, 0.01));
      expect(landed.top, closeTo(miniCover.top, 0.01));
      expect(landed.width, closeTo(miniCover.width, 0.01));
      expect(landed.height, closeTo(miniCover.height, 0.01));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('NowPlaying 主态支持整页下拉回调，且暂停打开首帧直接处于 0.88 缩放', (tester) async {
    const screen = Size(390, 844);
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});

    final state = AppState();
    state.db['song'] = BookAudio(
      id: 'song',
      albumId: 1,
      title: 'Song',
      artist: 'Artist',
      total: 1,
      cover: '',
      palette: null,
      episodes: const [
        Episode(index: 1, rid: 'kw:1', name: 'Song', duration: 215),
      ],
    );
    state.setBook('song');
    state.markPlaying(false);
    final player = PlayerService(state);
    addTearDown(state.dispose);

    var dragStarted = 0;
    var dragDelta = 0.0;
    var dragEnded = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: screen,
            padding: EdgeInsets.only(top: 24, bottom: 24),
          ),
          child: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: true,
            onClose: () {},
            showBackground: false,
            onSheetDragStart: (_) => dragStarted++,
            onSheetDragUpdate: (d) => dragDelta += d.primaryDelta ?? 0,
            onSheetDragEnd: (_) => dragEnded++,
          ),
        ),
      ),
    );
    await tester.pump();

    final cover = find
        .descendant(of: find.byType(NowPlaying), matching: find.byType(CoverArt))
        .first;
    final firstFrameWidth = _paintedRect(tester, cover).width;
    await tester.pump(const Duration(milliseconds: 500));
    final settledWidth = _paintedRect(tester, cover).width;
    expect(
      firstFrameWidth,
      closeTo(settledWidth, 0.5),
      reason: '暂停态打开播放页首帧封面就应在 0.88 缩放，不应展开中途再缩一次',
    );

    final g = await tester.startGesture(const Offset(195, 300));
    await g.moveBy(const Offset(0, 140));
    await tester.pump();
    await g.up();
    await tester.pump();

    expect(dragStarted, 1);
    expect(dragDelta, greaterThan(100));
    expect(dragEnded, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
