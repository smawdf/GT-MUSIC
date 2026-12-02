// 「换源试试」的判定核心：书名归一、回号对齐、20 秒时长闸、排序截断，
// 以及调度器在「某一路挂掉 / 超时 / 预算不够」时的行为。
//
// 全程离线：搜索器一律注入假实现，测试自己不建 HttpClient，也不碰真实目录 ——
// 兜底这块一旦联网就变成「有时红有时绿」，而它恰恰最需要确定性（换错一回
// 就是十几分钟文不对题）。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/failover.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/failover_sheet.dart';
import 'package:gt_listen/ui/play.dart';
import 'package:gt_listen/ui/sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 正在播的这一回：白眉大侠第 12 回，20 分钟整。
const Duration _mine = Duration(minutes: 20);
const String _epTitle = '三打白骨精';
const int _shown = 12;

FailoverCandidate _cand({
  String platform = RemoteBook.echo,
  String label = '回声',
  String rid = 'e:12',
  required String title,
  Duration? duration,
}) => FailoverCandidate(
  platform: platform,
  label: label,
  rid: rid,
  title: title,
  duration: duration,
);

/// 库里的书：3 回，第 2 回带实测时长（1200 秒）。
///
/// episodes 的位置就是 state.epIndex —— 换源换的是「这一回」，位置错一格
/// 换到的就是别的一回，所以测试里的书要和真实集表同形。
BookAudio _book() => const BookAudio(
  id: 'e1',
  albumId: 7152,
  title: '白眉大侠',
  artist: '单田芳',
  total: 3,
  cover: '',
  palette: CoverPalette.fallback,
  episodes: [
    Episode(displayNo: 1, index: 1, rid: 'e:1:1', name: '第1回 开封府', duration: 0),
    Episode(
      displayNo: 2,
      index: 2,
      rid: 'e:1:2',
      name: '第2回 三打白骨精',
      duration: 1200,
    ),
    Episode(displayNo: 3, index: 3, rid: 'e:1:3', name: '第3回 夜探', duration: 0),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('书名归一', () {
    test('剥掉「全集 / 完结 / 有声小说」这类发行尾巴', () {
      expect(normalizeBookTitle('白眉大侠 全集（完结）'), '白眉大侠');
      expect(normalizeBookTitle('有声小说：白眉大侠'), '白眉大侠');
    });

    test('演播者姓名不剥，靠包含关系仍认作同一本书', () {
      // 人名不按名录削：名录外的书名尾巴会被一起削掉，宁可留给包含关系判。
      expect(normalizeBookTitle('白眉大侠 单田芳演播'), '白眉大侠单田芳');
      expect(titlesAlike('白眉大侠 单田芳演播', '白眉大侠'), isTrue);
    });

    test('包含但字不够的一律否决', () {
      // 「侠」包含在「白眉大侠」里，可它不是一本书。
      expect(titlesAlike('白眉大侠', '侠'), isFalse);
      // 两个字，但不是子串（「大眉」不是「白眉大侠」的一段）。
      expect(titlesAlike('白眉大侠', '大眉'), isFalse);
      expect(titlesAlike('白眉大侠', '乱世枭雄'), isFalse);
      expect(titlesAlike('白眉大侠', '白眉大侠续集'), isTrue);
      expect(titlesAlike('白眉大侠续集', '白眉大侠'), isTrue);
    });
  });

  group('回号', () {
    test('取回次用的是 Episode 那一套规则，不再写第二套正则', () {
      expect(episodeNumberOf('第12回 三打白骨精'), 12);
      expect(episodeNumberOf('白眉大侠0013'), 13);
      expect(episodeNumberOf('三打白骨精'), isNull);
    });
  });

  group('时长闸（20 秒容差）', () {
    FailoverCandidate near(int seconds) => _cand(
      platform: RemoteBook.kuwoTs,
      label: '酷我听书',
      rid: 't:12',
      title: '第12回 三打白骨精',
      duration: _mine + Duration(seconds: seconds),
    );

    test('差 19 秒仍是同一回，理由里写清差了几秒', () {
      final c = near(19);
      expect(
        scoreCandidate(
          c,
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        ),
        isNotNull,
      );
      expect(
        matchReasons(
          c,
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        ),
        contains('时长差 19 秒'),
      );
    });

    test('差 20 秒正好踩线，仍然放行', () {
      expect(
        scoreCandidate(
          near(20),
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        ),
        isNotNull,
      );
    });

    test('差 21 秒直接否决，标题对得再准也不出现', () {
      final c = near(21);
      expect(
        scoreCandidate(
          c,
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        ),
        isNull,
      );
      expect(
        rankCandidates(
          [c],
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        ),
        isEmpty,
      );
    });

    test('当前回时长未知不否决，但比时长吻合的低一档', () {
      final exact = _cand(title: '第12回 三打白骨精', duration: _mine);
      final noDur = _cand(
        platform: RemoteBook.qtfm,
        label: '蜻蜓',
        rid: 'q:12',
        title: '第12回 三打白骨精',
      );
      final exactScore = scoreCandidate(
        exact,
        episodeTitle: _epTitle,
        shownIndex: _shown,
        duration: _mine,
      );
      final unknownScore = scoreCandidate(
        noDur,
        episodeTitle: _epTitle,
        shownIndex: _shown,
        duration: null,
      );
      expect(unknownScore, isNotNull);
      expect(exactScore, isNotNull);
      expect(unknownScore, lessThan(exactScore!));
      // 候选自己没报时长，不等于 0 秒：那是「不知道」，不该被当成「很短」。
      expect(
        scoreCandidate(
          noDur,
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        ),
        isNotNull,
      );
    });
  });

  group('排序与截断', () {
    test('时长吻合 > 回号吻合 > 标题相似，最多摆三个', () {
      final raw = <FailoverCandidate>[
        _cand(rid: 'e:12', title: '第12回 三打白骨精', duration: _mine),
        // 同一家源里的重复上传：内容一样、rid 不同，不该占掉别家源的位置。
        _cand(
          rid: 'e:12b',
          title: '第12回 三打白骨精（重传）',
          duration: _mine + const Duration(seconds: 14),
        ),
        _cand(
          platform: RemoteBook.kuwoTs,
          label: '酷我听书',
          rid: 't:12',
          title: '第12回 三打白骨精',
          duration: _mine + const Duration(seconds: 15),
        ),
        _cand(
          platform: RemoteBook.qtfm,
          label: '蜻蜓',
          rid: 'q:12',
          title: '三打白骨精',
          duration: _mine,
        ),
        _cand(
          platform: RemoteBook.bili,
          label: 'B站',
          rid: 'v:12',
          title: '第12回',
        ),
      ];
      final ranked = rankCandidates(
        raw,
        episodeTitle: _epTitle,
        shownIndex: _shown,
        duration: _mine,
      );
      expect(ranked, hasLength(CROSS_PLATFORM_MAX_CANDIDATES));
      expect(ranked.map((c) => c.platform).toList(), <String>[
        RemoteBook.echo,
        RemoteBook.kuwoTs,
        RemoteBook.qtfm,
      ]);
      // 同一家源只留一条：两条回声都摆出来，用户挑的其实是白挑。
      expect(ranked.where((c) => c.platform == RemoteBook.echo), hasLength(1));
      expect(ranked.first.rid, 'e:12');
    });

    test('时长对得上的压过标题更像的那条', () {
      final byTitle = _cand(
        platform: RemoteBook.qtfm,
        label: '蜻蜓',
        rid: 'q:12',
        title: '三打白骨精',
        duration: _mine + const Duration(seconds: 11),
      );
      final byDuration = _cand(
        platform: RemoteBook.kuwoTs,
        label: '酷我听书',
        rid: 't:12',
        title: '第12回',
        duration: _mine,
      );
      // 输入顺序故意反过来：排的是分数，不是谁先进列表。
      final ranked = rankCandidates(
        [byTitle, byDuration],
        episodeTitle: _epTitle,
        shownIndex: _shown,
        duration: _mine,
      );
      expect(ranked.first.rid, 't:12');
    });
  });

  group('调度器', () {
    FailoverPath path(
      String platform,
      String label,
      CatalogSearch search, {
      int requests = 2,
    }) => FailoverPath(
      platform: platform,
      label: label,
      search: search,
      requests: requests,
    );

    Future<List<FailoverCandidate>> ask(FailoverService svc) =>
        svc.findAlternatives(
          bookTitle: '白眉大侠',
          episodeTitle: _epTitle,
          shownIndex: _shown,
          duration: _mine,
        );

    test('某一路抛错不影响别的路', () async {
      final svc = FailoverService(
        paths: <FailoverPath>[
          path(
            RemoteBook.echo,
            '回声',
            (b, e, i) async => throw StateError('回声挂了'),
          ),
          path(
            RemoteBook.kuwoTs,
            '酷我听书',
            (b, e, i) async => <FailoverCandidate>[
              _cand(
                platform: RemoteBook.kuwoTs,
                label: '酷我听书',
                rid: 't:12',
                title: '第12回 三打白骨精',
                duration: _mine,
              ),
            ],
          ),
        ],
      );
      addTearDown(svc.dispose);
      final hits = await ask(svc);
      expect(hits.map((c) => c.platform).toList(), <String>[RemoteBook.kuwoTs]);
    });

    test('某一路不回来也不会拖住其他路', () async {
      final hang = Completer<List<FailoverCandidate>>();
      final svc = FailoverService(
        paths: <FailoverPath>[
          path(RemoteBook.echo, '回声', (b, e, i) => hang.future),
          path(
            RemoteBook.kuwoTs,
            '酷我听书',
            (b, e, i) async => <FailoverCandidate>[
              _cand(
                platform: RemoteBook.kuwoTs,
                label: '酷我听书',
                rid: 't:12',
                title: '第12回 三打白骨精',
                duration: _mine,
              ),
            ],
          ),
        ],
        perPathTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(svc.dispose);
      final watch = Stopwatch()..start();
      final hits = await ask(svc);
      watch.stop();
      expect(hits, isNotEmpty);
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
    });

    test('请求预算装不下的一路，连发都不发', () async {
      final asked = <String>[];
      FailoverPath stub(String platform) =>
          path(platform, platform, (b, e, i) async {
            asked.add(platform);
            return const <FailoverCandidate>[];
          }, requests: 3);
      final svc = FailoverService(
        paths: <FailoverPath>[
          stub('a'),
          stub('b'),
          stub('c'),
          stub('d'),
          stub('e'),
        ],
        maxRequests: 8,
      );
      addTearDown(svc.dispose);
      await ask(svc);
      // 3 + 3 = 6 装得下，第三路要 9 次 → 超预算，直接不问。
      expect(asked, <String>['a', 'b']);
    });

    test('前三路都空才去问 B 站', () async {
      var biliAsked = 0;
      final svc = FailoverService(
        paths: <FailoverPath>[
          path(
            RemoteBook.echo,
            '回声',
            (b, e, i) async => const <FailoverCandidate>[],
          ),
          path(
            RemoteBook.kuwoTs,
            '酷我听书',
            (b, e, i) async => const <FailoverCandidate>[],
          ),
          path(
            RemoteBook.qtfm,
            '蜻蜓',
            (b, e, i) async => const <FailoverCandidate>[],
          ),
          path(RemoteBook.bili, 'B站', (b, e, i) async {
            biliAsked++;
            return <FailoverCandidate>[
              _cand(
                platform: RemoteBook.bili,
                label: 'B站',
                rid: 'v:12',
                title: '第12回 三打白骨精',
                duration: _mine,
              ),
            ];
          }),
        ],
      );
      addTearDown(svc.dispose);
      final hits = await ask(svc);
      expect(biliAsked, 1);
      expect(hits.single.platform, RemoteBook.bili);
    });

    test('前面有一家答上了就不去烦 B 站', () async {
      var biliAsked = 0;
      final svc = FailoverService(
        paths: <FailoverPath>[
          path(
            RemoteBook.echo,
            '回声',
            (b, e, i) async => <FailoverCandidate>[
              _cand(rid: 'e:12', title: '第12回 三打白骨精', duration: _mine),
            ],
          ),
          path(
            RemoteBook.kuwoTs,
            '酷我听书',
            (b, e, i) async => const <FailoverCandidate>[],
          ),
          path(
            RemoteBook.qtfm,
            '蜻蜓',
            (b, e, i) async => const <FailoverCandidate>[],
          ),
          path(RemoteBook.bili, 'B站', (b, e, i) async {
            biliAsked++;
            return const <FailoverCandidate>[];
          }),
        ],
      );
      addTearDown(svc.dispose);
      await ask(svc);
      expect(biliAsked, 0);
    });

    test('预算为零时一路都不发起，直接空手回来', () async {
      var asked = 0;
      final now = DateTime(2026, 10, 26, 20);
      final svc = FailoverService(
        paths: <FailoverPath>[
          path(RemoteBook.echo, '回声', (b, e, i) async {
            asked++;
            return const <FailoverCandidate>[];
          }),
        ],
        budget: Duration.zero,
        clock: () => now,
      );
      addTearDown(svc.dispose);
      expect(await ask(svc), isEmpty);
      expect(asked, 0);
    });
  });

  group('从搜索结果里挑书', () {
    RemoteBook remote(String id, String title, int count) => RemoteBook(
      id: id,
      title: title,
      artist: '',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      episodeCount: count,
    );

    test('同名的那条压过「续集」', () {
      final hits = <RemoteBook>[
        remote('c1', '白眉大侠续集', 100),
        remote('c2', '白眉大侠', 320),
      ];
      expect(pickRemoteBook(hits, '白眉大侠')?.id, 'c2');
    });

    test('同名两条取集数多的：一般才是全集本，回号才对得上', () {
      final hits = <RemoteBook>[
        remote('c1', '白眉大侠', 40),
        remote('c2', '白眉大侠', 320),
      ];
      expect(pickRemoteBook(hits, '白眉大侠')?.id, 'c2');
    });

    test('都不是这本书就交白卷', () {
      expect(
        pickRemoteBook(<RemoteBook>[remote('c9', '乱世枭雄', 320)], '白眉大侠'),
        isNull,
      );
    });
  });

  group('集表映射成候选', () {
    test('按回号定位那一回，rid 与时长原样带出', () {
      final hits = episodeCandidates(
        _book(),
        platform: RemoteBook.echo,
        label: '回声',
        shownIndex: 2,
        episodeTitle: _epTitle,
      );
      expect(hits, hasLength(1));
      expect(hits.single.rid, 'e:1:2');
      expect(hits.single.duration, _mine);
    });

    test('回号对不上时退回标题比，不按位置猜', () {
      // 另一家的集表可能多一集片头，整册错开一位；按位置取会稳定错一整回。
      final hits = episodeCandidates(
        _book(),
        platform: RemoteBook.echo,
        label: '回声',
        shownIndex: 9,
        episodeTitle: '第2回 三打白骨精',
      );
      expect(hits.single.rid, 'e:1:2');
    });

    test('没报时长的回目给 null，而不是 0 秒', () {
      final hits = episodeCandidates(
        _book(),
        platform: RemoteBook.echo,
        label: '回声',
        shownIndex: 1,
        episodeTitle: '开封府',
      );
      expect(hits.single.duration, isNull);
    });
  });

  group('换源落到库里的那一回', () {
    test('换掉的 rid 立刻可见，重开 App 仍然走换过的那一路', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.adoptRemote(_book());
      state.swapEpisodeRid(
        'e1',
        2,
        'k:9',
        title: '第2回 三打白骨精',
        duration: const Duration(minutes: 19),
      );
      expect(state.book('e1')!.at(2)!.rid, 'k:9');
      // 本地已经量到 1200 秒，对面报的 19 分钟不该把实测值改小。
      expect(state.book('e1')!.at(2)!.duration, 1200);

      // 换源记录是 unawaited 落盘的，等事件队列跑完再开一个新实例。
      await pumpEventQueue();

      final fresh = AppState();
      await fresh.loadSettings();
      // 远程集表回来的还是原生 rid，本地记录必须盖回去，否则又走死链路。
      fresh.adoptRemote(_book());
      expect(fresh.book('e1')!.at(2)!.rid, 'k:9');
    });

    test('回名是「12」这种空壳时才采用对面的真名', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = AppState();
      state.adoptRemote(
        const BookAudio(
          id: 'e2',
          albumId: 1,
          title: '岳飞传',
          artist: '刘兰芳',
          total: 1,
          cover: '',
          palette: CoverPalette.fallback,
          episodes: [
            Episode(
              displayNo: 1,
              index: 1,
              rid: 'e:2:1',
              name: '12',
              duration: 0,
            ),
          ],
        ),
      );
      state.swapEpisodeRid(
        'e2',
        1,
        't:1',
        title: '第12回 岳飞出世',
        duration: const Duration(minutes: 21),
      );
      expect(state.book('e2')!.at(1)!.name, '第12回 岳飞出世');

      // 用户已经认识的回名，不该因为换源被对面那种「12」改掉。
      state.adoptRemote(_book());
      state.swapEpisodeRid('e1', 2, 'k:9', title: '12');
      expect(state.book('e1')!.at(2)!.name, '第2回 三打白骨精');
    });
  });

  group('抽屉', () {
    Future<void> pumpSheet(
      WidgetTester tester, {
      required FailoverSearch search,
      ValueChanged<FailoverCandidate>? onPick,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: SheetPlate(
              dark: true,
              child: SizedBox(
                height: 520,
                child: FailoverSheetContent(
                  bookTitle: '白眉大侠',
                  episodeTitle: _epTitle,
                  shownIndex: _shown,
                  duration: _mine,
                  search: search,
                  onPick: onPick,
                ),
              ),
            ),
          ),
        ),
      );
      // AnimatedSwitcher 的加载 → 结果要 200ms；转圈是无限动画，不能 settle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('空结果是句人话，并且能再找一次', (tester) async {
      var calls = 0;
      await pumpSheet(
        tester,
        search: (b, e, i, d) async {
          calls++;
          return const <FailoverCandidate>[];
        },
      );
      expect(find.text('别的源站没找到这一回'), findsOneWidget);
      expect(calls, 1);

      await tester.tap(find.text('再找一次'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 2);
      expect(find.text('别的源站没找到这一回'), findsOneWidget);
    });

    testWidgets('候选行摆平台、时长与匹配理由，点行交回候选', (tester) async {
      FailoverCandidate? picked;
      await pumpSheet(
        tester,
        onPick: (c) => picked = c,
        search: (b, e, i, d) async => <FailoverCandidate>[
          _cand(rid: 'e:12', title: '第12回 三打白骨精', duration: _mine),
          _cand(
            platform: RemoteBook.qtfm,
            label: '蜻蜓',
            rid: 'q:12',
            title: '第12回 三打白骨精',
            duration: _mine + const Duration(seconds: 11),
          ),
        ],
      );
      expect(find.text('第12回 三打白骨精'), findsNWidgets(2));
      expect(find.textContaining('回声 · '), findsOneWidget);
      expect(find.textContaining('时长吻合'), findsOneWidget);
      expect(find.textContaining('时长差 11 秒'), findsOneWidget);

      await tester.tap(find.text('第12回 三打白骨精').first);
      await tester.pump();
      expect(picked?.rid, 'e:12');
    });
  });

  testWidgets('播放页失败态能点出「换源试试」，并且问到结果', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.adoptRemote(_book());
    state.bookId = 'e1';
    state.epIndex = 2;
    final player = PlayerService(state);
    player.lastError = '所有链路都失败';

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var calls = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(360, 720)),
        child: MaterialApp(
          home: PlayView(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            onOpenEpisodes: () {},
            onClose: () {},
            failoverSearch: (b, e, i, d) async {
              calls++;
              return const <FailoverCandidate>[];
            },
          ),
        ),
      ),
    );
    await tester.pump();

    // 重试仍在，换源是它右边那条备选。
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('换源试试'), findsOneWidget);
    expect(calls, 0);

    await tester.tap(find.text('换源试试'));
    await tester.pump();
    // 打开抽屉的动画 + 加载 → 结果的一次切换。
    await tester.pump(const Duration(milliseconds: 500));

    expect(calls, 1);
    expect(find.text('别的源站没找到这一回'), findsOneWidget);
  });
}
