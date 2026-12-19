import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gt_listen/core/am_layout.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/player.dart';
import 'package:gt_listen/queue.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/am_chrome.dart';
import 'package:gt_listen/ui/am_transport.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/lyrics_view.dart';
import 'package:gt_listen/ui/music_queue_page.dart';
import 'package:gt_listen/ui/now_playing.dart';

/// 造一本「单集专辑」（音乐模式里每一首歌都是这个形状）。
BookAudio song(String id, String title, String artist, String rid) => BookAudio(
  id: id,
  albumId: 1,
  title: title,
  artist: artist,
  total: 1,
  cover: '',
  palette: null,
  episodes: [Episode(index: 1, rid: rid, name: title, duration: 215)],
);

void main() {
  late AppState state;
  late PlayerService player;
  late bool closed;

  setUp(() {
    // 书架历史/touchHistory 会去写 SharedPreferences，测试里必须打桩，
    // 否则 setBook 之后抛一个滞后的 MissingPluginException。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    state = AppState();
    state.db['m1'] = song('m1', '晴天', '周杰伦', 'kw:1');
    state.db['m2'] = song('m2', '稻香', '周杰伦', 'kw:2');
    state.setBook('m1');
    player = PlayerService(state);
    closed = false;
  });

  Future<void> pump(
    WidgetTester tester, {
    bool dark = true,
    ValueChanged<String>? onSearchArtist,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: Scaffold(
          body: NowPlaying(
            state: state,
            player: player,
            palette: CoverPalette.fallback,
            dark: dark,
            onClose: () => closed = true,
            onSearchArtist: onSearchArtist,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
  }

  testWidgets('队列按钮可切回歌曲并再次打开队列', (tester) async {
    state.queue.setList([const QueueItem('m1', 1), const QueueItem('m2', 1)]);
    await pump(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();
      expect(find.text('即将播放 · 1 首'), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.queue));
      await tester.pumpAndSettle();
      expect(find.text('即将播放 · 1 首'), findsNothing);
      expect(closed, isFalse);
    }
  });

  testWidgets('详情返回先回歌曲，歌曲态再交给外壳', (tester) async {
    await pump(tester);
    await tester.tap(find.byIcon(AppIcons.queue));
    await tester.pumpAndSettle();
    final page = tester.state<NowPlayingState>(find.byType(NowPlaying));
    expect(page.backToSong(), isTrue);
    await tester.pumpAndSettle();
    expect(page.backToSong(), isFalse);
    expect(closed, isFalse);
    await tester.tap(find.byType(CoverArt).first);
    await tester.pumpAndSettle();
    expect(page.backToSong(), isTrue);
    await tester.pumpAndSettle();
    expect(page.backToSong(), isFalse);
  });

  testWidgets('点歌手名：把歌手交给宿主去搜，不是点了没反应', (tester) async {
    final tapped = <String>[];
    await pump(tester, onSearchArtist: tapped.add);

    await tester.tap(find.text('周杰伦'));
    await tester.pump();

    expect(tapped, <String>['周杰伦']);
  });

  testWidgets('没挂宿主：歌手是纯文本，点了什么都不发生', (tester) async {
    await pump(tester);
    // 没有宿主就没有点击区：手势层不挂在歌手这行上，点了也不会崩。
    expect(find.byType(NowPlaying), findsOneWidget);
    await tester.tap(find.text('周杰伦'));
    await tester.pump();
    expect(find.text('周杰伦'), findsOneWidget);
    expect(closed, isFalse);
  });

  testWidgets('主态：抓手、大标题、歌手、两个时间标签、星标都在', (tester) async {
    await pump(tester);
    // 抓手是这一版的「顶行」：58×4 那根条取代了原来的「收起键 + 正在播放」。
    expect(find.byType(AmHandle), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('-3:35'), findsOneWidget, reason: '3:35 是那一首的总长');
    // 收藏从顶行搬到了歌名那一行的末端（MeiloX 的 Title.kt 同款），
    // 所以这里找的是星标，不再是心形。
    expect(find.byIcon(AppIcons.favorite), findsOneWidget);
    // 「…」全页只有一颗（歌名行末端）：底部那格换成了歌词快捷入口。
    expect(find.byIcon(AppIcons.more), findsOneWidget);
  });

  testWidgets('底部动作条：歌词 / 播放模式 / 待播清单，整行 0.5', (tester) async {
    await pump(tester);
    expect(find.byIcon(AppIcons.queue), findsOneWidget);
    expect(find.byIcon(AppIcons.playOrder), findsOneWidget);
    expect(find.byIcon(AppIcons.lyrics), findsOneWidget);
    expect(find.byIcon(AppIcons.more), findsOneWidget);
    // 次序照源码 LYRICS / PLAY_MODE / QUEUE：歌词最左、待播清单最右。
    final lyricsX = tester.getCenter(find.byIcon(AppIcons.lyrics)).dx;
    final modeX = tester.getCenter(find.byIcon(AppIcons.playOrder)).dx;
    final queueX = tester.getCenter(find.byIcon(AppIcons.queue)).dx;
    expect(lyricsX, lessThan(modeX));
    expect(modeX, lessThan(queueX));
    final row = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byIcon(AppIcons.queue),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(row.opacity, AmLayout.actionRowAlpha);
  });

  testWidgets('点底部的歌词键就进歌词态（不用先去点封面）', (tester) async {
    await pump(tester);
    // 封面态歌词面板已经挂载（取词提前跑），只是透明度 0、点不到 —— 这正是
    // 「点歌词不再先空白」的机制，所以这里断言「挂着但看不见」。
    expect(find.byType(LyricsPane), findsOneWidget);
    final hidden = tester.widget<Opacity>(
      find
          .ancestor(of: find.byType(LyricsPane), matching: find.byType(Opacity))
          .first,
    );
    expect(hidden.opacity, 0);
    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LyricsPane), findsOneWidget);
    // 走的是同一条路径：渐隐带的两个端点跟点封面进时一模一样。
    final pane = tester.widget<LyricsPane>(find.byType(LyricsPane));
    expect(pane.topFade, equals(AmLayout.lyricTopFade));
    expect(pane.bottomFade, equals(AmLayout.lyricBottomFade));
    // 控制区锚点也交给了歌词层，当前行才能落在可视窗口里，而不是视口中点。
    expect(pane.controlsTop, isNotNull);
  });

  testWidgets('切歌词不重建歌词面板：同一份 State，取词不会被重跑一遍', (tester) async {
    await pump(tester);
    final before = tester.state(find.byType(LyricsPane));
    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 舞台根节点从 GestureDetector 变回裸 Stack 时（旧写法），这棵子树会被
    // 整块卸载重建 —— 屏幕上先闪一句「正在取歌词…」再出词。
    expect(identical(before, tester.state(find.byType(LyricsPane))), isTrue);

    await tester.tap(find.bySemanticsLabel('退出歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(identical(before, tester.state(find.byType(LyricsPane))), isTrue);
  });

  testWidgets('歌词键是双向门：再点一次回封面，不是只能进不能出', (tester) async {
    await pump(tester);
    Future<double> paneOpacity() async {
      await tester.pump(const Duration(milliseconds: 700));
      final child = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byType(LyricsPane),
              matching: find.byType(Opacity),
            )
            .first,
      );
      return child.opacity;
    }

    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pump();
    expect(await paneOpacity(), 1);
    // 进歌词态后这颗键变成「选中态」= 白圆抠字，已经没有 Icon 字形了，
    // 所以第二次要点它的无障碍节点（退出歌词），而不是 find.byIcon。
    expect(find.byIcon(AppIcons.lyrics), findsNothing);
    await tester.tap(find.bySemanticsLabel('退出歌词'));
    await tester.pump();
    expect(await paneOpacity(), 0);
    // 只是回封面，不是把整页关掉。
    expect(closed, isFalse);
  });

  testWidgets('不分档的平台：胶囊挂源名，翻译成人话且不暴露 rid', (tester) async {
    // 酷我听书那条链路没有档位可选，胶囊只能报源名。
    state.db['t123'] = song('t123', '晴天', '周杰伦', 'kwts:123');
    state.setBook('t123');
    await pump(tester);
    // MeiloX 那个位置挂的是「高品质」；我们挂音源名（书是从哪个源出的）。
    expect(find.byType(AmSourceChip), findsOneWidget);
    expect(find.text('酷我听书'), findsOneWidget);
    expect(find.text('kwts:123'), findsNothing);
  });

  testWidgets('酷我的歌也有档位了：胶囊挂 320k，不再只报源名', (tester) async {
    await pump(tester);
    expect(find.byType(AmSourceChip), findsOneWidget);
    expect(find.text('320k'), findsOneWidget, reason: '酷我默认档 320k');
    expect(find.text('酷我音乐'), findsNothing, reason: '有档位就不摆源名了');
    expect(find.text('kw:1'), findsNothing);
  });

  testWidgets('网易云的歌，胶囊点开是「音质与换源」那张表', (tester) async {
    // 同一套 fixture 换成网易云的 rid：默认档无损写在胶囊上。
    state.db['m1'] = song('m1', '晴天', '周杰伦', 'wy:1');
    state.setBook('m1');
    await pump(tester);
    expect(find.byType(AmSourceChip), findsOneWidget);
    expect(find.text('无损'), findsOneWidget, reason: '默认档无损写在胶囊上');
    expect(find.text('网易云音乐'), findsNothing, reason: '有档位就不摆源名了');

    await tester.tap(find.byType(AmSourceChip));
    // 表里有一枚搜索转圈（无限动画），所以只推进固定帧，不用 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    // 一张表两半：上面换源、下面改档；档位那半的主语是「正在放的这首」。
    expect(find.text('音质与换源'), findsOneWidget);
    expect(find.text('播放音质 · 网易云'), findsOneWidget);
    // 胶囊上写 label（无损），表里那一行写的是人话（无损音质）+ 小牌 FLAC。
    expect(find.text('无损'), findsOneWidget, reason: '胶囊上那一档');
    expect(find.text('无损音质'), findsOneWidget, reason: '表里那一行');
    expect(find.text('FLAC'), findsOneWidget, reason: '左侧小牌');

    // 七档全在表上，128K 排最后 —— 先把它滚进视口再点（表比一屏高）。
    await tester.ensureVisible(find.text('标准音质'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('标准音质'));
    await tester.pump();
    expect(state.musicQualitySpec, 'wy:128k', reason: '按平台记，不动别的平台');
    // 换档会把当前这首重换一次链（测试里必然换不出来），提示条自带 2100ms 定时器，
    // 这里把它走完，否则测试结束时会报「还有 Timer 挂着」。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('更多弹层：Apple Music 分组菜单（曲目卡 + 一排快捷 + 音源行，零重复）', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byIcon(AppIcons.more).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    // 曲目卡 + 唯一一排高频动作（旧版这里是四宫格 + 胶囊条 + 九行平铺列表）。
    expect(
      find.byKey(const ValueKey<String>('more-track-header-card')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('more-quick-tile-strip')),
      findsOneWidget,
    );
    // 音源仍在表里（右侧报当前音源）。
    expect(find.text('音源'), findsOneWidget);
    // Apple Music 那颗 `•••` 没有标题栏、也没有手动排序栏。
    expect(find.text('更多操作'), findsNothing);
    // 「收藏」（播放页主按钮）、「收起播放页」（下滑即可）都不再重复摆一遍。
    expect(find.text('收藏'), findsNothing);
    expect(find.text('收起播放页'), findsNothing);
  });

  testWidgets('歌曲信息表：与标题重名的回目、与资源 ID 同号的专辑 ID 都不摆', (tester) async {
    await pump(tester);
    await tester.tap(find.byIcon(AppIcons.more).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.tap(find.text('歌曲信息'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('歌曲信息'), findsOneWidget);
    expect(find.text('标题'), findsOneWidget);
    expect(find.text('资源 ID'), findsOneWidget);
    expect(find.text('kw:1'), findsOneWidget);
    // 单集专辑的集名就是歌名、albumId 又是 rid 的尾段 —— 这两行都是重复，
    // 同一张表里摆两遍同样的字只会让人怀疑哪个是真的。
    expect(find.text('回目'), findsNothing);
    expect(find.text('专辑 ID'), findsNothing);
  });

  testWidgets(
    'lyrics controls start visible and toggle without leaving lyrics',
    (tester) async {
      await pump(tester);
      await tester.tap(find.byType(CoverArt));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(LyricsPane), findsOneWidget);
      final lyricsPane = tester.widget<LyricsPane>(find.byType(LyricsPane));
      expect(lyricsPane.topFade, equals(AmLayout.lyricTopFade));
      expect(lyricsPane.bottomFade, equals(AmLayout.lyricBottomFade));
      expect(closed, isFalse);
      final visibleTransport = find.byType(AppleMusicTransportButton).first;
      expect(
        tester
            .widgetList<IgnorePointer>(
              find.ancestor(
                of: visibleTransport,
                matching: find.byType(IgnorePointer),
              ),
            )
            .any((w) => w.ignoring),
        isFalse,
      );
      lyricsPane.onTap();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // 歌词态把舞台让给词。舞台化之后控制层不再从树里移除（移除会让整页
      // 重建），而是整层淡到 0 且不接手势 —— 源码 controlsShown 同样的效果。
      final transport = find.byType(AppleMusicTransportButton).first;
      final ops = tester
          .widgetList<Opacity>(
            find.ancestor(of: transport, matching: find.byType(Opacity)),
          )
          .map((w) => w.opacity);
      expect(ops.any((o) => o < 0.02), isTrue, reason: '歌词态控制层要淡到看不见');
      final ignores = tester.widgetList<IgnorePointer>(
        find.ancestor(of: transport, matching: find.byType(IgnorePointer)),
      );
      expect(ignores.any((w) => w.ignoring), isTrue, reason: '看不见的键不该接手势');
      // 小标题行与歌名行现在是**同一行**：同一块字从封面态一路长成歌词态那一行，
      // 所以整页只有一份 AmTitleRow，且它左侧已经长出 68dp 的封面格。
      // 早先这里是两块各自淡入，交点附近屏上会同时挂两份字、两颗星。
      final rows = tester.widgetList<AmTitleRow>(find.byType(AmTitleRow));
      expect(rows.length, 1, reason: '交叉淡入会在这里留下两份歌名');
      expect(rows.single.coverSlot, closeTo(AmLayout.lyricHeaderSize, 0.5));
      final rowRect = tester.getRect(find.byType(AmTitleRow));
      expect(
        rowRect.top,
        closeTo(42.0, 0.5),
        reason: '详情态小标题与小封面严格从 headerTop=42dp 起排',
      );

      await tester.tap(find.byType(AmHandle).first);
      // 回主态是 spring 落的。歌词层现在常挂载（提前取词），不再从树里卸掉：
      // 判断「看不见」改成看它那层 Opacity 是否淡到 0。
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      final paneAfter = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byType(LyricsPane),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(paneAfter.opacity, 0, reason: '回封面后歌词层淡到看不见');
      expect(find.text('晴天'), findsOneWidget);
      expect(closed, isFalse, reason: '先回主态，再点一次才关页');
    },
  );

  testWidgets('主态点抓手 = 关页（交给外面的壳子收回覆盖层）', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(AmHandle).first);
    await tester.pump(const Duration(milliseconds: 320));
    expect(closed, isTrue);
  });

  testWidgets('队列态：空队列给一句人话，不是空白', (tester) async {
    await pump(tester);
    state.queue.setList([]);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byIcon(AppIcons.queue));
    // 新起的 AnimationController 第一帧只打点不走值，队列层这一帧还是 0。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('待播清单是空的'), findsOneWidget);
    expect(find.text('即将播放 · 队列是空的'), findsOneWidget);
  });

  testWidgets('队列态：整张歌单都在，标题报数量', (tester) async {
    state.queue.setList([
      const QueueItem('m1', 1),
      const QueueItem('m2', 1),
    ], startAt: 0);
    await pump(tester);
    await tester.tap(find.byIcon(AppIcons.queue));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('即将播放 · 1 首'), findsOneWidget);
    expect(find.text('晴天'), findsWidgets);
    expect(find.text('稻香'), findsOneWidget);
  });

  testWidgets('队列态的重复/随机按钮改的是队列本身，不是局部状态', (tester) async {
    state.queue.setList([const QueueItem('m1', 1), const QueueItem('m2', 1)]);
    await pump(tester);
    await tester.tap(find.byIcon(AppIcons.queue));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    expect(state.queue.repeat, RepeatMode.all);
    // 主态的底部动作条里也有一个播放模式键（同一件事的另一个入口，两处现在
    // 用的是同一个 `repeat` 字形），所以这里点名点**队列页自己**那一颗。
    await tester.tap(
      find.descendant(
        of: find.byType(MusicQueuePage),
        matching: find.byIcon(AppIcons.playOrder),
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(state.queue.repeat, RepeatMode.one);
    expect(find.byIcon(AppIcons.repeatOne), findsWidgets);

    expect(state.queue.shuffle, isFalse);
    await tester.tap(find.byIcon(AppIcons.shuffle).last);
    await tester.pump(const Duration(milliseconds: 60));
    expect(state.queue.shuffle, isTrue);
  });

  testWidgets('星标写回 AppState', (tester) async {
    await pump(tester);
    expect(state.isFaved('m1'), isFalse);
    await tester.tap(find.byIcon(AppIcons.favorite));
    await tester.pump(const Duration(milliseconds: 60));
    expect(state.isFaved('m1'), isTrue);
    expect(find.byIcon(AppIcons.favoriteFilled), findsOneWidget);
  });

  testWidgets('暂停时封面缩到 0.88，播放时回到 1.0', (tester) async {
    // 暂停缩放并进了封面的舞台几何（amArtworkFrame 的 playbackScale），
    // 不再是外层 AnimatedScale —— 两层缩放相乘会缩过头。
    List<double?> ends() => tester
        .widgetList<TweenAnimationBuilder<double>>(
          find.byType(TweenAnimationBuilder<double>),
        )
        .map((w) => w.tween.end)
        .toList();

    state.markPlaying(false);
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 320));
    expect(ends(), contains(NowPlaying.artworkScalePaused));

    state.markPlaying(true);
    await tester.pump(const Duration(milliseconds: 320));
    expect(ends(), contains(1.0));
  });

  // 舞台几何统一由 AmLayout.playPlan 决定。这里量真实渲染出来的封面
  // RenderBox —— 只测纯函数等于没测接线，内层要是又套一道内距就白算了。
  // 一台设备一个用例：同一 binding 里来回改 surface 会让上一轮的树和新
  // constraints 抢同一帧，报出来的溢出是假警。
  for (final screen in const <Size>[
    Size(400, 869),
    Size(360, 640),
    Size(393, 852),
  ]) {
    testWidgets('封面边长吃 playPlan：${screen.width.toInt()}dp', (tester) async {
      tester.view.physicalSize = screen * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await pump(tester);
      final plan = AmLayout.playPlan(screen);
      final box = tester.getSize(find.byType(CoverArt));
      expect(box.width, closeTo(plan.side, 0.5), reason: '$screen 封面宽');
      expect(box.height, closeTo(plan.side, 0.5), reason: '$screen 封面高');
      // 控制区整体等比缩放，横向会跟着缩；进度条按 1/totalScale 放宽排，
      // 缩完正好等于「屏宽 − 2×封面内距」—— 与封面同一条竖线
      // （源码 progressInset 26 == artworkInset 26）。
      //
      // totalScale = controlsScale × plan.scale：内层按设计稿 321 排版，外层
      // 同时吃「矮屏收缩」和「以 360dp 为基准的等比」两层缩放。
      final bar = tester.getSize(
        find
            .byWidgetPredicate((w) => w.runtimeType.toString() == '_Scrubber')
            .first,
      );
      expect(
        bar.width,
        closeTo(
          (screen.width - 2 * plan.hPad) /
              (plan.controlsScale * plan.scale),
          1.0,
        ),
        reason: '$screen 进度条排布宽',
      );
      // 粗细是「上下」维度：常态 7（Apple Music 7 / 按下 12），不是 4。
      final track = tester.getSize(
        find
            .descendant(
              of: find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_Scrubber',
              ),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        track.height,
        closeTo(AmLayout.scrubHeightIdle, 0.1),
        reason: '$screen 轨道粗细',
      );
    });
  }

  testWidgets('拖动进度条会把 seek 交给播放器（不自己改状态）', (tester) async {
    await pump(tester);
    final box = tester.getRect(find.byType(NowPlaying));
    // 进度条在封面下方 28 + 标题两行之后，用几何位置抓它的中段。
    final y = box.height * 0.78;
    await tester.tapAt(Offset(box.center.dx, y));
    await tester.pump(const Duration(milliseconds: 60));
    // 真点下去会触发一次换链（kw: 现在有链路了），失败要记一笔可用性，
    // 那条记录是 800ms 防抖落盘 —— 把定时器走完，别留给 teardown 报挂。
    await tester.pump(const Duration(seconds: 1));
    // 没有音源时 seek 会失败，但这不该把页面炸掉。
    expect(tester.takeException(), isNull);
  });

  testWidgets('按下进度条只变粗，松手才 seek（弹簧 7→12）', (tester) async {
    await pump(tester);
    final scrub = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_Scrubber',
    );
    double trackHeight() => tester
        .getSize(
          find.descendant(of: scrub, matching: find.byType(Container)).first,
        )
        .height;

    expect(trackHeight(), closeTo(AmLayout.scrubHeightIdle, 0.1));

    // 直接取 _Scrubber 自己的矩形：800×600 的测试面比手机宽得多，
    // 按屏高百分比猜会落到传输排上（第一版就是这么踩空的）。
    final g = await tester.startGesture(tester.getCenter(scrub));
    // tap 与 drag 在竞技场里要先过上 100ms 的 press 超时，onTapDown 才发；
    // 发出来之后 spring 还要再跑一帧才动，所以分两次 pump。
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      trackHeight(),
      greaterThan(AmLayout.scrubHeightIdle + 1),
      reason: '按下要变粗（spring 到 12），不是原样不动',
    );

    await g.up();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(seconds: 1));
    expect(
      trackHeight(),
      closeTo(AmLayout.scrubHeightIdle, 0.5),
      reason: '松手要回到 7',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('音乐模式的歌词空态不许说「有声书」：rid 没解析出来也一样', (tester) async {
    // 冷启动恢复队列时 _ep 可能是 null → LyricsPane 收到 rid=''。
    // 以前「rid 前缀反推」会把这首歌当成有声书，空态写「有声书没有配套歌词」。
    state.db['m1'] = song('m1', '晴天', '周杰伦', '');
    // 换掉书目之后要重绑一次：共享歌词控制器是跟着 setBook / markProgress
    // 走的（`AppState.activeLyrics`），光改 db 里的字节它不知道这首换了。
    state.setBook('m1');
    await pump(tester);
    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('暂无歌词'), findsOneWidget);
    expect(find.textContaining('有声书'), findsNothing);
    expect(find.textContaining('正在匹配曲目信息'), findsOneWidget);
  });

  testWidgets('歌词键选中态：实心字形 + 提亮（行 α 0.5，选中 1.0）', (tester) async {
    await pump(tester);
    expect(find.byIcon(AppIcons.lyrics), findsOneWidget, reason: '主态是描边字形');
    expect(find.byIcon(AppIcons.lyricsFilled), findsNothing);

    await tester.tap(find.byIcon(AppIcons.lyrics));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 选中 = 换实心字形，不再是描边那一颗。
    expect(find.byIcon(AppIcons.lyricsFilled), findsOneWidget);
    expect(find.byIcon(AppIcons.lyrics), findsNothing);
    // 选中那颗回到 α1.0，另外两颗仍是整行的 0.5。
    final rowOpacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byIcon(AppIcons.lyricsFilled),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(rowOpacity.opacity, 1.0);
    final queueOpacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byIcon(AppIcons.queue),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(queueOpacity.opacity, AmLayout.actionRowAlpha);
    // 无障碍仍然报得出来，并且带「已选中」。
    final handle = tester.ensureSemantics();
    final data = tester
        .getSemantics(find.bySemanticsLabel('退出歌词'))
        .getSemanticsData();
    expect(
      data.flagsCollection.isSelected.toBoolOrNull(),
      isTrue,
      reason: '选中态要报给读屏（旧 hasFlag 已废弃，改用 flagsCollection）',
    );
    handle.dispose();
  });

  testWidgets('时间行：左侧 12 Medium，右侧「-剩余」11 Bold', (tester) async {
    await pump(tester);
    final elapsed = tester.widget<Text>(find.text('0:00'));
    expect(elapsed.style!.fontSize, AmLayout.timeSize);
    expect(elapsed.style!.fontWeight, FontWeight.w500);

    final remaining = tester.widget<Text>(find.text('-3:35'));
    expect(remaining.style!.fontSize, AmLayout.timeRemainingSize);
    expect(remaining.style!.fontWeight, FontWeight.w700);
    expect(remaining.style!.fontSize, lessThan(elapsed.style!.fontSize!));
  });

  testWidgets('进度条当 slider 暴露给读屏：百分比 + 增减动作', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester);
    final data = tester
        .getSemantics(find.bySemanticsLabel('播放进度'))
        .getSemanticsData();
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    expect(data.hasAction(SemanticsAction.decrease), isTrue);
    expect(data.value, '0%');
    expect(data.increasedValue, '5%');
    expect(data.decreasedValue, '0%');
    // 具体时间走 hint，读屏念得出来。
    expect(data.hint, '0:00');
    handle.dispose();
  });

  testWidgets('键盘：END 跳到末尾、← 退 5%', (tester) async {
    await pump(tester);
    final scrub = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_Scrubber',
    );
    // 先按一下让它拿焦点（真实使用里是手指按下/读屏聚焦）。
    await tester.tapAt(tester.getCenter(scrub));
    await tester.pump(const Duration(milliseconds: 60));

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('3:35'), findsOneWidget, reason: 'END 到 100%，总长 3:35');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('3:35'), findsNothing, reason: '← 要退 5%');
  });
}
