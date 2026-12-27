import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> flushPendingPrefs() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  group('与其他应用同时播放', () {
    test('默认关闭，修改后保存并在下次启动读回', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadSettings();
      expect(state.allowAudioMixing, isFalse);

      state.markAllowAudioMixing(true);
      await Future<void>.delayed(Duration.zero);
      final restored = AppState();
      await restored.loadSettings();
      expect(restored.allowAudioMixing, isTrue);

      state.markAllowAudioMixing(false);
      await Future<void>.delayed(Duration.zero);
      await restored.reloadFromPrefs();
      expect(restored.allowAudioMixing, isFalse);
    });

    test('设置载入不会覆盖用户刚关闭的开关，恢复备份可重新读取', () async {
      SharedPreferences.setMockInitialValues({'set.allowAudioMixing': true});
      final state = AppState();
      state.markAllowAudioMixing(false);
      await state.loadSettings();
      expect(state.allowAudioMixing, isFalse);

      await Future<void>.delayed(Duration.zero);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.allowAudioMixing'), isFalse);
      await prefs.setBool('set.allowAudioMixing', true);
      await state.reloadFromPrefs();
      expect(state.allowAudioMixing, isTrue);
    });
  });

  group('播放页动态背景的静止开关', () {
    test('默认关；打开后落盘，冷启动读得回来', () async {
      SharedPreferences.setMockInitialValues({});
      final a = AppState();
      await a.loadSettings();
      expect(a.meshStatic, isFalse, reason: '默认跟着播放转');

      a.markMeshStatic(true);
      expect(a.meshStatic, isTrue);
      await Future<void>.delayed(Duration.zero); // 等 unawaited(_saveFlags()) 落盘

      final sp = await SharedPreferences.getInstance();
      expect(sp.getBool('set.meshStatic'), isTrue);

      final b = AppState();
      await b.loadSettings();
      expect(b.meshStatic, isTrue);
    });

    test('用户刚改过就以内存为准，不被磁盘覆盖', () async {
      SharedPreferences.setMockInitialValues({'set.meshStatic': false});
      final s = AppState();
      s.markMeshStatic(true);
      await s.loadSettings();
      expect(s.meshStatic, isTrue);
    });
  });

  group('收藏持久化与兼容性测试', () {
    test('默认无缓存时收藏为空（不再预置内置书 b1）', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadSettings();
      expect(state.favs, isEmpty);
      expect(state.isFaved('b1'), isFalse);
      expect(state.isFaved('b2'), isFalse);
    });

    test('冷启动从 SharedPreferences 加载已收藏列表', () async {
      SharedPreferences.setMockInitialValues({
        'fav.books': ['b2', 'b4'],
      });
      final state = AppState();
      await state.loadSettings();
      expect(state.favs, {'b2', 'b4'});
      expect(state.isFaved('b2'), isTrue);
      expect(state.isFaved('b4'), isTrue);
      expect(state.isFaved('b1'), isFalse);
    });

    test('toggleFavOf 与 toggleFav 正常切换并同步保存至存储', () async {
      SharedPreferences.setMockInitialValues({
        'fav.books': ['b1', 'b3'],
      });
      final state = AppState();
      await state.loadSettings();

      // 取消收藏 b1
      state.toggleFavOf('b1');
      expect(state.isFaved('b1'), isFalse);
      await state.saveFavs();

      final sp = await SharedPreferences.getInstance();
      expect(sp.getStringList('fav.books'), ['b3']);

      // 再收藏 b1（App 不再预置 bookId，所以显式指名）
      state.toggleFavOf('b1');
      expect(state.isFaved('b1'), isTrue);
      await state.saveFavs();
      expect(sp.getStringList('fav.books'), containsAll(['b1', 'b3']));
    });

    test('用户清空全部收藏后写盘，再次启动不会被重新默认填上 b1', () async {
      SharedPreferences.setMockInitialValues({'fav.books': <String>[]});
      final state = AppState();
      await state.loadSettings();
      expect(state.favs, isEmpty);
      expect(state.isFaved('b1'), isFalse);
    });
  });

  group('播放偏好 (倍速、跳片头片尾) 持久化测试', () {
    test('启动时读回倍速与跳片头片尾开关', () async {
      SharedPreferences.setMockInitialValues({
        'pref.speed': 1.5,
        'pref.skipIntro': true,
        'pref.skipOutro': true,
      });
      final state = AppState();
      await state.loadSettings();

      expect(state.speed, 1.5);
      expect(state.skipIntro, isTrue);
      expect(state.skipOutro, isTrue);
    });

    test('修改倍速与开关后持久化到磁盘', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadSettings();

      state.markSpeed(1.25);
      state.toggleSkipIntro();
      state.toggleSkipOutro();
      await state.savePreferences();

      final sp = await SharedPreferences.getInstance();
      expect(sp.getDouble('pref.speed'), 1.25);
      expect(sp.getBool('pref.skipIntro'), isTrue);
      expect(sp.getBool('pref.skipOutro'), isTrue);
    });

    test('定时睡眠 sleepMinutes 为纯内存计时器，不持久化', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      state.markSleep(30);
      expect(state.sleepMinutes, 30);

      await state.savePreferences();
      final sp = await SharedPreferences.getInstance();
      expect(sp.containsKey('sleepMinutes'), isFalse);
      expect(sp.containsKey('pref.sleep'), isFalse);

      final state2 = AppState();
      await state2.loadSettings();
      expect(state2.sleepMinutes, 0);
    });
  });

  group('书目元数据取自运行时库（内置目录已移除）', () {
    test('metaOf 不再读内置表：未入库的 id 返回空元信息', () {
      final state = AppState();
      expect(AppState.metas, isEmpty);
      final b4 = state.metaOf('b4');
      expect(b4.title, isEmpty);
      expect(b4.artist, isEmpty);
      expect(b4.episodesCount, 0);
    });

    test('adoptRemote 入库之后 metaOf 反映这本书的真值', () {
      final state = AppState();
      state.adoptRemote(
        const BookAudio(
          id: 'b4',
          albumId: 6207,
          title: '三国演义',
          artist: '单田芳',
          total: 125,
          cover: '',
          palette: null,
          episodes: [],
        ),
      );
      final b4 = state.metaOf('b4');
      expect(b4.title, '三国演义');
      expect(b4.artist, '单田芳');
      expect(b4.episodesCount, 125);
      expect(state.totalOf('b4'), 125);
      expect(state.db.length, 1);
      // 集表还没拉，所以全局回数仍是 0；不再有任何「假 2900 回」。
      expect(state.totalEpisodes, 0);
      expect(state.totalOf('unknown_id'), 0);
    });
  });

  group('异步加载竞态防范与优雅降级', () {
    test('用户在 loadSettings 期间的操作不会被较慢的磁盘旧数据覆盖', () async {
      SharedPreferences.setMockInitialValues({
        'pref.speed': 0.5,
        'fav.books': ['b1'],
        'pref.skipIntro': false,
        'pb.book': 'b1',
        'pb.pos': 120,
      });

      final state = AppState();
      // App 不再自带书目：先把「乱世枭雄」放进运行时库，setBook 才认这个 id
      state.db['b2'] = const BookAudio(
        id: 'b2',
        albumId: 1234,
        title: '乱世枭雄',
        artist: '单田芳',
        total: 485,
        cover: '',
        palette: null,
        episodes: [],
      );
      // 用户在加载完成前已经交互操作了倍速、收藏和起播
      state.markSpeed(2.0);
      state.toggleFavOf('b3');
      state.setBook('b2', ep: 3);
      state.markPlaying(true);

      // 随后异步 loadSettings 回填
      await state.loadSettings();

      // 用户在运行时的决策必须保留，不得被旧存储值冲掉
      expect(state.speed, 2.0);
      expect(state.isFaved('b3'), isTrue);
      expect(state.bookId, 'b2');
      expect(state.epIndex, 3);
    });
  });

  group('播放队列持久化与冷启动恢复', () {
    test('多曲音乐队列冷启动完整恢复元数据与当前位置', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadSettings();
      final songs = [
        BookAudio(
          id: 'm1', albumId: 1, title: '歌一', artist: '甲', total: 1,
          cover: 'c1', palette: null,
          episodes: [Episode(index: 1, rid: 'r1', name: '歌一', duration: 100)],
        ),
        BookAudio(
          id: 'm2', albumId: 2, title: '歌二', artist: '乙', total: 1,
          cover: 'c2', palette: null,
          episodes: [Episode(index: 1, rid: 'r2', name: '歌二', duration: 200)],
        ),
        BookAudio(
          id: 'm3', albumId: 3, title: '歌三', artist: '丙', total: 1,
          cover: 'c3', palette: null,
          episodes: [Episode(index: 1, rid: 'r3', name: '歌三', duration: 300)],
        ),
      ];
      state.adoptMany(songs);
      state.queue.setList(
        songs.map((b) => QueueItem(b.id, 1)).toList(), startAt: 1,
      );
      await flushPendingPrefs();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('play.queue.v1'), isNotNull);

      final restored = AppState();
      await restored.loadSettings();
      expect(
        restored.queue.items,
        [QueueItem('m1', 1), QueueItem('m2', 1), QueueItem('m3', 1)],
      );
      expect(restored.queue.index, 1);
      expect(restored.db['m2']!.title, '歌二');
      expect(restored.db['m2']!.artist, '乙');
      expect(restored.db['m2']!.cover, 'c2');
      expect(restored.db['m2']!.episodes.single.rid, 'r2');
      expect(restored.db['m3']!.episodes.single.rid, 'r3');
    });

    test('长队列只保存当前位置附近 500 首的元数据，重启保留当前曲', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadSettings();
      final books = List.generate(1200, (i) => BookAudio(
        id: 'm$i', albumId: i, title: '歌曲$i', artist: '歌手', total: 1,
        cover: '', palette: null,
        episodes: [Episode(index: 1, rid: 'kw:$i', name: '歌曲$i', duration: 100)],
      ));
      state.adoptMany(books);
      state.queue.setList([for (final b in books) QueueItem(b.id, 1)], startAt: 750);
      await flushPendingPrefs();
      final prefs = await SharedPreferences.getInstance();
      final snapshot = jsonDecode(prefs.getString('play.queue.v1')!) as Map;
      expect(snapshot['items'], hasLength(500));
      expect(snapshot['books'], hasLength(500));
      final restored = AppState();
      await restored.loadSettings();
      expect(restored.queue.current?.bookId, 'm750');
      expect(restored.queue.items.first.bookId, 'm500');
      expect(restored.queue.items.last.bookId, 'm999');
      expect(restored.db['m750']!.episodes.single.rid, 'kw:750');
    });

    test('新建 AppState 未 loadSettings 不会清空磁盘上的播放队列', () async {
      SharedPreferences.setMockInitialValues({
        'play.queue.v1': jsonEncode({
          'v': 1, 'index': 0, 'trimmed': null,
          'items': [{'b': 'm1', 'e': 1}],
          'books': {},
        }),
      });
      final cold = AppState();
      await flushPendingPrefs();
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('play.queue.v1');
      expect(raw, isNotNull);
      expect(raw, isNot(''));
      await cold.loadSettings();
      expect(cold.queue.items, [const QueueItem('m1', 1)]);
    });

    test('loadSettings 前用户改过队列则不被磁盘旧数据覆盖', () async {
      SharedPreferences.setMockInitialValues({
        'play.queue.v1': jsonEncode({
          'v': 1, 'index': 0, 'trimmed': null,
          'items': [{'b': 'old', 'e': 1}],
          'books': {},
        }),
      });
      final state = AppState();
      state.queue.setList([const QueueItem('new', 1)]);
      await state.loadSettings();
      expect(state.queue.items, [const QueueItem('new', 1)]);
    });

    test('损坏的 play.queue.v1 被安全忽略', () async {
      SharedPreferences.setMockInitialValues({'play.queue.v1': '{not json'});
      final state = AppState();
      await state.loadSettings();
      expect(state.queue.isEmpty, isTrue);
    });
  });

  group('偏好写盘竞态回归（#12）', () {
    test('reloadFromPrefs 不会被在途旧脏写盘反向覆盖', () async {
      SharedPreferences.setMockInitialValues({'set.allowAudioMixing': false});
      final state = AppState();
      await state.loadSettings();
      expect(state.allowAudioMixing, isFalse);

      // 旧批次刚启动、还卡在 getInstance() 时，备份已把磁盘改回 false。
      state.markAllowAudioMixing(true);
      await state.reloadFromPrefs();
      expect(state.allowAudioMixing, isFalse);

      await state.flushPendingPrefs();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('set.allowAudioMixing'), isFalse);
    });

    test('写盘异常时未写成功的键重新入队且不覆盖更新值', () async {
      SharedPreferences.setMockInitialValues({});
      var failOnce = true;
      AppState? state;
      final store = _FailOncePrefsStore(
        onFail: () {
          failOnce = false;
          // 写盘失败的同时，用户又改了同一个键：新值必须胜出。
          state!.markAllowAudioMixing(false);
          throw StateError('simulated disk write failure');
        },
        shouldFail: () => failOnce,
      );
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() => SharedPreferences.setMockInitialValues({}));

      state = AppState();
      state.markAllowAudioMixing(true);
      await state.flushPendingPrefs();
      // 首次落盘失败，新值 false 应保留在待写队列里；下一次落盘即可成功写出。
      await state.flushPendingPrefs();
      expect((await store.getAll())['flutter.set.allowAudioMixing'], isFalse);
      expect(failOnce, isFalse);
    });
  });
}

class _FailOncePrefsStore extends InMemorySharedPreferencesStore {
  _FailOncePrefsStore({required this.onFail, required this.shouldFail})
      : super.withData({});

  final void Function() onFail;
  final bool Function() shouldFail;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (shouldFail() && key == 'flutter.set.allowAudioMixing') {
      onFail();
    }
    return super.setValue(valueType, key, value);
  }
}
