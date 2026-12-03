import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/lyric_style.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/data_page.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 设置页「内容与功能」那几项的契约。
///
/// 这几条一旦松掉，界面看着还是好的：歌词字号滑块动了但不存、历史清空按钮
/// 点了没反应、备份里悄悄少一个键。都得有测试锁住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('播放设置提供同时播放开关，整行点击可开关并保存', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    final player = PlayerService(state);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放与音质'));
    await tester.pumpAndSettle();

    final row = find.text('允许与其他应用同时播放');
    expect(row, findsOneWidget);
    expect(state.allowAudioMixing, isFalse);
    // 播放页现在分六段，「同时播放」落在默认 600dp 视口之下：先滚进视野再点。
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(state.allowAudioMixing, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('set.allowAudioMixing'), isTrue);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(state.allowAudioMixing, isFalse);
    expect(prefs.getBool('set.allowAudioMixing'), isFalse);
  });

  group('歌词字号', () {
    test('选过之后写盘，下次启动读回 1.15', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markLyricScale(1.15);
      await Future<void>.delayed(Duration.zero);

      final again = AppState();
      await again.loadSettings();
      expect(again.lyricScale, 1.15);
    });

    test('越界夹到滑杆两端的字号系数', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markLyricScale(9);
      expect(state.lyricScale, kLyricScaleMax);
      state.markLyricScale(0);
      expect(state.lyricScale, kLyricScaleMin);
    });

    test('盘上存着越界值时不采信，回落标准档', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pref.lyricScale': 2.4,
      });
      final state = AppState();
      await state.loadSettings();
      expect(state.lyricScale, 1.0);
    });
  });

  group('歌词对齐与字体', () {
    test('选过之后写盘，下次启动读回', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markLyricAlign(LyricAlign.left);
      state.markLyricFont(LyricFont.serif);
      await Future<void>.delayed(Duration.zero);

      final again = AppState();
      await again.loadSettings();
      expect(again.lyricAlign, LyricAlign.left);
      expect(again.lyricFont, LyricFont.serif);
    });

    test('默认值是居中 + App 自带字体', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      await state.loadSettings();
      expect(state.lyricAlign, LyricAlign.center);
      expect(state.lyricFont, LyricFont.system);
    });

    test('盘上存着认不出的值时回落默认档', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pref.lyricAlign': 'justify',
        'pref.lyricFont': 'comic-sans',
      });
      final state = AppState();
      await state.loadSettings();
      expect(state.lyricAlign, LyricAlign.center);
      expect(state.lyricFont, LyricFont.system);
    });

    test('重复设同一档不重复通知（设置页每次点都会调）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.markLyricAlign(LyricAlign.left);
      var notified = 0;
      state.addListener(() => notified++);
      state.markLyricAlign(LyricAlign.left);
      state.markLyricFont(LyricFont.system);
      expect(notified, 0);
    });
  });

  group('清空收听历史', () {
    test('只清历史列表，收藏与断点不动', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.history.add(
        const HistoryEntry(
          id: 'e1',
          sourceId: 'echo',
          remoteId: '1',
          title: '盗墓笔记',
          artist: '周建龙',
          cover: '',
          total: 10,
          ep: 3,
          atMillis: 1,
        ),
      );
      state.favs.add('e1');
      var notified = 0;
      state.addListener(() => notified++);

      await state.clearHistory();

      expect(state.history, isEmpty);
      expect(state.favs, contains('e1'));
      expect(notified, greaterThan(0));
    });

    test('本来就是空的：不写盘也不通知', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      var notified = 0;
      state.addListener(() => notified++);
      await state.clearHistory();
      expect(notified, 0);
    });
  });

  testWidgets('数据与存储：统计、备份、清空三张卡都在，没有历史时清空是灰的', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    final player = PlayerService(state);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsView(
            state: state,
            palette: CoverPalette.fallback,
            player: player,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dataGroup = find.text('数据与隐私');
    await tester.ensureVisible(dataGroup);
    await tester.pumpAndSettle();
    await tester.tap(dataGroup);
    await tester.pumpAndSettle();

    expect(find.byType(DataSummaryCard), findsOneWidget);
    expect(find.byType(BackupCard), findsOneWidget);
    expect(find.text('清空收听历史'), findsOneWidget);
    // 没有历史时按钮置灰且点不动 —— 不给它挨着备份按钮动手的机会。
    final clear = tester.widget<IosRowAction>(
      find.widgetWithText(IosRowAction, '清空'),
    );
    expect(clear.onTap, isNull);
  });
}
