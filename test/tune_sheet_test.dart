import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/ios/app_icons.dart';
import 'package:gt_listen/ui/ios/kit.dart';
import 'package:gt_listen/music_platform.dart';
import 'package:gt_listen/music_quality.dart';
import 'package:gt_listen/music_qq.dart';
import 'package:gt_listen/music_search.dart';
import 'package:gt_listen/ui/tune_sheet.dart';

/// 音质胶囊那张表的契约。
///
/// 这张表最容易出的错是「看着对、点了不生效」：勾打错一档、点当前那首还去
/// 重载一次、换源回来的对象丢了 rid。三种都要被点到。
const String _qqBody =
    '{"code":0,"data":{"song":{"list":['
    '{"songmid":"003XCSJ32AN5od","songname":"透明","interval":217,'
    '"albumname":"摩天动物园","singer":[{"name":"G.E.M.邓紫棋"}]},'
    '{"songmid":"002second","songname":"透明 (Live)","interval":233,'
    '"albumname":"现场","singer":[{"name":"G.E.M.邓紫棋"}]},'
    '{"songmid":"003third","songname":"透明 (伴奏)","interval":217,'
    '"albumname":"","singer":[{"name":"G.E.M.邓紫棋"}]}'
    ']}}}';

/// 正在放的那首：QQ 平台，mid 与夹具第一首一致。
final String _nowRid = qqRid(
  '003XCSJ32AN5od',
  name: '透明',
  artist: 'G.E.M.邓紫棋',
  seconds: 217,
);

/// 让表走完「路由入场 + 首帧搜索落地」。
///
/// 刻意不用 pumpAndSettle：表里有一枚 CircularProgressIndicator，它不停排帧，
/// settle 永远等不到「没有待处理帧」那一刻。
Future<void> _settleSheet(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  await tester.pump();
}

/// 一个挂在屏幕上的「开表按钮」+ 已开那张表的挂起结果。
class _Probe {
  _Probe(this.tester);

  final WidgetTester tester;

  /// showModalBottomSheet 的 Future：表被 pop 之后才完成。
  Future<TunePick?>? pending;

  Future<void> open() async {
    await tester.tap(find.text('open'));
    await _settleSheet(tester);
  }

  /// 读这次的选择。表没关就永远等不到，所以只在「已经 pop」之后调。
  Future<TunePick?> result() async {
    final f = pending;
    return f == null ? null : await f;
  }
}

Future<_Probe> _mount(
  WidgetTester tester, {
  String? body,
  MusicQuality wanted = MusicQuality.k320,
  MusicQuality? actual,
  String? currentRid,
  Size size = const Size(420, 1200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final search = MusicSongSearch(
    getter: (uri, headers) async => body ?? _qqBody,
  );
  addTearDown(search.dispose);
  final probe = _Probe(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () {
                probe.pending = showTuneSheet(
                  context: ctx,
                  seed: '透明 G.E.M.邓紫棋',
                  currentRid: currentRid ?? _nowRid,
                  wanted: wanted,
                  actual: actual,
                  dark: false,
                  search: search,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return probe;
}

Future<void> _tapRow(WidgetTester tester, String label) async {
  final finder = find.text(label);
  expect(finder, findsOneWidget, reason: '行 $label 应该在表里');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settleSheet(tester);
}

void main() {
  testWidgets('打开就自动搜一次，候选按源站顺序摆出', (tester) async {
    final probe = await _mount(tester);
    await probe.open();

    expect(find.text('音质与换源'), findsOneWidget);
    expect(find.text('换源'), findsOneWidget);
    expect(find.text('QQ音乐 · 前 3 首结果'), findsOneWidget);
    expect(find.text('透明'), findsOneWidget);
    expect(find.text('透明 (Live)'), findsOneWidget);
    expect(find.textContaining('摩天动物园 · 3:37'), findsOneWidget);
    expect(find.text('播放音质 · QQ音乐'), findsOneWidget);
    // 七档一律摆出来，招牌顺序照 MeiloX 那张表：Master → Atmos → Hi-Res →
    // 24Bit → FLAC → 320K → 128K。
    const codes = <String>[
      'Master',
      'Atmos',
      'Hi-Res',
      '24Bit',
      'FLAC',
      '320K',
      '128K',
    ];
    for (final code in codes) {
      expect(find.text(code), findsOneWidget, reason: '小牌 $code 应该在表里');
    }
    // 每档一句人话，措辞与那张表对齐。
    const notes = <String>[
      '母带级音质',
      '沉浸式空间音频',
      '高解析度无损音频',
      '24 Bit 无损音质',
      '无损音质',
      '高品质音频',
      '标准音质',
    ];
    for (final note in notes) {
      expect(find.text(note), findsOneWidget, reason: '「$note」应该是一行的标题');
    }
    // 七档全可点：不再有「这个源最高只到 X」这种把降级规则抄进 UI 的说明。
    expect(find.textContaining('这个源最高只到'), findsNothing);
    // 勾只有一颗（wanted = 320K），其余六档各给一枚箭头；换源那行「就是它」用
    // 的是另一种勾图标。
    expect(find.byIcon(AppIcons.checkCircle), findsOneWidget);
    expect(find.byIcon(AppIcons.chevronRight), findsNWidgets(6));
    expect(find.byIcon(AppIcons.check), findsOneWidget);
  });

  // 360dp 是这台机器上真机的逻辑宽度（1440px / dpr 4）。「高解析度/高清环绕音质」
  // 在这条宽度上正好差 3dp 会在行里折成两行，七行就成了「七段说明」。
  testWidgets('窄屏 360dp 下七句标题都压成一行，不折行也不截字', (tester) async {
    final probe = await _mount(tester, size: const Size(360, 800));
    await probe.open();

    const notes = <String>[
      '母带级音质',
      '沉浸式空间音频',
      '高解析度无损音频',
      '24 Bit 无损音质',
      '无损音质',
      '高品质音频',
      '标准音质',
    ];
    for (final note in notes) {
      final text = tester.widget<Text>(find.text(note));
      expect(text.maxLines, 1, reason: '「$note」必须是一行（缩字，不折行）');
      expect(
        tester.getSize(find.text(note)).height < 34,
        isTrue,
        reason: '「$note」的行盒高度应该是一行字，不是两行',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('点音质档位回 TuneQualityPick', (tester) async {
    final probe = await _mount(tester);
    await probe.open();
    await _tapRow(tester, '无损音质');

    final pick = await probe.result();
    expect(pick, isA<TuneQualityPick>());
    expect((pick! as TuneQualityPick).quality, MusicQuality.flac);
  });

  testWidgets('点别的候选回 TuneSourcePick，rid 是播放链路能认的那份', (tester) async {
    final probe = await _mount(tester);
    await probe.open();
    await _tapRow(tester, '透明 (Live)');

    final pick = await probe.result();
    expect(pick, isA<TuneSourcePick>());
    final song = (pick! as TuneSourcePick).song;
    expect(song.name, '透明 (Live)');
    expect(song.seconds, 233);
    expect(song.source, MusicPlatform.qq);
    expect(song.playRid, song.rid);
    expect(qqTrackOf(song.rid)?.mid, '002second');
  });

  testWidgets('点当前正在放的那首等于什么都不做，回 null', (tester) async {
    final probe = await _mount(tester);
    await probe.open();
    await _tapRow(tester, '透明');

    expect(await probe.result(), isNull);
  });

  testWidgets('这个源拿不到的档也能点：选的是「想要哪一档」，降级交给链路', (tester) async {
    final probe = await _mount(tester);
    await probe.open();

    // QQ 匿名拿不到母带，但表上照样能选 —— 回给播放页的是一份偏好，
    // 换链时按 MusicQuality.ladderFor 退到 QQ 真拿得到的那一级。
    await _tapRow(tester, '母带级音质');
    final pick = await probe.result();
    expect(pick, isA<TuneQualityPick>());
    expect((pick! as TuneQualityPick).quality, MusicQuality.master);
  });

  testWidgets('勾打在实得档：实际无损、设置选的 320k 时勾在「无损音质」', (tester) async {
    final probe = await _mount(tester, actual: MusicQuality.flac);
    await probe.open();

    expect(find.byIcon(AppIcons.checkCircle), findsOneWidget);
    final row = find.ancestor(
      of: find.byIcon(AppIcons.checkCircle),
      matching: find.byType(IosListRow),
    );
    // 勾必须在「无损音质」这一行，而不是设置里的「高品质音频」（320k）。
    expect(
      find.descendant(of: row, matching: find.text('无损音质')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text('高品质音频')),
      findsNothing,
    );
  });

  testWidgets('实际档位低于所选时，表下面不再摆解释', (tester) async {
    final probe = await _mount(tester, actual: MusicQuality.k128);
    await probe.open();

    expect(find.textContaining('刚才这首平台只给到'), findsNothing);
  });

  testWidgets('一家没搜到就明说，不摆空卡', (tester) async {
    final probe = await _mount(tester, body: '<html>502</html>');
    await probe.open();

    expect(find.text('QQ音乐 · 没搜到'), findsOneWidget);
    expect(find.textContaining('未在该平台找到此曲目'), findsOneWidget);
    // 搜不到也不能把音质那半区拖下水。
    expect(find.text('播放音质 · QQ音乐'), findsOneWidget);
  });

  // 回归：切平台后菜单关闭，PopupMenuRoute 把焦点归还父 FocusScope，
  // 不能再下钻到同页唯一的 TextField 把软键盘带出来。手动点输入框仍可获焦。
  testWidgets('切平台后搜索框不自动获焦，手动点击仍可输入', (tester) async {
    final probe = await _mount(tester);
    await probe.open();

    final fieldFinder = find.byType(TextField);
    expect(fieldFinder, findsOneWidget);
    // 用 EditableText 的 hasFocus 判定：这是 TextField 内部真正拿焦的节点，
    // 无论 TextField 是否外挂 focusNode 都成立。
    bool fieldFocused() =>
        tester.widget<EditableText>(find.descendant(
          of: fieldFinder,
          matching: find.byType(EditableText),
        )).focusNode.hasFocus;

    // 起始状态：搜索框没有焦点。
    expect(fieldFocused(), isFalse);

    // 点开平台下拉（音乐平台那行的 IosPopUpButton），切到网易云。
    final button = find.byType(IosPopUpButton<MusicPlatform>);
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 菜单项 '网易云' 出现在弹出菜单里；点它触发 _pickPlatform。
    expect(find.text('网易云'), findsWidgets);
    await tester.tap(find.text('网易云').last);
    await _settleSheet(tester);

    // 切完平台后，搜索框绝不能自动获焦（否则弹键盘）。
    expect(
      fieldFocused(),
      isFalse,
      reason: '切平台后搜索框不得自动获焦弹键盘',
    );

    // 用户主动点搜索框仍然可以正常获焦输入。
    await tester.tap(fieldFinder);
    await tester.pump();
    expect(
      fieldFocused(),
      isTrue,
      reason: '手动点击搜索框应能获焦输入',
    );
  });
}
