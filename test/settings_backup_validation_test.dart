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
      'set.autoCheckUpdate': true,
      'set.eqLastCustomBands': '[0,0,0,0,0]',
      'set.eqPreset': 'off',
      'set.eqLastPreset': 'custom',
      'set.queueMode': jsonEncode({
        'repeat': 'all',
        'shuffle': false,
        'autoPlay': true,
      }),
      'set.playMode': 'shuffle',
      'set.preloadAhead': 2,
      'pref.speed': 1.25,
      'pref.lyricScale': 1.2,
      'pref.lyricAlign': 'center',
      'pref.lyricFont': 'serif',
      'pref.lyricGlowSpeed': 1.25,
      'pref.lyricOffset': 500,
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
        'prefs': {
          'set.autoResume': 'false',
          'set.autoCheckUpdate': 'false',
          'pref.speed': '1.5',
        },
      }),
    );
    expect(result.applied, 0);
    expect(result.skipped, 3);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('set.autoResume'), isTrue);
    expect(prefs.getBool('set.autoCheckUpdate'), isTrue);
    expect(prefs.getDouble('pref.speed'), 1.25);
  });

  test('export and restore preserve custom EQ curve saved while EQ is off',
      () async {
    final customBands = jsonEncode(<double>[1.5, -2, 3, -4.5, 5]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('set.eqLastCustomBands', customBands);
    await prefs.setBool('set.autoCheckUpdate', false);

    final exported = await backup.exportJson();
    final exportedPrefs = (jsonDecode(exported) as Map)['prefs'] as Map;
    expect(exportedPrefs['set.eqLastCustomBands'], customBands);
    expect(exportedPrefs['set.autoCheckUpdate'], isFalse);

    await prefs.remove('set.eqLastCustomBands');
    await prefs.setBool('set.autoCheckUpdate', true);
    final result = await backup.applyJson(exported);
    expect(result.applied, exportedPrefs.length);
    expect(result.skipped, 0);
    expect(prefs.getString('set.eqLastCustomBands'), customBands);
    expect(prefs.getBool('set.autoCheckUpdate'), isFalse);
  });

  test('restore rejects malformed new setting values', () async {
    final result = await backup.applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'set.eqLastCustomBands': '[0,0,0,0,99]',
          'set.autoCheckUpdate': 0,
          'set.queueMode': jsonEncode({
            'repeat': 'all',
            'shuffle': false,
            'autoPlay': 'true',
          }),
        },
      }),
    );
    expect(result.applied, 0);
    expect(result.skipped, 3);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('set.eqLastCustomBands'), '[0,0,0,0,0]');
    expect(prefs.getBool('set.autoCheckUpdate'), isTrue);
    expect(jsonDecode(prefs.getString('set.queueMode')!)['autoPlay'], isTrue);
  });

  test('legacy backup without autoPlay leaves no autoPlay key', () async {
    final result = await backup.applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'set.queueMode': jsonEncode({'repeat': 'one', 'shuffle': true}),
        },
      }),
    );
    expect(result.applied, 1);
    final prefs = await SharedPreferences.getInstance();
    final mode = jsonDecode(prefs.getString('set.queueMode')!) as Map;
    expect(mode['repeat'], 'one');
    expect(mode['shuffle'], isTrue);
    expect(mode.containsKey('autoPlay'), isFalse);
  });

  test('backup with explicit autoPlay overrides the device flag', () async {
    final result = await backup.applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'set.queueMode': jsonEncode({
            'repeat': 'all',
            'shuffle': false,
            'autoPlay': false,
          }),
        },
      }),
    );
    expect(result.applied, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('set.queueMode')!)['autoPlay'], isFalse);
  });

  test('restore skips out-of-range numeric and enum settings', () async {
    final result = await backup.applyJson(
      jsonEncode({
        'app': 'gt_listen',
        'version': 1,
        'prefs': {
          'pref.speed': 4.5,
          'pref.lyricScale': 99.0,
          'pref.lyricGlowSpeed': 3.0,
          'pref.lyricOffset': 4000,
          'set.preloadAhead': 9,
          'pref.lyricAlign': 'sideways',
          'pref.lyricFont': 'comic',
          'set.playMode': 'repeat',
        },
      }),
    );
    expect(result.applied, 0);
    expect(result.skipped, 8);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('pref.speed'), 1.25);
    expect(prefs.getDouble('pref.lyricScale'), 1.2);
    expect(prefs.getDouble('pref.lyricGlowSpeed'), 1.25);
    expect(prefs.getInt('pref.lyricOffset'), 500);
    expect(prefs.getInt('set.preloadAhead'), 2);
    expect(prefs.getString('pref.lyricAlign'), 'center');
    expect(prefs.getString('pref.lyricFont'), 'serif');
    expect(prefs.getString('set.playMode'), 'shuffle');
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
