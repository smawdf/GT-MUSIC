library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/listening_stats.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/replay_page.dart';
import 'package:gt_listen/ui/shelf.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _now = '2026-02-15T12:00:00.000';

DateTime get _testNow => DateTime.parse(_now);

int at(String iso) => DateTime.parse(iso).millisecondsSinceEpoch;

ListeningEvent event({
  required String id,
  String title = '歌曲',
  String artist = '歌手',
  String cover = '',
  int seconds = 120,
  String atIso = _now,
}) {
  return ListeningEvent(
    bookId: id,
    title: title,
    artist: artist,
    cover: cover,
    seconds: seconds,
    atMs: at(atIso),
  );
}

Widget _wrap(Widget child) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(home: child),
  );
}

Future<void> _pumpReplay(
  WidgetTester tester, {
  required AppState state,
  required ListeningStatsStore store,
  DateTime? now,
  Future<void> Function(String bookId)? onOpenBook,
  void Function(MusicSearchRow row)? onOpenArtist,
  VoidCallback? onClose,
}) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _wrap(
      ReplayPage(
        state: state,
        store: store,
        now: now,
        onClose: onClose ?? () {},
        onOpenBook: onOpenBook,
        onOpenArtist: onOpenArtist,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Future<SharedPreferences> _prefs() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    toastMsg.value = '';
  });

  group('ListeningStatsStore', () {
    test('toJson/fromJson 往返，短于 10 秒的切歌不记', () async {
      final store = ListeningStatsStore();
      await store.recordPlay(
        bookId: 'w:1',
        title: '漠河舞厅',
        artist: '柳爽',
        seconds: 9,
        atMs: at(_now),
      );
      expect(await store.load(), isEmpty);

      await store.recordPlay(
        bookId: 'w:1',
        title: '漠河舞厅',
        artist: '柳爽',
        cover: 'cover.jpg',
        seconds: 30,
        atMs: at(_now),
      );
      final loaded = await store.load();
      expect(loaded, hasLength(1));
      expect(loaded.single.toJson(), <String, Object?>{
        'bookId': 'w:1',
        'title': '漠河舞厅',
        'artist': '柳爽',
        'cover': 'cover.jpg',
        'seconds': 30,
        'atMs': at(_now),
      });
      expect(ListeningEvent.fromJson(loaded.single.toJson()).title, '漠河舞厅');
    });

    test('force 允许记录短播放；正常保存/重读/清空', () async {
      final store = ListeningStatsStore();
      await store.recordPlay(
        bookId: 'w:2',
        title: '晴天',
        artist: '周杰伦',
        seconds: 5,
        force: true,
      );
      expect((await store.load()).single.seconds, 5);

      final reopened = ListeningStatsStore();
      expect((await reopened.load()).single.bookId, 'w:2');
      await reopened.clear();
      expect(await reopened.load(), isEmpty);
    });

    test('超过 1000 条时截断最旧记录', () async {
      final prefs = await _prefs();
      final rows = <String>[
        for (var i = 0; i < ListeningStatsStore.maxEvents + 20; i++)
          jsonEncode(
            event(
              id: 'w:$i',
              title: '歌曲 $i',
              atIso: '2026-02-01T12:00:00.000',
            ).toJson(),
          ),
      ];
      await prefs.setStringList(ListeningStatsStore.prefsKey, rows);

      final store = ListeningStatsStore();
      await store.recordPlay(
        bookId: 'w:new',
        title: '新歌',
        artist: '新歌手',
        seconds: 20,
        atMs: at(_now),
      );
      final loaded = await store.load();
      expect(loaded.length, ListeningStatsStore.maxEvents);
      expect(loaded.first.bookId, 'w:21');
      expect(loaded.last.bookId, 'w:new');
    });
  });

  group('ListeningStatsStore.summarize', () {
    test('本月与全部时间窗过滤', () {
      final events = <ListeningEvent>[
        event(id: 'a', seconds: 60, atIso: '2026-02-10T10:00:00.000'),
        event(id: 'b', seconds: 120, atIso: '2026-01-10T10:00:00.000'),
      ];
      final month = ListeningStatsStore.summarize(
        events,
        period: ReplayPeriod.month,
        now: _testNow,
      );
      expect(month.totalPlays, 1);
      expect(month.totalSeconds, 60);
      expect(month.uniqueTracks, 1);

      final all = ListeningStatsStore.summarize(
        events,
        period: ReplayPeriod.allTime,
        now: _testNow,
      );
      expect(all.totalPlays, 2);
      expect(all.totalSeconds, 180);
      expect(all.uniqueTracks, 2);
    });

    test('Top 歌曲按次数再按时长排序；Top 艺人按时长再按次数排序', () {
      final events = <ListeningEvent>[
        event(
          id: 'a',
          title: '晴天',
          artist: '周杰伦',
          seconds: 300,
          atIso: '2026-02-10T10:00:00.000',
        ),
        event(
          id: 'a',
          title: '晴天',
          artist: '周杰伦',
          seconds: 240,
          atIso: '2026-02-11T10:00:00.000',
        ),
        event(
          id: 'b',
          title: '七里香',
          artist: '林俊杰',
          seconds: 700,
          atIso: '2026-02-12T10:00:00.000',
        ),
        event(
          id: 'c',
          title: '稻香',
          artist: '',
          cover: '',
          seconds: 500,
          atIso: '2026-02-13T10:00:00.000',
        ),
      ];
      final summary = ListeningStatsStore.summarize(
        events,
        period: ReplayPeriod.allTime,
        now: _testNow,
      );
      expect(summary.topTracks.map((s) => s.bookId), <String>['a', 'b', 'c']);
      expect(summary.topTracks.first.playCount, 2);
      expect(summary.topArtists.map((s) => s.artist), <String>['林俊杰', '周杰伦']);
      expect(summary.uniqueArtists, 2);
    });

    test('老用户兜底：events 空且有历史时按每条 180 秒生成汇总', () {
      final history = <HistoryEntry>[
        HistoryEntry(
          id: 'w:1',
          sourceId: 'netease',
          remoteId: '1',
          title: '漠河舞厅',
          artist: '柳爽',
          cover: 'cover.jpg',
          total: 1,
          ep: 1,
          atMillis: at(_now),
        ),
      ];
      final summary = ListeningStatsStore.summarize(
        const <ListeningEvent>[],
        period: ReplayPeriod.month,
        now: _testNow,
        fallbackHistory: history,
      );
      expect(summary.totalPlays, 1);
      expect(summary.totalSeconds, 180);
      expect(summary.topTracks.single.title, '漠河舞厅');
      expect(summary.topArtists.single.artist, '柳爽');
    });

    test('formattedTotalTime 与 toShareText 输出整洁中文战报', () {
      final under = ListeningStatsStore.summarize(
        <ListeningEvent>[event(id: 'a', seconds: 30)],
        period: ReplayPeriod.month,
        now: _testNow,
      );
      expect(under.formattedTotalTime, '不到 1 分钟');

      final minutes = ListeningStatsStore.summarize(
        <ListeningEvent>[event(id: 'a', seconds: 180)],
        period: ReplayPeriod.month,
        now: _testNow,
      );
      expect(minutes.formattedTotalTime, '3 分钟');

      final hours = ListeningStatsStore.summarize(
        <ListeningEvent>[event(id: 'a', seconds: 5400)],
        period: ReplayPeriod.month,
        now: _testNow,
      );
      expect(hours.formattedTotalTime, '1.5 小时');

      final text = ListeningStatsStore.summarize(
        <ListeningEvent>[
          event(
            id: 'a',
            title: '晴天',
            artist: '周杰伦',
            seconds: 5400,
          ),
        ],
        period: ReplayPeriod.month,
        now: _testNow,
      ).toShareText();
      expect(text, contains('我的音乐回忆 · 本月'));
      expect(text, contains('总聆听时长：1.5 小时'));
      expect(text, contains('晴天 — 周杰伦'));
      expect(text, contains('周杰伦（1 次）'));
    });
  });

  group('ReplayPage', () {
    testWidgets('空态：无记录且无历史时给音乐回忆空态', (tester) async {
      final state = AppState();
      final store = ListeningStatsStore();
      await _pumpReplay(tester, state: state, store: store, now: _testNow);

      expect(find.byKey(const ValueKey<String>('replay-hero-card')), findsNothing);
      expect(find.text('暂无听歌统计'), findsOneWidget);
      expect(find.text('播放几首歌曲后，这里将为你生成音乐回忆'), findsOneWidget);
    });

    testWidgets('有数据：渲染时长卡、Top 歌曲、Top 艺人并切换周期', (tester) async {
      final state = AppState();
      final prefs = await _prefs();
      await prefs.setStringList(ListeningStatsStore.prefsKey, <String>[
        jsonEncode(
          event(
            id: 'w:1',
            title: '晴天',
            artist: '周杰伦',
            cover: 'cover.jpg',
            seconds: 5400,
            atIso: '2026-02-10T10:00:00.000',
          ).toJson(),
        ),
        jsonEncode(
          event(
            id: 'w:2',
            title: '旧歌',
            artist: '旧歌手',
            seconds: 180,
            atIso: '2026-01-10T10:00:00.000',
          ).toJson(),
        ),
      ]);
      final store = ListeningStatsStore();
      await _pumpReplay(tester, state: state, store: store, now: _testNow);

      expect(find.byKey(const ValueKey<String>('replay-hero-card')), findsOneWidget);
      expect(find.text('1.5 小时'), findsOneWidget);
      expect(find.text('播放次数'), findsOneWidget);
      expect(find.text('曲目数'), findsOneWidget);
      expect(find.text('艺人数'), findsOneWidget);
      expect(find.text('最常听歌曲'), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('最常听艺人'), findsOneWidget);
      expect(find.text('周杰伦'), findsWidgets);

      // 周期切换已换成 iOS 分段控件（SurfaceSegmented，带滑动胶囊）：
      // 每段没有独立 Key，按段内文字点。
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey<String>('replay-period-segmented')),
          matching: find.text('全部'),
        ),
      );
      await tester.pump();
      expect(find.text('旧歌'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey<String>('replay-period-segmented')),
          matching: find.text('本月'),
        ),
      );
      await tester.pump();
      expect(find.text('旧歌'), findsNothing);
    });

    testWidgets('点击 Top 歌曲触发 onOpenBook', (tester) async {
      final state = AppState();
      final prefs = await _prefs();
      await prefs.setStringList(ListeningStatsStore.prefsKey, <String>[
        jsonEncode(event(id: 'w:1', title: '晴天', artist: '周杰伦', seconds: 300).toJson()),
      ]);
      String? opened;
      await _pumpReplay(
        tester,
        state: state,
        store: ListeningStatsStore(),
        now: _testNow,
        onOpenBook: (id) async => opened = id,
      );

      await tester.tap(find.text('晴天'));
      await tester.pump();
      expect(opened, 'w:1');
    });

    testWidgets('点击复制战报写入模拟剪贴板并提示', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final state = AppState();
      final prefs = await _prefs();
      await prefs.setStringList(ListeningStatsStore.prefsKey, <String>[
        jsonEncode(event(id: 'w:1', title: '晴天', artist: '周杰伦', seconds: 300).toJson()),
      ]);
      await _pumpReplay(
        tester,
        state: state,
        store: ListeningStatsStore(),
        now: _testNow,
      );

      final copyButton = find.byKey(const ValueKey<String>('replay-copy-btn'));
      await tester.ensureVisible(copyButton);
      await tester.tap(copyButton);
      await tester.pump();
      expect(copied, hasLength(1));
      expect(copied.single, contains('晴天 — 周杰伦'));
      expect(toastMsg.value, '音乐回忆已复制');
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('ShelfView 音乐回忆入口', () {
    testWidgets('渲染入口行并点击派发 MusicListKind.replay', (tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final state = AppState();
      MusicListRequest? opened;
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          ModeScope(
            controller: ModeController(),
            child: Scaffold(
              body: ShelfView(
                state: state,
                palette: CoverPalette.fallback,
                onOpenBook: (id) async {},
                onOpenDiscover: () {},
                onOpenMusicList: (request) => opened = request,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final row = find.byKey(const ValueKey<String>('library-entry-replay'));
      expect(row, findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('音乐回忆')), findsOneWidget);

      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pump();
      expect(opened?.kind, MusicListKind.replay);
    });
  });
}
