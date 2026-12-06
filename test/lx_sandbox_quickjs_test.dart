import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lx_sandbox.dart';
import 'package:gt_listen/lx_script.dart';

/// 一条最小但完整的 LX 脚本：只认 wy、三个档，取链时按 LX 契约发一次 POST。
const String _raw = r'''
/* @name 端到端源
 * @author gt
 * @version 1.0.0
 */
const sources = {
  wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
}

lx.on('request', async ({ source, action, info }) => {
  const resp = await new Promise((resolve, reject) => {
    lx.request('http://api.test/play', {
      method: 'post',
      form: { id: info.musicId, type: info.type },
    }, (err, res) => (err ? reject(err) : resolve(res)))
  })
  const body = typeof resp.body === 'string' ? JSON.parse(resp.body) : resp.body
  return body.url
})

lx.send('inited', { sources })
''';

/// 真 QuickJS 要 quickjs_c_bridge.dll（flutter_js 在 FLUTTER_TEST 下按裸文件名加载）。
/// 机器上没有就把这组用例标成 skip —— 缺原生库不算失败。
bool _hasQuickJs() {
  if (!Platform.isWindows) return false;
  try {
    DynamicLibrary.open('quickjs_c_bridge.dll');
    return true;
  } on Object {
    return false;
  }
}

/// 一把随手生成的 2048 位 RSA 公钥（只是测试向量，私钥没留）。
const List<String> _pemLines = <String>[
  '-----BEGIN PUBLIC KEY-----',
  'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA4k8aYpPwBTyVba6ngsU6',
  'dDJK3sfwBqJudR82yor9CkRq4E4rL2fDcmKdNZuRzlAUcyUqf9zTALK/kOLHDdrE',
  'i4mY+fENjTCusGjlqNT/KoSh+H6a4no6BxekU8JR+EDl2ZaIy6ShTCj8RV6SA8Il',
  '/jZFz+a7THuUCgKYYAulxpQ9CKV5syQUHiHdDDt0JOu+TM44h9Iy5ANjvKB37d8z',
  'DLRtT3+JVUG1FjvrhoKUz3N0AES76ZnkIwjV+t929vbFlgmLQLhEt/VlF2x6ZDld',
  '+v8MwxlWGmMQuHw7le2+vbd6mBDvsApkMOQBRQhq1Wk5eIs6VgPWpHetwoNJG44v',
  'ewIDAQAB',
  '-----END PUBLIC KEY-----',
];

const List<int> _rsaInput = <int>[0x01, 0x23, 0x45, 0x67, 0x89, 0xab];

/// OpenSSL 用同一把公钥、同一份明文算出的 RSA/ECB/NoPadding 结果（左补零到 256 字节）。
const String _rsaExpected =
    'b5988a083d67238dfe41365baa2a8aa4fbaebb2ca951a06927efc7a44ff3f442fe42e68b8ff381330612cbffec9f50398ce6a49b9e32d00366df284d2ab9ca8a08c789dc70086751496bbc201999e36313f3885ff5b923cabd0f6405554e6f63257c7bdd2b6f3c509bf13fe2dd41f7956359508e3488c397610271b89b83c71be2837dcff9c76738d22beff3f4c397cf076dcfd99e15c51e6c1a936d1a2d05dd4d3ee4d8e0be2e10ed12ca76f8d368ec819e8b1db775c9071a16c473116d434d3ee4cb2425b21e9a774c14eb5d12ff6c3d3e2d860f722d8e96f59b865aaca535c050438a0ab58aa1e30712dc11800220d1a8cbbd55cbc7a9a091922c09bb5d15';

/// 真引擎 + 真 preload，把一段 JS 求值出来（返回值必须是字符串）。
Future<String> _evalThroughPreload(String body) async {
  final preload = await rootBundle.loadString(kLxPreloadAsset);
  final engine = QuickJsLxEngine.create((_) {});
  try {
    engine.evaluate(preload);
    engine.evaluate('lx_setup("k", "id", "name", "d", "1.0.0", "a", "", "");');
    return engine.evaluate('(function () {$body})()');
  } finally {
    engine.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final hasQuickJs = _hasQuickJs();
  if (!hasQuickJs && Platform.environment['GT_REQUIRE_QUICKJS'] == '1') {
    throw StateError('QuickJS CI requires a loadable quickjs_c_bridge.dll');
  }

  test('真 QuickJS：起沙箱、读到能力表、经宿主 HTTP 拿回直链', () async {
    final requests = <LxHttpRequest>[];
    final box = await LxSandbox.create(
      script: LxScript.parse(_raw)!,
      fetch: (request) async {
        requests.add(request);
        return LxHttpResponse(
          statusCode: 200,
          body: jsonEncode(<String, Object?>{'url': 'http://cdn.test/a.mp3'}),
        );
      },
    );

    // 能力表来自脚本自己 lx.send('inited')，并已被 preload 按平台允许值过滤。
    expect(box.capabilities.keys, <String>['wy']);
    expect(box.capabilities['wy']!.qualitys, <String>['128k', '320k', 'flac']);
    expect(box.capabilities['wy']!.canMusicUrl, isTrue);

    final got = await box.musicUrl(
      source: 'wy',
      quality: 'flac',
      info: <String, Object?>{'musicId': 42},
    );

    expect(got.url, 'http://cdn.test/a.mp3');
    expect(got.type, 'flac');
    // 脚本的 lx.request 真的落到了宿主：方法、form 都是宿主看见的样子。
    expect(requests.single.method, 'post');
    expect(requests.single.url, 'http://api.test/play');
    expect(requests.single.form, <String, String>{'id': '42', 'type': 'flac'});

    box.dispose();
    expect(box.isClosed, isTrue);
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：脚本声明的 24Bit（flac24bit）不会被能力表白名单吞掉', () async {
    // 以前 preload 的 SUPPORT_QUALITYS 里没有 'flac24bit'，脚本声明了也被过滤，
    // 结果 GT 的「24Bit」档在任何 LX 脚本上都永远取不到（exact 询问直接抛
    // 「没有启用的脚本支持 wy」）。ikun 这类脚本是真声明 flac24bit 的。
    const raw = r'''
/* @name 24bit 源
 * @author gt
 * @version 1.0.0
 */
lx.send('inited', { sources: {
  wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'flac24bit', 'hires'] },
} })
''';
    final box = await LxSandbox.create(
      script: LxScript.parse(raw)!,
      fetch: (request) async => LxHttpResponse(statusCode: 200, body: ''),
    );

    expect(box.capabilities['wy']!.qualitys, <String>[
      '128k',
      '320k',
      'flac',
      'flac24bit',
      'hires',
    ]);

    box.dispose();
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：RSA/NoPadding 与 OpenSSL 的输出逐字节一致', () async {
    // preload 里的 RSA 是 limb 手算的（QuickJS 这份构建没有 BigInt），
    // 所以必须跟一条已知向量对齐，否则脚本签名会静默算错。
    final pem = jsonEncode(_pemLines.join('\n'));
    final input = jsonEncode(_rsaInput);
    final hex = await _evalThroughPreload(
      'var pem = $pem;'
      'var out = lx.utils.crypto.rsaEncrypt(new Uint8Array($input), pem);'
      'var hex = "";'
      'for (var i = 0; i < out.length; i++) hex += ("0" + out[i].toString(16)).slice(-2);'
      'return hex;',
    );
    expect(hex, _rsaExpected);
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：AES-128 的 ECB(NoPadding)/CBC(PKCS7) 与 OpenSSL 一致', () async {
    final got = await _evalThroughPreload(
      'var key = lx.utils.buffer.from("0102030405060708090a0b0c0d0e0f10", "hex");'
      'var iv = lx.utils.buffer.from("101112131415161718191a1b1c1d1e1f", "hex");'
      'var data = lx.utils.buffer.from("GT Listen AES!!!");'
      'var two = new Uint8Array(32); two.set(data); two.set(data, 16);'
      'var hex = function (bytes) { var out = ""; for (var i = 0; i < bytes.length; i++)'
      ' out += ("0" + bytes[i].toString(16)).slice(-2); return out; };'
      'return ['
      'hex(lx.utils.crypto.aesEncrypt(data, "aes-128-ecb", key, iv)),'
      'hex(lx.utils.crypto.aesEncrypt(data, "aes-128-cbc", key, iv)),'
      'hex(lx.utils.crypto.aesEncrypt(two, "aes-128-cbc", key, iv))'
      '].join(",");',
    );
    expect(got.split(','), <String>[
      // ECB 不补 padding：16 字节进、16 字节出。
      'b1dc37233a96e6f095fe3a5bb63b2740',
      // CBC 走 PKCS7：整块也要再补一整块 0x10。
      '4786dfcfc301caf137ff49e7f738c3fd7d588b3c2e49a92cc7b8c2897ce430f5',
      '4786dfcfc301caf137ff49e7f738c3fd4880888c8030b91910a319482a84edf74d1f55c8f39c3612b8960a65be486c4f',
    ]);
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：JSON 回包的 body 已经反序列化成对象（ikun 这类脚本直接读 body.code）', () async {
    // LX 契约里 body 在 content-type 是 JSON 时就是对象。以前原样递字符串，
    // ikun 这种 `body.code` 直接读的脚本必然报 unknow error。
    const raw = r'''
/* @name 回包体协议
 * @author gt
 * @version 1.0.0
 */
lx.on('request', async () => {
  const resp = await new Promise((resolve, reject) => {
    lx.request('http://api.test/json', { method: 'get' }, (err, res) => (err ? reject(err) : resolve(res)))
  })
  // 只有 body 已经是对象（且 raw 还在）才回真链接；否则回一个不成立的
  // URL，让断言当场看见差异，而不是靠日志猜。
  if (typeof resp.body !== 'object' || resp.body === null) return 'http://wrong/body-is-string'
  if (resp.body.code !== 200) return 'http://wrong/code-' + resp.body.code
  if (typeof resp.raw !== 'string') return 'http://wrong/raw-missing'
  return resp.body.data.url
})
lx.send('inited', { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } })
''';
    final box = await LxSandbox.create(
      script: LxScript.parse(raw)!,
      fetch: (request) async => LxHttpResponse(
        statusCode: 200,
        headers: const <String, List<String>>{
          'content-type': <String>['application/json; charset=utf-8'],
        },
        body: jsonEncode(<String, Object?>{
          'code': 200,
          'data': <String, Object?>{'url': 'http://cdn.test/b.flac'},
        }),
      ),
    );
    final got = await box.musicUrl(
      source: 'wy',
      quality: '128k',
      info: <String, Object?>{'musicId': 7},
    );
    expect(got.url, 'http://cdn.test/b.flac');
    box.dispose();
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：md5 算的是原文的 UTF-8 摘要，不是百分号编码的', () async {
    final got = await _evalThroughPreload(
      'return lx.utils.crypto.md5("中文歌名") + "," + lx.utils.crypto.md5("abc");',
    );
    expect(
      got,
      '6596205173c6e8b9787a11c66ab5f556,900150983cd24fb0d6963f7d28e17f72',
    );
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：preload 换掉 setTimeout 之后，调它不会自己调自己', () async {
    // 以前 globalThis.setTimeout 被换成 _setTimeout，而 _setTimeout 内部又调
    // globalThis.setTimeout —— 覆盖生效后就是自己调自己，任何脚本只要用一次
    // 定时器就 stack overflow（fish_music 就是这么一条链路都取不到的）。
    final got = await _evalThroughPreload(
      'var id = setTimeout(function () {}, 1);'
      'clearTimeout(id);'
      'return (typeof id) + ":" + (typeof setTimeout) + ":" + (typeof clearTimeout);',
    );
    expect(got, 'number:function:function');
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');

  test('真 QuickJS：preload 放行 bili 平台与 128k/320k/flac/hires 档位', () async {
    final rawBili = r'''
/* @name B站脚本
 * @author gt
 * @version 1.0.0
 */
lx.on('request', async ({ source, info }) => {
  return 'https://cdn.bili.test/' + source + '/' + info.musicInfo.songmid + '/' + info.type + '.m4s'
})
lx.send('inited', {
  sources: {
    bili: { type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires'] },
  },
})
''';
    final box = await LxSandbox.create(script: LxScript.parse(rawBili)!);
    expect(box.capabilities.keys, contains('bili'));
    expect(
      box.capabilities['bili']!.qualitys,
      <String>['128k', '320k', 'flac', 'hires'],
    );
    final got = await box.musicUrl(
      source: 'bili',
      quality: '320k',
      info: <String, Object?>{'songmid': 'BV1GJ411x7h7'},
    );
    expect(got.url, 'https://cdn.bili.test/bili/BV1GJ411x7h7/320k.m4s');
    box.dispose();
  }, skip: hasQuickJs ? false : '缺少 quickjs_c_bridge.dll（见 docs/testing.md）');
}
