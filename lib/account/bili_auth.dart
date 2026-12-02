/// B 站登录态（SESSDATA）的进程内缓存。
///
/// 不在这里读 AccountStore：bili.dart 是纯网络层，被单元测试直接 import，
/// 拉进 shared_preferences 会让测试要么起绑定、要么到处 mock。改由宿主在
/// 启动 / 登录 / 退出时把 cookie 塞进来（见 main._boot 与 account_page）。
class BiliAuth {
  BiliAuth._();

  /// 一段 cookie 串；非空表示带 SESSDATA 的 B 站登录态。
  static String? cookie;

  static bool get loggedIn => cookie != null && cookie!.trim().isNotEmpty;
}
