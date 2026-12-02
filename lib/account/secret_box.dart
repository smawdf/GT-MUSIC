/// 登录态落盘加密 —— Dart 侧只是管道，密钥在 AndroidKeyStore 里。
///
/// 三个刻意的取舍：
///   1. **密钥不进 APK**。AES 密钥由 AndroidKeyStore 生成，不可导出；这里
///      只有 encrypt/decrypt 两个动作（见 android/.../SecretBox.kt）。
///   2. **失败就退回明文**。单元测试没有 MethodChannel、个别老机器 Keystore
///      会抽风 —— 这时宁可明文落盘，也不能让用户「登录完下次打开又要登」。
///      退回时会在值前面写一个 plain: 前缀，读的时候按前缀分流。**通道没人
///      应答时 invokeMethod 会永远挂着**（测试/proxy 场景），所以统一加超时，
///      超时同样按失败处理，别把启动卡在读取登录态那一步。
///   3. **解密失败当没有**。换了签名重装、清了 Keystore，旧密文就解不开了，
///      这属于正常现象：返回 null，调用方当「没登录」处理，用户重登一次即可。
library;

import 'package:flutter/services.dart';

/// Keystore 加密的薄封装。所有方法都不抛异常，失败返回 null。
class SecretBox {
  const SecretBox();

  /// 与 MainActivity 里的 SECRET_CHANNEL 常量必须一致。
  static const MethodChannel _channel = MethodChannel(
    'com.yg.gt_listen/secretbox',
  );

  /// 加在通道调用上的上限：Keystore 一次加解密是毫秒级，2 秒还没回来
  /// 只能说明通道那头没人应答。
  static const Duration _kTimeout = Duration(seconds: 2);

  /// 加密。返回 null = 这台机器上拿不到 Keystore（测试环境/异常），调用方退回明文。
  Future<String?> encrypt(String plain) async {
    try {
      return await _channel
          .invokeMethod<String>('encrypt', <String, Object?>{'plain': plain})
          .timeout(_kTimeout, onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// 解密。返回 null = 解不开（换了密钥/密文坏了），调用方当没有登录态。
  Future<String?> decrypt(String blob) async {
    try {
      return await _channel
          .invokeMethod<String>('decrypt', <String, Object?>{'blob': blob})
          .timeout(_kTimeout, onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }
}
