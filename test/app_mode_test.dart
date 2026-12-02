import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 模式（听音乐 / 听书）的语义与落盘。
///
/// 这些用例都在钉「用户关掉 App 再打开，看到的还是上次那个模式」，以及「落盘层
/// 出任何岔子都不该把人挡在门外」—— 后者是 [ModeController.load] 与 set 里那两
/// 个空 catch 的理由，没有测试就只能靠读代码相信它。
void main() {
  setUp(() {
    // setMockInitialValues 内部会把 SharedPreferences 单例置空（2.5.6 源码），
    // 所以每个用例都从「盘上什么都没有」开始，不必再调 resetStatic。
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('默认是音乐：没写过盘的人进来落在音乐首屏', () {
    final ctrl = ModeController();
    expect(ctrl.mode, AppMode.music);
    expect(ctrl.isMusic, isTrue);
    expect(ctrl.mode.other, AppMode.book);
    expect(AppMode.book.other, AppMode.music);
  });

  test('parse 只认 book，其它一律音乐 —— 脏值不把用户丢进听书', () {
    // 顺带钉住 key/label 与 parse 是同一个口径，否则写进去的读不回来。
    expect(AppMode.parse(null), AppMode.music);
    expect(AppMode.parse('music'), AppMode.music);
    expect(AppMode.parse('随便'), AppMode.music);
    expect(AppMode.parse('Book'), AppMode.music); // 大小写不宽容
    expect(AppMode.parse('book'), AppMode.book);
    expect(AppMode.book.key, 'book');
    expect(AppMode.music.key, 'music');
    expect(AppMode.music.label, '音乐');
    expect(AppMode.book.label, '听书');
  });

  test('set 立刻通知界面，并把 key 写进 app.mode', () async {
    final ctrl = ModeController();
    var notified = 0;
    ctrl.addListener(() => notified++);

    await ctrl.set(AppMode.book);

    expect(ctrl.mode, AppMode.book);
    expect(notified, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('app.mode'), 'book');
  });

  test('set 同值直接返回：不重复通知，也不写盘', () async {
    final ctrl = ModeController();
    var notified = 0;
    ctrl.addListener(() => notified++);

    await ctrl.set(AppMode.music); // 默认就是音乐

    expect(notified, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('app.mode'), isFalse);
  });

  test('toggle 往返一圈回到音乐，两次都落盘', () async {
    final ctrl = ModeController();

    await ctrl.toggle();
    expect(ctrl.mode, AppMode.book);
    expect(
      (await SharedPreferences.getInstance()).getString('app.mode'),
      'book',
    );

    await ctrl.toggle();
    expect(ctrl.mode, AppMode.music);
    expect(
      (await SharedPreferences.getInstance()).getString('app.mode'),
      'music',
    );
  });

  test('load 读回上次选的听书', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app.mode': 'book',
    });

    final ctrl = await ModeController.load();

    expect(ctrl.mode, AppMode.book);
    expect(ctrl.isMusic, isFalse);
  });

  test('load 遇到不认识的落盘值回落音乐，不拦启动', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app.mode': 'radio',
    });

    final ctrl = await ModeController.load();

    expect(ctrl.mode, AppMode.music);
  });

  testWidgets('ModeScope 把模式发给子树，壳外读不到时按音乐兜底', (tester) async {
    final ctrl = ModeController(AppMode.book);
    ModeController? above;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (outer) {
            // ModeScope 之上：不该读到任何控制器（单测里单 pump 一个页面也不套壳）。
            above = ModeScope.maybeOf(outer);
            return ModeScope(
              controller: ctrl,
              child: Builder(
                builder: (inner) => Text(
                  '${ModeScope.of(inner).label}/'
                  '${ModeScope.isMusic(inner) ? '音乐分支' : '听书分支'}',
                ),
              ),
            );
          },
        ),
      ),
    );

    expect(above, isNull);
    expect(find.text('听书/听书分支'), findsOneWidget);

    // 切换模式时依赖它的子树自动重建（InheritedNotifier 的意义）。
    await ctrl.set(AppMode.music);
    await tester.pump();
    expect(find.text('音乐/音乐分支'), findsOneWidget);
  });
}
