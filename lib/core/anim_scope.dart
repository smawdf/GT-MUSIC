import 'package:flutter/foundation.dart';

/// 「播放页正在展开/收起」的全局信号。
///
/// 为什么是一个顶层 [ValueNotifier]：形变由 Shell 的 PlayerSheetTransition 驱动
/// （缩放 + 裁剪整棵播放页），而「这一帧要不要做一次大半径模糊」的决定落在更深
/// 的两层里 —— 音乐页背景是 σ45 的整屏重采样（lib/ui/now_playing_backdrop.dart），
/// 听书页背景是 σ64 的封面。把动画状态一层层传下去，要么穿透七八层构造参数，
/// 要么让每个中间组件都认识「动画」这个概念。
///
/// 语义只有两条：
/// * `true` —— 形变正在进行：模糊收掉。σ45 是整屏重采样，叠在缩放与裁剪上，
///   320ms 里每帧都要重算一遍底图，必掉帧（2026-10-29「点展开和缩放都很卡」）。
/// * `false` —— 静止：模糊挂回去。静止画面只重采样一次，看不出来。
///
/// 全局单例是安全的：App 只有一棵 Shell，同时最多一个播放页在形变。
final ValueNotifier<bool> playerSheetAnimating = ValueNotifier<bool>(false);

/// 「App 是否在前台」的全局信号。
///
/// 与 [playerSheetAnimating] 同一套路：背景流体、歌词展示时钟这些**原始
/// Ticker** 埋在三四层组件里，把「前后台」一路传下去要穿透整棵树。这里收成
/// 一个顶层 [ValueNotifier]，由 `main.dart` 的 `AppLifecycleListener` 写，
/// 需要它的组件各自监听。
///
/// 语义：
/// * `false` —— 进多任务栏 / 锁屏 / 切到别的 App：立即 `Ticker.stop()`。不停的
///   话，系统仍会按 60/120Hz 给帧，GPU 白烧；回到前台时还会攒出一个巨大的
///   `elapsed` 差值，背景「唰」地转过去一大截、歌词整屏跳行。
/// * `true` —— 回到前台：从「此刻」重新起表（重置 elapsed 基准），不补帧。
///
/// 默认 `true`：绝大多数组件在 App 正常运行时挂载，不该先冻一帧。
final ValueNotifier<bool> appInForeground = ValueNotifier<bool>(true);
