import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 两种内容模式：听音乐 / 听书。
///
/// 2026-10-27 用户的要求：「默认是听音乐，然后可以切换成听书」。这个 App 本来
/// 只有一个内容面（听书），后来接了网易云单曲才多出「歌」这一类；把「歌」做成
/// 默认首屏之后，界面就与 MeiloX 那张音乐 App 的皮对得上了 —— 皮是按音乐 App
/// 抄的，内容也该以音乐为主，否则卡片里永远填不满。
///
/// 模式是**全局**的：发现页、首页、书库、搜索都按它取内容与排序。切换不重进
/// App，也不清缓存 —— 两边的数据各自留在自己的缓存里，切回来立刻有东西。
enum AppMode {
  music,
  book;

  /// 落盘值不认其它写法：读不出来就是默认的 [music]，不因为脏值把用户丢进听书。
  static AppMode parse(String? raw) =>
      raw == 'book' ? AppMode.book : AppMode.music;

  String get key => this == AppMode.book ? 'book' : 'music';

  String get label => this == AppMode.book ? '听书' : '音乐';

  AppMode get other => this == AppMode.music ? AppMode.book : AppMode.music;
}

/// 模式控制器，挂在整棵树顶上（[ModeScope]），页面就地取。
///
/// 与 [SkinController] 一样走 [InheritedNotifier]：切换模式时依赖它的页面自动
/// 重建，不必把 AppMode 塞进 Shell 那串构造参数里一层层往下传。
class ModeController extends ChangeNotifier {
  ModeController([this._mode = AppMode.music]);

  /// SharedPreferences 键。带 app. 前缀，和皮肤那几个键分得清。
  static const String prefsKey = 'app.mode';

  AppMode _mode;

  AppMode get mode => _mode;

  bool get isMusic => _mode == AppMode.music;

  /// 启动时读一次。读不到 / 抛异常都当默认值，绝不拦启动。
  static Future<ModeController> load() async {
    final ctrl = ModeController();
    try {
      final prefs = await SharedPreferences.getInstance();
      ctrl._mode = AppMode.parse(prefs.getString(prefsKey));
    } catch (_) {
      // 落盘层坏了不该让用户进不去 App。
    }
    return ctrl;
  }

  /// 从磁盘重读内容模式（恢复备份之后用），就地生效。
  Future<void> reload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final next = AppMode.parse(prefs.getString(prefsKey));
      if (next == _mode) return;
      _mode = next;
      notifyListeners();
    } catch (_) {
      // 读不到就维持当前值。
    }
  }

  Future<void> set(AppMode next) async {
    if (next == _mode) return;
    _mode = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, next.key);
    } catch (_) {
      // 存不下只是下次启动回到默认，不影响本次使用。
    }
  }

  Future<void> toggle() => set(_mode.other);
}

/// 把 [ModeController] 发给整棵树。
class ModeScope extends InheritedNotifier<ModeController> {
  const ModeScope({
    super.key,
    required ModeController controller,
    required super.child,
  }) : super(notifier: controller);

  static ModeController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ModeScope>()?.notifier;

  /// 没有 ModeScope 时按默认（音乐）走 —— 单测里单独 pump 一个页面也不必套壳。
  static AppMode of(BuildContext context) =>
      maybeOf(context)?.mode ?? AppMode.music;

  static bool isMusic(BuildContext context) => of(context) == AppMode.music;
}
