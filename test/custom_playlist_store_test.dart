import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/custom_playlist_store.dart';
import 'package:gt_listen/music_feed.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 自建歌单存储的契约：CRUD 持久化、按 rid 去重、坏 JSON 容错、revision 通知。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const song1 = MusicSong(
    id: 1,
    name: '晴天',
    artist: '周杰伦',
    cover: 'https://example.com/cover.jpg',
    seconds: 269,
    rid: 'wy:1',
  );
  const song2 = MusicSong(
    id: 2,
    name: '稻香',
    artist: '周杰伦',
    seconds: 223,
    rid: 'wy:2',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomPlaylistStore.resetForTest();
  });

  test('create + load：新建歌单后能读回，字段完整', () async {
    final pl = await CustomPlaylistStore.create(
      '深夜书房',
      description: '睡前听听',
      initialSongs: const <MusicSong>[song1],
    );
    expect(pl.id, startsWith('local_'));
    expect(pl.name, '深夜书房');
    expect(pl.description, '睡前听听');
    expect(pl.trackCount, 1);
    expect(pl.cover, song1.cover);

    final list = await CustomPlaylistStore.load();
    expect(list, hasLength(1));
    expect(list.first.id, pl.id);
    expect(list.first.songs.first.name, '晴天');
    expect(list.first.songs.first.rid, 'wy:1');
    expect(list.first.createdAtMs, greaterThan(0));
  });

  test('byId：按 id 取单张，找不到返回 null', () async {
    final pl = await CustomPlaylistStore.create('A');
    expect((await CustomPlaylistStore.byId(pl.id))?.name, 'A');
    expect(await CustomPlaylistStore.byId('ghost'), isNull);
  });

  test('addSong 按 rid 去重：同曲再加返回 false，不写盘', () async {
    final pl = await CustomPlaylistStore.create('去重复');
    expect(await CustomPlaylistStore.addSong(pl.id, song1), isTrue);
    final before = await CustomPlaylistStore.load();
    final revisionBefore = CustomPlaylistStore.revision.value;

    expect(await CustomPlaylistStore.addSong(pl.id, song1), isFalse);
    expect(CustomPlaylistStore.revision.value, revisionBefore);
    final after = await CustomPlaylistStore.load();
    expect(after.first.trackCount, before.first.trackCount);
    expect(after.first.trackCount, 1);
  });

  test('rename / removeSong / reorderSong / delete：完整 CRUD', () async {
    final pl = await CustomPlaylistStore.create(
      '原',
      initialSongs: const <MusicSong>[song1, song2],
    );

    final renamed = await CustomPlaylistStore.rename(pl.id, '新名字');
    expect(renamed?.name, '新名字');
    expect((await CustomPlaylistStore.byId(pl.id))?.name, '新名字');

    expect(await CustomPlaylistStore.removeSong(pl.id, song1.rid), isTrue);
    expect(await CustomPlaylistStore.removeSong(pl.id, song1.rid), isFalse);
    expect((await CustomPlaylistStore.byId(pl.id))?.trackCount, 1);

    // 再加两首来测重排
    final song3 = MusicSong(id: 3, name: 'C', artist: '', rid: 'wy:3');
    final song4 = MusicSong(id: 4, name: 'D', artist: '', rid: 'wy:4');
    await CustomPlaylistStore.addSong(pl.id, song3);
    await CustomPlaylistStore.addSong(pl.id, song4);
    var current = await CustomPlaylistStore.byId(pl.id);
    expect(current!.songs.map((s) => s.name), <String>['稻香', 'C', 'D']);

    expect(await CustomPlaylistStore.reorderSong(pl.id, 0, 2), isTrue);
    current = await CustomPlaylistStore.byId(pl.id);
    expect(current?.songs.map((s) => s.name), <String>['C', 'D', '稻香']);

    // 越界不写盘
    expect(await CustomPlaylistStore.reorderSong(pl.id, 0, 99), isFalse);

    expect(await CustomPlaylistStore.delete(pl.id), isTrue);
    expect(await CustomPlaylistStore.byId(pl.id), isNull);
    expect(await CustomPlaylistStore.delete(pl.id), isFalse);
  });

  test('坏 JSON / 空值 / 字段缺失：全部容错，不抛异常', () async {
    final badJson = jsonEncode(<String, Object?>{
      'id': 'bad',
      'name': 123, // 类型错误
    });
    final missingFields = jsonEncode(<String, Object?>{'id': 'minimal'});
    final notJson = 'not a json';

    SharedPreferences.setMockInitialValues(<String, Object>{
      CustomPlaylistStore.prefsKey: <String>[
        badJson,
        missingFields,
        notJson,
        jsonEncode(<String, Object?>{
          'id': 'good',
          'name': '好的',
        }),
      ],
    });

    final list = await CustomPlaylistStore.load();
    expect(list, hasLength(2)); // minimal + good
    expect(list.map((pl) => pl.id), contains('minimal'));
    expect(list.map((pl) => pl.id), contains('good'));
  });

  test('revision：每次写盘成功自增，重复写不增加', () async {
    final initial = CustomPlaylistStore.revision.value;
    final pl = await CustomPlaylistStore.create('R1');
    expect(CustomPlaylistStore.revision.value, initial + 1);

    await CustomPlaylistStore.addSong(pl.id, song1);
    expect(CustomPlaylistStore.revision.value, initial + 2);

    await CustomPlaylistStore.addSong(pl.id, song1); // 去重，不写盘
    expect(CustomPlaylistStore.revision.value, initial + 2);

    await CustomPlaylistStore.rename(pl.id, 'R2');
    expect(CustomPlaylistStore.revision.value, initial + 3);

    await CustomPlaylistStore.delete(pl.id);
    expect(CustomPlaylistStore.revision.value, initial + 4);

    await CustomPlaylistStore.clear();
    expect(CustomPlaylistStore.revision.value, initial + 5);
    expect(await CustomPlaylistStore.load(), isEmpty);
  });

  test('cover：优先取第一首非空封面', () async {
    final noCover = MusicSong(id: 10, name: 'A', artist: '', rid: 'wy:10');
    final withCover = MusicSong(
      id: 11,
      name: 'B',
      artist: '',
      cover: 'https://example.com/b.jpg',
      rid: 'wy:11',
    );
    final pl = await CustomPlaylistStore.create(
      '封面',
      initialSongs: <MusicSong>[noCover, withCover],
    );
    expect(pl.cover, withCover.cover);
  });
}
