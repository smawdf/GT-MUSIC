import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/ui/lyrics_view.dart';

void main() {
  setUp(clearLyricFallbackCache);
  final lrc = LyricParser.parse(
    List.generate(20, (i) {
      final seconds = 5 + i * 5;
      return '[${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}.00]Line $i';
    }).join('\n'),
  );

  Widget host(Duration position, {double controlsTop = 270, int offset = 0}) =>
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 308,
              height: 308,
              child: LyricsPane(
                rid: 'wy:42',
                position: position,
                tracking: 0.7,
                controlsTop: controlsTop,
                lyricOffsetMs: offset,
                onTap: () {},
                loader: (_) async => lrc,
              ),
            ),
          ),
        ),
      );

  double pixels(WidgetTester tester) => tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position
      .pixels;

  testWidgets(
    'manual scroll survives seeking before first lyric and resumes at the head',
    (tester) async {
      await tester.pumpWidget(host(const Duration(seconds: 45)));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.drag(find.byType(ListView), const Offset(0, -110));
      await tester.pump(const Duration(milliseconds: 300));
      final dragged = pixels(tester);

      await tester.pumpWidget(host(Duration.zero));
      await tester.pump(const Duration(milliseconds: 60));
      expect(pixels(tester), closeTo(dragged, 0.5));

      // Metric and lyric-offset updates share the same manual-follow guard.
      await tester.pumpWidget(
        host(Duration.zero, controlsTop: 240, offset: 500),
      );
      await tester.pump();
      expect(pixels(tester), closeTo(dragged, 0.5));
      await tester.pump(AmLayout.lyricFollowResume);
      await tester.pump(const Duration(milliseconds: 800));
      expect(pixels(tester), lessThan(dragged - 20));
      final first = find.text('Line 0');
      expect(first, findsOneWidget);
      final paneTop = tester.getTopLeft(find.byType(LyricsPane)).dy;
      expect(
        tester.getCenter(first).dy - paneTop,
        closeTo(
          AmLayout.lyricFocusY(height: 308, topFade: 20, controlsTop: 240),
          12,
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'resizing during manual browse preserves its offset until follow resumes',
    (tester) async {
      await tester.pumpWidget(host(Duration.zero));
      await tester.pump();
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, -180));
      await tester.pump(const Duration(milliseconds: 300));
      final dragged = pixels(tester);
      await tester.pumpWidget(host(Duration.zero, controlsTop: 210));
      await tester.pump();
      expect(pixels(tester), closeTo(dragged, 0.5));
      await tester.pump(AmLayout.lyricFollowResume);
      await tester.pump(const Duration(milliseconds: 800));
      expect(pixels(tester), lessThan(dragged - 20));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
