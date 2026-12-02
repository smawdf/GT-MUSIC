// B 站这条线里能在单测里验的部分：WBI 签名、音轨选档、rid 编解码、
// 「搜索结果的听书过滤」与「合集摊平成回目」。
//
// 真实链路（playurl 取流、风控重试、游客 buvid 预热）用真机跑，不放这里 ——
// flutter_test 会把 HttpClient 换成 mock，想跑真网络就得关掉 mock，那等于让
// 单测依赖源站存活与风控脸色。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/bili.dart';
import 'package:gt_listen/bili_catalog.dart';
import 'package:gt_listen/qtfm_catalog.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> episode(String bvid, String cid, String part, int secs) =>
    <String, dynamic>{
      'bvid': bvid,
      'pages': [
        {'cid': int.parse(cid), 'part': part, 'duration': secs},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('WBI 签名', () {
    // 出处是 B 站前端的 encWbi：mixinKey 只取 imgKey+subKey 里混排表指到的
    // 那 32 个字符。表错一位签名就整体失效，所以钉死一组公开向量。
    const imgKey = '7cd084941338484aae1ad9425b84077c';
    const subKey = '4932caff0ff746eab6f01bf08b70ac45';

    test('mixinKey 按混排表取 32 位', () {
      final key = BiliWbi.mixinKey(imgKey, subKey);
      expect(key.length, 32);
      expect(key, 'ea1db124af3c7062474693fa704f4ff8');
    });

    test('签名确定性：同 wts 同参数必得同串', () {
      final a = BiliWbi.signQuery(
        {'bvid': 'BV1xx411c7mD', 'cid': '123456'},
        'k' * 32,
        wts: 1700000000,
      );
      final b = BiliWbi.signQuery(
        {'cid': '123456', 'bvid': 'BV1xx411c7mD'},
        'k' * 32,
        wts: 1700000000,
      );
      expect(a, b, reason: '参数顺序不该影响签名');
      expect(
        a.startsWith('bvid=BV1xx411c7mD&cid=123456&wts=1700000000&w_rid='),
        isTrue,
      );
      final query = a.substring(0, a.indexOf('&w_rid='));
      expect(
        a,
        endsWith(md5.convert(utf8.encode('$query${'k' * 32}')).toString()),
      );
    });

    test('值里的 !\'()* 先剔再编码，空格是 %20', () {
      final signed = BiliWbi.signQuery(
        {'keyword': "a!b'c(d)e*f g"},
        'k' * 32,
        wts: 1,
      );
      expect(signed, startsWith('keyword=abcdef%20g&wts=1&w_rid='));
    });

    test('普通查询串按键排序、不走签名', () {
      expect(BiliWbi.plainQuery({'b': '2', 'a': '1'}), 'a=1&b=2');
    });
  });

  group('rid 编解码', () {
    test('bili:BV号:cid 拆成两段', () {
      final p = BiliEndpoints.parseRid('bili:BV1xx411c7mD:123456');
      expect(p, isNotNull);
      expect(p!.bvid, 'BV1xx411c7mD');
      expect(p.cid, '123456');
      expect(
        BiliEndpoints.ridOf('BV1xx411c7mD', 123456),
        'bili:BV1xx411c7mD:123456',
      );
    });

    test('缺前缀、少一段、多一段、坏 BV 号、坏 cid 都拒', () {
      expect(BiliEndpoints.parseRid('BV1xx411c7mD:123456'), isNull);
      expect(BiliEndpoints.parseRid('bili:BV1xx411c7mD'), isNull);
      expect(BiliEndpoints.parseRid('bili:BV1xx411c7mD:1:2'), isNull);
      expect(BiliEndpoints.parseRid('bili:1xx411c7mD:123'), isNull);
      expect(BiliEndpoints.parseRid('bili:BV1xx411c7mD:abc'), isNull);
      expect(BiliEndpoints.parseRid(''), isNull);
    });

    test('三个源的 accepts 互不抢单', () {
      expect(BiliEndpoints.accepts('bili:BV1xx411c7mD:123456'), isTrue);
      expect(BiliEndpoints.accepts('q:456275:23667361'), isFalse);
      expect(BiliEndpoints.accepts('331:1'), isFalse);
      expect(BiliEndpoints.accepts('105284833'), isFalse);

      expect(QtfmCatalog.accepts('bili:BV1xx411c7mD:123456'), isFalse);
      // 回声那条正则（纯数字两段）不能吃下 B 站的复合 id。
      expect(
        RegExp(r'^\d+:\d+$').hasMatch('bili:BV1xx411c7mD:123456'),
        isFalse,
      );
    });
  });

  group('音轨选档', () {
    Map<String, dynamic> track(int bw, String url) => {
      'bandwidth': bw,
      'baseUrl': url,
    };

    test('dash.audio 取带宽最大的那条', () {
      final data = {
        'dash': {
          'audio': [
            track(30216, 'https://cdn/64k.m4s'),
            track(30280, 'https://cdn/192k.m4s'),
            track(30232, 'https://cdn/132k.m4s'),
          ],
        },
      };
      expect(BiliEndpoints.pickAudioUrl(data), 'https://cdn/192k.m4s');
    });

    test('普通音轨缺失时退 flac，再不行退 durl', () {
      expect(
        BiliEndpoints.pickAudioUrl({
          'dash': {
            'audio': [],
            'flac': {
              'audio': {'baseUrl': 'https://cdn/flac.m4s', 'bandwidth': 900000},
            },
          },
        }),
        'https://cdn/flac.m4s',
      );
      expect(
        BiliEndpoints.pickAudioUrl({
          'durl': [
            {'url': 'https://cdn/legacy.mp4'},
          ],
        }),
        'https://cdn/legacy.mp4',
      );
    });

    test('没有音轨返回 null（让调度器记失败，别拿空串当地址）', () {
      expect(BiliEndpoints.pickAudioUrl(const {}), isNull);
      expect(
        BiliEndpoints.pickAudioUrl({
          'dash': {'audio': []},
        }),
        isNull,
      );
    });
  });

  group('搜索结果的听书过滤', () {
    test('噪音词一票否决，时长再长也不行', () {
      expect(
        BiliCatalog.isAudiobook(title: '一口气看完《三体》全集 有声小说', seconds: 7200),
        isFalse,
      );
    });

    test('标题带特征词且 ≥300 秒才留', () {
      expect(
        BiliCatalog.isAudiobook(title: '单田芳评书《白眉大侠》第1回', seconds: 1500),
        isTrue,
      );
      expect(
        BiliCatalog.isAudiobook(title: '有声书《活着》试听', seconds: 180),
        isFalse,
      );
    });

    // 标题里自带「广播剧」时第一档就过了（≥300 秒）；typeid 这一档是给
    // 标题不起眼的动态漫留的口子，所以这里用不含特征词的标题来验它。
    test('typeid 195（广播剧）门槛 600 秒', () {
      expect(
        BiliCatalog.isAudiobook(title: '某某 第一季 第1集', typeid: 195, seconds: 900),
        isTrue,
      );
      expect(
        BiliCatalog.isAudiobook(title: '某某 第一季 第1集', typeid: 195, seconds: 300),
        isFalse,
      );
      expect(
        BiliCatalog.isAudiobook(title: '某某 第一季 第1集', typeid: 21, seconds: 900),
        isFalse,
      );
    });

    test('简介/标签带特征词时门槛升到 1800 秒', () {
      expect(
        BiliCatalog.isAudiobook(
          title: '三体 第一章',
          desc: '本书为有声小说连载',
          seconds: 2400,
        ),
        isTrue,
      );
      expect(
        BiliCatalog.isAudiobook(title: '三体 第一章', tag: '有声书', seconds: 900),
        isFalse,
      );
    });

    test('搜题材词本身可放宽，普通关键词不放宽', () {
      expect(
        BiliCatalog.isAudiobook(title: '长篇连播第3集', keyword: '评书', seconds: 2400),
        isTrue,
      );
      // 搜「三体」不是搜题材：2400 秒但标题没有任何听书特征，仍要挡掉。
      expect(
        BiliCatalog.isAudiobook(
          title: '三体 第一章 精读',
          keyword: '三体',
          seconds: 2400,
        ),
        isFalse,
      );
    });
  });

  test('时长串解析：12:34 / 1:02:03 / 脏数据', () {
    expect(BiliCatalog.parseDuration('12:34'), 754);
    expect(BiliCatalog.parseDuration('1:02:03'), 3723);
    expect(BiliCatalog.parseDuration('00:07'), 7);
    expect(BiliCatalog.parseDuration(''), 0);
    expect(BiliCatalog.parseDuration('abc'), 0);
  });

  test('搜索结果转 RemoteBook：去标签、补 https、标 bili 源', () {
    final book = BiliCatalog.parseSearchItem({
      'bvid': 'BV1xx411c7mD',
      'title': '单田芳评书<em class="keyword">白眉大侠</em>',
      'author': '评书小站',
      'description': '<em class="keyword">评书</em>连播',
      'pic': '//i0.hdslb.com/bfs/archive/x.jpg',
      'play': 123456,
      'duration': '24:05',
      'typeid': '21',
      'tag': '评书,单田芳',
    }, keyword: '白眉大侠');

    expect(book, isNotNull);
    expect(book!.title, '单田芳评书白眉大侠');
    expect(book.artist, '评书小站');
    expect(book.cover, 'https://i0.hdslb.com/bfs/archive/x.jpg');
    expect(book.sourceId, RemoteBook.bili);
    expect(book.localId, 'vBV1xx411c7mD');
    expect(book.heat, 123456);
  });

  test('不像书的搜索结果返回 null', () {
    expect(
      BiliCatalog.parseSearchItem({
        'bvid': 'BV1xx411c7mD',
        'title': '三分钟看完一部电影',
        'duration': '03:10',
      }),
      isNull,
    );
    expect(BiliCatalog.parseSearchItem(const {}), isNull);
  });

  // 音乐模式那一版：不做题材过滤，MV / 现场 / 翻唱都算素材（只要不是切片）。
  group('音乐模式的宽松搜索', () {
    test('MV 不是「书」也能过：不过题材过滤', () {
      final book = BiliCatalog.parseVideoItem({
        'bvid': 'BV1yy411c7mE',
        'title': 'Adele - Hello (Official Music Video)',
        'author': 'AdeleVEVO',
        'pic': '//i0.hdslb.com/bfs/archive/hello.jpg',
        'play': 98765432,
        'duration': '06:06',
      });
      expect(book, isNotNull);
      expect(book!.title, 'Adele - Hello (Official Music Video)');
      expect(book.artist, 'AdeleVEVO');
      expect(book.sourceId, RemoteBook.bili);
      expect(book.localId, 'vBV1yy411c7mE');
      expect(book.heat, 98765432);
    });

    test('切片（60 秒以下）与噪音词仍然丢', () {
      expect(
        BiliCatalog.parseVideoItem({
          'bvid': 'BV1yy411c7mF',
          'title': 'Adele Hello 副歌 15 秒',
          'duration': '00:15',
        }),
        isNull,
      );
      expect(
        BiliCatalog.parseVideoItem({
          'bvid': 'BV1yy411c7mG',
          'title': '鬼畜版 Hello',
          'duration': '04:20',
        }),
        isNull,
      );
      expect(BiliCatalog.parseVideoItem(const {}), isNull);
    });

    // 实测捞到的脏东西：柔术教学顶着一串外文标题，靠标题词猜不到，只能看分区。
    test('非音乐分区进不来，音乐分区不误杀', () {
      expect(
        BiliCatalog.parseVideoItem({
          'bvid': 'BV1jj411c7m1',
          'title': 'Adele Fornarino Overhook Closed Guard',
          'typeid': 238,
          'typename': '运动综合',
          'duration': '122:09',
        }),
        isNull,
      );
      expect(
        BiliCatalog.parseVideoItem({
          'bvid': 'BV1jj411c7m2',
          'title': 'sss英文儿歌之hello hello',
          'typeid': 27,
          'typename': '动画综合',
          'duration': '01:21',
        }),
        isNull,
      );
      // 钢琴教程卡：duration 直接报空，没有音频轨可拉
      expect(
        BiliCatalog.parseVideoItem({
          'bvid': 'BV1jj411c7m3',
          'title': '《搁浅》周杰伦-钢琴教程（4/5级）',
          'typeid': '',
          'duration': '',
        }),
        isNull,
      );
      // 盗版电影标题（分区是影视剪辑，那条路不能封）
      expect(
        BiliCatalog.parseVideoItem({
          'bvid': 'BV1jj411c7m4',
          'title': 'adaier【阿黛尔的生活】高清无删减',
          'typeid': 183,
          'typename': '影视剪辑',
          'duration': '283:16',
        }),
        isNull,
      );
      // 对照组：同是影视剪辑分区，纯享歌单必须留下（白名单会误杀它）
      final good = BiliCatalog.parseVideoItem({
        'bvid': 'BV1jj411c7m5',
        'title': '林俊杰歌单，一小时纯享版',
        'typeid': 183,
        'typename': '影视剪辑',
        'duration': '60:25',
        'play': 131159,
      });
      expect(good, isNotNull);
      expect(good!.title, '林俊杰歌单，一小时纯享版');
    });
  });

  group('合集摊平成回目', () {
    final book = RemoteBook(
      id: 'BV1xx411c7mD',
      title: '白眉大侠',
      artist: '单田芳',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.bili,
      episodeCount: 0,
    );

    test('ugc_season 按 sections → episodes → pages 原始顺序摊平', () {
      final audio = BiliCatalog.bookFromView(book, {
        'bvid': 'BV1xx411c7mD',
        'title': '白眉大侠 合集',
        'pic': '//i0.hdslb.com/bfs/archive/x.jpg',
        'owner': {'name': '评书小站'},
        'ugc_season': {
          'sections': [
            {
              'episodes': [
                episode('BV1aa411c7m1', '101', '第1回', 1500),
                episode('BV1aa411c7m2', '102', '第2回', 1600),
              ],
            },
            {
              'episodes': [episode('BV1aa411c7m3', '103', '第3回', 1700)],
            },
          ],
        },
      });

      expect(audio.id, 'vBV1xx411c7mD');
      expect(audio.title, '白眉大侠 合集');
      expect(audio.artist, '评书小站');
      expect(audio.cover, 'https://i0.hdslb.com/bfs/archive/x.jpg');
      expect(audio.episodes, hasLength(3));
      expect(audio.episodes.map((e) => e.name).toList(), ['第1回', '第2回', '第3回']);
      expect(audio.episodes.map((e) => e.rid).toList(), [
        'bili:BV1aa411c7m1:101',
        'bili:BV1aa411c7m2:102',
        'bili:BV1aa411c7m3:103',
      ]);
      expect(audio.episodes.first.duration, 1500);
    });

    test('没有合集就看 data.pages 分 P', () {
      final audio = BiliCatalog.bookFromView(book, {
        'bvid': 'BV1xx411c7mD',
        'pages': [
          {'cid': 201, 'part': '上半场', 'duration': 900},
          {'cid': 202, 'part': '下半场', 'duration': 950},
        ],
      });
      expect(audio.episodes, hasLength(2));
      expect(audio.episodes.map((e) => e.rid).toList(), [
        'bili:BV1xx411c7mD:201',
        'bili:BV1xx411c7mD:202',
      ]);
    });

    test('一条可取的分 P 都没有时抛错误，不返回空书', () {
      expect(
        () => BiliCatalog.bookFromView(book, {'bvid': 'BV1xx411c7mD'}),
        throwsA(isA<RemoteCatalogException>()),
      );
    });
  });

  group('搜索点开的那一条 = 起播点', () {
    final book = RemoteBook(
      id: 'BV1d4411N7zD',
      title: '【4K修复】周杰伦 - 晴天MV 2160P修复版',
      artist: '某UP',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.bili,
      episodeCount: 0,
    );

    test('合集照摊成集表，startIndex 指向被点的那条视频', () {
      final audio = BiliCatalog.bookFromView(book, {
        'bvid': 'BV1d4411N7zD',
        'cid': 317843818,
        'title': '【4K修复】周杰伦 - 晴天MV 2160P修复版',
        'duration': 317,
        'pic': '//i0.hdslb.com/bfs/archive/x.jpg',
        'owner': {'name': '修复区UP'},
        'ugc_season': {
          'sections': [
            {
              'episodes': [
                episode('BV1Ek4y1r7Rg', '460901307', '【4K修复】夜曲', 232),
                episode('BV1d4411N7zD', '317843818', '【4K修复】晴天', 317),
              ],
            },
          ],
        },
      });

      // 待播清单要能列出每一集：集表不砍。
      expect(audio.episodes, hasLength(2));
      // 但起播点是用户点的那一条，不是合集第 1 集。
      expect(audio.startIndex, 2);
      expect(audio.episodes[1].rid, 'bili:BV1d4411N7zD:317843818');
      expect(audio.title, '【4K修复】周杰伦 - 晴天MV 2160P修复版');
    });

    test('单条视频只有一回，名字用视频标题而不是分 P 的 part', () {
      final audio = BiliCatalog.bookFromView(book, {
        'bvid': 'BV1d4411N7zD',
        'cid': 317843818,
        'title': '【4K修复】周杰伦 - 晴天MV 2160P修复版',
        'duration': 317,
        'pages': [
          {'cid': 317843818, 'part': 'lv_0_20261031232938', 'duration': 317},
        ],
      });

      expect(audio.episodes, hasLength(1));
      expect(audio.startIndex, 1);
      expect(audio.episodes.single.name, '【4K修复】周杰伦 - 晴天MV 2160P修复版');
    });
  });

  group('请求头透传契约', () {
    test('Resolved 默认无头，带头的链路原样带出', () {
      final spec = SourceSpec(
        id: 'x',
        platform: 'p',
        name: 'n',
        desc: 'd',
        seed: 1,
        fetch: (rid) async => 'https://cdn/$rid',
      );
      expect(spec.headers, isEmpty);
      final plain = Resolved('https://cdn/a', spec, 10);
      expect(plain.headers, isEmpty);

      final withHeaders = SourceSpec(
        id: 'bili.playurl',
        platform: '哔哩哔哩',
        name: 'DASH 音轨',
        desc: 'd',
        seed: 90,
        headers: BiliEndpoints.playHeaders,
        fetch: (rid) async => 'https://cdn/$rid',
      );
      final tagged = Resolved(
        'https://cdn/a',
        withHeaders,
        10,
        headers: withHeaders.headers,
      );
      expect(tagged.headers['Referer'], 'https://www.bilibili.com/');
      expect(tagged.headers['User-Agent'], BiliEndpoints.desktopUa);
    });

    test('默认调度器里就有 bili 链路，且只认 bili: 开头的 rid', () {
      final router = SourceRouter();
      final spec = router.specs.firstWhere((s) => s.id == 'bili.playurl');
      expect(spec.headers['Referer'], BiliEndpoints.referer);
      expect(spec.trustedMaster, isTrue);
      expect(spec.handles('bili:BV1xx411c7mD:123456'), isTrue);
      expect(spec.handles('q:456275:23667361'), isFalse);
      expect(spec.handles('331:1'), isFalse);
    });
  });
}
