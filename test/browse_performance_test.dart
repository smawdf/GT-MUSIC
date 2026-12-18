import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/core/skia_glass.dart';
import 'package:gt_listen/core/theme_controller.dart';
import 'package:gt_listen/hot_words.dart';
import 'package:gt_listen/lx_script.dart';
import 'package:gt_listen/main.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/meilo_dock.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:gt_listen/ui/settings.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_service_test.dart' show FakeJustAudioPlatform;

final _songs = List.generate(
  500,
  (i) => MusicSong(id: i + 1, name: 'Track $i', artist: 'Artist', seconds: 240),
);
const _artist = MusicSearchRow(
  kind: MusicSearchKind.artist,
  source: MusicSearchSource.netease,
  id: '1',
  title: 'Artist',
);
const _playlist = MusicPlaylist(id: 1, name: 'Collection', trackCount: 500);

class _ArtistService extends ArtistDetailService {
  _ArtistService({this.cover = ''});
  final String cover;
  @override
  Future<ArtistDetail> load(MusicSearchRow row) async => ArtistDetail(
    profile: ArtistProfile(
      id: '1',
      source: row.source,
      name: row.title,
      cover: cover,
      songCount: _songs.length,
    ),
    songs: _songs,
  );
  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) async => [];
}

class _AlbumService extends AlbumDetailService {
  @override
  Future<AlbumDetail> load(
    MusicPlaylist playlist, {
    bool force = false,
  }) async => AlbumDetail(
    profile: AlbumProfile(
      id: '1',
      source: playlist.source,
      name: playlist.name,
    ),
    songs: _songs,
  );
}

class _ReadCountingScripts extends ListBase<LxScript> {
  int reads = 0;
  @override
  int get length {
    reads++;
    return 0;
  }

  @override
  set length(int value) => throw UnsupportedError('fixture');
  @override
  LxScript operator [](int index) => throw RangeError.index(index, this);
  @override
  void operator []=(int index, LxScript value) =>
      throw UnsupportedError('fixture');
}

void main() {
  testWidgets('玻璃背景无人使用时不采样，恢复时每帧至多采样一次', (tester) async {
    final key = GlobalKey();
    late GlassBackdropFrame frame;
    Widget sampler(bool enabled) => SkiaGlassSampler(
      backgroundKey: key,
      enabled: enabled,
      child: Builder(
        builder: (context) {
          frame = SkiaGlassBackdrop.maybeOf(context)!;
          return RepaintBoundary(
            key: key,
            child: const ColoredBox(color: Colors.white),
          );
        },
      ),
    );

    await tester.pumpWidget(sampler(true));
    expect(frame.image, isNull);
    var samples = 0;
    void count() => samples++;
    frame.addListener(count);
    // 采样器不主动请求帧，模拟滚动产生的新帧。
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(milliseconds: 60));
    expect(samples, 1);
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(milliseconds: 16));
    expect(samples, 1);
    await tester.pumpWidget(sampler(false));
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(milliseconds: 100));
    expect(samples, 1);
    await tester.pumpWidget(sampler(true));
    expect(samples, 2);
    frame.removeListener(count);
    final last = frame.image;
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(milliseconds: 100));
    expect(frame.image, same(last));
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({'lx.seed.v2': true});
    JustAudioPlatform.instance = FakeJustAudioPlatform();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (call) async => call.method == 'setActive' ? true : null,
        );
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> endOfList(WidgetTester tester) async {
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    for (var i = 0; i < 4; i++) {
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
    }
  }

  for (final kind in ['playlist', 'album', 'artist']) {
    testWidgets(
      '$kind only mounts viewport rows while keeping all 500 tracks playable',
      (tester) async {
        phone(tester);
        final state = AppState();
        final opened = <String>[];
        Future<void> play(String id) async => opened.add(id);
        final page = switch (kind) {
          'album' => AlbumPage(
            playlist: _playlist,
            state: state,
            onOpenBook: play,
            onClose: () {},
            service: _AlbumService(),
          ),
          'artist' => ArtistPage(
            row: _artist,
            state: state,
            onOpenBook: play,
            onOpenPlaylist: (_) {},
            onClose: () {},
            service: _ArtistService(),
          ),
          _ => MusicPlaylistPage(
            playlist: _playlist,
            state: state,
            onOpenBook: play,
            onClose: () {},
            fetcher: (_) async => _songs,
          ),
        };
        await tester.pumpWidget(MaterialApp(home: page));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final mountedRows = find.byType(IosListRow).evaluate().length;
        debugPrint('PERF $kind: $mountedRows mounted rows for 500 tracks');
        expect(mountedRows, lessThan(40));
        expect(find.text('Track 499'), findsNothing);
        await endOfList(tester);
        expect(find.text('Track 499'), findsOneWidget);
        expect(find.byType(IosListRow).evaluate().length, lessThan(40));
        await tester.tap(find.text('Track 499'));
        await tester.pump();
        expect(opened, ['w500']);
        expect(state.queue.length, 500);
        expect(state.queue.current?.bookId, 'w500');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('search mounts visible rows instead of all 500 results', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: MaterialApp(
          home: MusicSearchView(
            state: AppState(),
            onOpenBook: (_) async {},
            onOpenPlaylist: (_) {},
            onClose: () {},
            hotWords: HotWords(loader: () async => {}),
            rowSearcher: (_, _, _) async => [
              for (final song in _songs)
                MusicSearchRow(
                  kind: MusicSearchKind.song,
                  source: MusicSearchSource.netease,
                  id: '${song.id}',
                  title: song.name,
                  song: song,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'fixture');
    await tester.pump(const Duration(milliseconds: 321));
    await tester.pump();
    final mountedRows = find.byType(IosListRow).evaluate().length;
    debugPrint('PERF search: $mountedRows mounted rows for 500 results');
    expect(mountedRows, lessThan(40));
    expect(find.text('Track 499'), findsNothing);
    await endOfList(tester);
    expect(find.text('Track 499'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('artist image subtree stays cached during idle motion', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: ArtistPage(
          row: _artist,
          state: AppState(),
          onOpenBook: (_) async {},
          onOpenPlaylist: (_) {},
          onClose: () {},
          service: _ArtistService(cover: 'https://fixture.invalid/artist.jpg'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    var imageBuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      if (element.widget is CoverArt) imageBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    debugPrint(
      'PERF artist image: $imageBuilds subtree rebuilds across 10 frames',
    );
    expect(imageBuilds, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('playback ticks do not recopy shell audio script configuration', (
    tester,
  ) async {
    phone(tester);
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
    tester.widget<MeiloDock>(find.byType(MeiloDock)).onSelected(3);
    await tester.pump();
    final state = tester.widget<SettingsView>(find.byType(SettingsView)).state;
    final scripts = _ReadCountingScripts();
    state.lxScripts = scripts;
    state.markProgress(
      const Duration(seconds: 1),
      const Duration(seconds: 240),
    );
    expect(scripts.reads, greaterThan(0));
    scripts.reads = 0;
    for (var i = 2; i <= 11; i++) {
      state.markProgress(Duration(seconds: i), const Duration(seconds: 240));
    }
    debugPrint(
      'PERF shell config: ${scripts.reads} list reads across 10 playback ticks',
    );
    expect(scripts.reads, 0);
    state.notifyListeners();
    expect(scripts.reads, greaterThan(0), reason: 'configuration edits must still synchronize');
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'lazy grouped rows preserve card pixels, corners and separators',
    (tester) async {
      const boundaryKey = ValueKey('group-pixels');
      Widget row(int index) => SizedBox(
        height: 60,
        child: ColoredBox(
          color: [Colors.red, Colors.green, Colors.blue][index],
        ),
      );
      Future<Uint8List> pixels(bool lazy, int count) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: CustomScrollView(
                    slivers: [
                      lazy
                          ? IosGroupedSliver(
                              itemCount: count,
                              itemBuilder: (_, index) => row(index),
                            )
                          : SliverToBoxAdapter(
                              child: IosGroupedCard(
                                children: [
                                  for (var i = 0; i < count; i++) row(i),
                                ],
                              ),
                            ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundaryKey),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          return Uint8List.fromList(data!.buffer.asUint8List());
        }))!;
      }

      for (final count in [0, 1, 3]) {
        final eager = await pixels(false, count);
        final lazy = await pixels(true, count);
        expect(
          listEquals(eager, lazy),
          isTrue,
          reason: '$count rows should keep identical pixels',
        );
      }
    },
  );
}
