import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_library_page.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 「最近播放」不再只认网易云：B 站 / 有声书 / 各平台歌曲只要播放过都进来。
const _song = MusicSong(id: 1, name: '漠河舞厅', artist: '柳爽', seconds: 221);

BookAudio _audiobook() => const BookAudio(
  id: '580137',
  albumId: 101176,
  title: '白眉大侠',
  artist: '单田芳',
  total: 2,
  cover: '',
  palette: null,
  episodes: <Episode>[
    Episode(index: 1, rid: '580137:1', name: '第一回', duration: 1500),
  ],
);

Widget _host(
  AppState state, {
  required Future<void> Function(String) onOpenBook,
}) {
  return LiquidGlassWidgets.wrap(
    theme: const GlassThemeData(
      light: GlassThemeVariant.minimal,
      dark: GlassThemeVariant.minimal,
    ),
    child: MaterialApp(
      home: MusicListPage(
        request: const MusicListRequest(MusicListKind.recent),
        state: state,
        onOpenBook: onOpenBook,
        onOpenPlaylist: null,
        onClose: () {},
      ),
    ),
  );
}

void main() {
  testWidgets('最近播放收全部来源：有声书与各平台歌曲都在，点行能打开', (tester) async {
    final state = AppState();
    final song = musicBook(_song);
    final audiobook = _audiobook();
    state.adoptRemote(song);
    state.adoptRemote(audiobook);
    final now = DateTime.now().millisecondsSinceEpoch;
    state.history.addAll(<HistoryEntry>[
      HistoryEntry(
        id: audiobook.id,
        sourceId: 'kuwo',
        remoteId: '580137',
        title: '白眉大侠',
        artist: '单田芳',
        cover: '',
        total: 2,
        ep: 2,
        atMillis: now,
      ),
      HistoryEntry(
        id: song.id,
        sourceId: 'netease',
        remoteId: '1',
        title: '漠河舞厅',
        artist: '柳爽',
        cover: '',
        total: 1,
        ep: 1,
        atMillis: now,
      ),
    ]);

    String? opened;
    await tester.pumpWidget(
      _host(state, onOpenBook: (id) async => opened = id),
    );
    await tester.pump();

    expect(find.text('白眉大侠'), findsOneWidget);
    expect(find.text('漠河舞厅'), findsOneWidget);

    await tester.tap(find.text('白眉大侠'));
    await tester.pump();
    expect(opened, audiobook.id);
  });
}
