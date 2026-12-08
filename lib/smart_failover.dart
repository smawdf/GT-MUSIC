import 'dart:convert';

import 'music_platform.dart';
import 'music_quality.dart';
import 'source.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 智能换源：**配置 + 编排**都在这里，网络/脚本一律经由注入的回调。
///
/// 这一层刻意不 import Flutter：配置编解码与策略顺序全是纯函数，可以不开
/// widget、不联网就把「母带解析失败之后到底该试谁」跑一遍（见
/// test/smart_failover_test.dart）。
///
/// 与另外两个「换源」的分工：
/// * `lib/failover.dart`：听书目录级兜底（换源站，手动）；
/// * `lib/cross_source.dart`：跨平台搜同一首歌 + 单平台超时（本文件的候选来源）；
/// * 本文件：按用户的配置，把「原平台 → 跨脚本 → 跨平台 → 降音质」串成一条链，
///   并保证**任何单个 (平台, 脚本, 档位) 的失败都不会拉黑整个平台**。
/// ─────────────────────────────────────────────────────────────────────────────

/// 降音质方式。两个 UI 开关互斥，两个都关就是 [off]。
enum QualityFallbackMode {
  stepDown('stepDown', '逐级降音质'),
  to128k('to128k', '降级到 128K'),
  off('off', '不降音质');

  const QualityFallbackMode(this.id, this.label);

  /// 落盘值，只加不改。
  final String id;
  final String label;

  static QualityFallbackMode tryOf(Object? id) {
    for (final m in values) {
      if (m.id == id) return m;
    }
    return off;
  }
}

/// 策略种类。执行顺序由用户拖（默认跨平台 → 跨脚本 → 降音质）。
enum FallbackStrategy {
  crossPlatform('crossPlatform', '跨平台', '跨平台换源'),
  crossScript('crossScript', '跨脚本', '跨脚本尝试'),
  downgradeQuality('downgradeQuality', '降音质', '降音质');

  const FallbackStrategy(this.id, this.shortLabel, this.label);

  final String id;
  final String shortLabel;
  final String label;

  static FallbackStrategy? tryOf(Object? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return null;
  }
}

/// 智能换源的完整配置。不可变；改一个值走 `withXxx`，返回新对象。
final class SmartFailoverConfig {
  const SmartFailoverConfig({
    this.enabled = true,
    this.qualityMode = QualityFallbackMode.stepDown,
    this.crossScript = true,
    this.crossPlatform = true,
    this.autoNextOnError = true,
    this.strategyOrder = defaultStrategyOrder,
    this.platformOrder = defaultPlatformOrder,
    this.notifyQualityDowngrade = true,
    this.notifyCrossScript = true,
    this.notifyAutoNext = true,
    this.platformScriptBindings = const <MusicPlatform, String?>{},
    this.activeScriptId,
  });

  /// 出厂值（也是所有「读不出 / 缺字段」的落点）。
  static const SmartFailoverConfig defaults = SmartFailoverConfig();

  static const List<FallbackStrategy> defaultStrategyOrder = <FallbackStrategy>[
    FallbackStrategy.crossPlatform,
    FallbackStrategy.crossScript,
    FallbackStrategy.downgradeQuality,
  ];

  static const List<MusicPlatform> defaultPlatformOrder = <MusicPlatform>[
    MusicPlatform.qq,
    MusicPlatform.netease,
    MusicPlatform.kugou,
    MusicPlatform.kuwo,
    MusicPlatform.migu,
  ];

  /// 总开关。关掉 = 首选失败即止，不再尝试任何备用路径。
  final bool enabled;

  /// 降音质方式（对应 UI 两个互斥开关）。
  final QualityFallbackMode qualityMode;

  /// 当前音源失败后，尝试用户排好的其他已启用脚本。
  final bool crossScript;

  /// 去其他平台搜同一首歌。
  final bool crossPlatform;

  /// 播放失败自动下一首。
  final bool autoNextOnError;

  /// 策略执行顺序（只含三种，去重补全见 [decode]）。
  final List<FallbackStrategy> strategyOrder;

  /// 跨平台顺序（QQ / 网易云 / 酷狗 / 酷我 / 咪咕）。
  final List<MusicPlatform> platformOrder;

  /// 三类轻提示的开关。
  final bool notifyQualityDowngrade;
  final bool notifyCrossScript;
  final bool notifyAutoNext;

  /// 平台 → 指定脚本 id。空 / 缺键 = 跟随当前激活音源。
  ///
  /// **停用脚本时绝不清这张表**：用户重新启用之后，指定关系自动恢复。
  final Map<MusicPlatform, String?> platformScriptBindings;

  /// 「当前激活音源」。null = 取脚本列表里第一个已启用的。
  final String? activeScriptId;

  bool get downgradeEnabled => qualityMode != QualityFallbackMode.off;

  /// 某个策略当前是否启用（UI 与编排器共用同一份判据）。
  bool strategyEnabled(FallbackStrategy s) => switch (s) {
    FallbackStrategy.crossPlatform => crossPlatform,
    FallbackStrategy.crossScript => crossScript,
    FallbackStrategy.downgradeQuality => downgradeEnabled,
  };

  /// 生效中的策略顺序（关掉的已跳过）。
  List<FallbackStrategy> get activeStrategies => <FallbackStrategy>[
    for (final s in strategyOrder)
      if (strategyEnabled(s)) s,
  ];

  /// 生效的「当前激活音源」：指定的那条若已停用，退回列表里第一个已启用的。
  LxScriptRef? effectiveActiveScript(List<LxScriptRef> scripts) {
    final wanted = activeScriptId;
    if (wanted != null) {
      for (final s in scripts) {
        if (s.id == wanted && s.enabled) return s;
      }
    }
    for (final s in scripts) {
      if (s.enabled) return s;
    }
    return null;
  }

  /// 某个平台的首选脚本：绑定的脚本若已启用就用它，否则走激活音源/首个已启用。
  LxScriptRef? primaryScriptFor(
    MusicPlatform platform,
    List<LxScriptRef> scripts,
  ) {
    final bound = platformScriptBindings[platform];
    if (bound != null && bound.isNotEmpty) {
      for (final s in scripts) {
        if (s.id == bound && s.enabled) return s;
      }
    }
    return effectiveActiveScript(scripts);
  }

  /// 某个平台绑定的是哪条脚本（停用的也照样报出来，UI 要显示名字）。
  LxScriptRef? boundScriptFor(
    MusicPlatform platform,
    List<LxScriptRef> scripts,
  ) {
    final bound = platformScriptBindings[platform];
    if (bound == null || bound.isEmpty) return null;
    for (final s in scripts) {
      if (s.id == bound) return s;
    }
    return null;
  }

  SmartFailoverConfig copyWith({
    bool? enabled,
    QualityFallbackMode? qualityMode,
    bool? crossScript,
    bool? crossPlatform,
    bool? autoNextOnError,
    List<FallbackStrategy>? strategyOrder,
    List<MusicPlatform>? platformOrder,
    bool? notifyQualityDowngrade,
    bool? notifyCrossScript,
    bool? notifyAutoNext,
    Map<MusicPlatform, String?>? platformScriptBindings,
    String? activeScriptId,
    bool clearActiveScript = false,
  }) {
    return SmartFailoverConfig(
      enabled: enabled ?? this.enabled,
      qualityMode: qualityMode ?? this.qualityMode,
      crossScript: crossScript ?? this.crossScript,
      crossPlatform: crossPlatform ?? this.crossPlatform,
      autoNextOnError: autoNextOnError ?? this.autoNextOnError,
      strategyOrder: _normalizeStrategies(strategyOrder ?? this.strategyOrder),
      platformOrder: _normalizePlatforms(platformOrder ?? this.platformOrder),
      notifyQualityDowngrade:
          notifyQualityDowngrade ?? this.notifyQualityDowngrade,
      notifyCrossScript: notifyCrossScript ?? this.notifyCrossScript,
      notifyAutoNext: notifyAutoNext ?? this.notifyAutoNext,
      platformScriptBindings: Map<MusicPlatform, String?>.unmodifiable(
        platformScriptBindings ?? this.platformScriptBindings,
      ),
      activeScriptId: clearActiveScript
          ? null
          : (activeScriptId ?? this.activeScriptId),
    );
  }

  /// UI 的两个互斥开关：打开「降级到 128K」= 另一个自动关。
  SmartFailoverConfig withTo128k(bool on) => copyWith(
    qualityMode: on ? QualityFallbackMode.to128k : QualityFallbackMode.off,
  );

  /// UI 的两个互斥开关：打开「逐级降音质」= 另一个自动关。
  SmartFailoverConfig withStepDown(bool on) => copyWith(
    qualityMode: on ? QualityFallbackMode.stepDown : QualityFallbackMode.off,
  );

  /// 绑定某平台的音源脚本；[scriptId] 为 null / 空 = 恢复「跟随当前激活音源」。
  SmartFailoverConfig withPlatformScript(
    MusicPlatform platform,
    String? scriptId,
  ) {
    final next = Map<MusicPlatform, String?>.of(platformScriptBindings);
    if (scriptId == null || scriptId.isEmpty) {
      next.remove(platform);
    } else {
      next[platform] = scriptId;
    }
    return copyWith(platformScriptBindings: next);
  }

  /// 停用某条脚本时**只**改脚本表，绑定保留（重新启用后自动恢复）。
  bool bindingUsesScript(String scriptId) =>
      platformScriptBindings.containsValue(scriptId);

  /// 把策略上移/下移一格；到边界原样返回。[delta] = -1 上移，+1 下移。
  SmartFailoverConfig moveStrategy(FallbackStrategy s, int delta) {
    final list = <FallbackStrategy>[...strategyOrder];
    final at = list.indexOf(s);
    if (at < 0) return this;
    final to = at + delta;
    if (to < 0 || to >= list.length) return this;
    final item = list.removeAt(at);
    list.insert(to, item);
    return copyWith(strategyOrder: list);
  }

  /// 把平台上移/下移一格。
  SmartFailoverConfig movePlatform(MusicPlatform p, int delta) {
    final list = <MusicPlatform>[...platformOrder];
    final at = list.indexOf(p);
    if (at < 0) return this;
    final to = at + delta;
    if (to < 0 || to >= list.length) return this;
    final item = list.removeAt(at);
    list.insert(to, item);
    return copyWith(platformOrder: list);
  }

  /// 一行摘要（设置页 / 速览行用）。
  String summary() {
    if (!enabled) return '已关闭';
    final parts = <String>[];
    for (final s in activeStrategies) {
      parts.add(s.shortLabel);
    }
    if (parts.isEmpty) return '已启用 · 无备用策略';
    final mode = switch (qualityMode) {
      QualityFallbackMode.to128k => '直接 128K',
      QualityFallbackMode.stepDown => '逐级到 128K',
      QualityFallbackMode.off => '不降音质',
    };
    return '$mode · ${parts.join(' → ')}';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'qualityMode': qualityMode.id,
    'crossScript': crossScript,
    'crossPlatform': crossPlatform,
    'autoNextOnError': autoNextOnError,
    'strategyOrder': <String>[for (final s in strategyOrder) s.id],
    'platformOrder': <String>[for (final p in platformOrder) p.id],
    'notifyQualityDowngrade': notifyQualityDowngrade,
    'notifyCrossScript': notifyCrossScript,
    'notifyAutoNext': notifyAutoNext,
    'bindings': <String, String>{
      for (final e in platformScriptBindings.entries)
        if (e.value != null && e.value!.isNotEmpty) e.key.id: e.value!,
    },
    if (activeScriptId != null) 'activeScriptId': activeScriptId,
  };

  String encode() => jsonEncode(toJson());

  /// 宽容解码：缺字段给默认值，坏值丢掉，绝不让一个坏键把整份配置读空。
  factory SmartFailoverConfig.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return defaults;
    }
    if (decoded is! Map) return defaults;
    final map = Map<String, Object?>.from(decoded);

    final strategies = <FallbackStrategy>[];
    final rawStrategies = map['strategyOrder'];
    if (rawStrategies is List) {
      for (final item in rawStrategies) {
        final s = FallbackStrategy.tryOf(item);
        if (s != null && !strategies.contains(s)) strategies.add(s);
      }
    }
    final platforms = <MusicPlatform>[];
    final rawPlatforms = map['platformOrder'];
    if (rawPlatforms is List) {
      for (final item in rawPlatforms) {
        final p = item is String ? MusicPlatform.tryOf(item) : null;
        if (p != null && !platforms.contains(p)) platforms.add(p);
      }
    }
    final bindings = <MusicPlatform, String?>{};
    final rawBindings = map['bindings'];
    if (rawBindings is Map) {
      for (final entry in rawBindings.entries) {
        final key = entry.key;
        final value = entry.value;
        final p = key is String ? MusicPlatform.tryOf(key) : null;
        if (p == null || value is! String || value.isEmpty) continue;
        bindings[p] = value;
      }
    }
    final active = map['activeScriptId'];
    return SmartFailoverConfig(
      enabled: map['enabled'] is bool ? map['enabled'] as bool : true,
      qualityMode: QualityFallbackMode.tryOf(map['qualityMode']),
      crossScript: map['crossScript'] is bool
          ? map['crossScript'] as bool
          : true,
      crossPlatform: map['crossPlatform'] is bool
          ? map['crossPlatform'] as bool
          : true,
      autoNextOnError: map['autoNextOnError'] is bool
          ? map['autoNextOnError'] as bool
          : true,
      strategyOrder: _normalizeStrategies(strategies),
      platformOrder: _normalizePlatforms(platforms),
      notifyQualityDowngrade: map['notifyQualityDowngrade'] is bool
          ? map['notifyQualityDowngrade'] as bool
          : true,
      notifyCrossScript: map['notifyCrossScript'] is bool
          ? map['notifyCrossScript'] as bool
          : true,
      notifyAutoNext: map['notifyAutoNext'] is bool
          ? map['notifyAutoNext'] as bool
          : true,
      platformScriptBindings: Map<MusicPlatform, String?>.unmodifiable(bindings),
      activeScriptId: active is String && active.isNotEmpty ? active : null,
    );
  }

  /// 结构校验（备份恢复用）：能解成 JSON 对象即认，缺字段仍按宽容解码补默认。
  static bool isValidEncoding(Object? value) {
    if (value is! String || value.trim().isEmpty) return false;
    try {
      return jsonDecode(value) is Map;
    } catch (_) {
      return false;
    }
  }

  static List<FallbackStrategy> _normalizeStrategies(
    Iterable<FallbackStrategy> input,
  ) {
    final out = <FallbackStrategy>[];
    for (final s in input) {
      if (!out.contains(s)) out.add(s);
    }
    for (final s in defaultStrategyOrder) {
      if (!out.contains(s)) out.add(s);
    }
    return List<FallbackStrategy>.unmodifiable(out);
  }

  static List<MusicPlatform> _normalizePlatforms(
    Iterable<MusicPlatform> input,
  ) {
    final out = <MusicPlatform>[];
    for (final p in input) {
      if (!out.contains(p)) out.add(p);
    }
    for (final p in defaultPlatformOrder) {
      if (!out.contains(p)) out.add(p);
    }
    return List<MusicPlatform>.unmodifiable(out);
  }
}

/// 编排器眼里的「一条脚本」：只带 id / 名字 / 启用态，不依赖 LxScript 的原文。
final class LxScriptRef {
  const LxScriptRef({
    required this.id,
    required this.name,
    this.enabled = true,
  });

  final String id;
  final String name;
  final bool enabled;

  @override
  String toString() => 'LxScriptRef($name/$id, enabled=$enabled)';
}

/// 一次智能换源的输入。所有会变的东西（配置 / 脚本表 / 取消信号）都现传，
/// 解析器自己不留状态 —— 用户在设置页改完，下一首就按新配置走。
final class SmartFailoverRequest {
  const SmartFailoverRequest({
    required this.title,
    required this.artist,
    required this.rid,
    required this.wanted,
    required this.config,
    required this.scripts,
    this.seconds = 0,
    this.isCancelled,
  });

  final String title;
  final String artist;
  final String rid;
  final MusicQuality wanted;
  final int seconds;
  final SmartFailoverConfig config;

  /// 用户顺序的完整脚本表（含停用）。编排器只挑 enabled 的。
  final List<LxScriptRef> scripts;

  /// 用户切歌 / 页面销毁后立刻变 true。每一轮尝试前都要问一次。
  final bool Function()? isCancelled;

  MusicPlatform? get platform => MusicPlatform.fromRid(rid);
}

/// 「某平台 + 某脚本 + 某档位」的一次独立解析结果。
///
/// 注意 [url] 非空不代表档位对：母带请求回了 FLAC 时 url 仍然可播，但
/// [actual] 会低于请求档 —— 调用方必须按 [actual] 判断，绝不能当成母带命中。
final class SmartLinkOutcome {
  const SmartLinkOutcome({
    required this.url,
    required this.actual,
    this.error,
    this.bytes,
    this.format,
    this.cancelled = false,
  });

  const SmartLinkOutcome.failed(String this.error)
    : url = null,
      actual = null,
      bytes = null,
      format = null,
      cancelled = false;

  const SmartLinkOutcome.cancelled()
    : url = null,
      actual = null,
      error = null,
      bytes = null,
      format = null,
      cancelled = true;

  final String? url;

  /// 实测档位（父带探测认不出时由调用方回请求档）。
  final MusicQuality? actual;
  final String? error;
  final int? bytes;
  final String? format;

  final bool cancelled;

  bool get playable => url != null && url!.isNotEmpty;
}

/// 跨平台搜索回来的一条候选。
final class SmartCandidate {
  const SmartCandidate({
    required this.platform,
    required this.rid,
    required this.title,
    required this.artist,
    this.seconds = 0,
    this.sameArtist = true,
  });

  final MusicPlatform platform;
  final String rid;
  final String title;
  final String artist;
  final int seconds;

  /// true = 第一轮（同名同艺术家），false = 第二轮（同名其他艺术家）。
  final bool sameArtist;
}

/// 一次解析 / 探测的注入入口。
typedef SmartAttemptFn =
    Future<SmartLinkOutcome> Function({
      required MusicPlatform platform,
      required String rid,
      required MusicQuality tier,
      required String scriptId,
      required String scriptName,
    });

/// 跨平台候选搜索的注入入口。
typedef SmartCandidateFn =
    Future<List<SmartCandidate>> Function({
      required String title,
      required String artist,
      required String homeRid,
      required int seconds,
      required List<MusicPlatform> platforms,
      required bool Function() isCancelled,
    });

/// 脚本能力过滤（脚本声明不支持这一档时直接跳过，不花预算）。
typedef SmartCapabilityFn =
    bool Function(String scriptId, MusicPlatform platform, MusicQuality tier);

/// 解析成功后的结论。
final class SmartHit {
  const SmartHit({
    required this.url,
    required this.platform,
    required this.rid,
    required this.requestedTier,
    required this.actualTier,
    required this.script,
    required this.originPlatform,
    required this.originScriptId,
    required this.qualityDowngraded,
    required this.switchedPlatform,
    required this.switchedScript,
    this.reusedCache = false,
    this.attempts = 0,
  });

  final String url;
  final MusicPlatform platform;
  final String rid;
  final MusicQuality requestedTier;

  /// 实测档位（探测不出时等于 [requestedTier]）。
  final MusicQuality actualTier;
  final LxScriptRef script;
  final MusicPlatform originPlatform;
  final String? originScriptId;

  final bool qualityDowngraded;
  final bool switchedPlatform;
  final bool switchedScript;

  /// true = 直接吃到了之前「母带不符」时暂存的低档直链，没再发请求。
  final bool reusedCache;
  final int attempts;

  /// 按配置生成顶部轻提示（顺序：音质 → 换源）。
  List<String> notifications(SmartFailoverConfig config) {
    final out = <String>[];
    if (qualityDowngraded && config.notifyQualityDowngrade) {
      out.add('音质已降级为 ${qualityToastLabel(actualTier)}');
    }
    if ((switchedPlatform || switchedScript) && config.notifyCrossScript) {
      if (switchedPlatform) {
        out.add(
          '已切换至 ${smartPlatformLabel(platform)} · ${script.name} 播放',
        );
      } else {
        out.add('已切换至 ${script.name} 播放');
      }
    }
    return out;
  }

  @override
  String toString() =>
      'SmartHit(${platform.id}/$rid ${requestedTier.id}->${actualTier.id} '
      'script=${script.name} attempts=$attempts)';
}

/// 取消信号。与「失败」分开：调用方据此直接丢弃，不写错误、不提示。
final class SmartFailoverCancelled implements Exception {
  const SmartFailoverCancelled();
  @override
  String toString() => '智能换源已取消';
}

/// 智能换源的总编排器。
///
/// 预算不是「一共 8 次」那种一刀切：跨平台/跨脚本阶段会**预留**降音质所需的
/// 3 次（320K 与 128K 至少各一次，再加一次 320K 失败），因此只要没关降音质，
/// 就一定能走到 320K / 128K；单次尝试还可能因为脚本未声明该档而零成本跳过。
final class SmartMusicResolver {
  SmartMusicResolver({
    required this.attempt,
    required this.findCandidates,
    this.canServe,
    this.maxAttempts = 24,
    this.budget = const Duration(seconds: 28),
    this.reservedForDowngrade = 3,
  });

  final SmartAttemptFn attempt;
  final SmartCandidateFn findCandidates;
  final SmartCapabilityFn? canServe;

  /// 并发安全地克隆一份编排器：共享无状态回调与配置，但每次解析的可变
  /// 状态（attempts / tried / cache / errors …）留在各自实例里，互不踩踏。
  SmartMusicResolver fork({
    int? maxAttempts,
    Duration? budget,
    int? reservedForDowngrade,
  }) => SmartMusicResolver(
    attempt: attempt,
    findCandidates: findCandidates,
    canServe: canServe,
    maxAttempts: maxAttempts ?? this.maxAttempts,
    budget: budget ?? this.budget,
    reservedForDowngrade: reservedForDowngrade ?? this.reservedForDowngrade,
  );

  /// 总尝试次数上限（不含命中缓存的秒播）。
  final int maxAttempts;

  /// 整轮总时长闸。
  final Duration budget;

  /// 跨平台/跨脚本阶段给降音质预留的次数。
  final int reservedForDowngrade;

  int _attempts = 0;
  final Set<String> _tried = <String>{};
  final Map<String, _CachedLink> _cache = <String, _CachedLink>{};
  final Stopwatch _clock = Stopwatch();
  bool _downgradeRan = false;
  bool _budgetExhausted = false;
  final List<String> _errors = <String>[];

  /// 最近一轮的失败清单（诊断用；解析失败异常里也会带摘要）。
  List<String> get lastErrors => List<String>.unmodifiable(_errors);

  /// 解析一首歌。失败抛 [SourceException]；取消抛 [SmartFailoverCancelled]。
  Future<SmartHit> resolve(SmartFailoverRequest request) async {
    _attempts = 0;
    _tried.clear();
    _cache.clear();
    _errors.clear();
    _downgradeRan = false;
    _budgetExhausted = false;
    _clock
      ..reset()
      ..start();

    final origin = request.platform;
    if (origin == null) {
      throw const SourceException(
        '这条标识不是音乐平台的，换源无从下手',
        kind: SourceErrorKind.invalidUrl,
      );
    }
    final config = request.config;
    final enabledScripts = <LxScriptRef>[
      for (final s in request.scripts)
        if (s.enabled) s,
    ];
    final primary = config.primaryScriptFor(origin, request.scripts);
    final primaryId = primary?.id;

    // 第 0 步：原平台首选脚本 + 用户首选音质。
    if (primary != null) {
      final hit = await _tryTier(
        request: request,
        origin: origin,
        originScriptId: primaryId,
        platform: origin,
        rid: request.rid,
        tier: request.wanted,
        script: primary,
        inDowngrade: false,
      );
      if (hit != null) return hit;
    } else {
      _errors.add('${origin.label} 没有已启用的音源脚本');
    }

    // 总开关关掉：首选失败即止。
    if (!config.enabled) {
      throw SourceException(_failureText(), kind: SourceErrorKind.parse);
    }

    // 严格按用户排的顺序执行已启用的策略。
    for (final strategy in config.strategyOrder) {
      if (!config.strategyEnabled(strategy)) continue;
      _checkCancel(request);
      final hit = switch (strategy) {
        FallbackStrategy.crossPlatform => await _runCrossPlatform(
          request,
          origin,
          primaryId,
          enabledScripts,
        ),
        FallbackStrategy.crossScript => await _runCrossScript(
          request,
          origin,
          primaryId,
          enabledScripts,
        ),
        FallbackStrategy.downgradeQuality => await _runDowngrade(
          request,
          origin,
          primaryId,
          enabledScripts,
        ),
      };
      if (hit != null) return hit;
    }

    // 最后一搏：前面的策略可能在预算耗尽 / 没走到降音质阶段之前，就已经
    // 由「要母带实得 320K」这类请求缓存过一条实测可播的低档直链。
    // 严格尊重总开关与降音质开关 —— QualityFallbackMode.off 一律不救，
    // 保证「只要精确档位」的用例 100% 不变。
    if (config.enabled && config.downgradeEnabled && _cache.isNotEmpty) {
      final best = _bestCachedLink(origin, primaryId);
      if (best != null) {
        return _hitOf(
          request: request,
          origin: origin,
          originScriptId: primaryId,
          platform: best.platform,
          rid: best.rid,
          tier: best.actual,
          actual: best.actual,
          script: best.script,
          url: best.url,
          reused: true,
        );
      }
    }

    throw SourceException(_failureText(), kind: SourceErrorKind.parse);
  }

  /// 从缓存里挑最好的一条可播直链：实测档位最高者优先；同档位时优先
  /// 原平台 → 首选脚本 → 第一次缓存到的（_cache 保留插入顺序）。
  _CachedLink? _bestCachedLink(MusicPlatform origin, String? primaryId) {
    _CachedLink? best;
    for (final cached in _cache.values) {
      if (best == null) {
        best = cached;
        continue;
      }
      final rankCmp = cached.actual.rank.compareTo(best.actual.rank);
      if (rankCmp > 0) {
        best = cached;
        continue;
      }
      if (rankCmp < 0) continue;
      // 同档：原平台优先。
      final platformCmp = (cached.platform == origin ? 1 : 0)
          .compareTo(best.platform == origin ? 1 : 0);
      if (platformCmp > 0) {
        best = cached;
        continue;
      }
      if (platformCmp < 0) continue;
      // 同平台：首选脚本优先。
      final scriptCmp = (cached.script.id == primaryId ? 1 : 0)
          .compareTo(best.script.id == primaryId ? 1 : 0);
      if (scriptCmp > 0) best = cached;
    }
    return best;
  }

  // ── 策略 ────────────────────────────────────────────────────────────────

  Future<SmartHit?> _runCrossScript(
    SmartFailoverRequest request,
    MusicPlatform origin,
    String? primaryId,
    List<LxScriptRef> enabledScripts,
  ) async {
    for (final script in enabledScripts) {
      if (script.id == primaryId) continue;
      final hit = await _tryTier(
        request: request,
        origin: origin,
        originScriptId: primaryId,
        platform: origin,
        rid: request.rid,
        tier: request.wanted,
        script: script,
        inDowngrade: false,
      );
      if (hit != null) return hit;
    }
    return null;
  }

  Future<SmartHit?> _runCrossPlatform(
    SmartFailoverRequest request,
    MusicPlatform origin,
    String? primaryId,
    List<LxScriptRef> enabledScripts,
  ) async {
    final platforms = <MusicPlatform>[
      for (final p in request.config.platformOrder)
        if (p != origin) p,
    ];
    if (platforms.isEmpty) return null;
    final candidates = await _candidates(request, platforms);
    if (candidates.isEmpty) {
      _errors.add('其他平台没有搜到这一首');
      return null;
    }
    // 如果降音质阶段先执行过（用户把「降音质」拖到了最前），跨平台这一轮
    // 就按已经降到过的档位一路试到底，而不是只问首选档。
    final tiers = _downgradeRan
        ? _downgradeTiers(request, origin)
        : <MusicQuality>[request.wanted];
    return _walkCandidates(
      request: request,
      origin: origin,
      primaryId: primaryId,
      enabledScripts: enabledScripts,
      candidates: candidates,
      tiers: tiers.isEmpty ? <MusicQuality>[request.wanted] : tiers,
      inDowngrade: false,
    );
  }

  /// 降音质阶段会尝试的档位（从首选档的下一档到 128K）。
  List<MusicQuality> _downgradeTiers(
    SmartFailoverRequest request,
    MusicPlatform origin,
  ) {
    final config = request.config;
    if (config.qualityMode == QualityFallbackMode.to128k) {
      return const <MusicQuality>[MusicQuality.k128];
    }
    if (config.qualityMode == QualityFallbackMode.off) {
      return const <MusicQuality>[];
    }
    return <MusicQuality>[
      for (final q in MusicQuality.ladderFor(origin, request.wanted).skip(1))
        if (MusicQuality.supports(origin, q)) q,
    ];
  }

  Future<SmartHit?> _runDowngrade(
    SmartFailoverRequest request,
    MusicPlatform origin,
    String? primaryId,
    List<LxScriptRef> enabledScripts,
  ) async {
    final config = request.config;
    if (!config.downgradeEnabled) return null;
    _downgradeRan = true;

    final List<MusicQuality> tiers;
    if (config.qualityMode == QualityFallbackMode.to128k) {
      tiers = const <MusicQuality>[MusicQuality.k128];
    } else {
      // 逐级：从首选档的下一档一路到 128K，跳过平台不支持的档位。
      final ladder = MusicQuality.ladderFor(origin, request.wanted);
      tiers = <MusicQuality>[
        for (final q in ladder.skip(1))
          if (MusicQuality.supports(origin, q)) q,
      ];
    }
    if (tiers.isEmpty) {
      _errors.add('没有更低的档位可降');
      return null;
    }

    // 原平台：首选脚本 → 其余已启用脚本（跨脚本开着时）。
    final scripts = <LxScriptRef>[
      ?request.config.primaryScriptFor(origin, request.scripts),
      if (config.crossScript)
        for (final s in enabledScripts)
          if (s.id != primaryId) s,
    ];
    for (final tier in tiers) {
      _checkCancel(request);
      for (final script in scripts) {
        final hit = await _tryTier(
          request: request,
          origin: origin,
          originScriptId: primaryId,
          platform: origin,
          rid: request.rid,
          tier: tier,
          script: script,
          inDowngrade: true,
        );
        if (hit != null) return hit;
      }
    }

    // 降音质阶段也跨平台（配置允许时）：按平台顺序 × 候选 × 已降到过的档位。
    if (config.crossPlatform) {
      final platforms = <MusicPlatform>[
        for (final p in config.platformOrder)
          if (p != origin) p,
      ];
      if (platforms.isNotEmpty) {
        final candidates = await _candidates(request, platforms);
        if (candidates.isNotEmpty) {
          final hit = await _walkCandidates(
            request: request,
            origin: origin,
            primaryId: primaryId,
            enabledScripts: enabledScripts,
            candidates: candidates,
            tiers: tiers,
            inDowngrade: true,
          );
          if (hit != null) return hit;
        }
      }
    }
    return null;
  }

  /// 按「先同名同艺术家、再同名其他艺术家；同级按平台顺序」遍历候选。
  Future<SmartHit?> _walkCandidates({
    required SmartFailoverRequest request,
    required MusicPlatform origin,
    required String? primaryId,
    required List<LxScriptRef> enabledScripts,
    required List<SmartCandidate> candidates,
    required List<MusicQuality> tiers,
    required bool inDowngrade,
  }) async {
    final platforms = request.config.platformOrder;
    for (final sameArtist in const <bool>[true, false]) {
      for (final platform in platforms) {
        if (platform == origin) continue;
        final candidate = _candidateFor(candidates, platform, sameArtist);
        if (candidate == null) continue;
        final scripts = <LxScriptRef>[
          ?request.config.primaryScriptFor(platform, request.scripts),
          if (request.config.crossScript)
            for (final s in enabledScripts)
              if (s.id !=
                  request.config
                      .primaryScriptFor(platform, request.scripts)
                      ?.id)
                s,
        ];
        for (final tier in tiers) {
          if (!MusicQuality.supports(platform, tier)) continue;
          for (final script in scripts) {
            final hit = await _tryTier(
              request: request,
              origin: origin,
              originScriptId: primaryId,
              platform: platform,
              rid: candidate.rid,
              tier: tier,
              script: script,
              inDowngrade: inDowngrade,
            );
            if (hit != null) return hit;
          }
        }
      }
    }
    return null;
  }

  static SmartCandidate? _candidateFor(
    List<SmartCandidate> all,
    MusicPlatform platform,
    bool sameArtist,
  ) {
    for (final c in all) {
      if (c.platform == platform && c.sameArtist == sameArtist) return c;
    }
    return null;
  }

  Future<List<SmartCandidate>> _candidates(
    SmartFailoverRequest request,
    List<MusicPlatform> platforms,
  ) async {
    _checkCancel(request);
    try {
      final got = await findCandidates(
        title: request.title,
        artist: request.artist,
        homeRid: request.rid,
        seconds: request.seconds,
        platforms: platforms,
        isCancelled: () => _cancelled(request),
      );
      _checkCancel(request);
      return got;
    } on Object catch (error) {
      if (_cancelled(request)) throw const SmartFailoverCancelled();
      _errors.add('跨平台搜索失败：$error');
      return const <SmartCandidate>[];
    }
  }

  // ── 单点尝试 / 预算 ─────────────────────────────────────────────────────

  Future<SmartHit?> _tryTier({
    required SmartFailoverRequest request,
    required MusicPlatform origin,
    required String? originScriptId,
    required MusicPlatform platform,
    required String rid,
    required MusicQuality tier,
    required LxScriptRef script,
    required bool inDowngrade,
  }) async {
    _checkCancel(request);
    final key = _key(platform, script.id, tier);

    // ① 之前「要母带回 FLAC」时暂存的实测档位直链：零请求秒播。
    final cached = _cache[key];
    if (cached != null) {
      if (cached.actual.rank >= tier.rank) {
        return _hitOf(
          request: request,
          origin: origin,
          originScriptId: originScriptId,
          platform: platform,
          rid: rid,
          tier: tier,
          actual: cached.actual,
          script: script,
          url: cached.url,
          reused: true,
        );
      }
      // 缓存的是更低档：留在那儿给「降音质」用，这一档继续往下试。
    }

    if (_tried.contains(key)) return null;

    // ② 脚本自己声明拿不到这一档：跳过，不花预算也不发请求。
    final cap = canServe;
    if (cap != null && !cap(script.id, platform, tier)) {
      _errors.add('${script.name} 不支持 ${platform.label} ${tier.label}');
      return null;
    }

    if (!_canSpend(inDowngrade)) {
      _budgetExhausted = true;
      return null;
    }
    _tried.add(key);
    _attempts++;

    SmartLinkOutcome outcome;
    try {
      outcome = await attempt(
        platform: platform,
        rid: rid,
        tier: tier,
        scriptId: script.id,
        scriptName: script.name,
      );
    } on Object catch (error) {
      if (_cancelled(request)) throw const SmartFailoverCancelled();
      outcome = SmartLinkOutcome.failed('$error');
    }
    _checkCancel(request);
    if (outcome.cancelled) throw const SmartFailoverCancelled();

    if (!outcome.playable) {
      _errors.add(
        '${platform.label}/${script.name} ${tier.label}: '
        '${outcome.error ?? '没有直链'}',
      );
      return null;
    }

    final actual = outcome.actual ?? tier;
    // ③ 实测流即使档位不符，只要真的可播就先按实测档位存起来。
    _cache[_key(platform, script.id, actual)] = _CachedLink(
      outcome.url!,
      actual,
      platform,
      rid,
      script,
    );

    if (actual.rank < tier.rank) {
      // 只标记「这个 (脚本, 档位) 没命中」，绝不拉黑整个平台/脚本：
      // 同一条脚本的 320K/128K 仍然是好的，其他脚本也不受影响。
      _errors.add(
        '${platform.label}/${script.name} 要 ${tier.label} '
        '实得 ${actual.label}（可播，已缓存给降音质）',
      );
      return null;
    }

    return _hitOf(
      request: request,
      origin: origin,
      originScriptId: originScriptId,
      platform: platform,
      rid: rid,
      tier: tier,
      actual: actual,
      script: script,
      url: outcome.url!,
      reused: false,
    );
  }

  SmartHit _hitOf({
    required SmartFailoverRequest request,
    required MusicPlatform origin,
    required String? originScriptId,
    required MusicPlatform platform,
    required String rid,
    required MusicQuality tier,
    required MusicQuality actual,
    required LxScriptRef script,
    required String url,
    required bool reused,
  }) {
    final switchedPlatform = platform != origin;
    final switchedScript = !switchedPlatform && script.id != originScriptId;
    return SmartHit(
      url: url,
      platform: platform,
      rid: rid,
      requestedTier: tier,
      actualTier: actual,
      script: script,
      originPlatform: origin,
      originScriptId: originScriptId,
      qualityDowngraded: actual.rank < request.wanted.rank,
      switchedPlatform: switchedPlatform,
      switchedScript: switchedScript,
      reusedCache: reused,
      attempts: _attempts,
    );
  }

  bool _canSpend(bool inDowngrade) {
    if (_clock.elapsed > budget) return false;
    // 降音质阶段不受「尝试次数」限制：它受策略图保护，必须能一路走到 320K /
    // 128K。否则前面跨平台多花几次，用户就永远听不到最低档 —— 那正是旧的
    // 8 次预算死锁。这里只保留时长闸，防止单条链路无限拖。
    if (inDowngrade) return true;
    final reserve = reservedForDowngrade;
    return _attempts < maxAttempts - reserve;
  }

  bool _cancelled(SmartFailoverRequest request) =>
      request.isCancelled?.call() ?? false;

  void _checkCancel(SmartFailoverRequest request) {
    if (_cancelled(request)) throw const SmartFailoverCancelled();
  }

  static String _key(MusicPlatform p, String scriptId, MusicQuality tier) =>
      '${p.id}|$scriptId|${tier.id}';

  String _failureText() {
    final head = _budgetExhausted
        ? '智能换源预算用完（$maxAttempts 次）'
        : '智能换源也没拿到';
    if (_errors.isEmpty) return '$head：没有可试的候选';
    final brief = _errors.length <= 6
        ? _errors.join('；')
        : '${_errors.take(6).join('；')}…（共 ${_errors.length} 条）';
    return '$head：$brief';
  }
}

final class _CachedLink {
  const _CachedLink(this.url, this.actual, this.platform, this.rid, this.script);
  final String url;
  final MusicQuality actual;
  final MusicPlatform platform;
  final String rid;
  final LxScriptRef script;
}

/// 档位的人话（轻提示用）。与音质表同一套口径。
String qualityToastLabel(MusicQuality q) => switch (q) {
  MusicQuality.master => '母带 Master',
  MusicQuality.hires => 'Hi-Res',
  MusicQuality.flac24bit => '24Bit',
  MusicQuality.atmos => '全景声',
  MusicQuality.flac => '无损 FLAC',
  MusicQuality.k320 => '极高 320K',
  MusicQuality.k128 => '标准 128K',
};

/// 平台名（轻提示 / 设置行用）：酷狗补全成「酷狗音乐」，与 UI 清单一致。
String smartPlatformLabel(MusicPlatform p) =>
    p == MusicPlatform.kugou ? '酷狗音乐' : p.label;

/// 把 [item] 上移/下移一格；边界原样返回。UI 的 ↑↓ 与配置的 moveXxx 共用。
List<T> moveByOne<T>(List<T> list, int index, int delta) {
  if (index < 0 || index >= list.length) return list;
  final to = index + delta;
  if (to < 0 || to >= list.length) return list;
  final next = <T>[...list];
  final item = next.removeAt(index);
  next.insert(to, item);
  return next;
}
