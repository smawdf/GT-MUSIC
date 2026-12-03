/// 应用自身的静态信息。
///
/// 与 pubspec.yaml 的 `version` 字段保持一致 —— `test/app_info_test.dart`
/// 会直接读 pubspec 比对，改版本忘了改这里会立刻红。
const String kAppName = 'gt_music';
const String kAppVersion = '1.0.0';
const String kAppBuild = '4053';

/// 关于页展示用的一行版本串。
String get kAppVersionLabel => '$kAppVersion ($kAppBuild)';
