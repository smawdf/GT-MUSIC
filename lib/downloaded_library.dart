import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_cache.dart';
import 'local_music.dart';
import 'models.dart';
import 'music_platform.dart';
import 'remote_catalog.dart';
import 'state.dart';

/// 已下载音频的一条索引。只记元数据，真正的文件永远在 AudioCache 里；
/// 索引坏掉可以重建，缓存文件丢了索引也能核对掉。
class DownloadedEntry {
  const DownloadedEntry({
    required this.bookId,
    required this.rid,
    this.epIndex = 1,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.cover = '',
    this.durationSec = 0,
    this.sizeBytes = 0,
    required this.downloadedAtMs,
    this.isMusic = false,
  });

  final String bookId;
  final String rid;
  final int epIndex;
  final String title;
  final String artist;
  final String album;
  final String cover;
  final int durationSec;
  final int sizeBytes;
  final int downloadedAtMs;
  final bool isMusic;

  /// 索引里的身份键：bookId + rid 才唯一（不同书的 rid 可能同名）。
  String get key => '$bookId|$rid';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'bookId': bookId,
    'rid': rid,
    'epIndex': epIndex,
    'title': title,
    'artist': artist,
    'album': album,
    'cover': cover,
    'durationSec': durationSec,
    'sizeBytes': sizeBytes,
    'downloadedAtMs': downloadedAtMs,
    'isMusic': isMusic,
  };

  factory DownloadedEntry.fromJson(Map<String, dynamic> j) => DownloadedEntry(
    bookId: '${j['bookId'] ?? ''}',
    rid: '${j['rid'] ?? ''}',
    epIndex: (j['epIndex'] as num?)?.toInt() ?? 1,
    title: '${j['title'] ?? ''}',
    artist: '${j['artist'] ?? ''}',
    album: '${j['album'] ?? ''}',
    cover: '${j['cover'] ?? ''}',
    durationSec: (j['durationSec'] as num?)?.toInt() ?? 0,
    sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
    downloadedAtMs: (j['downloadedAtMs'] as num?)?.toInt() ?? 0,
    isMusic: j['isMusic'] == true,
  );

  DownloadedEntry copyWithSize(int size) => DownloadedEntry(
    bookId: bookId,
    rid: rid,
    epIndex: epIndex,
    title: title,
    artist: artist,
    album: album,
    cover: cover,
    durationSec: durationSec,
    sizeBytes: size,
    downloadedAtMs: downloadedAtMs,
    isMusic: isMusic,
  );
}

/// 一次核对后的结果：当前真的能离线播的条目 + 总字节数。
class VerifiedDownloads {
  const VerifiedDownloads(this.entries, this.totalBytes);

  final List<DownloadedEntry> entries;
  final int totalBytes;
}

/// 已下载曲库索引的持久化与核验。
class DownloadedLibraryStore extends ChangeNotifier {
  DownloadedLibraryStore({SharedPreferences? preferences})
    : _prefs = preferences;

  /// 主壳与下载链路共用的实例；单测可另建独立实例。
  static final DownloadedLibraryStore shared = DownloadedLibraryStore();


  static const String prefsKey = 'downloaded.index.v1';

  /// 所有「读索引 → 改索引 → 写回」都挂在同一条尾队列上：批量下载时连续
  /// record() 才不会各自读到旧快照、互相覆盖。失败也要释放队列。
  Future<void> _tail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    late final Future<void> settled;
    void release() {
      if (identical(_tail, settled)) _tail = Future<void>.value();
    }

    settled = result.then<void>(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    _tail = settled;
    return result;
  }

  final SharedPreferences? _prefs;

  List<DownloadedEntry> _index = <DownloadedEntry>[];

  List<DownloadedEntry> get index => List<DownloadedEntry>.unmodifiable(_index);

  Future<SharedPreferences> get _preferences async =>
      _prefs ?? await SharedPreferences.getInstance();

  Future<void> _loadRaw() async {
    try {
      final prefs = await _preferences;
      final raw = prefs.getStringList(prefsKey);
      // 什么都没写过 ≠ 索引是空的：冷启动时别把内存空表当成权威结果。
      if (raw == null) return;
      _index = raw
          .map((s) => DownloadedEntry.fromJson(
                Map<String, dynamic>.from(
                  (jsonDecode(s) as Map?) ?? const <String, dynamic>{},
                ),
              ))
          .where((e) => e.bookId.isNotEmpty && e.rid.isNotEmpty)
          .toList();
    } catch (_) {
      _index = <DownloadedEntry>[];
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await _preferences;
      await prefs.setStringList(
        prefsKey,
        _index.map((e) => jsonEncode(e.toJson())).toList(),
      );
    } catch (_) {
      // 索引写失败只影响下次自动发现，不该影响下载或播放。
    }
  }

  /// 下载完成后记一条（同 bookId+rid 覆盖旧元数据）。
  Future<void> record(DownloadedEntry entry) => _serialized(() async {
    await _loadRaw();
    final at = _index.indexWhere(
      (e) => e.bookId == entry.bookId && e.rid == entry.rid,
    );
    if (at >= 0) {
      _index[at] = entry;
    } else {
      _index.add(entry);
    }
    await _persist();
    notifyListeners();
  });

  /// 核对已落盘的音频：索引里存在的留下并修正体积，应用内已有曲目/集数
  /// 命中缓存但没登记的（老版本下载的）自动补录。
  Future<VerifiedDownloads> loadVerified({required AppState state}) =>
      _serialized(() async {
        await _loadRaw();
    final verified = <DownloadedEntry>[];
    for (final entry in _index) {
      final path = await AudioCache.ready(entry.bookId, entry.rid);
      if (path == null) continue;
      var size = entry.sizeBytes;
      try {
        size = await File(path).length();
      } catch (_) {}
      verified.add(entry.copyWithSize(size));
    }

    final seen = <String>{for (final e in verified) e.key};
    Future<void> discover(String bookId, Episode ep) async {
      final rid = ep.rid;
      if (rid.isEmpty || LocalTrack.isLocalRid(rid)) return;
      final path = await AudioCache.ready(bookId, rid);
      if (path == null) return;
      final key = '$bookId|$rid';
      if (!seen.add(key)) return;
      final book = state.book(bookId);
      var size = 0;
      try {
        size = await File(path).length();
      } catch (_) {}
      verified.add(
        DownloadedEntry(
          bookId: bookId,
          rid: rid,
          epIndex: ep.index,
          title: ep.name.isEmpty ? book?.title ?? '' : ep.name,
          artist: book?.artist ?? '',
          album: book?.title ?? '',
          cover: book?.cover ?? '',
          durationSec: ep.duration,
          sizeBytes: size,
          downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
          isMusic:
              MusicPlatform.tryOf(RemoteBook.sourceOfLocalId(bookId) ?? '') !=
              null,
        ),
      );
    }

    for (final book in state.db.values) {
      for (final ep in book.episodes) {
        await discover(book.id, ep);
      }
    }
    for (final id in state.favIds) {
      final book = state.book(id) ?? state.favBookOf(id);
      if (book == null) continue;
      for (final ep in book.episodes) {
        await discover(book.id, ep);
      }
    }
    for (final h in state.history) {
      final book = state.book(h.id);
      if (book == null) continue;
      final ep = book.at(h.ep) ?? book.episodes.firstOrNull;
      if (ep != null) await discover(book.id, ep);
    }

    verified.sort((a, b) => b.downloadedAtMs.compareTo(a.downloadedAtMs));
    _index = verified;
    await _persist();
    notifyListeners();
    var total = 0;
    for (final e in verified) {
      total += e.sizeBytes;
    }
        return VerifiedDownloads(verified, total);
      });

  Future<void> deleteEntry(DownloadedEntry entry) => _serialized(() async {
    try {
      await AudioCache.dropEpisode(entry.bookId, entry.rid);
    } catch (_) {}
    // 冷启动直接删条目时内存索引还是空的；必须先读盘，否则会把已有索引清空。
    await _loadRaw();
    _index.removeWhere(
      (e) => e.bookId == entry.bookId && e.rid == entry.rid,
    );
    await _persist();
    notifyListeners();
  });

  Future<CacheUsage> clearAll() => _serialized(() async {
    await AudioCache.clear();
    await AudioCache.clearOffline();
    final tempUsage = await AudioCache.usage(strict: true);
    final offlineUsage = await AudioCache.offlineUsage(strict: true);
    var bytes = tempUsage.bytes + offlineUsage.bytes;
    var count = tempUsage.count + offlineUsage.count;
    await _loadRaw();
    final kept = <DownloadedEntry>[];
    for (final entry in _index) {
      final path = await AudioCache.ready(entry.bookId, entry.rid);
      if (path == null) continue;
      kept.add(entry);
      // 双路兼容：旧目录里因写入中保护而留下的完成文件也如实计入剩余。
      if (count == 0) {
        try {
          bytes += await File(path).length();
          count += 1;
        } catch (_) {}
      }
    }
    _index = kept;
    final remaining = CacheUsage(bytes, count);
    await _persist();
    notifyListeners();
    return remaining;
  });
}
