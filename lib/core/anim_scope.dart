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
