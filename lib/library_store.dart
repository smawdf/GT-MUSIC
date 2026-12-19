import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

/// 收藏进「音乐库」的三类东西：专辑、艺术家与歌单。
enum LibraryKind { album, artist, playlist }

/// 一条收藏。
///
/// 名字/封面/日期都随条目一起落盘 —— 收藏页只读本地这一份，不再为了摆一行
/// 去问源站；点开才取详情（那时才需要 id）。
class LibraryEntry {
  const LibraryEntry({
    required this.kind,
    required this.sourceId,
    required this.id,
    required this.name,
    this.cover = '',
    this.artist = '',
    this.date = '',
    this.trackCount = 0,
    this.aliases = '',
    this.quality = '',
    this.creatorMid = '',
    this.playlistKind = '',
  });

  final LibraryKind kind;

  /// 与 MusicSearchSource.id 对齐（'wy' / 'qq' / 'kw' / 'kg' / 'mg'）。
  final String sourceId;

  /// 源站 id：网易云/酷狗是数字，QQ 专辑是 albumMid。
  final String id;
  final String name;
  final String cover;
  final String artist;
  final String date;
  final int trackCount;
  final String aliases;
  final String quality;
  final String creatorMid;
  final String playlistKind;

  String get key {
    // QQ、酷狗的榜单与普通歌单各有独立的编号空间。
    if (kind == LibraryKind.playlist && playlistKind == 'toplist' &&
        (sourceId == 'qq' || sourceId == 'kg')) {
      return 'playlist:$sourceId:toplist:$id';
    }
    return '${kind.name}:$sourceId:$id';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'source': sourceId,
    'id': id,
    'name': name,
    'cover': cover,
    'artist': artist,
    'date': date,
    'trackCount': trackCount,
    'aliases': aliases,
    'quality': quality,
    'creatorMid': creatorMid,
    'playlistKind': playlistKind,
  };

  static bool hasValidJsonShape(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => key is! String)) return false;
    final m = Map<String, Object?>.from(raw);
    final kind = m['kind'];
    if (kind is! String ||
        !LibraryKind.values.any((item) => item.name == kind)) {
      return false;
    }
    if (m['source'] is! String || (m['source'] as String).isEmpty) return false;
    if (m['id'] is! String || (m['id'] as String).isEmpty) return false;
    if (m['name'] is! String) return false;
    for (final key in <String>[
      'cover',
      'artist',
      'date',
      'aliases',
      'quality',
      'creatorMid',
      'playlistKind',
    ]) {
      if (m.containsKey(key) && m[key] is! String) return false;
    }
    final trackCount = m['trackCount'];
    if (m.containsKey('trackCount') && (trackCount is! int || trackCount < 0)) {
      return false;
    }
    return true;
  }

  static LibraryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, Object?>();
    LibraryKind? kind;
    for (final k in LibraryKind.values) {
      if (k.name == '${m['kind']}') kind = k;
    }
    if (kind == null) return null;
    final id = '${m['id'] ?? ''}';
    if (id.isEmpty) return null;
    return LibraryEntry(
      kind: kind,
      sourceId: '${m['source'] ?? ''}',
      id: id,
      name: '${m['name'] ?? ''}',
      cover: '${m['cover'] ?? ''}',
      artist: '${m['artist'] ?? ''}',
      date: '${m['date'] ?? ''}',
      trackCount: m['trackCount'] is num ? (m['trackCount'] as num).toInt() : 0,
      aliases: '${m['aliases'] ?? ''}',
      quality: '${m['quality'] ?? ''}',
      creatorMid: '${m['creatorMid'] ?? ''}',
      playlistKind: '${m['playlistKind'] ?? ''}',
    );
  }
}

/// 置顶项的种类：收藏夹里的三类（专辑 / 歌单 / 歌手）+ 音乐单曲。
///
/// 前三种与 [LibraryKind] 一一对应，[LibraryPin.ofEntry] 负责换算；单曲不是
/// 收藏夹里的东西（它来自收听历史 / App 内 ❤️），所以单独一档。
enum LibraryPinKind { album, playlist, artist, song }

/// 音乐库首页「已置顶」区的一格。
///
/// 一份条目自带画卡片需要的全部字段（名字 / 副标 / 封面），置顶区因此不需要
/// 为了摆一格去问源站 —— 与 [LibraryEntry] 同一个取舍。
class LibraryPin {
  const LibraryPin({
    required this.kind,
    required this.key,
    required this.title,
    this.subtitle = '',
    this.cover = '',
    this.bookId = '',
    this.sourceId = '',
    this.id = '',
    this.date = '',
    this.trackCount = 0,
    this.aliases = '',
    this.quality = '',
    this.creatorMid = '',
    this.playlistKind = '',
  });

  final LibraryPinKind kind;

  /// 唯一键：专辑/歌单/歌手沿用 [LibraryEntry.key]，单曲是 `song:<本地书 id>`。
  /// 「同一条内容只能置顶一次」靠它判。
  final String key;
  final String title;

  /// 卡片下面那一行小字：专辑/歌单报艺人，歌手报别名，单曲报歌手。
  final String subtitle;
  final String cover;

  /// 单曲的本地书 id（`w123` / `n456` …），点开时交给播放链路。
  final String bookId;

  /// 与 MusicSearchSource.id 对齐（'wy' / 'qq' / 'kw' / 'kg' / 'mg'）。
  final String sourceId;
  final String id;
  final String date;
  final int trackCount;
  final String aliases;
  final String quality;
  final String creatorMid;
  final String playlistKind;

  bool get isSong => kind == LibraryPinKind.song;

  /// 收藏夹里的一条 → 置顶项。key 沿用 [LibraryEntry.key]，于是「收藏」与
  /// 「置顶」说的是同一件东西，取消收藏也不会让置顶自己消失（两份数据分开存）。
  static LibraryPin ofEntry(LibraryEntry e) => LibraryPin(
    kind: switch (e.kind) {
      LibraryKind.album => LibraryPinKind.album,
      LibraryKind.playlist => LibraryPinKind.playlist,
      LibraryKind.artist => LibraryPinKind.artist,
    },
    key: e.key,
    title: switch (e.kind) {
      LibraryKind.album => e.name.isEmpty ? '未命名专辑' : e.name,
      LibraryKind.playlist => e.name.isEmpty ? '未命名歌单' : e.name,
      LibraryKind.artist => e.name.isEmpty ? '未命名艺术家' : e.name,
    },
    subtitle: e.artist.isNotEmpty ? e.artist : e.aliases,
    cover: e.cover,
    sourceId: e.sourceId,
    id: e.id,
    date: e.date,
    trackCount: e.trackCount,
    aliases: e.aliases,
    quality: e.quality,
    creatorMid: e.creatorMid,
    playlistKind: e.playlistKind,
  );

  /// 收听历史 / 收藏里的一首歌 → 置顶项。没有本地书 id 就没有可播的东西，
  /// 返回 null 让调用方跳过（宁可少一格，不要留一个点不动的卡片）。
  static LibraryPin? ofSong({
    required String bookId,
    required String title,
    String subtitle = '',
    String cover = '',
    String sourceId = '',
  }) {
    if (bookId.isEmpty) return null;
    return LibraryPin(
      kind: LibraryPinKind.song,
      key: 'song:$bookId',
      title: title.isEmpty ? '未命名' : title,
      subtitle: subtitle,
      cover: cover,
      bookId: bookId,
      sourceId: sourceId,
      id: bookId,
    );
  }

  /// 反向：专辑/歌单/歌手置顶项 → [LibraryEntry]（打开时与收藏页同一条路）。
  LibraryEntry? toEntry() {
    if (isSong) return null;
    return LibraryEntry(
      kind: switch (kind) {
        LibraryPinKind.album => LibraryKind.album,
        LibraryPinKind.playlist => LibraryKind.playlist,
        LibraryPinKind.artist => LibraryKind.artist,
        LibraryPinKind.song => LibraryKind.album,
      },
      sourceId: sourceId,
      id: id,
      name: title,
      cover: cover,
      artist: subtitle,
      date: date,
      trackCount: trackCount,
      aliases: aliases,
      quality: quality,
      creatorMid: creatorMid,
      playlistKind: playlistKind,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'key': key,
    'title': title,
    'subtitle': subtitle,
    'cover': cover,
    'bookId': bookId,
    'source': sourceId,
    'id': id,
    'date': date,
    'trackCount': trackCount,
    'aliases': aliases,
    'quality': quality,
    'creatorMid': creatorMid,
    'playlistKind': playlistKind,
  };

  /// 落盘一行能不能读成一条置顶。字段类型不对就整行拒收 —— 半条置顶画出来
  /// 只会是一张点不动的空卡。
  static bool hasValidJsonShape(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => key is! String)) return false;
    final m = Map<String, Object?>.from(raw);
    final kind = m['kind'];
    if (kind is! String || !LibraryPinKind.values.any((k) => k.name == kind)) {
      return false;
    }
    if (m['key'] is! String || (m['key'] as String).isEmpty) return false;
    if (m['title'] is! String) return false;
    for (final key in <String>[
      'subtitle',
      'cover',
      'bookId',
      'source',
      'id',
      'date',
      'aliases',
      'quality',
      'creatorMid',
      'playlistKind',
    ]) {
      if (m.containsKey(key) && m[key] is! String) return false;
    }
    final trackCount = m['trackCount'];
    if (m.containsKey('trackCount') && (trackCount is! int || trackCount < 0)) {
      return false;
    }
    return true;
  }

  static LibraryPin? fromJson(Object? raw) {
    if (!hasValidJsonShape(raw)) return null;
    final m = Map<String, Object?>.from(raw as Map);
    var kind = LibraryPinKind.album;
    for (final k in LibraryPinKind.values) {
      if (k.name == m['kind']) kind = k;
    }
    return LibraryPin(
      kind: kind,
      key: '${m['key']}',
      title: '${m['title'] ?? ''}',
      subtitle: '${m['subtitle'] ?? ''}',
      cover: '${m['cover'] ?? ''}',
      bookId: '${m['bookId'] ?? ''}',
      sourceId: '${m['source'] ?? ''}',
      id: '${m['id'] ?? ''}',
      date: '${m['date'] ?? ''}',
      trackCount: m['trackCount'] is num ? (m['trackCount'] as num).toInt() : 0,
      aliases: '${m['aliases'] ?? ''}',
      quality: '${m['quality'] ?? ''}',
      creatorMid: '${m['creatorMid'] ?? ''}',
      playlistKind: '${m['playlistKind'] ?? ''}',
    );
  }
}

/// 置顶写入的结果。上限与「本来就是它」都要说清，界面才好决定 toast 念哪一句。
enum PinToggle {
  /// 新钉上去了一条。
  pinned,

  /// 原来就钉着，这次拔掉了。
  unpinned,

  /// 已经有 [LibraryPinsStore.maxPins] 条，新的一条**没有**写进去。
  limitReached,

  /// 参数不成立（没有 key），什么都没做。
  invalid,
}

/// 音乐库首页「已置顶」的读写（本地 prefs，一条 JSON 一行）。
///
/// 与 [LibraryStore] 分成两个键（`library.pins.v1` / `library.v1`）：收藏是
/// 「我收下了」，置顶是「摆在首页最上面」，两件事的生命周期不一样 —— 取消收藏
/// 不该顺手把首页那格也拔掉。分成两个键也让 `library.v1` 的 JSON 保持 100%
/// 向后兼容（老版本读到多出来的键只会忽略）。
///
/// 写的串行化照抄 [LibraryStore]：一次失败不能让后面的读写一直等它。
class LibraryPinsStore {
  static const String prefsKey = 'library.pins.v1';

  /// 首页「已置顶」区最多摆这么多格：3 列 × 2 行，一屏放得下，
  /// 再多就把下面的「最近添加」挤出首屏。
  static const int maxPins = 6;

  /// 置顶列表的「版本号」：任何一次落盘成功都 +1。
  ///
  /// 置顶可以在歌手页 / 专辑页 / 二级页发生，而首页是长驻的一页 ——
  /// 没有这条通知，从歌手页置顶完切回首页，看到的还是置顶前那一屏。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void>? _pending;

  // isPinned / toggle / unpin 每次都把整个置顶表 jsonDecode 一遍，而置顶最多
  // 6 条、读取又很频繁。缓存解析结果；setMockInitialValues / resetStatic 会
  // 换掉 SharedPreferences 实例，identical 失败即自动失效。
  static SharedPreferences? _cachedPrefs;
  static List<LibraryPin>? _cachedPins;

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

  /// 读出全部置顶（最新置顶的在最后，界面按原序摆）。
  ///
  /// 永不抛：置顶只是首页的一块装饰，一份坏掉的 prefs 不该让整个库页打不开。
  static Future<List<LibraryPin>> load() async {
    final pending = _pending;
    if (pending != null) await pending;
    return _read();
  }

  static Future<List<LibraryPin>> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (identical(prefs, _cachedPrefs) && _cachedPins != null) {
        return _cachedPins!;
      }
      final stored = prefs.get(prefsKey);
      if (stored is! List) {
        _cachedPrefs = prefs;
        _cachedPins = <LibraryPin>[];
        return _cachedPins!;
      }
      final out = <LibraryPin>[];
      final seen = <String>{};
      for (final raw in stored) {
        if (raw is! String) continue;
        LibraryPin? pin;
        try {
          pin = LibraryPin.fromJson(jsonDecode(raw));
        } on FormatException {
          pin = null;
        }
        // 同一 key 只认第一条：手工改盘或旧版本写重了也不该出现两格一样的卡。
        if (pin == null || !seen.add(pin.key)) continue;
        out.add(pin);
        if (out.length >= maxPins) break;
      }
      _cachedPrefs = prefs;
      _cachedPins = out;
      return out;
    } catch (_) {
      // 读盘失败 / 数据类型不对：当作「还没置顶过」。
      // 必须给可增长的列表：调用方（toggle / unpin）就在这份结果上增删。
      // 不写缓存，下次仍会重新读盘。
      return <LibraryPin>[];
    }
  }

  static Future<bool> isPinned(String key) async {
    final list = await load();
    return list.any((p) => p.key == key);
  }

  /// 置顶 / 取消置顶。超过 [maxPins] 时返回 [PinToggle.limitReached]，
  /// **已有置顶一条都不动**。
  static Future<PinToggle> toggle(LibraryPin pin) => _serialized(() async {
    if (pin.key.isEmpty) return PinToggle.invalid;
    final list = await _read();
    final at = list.indexWhere((p) => p.key == pin.key);
    if (at >= 0) {
      list.removeAt(at);
      await _save(list);
      return PinToggle.unpinned;
    }
    if (list.length >= maxPins) return PinToggle.limitReached;
    list.add(pin);
    await _save(list);
    return PinToggle.pinned;
  });

  /// 按 [LibraryPin.key] 直接拔掉（首页长按「取消置顶」走这条）。
  static Future<void> unpin(String key) => _serialized(() async {
    final list = await _read();
    final before = list.length;
    list.removeWhere((p) => p.key == key);
    if (list.length == before) return;
    await _save(list);
  });

  static Future<void> clear() => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
    if (identical(prefs, _cachedPrefs)) {
      _cachedPins = <LibraryPin>[];
    } else {
      _cachedPrefs = null;
      _cachedPins = null;
    }
    revision.value++;
  });

  static Future<void> _save(List<LibraryPin> list) async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String>[for (final p in list) jsonEncode(p.toJson())];
    final saved = await prefs.setStringList(prefsKey, values);
    if (!saved) throw StateError('置顶保存失败');
    // _read 返回的是缓存列表本身，toggle/unpin 会在它上面原地增删；无论写
    // 成功与否都让下次读重新解析，避免外部改动过列表后留下脏缓存。
    _cachedPrefs = null;
    _cachedPins = null;
    revision.value++;
  }
}

/// 音乐库收藏的读写（本地 prefs，一条 JSON 一行）。
///
/// 之前专辑页/艺术家页各写一个 '[source]:[id]' 字符串、全库没有读取方 ——
/// 收藏了看不到。这一层把「写」和「读」收在同一处，库页从这里取列表。
class LibraryStore {
  static const String prefsKey = 'library.v1';
  static const String legacyAlbumKey = 'album.favorites.v1';
  static const String legacyArtistKey = 'artist.favorites.v1';

  /// 收藏夹的「版本号」：任何一次成功写入都 +1。
  ///
  /// 收藏可以在别处发生（专辑页、歌手页、音乐库的 ❤️），而列表页是长驻的
  /// IndexedStack 一页 —— 没有这条通知，从歌手页收藏完切回「我的收藏」，
  /// 看到的还是收藏前那张列表，只有杀掉重进才刷出来。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  // All migration and mutation work uses the same queue. A failed write must
  // not leave later reads or writes waiting on a failed predecessor.
  static Future<void>? _pending;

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

  static Future<List<LibraryEntry>> load() async {
    final pending = _pending;
    if (pending != null) await pending;
    final prefs = await SharedPreferences.getInstance();
    // Reads wait for writes but only migrations join the mutation queue.
    if (prefs.containsKey(legacyAlbumKey) ||
        prefs.containsKey(legacyArtistKey)) {
      return _serialized(_load);
    }
    return _load();
  }

  static Future<List<LibraryEntry>> _load({bool forMutation = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final out = <LibraryEntry>[];
    final stored = prefs.get(prefsKey);
    if (stored != null &&
        (stored is! List || stored.any((row) => row is! String))) {
      throw const FormatException('音乐库收藏数据类型不正确');
    }
    var hasInvalidRow = false;
    for (final raw in (stored as List?)?.cast<String>() ?? const <String>[]) {
      try {
        final decoded = jsonDecode(raw);
        if (!LibraryEntry.hasValidJsonShape(decoded)) {
          hasInvalidRow = true;
          continue;
        }
        out.add(LibraryEntry.fromJson(decoded)!);
      } on FormatException {
        hasInvalidRow = true;
      }
    }
    if (forMutation && hasInvalidRow) {
      throw const FormatException('音乐库收藏包含无效行，已保留原数据');
    }
    // 老版本只存了 id（没有名字与封面），迁移过来至少点得开。
    final legacyKeys = <String>[];
    for (final pair in <(LibraryKind, String)>[
      (LibraryKind.album, legacyAlbumKey),
      (LibraryKind.artist, legacyArtistKey),
    ]) {
      final values = prefs.get(pair.$2);
      if (values is! List || values.any((item) => item is! String)) continue;
      legacyKeys.add(pair.$2);
      for (final legacy in values.cast<String>()) {
        final parts = legacy.split(':');
        if (parts.length != 2 || parts.any((part) => part.isEmpty)) continue;
        final entry = LibraryEntry(
          kind: pair.$1,
          sourceId: parts[0],
          id: parts[1],
          name: '',
        );
        if (out.any((e) => e.key == entry.key)) continue;
        out.add(entry);
      }
    }
    if (legacyKeys.isNotEmpty && !hasInvalidRow) {
      await _save(out);
      for (final key in legacyKeys) {
        final legacy = prefs.get(key) as List<String>;
        if (await prefs.remove(key)) continue;
        await prefs.setStringList(key, legacy);
        throw StateError('音乐库旧收藏清理失败: $key');
      }
    }
    return out;
  }

  /// 按 [LibraryEntry.key] 直接删（库页行尾的删除按钮走这条）。
  static Future<void> remove(String key) => _serialized(() async {
    final list = await _load(forMutation: true);
    list.removeWhere((e) => e.key == key);
    await _save(list);
    revision.value++;
  });

  static Future<bool> contains(LibraryEntry entry) async {
    final list = await load();
    return list.any((e) => e.key == entry.key);
  }

  /// 歌手名的跨平台规范化：去首尾空白、压掉中间的连续空白、统一小写。
  ///
  /// 同一位歌手在不同平台/不同批次里带回来的名字并不一致（「周杰伦」/
  /// 「周杰伦 」/「Jay Chou」），收藏时又在「回忆页 / 专辑页 / 搜索结果」
  /// 三条路上各存一份 —— 不归一化，音乐库里就会出现好几张同一个人的卡。
  static String normalizeArtistName(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  /// 收藏里是否已经有这位歌手（跨平台按名字认，而不只是 [LibraryEntry.key]）。
  static Future<bool> containsArtist(LibraryEntry entry) async {
    final list = await load();
    if (list.any((e) => e.key == entry.key)) return true;
    if (entry.kind != LibraryKind.artist) return false;
    final name = normalizeArtistName(entry.name);
    if (name.isEmpty) return false;
    return list.any(
      (e) =>
          e.kind == LibraryKind.artist &&
          normalizeArtistName(e.name) == name,
    );
  }

  /// 歌手收藏 / 取消收藏，跨平台按「同一个人」算。
  ///
  /// 命中（精确 key 或同名歌手）就把他所有平台的记录一起删掉并返回 false；
  /// 没命中就把 [entry] 当成规范条目插到最前。删除走 key 集合而不是逐个
  /// remove-at：同名记录可能有好几条，逐个删会错过后面那些。
  static Future<bool> toggleArtist(LibraryEntry entry) => _serialized(() async {
    final list = await _load(forMutation: true);
    final hits = list.where((e) => _artistMatches(e, entry)).toList(
      growable: false,
    );
    if (hits.isNotEmpty) {
      final keys = <String>{for (final e in hits) e.key};
      list.removeWhere((e) => keys.contains(e.key));
      await _save(list);
      revision.value++;
      return false;
    }
    list.insert(0, entry);
    await _save(list);
    revision.value++;
    return true;
  });

  /// 把一条「合成 id / 旧平台」的歌手收藏就地升级成规范条目。
  ///
  /// 歌手页/回忆页有时只能先拿合成 id 收藏（`replay:<名字>`、`album:<id>`），
  /// 真实 id 要等源站回话。等真 id 到手，收藏里那条同名记录应当**原地**换掉，
  /// 而不是并存成两张卡：收藏时间/顺序、封面、别名都以旧记录为底，缺什么补什么。
  static Future<void> upgradeArtistEntry(LibraryEntry canonical) =>
      _serialized(() async {
        if (canonical.kind != LibraryKind.artist) return;
        if (canonical.id.isEmpty || isSyntheticArtistId(canonical.id)) return;
        final list = await _load(forMutation: true);
        final name = normalizeArtistName(canonical.name);
        final index = list.indexWhere(
          (e) => e.kind == LibraryKind.artist && _artistMatches(e, canonical),
        );
        if (index < 0) return;
        final old = list[index];
        // 已经是规范条目本身、元数据也不缺、且收藏里没有同名重复记录：
        // 什么都不用做（别白白多写一次盘）。以前这里只看 key，于是「老记录
        // 名字是空的」这种情况会被提前 return 掉，空名/无封面永远补不上。
        final needsBackfill =
            old.name.isEmpty ||
            (canonical.cover.isNotEmpty && old.cover.isEmpty) ||
            (canonical.artist.isNotEmpty && old.artist.isEmpty) ||
            (canonical.aliases.isNotEmpty && old.aliases.isEmpty) ||
            (canonical.quality.isNotEmpty && old.quality.isEmpty) ||
            (canonical.trackCount > 0 && old.trackCount <= 0);
        final hasDuplicateName =
            name.isNotEmpty &&
            list.any(
              (e) =>
                  e.key != old.key &&
                  e.kind == LibraryKind.artist &&
                  normalizeArtistName(e.name) == name,
            );
        if (old.key == canonical.key &&
            !isSyntheticArtistId(old.id) &&
            !needsBackfill &&
            !hasDuplicateName) {
          return;
        }
        list[index] = LibraryEntry(
          kind: LibraryKind.artist,
          sourceId: canonical.sourceId,
          id: canonical.id,
          name: canonical.name.isNotEmpty ? canonical.name : old.name,
          cover: canonical.cover.isNotEmpty ? canonical.cover : old.cover,
          artist: canonical.artist.isNotEmpty ? canonical.artist : old.artist,
          // 日期是「什么时候收的」：以旧记录为准，升级不该让它跳到今天。
          date: old.date.isNotEmpty ? old.date : canonical.date,
          trackCount: canonical.trackCount > 0
              ? canonical.trackCount
              : old.trackCount,
          aliases: canonical.aliases.isNotEmpty
              ? canonical.aliases
              : old.aliases,
          quality: canonical.quality.isNotEmpty
              ? canonical.quality
              : old.quality,
        );
        // 升级后同一个人只留一条：其余的合成/旧平台同名记录一起清掉。
        final keepKey = list[index].key;
        for (var i = list.length - 1; i >= 0; i--) {
          if (i == index) continue;
          final e = list[i];
          final sameName =
              e.kind == LibraryKind.artist &&
              name.isNotEmpty &&
              normalizeArtistName(e.name) == name;
          if (e.key != keepKey && !sameName) continue;
          list.removeAt(i);
        }
        await _save(list);
        revision.value++;
      });

  /// 合成歌手 id：`replay:<名字>` / `album:<id>` 这类「先占个位」的收藏，
  /// 不是源站真 id。升级用，也用于判断一条记录还需不需要换。
  static bool isSyntheticArtistId(String id) {
    final raw = id.trim();
    if (raw.isEmpty) return true;
    final lower = raw.toLowerCase();
    for (final prefix in const <String>[
      'replay:',
      'album:',
      'song:',
      'artist:',
    ]) {
      if (lower.startsWith(prefix)) return true;
    }
    return false;
  }

  /// 一条已存记录能不能算「同一位歌手」：精确 key，或同为歌手且同名。
  static bool _artistMatches(LibraryEntry stored, LibraryEntry wanted) {
    if (stored.key == wanted.key) return true;
    if (stored.kind != LibraryKind.artist || wanted.kind != LibraryKind.artist) {
      return false;
    }
    final name = normalizeArtistName(wanted.name);
    if (name.isEmpty) return false;
    return normalizeArtistName(stored.name) == name;
  }

  /// 收藏 / 取消收藏；返回操作后是否处于「已收藏」。
  static Future<bool> toggle(LibraryEntry entry) => _serialized(() async {
    final list = await _load(forMutation: true);
    final saved = !list.any((e) => e.key == entry.key);
    list.removeWhere((e) => e.key == entry.key);
    if (saved) list.insert(0, entry);
    await _save(list);
    revision.value++;
    return saved;
  });

  /// 清空收藏夹（「恢复默认」之类的一次性动作）。
  static Future<void> clear() => _serialized(() async {
    await _save(const <LibraryEntry>[]);
    revision.value++;
  });

  static Future<void> _save(List<LibraryEntry> list) async {
    final prefs = await SharedPreferences.getInstance();
    final hadValue = prefs.containsKey(prefsKey);
    final previous = prefs.get(prefsKey);
    final values = <String>[for (final e in list) jsonEncode(e.toJson())];
    bool saved;
    try {
      saved = await prefs.setStringList(prefsKey, values);
    } catch (_) {
      await _restoreLibraryCache(prefs, hadValue, previous);
      rethrow;
    }
    if (!saved) {
      await _restoreLibraryCache(prefs, hadValue, previous);
      throw StateError('音乐库收藏保存失败');
    }
  }

  static Future<void> _restoreLibraryCache(
    SharedPreferences prefs,
    bool hadValue,
    Object? previous,
  ) async {
    if (!hadValue) {
      await prefs.remove(prefsKey);
      return;
    }
    if (previous is List && previous.every((row) => row is String)) {
      await prefs.setStringList(prefsKey, previous.cast<String>());
    }
  }
}
