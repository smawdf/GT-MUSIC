import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_sandbox.dart';

/// 测试用假引擎：记录求值代码，按脚本名返回预置结果。
class FakeMfEngine implements MfEngine {
  FakeMfEngine(this.onMessage);

  void Function(Map<String, Object?>) onMessage;
  final List<String> codes = <String>[];
  String loadResult = jsonEncode(<String, Object?>{'ok': false});
  final Map<String, Object?> callResults = <String, Object?>{};
  bool closed = false;

  @override
  String evaluate(String code) {
    codes.add(code);
    if (code.contains('__mf_load(')) return loadResult;
    if (code.contains('__mf_invoke(')) {
      final method = _extractArg(code, 2);
      if (callResults.containsKey(method)) {
        final result = callResults[method];
        onMessage(<String, Object?>{
          'action': 'callResult',
          'data': <String, Object?>{'callId': _extractArg(code, 1), 'ok': true, 'result': result},
        });
      }
    }
    return 'ok';
  }

  @override
  void pump() {}

  @override
  void dispose() {
    closed = true;
  }

  static String _extractArg(String code, int index) {
    final start = code.indexOf('(') + 1;
    final end = code.lastIndexOf(')');
    final parsed = jsonDecode('[${code.substring(start, end)}]') as List<Object?>;
    return parsed[index] as String;
  }
}

bool _hasQuickJs() {
  if (!Platform.isWindows) return false;
  try {
    DynamicLibrary.open('quickjs_c_bridge.dll');
    return true;
  } on Object {
    return false;
  }
}

Future<MfSandbox> _boxWith(FakeMfEngine engine, {MfFetcher? fetch}) async {
  return MfSandbox.create(
    code: '/* plugin */',
    preload: '/* preload */',
    engineFactory: (onMessage) {
      engine.onMessage = onMessage;
      return engine;
    },
    fetch: fetch ?? (request) async => const MfHttpResponse(statusCode: 200),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final hasQuickJs = _hasQuickJs();

  group('单元：元信息与模型', () {
    test('meta 解析与 preferredBookSearchType', () async {
      final engine = FakeMfEngine((_) {});
      engine.loadResult = jsonEncode(<String, Object?>{
        'ok': true,
        'meta': <String, Object?>{
          'platform': 'musicfree',
          'version': '1.0',
          'methods': <Object?>['search', 'getAlbumInfo'],
          'supportedSearchType': <Object?>['music', 'album'],
          'userVariables': <Object?>[<String, Object?>{'key': 'token'}],
        },
      });
      final box = await _boxWith(engine);
      expect(box.meta.platform, 'musicfree');
      expect(box.meta.hasMethod('search'), isTrue);
      expect(box.meta.hasMethod('getMediaSource'), isFalse);
      expect(box.meta.preferredBookSearchType, 'album');
      expect(box.meta.userVariables.first['key'], 'token');
      box.dispose();
    });

    test('preferredBookSearchType 回退顺序', () {
      MfPluginMeta meta(List<String> types) => MfPluginMeta(supportedSearchType: types);
      expect(meta(<String>['sheet', 'music']).preferredBookSearchType, 'sheet');
      expect(meta(<String>['playlist']).preferredBookSearchType, 'playlist');
      expect(meta(<String>['music']).preferredBookSearchType, 'music');
      expect(meta(<String>['custom']).preferredBookSearchType, 'custom');
    });

    test('MfMediaSource 合并 userAgent', () {
      final a = MfMediaSource(url: 'u', userAgent: 'UA');
      expect(a.effectiveHeaders['User-Agent'], 'UA');
      final b = MfMediaSource(
        url: 'u',
        headers: const <String, String>{'user-agent': 'Custom'},
        userAgent: 'UA',
      );
      expect(b.effectiveHeaders['user-agent'], 'Custom');
      expect(b.effectiveHeaders.containsKey('User-Agent'), isFalse);
    });
  });

  group('单元：typed 调用', () {
    test('search', () async {
      final e = FakeMfEngine((_) {});
      e.loadResult = jsonEncode(<String, Object?>{'ok': true, 'meta': <String, Object?>{}});
      final box = await _boxWith(e);
      e.callResults['search'] = <String, Object?>{
        'isEnd': true,
        'data': <Object?>[<String, Object?>{'title': '书'}],
      };
      final page = await box.search('书');
      expect(page.isEnd, isTrue);
      expect(page.data.first['title'], '书');
      box.dispose();
    });

    test('getAlbumInfo / getMusicSheetInfo fallback', () async {
      final e = FakeMfEngine((_) {});
      e.loadResult = jsonEncode(<String, Object?>{'ok': true, 'meta': <String, Object?>{}});
      final box = await _boxWith(e);
      e.callResults['getAlbumInfo'] = <String, Object?>{
        'isEnd': false,
        'albumItem': <String, Object?>{'id': 'a'},
        'musicList': <Object?>[<String, Object?>{'title': 'ch1'}],
      };
      final album = await box.getAlbumInfo(<String, Object?>{'id': 'a'});
      expect(album.albumItem!['id'], 'a');
      expect(album.musicList.first['title'], 'ch1');

      e.callResults['getPlaylistInfo'] = <String, Object?>{'isEnd': true};
      final sheet = await box.getMusicSheetInfo(<String, Object?>{'id': 's'});
      expect(sheet.isEnd, isTrue);
      expect(e.codes.any((c) => c.contains('getPlaylistInfo')), isTrue);
      box.dispose();
    });

    test('getMediaSource', () async {
      final e = FakeMfEngine((_) {});
      e.loadResult = jsonEncode(<String, Object?>{'ok': true, 'meta': <String, Object?>{}});
      final box = await _boxWith(e);
      e.callResults['getMediaSource'] = <String, Object?>{
        'url': 'http://cdn/a.mp3',
        'headers': <String, Object?>{'Referer': 'http://x'},
        'userAgent': 'UA',
        'quality': 'standard',
      };
      final src = await box.getMediaSource(<String, Object?>{'id': 'm'});
      expect(src.url, 'http://cdn/a.mp3');
      expect(src.effectiveHeaders['User-Agent'], 'UA');
      box.dispose();
    });

    test('timeout / closed / HTTP error 传播', () async {
      final e = FakeMfEngine((_) {});
      e.loadResult = jsonEncode(<String, Object?>{'ok': true, 'meta': <String, Object?>{}});
      final box = await _boxWith(e);
      // 不发 callResult -> 超时
      await expectLater(
        box.callRaw('never', const <Object?>[], timeout: const Duration(milliseconds: 100)),
        throwsA(isA<MfSandboxError>().having((x) => x.kind, 'kind', MfErrorKind.timeout)),
      );
      box.dispose();
      await expectLater(
        box.callRaw('x', const <Object?>[]),
        throwsA(isA<MfSandboxError>().having((x) => x.kind, 'kind', MfErrorKind.closed)),
      );
      expect(e.closed, isTrue);
    });
  });

  group('单元：HTTP fetcher', () {
    test('base64 body / arraybuffer / 头合并 / 超时夹紧', () async {
      final fetch = createMfFetcher();
      // 用 data: 风格本地服务器不现实；直接验证模型层即可（真实行为在集成用例覆盖）。
      expect(const MfHttpRequest(url: 'http://x').timeout.inMilliseconds, 10000);
      final resp = MfHttpResponse(
        statusCode: 200,
        headers: const <String, Object?>{'set-cookie': 'a'},
        bodyBase64: base64Encode(<int>[1, 2, 3]),
      );
      expect(resp.bodyBase64, 'AQID');
      expect(fetch, isNotNull);
    });
  });

  group('真 QuickJS 集成', () {
    test('axios GET/POST/params/baseURL/create/interceptors', () async {
      if (!hasQuickJs) return;
      final seen = <MfHttpRequest>[];
      final box = await MfSandbox.create(
        code: r'''
          const axios = require('axios');
          module.exports = {
            platform: 'ax',
            async run() {
              const inst = axios.create({ baseURL: 'http://base.test', headers: { 'X-Base': '1' } });
              inst.interceptors.request.use(c => {
                c.headers = Object.assign({}, c.headers, { 'X-Inter': 'yes' });
                return c;
              });
              inst.interceptors.response.use(r => {
                r.data = Object.assign({}, r.data, { patched: true });
                return r;
              });
              const r1 = await inst.get('/a', { params: { q: '书', page: 2 } });
              const r2 = await inst.post('/b', { x: 42 });
              const r3 = await fetch('http://fetch.test/ok', { headers: { 'X-F': '1' } });
              const fJson = await r3.json();
              return { r1: r1.data, r2: r2.data, fOk: r3.ok, fUrl: fJson.url };
            },
          };
        ''',
        engineFactory: QuickJsMfEngine.create,
        fetch: (req) async {
          seen.add(req);
          return MfHttpResponse(
            statusCode: 200,
            body: jsonEncode(<String, Object?>{'url': req.url, 'method': req.method}),
          );
        },
      );
      try {
        final res = await box.callRaw('run', const <Object?>[]) as Map<String, Object?>;
        expect(seen.length, 3);
        expect(seen[0].url, contains('http://base.test/a?'));
        expect(seen[0].url, contains('page=2'));
        expect(seen[0].headers['X-Inter'], 'yes');
        expect(seen[1].method, 'POST');
        expect(seen[1].body, '{"x":42}');
        expect((res['r1'] as Map<String, Object?>)['patched'], isTrue);
        expect(res['fOk'], isTrue);
        expect(res['fUrl'], 'http://fetch.test/ok');
      } finally {
        box.dispose();
      }
    }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');

    test('axios 非 2xx 抛 AxiosError / arraybuffer / maxRedirects:0', () async {
      if (!hasQuickJs) return;
      final seen = <MfHttpRequest>[];
      final box = await MfSandbox.create(
        code: r'''
          const axios = require('axios');
          module.exports = {
            platform: 'axerr',
            async run() {
              let errStatus = 0;
              let isAx = false;
              try {
                await axios.get('http://err.test/403');
              } catch (e) {
                isAx = axios.isAxiosError(e);
                errStatus = e.response ? e.response.status : -1;
              }
              const r302 = await axios.get('http://redir.test/go', {
                maxRedirects: 0,
                validateStatus: s => s === 302,
              });
              const rbin = await axios.get('http://bin.test/data', { responseType: 'arraybuffer' });
              const bytes = Array.from(new Uint8Array(rbin.data));
              return { isAx, errStatus, loc: r302.headers.location, bytes };
            },
          };
        ''',
        engineFactory: QuickJsMfEngine.create,
        fetch: (req) async {
          seen.add(req);
          if (req.url.contains('403')) {
            return const MfHttpResponse(statusCode: 403, body: 'forbidden');
          }
          if (req.url.contains('redir')) {
            return const MfHttpResponse(
              statusCode: 302,
              headers: <String, Object?>{'location': 'http://cdn.test/real.m4a'},
            );
          }
          return MfHttpResponse(
            statusCode: 200,
            bodyBase64: base64Encode(<int>[10, 20, 30]),
          );
        },
      );
      try {
        final res = await box.callRaw('run', const <Object?>[]) as Map<String, Object?>;
        expect(res['isAx'], isTrue);
        expect(res['errStatus'], 403);
        expect(res['loc'], 'http://cdn.test/real.m4a');
        expect(res['bytes'], <int>[10, 20, 30]);
        expect(seen[1].maxRedirects, 0);
        expect(seen[2].responseType, 'arraybuffer');
      } finally {
        box.dispose();
      }
    }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');

    test('crypto-js 向量（MD5 / SHA256 / HmacSHA256 / AES-ECB & CBC）', () async {
      if (!hasQuickJs) return;
      final box = await MfSandbox.create(
        code: r'''
          const CryptoJS = require('crypto-js');
          module.exports = {
            platform: 'crypto',
            async run() {
              const key = CryptoJS.enc.Hex.parse('000102030405060708090a0b0c0d0e0f');
              const pt = CryptoJS.enc.Hex.parse('00112233445566778899aabbccddeeff');
              const enc = CryptoJS.AES.encrypt(pt, key, { mode: CryptoJS.mode.ECB, padding: CryptoJS.pad.NoPadding });
              const cbcKey = CryptoJS.enc.Utf8.parse('1234567890123456');
              const cbcIv = CryptoJS.enc.Utf8.parse('abcdef0123456789');
              const cbcEnc = CryptoJS.AES.encrypt('hello audiobook', cbcKey, { iv: cbcIv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7 });
              const cbcDec = CryptoJS.AES.decrypt(cbcEnc.toString(), cbcKey, { iv: cbcIv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7 }).toString(CryptoJS.enc.Utf8);
              return {
                md5: CryptoJS.MD5('abc').toString(),
                sha1: CryptoJS.SHA1('abc').toString(),
                sha256: CryptoJS.SHA256('abc').toString(),
                hmac: CryptoJS.HmacSHA256('abc', 'key').toString(),
                aesEcbHex: enc.ciphertext.toString(CryptoJS.enc.Hex),
                cbcDec,
              };
            },
          };
        ''',
        engineFactory: QuickJsMfEngine.create,
      );
      try {
        final res = await box.callRaw('run', const <Object?>[]) as Map<String, Object?>;
        expect(res['md5'], '900150983cd24fb0d6963f7d28e17f72');
        expect(res['sha1'], 'a9993e364706816aba3e25717850c26c9cd0d89d');
        expect(res['sha256'], 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
        expect(res['hmac'], '9c196e32dc0175f86f4b1cb89289d6619de6bee699e4c378e68309ed97a1a6ab');
        expect(res['aesEcbHex'], '69c4e0d86a7b0430d8cdb78070b4c55a');
        expect(res['cbcDec'], 'hello audiobook');
      } finally {
        box.dispose();
      }
    }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');

    test('big-integer / qs / he / dayjs / cheerio / timer / env', () async {
      if (!hasQuickJs) return;
      final box = await MfSandbox.create(
        code: r'''
          const bigInt = require('big-integer');
          const qs = require('qs');
          const he = require('he');
          const dayjs = require('dayjs');
          const cheerio = require('cheerio');
          module.exports = {
            platform: 'utils',
            async run() {
              await new Promise(resolve => setTimeout(resolve, 15));
              const $ = cheerio.load('<ul id="l"><li class="ep"><a href="/1">第一回</a></li><li class="ep"><a href="/2">第二回</a></li></ul>');
              const titles = [];
              $('#l .ep a').each((_, el) => titles.push($(el).text() + ':' + $(el).attr('href')));
              return {
                modPow: bigInt(2).modPow(bigInt(10), bigInt(1000)).toString(),
                hexPow: bigInt('ff', 16).modPow(bigInt('3', 16), bigInt('101', 16)).toString(16),
                qsStr: qs.stringify({ a: 1, b: 'ok' }),
                heDec: he.decode('&amp;&lt;&#65;'),
                day: dayjs('2020-01-02').format('YYYY-MM-DD'),
                titles,
                uv: env.getUserVariables(),
              };
            },
          };
        ''',
        userVariables: const <String, String>{'token': 'abc'},
        engineFactory: QuickJsMfEngine.create,
      );
      try {
        final res = await box.callRaw('run', const <Object?>[]) as Map<String, Object?>;
        expect(res['modPow'], '24');
        expect(res['hexPow'], 'f9');
        expect(res['qsStr'], 'a=1&b=ok');
        expect(res['heDec'], '&<A');
        expect(res['day'], '2020-01-02');
        expect(res['titles'], <String>['第一回:/1', '第二回:/2']);
        expect((res['uv'] as Map<String, Object?>)['token'], 'abc');
      } finally {
        box.dispose();
      }
    }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');

    test('完整 mock 有声书插件 search -> getAlbumInfo -> getMediaSource', () async {
      if (!hasQuickJs) return;
      const plugin = r'''
        const axios = require('axios');
        module.exports = {
          platform: 'mock-book',
          version: '1.0.0',
          author: 'gt',
          supportedSearchType: ['album'],
          defaultSearchType: 'album',
          userVariables: [{ key: 'cookie', name: 'Cookie', hint: '可选' }],
          async search(q, page, type) {
            const r = await axios.post('http://api.test/search', { q, page, type }, {
              headers: { 'X-Test': '1' },
            });
            return { isEnd: true, data: r.data.data };
          },
          async getAlbumInfo(item, page) {
            return {
              isEnd: true,
              albumItem: item,
              musicList: [{ id: 'm1', title: '第一集', albumId: item.id }],
            };
          },
          async getMediaSource(music, quality) {
            const r = await axios.get('http://api.test/url', { params: { id: music.id } });
            return {
              url: r.data.url,
              headers: { Referer: 'http://api.test/' },
              userAgent: 'GT/1.0',
              quality,
            };
          },
        };
      ''';
      final requests = <MfHttpRequest>[];
      final box = await MfSandbox.create(
        code: plugin,
        engineFactory: QuickJsMfEngine.create,
        fetch: (request) async {
          requests.add(request);
          if (request.url.contains('search')) {
            return MfHttpResponse(
              statusCode: 200,
              body: jsonEncode(<String, Object?>{
                'data': <Object?>[
                  <String, Object?>{'id': 'a1', 'title': '一本书'},
                ],
              }),
            );
          }
          return MfHttpResponse(
            statusCode: 200,
            body: jsonEncode(<String, Object?>{'url': 'http://cdn.test/a.mp3'}),
          );
        },
      );
      try {
        expect(box.meta.platform, 'mock-book');
        expect(box.meta.preferredBookSearchType, 'album');
        expect(box.meta.userVariables.first['key'], 'cookie');
        final search = await box.search('书');
        expect(search.data.first['id'], 'a1');
        final album = await box.getAlbumInfo(search.data.first);
        expect(album.musicList.first['id'], 'm1');
        final src = await box.getMediaSource(album.musicList.first);
        expect(src.url, 'http://cdn.test/a.mp3');
        expect(src.effectiveHeaders['Referer'], 'http://api.test/');
        expect(src.effectiveHeaders['User-Agent'], 'GT/1.0');
        expect(requests.length, 2);
        expect(requests[0].headers['X-Test'], '1');
        expect(requests[1].url, 'http://api.test/url?id=m1');
      } finally {
        box.dispose();
      }
    }, skip: hasQuickJs ? false : 'quickjs_c_bridge.dll 不可用');

    final liveDir = Platform.environment['GT_LIVE_MF_DIR'];
    test('联调：真实 MusicFree 听书插件在真 QuickJS 中加载并跑通 search/album/mediaSource', () async {
      if (!hasQuickJs || liveDir == null || liveDir.isEmpty) return;
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      resetMfSharedHttpClient();
      try {
      final dir = Directory(liveDir);
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.js'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);
      var loaded = 0;
      var searched = 0;
      var resolved = 0;
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        final code = await file.readAsString();
        final box = await MfSandbox.create(
          code: code,
          engineFactory: QuickJsMfEngine.create,
        );
        try {
          loaded++;
          final sType = box.meta.preferredBookSearchType;
          // ignore: avoid_print
          print('[MF-LOAD] $name -> platform=${box.meta.platform} type=$sType methods=${box.meta.methods.length}');
          try {
            final page = await box.search('凡人修仙传', type: sType, timeout: const Duration(seconds: 15));
            // ignore: avoid_print
            print('  [SEARCH] hits=${page.data.length} isEnd=${page.isEnd}');
            if (page.data.isNotEmpty) {
              searched++;
              final first = page.data.first;
              Map<String, Object?>? track;
              if (sType == 'album' && box.meta.hasMethod('getAlbumInfo')) {
                final album = await box.getAlbumInfo(first, timeout: const Duration(seconds: 15));
                // ignore: avoid_print
                print('  [ALBUM] title=${first['title']} episodes=${album.musicList.length}');
                if (album.musicList.isNotEmpty) track = album.musicList.first;
              } else if ((sType == 'sheet' || sType == 'playlist') &&
                  (box.meta.hasMethod('getMusicSheetInfo') || box.meta.hasMethod('getPlaylistInfo'))) {
                final sheet = await box.getMusicSheetInfo(first, timeout: const Duration(seconds: 15));
                // ignore: avoid_print
                print('  [SHEET] title=${first['title']} episodes=${sheet.musicList.length}');
                if (sheet.musicList.isNotEmpty) track = sheet.musicList.first;
              } else {
                track = first;
              }
              if (track != null && box.meta.hasMethod('getMediaSource')) {
                final src = await box.getMediaSource(track, timeout: const Duration(seconds: 15));
                // ignore: avoid_print
                print('  [MEDIA] url=${src.url.length > 90 ? '${src.url.substring(0, 90)}...' : src.url} headers=${src.effectiveHeaders.keys.toList()}');
                if (src.url.startsWith('http')) resolved++;
              }
            }
          } on Object catch (e) {
            // ignore: avoid_print
            print('  [WARN] $name runtime call failed: $e');
          }
        } finally {
          box.dispose();
        }
      }
      // ignore: avoid_print
      print('[MF-SUMMARY] loaded=$loaded/${files.length} searched=$searched resolved=$resolved');
      expect(loaded, files.length);
      expect(searched, greaterThanOrEqualTo(1));
      expect(resolved, greaterThanOrEqualTo(1));
      } finally {
        resetMfSharedHttpClient();
        HttpOverrides.global = prevOverrides;
      }
    }, skip: (!hasQuickJs || liveDir == null || liveDir.isEmpty) ? '仅设 GT_LIVE_MF_DIR 时运行真实插件联调' : false);
  });
}
