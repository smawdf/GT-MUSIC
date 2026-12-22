import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_hub.dart';
import 'package:gt_listen/mf_plugin.dart';
import 'package:gt_listen/mf_sandbox.dart';
import 'package:gt_listen/remote_catalog.dart';

/// Fake engine that answers the MF sandbox protocol directly.
class _FakeEngine implements MfEngine {
  _FakeEngine(this._onMessage, this._calls);

  final void Function(Map<String, Object?>) _onMessage;
  final Map<String, Object Function(String, List<Object?>)> _calls;
  int _disposed = 0;
  bool get disposed => _disposed > 0;

  @override
  String evaluate(String code) {
    if (code.startsWith('__mf_load(')) {
      return jsonEncode(<String, Object?>{
        'ok': true,
        'meta': <String, Object?>{
          'platform': 'test',
          'supportedSearchType': <String>['album'],
          'methods': <String>['getAlbumInfo', 'getMusicSheetInfo'],
        },
      });
    }
    if (code.startsWith('__mf_setup(')) return 'null';
    if (code.startsWith('__mf_invoke(')) {
      final open = code.indexOf('(');
      final close = code.lastIndexOf(')');
      final parts = _splitJsonArgs(code.substring(open + 1, close));
      final callId = jsonDecode(parts[1]) as String;
      final method = jsonDecode(parts[2]) as String;
      final args = jsonDecode(parts[3]) as List<Object?>;
      Object result;
      try {
        result = _calls[method]?.call(method, args) ?? <String, Object?>{};
      } catch (e) {
        _onMessage(<String, Object?>{
          'action': 'callResult',
          'data': <String, Object?>{
            'callId': callId,
            'ok': false,
            'error': e.toString(),
          },
        });
        return 'null';
      }
      _onMessage(<String, Object?>{
        'action': 'callResult',
        'data': <String, Object?>{
          'callId': callId,
          'ok': true,
          'result': result,
        },
      });
    }
    return 'null';
  }

  static List<String> _splitJsonArgs(String s) {
    final parts = <String>[];
    var depth = 0;
    var inString = false;
    var escaped = false;
    var start = 0;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == r'\') {
          escaped = true;
        } else if (c == '"') {
          inString = false;
        }
        continue;
      }
      if (c == '"') {
        inString = true;
      } else if (c == '{' || c == '[') {
        depth++;
      } else if (c == '}' || c == ']') {
        depth--;
      } else if (c == ',' && depth == 0) {
        parts.add(s.substring(start, i).trim());
        start = i + 1;
      }
    }
    parts.add(s.substring(start).trim());
    return parts;
  }

  @override
  void pump() {}

  @override
  void dispose() => _disposed++;
}

MfEngineFactory _factory(
  Map<String, Object Function(String, List<Object?>)> calls, {
  List<_FakeEngine>? created,
}) {
  return (onMessage) {
    final engine = _FakeEngine(onMessage, calls);
    created?.add(engine);
    return engine;
  };
}

MfPluginEntry _entry(String id, {bool enabled = true}) => MfPluginEntry(
      id: id,
      name: 'plugin-$id',
      platform: 'test',
      version: '1.0.0',
      enabled: enabled,
      updatedAt: 1,
    );

RemoteBook _book(String id) => RemoteBook(
      id: id,
      title: 'Book',
      artist: 'p',
      author: '',
      cover: '',
      desc: '',
      categoryId: '',
      sourceId: RemoteBook.mf,
    );

void main() {
  group('mf_sandbox fetcher limits', () {
    test('small body succeeds, oversized body throws network error', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      server.listen((req) async {
        if (req.uri.path == '/small') {
          req.response.add(utf8.encode('ok'));
        } else {
          req.response.add(List<int>.filled(2048, 65));
        }
        await req.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final fetch = createMfFetcher(maxResponseBytes: 1024);
      final small = await fetch(MfHttpRequest(
        url: '$base/small',
        method: 'GET',
        timeout: const Duration(seconds: 5),
        maxRedirects: 0,
        headers: const <String, String>{},
        responseType: 'text',
      ));
      expect(small.body, 'ok');
      expect(
        () => fetch(MfHttpRequest(
          url: '$base/big',
          method: 'GET',
          timeout: const Duration(seconds: 5),
          maxRedirects: 0,
          headers: const <String, String>{},
          responseType: 'text',
        )),
        throwsA(isA<MfSandboxError>()
            .having((e) => e.kind, 'kind', MfErrorKind.network)),
      );
    });
  });

  group('MfHub LRU & idle TTL', () {
    test('LRU cap 2 evicts oldest not most-recently-touched', () async {
      final created = <_FakeEngine>[];
      final calls = <String, Object Function(String, List<Object?>)>{
        'getAlbumInfo': (_, args) => <String, Object?>{
          'isEnd': true,
          'musicList': <Object?>[
            <String, Object?>{'id': 't', 'title': 'T'},
          ],
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[
          _entry('p1'),
          _entry('p2'),
          _entry('p3'),
        ],
        loadCode: (e) async => '// c',
        engineFactory: _factory(calls, created: created),
        preload: '',
        maxActiveSandboxes: 2,
        sandboxIdleTtl: null,
      );
      addTearDown(hub.dispose);
      await hub.loadBook(_book('p1:a:1'));
      await hub.loadBook(_book('p2:a:2'));
      await hub.loadBook(_book('p1:a:3')); // touch p1
      await hub.loadBook(_book('p3:a:4')); // evicts p2
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(created.length, 3);
      expect(created[0].disposed, isFalse); // p1 alive
      expect(created[1].disposed, isTrue); // p2 evicted
      expect(created[2].disposed, isFalse); // p3 alive
    });

    test('idle TTL auto-disposes sandbox', () async {
      final created = <_FakeEngine>[];
      final calls = <String, Object Function(String, List<Object?>)>{
        'getAlbumInfo': (_, args) => <String, Object?>{
          'isEnd': true,
          'musicList': <Object?>[
            <String, Object?>{'id': 't', 'title': 'T'},
          ],
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (e) async => '// c',
        engineFactory: _factory(calls, created: created),
        preload: '',
        sandboxIdleTtl: const Duration(milliseconds: 60),
      );
      addTearDown(hub.dispose);
      await hub.loadBook(_book('p1:a:1'));
      expect(created.single.disposed, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(created.single.disposed, isTrue);
    });

    test('in-flight sandboxes are never evicted mid-search when >maxActiveSandboxes', () async {
      final created = <_FakeEngine>[];
      final calls = <String, Object Function(String, List<Object?>)>{
        'search': (id, args) => <String, Object?>{
          'isEnd': true,
          'data': <Object?>[
            <String, Object?>{'id': 'b-$id', 'title': '书-$id'},
          ],
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[
          _entry('p1'),
          _entry('p2'),
          _entry('p3'),
          _entry('p4'),
          _entry('p5'),
          _entry('p6'),
        ],
        loadCode: (e) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return '// ${e.id}';
        },
        engineFactory: _factory(calls, created: created),
        preload: '',
        maxActiveSandboxes: 2,
        maxSearchConcurrency: 3,
        sandboxIdleTtl: null,
      );
      addTearDown(hub.dispose);

      final books = await hub.searchBooks('凡人');
      expect(books.length, 6);
      // 结束后空闲沙箱应收敛回 maxActiveSandboxes=2（其余 4 个被回收）。
      final alive = created.where((e) => !e.disposed).length;
      expect(alive, lessThanOrEqualTo(2));
    });

    test('searchBooks honors totalBudget and returns fast plugin hits early', () async {
      final calls = <String, Object Function(String, List<Object?>)>{
        'search': (_, args) => <String, Object?>{
          'isEnd': true,
          'data': <Object?>[
            <String, Object?>{'id': 'fast1', 'title': '快插件命中'},
          ],
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[
          _entry('fast'),
          _entry('slow'),
        ],
        loadCode: (e) async {
          if (e.id == 'slow') {
            await Future<void>.delayed(const Duration(seconds: 5));
          }
          return '// ${e.id}';
        },
        engineFactory: _factory(calls),
        preload: '',
        maxSearchConcurrency: 2,
        sandboxIdleTtl: null,
      );
      addTearDown(hub.dispose);

      final sw = Stopwatch()..start();
      final books = await hub.searchBooks(
        '凡人',
        perPluginTimeout: const Duration(seconds: 3),
        totalBudget: const Duration(milliseconds: 200),
      );
      sw.stop();
      expect(books.map((b) => b.title), contains('快插件命中'));
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });
  });

  group('MfHub search cooldown', () {
    test('failing plugin cools down, reset / manual test re-enables', () async {
      var searchCalls = 0;
      final calls = <String, Object Function(String, List<Object?>)>{
        'search': (_, args) {
          searchCalls++;
          throw StateError('boom');
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (e) async => '// c',
        engineFactory: _factory(calls),
        preload: '',
        searchCooldown: const Duration(seconds: 60),
      );
      addTearDown(hub.dispose);
      await hub.searchBooks('x', perPluginTimeout: const Duration(seconds: 1));
      expect(searchCalls, 1);
      await hub.searchBooks('x', perPluginTimeout: const Duration(seconds: 1));
      expect(searchCalls, 1); // skipped due to cooldown
      hub.resetCooldowns();
      await hub.searchBooks('x', perPluginTimeout: const Duration(seconds: 1));
      expect(searchCalls, 2);
    });
  });

  group('MfHub loadBook budget & fault tolerance', () {
    test('stops after page 1 when budget exhausted', () async {
      var pageCalls = 0;
      final calls = <String, Object Function(String, List<Object?>)>{
        'getAlbumInfo': (_, args) {
          final page = (args[1] as num).toInt();
          pageCalls++;
          return <String, Object?>{
            'isEnd': false,
            'musicList': <Object?>[
              <String, Object?>{'id': 't$page', 'title': 'T$page'},
            ],
          };
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (e) async => '// c',
        engineFactory: _factory(calls),
        preload: '',
        sandboxIdleTtl: null,
      );
      addTearDown(hub.dispose);
      final audio = await hub.loadBook(
        _book('p1:a:1'),
        pageTimeout: const Duration(seconds: 5),
        totalBudget: Duration.zero,
      );
      expect(pageCalls, 1);
      expect(audio.episodes, hasLength(1));
    });

    test('page 2 error returns page 1 episodes cleanly', () async {
      var pageCalls = 0;
      final calls = <String, Object Function(String, List<Object?>)>{
        'getAlbumInfo': (_, args) {
          final page = (args[1] as num).toInt();
          pageCalls++;
          if (page == 2) throw StateError('fail page 2');
          return <String, Object?>{
            'isEnd': false,
            'musicList': <Object?>[
              <String, Object?>{'id': 't1', 'title': 'T1'},
            ],
          };
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (e) async => '// c',
        engineFactory: _factory(calls),
        preload: '',
        sandboxIdleTtl: null,
      );
      addTearDown(hub.dispose);
      final audio = await hub.loadBook(
        _book('p1:a:1'),
        pageTimeout: const Duration(seconds: 5),
        totalBudget: const Duration(seconds: 5),
      );
      expect(pageCalls, 2);
      expect(audio.episodes, hasLength(1));
      expect(audio.episodes.first.rid, 'mf:p1:t1');
    });
  });
}
