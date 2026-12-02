import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/custom_playlist_page.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _song = MusicSong(
  id: 12,
  name: '晴天',
  artist: '周杰伦',
  album: '叶惠美',
  seconds: 269,
  source: MusicPlatform.netease,
  rid: 'wy:12',
);

const _otherSong = MusicSong(
  id: 34,
  name: '七里香',
  artist: '周杰伦',
  seconds: 299,
  source: MusicPlatform.netease,
  rid: 'wy:34',
);

final _eqFinder = find.byKey(const ValueKey<String>('active-equalizer-bars'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('isActiveMusicTrack', () {
    test('没有正在播放的书时恒为 false', () {
      final state = AppState();
      expect(
        isActiveMusicTrack(state, bookId: musicBook(_song).id),
        isFalse,
      );
      expect(isActiveMusicTrack(state, song: _song), isFalse);
    });

    test('按 bookId 正反匹配', () {
      final state = AppState()
        ..bookId = musicBook(_song).id
        ..playing = true;
      expect(isActiveMusicTrack(state, bookId: musicBook(_song).id), isTrue);
      expect(isActiveMusicTrack(state, bookId: musicBook(_otherSong).id), isFalse);
    });

    test('按 MusicSong（musicBook(song).id 与 rid）正反匹配', () {
      final state = AppState()
        ..bookId = musicBook(_song).id
        ..playing = true;
      state.db[state.bookId] = musicBook(_song);
      expect(isActiveMusicTrack(state, song: _song), isTrue);
      expect(isActiveMusicTrack(state, song: _otherSong), isFalse);

      state.bookId = musicBook(_otherSong).id;
      expect(isActiveMusicTrack(state, song: _song), isFalse);
      expect(isActiveMusicTrack(state, song: _otherSong), isTrue);
    });
  });

  group('PlayingCoverOverlay', () {
    testWidgets('非活跃态直接返回 child，不渲染波形', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PlayingCoverOverlay(
            isActive: false,
            playing: true,
            child: SizedBox(key: ValueKey('cover'), width: 44, height: 44),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('cover')), findsOneWidget);
      expect(_eqFinder, findsNothing);
    });

    testWidgets('活跃播放态渲染 active=true 的波形', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PlayingCoverOverlay(
            isActive: true,
            playing: true,
            child: SizedBox(width: 44, height: 44),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(_eqFinder, findsOneWidget);
      expect(tester.widget<EqualizerBars>(_eqFinder).active, isTrue);
    });

    testWidgets('暂停态仍显示波形但 active=false', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PlayingCoverOverlay(
            isActive: true,
            playing: false,
            child: SizedBox(width: 44, height: 44),
          ),
        ),
      );

      expect(_eqFinder, findsOneWidget);
      expect(tester.widget<EqualizerBars>(_eqFinder).active, isFalse);
    });
  });

  testWidgets('AlbumPage：当前曲显示波形，非当前曲保留封面；暂停时 active 变 false', (
    tester,
  ) async {
    final state = AppState()
      ..bookId = musicBook(_song).id
      ..playing = true;
    final detail = AlbumDetail(
      profile: AlbumProfile(
        id: '1901',
        source: MusicPlatform.netease,
        name: '叶惠美',
        cover: '',
        trackCount: 2,
      ),
      songs: const <MusicSong>[_song, _otherSong],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AlbumPage(
          playlist: const MusicPlaylist(
            id: 1901,
            name: '叶惠美',
            source: MusicPlatform.netease,
            kind: 'album',
          ),
          state: state,
          onOpenBook: (_) async {},
          onClose: () {},
          service: _FixedAlbum(detail),
        ),
      ),
    );
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 50));

    expect(_eqFinder, findsOneWidget);
    expect(tester.widget<EqualizerBars>(_eqFinder).active, isTrue);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('album-song-row-${_song.id}')),
        matching: _eqFinder,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('album-song-row-${_otherSong.id}')),
        matching: _eqFinder,
      ),
      findsNothing,
    );

    state.playing = false;
    state.notifyListeners();
    await tester.pump();
    expect(tester.widget<EqualizerBars>(_eqFinder).active, isFalse);
  });

  testWidgets('MusicPlaylistPage：切到某首立即显示波形并高亮，切走后消失', (
    tester,
  ) async {
    final state = AppState()..playing = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ModeScope(
          controller: ModeController(),
          child: MusicPlaylistPage(
            playlist: const MusicPlaylist(id: 9, name: '深夜书房'),
            state: state,
            onOpenBook: (_) async {},
            onClose: () {},
            fetcher: (_) async => const <MusicSong>[_song, _otherSong],
          ),
        ),
      ),
    );
    await settle(tester);

    expect(_eqFinder, findsNothing);

    state.bookId = musicBook(_song).id;
    state.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_eqFinder, findsOneWidget);
    expect(tester.widget<EqualizerBars>(_eqFinder).active, isTrue);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('playlist-song-row-${_song.id}')),
        matching: _eqFinder,
      ),
      findsOneWidget,
    );

    state.bookId = musicBook(_otherSong).id;
    state.notifyListeners();
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(ValueKey('playlist-song-row-${_song.id}')),
        matching: _eqFinder,
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('playlist-song-row-${_otherSong.id}')),
        matching: _eqFinder,
      ),
      findsOneWidget,
    );
  });

  testWidgets('MusicListPage 我喜欢：切歌立即切换波形，暂停时 active=false', (
    tester,
  ) async {
    final state = AppState()..playing = true;
    await tester.pumpWidget(
      MaterialApp(
        home: MusicListPage(
          request: const MusicListRequest(
            MusicListKind.liked,
            liked: <MusicSong>[_song, _otherSong],
          ),
          state: state,
          onOpenBook: (_) async {},
          onOpenPlaylist: (_) {},
          onClose: () {},
        ),
      ),
    );
    await tester.pump();

    expect(_eqFinder, findsNothing);

    state.bookId = musicBook(_song).id;
    state.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_eqFinder, findsOneWidget);
    expect(tester.widget<EqualizerBars>(_eqFinder).active, isTrue);

    state.playing = false;
    state.notifyListeners();
    await tester.pump();
    expect(tester.widget<EqualizerBars>(_eqFinder).active, isFalse);

    state.bookId = '';
    state.notifyListeners();
    await tester.pump();
    expect(_eqFinder, findsNothing);
  });

  testWidgets('CustomPlaylistPage：当前播放曲目显示波形', (tester) async {
    final state = AppState()
      ..bookId = musicBook(_song).id
      ..playing = true;
    final playlist = await CustomPlaylistStore.create(
      '波形测试歌单',
      initialSongs: const <MusicSong>[_song],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: CustomPlaylistPage(
          playlistId: playlist.id,
          state: state,
          onOpenBook: (_) async {},
        ),
      ),
    );
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(ValueKey('custom-song-${_song.rid}')), findsOneWidget);
    expect(_eqFinder, findsOneWidget);
    expect(tester.widget<EqualizerBars>(_eqFinder).active, isTrue);
  });
}

class _FixedAlbum extends AlbumDetailService {
  _FixedAlbum(this.detail);
  final AlbumDetail detail;

  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) async =>
      detail;
}
