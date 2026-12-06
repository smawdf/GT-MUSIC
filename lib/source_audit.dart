import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'book_search.dart';
import 'lx_script.dart';
import 'lx_source.dart';
import 'music_feed.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'music_search.dart';
import 'remote_catalog.dart';
import 'source.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 音源体检：把「所有平台的歌 / 所有声书源」在「所有档位」上真的问一遍。
///
/// 为什么要有它：调度器平时只回答「此刻用哪一条链路」，它悄悄跳过冷却中的、
/// 拿缓存命中、失败就换下一条 —— 用户看到的永远是「能放 / 不能放」，看不到
/// 「这条链路在这个档位上到底行不行」。体检就是反过来：固定链路、固定档位，
/// 一条一条问，把「回包是什么容器、多少字节、花了多久、为什么不行」摊开。
///
/// 三条硬约束：
/// 1. **不干扰播放**：走 [SourceRouter.probeSource]，不写权重 / 不写直链缓存 /
///    不碰冷却，体检测过之后用户的播放顺序一如既往。
/// 2. **后台跑**：这是个 [ChangeNotifier] 单例，页面只是订阅者。用户退出页面
///    App 里照跑，回来还能看到进度；跑完落盘，下次打开直接看报告。
/// 3. **判据与播放一致**：字节门槛（1.5MB 试听残片）与档位一致性
///    （[describeTierMismatch]）用的是同一套代码，所以「体检说可用」等价于
///    「播放时这条链路能给出这一档」。
/// ─────────────────────────────────────────────────────────────────────────────

/// 体检样本：一首歌（带档位阶梯）或一本有声书（无档位）。
class SourceAuditSample {
  const SourceAuditSample({
    required this.groupId,
    required this.group,
    required this.label,
    required this.rid,
    required this.tiers,
    this.name = '',
    this.artist = '',
    this.seconds = 0,
    this.platform,
  });

  final String groupId;
  final String group;
  final String label;
  final String rid;

  /// 要测的档位；听书源没有档位概念，只有 [null]。
  final List<MusicQuality?> tiers;

  /// 给 LX 脚本用的曲目信息（tx 脚本要按名字/时长对歌）。
  final String name;
  final String artist;
  final int seconds;
  final MusicPlatform? platform;
}

/// 报告里的一行：一条链路 × 一个档位的一次试取结论。
class SourceAuditRow {
  const SourceAuditRow({
    required this.groupId,
    required this.group,
    required this.sourceId,
    required this.sourceName,
    required this.tier,
    required this.ok,
    this.format,
    this.bytes,
    this.ms,
    this.error,
    this.sample = '',
    this.url,
  });

  final String groupId;
  final String group;
  final String sourceId;
  final String sourceName;

  /// 档位代号（Master / FLAC / 320K…）；听书源为 null。
  final String? tier;
  final bool ok;

  /// 回包容器（flac / mp3 / m4a / null=认不出）。
  final String? format;
  final int? bytes;
  final int? ms;
  final String? error;
  final String sample;
  final String? url;

  String get tierText => tier ?? '—';

  String get sizeText {
    final b = bytes;
    if (b == null) return '';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)}MB';
    return '${(b / 1024).round()}KB';
  }

  /// 一行人话：成功给「容器 · 体积 · 耗时」，失败给原因。
  String get detailText {
    if (!ok) return error ?? '失败';
    final parts = <String>[
      format ?? '认不出容器',
      if (sizeText.isNotEmpty) sizeText,
      if (ms != null) '${ms}ms',
    ];
    return parts.join(' · ');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'groupId': groupId,
    'group': group,
    'sourceId': sourceId,
    'sourceName': sourceName,
    'tier': tier,
    'ok': ok,
    'format': format,
    'bytes': bytes,
    'ms': ms,
    'error': error,
    'sample': sample,
    'url': url,
  };

  factory SourceAuditRow.fromJson(Map<String, dynamic> j) => SourceAuditRow(
    groupId: j['groupId'] as String? ?? '',
    group: j['group'] as String? ?? '',
    sourceId: j['sourceId'] as String? ?? '',
    sourceName: j['sourceName'] as String? ?? '',
    tier: j['tier'] as String?,
    ok: j['ok'] as bool? ?? false,
    format: j['format'] as String?,
    bytes: (j['bytes'] as num?)?.toInt(),
    ms: (j['ms'] as num?)?.toInt(),
    error: j['error'] as String?,
    sample: j['sample'] as String? ?? '',
    url: j['url'] as String?,
  );
}

/// 一条链路在一轮体检里的成绩（内置链路按 id、社区脚本按平台聚合）。
class SourceAuditScore {
  const SourceAuditScore({
    required this.id,
    required this.name,
    required this.groupId,
    required this.group,
    required this.ok,
    required this.total,
    required this.avgMs,
  });

  final String id;
  final String name;
  final String groupId;
  final String group;
  final int ok;
  final int total;
  final int avgMs;

  int get fail => total - ok;
  double get ratio => total == 0 ? 0 : ok / total;
  String get text => '$ok/$total 可用';
}

/// 一个源在一个平台上的成绩：几档能解析、哪几档。
class SourcePlatformStat {
  const SourcePlatformStat({
    required this.platformId,
    required this.platformLabel,
    required this.ok,
    required this.total,
    required this.okTiers,
  });

  final String platformId;
  final String platformLabel;
  final int ok;
  final int total;
  final List<String> okTiers;

  bool get usable => ok > 0;
}

/// 一个音源能解析哪几个站、每个站几个音质能解析。
class SourceSiteSummary {
  const SourceSiteSummary({
    required this.sourceId,
    required this.sourceName,
    required this.platforms,
  });

  final String sourceId;
  final String sourceName;
  final List<SourcePlatformStat> platforms;

  int get sites => platforms.where((p) => p.usable).length;
  int get totalSites => platforms.length;
  int get okTiers => platforms.fold<int>(0, (a, p) => a + p.ok);
  int get totalTiers => platforms.fold<int>(0, (a, p) => a + p.total);
}

/// 一轮完整体检的报告。
class SourceAuditReport {
  SourceAuditReport({
    required this.startedAt,
    this.finishedAt,
    this.complete = false,
    this.cancelled = false,
    List<SourceAuditRow>? rows,
    List<String>? notes,
  }) : rows = rows ?? <SourceAuditRow>[],
       notes = notes ?? <String>[];

  final DateTime startedAt;
  DateTime? finishedAt;

  /// 是否跑到了最后（中途取消 / App 被杀时为 false）。
  bool complete;
  bool cancelled;

  final List<SourceAuditRow> rows;

  /// 信息行：哪些平台没有可播样本、哪些被跳过。
  final List<String> notes;

  int get okCount => rows.where((r) => r.ok).length;
  int get failCount => rows.length - okCount;

  String get summary => '${rows.length} 项 · $okCount 可用 · $failCount 不可用';

  /// 报告里的分组（保持出现顺序，供页面分节）。
  List<String> get groups {
    final out = <String>[];
    for (final r in rows) {
      if (!out.contains(r.groupId)) out.add(r.groupId);
    }
    return out;
  }

  String groupLabel(String groupId) {
    for (final r in rows) {
      if (r.groupId == groupId) return r.group;
    }
    return groupId;
  }

  List<SourceAuditRow> rowsOf(String groupId) =>
      rows.where((r) => r.groupId == groupId).toList();

  /// 调度单元的成绩单（喂给路由器的顺序）：内置链路一条一个，LX 在路由器里是
  /// 每个平台一条 spec，所以这里按平台收成 lx-<平台>；脚本之间的先后走
  /// [scriptRanking]。要「一条音源一行」看成绩请用 [sourceScores]。
  List<SourceAuditScore> get scores {
    final buckets = <String, List<SourceAuditRow>>{};
    for (final r in rows) {
      final key = r.sourceId.startsWith('lx-') ? 'lx:${r.groupId}' : r.sourceId;
      (buckets[key] ??= <SourceAuditRow>[]).add(r);
    }
    final out = <SourceAuditScore>[];
    buckets.forEach((key, list) {
      final lx = key.startsWith('lx:');
      final okRows = list.where((r) => r.ok).toList();
      out.add(
        SourceAuditScore(
          // 必须用 LxSourceHub 真正的 spec id：QQ 的 LX 代号是 tx，不是 qq。
          // 自定义/测试分组没有映射时沿用 lx-<groupId>。
          id: lx
              ? 'lx-${SourceAuditService._lxCodeOf(list.first.groupId)}'
              : key,
          name: lx && !list.first.group.contains('社区')
              ? '${list.first.group} · 社区脚本'
              : list.first.sourceName,
          groupId: list.first.groupId,
          group: list.first.group,
          ok: okRows.length,
          total: list.length,
          avgMs: okRows.isEmpty
              ? 0
              : okRows.fold<int>(0, (a, r) => a + (r.ms ?? 0)) ~/ okRows.length,
        ),
      );
    });
    out.sort(_byScore);
    return out;
  }

  /// 一条音源一行的成绩单：内置链路一条一个，社区脚本也是一条脚本一个（不按平台
  /// 合并）。小结、页面上的「音源排名」都用这份。
  List<SourceAuditScore> get sourceScores {
    final buckets = <String, List<SourceAuditRow>>{};
    for (final r in rows) {
      (buckets[r.sourceId] ??= <SourceAuditRow>[]).add(r);
    }
    final out = <SourceAuditScore>[];
    buckets.forEach((id, list) {
      final okRows = list.where((r) => r.ok).toList();
      out.add(
        SourceAuditScore(
          id: id,
          name: list.first.sourceName.replaceFirst('LX · ', ''),
          groupId: list.first.groupId,
          group: list.first.group,
          ok: okRows.length,
          total: list.length,
          avgMs: okRows.isEmpty
              ? 0
              : okRows.fold<int>(0, (a, r) => a + (r.ms ?? 0)) ~/ okRows.length,
        ),
      );
    });
    out.sort(_byScore);
    return out;
  }

  /// 路由器层面的排序结果（一键「按体检结果排序」直接喂给 SourceRouter）。
  List<String> get specRanking => <String>[for (final s in scores) s.id];

  /// 脚本层面的排序结果（脚本 id，跨平台合计后从高到低）。
  List<String> get scriptRanking {
    final buckets = <String, List<SourceAuditRow>>{};
    for (final r in rows) {
      if (!r.sourceId.startsWith('lx-')) continue;
      (buckets[r.sourceId] ??= <SourceAuditRow>[]).add(r);
    }
    final out = <SourceAuditScore>[];
    buckets.forEach((key, list) {
      final okRows = list.where((r) => r.ok).toList();
      out.add(
        SourceAuditScore(
          id: key.substring(3),
          name: list.first.sourceName.replaceFirst('LX · ', ''),
          groupId: '',
          group: '',
          ok: okRows.length,
          total: list.length,
          avgMs: okRows.isEmpty
              ? 0
              : okRows.fold<int>(0, (a, r) => a + (r.ms ?? 0)) ~/ okRows.length,
        ),
      );
    });
    out.sort(_byScore);
    return <String>[for (final s in out) s.id];
  }

  /// 成绩从高到低：先看成功率（测了 84 档通 52 档的，不该压过 5 档全通的），
  /// 再看可用档位数；最后看平均耗时（没耗时的沉底）。
  static int _byScore(SourceAuditScore a, SourceAuditScore b) {
    final ra = a.ok * b.total, rb = b.ok * a.total;
    if (ra != rb) return rb.compareTo(ra);
    if (a.ok != b.ok) return b.ok.compareTo(a.ok);
    if (a.avgMs != b.avgMs) {
      if (a.avgMs <= 0) return 1;
      if (b.avgMs <= 0) return -1;
      return a.avgMs.compareTo(b.avgMs);
    }
    return a.id.compareTo(b.id);
  }

  /// 小结：一条音源一行（按成绩从高到低），末行点出最稳的那条。
  /// 注意单位是「音源」不是「平台」：网易云有内置换链 + 12 个社区脚本，就是 13 行。
  List<String> get summaryLines {
    final out = <String>[];
    for (final s in sourceScores) {
      if (s.ok == 0) {
        out.add('${s.name} 0/${s.total} 可用 · 全部不可用');
        continue;
      }
      final best = rows
          .where((r) => r.sourceId == s.id && r.ok)
          .map((r) => r.ms ?? (1 << 30))
          .reduce((a, b) => a < b ? a : b);
      out.add(
        '${s.name} ${s.ok}/${s.total} 可用'
        '${best >= (1 << 30) ? '' : ' · 最快 $best ms'}',
      );
    }
    final top = sourceScores.where((s) => s.ok > 0).toList();
    if (top.isNotEmpty) {
      out.add('最稳：${top.first.name}（${top.first.text}）');
    }
    return out;
  }

  /// 按「音源」聚合：每个源能解析哪几个站、每站几个音质能解析。
  /// 站内 ok 档位按 [MusicQuality] 的招牌顺序排，报告直接可读。
  List<SourceSiteSummary> get sourceSiteSummaries {
    final bySource = <String, Map<String, List<SourceAuditRow>>>{};
    final names = <String, String>{};
    for (final r in rows) {
      names[r.sourceId] = r.sourceName.replaceFirst('LX · ', '');
      (bySource[r.sourceId] ??= <String, List<SourceAuditRow>>{})
          .putIfAbsent(r.groupId, () => <SourceAuditRow>[])
          .add(r);
    }
    final out = <SourceSiteSummary>[];
    bySource.forEach((sourceId, byPlatform) {
      final stats = <SourcePlatformStat>[];
      byPlatform.forEach((platformId, list) {
        final okRows = list.where((r) => r.ok).toList();
        stats.add(
          SourcePlatformStat(
            platformId: platformId,
            platformLabel: _platformLabelOf(platformId, list.first.group),
            ok: okRows.length,
            total: list.length,
            okTiers: <String>[
              for (final t in MusicQuality.displayOrder)
                if (okRows.any((r) => r.tier == t.code)) t.code,
            ],
          ),
        );
      });
      stats.sort((a, b) {
        if (a.ok != b.ok) return b.ok.compareTo(a.ok);
        return a.platformId.compareTo(b.platformId);
      });
      out.add(
        SourceSiteSummary(
          sourceId: sourceId,
          sourceName: names[sourceId] ?? sourceId,
          platforms: stats,
        ),
      );
    });
    out.sort((a, b) {
      if (a.sites != b.sites) return b.sites.compareTo(a.sites);
      if (a.okTiers != b.okTiers) return b.okTiers.compareTo(a.okTiers);
      return a.sourceId.compareTo(b.sourceId);
    });
    return out;
  }

  static String _platformLabelOf(String platformId, String fallback) {
    final p = MusicPlatform.tryOf(platformId);
    if (p != null) return p.label;
    return fallback.split(' · ').first;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'startedAt': startedAt.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'complete': complete,
    'cancelled': cancelled,
    'notes': notes,
    'rows': rows.map((r) => r.toJson()).toList(),
  };

  factory SourceAuditReport.fromJson(Map<String, dynamic> j) {
    final rawRows = (j['rows'] as List?) ?? const <dynamic>[];
    return SourceAuditReport(
      startedAt:
          DateTime.tryParse(j['startedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      finishedAt: DateTime.tryParse(j['finishedAt'] as String? ?? ''),
      complete: j['complete'] as bool? ?? false,
      cancelled: j['cancelled'] as bool? ?? false,
      notes: ((j['notes'] as List?) ?? const <dynamic>[])
          .map((e) => '$e')
          .toList(),
      rows: rawRows
          .whereType<Map>()
          .map((e) => SourceAuditRow.fromJson(e.cast<String, dynamic>()))
          .toList(),
    );
  }
}

/// 体检里凡是「拿到了地址但量不到字节」的行，一律按不可用报。
const String kUnverifiedReason = '只拿到地址，量不到回包大小（可能死链）';

typedef MusicSampleSearch = Future<List<MusicSong>> Function(
  MusicPlatform platform,
  String keyword,
);
typedef BookSampleSearch = Future<List<RemoteBook>> Function(String keyword);

class _ProbeJob {
  const _ProbeJob({
    required this.sample,
    required this.spec,
    required this.tier,
  });
  final SourceAuditSample sample;
  final SourceSpec spec;
  final MusicQuality? tier;
}

class _LxProbeJob {
  const _LxProbeJob({
    required this.sample,
    required this.script,
    required this.lxSource,
    required this.tier,
  });
  final SourceAuditSample sample;
  final LxScript script;
  final String lxSource;
  final MusicQuality tier;
}

/// 体检服务（单例）。页面订阅它拿进度；它自己的生命周期与页面无关。
class SourceAuditService extends ChangeNotifier {
  SourceAuditService({this.musicSearch, this.bookSearch});

  static final SourceAuditService instance = SourceAuditService();
  static const String prefsKey = 'source.audit.report.v1';
  static const String musicKeyword = '晴天';
  static const String bookKeyword = '三国演义';

  /// 测试注入点：不注入就走真网络。
  final MusicSampleSearch? musicSearch;
  final BookSampleSearch? bookSearch;

  SourceAuditReport? _report;
  SourceAuditReport? get report => _report;

  /// 测试注入一份报告（含取消/未完成状态）。
  @visibleForTesting
  Future<void> loadReportForTest(SourceAuditReport report) async {
    _report = report;
  }

  /// 最近一次体检里「一次都没成功」的链路 id。
  ///
  /// 「音源不能用的删掉」就是按这份名单：体检跑过的每个 sourceId，只要有
  /// 任何一档成功就算可用；一档都没成功过才进这个集合。榜单是持久化的，
  /// 所以重启后链路页也不会再把它们摆出来。
  Set<String> get deadSourceIds {
    final rep = _report;
    if (rep == null || !rep.complete || rep.cancelled) {
      return const <String>{};
    }
    final all = <String>{};
    final ok = <String>{};
    for (final row in rep.rows) {
      all.add(row.sourceId);
      if (row.ok) ok.add(row.sourceId);
    }
    return <String>{
      for (final id in all)
        if (!ok.contains(id)) id,
    };
  }

  bool running = false;
  String stage = '';
  int done = 0;
  int total = 0;

  bool _cancelRequested = false;
  Future<void>? _job;
  int _lastNotifyMs = 0;

  bool get hasReport => _report != null && _report!.rows.isNotEmpty;
  double get progress => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);

  /// 读上次落盘的报告（启动时调一次即可；已加载过就不再读）。
  Future<void> load() async {
    if (_report != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw);
      if (map is Map) {
        _report = SourceAuditReport.fromJson(map.cast<String, dynamic>());
        notifyListeners();
      }
    } catch (_) {
      // 报告只是诊断信息，坏了大不了重跑一次。
    }
  }

  void cancel() {
    if (!running || _cancelRequested) return;
    _cancelRequested = true;
    stage = '正在停止…';
    notifyListeners();
  }

  /// 开跑。已经在跑就直接复用那一轮（不会叠加第二轮）。
  Future<void> start({required SourceRouter router, LxSourceHub? hub}) {
    if (running) return _job ?? Future<void>.value();
    // _run 同步执行到第一个 await 之前，给它机会捕获本轮的 job 句柄，
    // _finish 才不会把后来启动的新一轮误清掉。
    final job = _run(router: router, hub: hub);
    _job = job;
    return job;
  }

  Future<void> _save(SourceAuditReport rep) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(rep.toJson()));
    } catch (_) {}
  }

  void _tick() {
    done++;
    final now = DateTime.now().millisecondsSinceEpoch;
    // 每行都 notify 会让长列表重建得发烫，100ms 一次够看。
    if (now - _lastNotifyMs >= 100) {
      _lastNotifyMs = now;
      notifyListeners();
    }
  }

  Future<void> _run({required SourceRouter router, LxSourceHub? hub}) async {
    running = true;
    _cancelRequested = false;
    done = 0;
    total = 0;
    stage = '正在找样本…';
    final report = SourceAuditReport(startedAt: DateTime.now());
    _report = report;
    notifyListeners();

    // ── 1) 找样本：每个音乐平台一首，每个声书源一本 ─────────────────────
    final samples = <SourceAuditSample>[];
    final ownedSearch = musicSearch == null ? MusicSongSearch() : null;
    final search =
        musicSearch ??
        ((MusicPlatform p, String k) =>
            ownedSearch!.search(p, k, limit: 1));
    try {
      for (final platform in MusicPlatform.values) {
        if (_cancelRequested) break;
        try {
          final hits = await search(platform, musicKeyword);
        if (hits.isEmpty) {
          report.notes.add(
            '${platform.label}：搜不到「$musicKeyword」的样本曲目'
            '${platform == MusicPlatform.migu ? '（咪咕只有检索结果，没有可播链路）' : ''}',
          );
          continue;
        }
        final song = hits.first;
        samples.add(
          SourceAuditSample(
            groupId: platform.id,
            group: platform.label,
            label:
                '${song.name} · ${song.artist}'
                '${song.seconds > 0 ? ' · ${song.seconds}s' : ''}',
            rid: song.playRid,
            tiers: MusicQuality.displayOrder
                .where(MusicQuality.tiersOf(platform).contains)
                .toList(),
            name: song.name,
            artist: song.artist,
            seconds: song.seconds,
            platform: platform,
          ),
        );
        } catch (e) {
          report.notes.add('${platform.label}：搜样本失败（$e）');
        }
      }
    } finally {
      ownedSearch?.dispose();
    }

    const bookLabels = <String, String>{
      RemoteBook.echo: '回声',
      RemoteBook.kuwoTs: '酷我听书',
      RemoteBook.kuwo: '酷我专辑',
      RemoteBook.qtfm: '蜻蜓 FM',
      RemoteBook.bili: '哔哩哔哩',
      RemoteBook.t78: '七八听书',
    };
    if (_cancelRequested) {
      await _finish(report, cancelled: true);
      return;
    }
    try {
      final books = bookSearch != null
          ? await bookSearch!(bookKeyword)
          : (await BookSearchService().search(bookKeyword)).books;
      final seen = <String>{};
      for (final b in books) {
        final label = bookLabels[b.sourceId];
        if (label == null) continue;
        if (!seen.add(b.sourceId)) continue;
        samples.add(
          SourceAuditSample(
            groupId: b.sourceId,
            group: label,
            label: b.title,
            rid: b.rid,
            tiers: const <MusicQuality?>[null],
          ),
        );
      }
    } catch (e) {
      report.notes.add('有声书：搜样本失败（$e）');
    }

    if (_cancelRequested) {
      await _finish(report, cancelled: true);
      return;
    }

    // ── 2) 排计划：样本 × 认这个 rid 的链路 × 档位 ───────────────────────
    final plans = <_ProbeJob>[];
    for (final s in samples) {
      for (final spec in router.specs) {
        // 没写 accepts 的链路（自建库 / 无白名单规则源）不知道自己要哪种 rid，
        // 拿它去撞每首歌只会把报告灌满噪音。
        if (spec.accepts == null) continue;
        if (spec.id.startsWith(kLxSpecPrefix)) continue; // LX 逐脚本单独测
        if (!spec.handles(s.rid)) continue;
        for (final tier in s.tiers) {
          plans.add(_ProbeJob(sample: s, spec: spec, tier: tier));
        }
      }
    }

    // LX：先让每份脚本跑一次拿能力表（否则 tiersFor 只能回平台全档，全是假的）。
    final lxJobs = <_LxProbeJob>[];
    if (hub != null) {
      final enabled = hub.scripts.where((s) => s.enabled).toList();
      if (enabled.isNotEmpty) {
        stage = '正在探测 LX 脚本能力…';
        notifyListeners();
        for (final script in enabled) {
          if (_cancelRequested) break;
          await hub.probe(script);
        }
      }
      for (final s in samples) {
        final platform = s.platform;
        final lxSource = platform != null
            ? _lxOf(platform)
            : (s.groupId == RemoteBook.bili ? kLxBiliSource : null);
        if (lxSource == null || !hub.declares(lxSource)) continue;
        final tiers = hub.tiersFor(lxSource);
        if (tiers.isEmpty) continue;
        for (final script in enabled) {
          for (final tier in tiers) {
            lxJobs.add(
              _LxProbeJob(
                sample: s,
                script: script,
                lxSource: lxSource,
                tier: tier,
              ),
            );
          }
        }
      }
    }

    total = plans.length + lxJobs.length;
    done = 0;
    stage = '正在体检…';
    notifyListeners();

    // ── 3) 逐条跑 ───────────────────────────────────────────────────────
    for (final job in plans) {
      if (_cancelRequested) break;
      stage =
          '${job.sample.group} · ${job.spec.label}'
          '${job.tier != null ? ' · ${job.tier!.code}' : ''}';
      final r = await router.probeSource(
        job.spec,
        job.sample.rid,
        quality: job.tier,
        exact: true,
        expectedSeconds: job.sample.seconds,
      );
      // 探测不到回包大小 = 没验证过。「探测失败放行」是播放时的策略（别把网络抖动
      // 当档位问题），但体检是出结论的地方：没量到字节就不该报「可用」，否则
      // 146B 的死链会一路绿灯（长青 / 念心那类）。
      final unverified = r.ok && r.bytes == null;
      report.rows.add(
        SourceAuditRow(
          groupId: job.sample.groupId,
          group: job.sample.group,
          sourceId: job.spec.id,
          sourceName: job.spec.label,
          tier: job.tier?.code,
          ok: r.ok && !unverified,
          format: r.probe?.format,
          bytes: r.bytes,
          ms: r.ms,
          error: unverified ? kUnverifiedReason : r.error,
          sample: job.sample.label,
          url: r.url,
        ),
      );
      _tick();
    }

    for (final job in lxJobs) {
      if (_cancelRequested) break;
      stage = '${job.sample.group} · LX·${job.script.name} · ${job.tier.code}';
      final t = await hub!.testScript(
        job.script,
        lxSource: job.lxSource,
        rid: job.sample.rid,
        quality: job.tier,
        name: job.sample.name.isEmpty ? null : job.sample.name,
        singer: job.sample.artist.isEmpty ? null : job.sample.artist,
        seconds: job.sample.seconds > 0 ? job.sample.seconds : null,
      );
      final unverified = t.ok && t.bytes == null;
      report.rows.add(
        SourceAuditRow(
          groupId: job.sample.groupId,
          group: '${job.sample.group} · 社区脚本',
          sourceId: 'lx-${job.script.id}',
          sourceName: 'LX · ${job.script.name}',
          tier: job.tier.code,
          ok: t.ok && !unverified,
          format: t.format,
          bytes: t.bytes,
          ms: t.elapsed.inMilliseconds,
          error: unverified
              ? kUnverifiedReason
              : (t.ok ? null : (t.mismatch ?? t.error ?? '失败')),
          sample: job.sample.label,
          url: t.url,
        ),
      );
      _tick();
    }

    await _finish(report, cancelled: _cancelRequested);
  }

  Future<void> _finish(
    SourceAuditReport report, {
    required bool cancelled,
  }) async {
    running = false;
    // 报告是就地可变的，但这里保存的是本轮拿到的那一份；_report 同时被
    // 下一轮替换也不会写错内容。
    report.cancelled = cancelled;
    report.complete = !cancelled;
    report.finishedAt = DateTime.now();
    stage = cancelled ? '已停止' : '体检完成';
    await _save(report);
    notifyListeners();
    // start() 可能在 _finish 等待落盘时挂上了新一轮；用运行态判断本轮是否
    // 已经被新轮接管，避免把新句柄清掉。
    if (!running) _job = null;
    _lastNotifyMs = 0;
  }

  /// 体检里「一条都没成功」的 LX 脚本（sourceId = lx- 加脚本 id）。
  /// 体检里「一条都没成功」的 LX 脚本。
  ///
  /// [managedIds] 给了就只看这些被「在线公益目录」托管的脚本 —— 用户手动导入的
  /// 一定不在里面，所以永远不会被这个功能判死 / 删除。null = 不做托管过滤（仅供
  /// 单测 / 全量诊断）。
  List<LxScript> deadLxScripts(
    List<LxScript> scripts, {
    SourceAuditReport? report,
    Set<String>? managedIds,
  }) {
    final rep = report ?? _report;
    if (rep == null || rep.cancelled) {
      return const <LxScript>[];
    }
    if (report == null && !rep.complete) {
      return const <LxScript>[];
    }
    final all = <String>{};
    final ok = <String>{};
    for (final row in rep.rows) {
      all.add(row.sourceId);
      if (row.ok) ok.add(row.sourceId);
    }
    final dead = <String>{
      for (final id in all)
        if (!ok.contains(id)) id,
    };
    return <LxScript>[
      for (final s in scripts)
        if ((managedIds == null || managedIds.contains(s.id)) &&
            dead.contains('lx-${s.id}'))
          s,
    ];
  }

  /// 只删「一条都没成功」的、且被托管的 LX 脚本，返回保留后的整表。
  List<LxScript> pruneDeadLxScripts(
    List<LxScript> scripts, {
    SourceAuditReport? report,
    Set<String>? managedIds,
  }) {
    final deadIds = deadLxScripts(
      scripts,
      report: report,
      managedIds: managedIds,
    ).map((s) => s.id).toSet();
    return <LxScript>[
      for (final s in scripts)
        if (!deadIds.contains(s.id)) s,
    ];
  }

  static String? _lxOf(MusicPlatform platform) {
    for (final e in kLxPlatforms.entries) {
      if (e.value == platform) return e.key;
    }
    return null;
  }

  /// 体检分组 id → LX spec 里的代号（与 LxSourceHub.kLxPlatforms / kLxBiliSource 对应）。
  static String _lxCodeOf(String groupId) => switch (groupId) {
    'netease' => 'wy',
    'qq' => 'tx',
    'kugou' => 'kg',
    'kuwo' => 'kw',
    'migu' => 'mg',
    'bili' => kLxBiliSource,
    _ => groupId,
  };
}

