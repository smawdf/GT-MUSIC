library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'package:shared_preferences/shared_preferences.dart';

import 'local_music.dart';
import 'models.dart';
import 'music_platform.dart';
import 'remote_catalog.dart';

/// 一条记录能不能进「音乐回忆」。
///
/// 音乐回忆只统计**音乐单曲**：多回目听书与多 P B 站都不算（[totalEpisodes] > 1），
/// rid 能反查到音乐平台（wy:/qq:/kg:…）或是本机曲目（local:）才算音乐；
/// 回声 / 酷我听书 / 蜻蜓 / B 站这些 rid 一律不算。
///
/// [rid] 为空是 HistoryEntry 的兜底场景（只有本地书 id），此时按 id 的源前缀
/// 判定：音乐平台单曲或 `local:` 前缀才算音乐。
bool isReplayMusicItem({
  required String bookId,
  String rid = '',
  int totalEpisodes = 1,
}) {
  if (totalEpisodes > 1) return false;
  if (rid.isNotEmpty) {
    return MusicPlatform.fromRid(rid) != null || LocalTrack.isLocalRid(rid);
  }
  final source = RemoteBook.sourceOfLocalId(bookId);
  return (source != null && MusicPlatform.tryOf(source) != null) ||
      bookId.startsWith(LocalTrack.ridPrefix);
}

/// 音乐回忆的统计窗口。
enum ReplayPeriod {
  month('本月'),
  allTime('全部');

  const ReplayPeriod(this.label);

  final String label;
}

/// 一次「确实听过」的事件。
///
/// 只有播放链路累计到足够时长才写一条，避免切歌/误触把统计污染成一片噪声。
@immutable
class ListeningEvent {
  const ListeningEvent({
    required this.bookId,
    required this.title,
    required this.artist,
    required this.cover,
    required this.seconds,
    required this.atMs,
  });

  final String bookId;
  final String title;
  final String artist;
  final String cover;
  final int seconds;
  final int atMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'bookId': bookId,
    'title': title,
    'artist': artist,
    'cover': cover,
    'seconds': seconds,
    'atMs': atMs,
  };

  factory ListeningEvent.fromJson(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('listening event is not a map');
    }
    final bookId = raw['bookId'] as String? ?? '';
    return ListeningEvent(
      bookId: bookId,
      title: raw['title'] as String? ?? '',
      artist: raw['artist'] as String? ?? '',
      cover: raw['cover'] as String? ?? '',
      seconds: (raw['seconds'] as num?)?.toInt() ?? 0,
      atMs: (raw['atMs'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class TopTrackStat {
  const TopTrackStat({
    required this.bookId,
    required this.title,
    required this.artist,
    required this.cover,
    required this.playCount,
    required this.totalSeconds,
  });

  final String bookId;
  final String title;
  final String artist;
  final String cover;
  final int playCount;
  final int totalSeconds;
}

@immutable
class TopArtistStat {
  const TopArtistStat({
    required this.artist,
    required this.cover,
    required this.playCount,
    required this.totalSeconds,
    this.bookId = '',
  });

  final String artist;
  final String cover;
  final int playCount;
  final int totalSeconds;

  /// 最近一次播放该艺人曲目时的本地书 id（首字母含来源前缀），
  /// 供「打开艺人主页」推断搜索源。
  final String bookId;
}

@immutable
class ReplaySummary {
  const ReplaySummary({
    required this.period,
    required this.totalSeconds,
    required this.totalPlays,
    required this.uniqueTracks,
    required this.uniqueArtists,
    required this.topTracks,
    required this.topArtists,
  });

  final ReplayPeriod period;
  final int totalSeconds;
  final int totalPlays;
  final int uniqueTracks;
  final int uniqueArtists;
  final List<TopTrackStat> topTracks;
  final List<TopArtistStat> topArtists;

  bool get isEmpty => totalPlays == 0;

  /// Apple Replay 那种「先给一个量级，再给精确次数」的时长文案。
  String get formattedTotalTime {
    if (totalSeconds < 60) return '不到 1 分钟';
    if (totalSeconds < 3600) {
      final minutes = (totalSeconds / 60).round();
      return '$minutes 分钟';
    }
    final hours = totalSeconds / 3600;
    // 一小时以上的战报不需要秒级精度，一位小数读起来最顺。
    final text = hours.toStringAsFixed(1);
    return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text} 小时';
  }

  /// 复制到剪贴板的中文战报。
  String toShareText() {
    final buffer = StringBuffer()
      ..writeln('🎧 我的音乐回忆 · ${period.label}')
      ..writeln('总聆听时长：$formattedTotalTime')
      ..writeln('播放 $totalPlays 次 · $uniqueTracks 首歌 · $uniqueArtists 位艺人');
    if (topTracks.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('最常听的歌：');
      for (var i = 0; i < topTracks.length; i++) {
        final s = topTracks[i];
        buffer.writeln(
          '${i + 1}. ${s.title} — ${s.artist}（${s.playCount} 次）',
        );
      }
    }
    if (topArtists.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('最常听的艺人：');
      for (var i = 0; i < topArtists.length; i++) {
        final s = topArtists[i];
        buffer.writeln('${i + 1}. ${s.artist}（${s.playCount} 次）');
      }
    }
    return buffer.toString().trimRight();
  }
}

/// 真实听歌事件的本地账本。
///
/// 写盘失败一律静默：统计是锦上添花，绝不能把播放链路拖下水。
class ListeningStatsStore {
  ListeningStatsStore({this._preferences});


  static final ListeningStatsStore shared = ListeningStatsStore();

  static const String prefsKey = 'listening.stats.v1';

  /// 本地最多留 1000 条。超过就砍掉最旧的 —— 老用户不会因为账本无限膨胀而
  /// 拖慢每次启动读取。
  static const int maxEvents = 1000;

  /// 少于 10 秒的播放视为切歌误触，不记。
  static const int minRecordSeconds = 10;

  final SharedPreferences? _preferences;

  Future<SharedPreferences> get _prefs async =>
      _preferences ?? await SharedPreferences.getInstance();

  Future<List<ListeningEvent>> load() async {
    try {
      final prefs = await _prefs;
      final rows = prefs.getStringList(prefsKey) ?? const <String>[];
      final events = <ListeningEvent>[];
      for (final row in rows) {
        try {
          events.add(ListeningEvent.fromJson(jsonDecode(row)));
        } catch (_) {
          // 坏一条丢一条，不让整本账本失效。
        }
      }
      return events;
    } catch (_) {
      return const <ListeningEvent>[];
    }
  }

  Future<void> recordPlay({
    required String bookId,
    required String title,
    required String artist,
    String cover = '',
    required int seconds,
    int? atMs,
    bool force = false,
  }) async {
    try {
      if (seconds < minRecordSeconds && !force) return;
      final events = await load();
      events.add(
        ListeningEvent(
          bookId: bookId,
          title: title,
          artist: artist,
          cover: cover,
          seconds: seconds < 0 ? 0 : seconds,
          atMs: atMs ?? DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (events.length > maxEvents) {
        events.removeRange(0, events.length - maxEvents);
      }
      final prefs = await _prefs;
      await prefs.setStringList(
        prefsKey,
        events.map((e) => jsonEncode(e.toJson())).toList(growable: false),
      );
    } catch (_) {
      // 统计写盘失败：播放继续，绝不往上抛。
    }
  }

  Future<void> clear() async {
    try {
      final prefs = await _prefs;
      await prefs.remove(prefsKey);
    } catch (_) {}
  }

  /// 纯函数聚合。UI 每次进页面现算，不需要缓存。
  static ReplaySummary summarize(
    List<ListeningEvent> events, {
    ReplayPeriod period = ReplayPeriod.month,
    DateTime? now,
    List<HistoryEntry> fallbackHistory = const <HistoryEntry>[],
  }) {
    final effectiveNow = now ?? DateTime.now();

    var source = events;
    if (period == ReplayPeriod.month) {
      source = events.where((e) {
        final at = DateTime.fromMillisecondsSinceEpoch(e.atMs);
        return at.year == effectiveNow.year && at.month == effectiveNow.month;
      }).toList(growable: false);
    }

    if (source.isEmpty && fallbackHistory.isNotEmpty) {
      // 老用户兜底历史里混着有声书 / B 站，只挑音乐条目进「音乐回忆」。
      final fallback = fallbackHistory.where((h) => isReplayMusicItem(bookId: h.id)).map((h) {
        return ListeningEvent(
          bookId: h.id,
          title: h.title,
          artist: h.artist,
          cover: h.cover,
          seconds: 180,
          atMs: h.atMillis > 0 ? h.atMillis : effectiveNow.millisecondsSinceEpoch,
        );
      }).toList();
      return _summarizeEvents(fallback, period);
    }
    return _summarizeEvents(source, period);
  }

  static ReplaySummary _summarizeEvents(
    List<ListeningEvent> events,
    ReplayPeriod period,
  ) {
    final totalSeconds = events.fold<int>(0, (sum, e) => sum + e.seconds);
    final trackMap = <String, TopTrackStat>{};
    final artistMap = <String, TopArtistStat>{};
    final artistCover = <String, String>{};

    for (final e in events) {
      final previousTrack = trackMap[e.bookId];
      trackMap[e.bookId] = TopTrackStat(
        bookId: e.bookId,
        title: e.title,
        artist: e.artist,
        cover: e.cover.isNotEmpty
            ? e.cover
            : (previousTrack?.cover ?? ''),
        playCount: (previousTrack?.playCount ?? 0) + 1,
        totalSeconds: (previousTrack?.totalSeconds ?? 0) + e.seconds,
      );

      final artist = e.artist.trim();
      if (artist.isEmpty) continue;
      // 歌手头像取最近一次有封面的记录。
      if (e.cover.isNotEmpty) artistCover[artist] = e.cover;
      final previousArtist = artistMap[artist];
      artistMap[artist] = TopArtistStat(
        artist: artist,
        cover: e.cover.isNotEmpty ? e.cover : (previousArtist?.cover ?? ''),
        playCount: (previousArtist?.playCount ?? 0) + 1,
        totalSeconds: (previousArtist?.totalSeconds ?? 0) + e.seconds,
        bookId: e.bookId,
      );
    }
    for (final entry in artistCover.entries) {
      final old = artistMap[entry.key];
      if (old == null || old.cover.isEmpty) {
        artistMap[entry.key] = TopArtistStat(
          artist: old?.artist ?? entry.key,
          cover: entry.value,
          playCount: old?.playCount ?? 0,
          totalSeconds: old?.totalSeconds ?? 0,
        );
      }
    }

    final topTracks = trackMap.values.toList()
      ..sort((a, b) {
        final byCount = b.playCount.compareTo(a.playCount);
        return byCount != 0 ? byCount : b.totalSeconds.compareTo(a.totalSeconds);
      });
    final topArtists = artistMap.values.toList()
      ..sort((a, b) {
        final bySeconds = b.totalSeconds.compareTo(a.totalSeconds);
        return bySeconds != 0
            ? bySeconds
            : b.playCount.compareTo(a.playCount);
      });

    return ReplaySummary(
      period: period,
      totalSeconds: totalSeconds,
      totalPlays: events.length,
      uniqueTracks: trackMap.length,
      uniqueArtists: artistMap.length,
      topTracks: topTracks.take(5).toList(growable: false),
      topArtists: topArtists.take(5).toList(growable: false),
    );
  }
}
