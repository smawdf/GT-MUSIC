library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/meilo_accent.dart';
import 'package:gt_listen/core/skin_controller.dart';
import 'package:gt_listen/downloaded_library.dart';
import 'package:gt_listen/listening_stats.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/downloaded_library_page.dart';
import 'package:gt_listen/ui/local_music_page.dart';
import 'package:gt_listen/ui/replay_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 二级页升级的针对性回归：
/// - 搜索 0 命中不再吞掉搜索框（死胡同），真·空态与筛选空态严格分开；
/// - 深色模式按钮字色不再白底白字；
/// - iOS 滚动物理 / Cupertino spinner / 真随机 / Hero 渐变对比度。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LocalMusicStore.debugClearRegistry();
  });

  // ── 通用壳 ────────────────────────────────────────────────────────────────
  Widget host(
    Widget child, {
    bool dark = false,
    Color? accentSeed,
  }) {
    final app = MaterialApp(
      theme: ThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
        useMaterial3: true,
      ),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          padding: const EdgeInsets.only(bottom: 34),
        ),
        child: Directionality(textDirection: TextDirection.ltr, child: child),
      ),
    );
    if (accentSeed == null) return app;
    return SkinScope(
      controller: SkinController(accent: accentSeed),
      child: app,
    );
  }

  // ── 1. DownloadedLibraryPage ──────────────────────────────────────────────
  group('DownloadedLibraryPage 升级', () {
    List<DownloadedEntry> sampleEntries() => <DownloadedEntry>[
          DownloadedEntry(
            bookId: 'w:1',
            rid: 'w:1',
            title: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            sizeBytes: 1024 * 1024,
            downloadedAtMs: 2,
            isMusic: true,
          ),
          DownloadedEntry(
            bookId: 'a:1',
            rid: 'a:1',
            title: '第一回',
            artist: '主播',
            album: '有声书',
            sizeBytes: 1024 * 1024,
            downloadedAtMs: 1,
            isMusic: false,
          ),
        ];

    Future<void> pumpDownloaded(
      WidgetTester tester, {
      bool dark = false,
      Color? accentSeed,
      List<DownloadedEntry>? entries,
      Future<VerifiedDownloads> Function()? onScan,
      Random? shuffleRandom,
      DownloadedLibraryStore? store,
    }) async {
      final data = entries ?? sampleEntries();
      await tester.pumpWidget(
        host(
          DownloadedLibraryPage(
            store: store ?? DownloadedLibraryStore(),
            state: AppState(),
            onClose: () {},
            onPlayTracks: (entries, at) async {},
            onScan: onScan ??
                () async => VerifiedDownloads(data, 1024 * 1024 * 2),
            shuffleRandom: shuffleRandom,
          ),
          dark: dark,
          accentSeed: accentSeed,
        ),
      );
      // 等异步 onScan 兑现。
      for (var i = 0; i < 10 && find.text('晴天').evaluate().isEmpty; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('搜索 0 命中：搜索框仍在、filter-empty 出现、清空后恢复列表',
        (tester) async {
      await pumpDownloaded(tester);

      final search = find.byKey(const ValueKey<String>('downloaded-search'));
      expect(search, findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('第一回'), findsOneWidget);

      await tester.enterText(search, '不存在的歌名');
      await tester.pumpAndSettle();

      // 死胡同修复：搜索框必须还在。
      expect(
        find.byKey(const ValueKey<String>('downloaded-search')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('downloaded-filter-empty')),
        findsOneWidget,
      );
      expect(find.textContaining('没有找到与'), findsOneWidget);
      // 真·空态文案不能出现。
      expect(find.text('还没有已下载的音频'), findsNothing);

      // 清空筛选按钮恢复完整列表。
      await tester.tap(
        find.byKey(const ValueKey<String>('downloaded-filter-clear')),
      );
      await tester.pumpAndSettle();
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('第一回'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('downloaded-filter-empty')),
        findsNothing,
      );
    });

    testWidgets('搜索框内的 clear 按钮在输入后出现并清空查询', (tester) async {
      await pumpDownloaded(tester);
      expect(find.byKey(const ValueKey<String>('downloaded-search-clear')),
          findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey<String>('downloaded-search')),
        '晴天',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('downloaded-search-clear')),
          findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('downloaded-search-clear')),
      );
      await tester.pumpAndSettle();
      expect(find.text('第一回'), findsOneWidget);
    });

    testWidgets('切换分段到 0 命中分类显示 segment-empty 而非真·空态',
        (tester) async {
      // 只有音乐，没有有声书。
      await pumpDownloaded(
        tester,
        entries: sampleEntries()
            .where((e) => e.isMusic)
            .toList(growable: false),
      );
      await tester.tap(find.text('有声书'));
      await tester.pumpAndSettle();

      expect(find.text('当前分类暂无已下载内容'), findsOneWidget);
      expect(find.text('还没有已下载的音频'), findsNothing);
      // 搜索框依然在。
      expect(find.byKey(const ValueKey<String>('downloaded-search')),
          findsOneWidget);
    });

    testWidgets('深色模式「离线播放全部」字色 = MeiloAccent.content(accent)',
        (tester) async {
      await pumpDownloaded(tester, dark: true);

      // FilledButton 把 foregroundColor 注入 DefaultTextStyle，Text.style 本身为 null。
      final DefaultTextStyle style = tester.widget<DefaultTextStyle>(
        find.ancestor(
          of: find.text('离线播放全部'),
          matching: find.byType(DefaultTextStyle),
        ).first,
      );
      // 对比默认的纯白强调色：content 应该是黑字，而不是白字。
      expect(style.style.color, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(style.style.color, isNot(Colors.white));
    });

    testWidgets('使用 BouncingScrollPhysics；加载中是 CupertinoActivityIndicator',
        (tester) async {
      // 故意让 onScan 永远不返回，抓取加载态。
      await tester.pumpWidget(
        host(
          DownloadedLibraryPage(
            store: DownloadedLibraryStore(),
            state: AppState(),
            onClose: () {},
            onPlayTracks: (entries, at) async {},
            onScan: () => Completer<VerifiedDownloads>().future,
          ),
          dark: true,
        ),
      );
      await tester.pump();

      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final indicator = tester.widget<CupertinoActivityIndicator>(
        find.byType(CupertinoActivityIndicator),
      );
      expect(indicator.radius, 12);

      final scroll = find.byType(CustomScrollView);
      expect(scroll, findsOneWidget);
      expect(
        tester.widget<CustomScrollView>(scroll).physics,
        isA<BouncingScrollPhysics>(),
      );
    });

    testWidgets('固定种子 shuffle 与 shuffledEntries 一致且从 0 起播',
        (tester) async {
      // 加第三首确保固定种子产生真正的置换（两首歌有 50% 概率是原序）。
      final entries = <DownloadedEntry>[
        ...sampleEntries(),
        DownloadedEntry(
          bookId: 'w:2',
          rid: 'w:2',
          title: '七里香',
          artist: '周杰伦',
          album: '七里香',
          sizeBytes: 1024 * 1024,
          downloadedAtMs: 3,
          isMusic: true,
        ),
      ];
      final shuffled = shuffledEntries(entries, random: Random(42));
      expect(shuffled, isNot(entries));
      expect(shuffled, isA<List<DownloadedEntry>>());
      expect(shuffled.length, entries.length);
      expect(shuffled.map((e) => e.key).toSet(),
          entries.map((e) => e.key).toSet());

      DownloadedEntry? played;
      await tester.pumpWidget(
        host(
          DownloadedLibraryPage(
            store: DownloadedLibraryStore(),
            state: AppState(),
            onClose: () {},
            onPlayTracks: (list, at) async {
              played = list[at];
              expect(at, 0);
            },
            onScan: () async => VerifiedDownloads(entries, 1024 * 1024 * 2),
            shuffleRandom: Random(42),
          ),
        ),
      );
      for (var i = 0; i < 10 && find.text('晴天').evaluate().isEmpty; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('downloaded-shuffle')));
      await tester.pumpAndSettle();
      expect(played?.key, shuffled.first.key);
    });
  });

  // ── 2. LocalMusicPage ─────────────────────────────────────────────────────
  group('LocalMusicPage 升级', () {
    List<LocalTrack> sampleTracks() => <LocalTrack>[
          LocalTrack(
            id: '1',
            uri: '/music/晴天.mp3',
            title: '晴天',
            artist: '周杰伦',
            album: '叶惠美',
            durationSec: 269,
          ),
          LocalTrack(
            id: '2',
            uri: '/music/漠河舞厅.mp3',
            title: '漠河舞厅',
            artist: '柳爽',
            album: '漠河舞厅',
            durationSec: 251,
          ),
          LocalTrack(
            id: '3',
            uri: '/music/稻香.mp3',
            title: '稻香',
            artist: '周杰伦',
            album: '魔杰座',
            durationSec: 223,
          ),
        ];

    Future<void> pumpLocal(
      WidgetTester tester, {
      bool dark = false,
      Color? accentSeed,
      List<LocalTrack>? tracks,
      Future<void> Function(List<LocalTrack>, int)? onPlayTracks,
    }) async {
      final data = tracks ?? sampleTracks();
      final prefs = await SharedPreferences.getInstance();
      final store = LocalMusicStore(
        backend: _FakeBackend(LocalScanResult(tracks: data)),
        preferences: prefs,
      );
      // 用 importFiles 直接把曲目喂进 store（不碰平台通道）。
      await store.importFiles(data);
      await tester.pumpWidget(
        host(
          LocalMusicPage(
            store: store,
            state: AppState(),
            onClose: () {},
            onPlayTracks: onPlayTracks ?? (tracks, at) async {},
          ),
          dark: dark,
          accentSeed: accentSeed,
        ),
      );
      for (var i = 0; i < 10 && find.text('晴天').evaluate().isEmpty; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('搜索 0 命中：搜索框仍在、filter-empty 出现而非空态、清空后恢复',
        (tester) async {
      await pumpLocal(tester);

      final search = find.byKey(const ValueKey<String>('local-music-search'));
      expect(search, findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);

      await tester.enterText(search, '不存在的本地歌曲');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('local-music-search')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-music-filter-empty')),
        findsOneWidget,
      );
      expect(find.text('没有找到匹配的本地歌曲'), findsOneWidget);
      expect(find.text('未扫描到本地歌曲'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-filter-clear')),
      );
      await tester.pumpAndSettle();
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('漠河舞厅'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('local-music-filter-empty')),
        findsNothing,
      );
    });

    testWidgets('真·空态（store 无曲目）仍显示「未扫描到本地歌曲」', (tester) async {
      await pumpLocal(tester, tracks: const <LocalTrack>[]);
      expect(find.text('未扫描到本地歌曲'), findsOneWidget);
      expect(find.text('没有找到匹配的本地歌曲'), findsNothing);
      expect(find.byKey(const ValueKey<String>('local-music-search')),
          findsNothing);
    });

    testWidgets('搜索框内 clear 按钮输入后出现并清空', (tester) async {
      await pumpLocal(tester);
      expect(find.byKey(const ValueKey<String>('local-music-search-clear')),
          findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey<String>('local-music-search')),
        '漠河',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('local-music-search-clear')),
          findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-search-clear')),
      );
      await tester.pumpAndSettle();
      expect(find.text('晴天'), findsOneWidget);
    });

    testWidgets('深色模式「播放」按钮字色 = MeiloAccent.content(accent)',
        (tester) async {
      await pumpLocal(tester, dark: true);

      final FilledButton button = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('local-播放')),
      );
      final Color? fg = button.style?.foregroundColor?.resolve(
        const <WidgetState>{},
      );
      expect(fg, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(fg, isNot(Colors.white));

      final Text label = tester.widget<Text>(find.text('播放'));
      expect(label.style?.color, isNot(Colors.white));
    });

    testWidgets('深色模式空态「扫描本机音乐」字色 = MeiloAccent.content(accent)',
        (tester) async {
      await pumpLocal(tester, dark: true, tracks: const <LocalTrack>[]);

      final FilledButton button = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('local-music-empty-scan')),
      );
      final Color? fg = button.style?.foregroundColor?.resolve(
        const <WidgetState>{},
      );
      expect(fg, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(fg, isNot(Colors.white));

      final Text label = tester.widget<Text>(find.text('扫描本机音乐'));
      expect(label.style?.color, isNot(Colors.white));
    });

    test('shuffledLocalTracks 固定种子产出真置换且保持元素集合', () {
      final tracks = sampleTracks();
      final rngA = Random(7);
      final rngB = Random(7);
      final a = shuffledLocalTracks(tracks, random: rngA);
      final b = shuffledLocalTracks(tracks, random: rngB);
      expect(a, b, reason: '同一种子必须可复现');
      expect(a.length, tracks.length);
      expect(a.map((t) => t.id).toSet(), tracks.map((t) => t.id).toSet());
      // 3 首歌用种子 7，几乎不可能恰好还是原顺序 —— 验证「真打乱」。
      expect(a.map((t) => t.id), isNot(tracks.map((t) => t.id)));
      // 原列表不变。
      expect(tracks.map((t) => t.id), <String>['1', '2', '3']);
    });

    testWidgets('点「随机播放」从 index 0 起播打乱后的列表', (tester) async {
      final tracks = sampleTracks();
      List<LocalTrack>? playedList;
      int? playedAt;
      await pumpLocal(
        tester,
        tracks: tracks,
        onPlayTracks: (list, at) async {
          playedList = list;
          playedAt = at;
        },
      );

      await tester.tap(find.text('随机播放'));
      await tester.pumpAndSettle();
      expect(playedAt, 0);
      expect(playedList, isNotNull);
      expect(playedList!.length, tracks.length);
      expect(playedList!.map((t) => t.id).toSet(),
          tracks.map((t) => t.id).toSet());
    });

    testWidgets('使用 BouncingScrollPhysics', (tester) async {
      await pumpLocal(tester);
      final scroll = find.byType(CustomScrollView);
      expect(scroll, findsOneWidget);
      expect(
        tester.widget<CustomScrollView>(scroll).physics,
        isA<BouncingScrollPhysics>(),
      );
    });
  });

  // ── 3. ReplayPage ─────────────────────────────────────────────────────────
  group('ReplayPage 升级', () {
    final now = DateTime.parse('2026-02-15T12:00:00.000');

    ListeningEvent event(String id) => ListeningEvent(
          bookId: id,
          title: '晴天',
          artist: '周杰伦',
          cover: '',
          seconds: 5400,
          atMs: now.millisecondsSinceEpoch,
        );

    Future<void> pumpReplay(
      WidgetTester tester, {
      bool dark = false,
      Color? accentSeed,
    }) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _FakeStatsStore(<ListeningEvent>[event('w:1')]);
      await tester.pumpWidget(
        host(
          ReplayPage(
            state: AppState(),
            store: store,
            now: now,
            onClose: () {},
          ),
          dark: dark,
          accentSeed: accentSeed,
        ),
      );
      for (var i = 0; i < 10 && find.text('1.5 小时').evaluate().isEmpty; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('深色默认白强调色：Hero 顶梯度低亮度，绝不白底白字', (tester) async {
      await pumpReplay(tester, dark: true);

      final hero = find.byKey(const ValueKey<String>('replay-hero-gradient'));
      expect(hero, findsOneWidget);
      final Container card = tester.widget<Container>(hero);
      final BoxDecoration decoration = card.decoration! as BoxDecoration;
      final LinearGradient gradient = decoration.gradient! as LinearGradient;
      final Color top = gradient.colors.first;
      expect(top.computeLuminance(), lessThanOrEqualTo(0.35));
      // 与白色正文要有足够对比度（WCAG >= 4.5）。
      final double lum = top.computeLuminance();
      final double contrast = (1.0 + 0.05) / (lum + 0.05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    });

    testWidgets('自定义亮色强调色（深/浅）下 Hero 顶梯度仍低亮度', (tester) async {
      // 深色 + 亮黄色种子： folklore 里 accent 可能很亮，必须回落到绯红-梅。
      await pumpReplay(
        tester,
        dark: true,
        accentSeed: const Color(0xFFFFEB3B),
      );
      final Container card = tester.widget<Container>(
        find.byKey(const ValueKey<String>('replay-hero-gradient')),
      );
      final LinearGradient gradient =
          (card.decoration! as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors.first.computeLuminance(), lessThanOrEqualTo(0.35));
    });

    testWidgets('「复制音乐回忆战报」字色 = MeiloAccent.content(accent)（深色白强调）',
        (tester) async {
      await pumpReplay(tester, dark: true);

      final FilledButton button = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('replay-copy-btn')),
      );
      final Color? fg = button.style?.foregroundColor?.resolve(
        const <WidgetState>{},
      );
      expect(fg, MeiloAccent.content(MeiloAccent.darkSeed));
      expect(fg, isNot(Colors.white));
    });

    testWidgets('浅色亮黄强调色：复制按钮字色严格等于 MeiloAccent.content(accent)',
        (tester) async {
      const yellow = Color(0xFFFFEB3B);
      await pumpReplay(tester, dark: false, accentSeed: yellow);

      final FilledButton button = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('replay-copy-btn')),
      );
      final Color? fg = button.style?.foregroundColor?.resolve(
        const <WidgetState>{},
      );
      // MeiloAccent.forSeed 会把亮黄压暗以满足白底对比度，content 随之变成白字。
      // 这里只钉住「按钮字色 = MeiloAccent.content(accent)」这条契约。
      final Color accent = MeiloAccent.resolve(yellow, isDark: false);
      expect(fg, MeiloAccent.content(accent));
    });

    testWidgets('使用 BouncingScrollPhysics', (tester) async {
      await pumpReplay(tester);
      final scroll = find.byType(CustomScrollView);
      expect(scroll, findsOneWidget);
      expect(
        tester.widget<CustomScrollView>(scroll).physics,
        isA<BouncingScrollPhysics>(),
      );
    });
  });
}

class _FakeBackend implements LocalMusicBackend {
  const _FakeBackend(this.result);

  final LocalScanResult result;

  @override
  Future<LocalScanResult> scanMediaStore() async => result;

  @override
  Future<List<LocalTrack>> scanDirectory(String path) async => result.tracks;
}

class _FakeStatsStore extends ListeningStatsStore {
  _FakeStatsStore(this._events);

  final List<ListeningEvent> _events;

  @override
  Future<List<ListeningEvent>> load() async => _events;
}
