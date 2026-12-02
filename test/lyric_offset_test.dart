import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 歌词时间轴校正：文案、整首平移、越界夹取。
///
/// 平移是最容易「看起来对、实际错半句」的一处：行时刻动了、逐字时刻没动，
/// 或者负时间跑进来让 indexAt 永远返回 -1。这里把三种都钉住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('校正文案', () {
    test('0 / 正 / 负三种写法', () {
      expect(lyricOffsetLabel(0), '0');
      expect(lyricOffsetLabel(500), '+0.5s');
      expect(lyricOffsetLabel(-1200), '-1.2s');
      expect(lyricOffsetLabel(2000), '+2s');
      expect(lyricOffsetLabel(-3000), '-3s');
    });
  });

  group('整首平移', () {
    final lrc = LyricParser.parse('[00:01.00]第一句\n[00:03.50]第二句');

    test('推后：每一行都往后挪同样的量', () {
      final shifted = lrc.shift(const Duration(milliseconds: 500));
      expect(shifted.lines.length, 2);
      expect(shifted.lines.first.at, const Duration(milliseconds: 1500));
      expect(shifted.lines.last.at, const Duration(milliseconds: 4000));
      expect(shifted.lines.first.text, '第一句');
    });

    test('提前：负数把时刻夹到 0，不出现负时间', () {
      final shifted = lrc.shift(const Duration(milliseconds: -1500));
      expect(shifted.lines.first.at, Duration.zero);
      expect(shifted.lines.last.at, const Duration(milliseconds: 2000));
      expect(shifted.indexAt(Duration.zero), 0);
    });

    test('位移为 0 直接返回自己（不做无谓重建）', () {
      expect(identical(lrc.shift(Duration.zero), lrc), isTrue);
      expect(
        identical(Lrc.empty.shift(const Duration(seconds: 1)), Lrc.empty),
        isTrue,
      );
    });
  });

  group('偏好落盘', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('markLyricOffset 夹在 ±3s', () {
      final state = AppState();
      state.markLyricOffset(200);
      expect(state.lyricOffsetMs, 200);
      state.markLyricOffset(-9999);
      expect(state.lyricOffsetMs, -3000);
      state.markLyricOffset(9999);
      expect(state.lyricOffsetMs, 3000);
    });
  });
}
