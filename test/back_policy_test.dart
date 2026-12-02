import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/ui/back_policy.dart';

/// 系统返回键的退让次序。
///
/// 这一条最容易出的错不是「退不掉」，而是「退过头」：某个中间档被漏掉，
/// 用户在界面上按一下返回，App 直接消失（桌面上就是这么丢的）。
void main() {
  test('覆盖层优先：播放页/搜索页/全部书目都不退 App', () {
    // 哪怕同时还停在设置 Tab 的二级板块上，也是先关覆盖层。
    expect(
      resolveBackTarget(hasLayer: true, settingsDeep: true, tabIndex: 2),
      BackTarget.closeLayer,
    );
  });

  test('设置二级板块退回目录，不退 App', () {
    expect(
      resolveBackTarget(hasLayer: false, settingsDeep: true, tabIndex: 2),
      BackTarget.closeSettingsDeep,
    );
  });

  test('停在发现 / 书库 / 设置 Tab：先回首页，不退 App', () {
    // 首页是第 0 位（0 首页 · 1 发现 · 2 书库 · 3 设置）。
    for (final idx in <int>[1, 2, 3]) {
      expect(
        resolveBackTarget(hasLayer: false, settingsDeep: false, tabIndex: idx),
        BackTarget.backToHome,
        reason: 'tab $idx',
      );
    }
  });

  test('退干净了才交出返回键', () {
    expect(
      resolveBackTarget(hasLayer: false, settingsDeep: false, tabIndex: 0),
      BackTarget.exitApp,
    );
  });
}
