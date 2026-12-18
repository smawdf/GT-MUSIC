/// Task 26：歌单 / 专辑 / 歌手详情页的即刻头图骨架屏。
///
/// 请求用 Completer 挡住，首帧就该看到已知标题与静态骨架，绝不能有转圈；
/// 放行后只 pump 两帧就应换成真实曲目行（loaded 态自己有一次性进场动效，
/// 这里不调用 pumpAndSettle，也不 dispose 播放器）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/album_detail.dart';
import 'package:gt_listen/artist_detail.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/album_page.dart';
import 'package:gt_listen/ui/artist_page.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:gt_listen/ui/playlist_header.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _skeletonKey = ValueKey('detail-loading-skeleton');

const _songs = <MusicSong>[
  MusicSong(id: 1, name: '骨架之后的第一首', artist: '歌手甲', seconds: 200),
  MusicSong(id: 2, name: '骨架之后的第二首', artist: '歌手乙', seconds: 230),
];

final _playlist = MusicPlaylist(
  id: 26,
  name: '加载中的歌单',
  cover: '',
  trackCount: 2,
  source: MusicPlatform.netease,
  kind: 'album',
);

final _row = MusicSearchRow(
  kind: MusicSearchKind.artist,
  source: MusicSearchSource.netease,
  id: '26',
  title: '加载中的歌手',
  subtitle: '别名 · 网易云',
);

class _BlockingAlbum extends AlbumDetailService {
  _BlockingAlbum(this.gate);
  final Completer<AlbumDetail> gate;

  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) =>
      gate.future;
}

class _BlockingArtist extends ArtistDetailService {
  _BlockingArtist(this.gate);
  final Completer<ArtistDetail> gate;

  @override
  Future<ArtistDetail> load(MusicSearchRow row) => gate.future;

  @override
  Future<List<MusicSong>> more(
    ArtistProfile profile, {
    required int offset,
  }) async => const <MusicSong>[];

  @override
  Future<List<ArtistAlbum>> moreAlbums(
    ArtistProfile profile, {
    required int offset,
  }) async => const <ArtistAlbum>[];
}

class _ThrowingAlbum extends AlbumDetailService {
  @override
  Future<AlbumDetail> load(MusicPlaylist playlist, {bool force = false}) async {
    throw Exception('断网');
  }
}

Future<void> _twoFrames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(900, 2000);
    view.devicePixelRatio = 1.0;
    addTearDown(view.reset);
  });

  testWidgets('歌单：请求阻塞时显示即刻头图骨架，完成后两帧换成曲目行', (tester) async {
    final gate = Completer<List<MusicSong>>();
    await tester.pumpWidget(
      MaterialApp(
        home: MusicPlaylistPage(
          playlist: _playlist,
          state: AppState(),
          onOpenBook: (_) async {},
          onClose: () {},
          fetcher: (_) => gate.future,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(_skeletonKey), findsOneWidget);
    expect(find.text('加载中的歌单'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final cover = find.byType(PlaylistDetailCover);
    final placeholder = tester.getRect(cover);
    expect(placeholder.width, 300);

    gate.complete(_songs);
    await _twoFrames(tester);

    expect(find.byKey(_skeletonKey), findsNothing);
    expect(find.text('骨架之后的第一首'), findsOneWidget);
    expect(find.text('骨架之后的第二首'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getRect(cover), placeholder);
  });

  testWidgets('专辑：请求阻塞时显示即刻头图骨架，完成后两帧换成曲目行', (tester) async {
    final gate = Completer<AlbumDetail>();
    final detail = AlbumDetail(
      profile: AlbumProfile(
        id: '26',
        source: MusicPlatform.netease,
        name: _playlist.name,
        trackCount: 2,
      ),
      songs: _songs,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumPage(
          playlist: _playlist,
          state: AppState(),
          onOpenBook: (_) async {},
          onClose: () {},
          service: _BlockingAlbum(gate),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(_skeletonKey), findsOneWidget);
    expect(find.text('加载中的歌单'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    gate.complete(detail);
    await _twoFrames(tester);

    expect(find.byKey(_skeletonKey), findsNothing);
    expect(find.text('骨架之后的第一首'), findsOneWidget);
    expect(find.text('骨架之后的第二首'), findsOneWidget);
  });

  testWidgets('歌手：头图贴屏顶且即刻可见，完成后两帧换成曲目行', (tester) async {
    final gate = Completer<ArtistDetail>();
    final detail = ArtistDetail(
      profile: ArtistProfile(
        id: '26',
        source: MusicSearchSource.netease,
        name: _row.title,
        songCount: 2,
      ),
      songs: _songs,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ArtistPage(
          row: _row,
          state: AppState(),
          onOpenBook: (_) async {},
          onOpenPlaylist: (_) {},
          onClose: () {},
          service: _BlockingArtist(gate),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(_skeletonKey), findsOneWidget);
    // 已知标题立即可见（顶栏也有一份同名，只断言至少有骨架这一处）。
    expect(find.text('加载中的歌手'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    gate.complete(detail);
    await _twoFrames(tester);

    expect(find.byKey(_skeletonKey), findsNothing);
    expect(find.text('骨架之后的第一首'), findsOneWidget);
    expect(find.text('骨架之后的第二首'), findsOneWidget);
  });

  testWidgets('错误态：骨架消失，显示重试按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumPage(
          playlist: _playlist,
          state: AppState(),
          onOpenBook: (_) async {},
          onClose: () {},
          service: _ThrowingAlbum(),
        ),
      ),
    );
    await _twoFrames(tester);

    expect(find.byKey(_skeletonKey), findsNothing);
    expect(find.text('取专辑资料失败，稍后再试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
