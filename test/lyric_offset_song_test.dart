import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/lyric_rows.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 按曲的歌词校正：只对那一首生效、合计 = 全局 + 本曲、按 rid 落盘。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('按曲的歌词校正', () {
    test('只对那一首生效；合计 = 全局 + 本曲', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final s = AppState();
      await s.loadSettings();
      s.markLyricOffset(200);
      s.markLyricOffsetForRid('wy:1', -300);

      expect(s.lyricOffsetForRid('wy:1'), -300);
      expect(s.lyricOffsetForRid('wy:2'), 0, reason: '别的歌不受影响');
      expect(s.effectiveLyricOffsetMs('wy:1'), -100);
      expect(s.effectiveLyricOffsetMs('wy:2'), 200);
    });

    test('落盘后冷启动读得回来；归零就把这条删掉', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final a = AppState();
      await a.loadSettings();
      a.markLyricOffsetForRid('wy:1', 400);
      a.markLyricOffsetForRid('wy:2', -150);
      await Future<void>.delayed(Duration.zero);

      final b = AppState();
      await b.loadSettings();
      expect(b.lyricOffsetForRid('wy:1'), 400);
      expect(b.lyricOffsetForRid('wy:2'), -150);

      b.markLyricOffsetForRid('wy:1', 0);
      await Future<void>.delayed(Duration.zero);
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString('pref.lyricOffsetByRid') ?? '';
      expect(raw.contains('wy:2'), isTrue);
      expect(raw.contains('wy:1'), isFalse, reason: '归零不留空条目');
    });

    test('夹在 ±3s：乱给也不会跑出范围', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final s = AppState();
      await s.loadSettings();
      s.markLyricOffsetForRid('wy:1', 99999);
      expect(s.lyricOffsetForRid('wy:1'), kLyricOffsetMax);
      s.markLyricOffsetForRid('wy:1', -99999);
      expect(s.lyricOffsetForRid('wy:1'), kLyricOffsetMin);
    });
  });

  group('「本曲校正」那一行', () {
    testWidgets('±0.1s 与归零', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final s = AppState();
      await s.loadSettings();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricPerSongOffsetRow(state: s, rid: 'wy:1'),
          ),
        ),
      );

      expect(find.text('本曲校正'), findsOneWidget);
      await tester.tap(find.text('+0.1s').last);
      await tester.pump();
      expect(s.lyricOffsetForRid('wy:1'), kLyricOffsetStep);
      await tester.tap(find.text('+0.1s').last);
      await tester.pump();
      expect(s.lyricOffsetForRid('wy:1'), kLyricOffsetStep * 2);
      await tester.tap(find.text('-0.1s').last);
      await tester.pump();
      expect(s.lyricOffsetForRid('wy:1'), kLyricOffsetStep);
      await tester.tap(find.text('归零').last);
      await tester.pump();
      expect(s.lyricOffsetForRid('wy:1'), 0);
    });

    testWidgets('还没有曲目（rid 空）时整行不出现', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final s = AppState();
      await s.loadSettings();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricPerSongOffsetRow(state: s, rid: ''),
          ),
        ),
      );
      expect(find.text('本曲校正'), findsNothing);
    });
  });
}
