import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_search_rows.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/ui/music_search_view.dart';
import 'package:gt_listen/ui/toast.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 搜索页的「下一层」：专辑 / 歌手 / 歌单点下去到底去哪。
///
/// 这一组锁的是「跑通」这件事本身 —— 五类结果早就搜得出来，卡的是点击没有
/// 下游（2026-11-03 实测：歌单 45 / 专辑 62 / 歌手 46 条，点了一动不动）。
/// 能开曲目页的只有网易云与酷狗，其余三家必须给一句人话，不能假装能开。
MusicSearchRow _albumRow({
  MusicSearchSource source = MusicSearchSource.netease,
  String id = '18909',
  String title = 'Partners 拍档',
  String subtitle = '周杰伦',
  String meta = '11 首',
  String mid = '',
}) => MusicSearchRow(
  kind: MusicSearchKind.album,
  source: source,
  id: id,
  mid: mid,
  title: title,
  subtitle: subtitle,
  meta: meta,
);

MusicSearchRow _artistRow({
  MusicSearchSource source = MusicSearchSource.kugou,
  String id = '3520',
  String title = '周杰伦',
  String meta = '1859 首歌',
  String mid = '',
}) => MusicSearchRow(
  kind: MusicSearchKind.artist,
  source: source,
  id: id,
  mid: mid,
  title: title,
  subtitle: 'Jay Chou',
  meta: meta,
);

void main() {
  group('行模型：谁能开下一层', () {
    test('网易云/酷狗的专辑与歌手行包得成 MusicPlaylist', () {
      final album = _albumRow().detailPlaylist()!;
      expect(album.id, 18909);
      expect(album.name, 'Partners 拍档');
      expect(album.kind, 'album');
      expect(album.source, MusicPlatform.netease);
      expect(album.desc, '周杰伦');
      // 「11 首」要抠成数字，详情页那行小字才写得出来。
      expect(album.trackCount, 11);

      final artist = _artistRow().detailPlaylist()!;
      expect(artist.id, 3520);
      expect(artist.kind, 'artist');
      expect(artist.source, MusicPlatform.kugou);
      // 「1859 首歌」也抠得出来 —— 那个数字就是热歌条数。
      expect(artist.trackCount, 1859);
    });

    test('QQ 专辑行也开：albumMid 塞进 mid，id 留 0', () {
      final row = _albumRow(
        source: MusicSearchSource.qq,
        id: '0',
        mid: '000MkMni19ClKG',
      );
      expect(row.detailable, isTrue);
      final playlist = row.detailPlaylist()!;
      expect(playlist.id, 0);
      expect(playlist.mid, '000MkMni19ClKG');
      expect(playlist.kind, 'album');
      expect(playlist.source, MusicPlatform.qq);
    });

    test('酷我 / 咪咕 的专辑行能开（都有匿名曲目口）；QQ 歌手仍只认 mid', () {
      for (final source in <MusicSearchSource>[
        MusicSearchSource.kuwo,
        MusicSearchSource.migu,
      ]) {
        final row = _albumRow(source: source, id: '69918657');
        expect(row.detailable, isTrue, reason: source.label);
        expect(
          row.detailPlaylist()?.source,
          source.platform ?? MusicPlatform.migu,
          reason: source.label,
        );
        expect(row.detailPlaylist()?.kind, 'album');
      }
      // QQ 歌手没有 mid 时不开（smartbox 没给 mid 的那种）；给了 mid 才开。
      expect(_artistRow(source: MusicSearchSource.qq).detailable, isFalse);
      expect(
        _artistRow(
          source: MusicSearchSource.qq,
          id: '0',
          mid: '0025NhlN2yWrP4',
        ).detailable,
        isTrue,
      );
      expect(
        _artistRow(source: MusicSearchSource.migu).detailPlaylist(),
        isNull,
      );
    });

    test('id 不是数字就不开（源站给了脏 id 时宁可不动）', () {
      expect(_albumRow(id: '').detailable, isFalse);
      expect(_albumRow(id: 'abc').detailPlaylist(), isNull);
    });
  });

  group('搜索页点击', () {
    Future<List<MusicPlaylist>> pump(
      WidgetTester tester,
      MusicSearchKind kind,
      List<MusicSearchRow> rows,
    ) async {
      final opened = <MusicPlaylist>[];
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          theme: const GlassThemeData(
            light: GlassThemeVariant.minimal,
            dark: GlassThemeVariant.minimal,
          ),
          child: MaterialApp(
            home: Stack(
              children: <Widget>[
                MusicSearchView(
                  state: AppState(),
                  onOpenBook: (_) async {},
                  onOpenPlaylist: opened.add,
                  onClose: () {},
                  rowSearcher: (k, kw, sources) async =>
                      k == kind ? rows : const <MusicSearchRow>[],
                ),
                const ToastLayer(),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      // 切到目标类型再搜：类型卡换的是接口，不是给同一张表加过滤。
      await tester.tap(
        find.descendant(
          of: find.byType(IosSegmented),
          matching: find.text(kind.label),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(EditableText), '周杰伦');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      return opened;
    }

    testWidgets('点网易云的专辑：交出 kind=album 的 MusicPlaylist', (tester) async {
      final opened = await pump(tester, MusicSearchKind.album, <MusicSearchRow>[
        _albumRow(),
      ]);
      await tester.tap(
        find.descendant(
          of: find.byType(IosGroupedSliver),
          matching: find.text('Partners 拍档'),
        ),
      );
      await tester.pump();

      expect(opened, hasLength(1));
      expect(opened.single.kind, 'album');
      expect(opened.single.id, 18909);
    });

    testWidgets('点酷狗的歌手：交出 kind=artist 的 MusicPlaylist', (tester) async {
      final opened = await pump(
        tester,
        MusicSearchKind.artist,
        <MusicSearchRow>[_artistRow()],
      );
      await tester.tap(
        find.descendant(
          of: find.byType(IosGroupedSliver),
          matching: find.text('周杰伦'),
        ),
      );
      await tester.pump();

      expect(opened, hasLength(1));
      expect(opened.single.kind, 'artist');
      expect(opened.single.id, 3520);
    });

    testWidgets('点酷我的专辑：直接把那张专辑交给 Shell', (tester) async {
      final opened = await pump(tester, MusicSearchKind.album, <MusicSearchRow>[
        _albumRow(source: MusicSearchSource.kuwo, id: '69918657'),
      ]);
      await tester.tap(
        find.descendant(
          of: find.byType(IosGroupedSliver),
          matching: find.text('Partners 拍档'),
        ),
      );
      await tester.pump();

      expect(opened, hasLength(1));
      expect(opened.single.kind, 'album');
      expect(opened.single.id, 69918657);
    });

    testWidgets('点有曲目的歌单：直接把那首歌单交给 Shell', (tester) async {
      const playlist = MusicPlaylist(id: 9, name: '深夜书房', trackCount: 3);
      final opened = await pump(
        tester,
        MusicSearchKind.playlist,
        <MusicSearchRow>[
          const MusicSearchRow(
            kind: MusicSearchKind.playlist,
            source: MusicSearchSource.netease,
            id: '9',
            title: '深夜书房',
            subtitle: '小张',
            meta: '3 首',
            playlist: playlist,
          ),
        ],
      );
      await tester.tap(
        find.descendant(
          of: find.byType(IosGroupedSliver),
          matching: find.text('深夜书房'),
        ),
      );
      await tester.pump();

      expect(opened, hasLength(1));
      expect(opened.single.id, 9);
    });

    testWidgets('点酷我的歌单（没有 playlist）：如实说一句', (tester) async {
      final opened = await pump(
        tester,
        MusicSearchKind.playlist,
        <MusicSearchRow>[
          const MusicSearchRow(
            kind: MusicSearchKind.playlist,
            source: MusicSearchSource.kuwo,
            id: '2199223867',
            title: '夜跑歌单',
            subtitle: '小张',
            meta: '90 首',
          ),
        ],
      );
      await tester.tap(
        find.descendant(
          of: find.byType(IosGroupedSliver),
          matching: find.text('夜跑歌单'),
        ),
      );
      await tester.pump();

      expect(opened, isEmpty);
      expect(find.text('酷我音乐的歌单打不开'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
