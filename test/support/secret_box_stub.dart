import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// SecretBox 的平台通道名，和 android/.../MainActivity.kt 里保持一致。
const MethodChannel secretBoxChannel = MethodChannel(
  'com.yg.gt_listen/secretbox',
);

/// 测试环境没有 Android Keystore，平台通道也没人应答：不装桩的话
/// invokeMethod 永远不返回，AccountStore.load() 会一直挂着，账号页的
/// 骨架转圈停不下来（pumpAndSettle 直接超时）。这里装一个 base64 往返的
/// 假实现 —— 落盘是不可读的密文、能原样解回来，语义与真机一致。
void installSecretBoxStub() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(secretBoxChannel, (MethodCall call) async {
        final Map<Object?, Object?> args =
            (call.arguments as Map<Object?, Object?>?) ??
            const <Object?, Object?>{};
        switch (call.method) {
          case 'encrypt':
            return 'stub:${base64Encode(utf8.encode(args['plain']! as String))}';
          case 'decrypt':
            final String blob = args['blob']! as String;
            if (!blob.startsWith('stub:')) {
              throw PlatformException(code: 'decrypt_failed');
            }
            return utf8.decode(base64Decode(blob.substring(5)));
        }
        return null;
      });
}

/// 模拟没有 Keystore 的老机器 / 通道实现缺失：返回 null 让 MethodChannel
/// 抛 MissingPluginException，SecretBox 于是退回明文落盘那条路。
void installUnavailableSecretBox() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        secretBoxChannel,
        (MethodCall call) async => null,
      );
}
