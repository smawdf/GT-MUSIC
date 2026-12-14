// 两个连环 Bug 的回归锁：
// 1) 歌曲重启恢复丢 playRid → 报「无可用音源」（历史落 play 键 + 换源同步）；
// 2) 老历史空 rid / 咪咕歌曲点「换源」误弹听书 showFailoverSheet。
import 'dart:convert';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_book.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_chrome.dart';
import 'package:gt_listen/ui/now_playing.dart';
import 'package:shared_preferences/shared_preferences.dart';

HistoryEntry _entry({
  required String id,
  required String sourceId,
  int total = 1,
  String playRid = '',
}) => HistoryEntry(
  id: id,
  sourceId: sourceId,
  remoteId: id.substring(1),
  title: '晴天',
  artist: '周杰伦',
  cover: '',
  total: total,
  ep: 1,
  atMillis: DateTime.now().millisecondsSinceEpoch,
  playRid: playRid,
);

BookAudio _song(String id, String rid, {int total = 1}) => BookAudio(
  id: id,
  albumId: 1,
  title: '晴天',
  artist: '周杰伦',
  total: total,
  cover: '',
  palette: null,
  episodes: <Episode>[
    for (var i = 1; i <= total; i++)
      Episode(
        index: i,
        rid: i == 1 ? rid : '$rid-ep$i',
        name: i == 1 ? '晴天' : '晴天第$i段',
        duration: 215,
      ),
  ],
);

Future<void> _pumpPlayer(
  WidgetTester tester, {
  required AppState state,
  required PlayerService player,
  required VoidCallback onFailover,
}) async {
  // 播放页内容按 360×640 排版，显式给足视口让中间胶囊落在屏内可点。
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(
        body: NowPlaying(
          state: state,
          player: player,
          palette: CoverPalette.fallback,
          dark: true,
          onClose: () {},
          onOpenFailover: onFailover,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 320));
}

/// 点击后只 pump 一帧：音质/换源表要异步搜索，永不 settle，避免测试挂住。
Future<void> _tapNoSettle(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('HistoryEntry.playRid 序列化', () {
    for (final playRid in <String>[
      'qq:abc123',
      'kg:xyz',
      'wy:100',
      'mg:200',
    ]) {
      test('带 playRid=$playRid 落 play 键并能反序列化', () {
        final e = _entry(id: 'n1', sourceId: 'src', playRid: playRid);
        final json = e.toJson();
        expect(json.containsKey('play'), isTrue);
        expect(json['play'], playRid);
        final restored = HistoryEntry.fromJson(jsonDecode(jsonEncode(json)));
        expect(restored, isNotNull);
        expect(restored!.playRid, playRid);
        expect(restored.id, e.id);
        expect(restored.total, e.total);
        expect(restored.ep, e.ep);
      });
    }

    test('旧格式无 play 键仍可解析；playRid 为空不落 play 键', () {
      final legacy = _entry(id: 'n1', sourceId: 'netease');
      // 守卫：toJson() 在 playRid 为空时不写 play，老逐键断言不能被带坏。
      final legacyJson = legacy.toJson();
      expect(legacyJson.containsKey('play'), isFalse);
      expect(legacyJson, <String, Object?>{
        'id': 'n1',
        'src': 'netease',
        'rid': '1',
        'title': '晴天',
        'artist': '周杰伦',
        'cover': '',
        'total': 1,
        'ep': 1,
        'at': legacy.atMillis,
      });
      expect(HistoryEntry.fromJson(legacyJson)!.playRid, '');
      // 显式带上 play 键的空字符串也应归零。
      expect(
        HistoryEntry.fromJson(<String, Object?>{...legacyJson, 'play': ''})!
            .playRid,
        '',
      );
      expect(HistoryEntry.fromJson(const <String, Object?>{}), isNull);
      expect(legacy.copyWith(playRid: 'qq:abc').playRid, 'qq:abc');
      expect(legacy.copyWith(ep: 2).playRid, '');
    });
  });

  group('AppState.touchHistory × swapEpisodeRid × musicBookOfRemote 往返', () {
    for (final tc in <Map<String, String>>[
      {'id': 'n123', 'src': 'qq', 'rid': 'qq:abc123'},
      {'id': 'g456', 'src': 'kugou', 'rid': 'kg:xyz'},
      {'id': 'm789', 'src': 'migu', 'rid': 'mg:789'},
    ]) {
      test('${tc['src']} 单曲 touchHistory 存原始 rid，模拟重启可还原', () {
        final s = AppState();
        final original = _song(tc['id']!, tc['rid']!);
        s.adoptRemote(original);
        s.bookId = tc['id']!;
        s.epIndex = 1;
        s.touchHistory();

        final h = s.history.single;
        expect(h.playRid, tc['rid']);
        expect(h.playRid, original.episodes.first.rid);

        // 模拟重启：库里没有这本书，用历史行里的 playRid 现还原集表。
        final restored = musicBookOfRemote(
          RemoteBook(
            id: h.remoteId,
            title: h.title,
            artist: h.artist,
            author: '',
            cover: h.cover,
            desc: '',
            categoryId: '',
            sourceId: RemoteBook.sourceOfLocalId(h.id) ?? h.sourceId,
            episodeCount: h.total,
            rid: h.playRid,
          ),
        );
        expect(restored.episodes.first.rid, tc['rid']);
        expect(restored.episodes.first.rid, isNot(''));
      });
    }

    test('swapEpisodeRid 同步更新历史 playRid（含咪咕），重启取新 rid', () {
      final s = AppState();
      s.adoptRemote(_song('n1', 'wy:old'));
      s.bookId = 'n1';
      s.epIndex = 1;
      s.touchHistory();
      s.swapEpisodeRid('n1', 1, 'mg:200');
      expect(s.book('n1')!.at(1)!.rid, 'mg:200');
      expect(s.history.single.playRid, 'mg:200');
      expect(s.history.single.toJson()['play'], 'mg:200');

      // 模拟重启：还原出的 rid 是换过的新源，而不是旧 rid。
      final restored = musicBookOfRemote(
        RemoteBook(
          id: s.history.single.remoteId,
          title: s.history.single.title,
          artist: s.history.single.artist,
          author: '',
          cover: '',
          desc: '',
          categoryId: '',
          sourceId: RemoteBook.sourceOfLocalId(s.history.single.id)!,
          episodeCount: 1,
          rid: s.history.single.playRid,
        ),
      );
      expect(restored.episodes.first.rid, 'mg:200');

      // 守卫：不存在的书 / 同 rid / 越界回号都不改历史。
      s.swapEpisodeRid('missing', 1, 'qq:x');
      s.swapEpisodeRid('n1', 1, 'mg:200');
      s.swapEpisodeRid('n1', 2, 'qq:x');
      expect(s.history.single.playRid, 'mg:200');
    });

    test('多集听书 total>1：touchHistory / swapEpisodeRid 不把分集 rid 塞进 playRid',
        () {
      final s = AppState();
      final book = BookAudio(
        id: 'e123',
        albumId: 7152,
        title: '白眉大侠',
        artist: '单田芳',
        total: 3,
        cover: '',
        palette: null,
        episodes: <Episode>[
          Episode(index: 1, rid: 'e:1:1', name: '第一回', duration: 600),
          Episode(index: 2, rid: 'e:1:2', name: '第二回', duration: 600),
          Episode(index: 3, rid: 'e:1:3', name: '第三回', duration: 600),
        ],
      );
      s.adoptRemote(book);
      s.bookId = 'e123';
      s.epIndex = 2;
      s.touchHistory();
      expect(s.history.single.playRid, '');
      expect(s.history.single.toJson().containsKey('play'), isFalse);

      s.swapEpisodeRid('e123', 2, 't:9');
      expect(s.book('e123')!.at(2)!.rid, 't:9');
      // 听书换源只改集表，历史不记 playRid。
      expect(s.history.single.playRid, '');
    });
  });

  group('NowPlaying 换源路由：音乐不误弹听书表，听书正常', () {
    // 中间音源胶囊：AmSourceChip 外裹 GestureDetector，点其中心。
    // 胶囊可能被 backdrop 的透明层覆盖，warnIfMissed:false 只看路由计数。
    Future<void> tapMiddleChip(WidgetTester tester) async {
      final chip = find.byWidgetPredicate(
        (w) => w is GestureDetector && w.child is AmSourceChip,
      );
      expect(chip, findsWidgets);
      await tester.tap(chip.first, warnIfMissed: false);
      await tester.pump();
    }

    for (final tc in <Map<String, String>>[
      {'id': 'n123', 'src': 'QQ音乐', 'rid': ''},
      {'id': 'g456', 'src': '酷狗', 'rid': ''},
      {'id': 'm789', 'src': '咪咕', 'rid': 'mg:789'},
    ]) {
      testWidgets('${tc['src']} 歌曲：横幅换源 + 中间胶囊都不触发 onOpenFailover',
          (tester) async {
        final state = AppState();
        state.adoptRemote(_song(tc['id']!, tc['rid']!));
        state.setBook(tc['id']!);
        final player = PlayerService(state);
        player.lastError = '这条音源暂时不可用';
        var failovers = 0;
        await _pumpPlayer(
          tester,
          state: state,
          player: player,
          onFailover: () => failovers++,
        );

        // 横幅「换源」走 _failoverFromBanner：音乐平台先分路，绝不落到听书回调。
        await _tapNoSettle(
          tester,
          find.byKey(const ValueKey<String>('np-error-failover')),
        );
        expect(failovers, 0);
        await tapMiddleChip(tester);
        expect(failovers, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('听书（回声 e123）：横幅换源 + 中间胶囊均正常触发 onOpenFailover',
        (tester) async {
      final state = AppState();
      state.adoptRemote(
        BookAudio(
          id: 'e123',
          albumId: 1,
          title: '白眉大侠',
          artist: '单田芳',
          total: 1,
          cover: '',
          palette: null,
          episodes: <Episode>[
            const Episode(index: 1, rid: '123:1', name: '第一回', duration: 600),
          ],
        ),
      );
      state.setBook('e123');
      final player = PlayerService(state);
      player.lastError = '这条音源暂时不可用';
      var failovers = 0;
      await _pumpPlayer(
        tester,
        state: state,
        player: player,
        onFailover: () => failovers++,
      );

      await _tapNoSettle(
        tester,
        find.byKey(const ValueKey<String>('np-error-failover')),
      );
      expect(failovers, 1);
      await tapMiddleChip(tester);
      expect(failovers, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
