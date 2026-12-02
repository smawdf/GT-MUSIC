import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart' show IosSwitch;
import 'package:gt_listen/ui/lyric_settings_sheet.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Task 15：译文开关 + 发音 / 罗马音支持。
///
/// 这里把「解析对齐 → 持久化 → 设置表 → 歌词页胶囊」这条链整条钉死：
/// 一处断开的表现都是用户点了开关却什么都没变。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析与对齐', () {
    test('parse 同时对齐译文与罗马音，容差 30ms', () {
      final lrc = LyricParser.parse(
        '[00:10.00]word\n[00:20.00]second',
        translation: '[00:10.03]单词',
        romaji: '[00:20.02]sekando',
      );
      expect(lrc.lines[0].translation, '单词');
      expect(lrc.lines[0].romaji, isNull);
      expect(lrc.lines[1].translation, isNull);
      expect(lrc.lines[1].romaji, 'sekando');
      expect(lrc.hasTranslation, isTrue);
      expect(lrc.hasRomaji, isTrue);
    });

    test('parseYrc 同时对齐译文与罗马音', () {
      final lrc = LyricParser.parseYrc(
        '[1000,2000](1000,2000,0)hello',
        translation: '[00:01.00]你好',
        romaji: '[00:01.02]哈喽',
      );
      expect(lrc.lines.single.translation, '你好');
      expect(lrc.lines.single.romaji, '哈喽');
    });

    test('空行、//、与原文相同的罗马音被忽略，差太远不串行', () {
      final lrc = LyricParser.parse(
        '[00:01.00]same\n[00:02.00]hello\n[00:03.00]world',
        romaji: '[00:01.00]same\n[00:02.00]//\n[00:20.00]远处',
      );
      expect(lrc.lines[0].romaji, isNull);
      expect(lrc.lines[1].romaji, isNull);
      expect(lrc.lines[2].romaji, isNull);
      expect(lrc.hasRomaji, isFalse);
    });

    test('纯中文原句与罗马音相同则丢弃，但假名/拉丁音译照常保留', () {
      final zh = LyricParser.parse(
        '[00:01.00]你好',
        romaji: '[00:01.00]你好',
      );
      expect(zh.lines.single.romaji, isNull);

      final jp = LyricParser.parse(
        '[00:01.00]こんにちは',
        romaji: '[00:01.00]konnichiwa',
      );
      expect(jp.lines.single.romaji, 'konnichiwa');
    });

    test('withRomaji 与 copyWith 保留罗马音', () {
      const line = LyricLine(at: Duration.zero, text: 'hello');
      expect(line.withRomaji(null), same(line));
      final withRoma = line.withRomaji('哈喽');
      expect(withRoma.romaji, '哈喽');
      expect(withRoma.copyWith(translation: '你好').romaji, '哈喽');
      expect(Lrc.fromLines([withRoma]).hasRomaji, isTrue);
    });

    test('normalize 保留罗马音', () {
      final lrc = Lrc.fromLines([
        LyricLine(
          at: Duration.zero,
          text: '纯音乐，请欣赏',
          romaji: 'yinyue',
        ),
      ]);
      expect(LyricParser.normalize(lrc), same(Lrc.empty));
      final normal = Lrc.fromLines([
        const LyricLine(at: Duration.zero, text: 'a', romaji: 'ei'),
      ]);
      expect(LyricParser.normalize(normal).lines.single.romaji, 'ei');
    });
  });

  group('磁盘缓存', () {
    test('罗马音落盘再读回（老缓存无 rm 字段读 null）', () async {
      final lrc = Lrc.fromLines([
        const LyricLine(
          at: Duration(seconds: 1),
          text: 'hello',
          romaji: '哈喽',
        ),
      ]);
      await LyricDiskCache.write('roma|artist|200|', LyricsFound(lrc, 'netease'));
      final back = await LyricDiskCache.read('roma|artist|200|');
      expect(back, isNotNull);
      expect(back!.lrc.lines.single.romaji, '哈喽');
    });
  });

  group('状态持久化与备份', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('开关写盘、读回，默认值保证译文开、罗马音关', () async {
      final state = AppState();
      await state.loadSettings();
      expect(state.showLyricTranslation, isTrue);
      expect(state.showLyricRomaji, isFalse);

      state.markShowLyricTranslation(false);
      state.markShowLyricRomaji(true);
      await Future<void>.delayed(Duration.zero);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.lyricTrans'), isFalse);
      expect(prefs.getBool('set.lyricRomaji'), isTrue);

      final again = AppState();
      await again.loadSettings();
      expect(again.showLyricTranslation, isFalse);
      expect(again.showLyricRomaji, isTrue);
    });

    test('SettingsBackup 导出并恢复两个布尔开关，拒绝错误类型', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('set.lyricTrans', false);
      await prefs.setBool('set.lyricRomaji', true);
      final body = await const SettingsBackup().exportJson();
      final exported = Map<String, Object?>.from(
        (jsonDecode(body) as Map)['prefs']! as Map,
      );
      expect(exported['set.lyricTrans'], isFalse);
      expect(exported['set.lyricRomaji'], isTrue);

      await prefs.setBool('set.lyricTrans', true);
      await prefs.setBool('set.lyricRomaji', false);
      final result = await const SettingsBackup().applyJson(body);
      expect(result.ok, isTrue);
      expect(result.applied, 2);
      expect(prefs.getBool('set.lyricTrans'), isFalse);
      expect(prefs.getBool('set.lyricRomaji'), isTrue);

      final invalid = await const SettingsBackup().applyJson(
        jsonEncode({
          'app': 'gt_listen',
          'version': 1,
          'prefs': {
            'set.lyricTrans': 'false',
            'set.lyricRomaji': 1,
          },
        }),
      );
      expect(invalid.skipped, 2);
      expect(prefs.getBool('set.lyricTrans'), isFalse);
      expect(prefs.getBool('set.lyricRomaji'), isTrue);
    });
  });

  group('歌词设置表', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    testWidgets('两行开关渲染并可切换', (tester) async {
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

      expect(find.text('显示译文'), findsOneWidget);
      expect(find.text('显示发音 / 罗马音'), findsOneWidget);
      expect(find.byKey(const ValueKey('lyric-setting-translation')), findsOneWidget);
      expect(find.byKey(const ValueKey('lyric-setting-romaji')), findsOneWidget);

      final switches = find.byType(IosSwitch);
      expect(switches, findsNWidgets(2));
      await tester.ensureVisible(switches.at(0));
      await tester.pumpAndSettle();
      await tester.tap(switches.at(0));
      await tester.pump();
      expect(state.showLyricTranslation, isFalse);
      await tester.ensureVisible(switches.at(1));
      await tester.pumpAndSettle();
      await tester.tap(switches.at(1));
      await tester.pump();
      expect(state.showLyricRomaji, isTrue);
    });
  });

  group('歌词页', () {
    setUp(clearLyricFallbackCache);

    final lrc = LyricParser.parse(
      '[00:01.00]hello\n[00:10.00]world',
      translation: '[00:01.00]你好\n[00:10.00]世界',
      romaji: '[00:01.00]哈喽\n[00:10.00]沃德',
    );

    Widget host({
      bool showTranslation = true,
      bool showRomaji = false,
      VoidCallback? onToggleTranslation,
      VoidCallback? onToggleRomaji,
    }) {
      return MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: LyricsPane(
            rid: 'wy:15',
            position: const Duration(seconds: 11),
            tracking: 0.7,
            onTap: () {},
            loader: (id) async => lrc,
            showTranslation: showTranslation,
            showRomaji: showRomaji,
            onToggleTranslation: onToggleTranslation,
            onToggleRomaji: onToggleRomaji,
          ),
        ),
      );
    }

    testWidgets('译文随开关显隐', (tester) async {
      await tester.pumpWidget(host(showTranslation: false));
      await tester.pumpAndSettle();
      expect(find.text('世界'), findsNothing);

      await tester.pumpWidget(host(showTranslation: true));
      await tester.pumpAndSettle();
      expect(find.text('世界'), findsOneWidget);
    });

    testWidgets('罗马音随开关显隐', (tester) async {
      await tester.pumpWidget(host(showRomaji: false));
      await tester.pumpAndSettle();
      expect(find.text('沃德'), findsNothing);

      await tester.pumpWidget(host(showRomaji: true));
      await tester.pumpAndSettle();
      expect(find.text('沃德'), findsOneWidget);
    });

    testWidgets('快捷胶囊可一键切换译文与罗马音', (tester) async {
      var transTaps = 0;
      var romaTaps = 0;
      await tester.pumpWidget(
        host(
          onToggleTranslation: () => transTaps++,
          onToggleRomaji: () => romaTaps++,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('lyric-lang-pills')), findsOneWidget);
      expect(find.byKey(const ValueKey('lyric-pill-trans')), findsOneWidget);
      expect(find.byKey(const ValueKey('lyric-pill-romaji')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lyric-pill-trans')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('lyric-pill-romaji')));
      await tester.pump();
      expect(transTaps, 1);
      expect(romaTaps, 1);
    });
  });
}
