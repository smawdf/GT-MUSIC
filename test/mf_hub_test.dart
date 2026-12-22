import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/mf_hub.dart';
import 'package:gt_listen/mf_plugin.dart';
import 'package:gt_listen/mf_sandbox.dart';
import 'package:gt_listen/remote_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fake engine that answers the MF sandbox protocol directly.
class FakeMfEngine implements MfEngine {
  FakeMfEngine(this._onMessage, this._calls);

  final void Function(Map<String, Object?>) _onMessage;
  final Map<String, Object Function(String method, List<Object?> args)> _calls;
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
      final inner = code.substring(open + 1, close);
      // Args are JSON-encoded: key, callId, method, args
      final parts = _splitJsonArgs(inner);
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
  void dispose() {
    _disposed++;
  }
}

MfEngineFactory _engineFactory(
  Map<String, Object Function(String, List<Object?>)> calls, {
  List<FakeMfEngine>? created,
}) {
  return (onMessage) {
    final engine = FakeMfEngine(onMessage, calls);
    created?.add(engine);
    return engine;
  };
}

MfPluginEntry _entry(String id, {bool enabled = true, int updatedAt = 1}) =>
    MfPluginEntry(
      id: id,
      name: 'plugin-$id',
      platform: 'test',
      version: '1.0.0',
      enabled: enabled,
      updatedAt: updatedAt,
    );

void main() {
  group('parseMfSubscription', () {
    test('parses wrapper and bare array, skips bad urls', () {
      final wrapped = parseMfSubscription(jsonEncode(<String, Object?>{
        'plugins': <Object?>[
          <String, Object?>{'name': 'Ximalaya', 'url': 'https://a.com/p.js', 'version': '1'},
          <String, Object?>{'name': 'bad', 'url': 'ftp://a.com/p.js'},
          <String, Object?>{'name': 'relative', 'url': '/p.js'},
        ],
      }));
      expect(wrapped, hasLength(1));
      expect(wrapped.first.name, 'Ximalaya');

      final bare = parseMfSubscription(jsonEncode(<Object?>[
        <String, Object?>{'name': 'A', 'url': 'http://b.com/a.js'},
      ]));
      expect(bare, hasLength(1));
      expect(parseMfSubscription('not json'), isEmpty);
    });

    test('looksLikeAudiobookPlugin', () {
      expect(looksLikeAudiobookPlugin('喜马拉雅插件', 'https://x.com'), isTrue);
      expect(looksLikeAudiobookPlugin('generic', 'https://x.com/lrts.js'), isTrue);
      expect(looksLikeAudiobookPlugin('music player', 'https://x.com/m.js'), isFalse);
    });
  });

  group('MfPluginStore', () {
    test('encode/decode roundtrip', () {
      final entry = _entry('abc', updatedAt: 42);
      final raw = MfPluginStore.encodeEntries(<MfPluginEntry>[entry]);
      final decoded = MfPluginStore.decodeEntries(raw);
      expect(decoded, hasLength(1));
      expect(decoded.first.id, 'abc');
      expect(decoded.first.updatedAt, 42);
      expect(MfPluginStore.decodeEntries('garbage'), isEmpty);
    });

    test('disk read/write/delete', () async {
      final dir = await Directory.systemTemp.createTemp('mf_store_test');
      addTearDown(() => dir.delete(recursive: true));
      final store = MfPluginStore(baseDir: dir);
      final entry = _entry('disk-id');
      expect(await store.readCode(entry), isNull);
      await store.writeCode(entry, 'console.log(1);');
      expect(await store.readCode(entry), 'console.log(1);');
      await store.deleteCode(entry);
      expect(await store.readCode(entry), isNull);
    });

    test('save/load via SharedPreferences', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final entry = _entry('pref-id', updatedAt: 99);
      await MfPluginStore.saveEntries(<MfPluginEntry>[entry]);
      final loaded = await MfPluginStore.loadEntries();
      expect(loaded, hasLength(1));
      expect(loaded.first.id, 'pref-id');
      expect(loaded.first.updatedAt, 99);
    });
  });

  group('MfHub', () {
    test('searchBooks fans out and isolates failures', () async {
      final calls = <String, Object Function(String, List<Object?>)>{
        'search': (_, args) => <String, Object?>{
          'isEnd': true,
          'data': <Object?>[
            <String, Object?>{
              'id': 'album-1',
              'title': 'Album One',
              'worksNum': 5,
              'coverImg': 'https://img/a.jpg',
              'description': 'desc',
            },
            <String, Object?>{
              'id': 'sheet-1',
              'title': 'Sheet One',
              'kind': 'sheet',
              'count': 3,
              'artwork': 'https://img/s.jpg',
              'intro': 'intro',
            },
            <String, Object?>{
              'id': 'song-1',
              'title': 'Song One',
              'kind': 'music',
              'duration': 180,
              'pic': 'https://img/m.jpg',
            },
          ],
        },
      };
      final good = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (entry) async => '// code',
        engineFactory: _engineFactory(calls),
        preload: '',
      );
      addTearDown(good.dispose);
      final books = await good.searchBooks('hello', perPluginTimeout: const Duration(seconds: 2));
      expect(books, hasLength(3));
      expect(books[0].id, 'p1:a:album-1');
      expect(books[0].sourceId, RemoteBook.mf);
      expect(books[0].cover, 'https://img/a.jpg');
      expect(books[0].episodeCount, 5);
      expect(books[1].id, 'p1:s:sheet-1');
      expect(books[2].id, 'p1:m:song-1');
      expect(books[2].rid, 'mf:p1:song-1');
      expect(books[2].episodeCount, 1);

      final bad = MfHub(
        plugins: <MfPluginEntry>[_entry('p1'), _entry('p2')],
        loadCode: (entry) async => entry.id == 'p2' ? null : '// code',
        engineFactory: _engineFactory(calls),
        preload: '',
      );
      addTearDown(bad.dispose);
      final mixed = await bad.searchBooks('hello', perPluginTimeout: const Duration(seconds: 2));
      expect(mixed, hasLength(3));
      expect(mixed.every((b) => b.id.startsWith('p1:')), isTrue);
    });

    test('loadBook multi-page pagination, dedup, cold-start fallback', () async {
      var pageCalls = 0;
      final calls = <String, Object Function(String, List<Object?>)>{
        'getAlbumInfo': (_, args) {
          final page = (args[1] as num).toInt();
          pageCalls++;
          if (page == 1) {
            return <String, Object?>{
              'isEnd': false,
              'musicList': <Object?>[
                <String, Object?>{'id': 't1', 'title': 'Track 1', 'duration': 100},
                <String, Object?>{'id': 't2', 'title': 'Track 2', 'duration': 200},
              ],
            };
          }
          return <String, Object?>{
            'isEnd': true,
            'musicList': <Object?>[
              <String, Object?>{'id': 't2', 'title': 'Track 2 dup', 'duration': 200},
              <String, Object?>{'id': 't3', 'title': 'Track 3', 'duration': 300},
            ],
          };
        },
      };
      final hub = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (entry) async => '// code',
        engineFactory: _engineFactory(calls),
        preload: '',
      );
      addTearDown(hub.dispose);
      final book = RemoteBook(
        id: 'p1:a:album-1',
        title: 'Cold Book',
        artist: 'p1',
        author: '',
        cover: '',
        desc: '',
        categoryId: '',
        sourceId: RemoteBook.mf,
      );
      final audio = await hub.loadBook(book, pageTimeout: const Duration(seconds: 2));
      expect(pageCalls, 2);
      expect(audio.episodes, hasLength(3));
      expect(audio.episodes.map((e) => e.rid), <String>[
        'mf:p1:t1',
        'mf:p1:t2',
        'mf:p1:t3',
      ]);
      expect(audio.episodes[0].duration, 100);
    });

    test('loadBook single-track shortcut', () async {
      final hub = MfHub(
        plugins: <MfPluginEntry>[_entry('p1')],
        loadCode: (entry) async => '// code',
        engineFactory: _engineFactory(<String, Object Function(String, List<Object?>)>{}),
        preload: '',
      );
      addTearDown(hub.dispose);
      final book = RemoteBook(
        id: 'p1:m:song:with:colons',
        title: 'Song',
        artist: 'p1',
        author: '',
        cover: '',
        desc: '',
        categoryId: '',
        sourceId: RemoteBook.mf,
        trackSeconds: 180,
      );
      final audio = await hub.loadBook(book);
      expect(audio.episodes, hasLength(1));
      expect(audio.episodes.first.rid, 'mf:p1:song:with:colons');
      expect(audio.episodes.first.duration, 180);
    });

    test('resolveLink with dynamic headers and setPlugins disposal', () async {
      final created = <FakeMfEngine>[];
      final calls = <String, Object Function(String, List<Object?>)>{
        'getMediaSource': (_, args) => <String, Object?>{
          'url': 'https://cdn.example.com/audio.m4a',
          'headers': <String, Object?>{
            'User-Agent': 'Mozilla/5.0',
            'Referer': 'https://example.com/',
          },
        },
      };
      final entry = _entry('p1');
      final hub = MfHub(
        plugins: <MfPluginEntry>[entry],
        loadCode: (entry) async => '// code',
        engineFactory: _engineFactory(calls, created: created),
        preload: '',
      );
      addTearDown(hub.dispose);
      final link = await hub.resolveLink('mf:p1:track:1');
      expect(link.url, 'https://cdn.example.com/audio.m4a');
      expect(link.headers['User-Agent'], 'Mozilla/5.0');
      expect(link.headers['Referer'], 'https://example.com/');

      expect(created, isNotEmpty);
      final first = created.first;
      expect(first.disposed, isFalse);
      hub.setPlugins(<MfPluginEntry>[entry.copyWith(enabled: false)]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(first.disposed, isTrue);

      // Also dispose on version change.
      final hub2 = MfHub(
        plugins: <MfPluginEntry>[entry],
        loadCode: (e) async => '// code',
        engineFactory: _engineFactory(calls, created: created),
        preload: '',
      );
      addTearDown(hub2.dispose);
      await hub2.resolveLink('mf:p1:track:2');
      final second = created.last;
      hub2.setPlugins(<MfPluginEntry>[entry.copyWith(version: '2.0.0')]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(second.disposed, isTrue);
    });

    test('spec and accepters', () {
      expect(MfHub.acceptsRid('mf:p1:t1'), isTrue);
      expect(MfHub.acceptsRid('other:p1:t1'), isFalse);
      final hub = MfHub(loadCode: (e) async => '//', preload: '');
      addTearDown(hub.dispose);
      expect(hub.spec.id, kMfSpecId);
      expect(hub.spec.accepts?.call('mf:x:y'), isTrue);
    });
  });
}
