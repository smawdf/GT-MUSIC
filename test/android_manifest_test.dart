import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 横屏没有做适配，靠 manifest 锁竖屏兜住（2026-11-09 QA：未锁向时
/// 旋转后播放页封面被裁出屏外）。
void main() {
  test('MainActivity 锁定竖屏', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final activity = RegExp(
      r'<activity[^>]*android:name="\.MainActivity"[^>]*>',
      dotAll: true,
    ).firstMatch(manifest);
    expect(activity, isNotNull, reason: 'manifest 里找不到 .MainActivity');
    expect(
      activity!.group(0),
      contains('android:screenOrientation="portrait"'),
    );
  });
}
