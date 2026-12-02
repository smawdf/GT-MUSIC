import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/home_feed.dart';
import 'package:gt_listen/kuwo_catalog.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/remote_catalog.dart';

/// 首页榜单排序 = 源站热度降序，热度相同再看集数。
///
/// 以前是按集数排（叫「长篇榜」），集数只说明部头长，说明不了有人在听。现在
/// 源站两边都给了真实热度字段，排序依据换成它 —— 这组测试锁的就是这条。
void main() {
  BookMeta book(String id, {int heat = 0, int episodes = 10}) => BookMeta(
    id: id,
    title: id,
    artist: '',
    category: '',
    desc: '',
    episodesCount: episodes,
    heat: heat,
  );

  group('HomeFeed.sortByHeat', () {
    test('热度高的排前面', () {
      final books = [
        book('c', heat: 100),
        book('a', heat: 900),
        book('b', heat: 500),
      ];
      HomeFeed.sortByHeat(books);
      expect(books.map((b) => b.id), ['a', 'b', 'c']);
    });

    test('热度相同才比集数', () {
      final books = [
        book('short', heat: 500, episodes: 20),
        book('long', heat: 500, episodes: 320),
        book('hot', heat: 900, episodes: 5),
      ];
      HomeFeed.sortByHeat(books);
      expect(books.map((b) => b.id), ['hot', 'long', 'short']);
    });

    test('没有热度数据的书沉到后面但不丢', () {
      final books = [
        book('nohot-long', episodes: 400),
        book('hot', heat: 1, episodes: 3),
        book('nohot-short', episodes: 10),
      ];
      HomeFeed.sortByHeat(books);
      expect(books.map((b) => b.id), ['hot', 'nohot-long', 'nohot-short']);
    });
  });

  group('热度字段来源', () {
    test('回声搜索把 onclick 搬进 heat', () {
      final rb = RemoteBook.fromJson(const {
        'id': '331',
        'title': '三体',
        'player': '多人剧',
        'classid': '5',
        'onclick': '48665',
      });
      expect(rb.heat, 48665);
      expect(rb.category, '有声小说');
    });

    test('回声没有 onclick 时 heat 为 0', () {
      final rb = RemoteBook.fromJson(const {'id': '1', 'title': 'x'});
      expect(rb.heat, 0);
    });

    test('酷我听书把 playCnt 搬进 heat', () {
      final books = KuwoCatalog.parseTingshuAlbums({
        'data': {
          'data': [
            {
              'albumId': '11',
              'albumName': '乱世枭雄',
              'artistName': '单田芳',
              'songTotal': '300',
              'playCnt': '35078649',
            },
          ],
        },
      });
      expect(books, hasLength(1));
      expect(books.first.heat, 35078649);
      expect(books.first.episodeCount, 300);
    });

    test('酷我音乐站的 PLAYCNT 不进 heat（量纲对不上）', () {
      final books = KuwoCatalog.parseKuwoAlbums({
        'albumlist': [
          {
            'albumid': '74399040',
            'name': '隋唐演义',
            'artist': '单田芳',
            'musiccnt': '142',
            'PLAYCNT': '107',
          },
        ],
      });
      expect(books, hasLength(1));
      expect(books.first.heat, 0);
      expect(books.first.episodeCount, 142);
    });

    test('酷我文本里的裸反斜杠 & 被清成顿号，尾下划线不留', () {
      // 真机上见到过 artist = 「魏楚沅\&闻人听書_」：源站把 & 转义成反斜杠加
      // & 直接塞进 JSON，不清掉会一路显示到播放页副标题上。
      final books = KuwoCatalog.parseKuwoAlbums({
        'albumlist': [
          {
            'albumid': '1',
            'name': '评书',
            'artist': '魏楚沅\\&闻人听書_',
            'musiccnt': '2',
          },
        ],
      });
      expect(books.single.artist, '魏楚沅、闻人听書');
    });

    test('prettyArtist 把 & / ＆ / _ 统一成顿号，空段丢掉', () {
      expect(prettyArtist('单田芳&郭德纲'), '单田芳、郭德纲');
      expect(prettyArtist('甲＆乙_'), '甲、乙');
      expect(prettyArtist('甲&&乙'), '甲、乙', reason: '连着两个分隔符不该留空顿号');
      expect(prettyArtist('_单田芳_'), '单田芳');
      expect(prettyArtist('&'), '');
      expect(prettyArtist('单田芳'), '单田芳');
    });
  });

  test('远端书的热度能一路带到 BookMeta', () {
    // HomeFeed.toMeta 是私有函数，这里用公开路径验证：parseTingshuAlbums →
    // heat 已就位，BookMeta 侧由 sortByHeat 的用例覆盖。此处只确认 heat 不会
    // 在 RemoteBook 上被丢掉。
    final books = KuwoCatalog.parseTingshuAlbums({
      'data': {
        'data': [
          {'albumId': '1', 'albumName': 'a', 'playCnt': '12'},
        ],
      },
    });
    expect(books.single.heat, 12);
    expect(Directory.current.path, isNotEmpty);
  });

  group('榜单门槛 keepInRank', () {
    RemoteBook rb(int eps) => RemoteBook(
      id: '1',
      title: 't',
      artist: 'a',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      episodeCount: eps,
    );

    test('1 回的单段专辑挡在榜外', () {
      // 《郭德纲于谦超清相声伴眠专享》就是这种：1 回 66 分 49 秒，5796 万播放。
      expect(HomeFeed.keepInRank(rb(1)), isFalse);
      expect(HomeFeed.keepInRank(rb(2)), isFalse);
    });

    test('3 回及以上进榜', () {
      expect(HomeFeed.keepInRank(rb(3)), isTrue);
      expect(HomeFeed.keepInRank(rb(400)), isTrue);
    });

    test('集数未知（0）不按短书处理', () {
      expect(HomeFeed.keepInRank(rb(0)), isTrue);
    });
  });

  group('去重键 dedupKey', () {
    RemoteBook rb(String title, String artist) => RemoteBook(
      id: '1',
      title: title,
      artist: artist,
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
    );

    test('全角半角括号视为同一本', () {
      final a = HomeFeed.dedupKey(rb('单田芳：水浒全传（150回）', '单田芳'));
      final b = HomeFeed.dedupKey(rb('单田芳：水浒全传(150回)', '单田芳'));
      expect(a, b);
    });

    test('空格与书名号差异视为同一本', () {
      expect(
        HomeFeed.dedupKey(rb('白眉大侠 320回', '单田芳')),
        HomeFeed.dedupKey(rb('《白眉大侠》320回', '单田芳')),
      );
    });

    test('不同书仍是不同键', () {
      expect(
        HomeFeed.dedupKey(rb('白眉大侠', '单田芳')),
        isNot(HomeFeed.dedupKey(rb('乱世枭雄', '单田芳'))),
      );
    });

    test('同书不同演播者不合并', () {
      expect(
        HomeFeed.dedupKey(rb('白眉大侠', '单田芳')),
        isNot(HomeFeed.dedupKey(rb('白眉大侠', '王玥波'))),
      );
    });
  });

  group('榜单候选 sectionsForRank', () {
    RemoteBook rb(String title, int eps) => RemoteBook(
      id: title,
      title: title,
      artist: 'a',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      episodeCount: eps,
    );

    test('单集不进榜单，合集照旧', () {
      final out = HomeFeed.sectionsForRank([
        [rb('单段', 1), rb('长篇', 30)],
      ]);
      expect(out.single.map((b) => b.title), ['长篇']);
    });

    test('跨检索词重复只留第一次出现的那一桶', () {
      final out = HomeFeed.sectionsForRank([
        [rb('白眉大侠', 10)],
        [rb('白眉大侠', 10), rb('乱世枭雄', 20)],
      ]);
      expect(out[0].map((b) => b.title), ['白眉大侠']);
      expect(out[1].map((b) => b.title), ['乱世枭雄']);
    });

    test('集数未知的不过滤，空桶也照样占位', () {
      final out = HomeFeed.sectionsForRank([
        [rb('未知集数', 0)],
        const [],
      ]);
      expect(out, hasLength(2));
      expect(out[0].single.title, '未知集数');
      expect(out[1], isEmpty);
    });
  });

  group('单集与合集', () {
    BookMeta meta({
      required int episodes,
      String trackTitle = '',
      int trackSeconds = 0,
    }) => BookMeta(
      id: 'x',
      title: '郭德纲于谦超清相声伴眠专享',
      artist: '任意风烟',
      category: '',
      desc: '',
      episodesCount: episodes,
      trackTitle: trackTitle,
      trackSeconds: trackSeconds,
    );

    test('拿到曲目名就是单集，超过一小时带小时位', () {
      final b = meta(
        episodes: 1,
        trackTitle: '大上寿-郭德纲、于谦（带返场）',
        trackSeconds: 4009,
      );
      expect(b.isSingle, isTrue);
      // 4009 秒 = 66 分 49 秒，必须显示 1:06:49 而不是 66:49。
      expect(b.lengthLabel, '单集 1:06:49');
    });

    test('合集报回数', () {
      final b = meta(episodes: 320);
      expect(b.isSingle, isFalse);
      expect(b.lengthLabel, '320 回');
    });

    test('只有 1 回但没拿到曲目名：不谎称单集', () {
      // 集数会被兜底成 1，所以判据只能是「有没有曲目名」。
      final b = meta(episodes: 1);
      expect(b.isSingle, isFalse);
      expect(b.lengthLabel, '1 回');
    });

    test('formatDuration 三档', () {
      expect(BookMeta.formatDuration(846), '14:06');
      expect(BookMeta.formatDuration(4009), '1:06:49');
      expect(BookMeta.formatDuration(0), '0:00');
    });
  });
}
