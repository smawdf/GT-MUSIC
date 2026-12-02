import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/core/settings_backup.dart';
import 'package:gt_listen/library_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const backup = SettingsBackup();
  const original = LibraryEntry(
    kind: LibraryKind.album,
    sourceId: 'wy',
    id: '1',
    name: 'Original',
  );
  late String saved;

  setUp(() {
    saved = jsonEncode(original.toJson());
    SharedPreferences.setMockInitialValues({
      'library.v1': <String>[saved],
      'set.autoResume': true,
      'pref.speed': 1.25,
    });
  });

  final invalidLibraries = <String, Object>{
    'wrong container': 'a string rather than string-list',
    'wrong row type': [123],
    'invalid JSON row': ['{broken'],
    'scalar JSON row': ['12'],
    'wrong kind': [
      jsonEncode({'kind': 'wrong', 'source': 'wy', 'id': '2', 'name': 'Bad'}),
    ],
    'missing id': [
      jsonEncode({'kind': 'album', 'source': 'wy', 'name': 'Bad'}),
    ],
    'nested name': [
      jsonEncode({
        'kind': 'album',
        'source': 'wy',
        'id': '2',
        'name': {'text': 'Bad'},
      }),
    ],
  };

  for (final invalid in invalidLibraries.entries) {
    test(
      'restore rejects library ${invalid.key} and preserves favorites',
      () async {
        final result = await backup.applyJson(
          jsonEncode({
            'app': 'gt_listen',
            'version': 1,
            'prefs': {},
            'content': {'library.v1': invalid.value},
          }),
        );
        expect(result.ok, isTrue);
        expect(result.content, 0);
        expect(result.skipped, 1);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getStringList('library.v1'), [saved]);
        expect((await LibraryStore.load()).single.key, original.key);
      },
    );
  }

  test('restore checks the expected primitive type per setting', () async {
    final result = await backup.applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {'set.autoResume': 'false', 'pref.speed': '1.5'},
      }),
    );
    expect(result.applied, 0);
    expect(result.skipped, 2);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('set.autoResume'), isTrue);
    expect(prefs.getDouble('pref.speed'), 1.25);
  });

  test(
    'valid v1 backup with optional library fields omitted still restores',
    () async {
      final row = jsonEncode({
        'kind': 'album',
        'source': 'wy',
        'id': '2',
        'name': 'Imported',
      });
      final result = await backup.applyJson(
        jsonEncode({
          'app': 'gt_listen',
          'version': 1,
          'prefs': {'set.autoResume': false},
          'content': {
            'library.v1': [row],
          },
        }),
      );
      expect(result.applied, 1);
      expect(result.content, 1);
      expect(result.skipped, 0);
      expect((await LibraryStore.load()).single.id, '2');
    },
  );
}
