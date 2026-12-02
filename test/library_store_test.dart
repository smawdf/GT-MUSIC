import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/library_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailFirstLibraryWriteStore extends InMemorySharedPreferencesStore {
  _FailFirstLibraryWriteStore(Map<String, Object> data) : super.withData(data);

  bool _failed = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (key == 'flutter.library.v1' && !_failed) {
      _failed = true;
      return Future<bool>.value(false);
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const album = LibraryEntry(
    kind: LibraryKind.album,
    sourceId: 'wy',
    id: '1901',
    name: 'Partners 拍档',
    artist: '周杰伦',
    date: '2002.04.26',
    trackCount: 13,
    cover: 'https://p1.music.126.net/a.jpg',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (var session = 0; session < 2; session++) {
    testWidgets(
      'idle serialization releases the previous widget zone $session',
      (tester) async {
        var completed = false;
        LibraryStore.toggle(album).then((saved) => completed = saved);
        await tester.pump();
        await tester.pump();
        expect(completed, isTrue);
      },
    );
  }

  test('收藏再取消：一条 JSON 落盘，键值带上全部字段', () async {
    expect(await LibraryStore.contains(album), isFalse);

    expect(await LibraryStore.toggle(album), isTrue);
    expect(await LibraryStore.contains(album), isTrue);

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('library.v1')!;
    expect(raw.length, 1);
    final map = jsonDecode(raw.single) as Map<String, dynamic>;
    expect(map['kind'], 'album');
    expect(map['source'], 'wy');
    expect(map['id'], '1901');
    expect(map['name'], 'Partners 拍档');
    expect(map['trackCount'], 13);

    final loaded = await LibraryStore.load();
    expect(loaded.length, 1);
    expect(loaded.single.key, 'album:wy:1901');

    expect(await LibraryStore.toggle(album), isFalse);
    expect(await LibraryStore.load(), isEmpty);
  });

  test('再收藏同一个：新的排在最前，不重复', () async {
    const second = LibraryEntry(
      kind: LibraryKind.album,
      sourceId: 'kg',
      id: '123',
      name: '叶惠美',
    );
    await LibraryStore.toggle(album);
    await LibraryStore.toggle(second);

    final loaded = await LibraryStore.load();
    expect(loaded.map((e) => e.name).toList(), <String>['叶惠美', 'Partners 拍档']);

    await LibraryStore.toggle(album);
    final after = await LibraryStore.load();
    expect(after.map((e) => e.name).toList(), <String>['叶惠美']);
  });

  test('老版本只存 source:id 时迁移成正经条目，并写回新键', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'album.favorites.v1': <String>['wy:1901'],
      'artist.favorites.v1': <String>['kg:3520'],
    });

    final loaded = await LibraryStore.load();
    expect(loaded.length, 2);
    expect(loaded.map((e) => e.key).toList(), <String>[
      'album:wy:1901',
      'artist:kg:3520',
    ]);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('library.v1')!.length, 2);

    // 二次加载不再重复迁移。
    final again = await LibraryStore.load();
    expect(again.length, 2);
  });

  test('按 key 删掉一条，其余不动', () async {
    const artist = LibraryEntry(
      kind: LibraryKind.artist,
      sourceId: 'wy',
      id: '6452',
      name: '周杰伦',
    );
    await LibraryStore.toggle(album);
    await LibraryStore.toggle(artist);
    expect((await LibraryStore.load()).length, 2);

    await LibraryStore.remove('album:wy:1901');
    final after = await LibraryStore.load();
    expect(after.map((e) => e.key).toList(), <String>['artist:wy:6452']);

    // 删不存在的 key 也不炸。
    await LibraryStore.remove('album:wy:nope');
    expect((await LibraryStore.load()).length, 1);
  });

  test('并发 toggle 串行化后两条收藏都保留', () async {
    const artist = LibraryEntry(
      kind: LibraryKind.artist,
      sourceId: 'wy',
      id: '6452',
      name: '周杰伦',
    );

    final results = await Future.wait<bool>(<Future<bool>>[
      LibraryStore.toggle(album),
      LibraryStore.toggle(artist),
    ]);

    expect(results, <bool>[true, true]);
    expect((await LibraryStore.load()).map((e) => e.key).toSet(), <String>{
      album.key,
      artist.key,
    });
  });

  test('迁移后删除收藏不会在旧键残留中复活', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'album.favorites.v1': <String>['wy:1901'],
    });

    expect((await LibraryStore.load()).single.key, album.key);
    await LibraryStore.remove(album.key);

    final prefs = await SharedPreferences.getInstance();
    expect(await LibraryStore.load(), isEmpty);
    expect(prefs.get('album.favorites.v1'), isNull);
  });

  test('library.v1 坏行读取时保留原始列表且禁止覆盖', () async {
    const raw = 'not-json';
    SharedPreferences.setMockInitialValues(<String, Object>{
      LibraryStore.prefsKey: <String>[raw],
    });

    expect(await LibraryStore.load(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(LibraryStore.prefsKey), <String>[raw]);
    await expectLater(
      LibraryStore.toggle(album),
      throwsA(isA<FormatException>()),
    );
    expect(prefs.getStringList(LibraryStore.prefsKey), <String>[raw]);
  });

  test('写入返回 false 后队列仍可继续完成下一次写入', () async {
    SharedPreferencesStorePlatform.instance = _FailFirstLibraryWriteStore(
      <String, Object>{},
    );
    SharedPreferences.resetStatic();

    await expectLater(LibraryStore.toggle(album), throwsA(isA<StateError>()));
    expect(await LibraryStore.toggle(album), isTrue);
    expect((await LibraryStore.load()).single.key, album.key);
  });
}
