import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/library_playlist.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('同一作者的 QQ 歌单独立收藏、置顶和取消', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    MusicPlaylist pl(int id, String name) => MusicPlaylist(
      id: id,
      mid: 'creator-xyz',
      name: name,
      source: MusicPlatform.qq,
      trackCount: 0,
    );
    Widget page(MusicPlaylist playlist) => MaterialApp(
      home: ModeScope(
        controller: ModeController(),
        child: MusicPlaylistPage(
          playlist: playlist,
          state: state,
          onOpenBook: (_) async {},
          onClose: () {},
          fetcher: (_) async => const <MusicSong>[],
        ),
      ),
    );

    await tester.pumpWidget(page(pl(111, 'QQ歌单 111')));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playlist-favorite')));
    await tester.pumpAndSettle();
    final afterFirst = await LibraryStore.load();
    expect(afterFirst.single.id, '111');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(page(pl(222, 'QQ歌单 222')));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playlist-favorite')));
    await tester.pumpAndSettle();
    final afterSecond = await LibraryStore.load();
    expect(afterSecond.map((e) => e.id), unorderedEquals(['111', '222']));
    final saved = afterSecond.firstWhere((e) => e.id == '222');
    final pin = LibraryPin.fromJson(LibraryPin.ofEntry(saved).toJson())!;
    final restored = playlistFromEntry(pin.toEntry()!);
    expect(restored.id, 222);
    expect(restored.mid, 'creator-xyz');
    expect(restored.source, MusicPlatform.qq);
    await tester.tap(find.byKey(const ValueKey('playlist-favorite')));
    await tester.pumpAndSettle();
    expect((await LibraryStore.load()).single.id, '111');
    await tester.pump(const Duration(seconds: 3));
  });

  test('榜单与普通歌单同号仍能区分，旧专辑的 mid 继续有效', () {
    final chart = playlistEntry(
      const MusicPlaylist(
        id: 12,
        name: '榜单',
        kind: 'toplist',
        source: MusicPlatform.qq,
      ),
    );
    final normal = playlistEntry(
      const MusicPlaylist(id: 12, name: '歌单', source: MusicPlatform.qq),
    );
    expect(chart.key, isNot(normal.key));
    expect(
      playlistFromEntry(LibraryEntry.fromJson(chart.toJson())!).isToplist,
      isTrue,
    );
    final old = LibraryEntry.fromJson({
      'kind': 'album',
      'source': 'qq',
      'id': 'abc12',
      'name': 'QQ album',
    });
    expect(playlistFromEntry(old!).mid, 'abc12');
  });
}
