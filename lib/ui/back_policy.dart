/// 系统返回键该退哪一层。
///
/// 抽成纯函数只为一件事：这几个分支的**次序**错一次，用户看到的就是
/// 「按返回 App 直接没了」。在 shell 里把每条路径都点一遍成本太高，
/// 把判断钉在这里就能直接测（见 test/back_policy_test.dart）。
enum BackTarget {
  /// 覆盖层栈顶：搜索页 / 全部书目 / 播放页。
  closeLayer,

  /// 设置里的二级板块 → 退回板块目录，别退出 App。
  closeSettingsDeep,

  /// 停在发现 / 书库 / 设置 Tab → 先回「首页」。
  backToHome,

  /// 一切都退干净了，返回键交给系统退出 App。
  exitApp,
}

/// 先退最小的那一层，一路退干净才轮到退 App。
BackTarget resolveBackTarget({
  required bool hasLayer,
  required bool settingsDeep,
  required int tabIndex,
}) {
  if (hasLayer) return BackTarget.closeLayer;
  if (settingsDeep) return BackTarget.closeSettingsDeep;
  if (tabIndex != 0) return BackTarget.backToHome;
  return BackTarget.exitApp;
}
