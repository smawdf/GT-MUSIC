// 歌曲分享 / 回忆分享：桥接工具纯函数 + 两张面板 + MoreActions 入口 + ReplayPage 双入口。
// ignore_for_file: invalid_use_of_visible_for_testing_member

library;

import 'dart:convert' show base64Url, jsonEncode, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/share_bridge.dart' show ShareBridge;
import 'package:gt_listen/listening_stats.dart'
    show
        ListeningEvent,
        ListeningStatsStore,
        ReplayPeriod,
        ReplaySummary,
        TopArtistStat,
        TopTrackStat;
import 'package:gt_listen/models.dart' show CoverPalette;
import 'package:gt_listen/state.dart' show AppState;
import 'package:gt_listen/ui/more_actions.dart'
    show MoreActionsSheet, MoreSortOrder;
import 'package:gt_listen/ui/replay_page.dart' show ReplayPage;
import 'package:gt_listen/ui/replay_share_sheet.dart'
    show
        ReplayShareSheet,
        kReplayShareCopyKey,
        kReplaySharePosterKey,
        kReplayShareSaveKey,
        kReplayShareSystemImageKey,
        kReplayShareSystemTextKey;
import 'package:gt_listen/ui/song_share_sheet.dart'
    show
        SongShareSheet,
        kSongShareCopyKey,
        kSongSharePosterKey,
        kSongShareSaveKey,
        kSongShareSystemImageKey,
        kSongShareSystemTextKey;
import 'package:gt_listen/ui/toast.dart' show toastMsg;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _palette = CoverPalette(
  base: Color(0xFFFAF0E9),
  deep: Color(0xFFE7D6C8),
  accent: Color(0xFFE23A4A),
);

final _pngHeader = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

ReplaySummary get _summary => ReplaySummary(
  period: ReplayPeriod.month,
  totalSeconds: 7260,
  totalPlays: 42,
  uniqueTracks: 18,
  uniqueArtists: 7,
  topTracks: <TopTrackStat>[
    for (var i = 0; i < 3; i++)
      TopTrackStat(
        bookId: 'wy:$i',
        title: '热歌${i + 1}',
        artist: '歌手${i + 1}',
        cover: '',
        playCount: 10 - i,
        totalSeconds: 1200,
      ),
  ],
  topArtists: <TopArtistStat>[
    TopArtistStat(
      artist: '歌手1',
      cover: '',
      playCount: 10,
      totalSeconds: 1200,
    ),
  ],
);

String get _reportText => _summary.toShareText();

String _qqRid(String mid) {
  final payload = jsonEncode(<String, String>{'m': mid});
  return 'qq:${base64Url.encode(utf8.encode(payload))}';
}

Widget _wrap(Widget child) => LiquidGlassWidgets.wrap(
  theme: const GlassThemeData(
    light: GlassThemeVariant.minimal,
    dark: GlassThemeVariant.minimal,
  ),
  child: MaterialApp(
    theme: ThemeData(brightness: Brightness.light),
    // 关掉隐式动画：AnimatedSwitcher 切风格时不留两份重叠海报，快照/key 唯一。
    home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: child,
    ),
  ),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump();
}

Future<void> _drainToast(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 2101));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
    ShareBridge.testShareImage = null;
    ShareBridge.testSaveImage = null;
    ShareBridge.testShareText = null;
    ShareBridge.testCapturePng = null;
    ShareBridge.clipboardWriter = Clipboard.setData;
  });

  tearDown(() async {
    ShareBridge.testShareImage = null;
    ShareBridge.testSaveImage = null;
    ShareBridge.testShareText = null;
    ShareBridge.testCapturePng = null;
    ShareBridge.clipboardWriter = Clipboard.setData;
    toastMsg.value = '';
  });

  group('ShareBridge 工具纯函数', () {
    test('platformWebUrl 覆盖四平台并拒绝空/无效 rid', () {
      expect(
        ShareBridge.platformWebUrl('wy:186016'),
        'https://music.163.com/#/song?id=186016',
      );
      expect(ShareBridge.platformWebUrl(' wy:186016 '), isNotNull);
      expect(
        ShareBridge.platformWebUrl(_qqRid('004Z8Ihr0JIu5s')),
        'https://y.qq.com/n/ryqq/songDetail/004Z8Ihr0JIu5s',
      );
      expect(
        ShareBridge.platformWebUrl(
          'qq:${base64Url.encode(utf8.encode(jsonEncode(<String, String>{'mid': 'MID12345678'})))}',
        ),
        'https://y.qq.com/n/ryqq/songDetail/MID12345678',
      );
      expect(
        ShareBridge.platformWebUrl('kw:12345'),
        'https://www.kuwo.cn/play_detail/12345',
      );
      expect(
        ShareBridge.platformWebUrl('bili:BV1xx:1'),
        'https://www.bilibili.com/video/BV1xx',
      );
      for (final bad in <String>['', '  ', 'wy:', 'wy:0', 'wy:abc', 'qq:', 'kw:x', 'bili:', 'xyz:1']) {
        expect(ShareBridge.platformWebUrl(bad), isNull, reason: bad);
      }
    });

    test('buildSongShareText 拼出歌名/歌手/平台/音质/链接/落款', () {
      final text = ShareBridge.buildSongShareText(
        title: '晴天',
        artist: '周杰伦',
        rid: 'wy:186016',
        qualityLabel: '无损',
        platformLabel: '网易云',
      );
      expect(text, contains('《晴天》- 周杰伦'));
      expect(text, contains('网易云 · 无损'));
      expect(text, contains('https://music.163.com/#/song?id=186016'));
      expect(text, contains('来自 GT Music'));

      final minimal = ShareBridge.buildSongShareText(title: '', rid: 'kw:123');
      expect(minimal, contains('《未知歌曲》'));
      expect(minimal, contains('酷我音乐'));
      expect(minimal, isNot(contains('歌手')));
    });
  });

  group('SongShareSheet', () {
    Future<void> pumpSheet(WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          SongShareSheet(
            title: '晴天',
            artist: '周杰伦',
            rid: 'wy:186016',
            qualityLabel: '无损',
            platformLabel: '网易云',
            palette: _palette,
            dark: false,
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('渲染封面/歌名/歌手/音质并切换三种风格', (tester) async {
      await pumpSheet(tester);
      final poster = find.byKey(kSongSharePosterKey);
      expect(find.text('晴天'), findsWidgets);
      expect(find.text('周杰伦'), findsWidgets);
      expect(find.text('无损'), findsWidgets);
      expect(find.text('GT Music'), findsOneWidget);
      expect(poster, findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('song-poster-diffuse')),
        findsOneWidget,
      );
      for (final label in <String>['封面弥散', '液态黑胶', '极简明信片']) {
        expect(find.text(label), findsOneWidget);
        await _tap(tester, find.text(label));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(
        find.byKey(const ValueKey<String>('song-poster-postcard')),
        findsOneWidget,
      );
    });

    testWidgets('复制信息写剪贴板并弹 toast', (tester) async {
      final writes = <String>[];
      ShareBridge.clipboardWriter = (data) async {
        writes.add(data.text ?? '');
      };
      await pumpSheet(tester);
      await _tap(tester, find.byKey(kSongShareCopyKey));
      expect(writes, hasLength(1));
      expect(writes.single, contains('《晴天》- 周杰伦'));
      expect(toastMsg.value, '歌曲信息已复制');
      await _drainToast(tester);
    });

    testWidgets('分享文字失败时自动回落写剪贴板', (tester) async {
      final texts = <String>[];
      final writes = <String>[];
      ShareBridge.testShareText = (title, text) async {
        texts.add(text);
        return false;
      };
      ShareBridge.clipboardWriter = (data) async {
        writes.add(data.text ?? '');
      };
      await pumpSheet(tester);
      await _tap(tester, find.byKey(kSongShareSystemTextKey));
      expect(texts, hasLength(1));
      expect(writes, hasLength(1));
      expect(writes.single, texts.single);
      expect(toastMsg.value, '当前设备不支持分享文字，信息已复制');
      await _drainToast(tester);
    });

    testWidgets('分享海报与保存相册送达真 PNG 字节', (tester) async {
      Uint8List? shared;
      Uint8List? saved;
      var shareTitle = '';
      ShareBridge.testShareImage = (bytes, title, text) async {
        shared = bytes;
        shareTitle = title;
        return true;
      };
      ShareBridge.testSaveImage = (bytes) async {
        saved = bytes;
        return true;
      };
      await pumpSheet(tester);
      await tester.pumpAndSettle();

      // 1) 真事件循环里验证 RepaintBoundary 实拍输出合法 PNG 字节。
      final boundaryFinder = find.descendant(
        of: find.byKey(kSongSharePosterKey),
        matching: find.byType(RepaintBoundary),
      );
      final key = tester.widget<RepaintBoundary>(boundaryFinder).key! as GlobalKey;
      final bytes = await tester.runAsync(
        () => ShareBridge.captureBoundaryPng(key),
      );
      expect(bytes, isNotNull);
      expect(bytes!.sublist(0, _pngHeader.length), _pngHeader);

      // 2) 将实拍 PNG 通过测试钩子喂回按钮回调，规避 fakeAsync 下 toByteData 跨区阻塞。
      ShareBridge.testCapturePng = (_) async => bytes;
      await _tap(tester, find.byKey(kSongShareSystemImageKey));
      expect(shared, isNotNull);
      expect(shared!.sublist(0, _pngHeader.length), _pngHeader);
      expect(shareTitle, '晴天');
      await _tap(tester, find.byKey(kSongShareSaveKey));
      expect(saved, isNotNull);
      expect(saved!.sublist(0, _pngHeader.length), _pngHeader);
      await _drainToast(tester);
    });
  });

  group('MoreActionsSheet 歌曲分享入口', () {
    Widget host({required VoidCallback? onShareSong}) => _wrap(
      SizedBox(
        height: 640,
        child: MoreActionsSheet(
          dark: false,
          sortOrder: MoreSortOrder.frequency,
          customOrder: const <String>[],
          onPick: (_) {},
          onSort: (_) {},
          onCustomOrder: (_) {},
          trackTitle: '晴天',
          trackArtist: '周杰伦',
          trackCoverUrl: '',
          onShareSong: onShareSong,
        ),
      ),
    );

    testWidgets('传入 onShareSong 时点击关闭弹层并回调', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _wrap(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => host(onShareSong: () => calls++),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('more-tile-share-song')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey<String>('more-tile-share-song')));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.byKey(const ValueKey<String>('more-tile-share-song')), findsNothing);
    });

    testWidgets('不传 onShareSong 时不渲染入口', (tester) async {
      await tester.pumpWidget(host(onShareSong: null));
      expect(
        find.byKey(const ValueKey<String>('more-tile-share-song')),
        findsNothing,
      );
    });
  });

  group('ReplayShareSheet', () {
    Future<void> pumpSheet(WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            height: 900,
            child: ReplayShareSheet(
              summary: _summary,
              periodLabel: '本月',
              reportText: _reportText,
              palette: _palette,
              dark: false,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('渲染时长/三联指标/Top3 并切换三种风格', (tester) async {
      await pumpSheet(tester);
      final poster = find.byKey(kReplaySharePosterKey);
      expect(
        find.descendant(of: poster, matching: find.text('2 小时')),
        findsOneWidget,
      );
      for (final text in <String>['42', '18', '7', '次播放', '首曲目', '位歌手']) {
        expect(
          find.descendant(of: poster, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      for (var i = 1; i <= 3; i++) {
        expect(
          find.descendant(of: poster, matching: find.text('热歌$i')),
          findsOneWidget,
        );
      }
      for (final label in <String>['流光卡片', '深邃黑胶', '极简明信片']) {
        expect(find.text(label), findsOneWidget);
        await _tap(tester, find.text(label));
        await tester.pump(const Duration(milliseconds: 300));
      }
    });

    testWidgets('四个动作各自调用 ShareBridge', (tester) async {
      final writes = <String>[];
      final texts = <String>[];
      Uint8List? shared;
      Uint8List? saved;
      ShareBridge.clipboardWriter = (data) async {
        writes.add(data.text ?? '');
      };
      ShareBridge.testShareText = (title, text) async {
        texts.add(text);
        return true;
      };
      ShareBridge.testShareImage = (bytes, title, text) async {
        shared = bytes;
        return true;
      };
      ShareBridge.testSaveImage = (bytes) async {
        saved = bytes;
        return true;
      };

      await pumpSheet(tester);
      await tester.pumpAndSettle();

      // 实拍 ReplayShareSheet 的 RepaintBoundary 验证真 PNG，再驱动按钮动作。
      final replayBoundary = find.descendant(
        of: find.byKey(kReplaySharePosterKey),
        matching: find.byType(RepaintBoundary),
      );
      final rKey =
          tester.widget<RepaintBoundary>(replayBoundary).key! as GlobalKey;
      final png = await tester.runAsync(
        () => ShareBridge.captureBoundaryPng(rKey),
      );
      expect(png, isNotNull);
      expect(png!.sublist(0, _pngHeader.length), _pngHeader);

      ShareBridge.testCapturePng = (_) async => png;
      await _tap(tester, find.byKey(kReplayShareSystemImageKey).first);
      expect(shared, isNotNull);
      expect(shared!.sublist(0, _pngHeader.length), _pngHeader);
      await _tap(tester, find.byKey(kReplayShareSaveKey).first);
      expect(saved, isNotNull);
      expect(saved!.sublist(0, _pngHeader.length), _pngHeader);
      await _tap(tester, find.byKey(kReplayShareSystemTextKey).first);
      expect(texts, <String>[_reportText]);
      expect(writes, isEmpty);
      await _tap(tester, find.byKey(kReplayShareCopyKey).first);
      expect(writes, <String>[_reportText]);
      expect(toastMsg.value, '音乐回忆已复制到剪贴板');
      await _drainToast(tester);
    });
  });

  group('ReplayPage 分享入口', () {
    Future<void> pumpPage(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs =
          await SharedPreferences.getInstance();
      await prefs.setStringList(ListeningStatsStore.prefsKey, <String>[
        jsonEncode(
          ListeningEvent(
            bookId: 'wy:1',
            title: '晴天',
            artist: '周杰伦',
            cover: '',
            seconds: 5400,
            atMs: DateTime.parse('2026-02-10T10:00:00.000')
                .millisecondsSinceEpoch,
          ).toJson(),
        ),
      ]);
      await tester.pumpWidget(
        _wrap(
          ReplayPage(
            state: AppState(),
            store: ListeningStatsStore(),
            now: DateTime.parse('2026-02-15T12:00:00.000'),
            onClose: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    for (final key in <String>['replay-share-btn', 'replay-share-sheet-btn']) {
      testWidgets('点击 $key 打开 ReplayShareSheet', (tester) async {
        await pumpPage(tester);
        await _tap(tester, find.byKey(ValueKey<String>(key)));
        await tester.pumpAndSettle();
        expect(find.byType(ReplayShareSheet), findsOneWidget);
        expect(find.text('分享音乐回忆'), findsOneWidget);
      });
    }
  });
}
