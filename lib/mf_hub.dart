import 'dart:async';
import 'dart:collection';

import 'mf_isolate.dart';
import 'mf_plugin.dart';
import 'mf_sandbox.dart';
import 'models.dart';
import 'remote_catalog.dart';
import 'source.dart';

const String kMfRidPrefix = 'mf:';
const String kMfSpecId = 'mf.plugin';

const int kMfDefaultMaxSandboxes = 4;
const int kMfDefaultMaxSearchConcurrency = 3;
const Duration kMfDefaultIdleTtl = Duration(minutes: 5);
const Duration kMfSearchCooldown = Duration(seconds: 60);
const Duration kMfDefaultSearchTotalBudget = Duration(milliseconds: 4000);

typedef MfCodeLoader = Future<String?> Function(MfPluginEntry entry);

/// Record returned by [MfHub.parseBookId].
({String pluginId, String kind, String rawId})? parseBookId(String id) {
  final first = id.indexOf(':');
  if (first <= 0) return null;
  final second = id.indexOf(':', first + 1);
  if (second <= first + 1) return null;
  return (
    pluginId: id.substring(0, first),
    kind: id.substring(first + 1, second),
    rawId: id.substring(second + 1),
  );
}

({String pluginId, String trackId})? parseRid(String rid) {
  if (!rid.startsWith(kMfRidPrefix)) return null;
  final rest = rid.substring(kMfRidPrefix.length);
  final colon = rest.indexOf(':');
  if (colon <= 0) return null;
  return (pluginId: rest.substring(0, colon), trackId: rest.substring(colon + 1));
}

/// Hub that fans out search / catalog / link resolution across MF plugins.
final class MfHub {
  MfHub({
    List<MfPluginEntry> plugins = const [],
    MfCodeLoader? loadCode,
    MfPluginStore? store,
    this._fetch,
    this._engineFactory,
    this._preload,
    this.defaultTimeout = const Duration(seconds: 12),
    int maxActiveSandboxes = kMfDefaultMaxSandboxes,
    int maxSearchConcurrency = kMfDefaultMaxSearchConcurrency,
    Duration? sandboxIdleTtl = kMfDefaultIdleTtl,
    this.searchCooldown = kMfSearchCooldown,
    bool? useIsolateWorker,
  })  : _plugins = List<MfPluginEntry>.from(plugins),
        _maxActiveSandboxes = maxActiveSandboxes < 1 ? 1 : maxActiveSandboxes,
        _maxSearchConcurrency = maxSearchConcurrency < 1 ? 1 : maxSearchConcurrency,
        // ignore: prefer_initializing_formals
        _sandboxIdleTtl = sandboxIdleTtl,
        _useIsolateWorker =
            useIsolateWorker ?? (_engineFactory == null && _fetch == null),
        _loadCode = loadCode ??
            ((entry) async =>
                await (store ?? MfPluginStore()).readCode(entry));

  final MfCodeLoader _loadCode;
  final MfFetcher? _fetch;
  final MfEngineFactory? _engineFactory;
  final String? _preload;
  final Duration defaultTimeout;
  final int _maxActiveSandboxes;
  final int _maxSearchConcurrency;
  final Duration? _sandboxIdleTtl;
  final Duration searchCooldown;
  final bool _useIsolateWorker;
  MfIsolateWorker? _worker;
  final LinkedHashMap<String, Future<MfSandbox>> _sandboxes =
      LinkedHashMap<String, Future<MfSandbox>>();
  final Map<String, int> _inFlightSandboxes = <String, int>{};
  final Map<String, Timer> _sandboxIdleTimers = <String, Timer>{};
  Future<void> _initGate = Future<void>.value();
  final Map<String, DateTime> _searchCooldownUntil = <String, DateTime>{};

  MfIsolateWorker _ensureWorker() => _worker ??= MfIsolateWorker(
        maxActiveSandboxes: _maxActiveSandboxes,
        sandboxIdleTtl: _sandboxIdleTtl,
        preload: _preload,
      );

  List<MfPluginEntry> _plugins;
  List<MfPluginEntry> get plugins => List<MfPluginEntry>.unmodifiable(_plugins);
  List<MfPluginEntry> get enabledPlugins => List<MfPluginEntry>.unmodifiable(
        _plugins.where((entry) => entry.enabled),
      );

  final LinkedHashMap<String, Map<String, Object?>> _bookPayloads =
      LinkedHashMap<String, Map<String, Object?>>();
  final LinkedHashMap<String, Map<String, Object?>> _trackPayloads =
      LinkedHashMap<String, Map<String, Object?>>();

  static bool acceptsRid(String rid) => rid.startsWith(kMfRidPrefix);

  void setPlugins(List<MfPluginEntry> next) {
    final nextById = <String, MfPluginEntry>{
      for (final entry in next) entry.id: entry,
    };
    final oldById = <String, MfPluginEntry>{
      for (final entry in _plugins) entry.id: entry,
    };
    for (final id in <String>{..._sandboxes.keys, ...oldById.keys}) {
      final old = oldById[id];
      final now = nextById[id];
      if (old == null ||
          now == null ||
          !now.enabled ||
          old.version != now.version ||
          old.updatedAt != now.updatedAt ||
          !_sameVariables(old.userVariableValues, now.userVariableValues)) {
        _disposeSandbox(id);
        _worker?.evict(id);
        _searchCooldownUntil.remove(id);
      }
    }
    _plugins = List<MfPluginEntry>.from(next);
  }

  /// 清除全部搜索冷却（手动干预用）。
  void resetCooldowns() => _searchCooldownUntil.clear();

  static bool _sameVariables(
    Map<String, String> a,
    Map<String, String> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _disposeSandbox(String id) {
    _sandboxIdleTimers.remove(id)?.cancel();
    final future = _sandboxes.remove(id);
    if (future == null) return;
    future.then(
      (box) => box.dispose(),
      onError: (Object _) {},
    );
  }

  void _evictIdleOverflow() {
    while (_sandboxes.length > _maxActiveSandboxes) {
      String? victim;
      for (final id in _sandboxes.keys) {
        if ((_inFlightSandboxes[id] ?? 0) <= 0) {
          victim = id;
          break;
        }
      }
      if (victim == null) break;
      _disposeSandbox(victim);
    }
  }

  void _touchSandbox(String id) {
    final future = _sandboxes.remove(id);
    if (future == null) return;
    _sandboxes[id] = future;
    final ttl = _sandboxIdleTtl;
    if (ttl == null) return;
    _sandboxIdleTimers.remove(id)?.cancel();
    _sandboxIdleTimers[id] = Timer(ttl, () {
      if ((_inFlightSandboxes[id] ?? 0) <= 0) {
        _disposeSandbox(id);
      }
    });
  }

  Future<MfSandbox> _sandboxFor(MfPluginEntry entry) {
    final existing = _sandboxes[entry.id];
    if (existing != null) {
      _touchSandbox(entry.id);
      return existing;
    }
    _evictIdleOverflow();
    final future = _buildSandbox(entry);
    _sandboxes[entry.id] = future;
    future.then(
      (_) {},
      onError: (Object _) {
        _sandboxIdleTimers.remove(entry.id)?.cancel();
        if (identical(_sandboxes[entry.id], future)) {
          _sandboxes.remove(entry.id);
        }
      },
    );
    _touchSandbox(entry.id);
    return future;
  }

  Future<T> _withLocalSandbox<T>(
    MfPluginEntry entry,
    Future<T> Function(MfSandbox sandbox) action,
  ) async {
    _inFlightSandboxes[entry.id] = (_inFlightSandboxes[entry.id] ?? 0) + 1;
    try {
      final sandbox = await _sandboxFor(entry);
      return await action(sandbox);
    } finally {
      final left = (_inFlightSandboxes[entry.id] ?? 1) - 1;
      if (left <= 0) {
        _inFlightSandboxes.remove(entry.id);
      } else {
        _inFlightSandboxes[entry.id] = left;
      }
      _touchSandbox(entry.id);
      _evictIdleOverflow();
    }
  }

  Future<String> _requireCode(MfPluginEntry entry) async {
    final code = await _loadCode(entry);
    if (code == null || code.isEmpty) {
      throw MfSandboxError('插件代码为空：${entry.name}', kind: MfErrorKind.load);
    }
    return code;
  }

  Future<MfSandbox> _buildSandbox(MfPluginEntry entry) async {
    // 磁盘读取放在串行门之外，并发读盘不阻塞 UI。
    final code = await _loadCode(entry);
    if (code == null || code.isEmpty) {
      throw MfSandboxError('插件代码为空：${entry.name}', kind: MfErrorKind.load);
    }
    // 串行化 QuickJS 创建，每次之间让出一帧，避免一帧内多次同步求值卡 UI。
    final previous = _initGate;
    final completer = Completer<void>();
    _initGate = completer.future;
    await previous;
    try {
      return await MfSandbox.create(
        code: code,
        userVariables: entry.userVariableValues,
        fetch: _fetch,
        engineFactory: _engineFactory,
        preload: _preload,
      );
    } finally {
      await Future<void>.delayed(Duration.zero);
      completer.complete();
    }
  }

  MfPluginEntry? _enabledPlugin(String id) {
    for (final entry in _plugins) {
      if (entry.id == id && entry.enabled) return entry;
    }
    return null;
  }

  void _rememberBook(String bookId, Map<String, Object?> raw) {
    _bookPayloads[bookId] = raw;
    if (_bookPayloads.length > 500) {
      _bookPayloads.remove(_bookPayloads.keys.first);
    }
  }

  void _rememberTrack(String rid, Map<String, Object?> raw) {
    _trackPayloads[rid] = raw;
    if (_trackPayloads.length > 4000) {
      _trackPayloads.remove(_trackPayloads.keys.first);
    }
  }

  Future<List<RemoteBook>> searchBooks(
    String keyword, {
    int limitPerPlugin = 12,
    Duration perPluginTimeout = const Duration(seconds: 6),
    Duration? totalBudget = kMfDefaultSearchTotalBudget,
  }) async {
    if (keyword.isEmpty) return const <RemoteBook>[];
    final active = enabledPlugins;
    if (active.isEmpty) return const <RemoteBook>[];
    final now = DateTime.now();
    final eligible = active.where((entry) {
      final until = _searchCooldownUntil[entry.id];
      return until == null || !until.isAfter(now);
    }).toList(growable: false);
    if (eligible.isEmpty) return const <RemoteBook>[];

    // 限流并发（默认同时最多 3 个插件）+ 整次搜索总预算，避免多插件同时启动
    // 争抢资源或被单个慢插件把结果列表拖死。
    final sw = Stopwatch()..start();
    final out = <RemoteBook>[];
    var cursor = 0;

    Future<void> workerLoop() async {
      while (true) {
        if (totalBudget != null && sw.elapsed >= totalBudget) return;
        final idx = cursor++;
        if (idx >= eligible.length) return;
        final entry = eligible[idx];
        var budgetLeft = perPluginTimeout;
        if (totalBudget != null) {
          final rem = totalBudget - sw.elapsed;
          if (rem <= Duration.zero) return;
          if (rem < budgetLeft) budgetLeft = rem;
        }
        final group = await _searchOne(entry, keyword, limitPerPlugin, budgetLeft);
        out.addAll(group);
      }
    }

    final workerCount = eligible.length < _maxSearchConcurrency
        ? eligible.length
        : _maxSearchConcurrency;
    final allDone = Future.wait<void>(
      List<Future<void>>.generate(workerCount, (_) => workerLoop()),
    );
    if (totalBudget == null) {
      await allDone;
    } else {
      await allDone.timeout(totalBudget, onTimeout: () => const <void>[]);
    }
    return out;
  }

  /// Search a single plugin regardless of its [MfPluginEntry.enabled] flag,
  /// reusing this hub's code loader, fetcher, engine factory and preload.
  /// Unlike [searchBooks], errors are rethrown so callers can diagnose the plugin.
  Future<List<RemoteBook>> searchSinglePlugin(
    MfPluginEntry entry,
    String keyword, {
    int limit = 5,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (keyword.isEmpty) return const <RemoteBook>[];
    late final String searchType;
    late final MfSearchPage page;
    if (_useIsolateWorker) {
      final code = await _requireCode(entry).timeout(
        timeout,
        onTimeout: () => throw MfSandboxError(
          '读取插件代码超时（${timeout.inMilliseconds}ms）',
          kind: MfErrorKind.timeout,
        ),
      );
      final res = await _ensureWorker().search(
        pluginId: entry.id,
        code: code,
        userVariables: entry.userVariableValues,
        keyword: keyword,
        page: 1,
        timeout: timeout,
      );
      searchType = res.searchType;
      page = res.page;
    } else {
      final res = await _withLocalSandbox(entry, (sandbox) async {
        final st = sandbox.meta.preferredBookSearchType;
        final p = await sandbox.search(
          keyword,
          page: 1,
          type: st,
          timeout: timeout,
        );
        return (searchType: st, page: p);
      }).timeout(
        timeout,
        onTimeout: () => throw MfSandboxError(
          '插件搜索超时（${timeout.inMilliseconds}ms）',
          kind: MfErrorKind.timeout,
        ),
      );
      searchType = res.searchType;
      page = res.page;
    }
    final books = <RemoteBook>[];
    for (final item in page.data.take(limit)) {
      final book = _bookFromItem(entry, item, searchType: searchType);
      if (book != null) books.add(book);
    }
    // 手动测试成功即解除冷却。
    _searchCooldownUntil.remove(entry.id);
    return books;
  }

  Future<List<RemoteBook>> _searchOne(
    MfPluginEntry entry,
    String keyword,
    int limitPerPlugin,
    Duration perPluginTimeout,
  ) async {
    try {
      return await searchSinglePlugin(
        entry,
        keyword,
        limit: limitPerPlugin,
        timeout: perPluginTimeout,
      );
    } on Object {
      _searchCooldownUntil[entry.id] =
          DateTime.now().add(searchCooldown);
      return const <RemoteBook>[];
    }
  }

  RemoteBook? _bookFromItem(
    MfPluginEntry entry,
    Map<String, Object?> item, {
    String? searchType,
  }) {
    final rawId = _firstString(item, const <String>['id', 'albumId', 'bookId', 'musicId']);
    if (rawId.isEmpty) return null;
    final explicitKind = _firstString(item, const <String>['kind', 'type']);
    String kind;
    if (explicitKind == 'album' || explicitKind == 'a') {
      kind = 'a';
    } else if (explicitKind == 'sheet' ||
        explicitKind == 'playlist' ||
        explicitKind == 's') {
      kind = 's';
    } else if (explicitKind == 'music' ||
        explicitKind == 'song' ||
        explicitKind == 'm') {
      kind = 'm';
    } else if (searchType == 'sheet' || searchType == 'playlist') {
      kind = 's';
    } else if (searchType == 'music' || searchType == 'song') {
      kind = 'm';
    } else if (searchType == 'album') {
      kind = 'a';
    } else {
      final hasMusic = item.containsKey('musicList') ||
          item.containsKey('songList') ||
          item.containsKey('url') ||
          item.containsKey('src');
      kind = hasMusic && item['worksNum'] == null && item['count'] == null
          ? 'm'
          : 'a';
    }
    final bookId = '${entry.id}:$kind:$rawId';
    _rememberBook(bookId, item);
    if (kind == 'm') {
      final rid = '$kMfRidPrefix${entry.id}:$rawId';
      _rememberTrack(rid, item);
    }
    final artistParts = <String>[
      entry.name,
      if (entry.author.isNotEmpty) entry.author,
    ];
    return RemoteBook(
      id: bookId,
      title: _firstString(item, const <String>['title', 'name', 'album', 'songName']),
      artist: artistParts.join(' · '),
      author: _firstString(item, const <String>['author', 'artist', 'singer']),
      cover: _firstString(item, const <String>['artwork', 'coverImg', 'cover', 'pic']),
      desc: _firstString(item, const <String>['description', 'intro', 'desc']),
      categoryId: '',
      sourceId: RemoteBook.mf,
      episodeCount: (item['worksNum'] as num?)?.toInt() ??
          (item['count'] as num?)?.toInt() ??
          (kind == 'm' ? 1 : 0),
      trackSeconds: (item['duration'] as num?)?.toInt() ?? 0,
      rid: kind == 'm' ? '$kMfRidPrefix${entry.id}:$rawId' : '',
    );
  }

  static String _firstString(Map<String, Object?> item, List<String> keys) {
    for (final key in keys) {
      final value = item[key];
      if (value != null && value.toString().isNotEmpty) return value.toString();
    }
    return '';
  }

  Future<BookAudio> loadBook(
    RemoteBook book, {
    int maxPages = 15,
    Duration pageTimeout = const Duration(seconds: 12),
    Duration totalBudget = const Duration(milliseconds: 3500),
  }) async {
    final parsed = parseBookId(book.id);
    if (parsed == null) {
      throw const RemoteCatalogException('无效的 MF 书籍 id');
    }
    final entry = _enabledPlugin(parsed.pluginId);
    if (entry == null) {
      throw RemoteCatalogException('插件 ${parsed.pluginId} 不存在或已禁用');
    }
    final kind = parsed.kind;
    final rawId = parsed.rawId;
    final rid = '$kMfRidPrefix${entry.id}:$rawId';
    if (kind == 'm') {
      return BookAudio.fromJson(book.localId, <String, dynamic>{
        'title': book.title,
        'artist': book.artist,
        'cover': book.cover,
        'total': 1,
        'episodes': <Map<String, dynamic>>[
          <String, dynamic>{
            'index': 1,
            'rid': rid,
            'name': book.title,
            'duration': book.trackSeconds,
          },
        ],
      });
    }
    if (kind != 'a' && kind != 's') {
      throw RemoteCatalogException('未知的 MF 书籍类型：$kind');
    }
    final bookId = book.id;
    final item = _bookPayloads[bookId] ??= <String, Object?>{
      'id': rawId,
      'title': book.title,
      'platform': entry.platform,
    };
    final episodes = <Map<String, dynamic>>[];
    final seen = <String>{};
    final sw = Stopwatch()..start();

    Future<void> collectPages(
      Future<MfAlbumResult> Function(int page, Duration callTimeout) fetchPage,
    ) async {
      for (var page = 1; page <= maxPages; page++) {
        Duration callTimeout = pageTimeout;
        if (page >= 2) {
          if (sw.elapsed >= totalBudget) break;
          final rem = totalBudget - sw.elapsed;
          if (rem < const Duration(milliseconds: 800)) {
            callTimeout = const Duration(milliseconds: 800);
          } else if (rem < pageTimeout) {
            callTimeout = rem;
          }
        }
        late final MfAlbumResult result;
        try {
          result = await fetchPage(page, callTimeout);
        } on Object {
          // 第 2 页起失败时保留已取到的回目，不让整本书失败。
          if (page >= 2 && episodes.isNotEmpty) break;
          rethrow;
        }
        for (final track in result.musicList) {
          final trackId = _firstString(track, const <String>['id', 'musicId', 'songId', 'rid']);
          if (trackId.isEmpty || !seen.add(trackId)) continue;
          final trackRid = '$kMfRidPrefix${entry.id}:$trackId';
          _rememberTrack(trackRid, track);
          episodes.add(<String, dynamic>{
            'index': episodes.length + 1,
            'rid': trackRid,
            'name': _firstString(track, const <String>['title', 'name', 'songName']),
            'duration': (track['duration'] as num?)?.toInt() ?? 0,
          });
        }
        if (result.isEnd || result.musicList.isEmpty) break;
      }
    }

    if (_useIsolateWorker) {
      final code = await _requireCode(entry);
      final worker = _ensureWorker();
      await collectPages(
        (page, callTimeout) => worker.loadCollection(
          pluginId: entry.id,
          code: code,
          userVariables: entry.userVariableValues,
          kind: kind,
          item: item,
          page: page,
          timeout: callTimeout,
        ),
      );
    } else {
      await _withLocalSandbox(entry, (sandbox) {
        return collectPages((page, callTimeout) {
          if (kind == 'a') {
            return sandbox.getAlbumInfo(item, page: page, timeout: callTimeout);
          }
          return sandbox.getMusicSheetInfo(item, page: page, timeout: callTimeout);
        });
      });
    }
    if (episodes.isEmpty) {
      throw const RemoteCatalogException('这本书在插件里没有可取的回目');
    }
    return BookAudio.fromJson(book.localId, <String, dynamic>{
      'title': book.title,
      'artist': book.artist,
      'cover': book.cover,
      'total': episodes.length,
      'episodes': episodes,
    });
  }

  Future<SourceLink> resolveLink(
    String rid, {
    Duration? timeout,
  }) async {
    final parsed = parseRid(rid);
    if (parsed == null) {
      throw const SourceException(
        'MF 音轨标识格式错误',
        kind: SourceErrorKind.parse,
      );
    }
    final entry = _enabledPlugin(parsed.pluginId);
    if (entry == null) {
      throw SourceException(
        '插件 ${parsed.pluginId} 不存在或已禁用',
        kind: SourceErrorKind.parse,
      );
    }
    final item = _trackPayloads[rid] ?? <String, Object?>{
      'id': parsed.trackId,
      'platform': entry.platform,
    };
    final callTimeout = timeout ?? defaultTimeout;
    late final MfMediaSource src;
    if (_useIsolateWorker) {
      final code = await _requireCode(entry);
      src = await _ensureWorker().getMediaSource(
        pluginId: entry.id,
        code: code,
        userVariables: entry.userVariableValues,
        item: item,
        timeout: callTimeout,
      );
    } else {
      src = await _withLocalSandbox(
        entry,
        (sandbox) => sandbox.getMediaSource(item, timeout: callTimeout),
      );
    }
    final url = src.url;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      throw SourceException(
        '插件返回的音频地址无效：$url',
        kind: SourceErrorKind.invalidUrl,
      );
    }
    return SourceLink(url, headers: src.effectiveHeaders);
  }

  SourceSpec get spec => SourceSpec(
        id: kMfSpecId,
        platform: '听书插件',
        name: 'MusicFree',
        desc: '社区听书插件',
        seed: 160,
        trustedMaster: true,
        accepts: acceptsRid,
        fetch: (rid) async => (await resolveLink(rid)).url,
        fetchLink: resolveLink,
        lifetime: const Duration(minutes: 15),
      );

  void dispose() {
    _worker?.dispose();
    _worker = null;
    for (final id in _sandboxes.keys.toList(growable: false)) {
      _disposeSandbox(id);
    }
    for (final timer in _sandboxIdleTimers.values) {
      timer.cancel();
    }
    _sandboxIdleTimers.clear();
    _inFlightSandboxes.clear();
    _searchCooldownUntil.clear();
    _bookPayloads.clear();
    _trackPayloads.clear();
  }
}
