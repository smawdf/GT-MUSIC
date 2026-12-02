import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_chrome.dart';
import 'package:gt_listen/ui/am_lossless_badge.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

BookAudio _song(String id, String rid) => BookAudio(
  id: id,
  albumId: 1,
  title: '晴天',
  artist: '周杰伦',
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: rid, name: '晴天', duration: 215)],
);

void main() {
  group('纯函数', () {
    test('isLosslessQuality 只认四条无损档位', () {
      for (final q in <MusicQuality?>[
        MusicQuality.flac,
        MusicQuality.flac24bit,
        MusicQuality.hires,
        MusicQuality.master,
      ]) {
        expect(isLosslessQuality(q), isTrue, reason: '$q');
      }
      for (final q in <MusicQuality?>[
        MusicQuality.k128,
        MusicQuality.k320,
        MusicQuality.atmos,
        null,
      ]) {
        expect(isLosslessQuality(q), isFalse, reason: '$q');
      }
    });

    test('scrubberTimeScale：按压 0→1 放大 1.0→1.06，超界钳位', () {
      expect(scrubberTimeScale(0.0), 1.0);
      expect(scrubberTimeScale(0.5), closeTo(1.03, 1e-12));
      expect(scrubberTimeScale(1.0), closeTo(1.06, 1e-12));
      expect(scrubberTimeScale(-3), 1.0);
      expect(scrubberTimeScale(9), closeTo(1.06, 1e-12));
    });

    test('scrubberTimeScale：reduced 时恒为 1.0', () {
      for (final p in <double>[0, 0.25, 0.5, 1, 2]) {
        expect(scrubberTimeScale(p, reduced: true), 1.0, reason: '$p');
      }
    });
  });

  group('矢量徽标', () {
    testWidgets('AmLosslessIcon 用 CustomPaint 画双波形', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: AmLosslessIcon(color: Colors.white))),
        ),
      );
      final icon = find.byType(AmLosslessIcon);
      expect(icon, findsOneWidget);
      expect(
        tester.getSize(icon),
        const Size(14, 10),
        reason: '默认盒 14×10，与 11sp 胶囊文字同高',
      );
      expect(
        find.descendant(of: icon, matching: find.byType(CustomPaint)),
        findsOneWidget,
        reason: '徽标自身只画一条 CustomPaint',
      );
    });

    testWidgets('AmSourceChip 的 leading 画在文字前且不吞掉标签', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AmSourceChip(
                label: '无损',
                dark: true,
                tracking: 0,
                trailing: true,
                leading: const AmLosslessIcon(color: Colors.white),
              ),
            ),
          ),
        ),
      );
      final glyphFinder = find.descendant(
        of: find.byType(AmLosslessIcon),
        matching: find.byType(CustomPaint),
      );
      expect(glyphFinder, findsOneWidget);
      expect(find.text('无损'), findsOneWidget);
      final chip = tester.getRect(find.byType(AmSourceChip));
      final glyph = tester.getRect(glyphFinder);
      final label = tester.getRect(find.text('无损'));
      expect(glyph.right, lessThan(label.left), reason: '徽标在文字前');
      expect(chip.left, lessThan(glyph.left));
    });
  });

  group('NowPlaying 接入', () {
    late AppState state;
    late PlayerService player;

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      state = AppState();
      state.db['m1'] = _song('m1', 'wy:1');
      state.setBook('m1');
      player = PlayerService(state);
    });

    Future<void> pumpPage(WidgetTester tester, {MusicQuality? quality}) async {
      if (quality != null) {
        state.markMusicQuality(
          MusicQualityPrefs.initial.withQuality(MusicPlatform.netease, quality).encode(),
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: NowPlaying(
              state: state,
              player: player,
              palette: CoverPalette.fallback,
              dark: true,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 320));
    }

    const iconKey = ValueKey<String>('am-lossless-icon');

    testWidgets('网易云 flac：徽标 + 「无损」', (tester) async {
      await pumpPage(tester, quality: MusicQuality.flac);
      expect(find.byKey(iconKey), findsOneWidget);
      expect(find.text('无损'), findsOneWidget);
    });

    testWidgets('网易云 hires：徽标 + 「Hi-Res」', (tester) async {
      await pumpPage(tester, quality: MusicQuality.hires);
      expect(find.byKey(iconKey), findsOneWidget);
      expect(find.text('Hi-Res'), findsOneWidget);
    });

    testWidgets('网易云 320k：无徽标 + 「320k」', (tester) async {
      await pumpPage(tester, quality: MusicQuality.k320);
      expect(find.byKey(iconKey), findsNothing);
      expect(find.text('320k'), findsOneWidget);
    });

    testWidgets('进度条时间戳随按住放大，时间行布局高度不变', (tester) async {
      await pumpPage(tester, quality: MusicQuality.flac);

      const elapsedKey = ValueKey<String>('am-scrub-elapsed-scale');
      const remainingKey = ValueKey<String>('am-scrub-remaining-scale');
      double scaleOf(Key key) => tester
          .widget<Transform>(find.byKey(key))
          .transform
          .storage[0];

      expect(scaleOf(elapsedKey), 1.0);
      expect(scaleOf(remainingKey), 1.0);

      final timeRow = find.ancestor(
        of: find.byKey(elapsedKey),
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.height == AmLayout.timeRowHeight,
        ),
      );
      expect(timeRow, findsOneWidget, reason: '时间行仍是原来的 SizedBox 高度');

      final scrub = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_Scrubber',
      );
      final gesture = await tester.startGesture(tester.getCenter(scrub));
      // 与 now_playing_test 的按压用例同节奏：先给手势竞技场 150ms 判型，
      // 再让 spring 跑一帧到 300ms，才有可见的按压位移。
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 300));
      expect(scaleOf(elapsedKey), greaterThan(1.0));
      expect(scaleOf(remainingKey), greaterThan(1.0));
      expect(
        tester.getSize(
          find.byWidgetPredicate(
            (w) => w is SizedBox && w.height == AmLayout.timeRowHeight,
          ).first,
        ),
        isNotNull,
      );

      await gesture.up();
      // 松手 seek 会走换链失败路径，防抖落盘定时器在这里走完。
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  });
}
