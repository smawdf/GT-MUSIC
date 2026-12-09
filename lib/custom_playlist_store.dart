/// 自建歌单的本地持久化。
///
/// 与 [LibraryStore] 同一套取舍：prefs 里每个歌单一行 JSON、读写走一条串行队列、
/// 坏行跳过而不是把整个库打不开。账号歌单在别处（account/my_music.dart），这里
/// 只管用户在本机亲手建出来的那几张 —— 没登录也能用。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_feed.dart';
import 'music_platform.dart';

/// 一张自建歌单。曲目直接存 [MusicSong] 快照：离线也能画出行，不必问源站。
class CustomPlaylist {
  const CustomPlaylist({
    required this.id,
    required this.name,
    required this.songs,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.description = '',
  });

  final String id;
  final String name;
  final String description;
  final List<MusicSong> songs;
  final int createdAtMs;
  final int updatedAtMs;

  /// 封面取第一首带封面的歌；一张空歌单没有封面，界面自己画占位。
  String get cover {
    for (final song in songs) {
      if (song.cover.isNotEmpty) return song.cover;
    }
    return '';
  }

  /// 最多取 4 张去重后的非空歌曲封面，用于 Apple Music 2×2 拼贴。
  List<String> get mosaicCovers {
    final seen = <String>{};
    final out = <String>[];
    for (final song in songs) {
      final cover = song.cover;
      if (cover.isEmpty || !seen.add(cover)) continue;
      out.add(cover);
      if (out.length == 4) break;
    }
    return List<String>.unmodifiable(out);
  }

  int get trackCount => songs.length;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'description': description,
    'songs': <Object?>[for (final song in songs) song.toJson()],
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  /// 一行落盘能不能读成一张歌单。id 是唯一硬条件，其余字段缺了补默认值。
  static bool hasValidJsonShape(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => key is! String)) return false;
    final m = Map<String, Object?>.from(raw);
    final id = m['id'];
    if (id is! String || id.isEmpty) return false;
    for (final key in <String>['name', 'description']) {
      if (m.containsKey(key) && m[key] is! String) return false;
    }
    for (final key in <String>['createdAtMs', 'updatedAtMs']) {
      if (m.containsKey(key) && m[key] is! num) return false;
    }
    final songs = m['songs'];
    if (songs != null && songs is! List) return false;
    return true;
  }

  static CustomPlaylist? fromJson(Object? raw) {
    if (!hasValidJsonShape(raw)) return null;
    final m = Map<String, Object?>.from(raw as Map);
    final songs = <MusicSong>[];
    final rawSongs = m['songs'];
    if (rawSongs is List) {
      for (final item in rawSongs) {
        final song = _songFromJson(item);
        if (song != null) songs.add(song);
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final created = m['createdAtMs'];
    final updated = m['updatedAtMs'];
    return CustomPlaylist(
      id: m['id']! as String,
      name: (m['name'] as String?) ?? '',
      description: (m['description'] as String?) ?? '',
      songs: songs,
      createdAtMs: created is num ? created.toInt() : now,
      updatedAtMs: updated is num ? updated.toInt() : now,
    );
  }

  static MusicSong? _songFromJson(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => key is! String)) return null;
    final m = Map<String, Object?>.from(raw);
    final id = m['id'];
    final name = m['name'];
    if (id is! num || name is! String || name.isEmpty) return null;
    final sourceId = m['source'];
    final platform = sourceId is String
        ? (MusicPlatform.tryOf(sourceId) ?? MusicPlatform.netease)
        : MusicPlatform.netease;
    final seconds = m['seconds'];
    final albumId = m['albumId'];
    return MusicSong(
      id: id.toInt(),
      name: name,
      artist: (m['artist'] as String?) ?? '',
      album: (m['album'] as String?) ?? '',
      cover: (m['cover'] as String?) ?? '',
      seconds: seconds is num ? seconds.toInt() : 0,
      source: platform,
      rid: (m['rid'] as String?) ?? '',
      albumId: albumId is num ? albumId.toInt() : 0,
      quality: (m['quality'] as String?) ?? '',
    );
  }
}

/// 给 [MusicSong] 补一套落盘用的 JSON（上游没有，不能改无关文件）。
extension _MusicSongJson on MusicSong {
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'artist': artist,
    'album': album,
    'cover': cover,
    'seconds': seconds,
    'source': source.id,
    'rid': rid,
    'albumId': albumId,
    'quality': quality,
  };
}

/// 自建歌单的读写（本地 prefs，一条 JSON 一行）。
///
/// [revision] 每次写盘成功自增：列表页订阅它就能在创建/重命名/删歌后自动刷新，
/// 不必把 store 实例当状态在页面间递来递去。
class CustomPlaylistStore {
  CustomPlaylistStore._();

  static const String prefsKey = 'custom.playlists.v1';

  /// 全 App 共用一份通知器；测试可以 [resetForTest] 清掉内存状态。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void>? _pending;
  static int _sequence = 0;

  /// 按 SharedPreferences 实例身份缓存解析结果。prefs 被替换（测试的 mock
  /// 重置）或任何写操作后自动失效；对外始终返回深拷贝，调用方改不动缓存。
  static SharedPreferences? _cachedPrefs;
  static List<CustomPlaylist>? _cached;

  static CustomPlaylist _copy(CustomPlaylist pl) => CustomPlaylist(
    id: pl.id,
    name: pl.name,
    description: pl.description,
    songs: List<MusicSong>.from(pl.songs),
    createdAtMs: pl.createdAtMs,
    updatedAtMs: pl.updatedAtMs,
  );

  static List<CustomPlaylist> _copyAll(List<CustomPlaylist> list) =>
      <CustomPlaylist>[for (final pl in list) _copy(pl)];

  static void _invalidateCache() {
    _cachedPrefs = null;
    _cached = null;
  }

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _pending;
    final result = previous == null
        ? Future<T>.sync(action)
        : previous.then((_) => action());
    late final Future<void> settled;
    void release() {
      if (identical(_pending, settled)) _pending = null;
    }

    settled = result.then<void>(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    _pending = settled;
    return result;
  }

  /// 只读测试用：清掉串行队列与序列号（prefs 由调用方自己 setMockInitialValues）。
  @visibleForTesting
  static void resetForTest() {
    _pending = null;
    _sequence = 0;
    _invalidateCache();
    revision.value = 0;
  }

  /// 读出全部歌单，按创建顺序摆。坏行直接跳过，永不让整页打不开。
  static Future<List<CustomPlaylist>> load() async {
    final pending = _pending;
    if (pending != null) await pending;
    return _read();
  }

  static Future<CustomPlaylist?> byId(String id) async {
    if (id.isEmpty) return null;
    final list = await load();
    for (final pl in list) {
      if (pl.id == id) return pl;
    }
    return null;
  }

  static Future<List<CustomPlaylist>> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (identical(prefs, _cachedPrefs) && _cached != null) {
        return _copyAll(_cached!);
      }
      final stored = prefs.get(prefsKey);
      if (stored is! List) return <CustomPlaylist>[];
      final out = <CustomPlaylist>[];
      final seen = <String>{};
      for (final raw in stored) {
        if (raw is! String) continue;
        CustomPlaylist? pl;
        try {
          pl = CustomPlaylist.fromJson(jsonDecode(raw));
        } on FormatException {
          pl = null;
        }
        if (pl == null || !seen.add(pl.id)) continue;
        out.add(pl);
      }
      _cachedPrefs = prefs;
      _cached = out;
      return _copyAll(out);
    } catch (_) {
      return <CustomPlaylist>[];
    }
  }

  static Future<void> _save(List<CustomPlaylist> list) async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String>[for (final pl in list) jsonEncode(pl.toJson())];
    final saved = await prefs.setStringList(prefsKey, values);
    if (!saved) throw StateError('自建歌单保存失败');
    _cachedPrefs = prefs;
    _cached = _copyAll(list);
    revision.value++;
  }

  static String _newId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return 'local_${now}_${++_sequence}';
  }

  static Future<CustomPlaylist> create(
    String name, {
    String description = '',
    List<MusicSong> initialSongs = const <MusicSong>[],
  }) =>
      _serialized(() async {
        final list = await _read();
        final now = DateTime.now().millisecondsSinceEpoch;
        final pl = CustomPlaylist(
          id: _newId(),
          name: name.trim().isEmpty ? '未命名歌单' : name.trim(),
          description: description,
          songs: List<MusicSong>.from(initialSongs),
          createdAtMs: now,
          updatedAtMs: now,
        );
        list.add(pl);
        await _save(list);
        return pl;
      });

  static Future<CustomPlaylist?> rename(
    String id,
    String name, {
    String? description,
  }) =>
      _serialized(() async {
        final list = await _read();
        final index = list.indexWhere((pl) => pl.id == id);
        if (index < 0) return null;
        final old = list[index];
        final next = CustomPlaylist(
          id: old.id,
          name: name.trim().isEmpty ? old.name : name.trim(),
          description: description ?? old.description,
          songs: old.songs,
          createdAtMs: old.createdAtMs,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        list[index] = next;
        await _save(list);
        return next;
      });

  static Future<bool> delete(String id) => _serialized(() async {
    final list = await _read();
    final before = list.length;
    list.removeWhere((pl) => pl.id == id);
    if (list.length == before) return false;
    await _save(list);
    return true;
  });

  /// 曲目身份：优先用播放链路认的 [MusicSong.playRid]（酷我裸 id 与 `kw:`
  /// 前缀在这里归一），rid 为空时退回源+id+名+歌手，免得一堆空 rid 的
  /// 不同歌互相当成同一首。
  static String _songKey(MusicSong s) =>
      s.playRid.isNotEmpty
          ? s.playRid
          : '${s.source.id}:${s.id}:${s.name}:${s.artist}';

  /// 加一首歌，按 [playRid] 去重。已经在里面时返回 false、一个字节都不写。
  static Future<bool> addSong(String id, MusicSong song) => _serialized(() async {
    final list = await _read();
    final index = list.indexWhere((pl) => pl.id == id);
    if (index < 0) return false;
    final old = list[index];
    if (old.songs.any((s) => _songKey(s) == _songKey(song))) return false;
    final next = CustomPlaylist(
      id: old.id,
      name: old.name,
      description: old.description,
      songs: <MusicSong>[...old.songs, song],
      createdAtMs: old.createdAtMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    list[index] = next;
    await _save(list);
    return true;
  });

  /// 按 rid / playRid 删歌；没找到就不写盘。
  ///
  /// 签名保持 `rid`：调用方传的是 UI 那一行的 rid。酷我可能传裸数字，曲子
  /// 本身存的是 `kw:<数字>`，两边都比对一遍；rid 为空时绝不批量删空 rid 的歌，
  /// 只认空串的精确匹配（其实是「只删 rid 为空」的那一条）。
  static Future<bool> removeSong(String id, String rid) => _serialized(() async {
    final list = await _read();
    final index = list.indexWhere((pl) => pl.id == id);
    if (index < 0) return false;
    final old = list[index];
    bool matches(MusicSong s) =>
        s.rid == rid || s.playRid == rid;
    if (!old.songs.any(matches)) return false;
    final next = CustomPlaylist(
      id: old.id,
      name: old.name,
      description: old.description,
      songs: <MusicSong>[
        for (final s in old.songs)
          if (!matches(s)) s,
      ],
      createdAtMs: old.createdAtMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    list[index] = next;
    await _save(list);
    return true;
  });

  /// 重排曲目。越界直接返回 false，不把列表改坏。
  static Future<bool> reorderSong(
    String id,
    int oldIndex,
    int newIndex,
  ) =>
      _serialized(() async {
        final list = await _read();
        final index = list.indexWhere((pl) => pl.id == id);
        if (index < 0) return false;
        final old = list[index];
        if (oldIndex < 0 ||
            oldIndex >= old.songs.length ||
            newIndex < 0 ||
            newIndex >= old.songs.length ||
            oldIndex == newIndex) {
          return false;
        }
        final songs = List<MusicSong>.from(old.songs);
        final moved = songs.removeAt(oldIndex);
        songs.insert(newIndex, moved);
        final next = CustomPlaylist(
          id: old.id,
          name: old.name,
          description: old.description,
          songs: songs,
          createdAtMs: old.createdAtMs,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        list[index] = next;
        await _save(list);
        return true;
      });

  static Future<void> clear() => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
    _invalidateCache();
    revision.value++;
  });
}
