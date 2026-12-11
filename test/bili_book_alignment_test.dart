/// Task 33：B 站与听书全链路对齐的回归锁。
///
/// 六件事一次锁住：标题清洗、通知栏单 P 去重、B 站搜索时长、迷你条 B 站歌词、
/// 库内搜索纳入 B 站/听书、B 站筛选项的加载文案。全部走纯函数或注入假链，
/// 不需要联网，也不碰 Android 通道。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/bili_catalog.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/fav_store.dart';
import 'package:gt_listen/library_search.dart';
import 'package:gt_listen/library_store.dart';
import 'package:gt_listen/local_music.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:gt_listen/ui/mini_lyric.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(clearLyricFallbackCache);

  group('cleanBiliTitle', () {
    test('剥画质标签、取书名号里的歌名', () {
      expect(
        cleanBiliTitle('【Hi-Res】《晴天》现场版 MV'),
        '晴天',
      );
      expect(
        cleanBiliTitle('【4K 60帧】｜《发如雪》- 周杰伦 -“现场”'),
        '发如雪',
      );
    });

    test('没有书名号时取竖线前的第一段，并去掉引号', () {
      expect(cleanBiliTitle('晴天 现场版 | UP主名字'), '晴天 现场版');
      expect(cleanBiliTitle('“晴天”现场'), '晴天 现场');
    });
  });

  group('notifySubtitleOf', () {
    test('单 P B 站：回目标题与书名相同，副标题不重复书名', () {
      expect(
        notifySubtitleOf(
          rid: 'bili:BV1xx:123',
          episodeTitle: '晴天',
          bookTitle: '晴天',
          bookArtist: '周杰伦',
        ),
        '周杰伦',
      );
    });

    test('多 P / 多集书：回目标题不同，副标题仍是书名', () {
      expect(
        notifySubtitleOf(
          rid: 'bili:BV1xx:456',
          episodeTitle: '第二集',
          bookTitle: '晴天合集',
          bookArtist: '某个 UP',
        ),
        '晴天合集',
      );
    });

    test('调用入口 notifyLineOf 也把回目标题传下去', () {
      final line = notifyLineOf(
        rid: 'bili:BV1xx:123',
        episodeTitle: '晴天',
        bookTitle: '晴天',
        bookArtist: '周杰伦',
      );
      expect(line.title, '晴天');
      expect(line.subtitle, '周杰伦');
    });
  });

  group('BiliCatalog.parseVideoItem', () {
    test('把搜索接口里的 duration 填进 RemoteBook.trackSeconds', () {
      final book = BiliCatalog.parseVideoItem({
        'bvid': 'BV1yy411c7mE',
        'title': 'Adele - Hello (Official Music Video)',
        'author': 'AdeleVEVO',
        'pic': '//i0.hdslb.com/bfs/archive/hello.jpg',
        'play': 98765432,
        'duration': '06:06',
      });
      expect(book, isNotNull);
      expect(book!.trackSeconds, 366);
    });

    test('parseSearchItem 同样带走时长', () {
      final book = BiliCatalog.parseSearchItem({
        'bvid': 'BV1xx411c7mD',
        'title': '单田芳评书白眉大侠',
        'author': '评书小站',
        'pic': '//i0.hdslb.com/bfs/archive/x.jpg',
        'description': '评书连播',
        'play': 123456,
        'duration': '24:05',
        'typeid': '21',
        'tag': '评书,单田芳',
      }, keyword: '白眉大侠');
      expect(book, isNotNull);
      expect(book!.trackSeconds, 24 * 60 + 5);
    });
  });

  group('MiniLyricLine + bili rid', () {
    final lrc = LyricParser.parse('[00:01.00]晴天歌词\n[00:10.00]第二句');

    testWidgets('bili: rid 也走兜底链，并按清洗后的歌名取词', (tester) async {
      final titles = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: MiniLyricLine(
                rid: 'bili:BV1xx:123',
                title: '【Hi-Res】《晴天》现场版 MV',
                artist: '',
                position: const Duration(seconds: 11),
                duration: const Duration(seconds: 200),
                fallback: '某个 UP',
                style: const TextStyle(fontSize: 11, color: Colors.black),
                chain: <LyricFetcher>[
                  _RecordingFetcher(lrc, titles),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(titles, contains('晴天'));
      expect(find.text('第二句'), findsOneWidget);
      expect(find.text('某个 UP'), findsNothing);
    });
  });

  group('LibrarySearchEngine', () {
    test('音乐库范围能搜到收藏的 B 站视频与有声书', () {
      final state = AppState();
      final bili = BookAudio(
        id: 'vBV1xx411c7mD',
        albumId: 0,
        title: '晴天现场版',
        artist: '某个 UP',
        total: 1,
        cover: '',
        palette: null,
        episodes: const <Episode>[],
      );
      final audioBook = BookAudio(
        id: 'e123',
        albumId: 0,
        title: '白眉大侠',
        artist: '单田芳',
        total: 300,
        cover: '',
        palette: null,
        episodes: const <Episode>[],
      );
      state.db[bili.id] = bili;
      state.db[audioBook.id] = audioBook;
      state.favs
        ..add(bili.id)
        ..add(audioBook.id);
      state.favMetas[bili.id] = FavMeta(
        id: bili.id,
        sourceId: RemoteBook.bili,
        remoteId: 'BV1xx411c7mD',
        title: bili.title,
        artist: bili.artist,
        cover: '',
        total: 1,
        atMillis: 2,
      );
      state.favMetas[audioBook.id] = FavMeta(
        id: audioBook.id,
        sourceId: RemoteBook.echo,
        remoteId: '123',
        title: audioBook.title,
        artist: audioBook.artist,
        cover: '',
        total: 300,
        atMillis: 1,
      );

      const engine = LibrarySearchEngine();
      final biliHits = engine.search(
        '晴天',
        state: state,
        localTracks: const <LocalTrack>[],
        customPlaylists: const <CustomPlaylist>[],
        libraryEntries: const <LibraryEntry>[],
      );
      expect(biliHits.songs.map((b) => b.id), contains(bili.id));
      final bookHits = engine.search(
        '白眉大侠',
        state: state,
        localTracks: const <LocalTrack>[],
        customPlaylists: const <CustomPlaylist>[],
        libraryEntries: const <LibraryEntry>[],
      );
      expect(bookHits.songs.map((b) => b.id), contains(audioBook.id));
    });
  });

  group('MusicSearchView loading', () {
    testWidgets('B 站筛选下加载态不出现「0 家源站」', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        CustomPlaylistStore.prefsKey: <String>[],
        LibraryStore.prefsKey: <String>[],
        LocalMusicStore.prefsKey: <String>[],
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: MusicSearchView(
              state: AppState(),
              onOpenBook: (_) async {},
              onOpenPlaylist: (_) {},
              onClose: () {},
              // B 站药丸只有注入搜索器时才出现，这里给一个永不回包的假搜索器。
              biliSearcher: (keyword, order) async {
                // 永不返回：让 B 站段停在加载态，稳定看到加载文案。
                return await Completer<List<RemoteBook>>().future;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // 通过来源选择药丸切换到 B 站：走独立的 biliLoading，不再说「0 家源站」。
      await tester.enterText(find.byType(EditableText), '晴朗');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('search-source-picker')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const ValueKey('search-source-option-B站')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final state = tester.state<MusicSearchViewState>(
        find.byType(MusicSearchView),
      );
      expect(state.loadingLabel, '正在查哔哩哔哩…');
      expect(state.loadingLabel, isNot(contains('0 家源站')));
    });
  });
}

class _RecordingFetcher implements LyricFetcher {
  const _RecordingFetcher(this.lrc, this.titles);

  final Lrc lrc;
  final List<String> titles;

  @override
  String get name => 'recording';

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    titles.add(q.title);
    return lrc;
  }
}
