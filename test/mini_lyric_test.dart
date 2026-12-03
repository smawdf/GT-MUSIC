import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/active_lyric_controller.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/models.dart';
import 'package:gt_listen/music_lyrics.dart';
import 'package:gt_listen/state.dart';
import 'package:gt_listen/ui/common.dart';
import 'package:gt_listen/ui/mini_lyric.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放条第二行的歌词：取到词就显示当前这句，没有词/还没起唱就退回歌手。
void main() {
  // findLyrics 有进程级缓存，用例之间必须清干净。
  setUp(clearLyricFallbackCache);

  final lrc = LyricParser.parse('[00:01.00]第一句\n[00:10.00]第二句');

  Widget host({
    String rid = 'wy:1',
    String title = '晴天',
    String artist = '周杰伦',
    Duration position = const Duration(seconds: 11),
    String fallback = '周杰伦',
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 260,
          child: MiniLyricLine(
            rid: rid,
            title: title,
            artist: artist,
            position: position,
            duration: const Duration(seconds: 200),
            fallback: fallback,
            style: const TextStyle(fontSize: 11, color: Colors.black),
            loader: (id) async => lrc,
          ),
        ),
      ),
    );
  }

  testWidgets('取到词：第二行是当前这句，不是歌手', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(find.text('第二句'), findsOneWidget);
    expect(find.text('周杰伦'), findsNothing);
  });

  testWidgets('还没唱到第一行：留在歌手', (tester) async {
    await tester.pumpWidget(host(position: Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('第一句'), findsNothing);
  });

  testWidgets('听书 rid（没有音乐前缀）不联网，直接是歌手', (tester) async {
    await tester.pumpWidget(host(rid: 'kw:888', fallback: '张三 · 第3回'));
    await tester.pumpAndSettle();

    expect(find.text('张三 · 第3回'), findsOneWidget);
  });

  testWidgets('换歌后旧词立刻消失，不会残留到新歌头几帧', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.text('第二句'), findsOneWidget);

    // 新歌的 loader 永远返回空：换歌当帧旧的「第二句」必须已经不在。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: MiniLyricLine(
              rid: 'wy:2',
              title: '七里香',
              artist: '周杰伦',
              position: const Duration(seconds: 5),
              duration: const Duration(seconds: 200),
              fallback: '周杰伦',
              style: const TextStyle(fontSize: 11),
              loader: (id) async => Lrc.empty,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('第二句'), findsNothing);
    expect(find.text('周杰伦'), findsOneWidget);
  });

  /// 真机上这条歌词是长在胶囊第二行里的，整条一起 pump 一遍确认接线没断。
  testWidgets('整条胶囊：音乐模式第二行换成歌词', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final state = AppState();
    state.db['m1'] = BookAudio(
      id: 'm1',
      albumId: 1,
      title: '晴天',
      artist: '周杰伦',
      total: 1,
      cover: '',
      palette: null,
      episodes: [Episode(index: 1, rid: 'wy:1', name: '晴天', duration: 215)],
    );
    state.setBook('m1');
    state.position = const Duration(seconds: 50);
    state.duration = const Duration(seconds: 200);

    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        theme: const GlassThemeData(
          light: GlassThemeVariant.minimal,
          dark: GlassThemeVariant.minimal,
        ),
        child: ModeScope(
          controller: ModeController(AppMode.music),
          child: MaterialApp(
            home: Scaffold(
              body: MiniPlayerCapsule(
                state: state,
                bookId: state.bookId,
                onOpen: () {},
                onToggle: () {},
                onNext: () {},
                lyricLoader: (id) async => lrc,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第二句'), findsOneWidget);
    expect(find.text('周杰伦'), findsNothing);
    // 标题那行还在
    expect(find.text('晴天'), findsOneWidget);
  });

  /// 跑马灯当前平移量。溢出时才建 ClipRect > Transform；没溢出就是普通 Text。
  double marqueeOffset(WidgetTester tester) {
    final tr = tester.widget<Transform>(
      find
          .descendant(
            of: find.byType(ClipRect),
            matching: find.byType(Transform),
          )
          .first,
    );
    return tr.transform.getTranslation().x;
  }

  testWidgets('长句歌词半秒内开始滚，滚到尾巴就停住（不再来回弹）', (tester) async {
    // 迷你条的文字区实机只有 120~200dp：一句十四个字必然溢出。以前沿用的是
    // 标题那套节奏 —— 3 秒起跑等待 + 视口/13.5 的慢速 + 3 秒收尾 ≈ 一轮十秒，
    // 而一句歌词只挂三到五秒，于是屏幕上永远是被裁掉后半句的静止文字
    // （YG 2026-11-19 截图）。
    final long = LyricParser.parse('''
[00:01.00]我的周围帮我擦掉所有的痕迹
[00:20.00]第二句
''');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 130,
            child: MiniLyricLine(
              rid: 'wy:1',
              title: '冬天又来临',
              artist: '某某',
              position: const Duration(seconds: 2),
              duration: const Duration(seconds: 200),
              fallback: '某某',
              style: const TextStyle(fontSize: 11, color: Colors.black),
              loader: (id) async => long,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('我的周围帮我擦掉所有的痕迹'), findsOneWidget);
    // 起跑等待里停在起点（这一段是让人读开头的）。
    expect(marqueeOffset(tester), closeTo(0, 0.01));

    await tester.pump(const Duration(milliseconds: 600));
    final started = marqueeOffset(tester);
    expect(started, lessThan(-1), reason: '半秒内就该动起来');

    // 一轮之后停在尾巴上：不回位、不重放（循环会每两秒弹一次）。
    await tester.pump(const Duration(seconds: 2));
    final settled = marqueeOffset(tester);
    expect(settled, lessThan(started));
    await tester.pump(const Duration(seconds: 2));
    expect(marqueeOffset(tester), closeTo(settled, 0.01));
    expect(settled, lessThan(-5));
  });

  Widget single({
    Duration? duration = const Duration(seconds: 200),
    Duration position = const Duration(seconds: 11),
    required Future<Lrc> Function(int id) loader,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 260,
          child: MiniLyricLine(
            rid: 'wy:1',
            title: '晴天',
            artist: '周杰伦',
            position: position,
            duration: duration,
            fallback: '周杰伦',
            style: const TextStyle(fontSize: 11),
            chain: const [],
            loader: loader,
          ),
        ),
      ),
    );
  }

  testWidgets('开播那一刻再补一次：挂着播放条时那次没连上也能补回词', (tester) async {
    var calls = 0;
    Future<Lrc> loader(int id) async {
      calls++;
      if (calls == 1) throw StateError('cold start');
      return lrc;
    }

    await tester.pumpWidget(single(position: Duration.zero, loader: loader));
    await tester.pump();
    await tester.pump();
    expect(find.text('周杰伦'), findsOneWidget);
    expect(calls, 1);

    // 真开播：进度从 0 走起来，再问一次。
    await tester.pumpWidget(
      single(position: const Duration(seconds: 11), loader: loader),
    );
    await tester.pump();
    await tester.pump();
    expect(calls, 2);
    expect(find.text('第二句'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('校正量把当前句一起平移（与播放页同一份）', (tester) async {
    // [00:01] 第一句 / [00:10] 第二句，进度 10.5s → 第二句。
    // 校正 +2s（歌词整体延后）后第二句要 12s 才到，此刻应退回第一句 ——
    // 播放页调了校正、播放条却按原时间轴选句，两处就对不上了。
    Widget host(int offset) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 260,
          child: MiniLyricLine(
            rid: 'wy:1',
            title: '晴天',
            artist: '周杰伦',
            position: const Duration(milliseconds: 10500),
            duration: const Duration(seconds: 200),
            offsetMs: offset,
            fallback: '周杰伦',
            style: const TextStyle(fontSize: 11),
            chain: const [],
            loader: (id) async => lrc,
          ),
        ),
      ),
    );

    await tester.pumpWidget(host(0));
    await tester.pump();
    await tester.pump();
    expect(find.text('第二句'), findsOneWidget);

    await tester.pumpWidget(host(2000));
    await tester.pump();
    expect(find.text('第一句'), findsOneWidget);
    expect(find.text('第二句'), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('同一首歌拿到真实时长：已经取到的词不会被清掉', (tester) async {
    // 开播瞬间 state.duration 会从集表值换成真实值。旧逻辑把它当「换歌」，
    // 清空词再重取；那次重取只要失败，整首就停在歌手行（YG 2026-11-23）。
    var calls = 0;
    await tester.pumpWidget(
      single(
        loader: (id) async {
          calls++;
          return lrc;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('第二句'), findsOneWidget);
    expect(calls, 1);

    await tester.pumpWidget(
      single(
        duration: const Duration(seconds: 215),
        loader: (id) async {
          calls++;
          throw StateError('offline');
        },
      ),
    );
    await tester.pump();
    expect(find.text('第二句'), findsOneWidget, reason: '时长变了不该把词清掉');
    expect(calls, 1, reason: '有词就不必再问一次网络');

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('首次没连上：3 秒后自动重试，词能补上来', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      single(
        loader: (id) async {
          calls++;
          if (calls == 1) throw StateError('cold start');
          return lrc;
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('周杰伦'), findsOneWidget, reason: '第一次没连上，先留在歌手行');
    expect(calls, 1);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(calls, 2, reason: '「没连上」要补一次');
    expect(find.text('第二句'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('确实没收录：松一次时长后不再反复问', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      single(
        loader: (id) async {
          calls++;
          return Lrc.empty;
        },
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('周杰伦'), findsOneWidget);

    // 第一次空手会松掉时长再问一次（现场版差十几秒那类），之后就该收手。
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(calls, 2);

    await tester.pump(const Duration(seconds: 35));
    expect(calls, 2, reason: '查通了但没收录，再问同一家也是白问');

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('共享控制器：不自己取词，跟着控制器切行、统一繁简', (tester) async {
    final traditional = LyricParser.parse('[00:01.00]我們的愛\n[00:03.00]第二句');
    var loads = 0;
    final controller = ActiveLyricController(
      neteaseLoader: (id) async => traditional,
    );
    addTearDown(controller.dispose);
    controller.bindTrack(
      rid: 'wy:1',
      title: '测试歌名',
      duration: const Duration(seconds: 9),
    );
    controller.setPosition(const Duration(seconds: 2));
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: MiniLyricLine(
              rid: 'wy:1',
              title: '测试歌名',
              artist: '',
              position: const Duration(seconds: 2),
              duration: const Duration(seconds: 9),
              fallback: '歌手',
              style: const TextStyle(fontSize: 11),
              controller: controller,
              loader: (id) async {
                loads++;
                return Lrc.empty;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(loads, 0, reason: '有控制器就不再独立发起请求');
    expect(find.text('我们的爱'), findsOneWidget, reason: '繁简由控制器统一转');

    controller.setPosition(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('第二句'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });

  testWidgets('集表时长对不上：第二次放开时长才拿到词', (tester) async {
    // 兜底链按「歌名 + 歌手 + 时长」匹配，集表时长与真实音轨差十几秒时，
    // 正主那份词会被当成别人家的版本剔掉 —— 旧逻辑整首停在歌手行。
    var loose = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: MiniLyricLine(
              rid: 'kw:1',
              title: '污点证人 (Live)',
              artist: '薛之谦',
              position: const Duration(seconds: 11),
              duration: const Duration(seconds: 200),
              fallback: '薛之谦',
              style: const TextStyle(fontSize: 11),
              chain: <LyricFetcher>[_DurationStrictFetcher(lrc, () => loose++)],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('薛之谦'), findsOneWidget, reason: '带时长那次被剔掉');
    expect(loose, 0);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(loose, 1);
    expect(find.text('第二句'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });
}

/// 只在没有时长线索时才「收录」的那家：模拟按轨道时长匹配的兜底源。
class _DurationStrictFetcher implements LyricFetcher {
  _DurationStrictFetcher(this.lrc, this.onLoose);

  final Lrc lrc;
  final VoidCallback onLoose;

  @override
  String get name => 'strict';

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    if (q.duration != null) return null;
    onLoose();
    return lrc;
  }
}
