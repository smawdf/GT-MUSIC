import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/book_search.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/hot_words.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/book_search_surface.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/settings.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

const songA = MusicSong(
  id: 1001,
  name: 'Song A',
  artist: 'Artist A',
  seconds: 240,
);
const songB = MusicSong(
  id: 1002,
  name: 'Song B',
  artist: 'Artist B',
  seconds: 240,
);

class DelayFirstPlaybackStore extends InMemorySharedPreferencesStore {
  DelayFirstPlaybackStore({this.failFirst = false}) : super.withData({});
  final bool failFirst;
  final entered = Completer<void>();
  final release = Completer<void>();
  bool delayed = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.pb.book' && !delayed) {
      delayed = true;
      entered.complete();
      await release.future;
      if (failFirst) throw StateError('fixture write failure');
    }
    return super.setValue(valueType, key, value);
  }
}

RemoteBook remoteBook(String title) => RemoteBook(
  id: title,
  title: title,
  artist: 'Fixture',
  author: '',
  cover: '',
  desc: '',
  categoryId: '',
  sourceId: RemoteBook.bili,
);

class _BookSearchFixture extends BookSearchService {
  final pending = Completer<BookSearchHits>();
  final calls = <String>[];

  @override
  Future<BookSearchHits> search(
    String keyword, {
    List<String> dictionary = const [],
    bool includeSongs = false,
    bool includeBili = true,
  }) async {
    calls.add(keyword);
    if (keyword == 'old') return pending.future;
    return BookSearchHits(books: [remoteBook('CURRENT BOOK')]);
  }
}

BookAudio track(int id) => BookAudio(
  id: 'wy:$id',
  title: 'Track $id',
  artist: 'Fixture',
  albumId: id,
  cover: '',
  palette: CoverPalette.fallback,
  total: 1,
  episodes: [
    Episode(index: 1, rid: 'wy:$id', name: 'Track $id', duration: 240),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeJustAudioPlatform platform;
  setUp(() {
    SharedPreferences.setMockInitialValues({'set.lxSeedVersion': 999});
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (call) async => call.method == 'setActive' ? true : null,
        );
  });

  void screen(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  PlayerService serviceFor(AppState state) {
    final router = SourceRouter(
      byteProbe: (_) async => 10 << 20,
      customSpecs: [
        SourceSpec(
          id: 'fixture',
          platform: 'fixture',
          name: 'fixture',
          desc: '',
          seed: 100,
          fetch: (rid) async => 'https://mock.cdn/$rid.mp3',
        ),
      ],
    );
    final service = PlayerService(state, sources: router, audioCache: false)
      ..isMusic = (() => true)
      ..crossSourceEnabled = false;
    addTearDown(service.dispose);
    return service;
  }

  testWidgets(
    'settings back after switching tabs closes the retained subpage',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final theme = ThemeController(initialMode: ThemeMode.light);
      final mode = ModeController();
      addTearDown(theme.dispose);
      addTearDown(mode.dispose);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: ModeScope(
            controller: mode,
            child: PingshuApp(themeController: theme),
          ),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      void select(int index) =>
          tester.widget<MeiloDock>(find.byType(MeiloDock)).onSelected(index);
      select(3);
      await tester.pump();
      final playback = find.text('播放与音质');
      await Scrollable.ensureVisible(tester.element(playback), alignment: 0.5);
      await tester.pump();
      await tester.tap(playback);
      await tester.pump();
      final settingsState = tester.state<SettingsViewState>(
        find.byType(SettingsView),
      );
      expect(settingsState.hasDeepPage, isTrue);
      select(0);
      await tester.pump();
      select(3);
      await tester.pump();
      expect(tester.state(find.byType(SettingsView)), same(settingsState));
      expect(settingsState.hasDeepPage, isTrue);
      tester.widget<SettingsView>(find.byType(SettingsView)).state.queue
          .setRepeat(RepeatMode.off);
      await tester.pump();
      final modes = tester.widgetList<IosSegmented>(find.byType(IosSegmented))
          .singleWhere((widget) => widget.labels.contains('播完停'));
      expect(modes.selected, 3);
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(tester.widget<MeiloDock>(find.byType(MeiloDock)).index, 3);
      expect(settingsState.hasDeepPage, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('shell opening artist preserves the covered search page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final theme = ThemeController(initialMode: ThemeMode.light);
    final mode = ModeController();
    addTearDown(theme.dispose);
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: ModeScope(
          controller: mode,
          child: PingshuApp(themeController: theme),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.widget<MeiloDock>(find.byType(MeiloDock)).onSearch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(EditableText), 'KEEP THIS QUERY');
    final originalState = tester.state(find.byType(MusicSearchView));
    final search = tester.widget<MusicSearchView>(find.byType(MusicSearchView));
    search.onOpenArtist!(
      const MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.netease,
        id: '6452',
        title: 'Fixture artist',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final retainedSearch = find.byType(MusicSearchView, skipOffstage: false);
    expect(tester.state(retainedSearch), same(originalState));
    final field = tester.widget<EditableText>(
      find.descendant(
        of: retainedSearch,
        matching: find.byType(EditableText, skipOffstage: false),
        skipOffstage: false,
      ),
    );
    expect(field.controller.text, 'KEEP THIS QUERY');
    // 同一实体返回时保留 State，换实体时必须重载，不能留下前一页的歌曲。
    final artistState = tester.state(find.byType(ArtistPage));
    search.onOpenArtist!(
      const MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.netease,
        id: '6452',
        title: 'Same artist',
      ),
    );
    await tester.pump();
    expect(tester.state(find.byType(ArtistPage)), same(artistState));
    search.onOpenArtist!(
      const MusicSearchRow(
        kind: MusicSearchKind.artist,
        source: MusicSearchSource.netease,
        id: '9999',
        title: 'Different artist',
      ),
    );
    await tester.pump();
    expect(tester.state(find.byType(ArtistPage)), isNot(same(artistState)));
    tester.widget<ArtistPage>(find.byType(ArtistPage)).onClose();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(MusicSearchView), findsOneWidget);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'KEEP THIS QUERY',
    );
    for (final album in [false, true]) {
      final page = album
          ? find.byType(AlbumPage)
          : find.byType(MusicPlaylistPage);
      MusicPlaylist item(int id) => MusicPlaylist(
        id: id,
        name: 'Fixture $id',
        cover: '',
        source: MusicPlatform.netease,
        kind: album ? 'album' : 'playlist',
      );
      search.onOpenPlaylist(item(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final first = tester.state(page);
      search.onOpenPlaylist(item(1));
      await tester.pump();
      expect(tester.state(page), same(first));
      search.onOpenPlaylist(item(2));
      await tester.pump();
      expect(tester.state(page), isNot(same(first)));
      if (album) {
        tester.widget<AlbumPage>(page).onClose();
      } else {
        tester.widget<MusicPlaylistPage>(page).onClose();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(tester.state(retainedSearch), same(originalState));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('old search response is discarded during new query debounce', (
    tester,
  ) async {
    screen(tester);
    final pendingA = Completer<List<MusicSearchRow>>();
    final calls = <String>[];
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: MaterialApp(
          home: MusicSearchView(
            state: AppState(),
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            hotWords: HotWords(loader: () async => {}),
            rowSearcher: (kind, keyword, sources) async {
              calls.add(keyword);
              if (keyword == 'old') return pendingA.future;
              return const [
                MusicSearchRow(
                  kind: MusicSearchKind.song,
                  source: MusicSearchSource.netease,
                  id: '1002',
                  title: 'CURRENT RESULT',
                  song: songB,
                ),
              ];
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'old');
    await tester.pump(const Duration(milliseconds: 321));
    expect(calls, ['old']);
    await tester.enterText(find.byType(EditableText), 'new');
    pendingA.complete(const [
      MusicSearchRow(
        kind: MusicSearchKind.song,
        source: MusicSearchSource.netease,
        id: '1001',
        title: 'STALE OLD RESULT',
        song: songA,
      ),
    ]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'new',
    );
    expect(calls, ['old']);
    expect(find.text('STALE OLD RESULT'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(calls, ['old', 'new']);
    expect(find.text('CURRENT RESULT'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Bili old response is discarded while new input is debounced', (
    tester,
  ) async {
    screen(tester);
    final pending = Completer<List<RemoteBook>>();
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: MaterialApp(
          home: MusicSearchView(
            state: AppState(),
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            hotWords: HotWords(loader: () async => {}),
            rowSearcher: (_, _, _) async => [],
            biliSearcher: (kw, _) async =>
                kw == 'old' ? pending.future : [remoteBook('CURRENT BILI')],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'old');
    await tester.pump(const Duration(milliseconds: 321));
    await tester.enterText(find.byType(EditableText), 'new');
    pending.complete([remoteBook('STALE BILI')]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('STALE BILI'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('CURRENT BILI'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('old pagination cannot append under a new keyword', (
    tester,
  ) async {
    screen(tester);
    final pending = Completer<List<MusicSearchRow>>();
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: MaterialApp(
          home: MusicSearchView(
            state: AppState(),
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            hotWords: HotWords(loader: () async => {}),
            pagedSearcher: (_, kw, _, limit, offset) async {
              if (offset > 0) return pending.future;
              return List.generate(
                kMusicSearchLimit,
                (i) => MusicSearchRow(
                  kind: MusicSearchKind.song,
                  source: MusicSearchSource.netease,
                  id: '$kw-$i',
                  title: '$kw-$i',
                  song: songA,
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'old');
    await tester.pump(const Duration(milliseconds: 321));
    await tester.pump();
    final more = find.text('加载更多');
    await tester.ensureVisible(more);
    await tester.pump();
    await tester.tap(more);
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'new');
    pending.complete(const [
      MusicSearchRow(
        kind: MusicSearchKind.song,
        source: MusicSearchSource.netease,
        id: 'stale',
        title: 'STALE NEXT PAGE',
        song: songA,
      ),
    ]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('STALE NEXT PAGE'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('STALE NEXT PAGE'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('book search invalidates old responses before debounce fires', (
    tester,
  ) async {
    screen(tester);
    final service = _BookSearchFixture();
    final state = AppState();
    Widget host(String keyword) => MaterialApp(
      home: Scaffold(
        body: BookSearchSurface(
          keyword: keyword,
          state: state,
          onOpenBook: (_) async {},
          onPickKeyword: (_) {},
          service: service,
        ),
      ),
    );
    await tester.pumpWidget(host('old'));
    await tester.pump();
    expect(service.calls, ['old']);
    await tester.pumpWidget(host('new'));
    service.pending.complete(BookSearchHits(books: [remoteBook('STALE BOOK')]));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('STALE BOOK'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(service.calls, ['old', 'new']);
    expect(find.text('CURRENT BOOK'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'clearing chapter queue prevents removed chapter auto advance',
    () async {
      final book = BookAudio(
        id: 'wy:1',
        title: 'Chapter fixture',
        artist: '',
        albumId: 1,
        cover: '',
        palette: CoverPalette.fallback,
        total: 2,
        episodes: const [
          Episode(index: 1, rid: 'wy:1', name: 'One', duration: 240),
          Episode(index: 2, rid: 'wy:2', name: 'Two', duration: 240),
        ],
      );
      final state = AppState()
        ..adoptMany([book])
        ..bookId = book.id
        ..epIndex = 1
        ..crossFade = false
        ..preloadAhead = 0;
      state.queue.setList(const [QueueItem('wy:1', 1), QueueItem('wy:1', 2)]);
      final service = serviceFor(state);
      await service.init();
      await service.load();
      state.queue.clearUpcoming();
      expect(state.queue.items.length, 1);
      expect(state.queue.trimmedBookId, 'wy:1');
      platform.lastPlayer!.emitCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(state.epIndex, 1);
      expect(state.playing, isFalse);
      expect(state.queue.length, 1);
      await service.next();
      expect(state.epIndex, 1);
      expect(state.playing, isFalse);
    },
  );

  for (final clear in [false, true]) {
    test(
      'user ${clear ? 'clear' : 'remove'} prevents music seed refill',
      () async {
        final tracks = [track(1), track(2)];
        final state = AppState()
          ..adoptMany(tracks)
          ..bookId = 'wy:1'
          ..epIndex = 1
          ..crossFade = false
          ..preloadAhead = 0;
        state.setMusicSeed(tracks);
        state.queue.setList(const [QueueItem('wy:1', 1), QueueItem('wy:2', 1)]);
        final player = serviceFor(state);
        await player.init();
        await player.load();
        if (clear) {
          state.queue.clearUpcoming();
        } else {
          state.queue.removeAt(1);
        }
        await player.next();
        expect(state.bookId, 'wy:1');
        expect(state.queue.length, 1);
        platform.lastPlayer!.emitCompleted();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(state.bookId, 'wy:1');
        expect(state.queue.length, 1);
        expect(state.playing, isFalse);
      },
    );
  }

  test('previous respects the retained chapter after queue clear', () async {
    final state = AppState()
      ..adoptRemote(
        BookAudio(
          id: 'wy:1',
          title: 'Chapters',
          artist: '',
          albumId: 1,
          cover: '',
          palette: CoverPalette.fallback,
          total: 2,
          episodes: const [
            Episode(index: 1, rid: 'wy:1', name: 'One', duration: 240),
            Episode(index: 2, rid: 'wy:2', name: 'Two', duration: 240),
          ],
        ),
      )
      ..bookId = 'wy:1'
      ..epIndex = 2
      ..crossFade = false
      ..preloadAhead = 0;
    state.queue.setList(const [
      QueueItem('wy:1', 1),
      QueueItem('wy:1', 2),
    ], startAt: 1);
    final player = serviceFor(state);
    await player.init();
    await player.load();
    state.queue.clearUpcoming();
    await player.prev();
    expect(state.epIndex, 2);
    expect(state.queue.current, const QueueItem('wy:1', 2));
  });

  test(
    'concurrent progress saves preserve snapshots and newest book',
    () async {
      final store = DelayFirstPlaybackStore();
      SharedPreferencesStorePlatform.instance = store;
      final state = AppState()
        ..adoptMany([track(1), track(2)])
        ..bookId = 'wy:1'
        ..epIndex = 1
        ..position = const Duration(seconds: 120)
        ..playing = true
        ..crossFade = false
        ..preloadAhead = 0;
      final pending = state.savePlayback(force: true);
      await store.entered.future;
      state.bookId = 'wy:2';
      state.epIndex = 3;
      state.position = const Duration(seconds: 25);
      final newer = state.savePlayback(force: true);
      store.release.complete();
      await Future.wait([pending, newer]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pb.book'), 'wy:2');
      expect(prefs.getInt('pb.ep'), 3);
      expect(prefs.getInt('pb.pos'), 25);
      final resume = jsonDecode(prefs.getString('pb.bookResume.v1')!) as Map;
      expect(resume['wy:1']['pos'], 120);
      expect(resume['wy:2']['pos'], 25);
    },
  );

  test('a failed playback save does not block the next snapshot', () async {
    final store = DelayFirstPlaybackStore(failFirst: true);
    SharedPreferencesStorePlatform.instance = store;
    final state = AppState()
      ..bookId = 'A'
      ..epIndex = 1
      ..position = const Duration(seconds: 120);
    final first = state.savePlayback(force: true);
    await store.entered.future;
    state.bookId = 'B';
    state.position = const Duration(seconds: 30);
    final second = state.savePlayback(force: true);
    store.release.complete();
    await Future.wait([first, second]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pb.book'), 'B');
    expect(prefs.getInt('pb.pos'), 30);
  });

  test(
    'disabling auto resume clears position after an older delayed save',
    () async {
      final store = DelayFirstPlaybackStore();
      SharedPreferencesStorePlatform.instance = store;
      final state = AppState()
        ..bookId = 'A'
        ..epIndex = 1
        ..position = const Duration(seconds: 120);
      final first = state.savePlayback(force: true);
      await store.entered.future;
      state.markAutoResume(false);
      final last = state.savePlayback(force: true);
      store.release.complete();
      await Future.wait([first, last]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('pb.pos'), 0);
      expect(state.resumeOf('A')!.seconds, 120);
    },
  );
}
