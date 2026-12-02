import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/export.dart'
    show RSAEngine, PublicKeyParameter, RSAPublicKey;

/// 网易云 weapi 的最小实现（只做写操作需要的部分）。
///
/// 算法（与网页版一致）：
/// 1. params = AES-CBC-PKCS7( base64( AES-CBC-PKCS7(text, presetKey, iv) ), secretKey, iv )
/// 2. encSecKey = textbook RSA( reverse(secretKey) 左补零到 128 字节, publicKey ) 的 hex
///
/// 公钥来自网页 bundle，是固定的。
class NeteaseWeapi {
  NeteaseWeapi({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  static const String ivText = '0102030405060708';
  static const String presetKeyText = '0CoJUm6Qyw8W8jud';
  static const String publicKeyPem =
      '-----BEGIN PUBLIC KEY-----\n'
      'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDgtQn2JZ34ZC28NWYpAUd98iZ3'
      '7BUrX/aKzmFbt7clFSs6sXqHauqKWqdtLkF2KexO40H1YTX8z2lSgBBOAxLsvak'
      'lV8k4cBFK9snQXE9/DDaFt6Rr7iVZMldczhC0JNgTz+SHXT6CBHuX3e9SdB1Ua4'
      '4oncaTWz7OBGLbCiK45wIDAQAB\n'
      '-----END PUBLIC KEY-----';

  static final String _secretChars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

  /// 把任意 JSON 可序列化对象封成 params / encSecKey。
  Map<String, String> encrypt(Object? payload) {
    final text = jsonEncode(payload);
    final secret = String.fromCharCodes(
      List<int>.generate(
        16,
        (_) => _secretChars.codeUnitAt(_random.nextInt(_secretChars.length)),
      ),
    );
    final first = _aes(text, presetKeyText);
    final params = _aes(first, secret);
    return <String, String>{'params': params, 'encSecKey': _rsa(secret)};
  }

  static String _aes(String text, String key) {
    final encrypter = enc.Encrypter(
      enc.AES(enc.Key.fromUtf8(key), mode: enc.AESMode.cbc),
    );
    return encrypter.encrypt(text, iv: enc.IV.fromUtf8(ivText)).base64;
  }

  static String _rsa(String secret) {
    final reversed = secret.split('').reversed.join();
    final bytes = Uint8List(128);
    final raw = utf8.encode(reversed);
    bytes.setRange(128 - raw.length, 128, raw);
    final key = enc.RSAKeyParser().parse(publicKeyPem) as RSAPublicKey;
    final engine = RSAEngine()
      ..init(true, PublicKeyParameter<RSAPublicKey>(key));
    final out = engine.process(bytes);
    return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
