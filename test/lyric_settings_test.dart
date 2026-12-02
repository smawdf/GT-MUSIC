import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/lyric_rows.dart';
import 'package:gt_listen/ui/lyric_settings_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('字号与字体', () {
    test('整数 sp 与存盘系数可以往返', () {
      expect(lyricFontSizeOf(1.0), 28);
      expect(lyricFontSizeOf(lyricScaleForFontSize(18)), 18);
      expect(lyricFontSizeOf(lyricScaleForFontSize(40)), 40);
      expect(lyricScaleForFontSize(18), closeTo(18 / 28, 1e-9));
      expect(kLyricScaleMin, lessThan(kLyricScaleMax));
    });

    test('系统字体档可识别，family 指向 sans-serif', () {
      expect(LyricFont.parse('device'), LyricFont.device);
      expect(LyricFont.device.label, '使用系统字体');
      expect(LyricFont.device.family, 'sans-serif');
      // 默认档仍是 App 自带的 SF Pro（family 为 null），别把两者混成一项。
      expect(LyricFont.system.family, isNull);
    });
  });

  group('逐字高亮速度', () {
    test('只缩放当前行内部的时间轴，行首是锚点', () {
      const at = Duration(seconds: 10);
      const pos = Duration(seconds: 12);
      expect(lyricGlowPosition(pos, at, 1.0), pos);
      expect(lyricGlowPosition(pos, at, 2.0), const Duration(seconds: 14));
      expect(lyricGlowPosition(pos, at, 0.5), const Duration(seconds: 11));
      // 还没到这一行时不动，避免把上一行的进度算进下一行。
      expect(
        lyricGlowPosition(const Duration(seconds: 9), at, 2.0),
        const Duration(seconds: 9),
      );
    });

    test('选过之后写盘，下次启动读回', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markLyricGlowSpeed(1.25);
      await Future<void>.delayed(Duration.zero);

      final again = AppState();
      await again.loadSettings();
      expect(again.lyricGlowSpeed, 1.25);
    });

    test('越界夹到 0.5–2.0', () {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markLyricGlowSpeed(9);
      expect(state.lyricGlowSpeed, 2.0);
      state.markLyricGlowSpeed(0.1);
      expect(state.lyricGlowSpeed, 0.5);
    });

    test('盘上存着非法值时回落标准档', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pref.lyricGlowSpeed': 9.0,
      });
      final state = AppState();
      await state.loadSettings();
      expect(state.lyricGlowSpeed, 1.0);
    });
  });

  group('歌词显示表', () {
    testWidgets('五行都在，三个滑杆分别改字号、高亮速度与时间轴校正', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showLyricSettingsSheet(
                  context: ctx,
                  state: state,
                  dark: false,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('歌词显示'), findsOneWidget);
      for (final label in <String>['歌词字号', '歌词对齐', '歌词字体', '逐字高亮速度', '时间轴校正']) {
        expect(find.text(label), findsOneWidget, reason: '缺了「$label」');
      }

      final sizeSlider = find.byType(IosSlider).first;
      final sizeRect = tester.getRect(sizeSlider);
      await tester.tapAt(Offset(sizeRect.left + 2, sizeRect.center.dy));
      await tester.pump();
      expect(lyricFontSizeOf(state.lyricScale), kLyricFontSizeMin.round());
      expect(find.text('${kLyricFontSizeMin.round()} sp'), findsWidgets);

      // 三根滑杆：字号 / 高亮速度 / 时间轴校正。中间那根才是速度。
      expect(find.byType(IosSlider), findsNWidgets(3));
      final speedSlider = find.byType(IosSlider).at(1);
      final speedRect = tester.getRect(speedSlider);
      await tester.tapAt(Offset(speedRect.right - 2, speedRect.center.dy));
      await tester.pump();
      expect(state.lyricGlowSpeed, 2.0);
    });

    testWidgets('时间轴校正行：滑杆两端就是 ±3s', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LyricOffsetRow(state: state)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('时间轴校正'), findsOneWidget);
      expect(find.text('提前 3s'), findsOneWidget);
      expect(find.text('延后 3s'), findsOneWidget);

      final slider = find.byType(IosSlider);
      final rect = tester.getRect(slider);
      await tester.tapAt(Offset(rect.left + 2, rect.center.dy));
      await tester.pump();
      expect(state.lyricOffsetMs, kLyricOffsetMin);
      await tester.tapAt(Offset(rect.right - 2, rect.center.dy));
      await tester.pump();
      expect(state.lyricOffsetMs, kLyricOffsetMax);
    });
  });
}
