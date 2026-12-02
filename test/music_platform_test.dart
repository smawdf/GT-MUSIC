import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/music_platform.dart';

/// 平台标识与「来源」偏好：全是纯函数，不起 widget、不联网。
void main() {
  group('MusicPlatform', () {
    test('五个平台，id / rid 前缀 / 名字都对得上', () {
      expect(MusicPlatform.values.length, 5);
      expect(MusicPlatform.netease.id, 'wy');
      expect(MusicPlatform.qq.id, 'qq');
      expect(MusicPlatform.kugou.id, 'kg');
      expect(MusicPlatform.kuwo.id, 'kw');
      expect(MusicPlatform.migu.id, 'mg');
      expect(
        [for (final p in MusicPlatform.values) p.ridPrefix],
        ['wy:', 'qq:', 'kg:', 'kw:', 'mg:'],
      );
      expect(MusicPlatform.kugou.label, '酷狗');
      expect(MusicPlatform.kuwo.label, '酷我音乐');
    });

    test('音乐平台的 id 与账号平台的 id 不是一套，必须走 accountId 映射', () {
      // 首页读登录态要用它：拿 wy/kg 去比 netease/kugou 永远比不上，
      // 结果就是「登录了也拿游客推荐」。
      expect(MusicPlatform.netease.accountId, 'netease');
      expect(MusicPlatform.qq.accountId, 'qq');
      expect(MusicPlatform.kugou.accountId, 'kugou');
      expect(MusicPlatform.kuwo.accountId, isNull);
      expect(MusicPlatform.migu.accountId, isNull);
      // 三个都能在 AccountPlatform 里解析出来（解析不出就是 id 写错了）。
      for (final m in MusicPlatform.feedPlatforms) {
        expect(AccountPlatform.byId(m.accountId!), isNotNull, reason: m.id);
      }
    });

    test('酷我 / 咪咕只有搜索，没有首页 feed；feedPlatforms 仍是三家', () {
      expect(MusicPlatform.kuwo.feed, isFalse);
      expect(MusicPlatform.migu.feed, isFalse);
      expect(
        [for (final p in MusicPlatform.feedPlatforms) p.id],
        ['wy', 'qq', 'kg'],
      );
      // 酷我的歌在播放链路上是裸数字 rid，fromRid 认不出 —— 这正是
      // musicBook 要把 sourceId 写成 'kw' 才能认出「这是一首歌」的原因。
      expect(MusicPlatform.fromRid('474678847'), isNull);
      expect(MusicPlatform.tryOf('kw'), MusicPlatform.kuwo);
    });

    test('tryOf 认不出返回 null，of 回落网易云', () {
      expect(MusicPlatform.tryOf('qq'), MusicPlatform.qq);
      // 'netease' 不是 id（id 是 'wy'），所以这里必须是 null —— 手改配置写
      // 全名的情况靠 resolve 的容错兜，不能靠 tryOf 宽容。
      expect(MusicPlatform.tryOf('netease'), isNull);
      expect(MusicPlatform.of('netease'), MusicPlatform.netease);
    });

    test('fromRid 只看前缀，认不出返回 null', () {
      expect(MusicPlatform.fromRid('qq:abc'), MusicPlatform.qq);
      expect(MusicPlatform.fromRid('kg:16FA'), MusicPlatform.kugou);
      expect(MusicPlatform.fromRid('wy:1234'), MusicPlatform.netease);
      expect(MusicPlatform.fromRid('e:101176'), isNull);
      expect(MusicPlatform.fromRid(''), isNull);
    });
  });

  group('MusicSources.resolve', () {
    test('两个键都空 = 从没设置过 = 三平台全开、按枚举序', () {
      final s = MusicSources.resolve();
      expect(s.enabledIds, ['wy', 'qq', 'kg']);
      expect(s.orderIds, ['wy', 'qq', 'kg']);
    });

    test('启用集合按顺序表排，而不是按用户点的先后', () {
      final s = MusicSources.resolve(
        enabledIds: ['kg', 'wy'],
        orderIds: ['wy', 'qq', 'kg'],
      );
      expect(s.enabledIds, ['wy', 'kg']);
      expect(s.orderIds, ['wy', 'qq', 'kg']);
    });

    test('顺序表里认不出的 id 丢掉，漏掉的平台补末尾', () {
      final s = MusicSources.resolve(
        enabledIds: ['wy'],
        orderIds: ['qq', 'kugou', 'wy'],
      );
      // 'kugou' 不是 id（正确写法是 'kg'）→ 丢掉；netease 与 kugou 补末尾。
      expect(s.orderIds, ['qq', 'wy', 'kg']);
      expect(s.enabledIds, ['wy']);
    });

    test('启用的 id 一个都对不上 → 全开（不能让首页空白）', () {
      final s = MusicSources.resolve(enabledIds: ['netease', 'xiami']);
      expect(s.enabledIds, ['wy', 'qq', 'kg']);
    });

    test('启用的 id 只认得出一个时只开一个', () {
      final s = MusicSources.resolve(enabledIds: ['netease', 'kg']);
      expect(s.enabledIds, ['kg']);
    });
  });

  group('MusicSources 交互', () {
    test('isOn / canTurnOff：只剩一个时不许关', () {
      const one = MusicSources(
        enabled: [MusicPlatform.qq],
        order: [MusicPlatform.netease, MusicPlatform.qq, MusicPlatform.kugou],
      );
      expect(one.isOn(MusicPlatform.qq), isTrue);
      expect(one.isOn(MusicPlatform.kugou), isFalse);
      expect(one.canTurnOff(MusicPlatform.qq), isFalse);
      // 对没开的平台来说「关掉」是空操作，不能算禁止。
      expect(one.canTurnOff(MusicPlatform.netease), isTrue);
      // 关最后一个要原样返回（同一个对象，免得界面白刷一次）。
      expect(identical(one.toggle(MusicPlatform.qq), one), isTrue);
    });

    test('toggle 打开会插回顺序表里的位次，不是排到最后', () {
      final s = MusicSources.defaults
          .toggle(MusicPlatform.qq)
          .toggle(MusicPlatform.qq);
      expect(s.enabledIds, ['wy', 'qq', 'kg']);

      final mid = MusicSources.defaults.toggle(MusicPlatform.qq);
      expect(mid.enabledIds, ['wy', 'kg']);
      final back = mid.toggle(MusicPlatform.qq);
      expect(back.enabledIds, ['wy', 'qq', 'kg']);
    });

    test('reorder 挪顺序同时重排启用集合，且不丢平台', () {
      final s = MusicSources.defaults.reorder([
        MusicPlatform.kugou,
        MusicPlatform.netease,
        MusicPlatform.qq,
      ]);
      expect(s.orderIds, ['kg', 'wy', 'qq']);
      expect(s.enabledIds, ['kg', 'wy', 'qq']);
    });

    test('reorder 传入残缺列表时把漏掉的补在末尾', () {
      final s = MusicSources.defaults.reorder([MusicPlatform.kugou]);
      expect(s.orderIds, ['kg', 'wy', 'qq']);
      expect(s.enabledIds, ['kg', 'wy', 'qq']);
    });

    test('chipLabel：多平台念首选平台与源数，单平台只说名字', () {
      // 多平台时把首选平台念出来：拖动账号顺序后这一行会跟着变，
      // 排序才看得见（旧值「三平台 / 网易云 · 酷狗」看不出谁在前面）。
      expect(MusicSources.defaults.chipLabel, '网易云优先 · 3源');
      const one = MusicSources(
        enabled: [MusicPlatform.kugou],
        order: [MusicPlatform.netease, MusicPlatform.qq, MusicPlatform.kugou],
      );
      expect(one.chipLabel, '酷狗');
      final two = MusicSources.defaults.toggle(MusicPlatform.qq);
      expect(two.chipLabel, '网易云优先 · 2源');
      // 把酷狗拖到第一位：标签立刻改口。
      final reordered = MusicSources.defaults.reorder([
        MusicPlatform.kugou,
        MusicPlatform.netease,
        MusicPlatform.qq,
      ]);
      expect(reordered.chipLabel, '酷狗优先 · 3源');
    });
  });

  group('secureImageUrl', () {
    test('酷我老图床 sycdn 只有 http，换成同路径的 kuwo.cn 再升 https', () {
      expect(
        secureImageUrl(
          'http://img1.sycdn.kuwo.cn/star/albumcover/240/s4s43/80/1.jpg',
        ),
        'https://img1.kuwo.cn/star/albumcover/240/s4s43/80/1.jpg',
      );
      // 已经是 https 的 sycdn 同样要搬主机（https 版域名解析不了）。
      expect(
        secureImageUrl('https://img3.sycdn.kuwo.cn/a/b.jpg'),
        'https://img3.kuwo.cn/a/b.jpg',
      );
    });

    test('其它域名只升级协议，主机与路径一个字都不改', () {
      expect(
        secureImageUrl('http://p1.music.126.net/x.jpg'),
        'https://p1.music.126.net/x.jpg',
      );
      expect(
        secureImageUrl('//img4.kuwo.cn/a.jpg'),
        'https://img4.kuwo.cn/a.jpg',
      );
      expect(secureImageUrl(''), '');
      expect(
        secureImageUrl('https://y.gtimg.cn/a.jpg'),
        'https://y.gtimg.cn/a.jpg',
      );
    });
  });

  group('coverRequestUrl', () {
    test('网易云：没 param 就补、有就替换成就近档', () {
      expect(
        coverRequestUrl('http://p1.music.126.net/a.jpg', px: 132),
        'https://p1.music.126.net/a.jpg?param=200y200',
      );
      expect(
        coverRequestUrl(
          'https://p1.music.126.net/a.jpg?param=1000y1000',
          px: 540,
        ),
        'https://p1.music.126.net/a.jpg?param=600y600',
      );
    });

    test('酷狗：{size} 与 softhead 换成真实存在的档位', () {
      expect(
        coverRequestUrl('http://imge.kugou.com/stdmusic/{size}/a.jpg', px: 132),
        'https://imge.kugou.com/stdmusic/240/a.jpg',
      );
      expect(
        coverRequestUrl(
          'http://singerimg.kugou.com/uploadpic/softhead/1024/a.jpg',
          px: 132,
        ),
        'https://singerimg.kugou.com/uploadpic/softhead/480/a.jpg',
      );
    });

    test('酷我：starheads / albumcover 换档并搬主机', () {
      expect(
        coverRequestUrl(
          'http://img2.kuwo.cn/star/starheads/1000/a.jpg',
          px: 132,
        ),
        'https://img2.kuwo.cn/star/starheads/240/a.jpg',
      );
    });

    test('QQ：T00xRwxH 换档', () {
      expect(
        coverRequestUrl(
          'https://y.gtimg.cn/music/photo_new/T001R300x300M000abc.jpg',
          px: 132,
        ),
        'https://y.gtimg.cn/music/photo_new/T001R150x150M000abc.jpg',
      );
    });

    test('QQ 歌单/榜单封面（T003）最大只到 500，不许要 800（会 404）', () {
      expect(
        coverRequestUrl(
          'https://y.gtimg.cn/music/photo_new/T003R300x300M000abc.jpg',
          px: 540,
        ),
        'https://y.gtimg.cn/music/photo_new/T003R500x500M000abc.jpg',
      );
      // 歌手头像（T001）仍按大图取 800。
      expect(
        coverRequestUrl(
          'https://y.gtimg.cn/music/photo_new/T001R300x300M000abc.jpg',
          px: 540,
        ),
        'https://y.gtimg.cn/music/photo_new/T001R800x800M000abc.jpg',
      );
    });

    test('未知域名、空串、自建库原样返回', () {
      expect(
        coverRequestUrl('https://example.com/a.jpg', px: 132),
        'https://example.com/a.jpg',
      );
      expect(coverRequestUrl('', px: 132), '');
      expect(
        coverRequestUrl(
          'https://nas.local/rest/getCoverArt.view?id=1',
          px: 132,
        ),
        'https://nas.local/rest/getCoverArt.view?id=1',
      );
    });
  });
}
