import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/fav_store.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 收藏快照：收藏自己带得走书目，冷启动后不必再看首页缓存与一天的脸色。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  BookAudio bookOf(String id, {String title = '白眉大侠', int total = 320}) =>
      BookAudio(
        id: id,
        albumId: 900,
        title: title,
        artist: '单田芳',
        total: total,
        cover: 'https://example.com/$id.jpg',
        palette: null,
        episodes: List<Episode>.generate(
          total,
          (i) => Episode(
            index: i + 1,
            rid: '580137:${i + 1}',
            name: '$title${(i + 1).toString().padLeft(4, '0')}',
            duration: 1500,
          ),
        ),
      );

  group('FavMeta', () {
    test('收藏那一刻把书目拍成快照，并能还原出源站 id', () {
      final meta = FavMeta.ofBook(bookOf('k900'), atMillis: 1234);
      expect(meta.id, 'k900');
      expect(meta.sourceId, 'kuwo', reason: 'k 前缀 = 酷我听书');
      expect(meta.remoteId, '900');
      expect(meta.title, '白眉大侠');
      expect(meta.artist, '单田芳');
      expect(meta.total, 320);
      expect(meta.rid, '580137:1', reason: '第一集的播放标识也要带走');
      expect(meta.atMillis, 1234);

      final rb = meta.toRemoteBook();
      expect(rb.id, '900');
      expect(rb.sourceId, 'kuwo');
      expect(rb.rid, '580137:1');
      expect(rb.title, '白眉大侠');
    });

    test('原始 id 只有一位时不越界切前缀', () {
      final meta = FavMeta.ofBook(bookOf('k'));
      expect(meta.remoteId, 'k', reason: '长度 1 就整串当源站 id');
    });

    test('本地音乐 local: 不切前缀、不落回声（Issue #10c）', () {
      final meta = FavMeta.ofBook(bookOf('local:12345', total: 1), atMillis: 7);
      expect(meta.id, 'local:12345');
      expect(meta.sourceId, 'local');
      expect(meta.sourceId, FavMeta.localSourceId);
      expect(meta.remoteId, 'local:12345', reason: '整串原样保留，绝不切成 ocal:');

      final rb = meta.toRemoteBook();
      expect(rb.sourceId, 'local');
      expect(rb.id, 'local:12345', reason: '回放恢复拿到的仍是原来的 book.id');
      expect(meta.toJson()['rid'], 'local:12345');
    });

    test('已下载单曲 local:<book>|<rid> 同样原样保留', () {
      final meta = FavMeta.ofBook(bookOf('local:dl:k900|3', total: 1));
      expect(meta.sourceId, 'local');
      expect(meta.remoteId, 'local:dl:k900|3');
      expect(meta.toRemoteBook().id, 'local:dl:k900|3');
    });

    test('老版本写坏的「回声 + ocal:」读回来自动修好', () {
      final rows = <String>[
        '{"id":"local:99","source":"echo","rid":"ocal:99","title":"本地歌",'
            '"total":1,"play":"local:99","at":5}',
      ];
      final meta = FavStore.decode(rows)['local:99']!;
      expect(meta.sourceId, 'local');
      expect(meta.remoteId, 'local:99');
      expect(FavMeta.fromJson(meta.toJson())!.sourceId, 'local');
      expect(FavMeta.fromJson(meta.toJson())!.remoteId, 'local:99');
    });

    test('缺 source 的本地快照也能从 id 认出本地', () {
      final meta = FavMeta.fromJson(<String, Object?>{
        'id': 'local:abc',
        'rid': 'abc',
        'title': '本地歌',
        'total': 1,
      })!;
      expect(meta.sourceId, 'local');
      expect(meta.remoteId, 'local:abc');
    });

    test('解码跳过坏行，好行照收', () {
      final good = FavMeta.ofBook(bookOf('k900'), atMillis: 1);
      final rows = <String>[
        '{"id":"k900","source":"kuwo","rid":"900","title":"白眉大侠",'
            '"artist":"单田芳","cover":"","total":320,"play":"","at":1}',
        'not json',
        '{"id":"","source":"kuwo"}',
        '{"id":"e1","source":5}',
        '{"id":"w7","source":"wy","rid":"7","title":"一首歌","total":1}',
      ];
      final decoded = FavStore.decode(rows);
      expect(decoded.keys, containsAll(<String>['k900', 'w7']));
      expect(decoded['k900']!.total, good.total);
      expect(decoded['w7']!.atMillis, 0, reason: '缺字段按 0，不当坏行');
    });
  });

  group('AppState 的收藏快照', () {
    test('收藏后落盘 fav.books.meta，取消收藏后从盘上消失', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadSettings();
      state.db['k900'] = bookOf('k900');

      state.toggleFavOf('k900');
      expect(state.favMetaOf('k900'), isNotNull);
      await state.saveFavs();

      final sp = await SharedPreferences.getInstance();
      expect(sp.getStringList('fav.books.meta'), hasLength(1));

      state.toggleFavOf('k900');
      expect(state.favMetaOf('k900'), isNull);
      await state.saveFavs();
      expect(sp.getStringList('fav.books.meta'), isNull, reason: '空表就清键');
    });

    test('冷启动：库里没有这本书，收藏仍画得出名字与回数', () async {
      final meta = FavMeta.ofBook(bookOf('k900'), atMillis: 99);
      SharedPreferences.setMockInitialValues({
        'fav.books': <String>['k900'],
        'fav.books.meta': <String>[
          '{"id":"k900","source":"kuwo","rid":"900","title":"白眉大侠",'
              '"artist":"单田芳","cover":"","total":320,"play":"","at":99}',
        ],
      });
      final state = AppState();
      await state.loadSettings();

      expect(state.book('k900'), isNull, reason: '书库是运行时抓的，冷启动是空的');
      final card = state.favBookOf('k900');
      expect(card, isNotNull);
      expect(card!.title, meta.title);
      expect(state.totalOf('k900'), 320, reason: '回数从快照来');
      expect(state.favIds, ['k900']);
    });

    test('老收藏只有 id、没有快照：不崩，也不凭空造书', () async {
      SharedPreferences.setMockInitialValues({
        'fav.books': <String>['k900'],
      });
      final state = AppState();
      await state.loadSettings();

      expect(state.favMetaOf('k900'), isNull);
      expect(state.favBookOf('k900'), isNull);
      expect(state.totalOf('k900'), 0);
      expect(state.favIds, ['k900'], reason: '收藏本身仍在，卡片等补集表');
    });

    test('收藏列表按收藏时间倒序，没快照的老收藏垫后', () async {
      SharedPreferences.setMockInitialValues({
        'fav.books': <String>['old', 'k1', 'k2'],
        'fav.books.meta': <String>[
          '{"id":"k1","source":"kuwo","rid":"1","title":"一","total":3,"at":100}',
          '{"id":"k2","source":"kuwo","rid":"2","title":"二","total":3,"at":200}',
        ],
      });
      final state = AppState();
      await state.loadSettings();
      expect(state.favIds, ['k2', 'k1', 'old']);
    });

    test('加载期间用户点过 ❤️，盘上的旧快照不覆盖刚写的那条', () async {
      SharedPreferences.setMockInitialValues({
        'fav.books.meta': <String>[
          '{"id":"k900","source":"kuwo","rid":"900","title":"旧名字","total":1}',
        ],
      });
      final state = AppState();
      state.db['k900'] = bookOf('k900', title: '新名字');
      state.toggleFavOf('k900');
      await state.loadSettings();
      expect(state.favMetaOf('k900')!.title, '新名字');
    });
  });
}
