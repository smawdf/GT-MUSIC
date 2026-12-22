import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_hub.dart';
import 'package:gt_listen/mf_plugin.dart';
import 'package:gt_listen/mf_plugin_import.dart';
import 'package:gt_listen/mf_sandbox.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestEngine implements MfEngine {
  _TestEngine(this._onMessage, this.meta, this.searchData, this.searchError);

  final void Function(Map<String, Object?>) _onMessage;
  final Map<String, Object?> meta;
  final List<Object?> searchData;
  final String? searchError;
  int disposed = 0;

  @override
  String evaluate(String code) {
    if (code.startsWith('__mf_load(')) {
      return jsonEncode(<String, Object?>{'ok': true, 'meta': meta});
    }
    if (code.startsWith('__mf_setup(')) return 'null';
    if (code.startsWith('__mf_invoke(')) {
      final open = code.indexOf('(');
      final inner = code.substring(open + 1, code.lastIndexOf(')'));
      final parts = _splitJsonArgs(inner);
      final callId = jsonDecode(parts[1]) as String;
      final method = jsonDecode(parts[2]) as String;
      if (method == 'search' && searchError != null) {
        _onMessage(<String, Object?>{
          'action': 'callResult',
          'data': <String, Object?>{
            'callId': callId,
            'ok': false,
            'error': searchError,
          },
        });
        return 'null';
      }
      final result = method == 'search'
          ? <String, Object?>{
              'isEnd': true,
              'data': searchData,
            }
          : <String, Object?>{};
      _onMessage(<String, Object?>{
        'action': 'callResult',
        'data': <String, Object?>{'callId': callId, 'ok': true, 'result': result},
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
  void dispose() {
    disposed++;
  }
}

Map<String, Object?> _meta({
  String platform = 'DemoPlatform',
  String version = '1.2.3',
  String author = 'tester',
  String srcUrl = 'https://example.com/src.js',
  List<String> methods = const <String>['search'],
}) =>
    <String, Object?>{
      'platform': platform,
      'version': version,
      'author': author,
      'srcUrl': srcUrl,
      'supportedSearchType': <String>['album'],
      'methods': methods,
    };

MfEngineFactory _factory({
  Map<String, Object?>? meta,
  List<Object?>? searchData,
  String? searchError,
  List<_TestEngine>? created,
}) {
  return (onMessage) {
    final engine = _TestEngine(
      onMessage,
      meta ?? _meta(),
      searchData ?? <Object?>[
        <String, Object?>{
          'id': 'a1',
          'title': '凡人修仙传',
          'artist': '张三',
        },
      ],
      searchError,
    );
    created?.add(engine);
    return engine;
  };
}

void main() {
  group('extractMfUrls', () {
    test('extracts multi-line urls, deduplicates, ignores non-http', () {
      final urls = extractMfUrls('''
        "https://a.com/1.js" and https://a.com/1.js
        [http://b.com/2.js], (ftp://c.com/3.js), plain text
        'https://d.com/4.js?x=1&y=2'
      ''');
      expect(
        urls.map((u) => u.toString()).toList(),
        <String>[
          'https://a.com/1.js',
          'http://b.com/2.js',
          'https://d.com/4.js?x=1&y=2',
        ],
      );
    });
  });

  group('fetchSubscription', () {
    test('returns parsed subscription items', () async {
      final items = await MfPluginImporter.fetchSubscription(
        Uri.parse('https://example.com/sub.json'),
        fetch: (uri) async => jsonEncode(<String, Object?>{
          'plugins': <Object?>[
            <String, Object?>{
              'name': 'Demo',
              'url': 'https://example.com/demo.js',
            },
          ],
        }),
      );
      expect(items.length, 1);
      expect(items.single.name, 'Demo');
      expect(items.single.url, 'https://example.com/demo.js');
    });

    test('throws when no usable plugin links', () async {
      await expectLater(
        MfPluginImporter.fetchSubscription(
          Uri.parse('https://example.com/empty.json'),
          fetch: (uri) async => '{"plugins": []}',
        ),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('订阅清单中没有可用的插件链接'),
        )),
      );
    });
  });

  group('parseAndValidate', () {
    test('extracts meta and disposes sandbox', () async {
      final created = <_TestEngine>[];
      final entry = await MfPluginImporter.parseAndValidate(
        'module.exports = {};',
        engineFactory: _factory(created: created),
        preload: '',
      );
      expect(created.single.disposed, 1);
      expect(entry.platform, 'DemoPlatform');
      expect(entry.name, 'DemoPlatform');
      expect(entry.version, '1.2.3');
      expect(entry.author, 'tester');
      expect(entry.srcUrl, 'https://example.com/src.js');
      expect(entry.enabled, isTrue);
      expect(entry.id, MfPluginEntry.idOf('DemoPlatform', entry.srcUrl));
    });

    test('rejects empty code and invalid plugin', () async {
      final created = <_TestEngine>[];
      await expectLater(
        MfPluginImporter.parseAndValidate(
          '   ',
          engineFactory: _factory(created: created),
          preload: '',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        MfPluginImporter.parseAndValidate(
          'bad.js',
          engineFactory: _factory(
            meta: _meta(methods: <String>[]),
            created: created,
          ),
          preload: '',
        ),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('不是有效的 MusicFree 插件'),
        )),
      );
      expect(created.single.disposed, 1);
    });
  });

  group('importItems', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('adds, updates preserving disabled/values, isolates bad item', () async {
      final dir = await Directory.systemTemp.createTemp('mf_import_test_');
      addTearDown(() async => dir.delete(recursive: true));
      final store = MfPluginStore(baseDir: dir);
      final created = <_TestEngine>[];
      final factory = _factory(created: created);

      final existingId = MfPluginEntry.idOf('DemoPlatform', 'https://example.com/src.js');
      final existing = <MfPluginEntry>[
        MfPluginEntry(
          id: existingId,
          name: 'Old',
          platform: 'DemoPlatform',
          enabled: false,
          userVariableValues: const <String, String>{'token': 'abc'},
          addedAt: 1000,
          updatedAt: 1000,
        ),
      ];

      final outcome = await MfPluginImporter.importItems(
        items: <MfImportItem>[
          MfImportItem(code: 'code-v2.js'),
          MfImportItem(code: ''),
          MfImportItem(
            code: 'code-other.js',
            srcUrl: 'https://example.com/other.js',
            fallbackName: 'Other',
          ),
        ],
        existing: existing,
        store: store,
        engineFactory: factory,
        preload: '',
      );

      expect(outcome.added, 1);
      expect(outcome.updated, 1);
      expect(outcome.errors.length, 1);
      expect(outcome.summaryText(), '新增 1 个，更新 1 个，失败 1 个');
      expect(outcome.entries.length, 2);
      final updated = outcome.entries.firstWhere((e) => e.id == existingId);
      expect(updated.enabled, isFalse);
      expect(updated.userVariableValues, <String, String>{'token': 'abc'});
      expect(updated.addedAt, 1000);
      expect(updated.name, 'DemoPlatform');
      expect(await store.readCode(updated), 'code-v2.js');
      final added = outcome.entries.firstWhere((e) => e.id != existingId);
      expect(await store.readCode(added), 'code-other.js');
      expect(created.every((e) => e.disposed == 1), isTrue);
    });

    test('summaryText with no valid plugins', () {
      expect(const MfImportOutcome(entries: <MfPluginEntry>[]).summaryText(),
          '未导入有效插件');
    });
  });

  group('importFromUrls', () {
    test('isolates fetch error from valid URL', () async {
      final dir = await Directory.systemTemp.createTemp('mf_import_urls_');
      addTearDown(() async => dir.delete(recursive: true));
      final store = MfPluginStore(baseDir: dir);
      final good = Uri.parse('https://example.com/good.js');
      final bad = Uri.parse('https://example.com/bad.js');
      final outcome = await MfPluginImporter.importFromUrls(
        urls: <Uri>[bad, good],
        existing: const <MfPluginEntry>[],
        store: store,
        namesByUrl: <String, String>{good.toString(): 'GoodName'},
        fetch: (uri) async {
          if (uri == bad) throw const HttpException('404');
          return 'valid-code.js';
        },
        engineFactory: _factory(),
        preload: '',
      );
      expect(outcome.added, 1);
      expect(outcome.errors.length, 1);
      expect(outcome.errors.single, contains('bad.js'));
      expect(outcome.entries.single.name, 'GoodName');
      expect(await store.readCode(outcome.entries.single), 'valid-code.js');
    });
  });

  group('checkPlugin', () {
    test('ok with hits', () async {
      final entry = MfPluginEntry(
        id: MfPluginEntry.idOf('DemoPlatform', 'check'),
        name: 'Demo',
        platform: 'DemoPlatform',
        enabled: false,
      );
      final hub = MfHub(
        loadCode: (e) async => 'code.js',
        engineFactory: _factory(),
        preload: '',
      );
      final result = await MfPluginImporter.checkPlugin(entry, hub: hub);
      expect(result.ok, isTrue);
      expect(result.hits, 1);
      expect(result.sampleTitle, '凡人修仙传');
      expect(result.summary, '可用 · 1 条 · ${result.ms}ms');
    });

    test('error case and summary', () async {
      final entry = MfPluginEntry(
        id: 'err',
        name: 'Broken',
        platform: 'DemoPlatform',
      );
      final hub = MfHub(
        loadCode: (e) async => 'code.js',
        engineFactory: _factory(searchError: 'network down'),
        preload: '',
      );
      final result = await MfPluginImporter.checkPlugin(
        entry,
        hub: hub,
        timeout: const Duration(seconds: 1),
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('network down'));
      expect(result.summary, startsWith('失败：'));
    });
  });
}
