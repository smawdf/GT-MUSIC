import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_info.dart';

void main() {
  test('lib/app_info.dart 的版本号与 pubspec.yaml 一致', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(
      r'^version:\s*([0-9]+(?:\.[0-9]+)*)\+([0-9]+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);

    expect(m, isNotNull, reason: 'pubspec.yaml 里找不到 version: x.y.z+n');
    expect(kAppVersion, m!.group(1));
    expect(kAppBuild, m.group(2));
    expect(kAppVersionLabel, '${m.group(1)} (${m.group(2)})');
  });
}
