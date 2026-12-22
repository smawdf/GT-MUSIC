import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/book_search.dart';
import 'package:gt_listen/mf_hub.dart';
import 'package:gt_listen/mf_plugin.dart';
import 'package:gt_listen/mf_sandbox.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:gt_listen/source.dart';
import 'package:gt_listen/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal MF engine: answers load/setup, dispatches methods to [calls].
class _Engine implements MfEngine {
  _Engine(this.calls);
  final Map<String, Object Function(List<Object?>)> calls;
  void Function(Map<String, Object?>)? onMessage;

  @override
  String evaluate(String code) {
    if (code.startsWith('__mf_load(')) {
      return jsonEncode(<String, Object?>{
        'ok': true,
        'meta': <String, Object?>{
          'platform': 'test',
          'supportedSearchType': <String>['album'],
          'methods': <String>['search', 'getMediaSource'],
        },
      });
    }
    if (code.startsWith('__mf_setup(')) return 'null';
    if (code.startsWith('__mf_invoke(')) {
      final inner = code.substring(code.indexOf('(') + 1, code.lastIndexOf(')'));
      final parts = _split(inner);
      final callId = jsonDecode(parts[1]) as String;
      final method = jsonDecode(parts[2]) as String;
      final args = jsonDecode(parts[3]) as List<Object?>;
      Object result;
      try {
        result = calls[method]?.call(args) ?? <String, Object?>{};
      } catch (_) {
        onMessage?.call(<String, Object?>{
          'action': 'callResult',
          'data': <String, Object?>{'callId': callId, 'ok': false, 'error': 'stub'},
        });
        return 'null';
      }
      onMessage?.call(<String, Object?>{
        'action': 'callResult',
        'data': <String, Object?>{'callId': callId, 'ok': true, 'result': result},
      });
      return 'null';
    }
    return 'null';
  }

  static List<String> _split(String s) {
    final out = <String>[];
    var depth = 0;
    var start = 0;
    var quoted = false;
    var escaped = false;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (c == r'\') {
          escaped = true;
        } else if (c == '"') {
          quoted = false;
        }
        continue;
      }
      if (c == '"') {
        quoted = true;
      } else if (c == '{' || c == '[') {
        depth++;
      } else if (c == '}' || c == ']') {
        depth--;
      } else if (c == ',' && depth == 0) {
        out.add(s.substring(start, i).trim());
        start = i + 1;
      }
    }
    out.add(s.substring(start).trim());
    return out;
  }

  @override
  void pump() {}

  @override
  void dispose() {}
}

MfEngineFactory _factory(Map<String, Object Function(List<Object?>)> calls) =>
    (onMessage) {
      final engine = _Engine(calls);
      engine.onMessage = onMessage;
      return engine;
    };

MfPluginEntry _entry(String id) => MfPluginEntry(
      id: id,
      name: 'plugin-$id',
      platform: 'test',
      version: '1.0.0',
      enabled: true,
      updatedAt: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('BookSearchService merges MF hits and tolerates null mfHub', () async {
    final hub = MfHub(
      plugins: <MfPluginEntry>[_entry('p1')],
      loadCode: (entry) async => '//',
      engineFactory: _factory(<String, Object Function(List<Object?>)>{
        'search': (_) => <String, Object?>{
          'isEnd': true,
          'data': <Object?>[
            <String, Object?>{'id': 'album-1', 'title': 'MF 三国', 'worksNum': 3},
          ],
        },
      }),
      preload: '',
    );
    addTearDown(hub.dispose);

    final svc = BookSearchService(mfHub: hub);
    addTearDown(svc.dispose);
    final hits = await svc.search('三国');
    final mf = hits.books.where((b) => b.sourceId == RemoteBook.mf).toList();
    expect(mf, hasLength(1));
    expect(mf.first.id, 'p1:a:album-1');

    final bare = BookSearchService();
    addTearDown(bare.dispose);
    expect((await bare.search('三国')).books, isEmpty);
  });

  test('SourceRouter resolves mf: rid with dynamic headers end-to-end', () async {
    final hub = MfHub(
      plugins: <MfPluginEntry>[_entry('p1')],
      loadCode: (entry) async => '//',
      engineFactory: _factory(<String, Object Function(List<Object?>)>{
        'getMediaSource': (_) => <String, Object?>{
          'url': 'https://cdn.test/track.mp3',
          'headers': <String, Object?>{
            'Referer': 'https://plugin.test/',
            'User-Agent': 'MF-UA',
          },
        },
      }),
      preload: '',
    );
    addTearDown(hub.dispose);
    final router = SourceRouter(
      customSpecs: const <SourceSpec>[],
      extraSpecs: <SourceSpec>[hub.spec],
      mediaProbe: (url, headers) async =>
          const MediaProbe(bytes: 24 * 1024 * 1024, format: 'mp3'),
    );
    addTearDown(router.dispose);
    final resolved = await router.resolve('mf:p1:t1', forceRefresh: true);
    expect(resolved.url, 'https://cdn.test/track.mp3');
    expect(resolved.headers['Referer'], 'https://plugin.test/');
    expect(resolved.headers['User-Agent'], 'MF-UA');
  });

  test('AppState persists and reloads mfPlugins', () async {
    final state = AppState();
    addTearDown(state.dispose);
    state.markMfPlugins(<MfPluginEntry>[_entry('saved')]);
    await Future<void>.delayed(Duration.zero);

    final reloaded = AppState();
    addTearDown(reloaded.dispose);
    await reloaded.loadSettings();
    expect(reloaded.mfPlugins, hasLength(1));
    expect(reloaded.mfPlugins.first.id, 'saved');
  });
}
