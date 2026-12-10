import 'dart:async';
import 'dart:io';

import 'bili.dart';
import 'lx_sandbox.dart';
import 'lx_script.dart';
import 'music_kugou.dart';
import 'music_kuwo.dart';
import 'music_netease.dart';
import 'music_platform.dart';
import 'music_qq.dart';
import 'music_quality.dart';
import 'source.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// LX 社区脚本挂到调度器上的那一层。
///
/// 分工：
///   - [LxSandbox] 负责「一条脚本跑起来、把直链要出来」；
///   - [LxSourceHub] 负责「哪条脚本先试、档位怎么退、错误怎么翻译成调度器
///     认得的种类」。
///
/// 为什么是「每个平台一条链路」而不是「每条脚本一条链路」：
/// [SourceRouter] 的 specs 在构造时就定死，而脚本是用户在设置页随时导入/删除
/// 的。若一条脚本一条链路，导入新脚本就得重建路由器 —— 而播放器、下载器都
/// 攥着同一个实例（重建等于三份缓存三份权重，见 main.dart 的注释）。按平台
/// 聚合之后，specs 固定三条，脚本表变了只影响这三条内部怎么轮。
///
/// 代价是权重按平台记、不按脚本记：一条脚本坏、另一条好，这一组仍然算成功。
/// 可以接受 —— 组内本来就逐条试，坏的那条每次先失败再被跳过，用户看到的
/// 结果（歌能放）是对的。
/// ─────────────────────────────────────────────────────────────────────────────

/// LX 平台代号 → GT 的音乐平台。LX 还有 git / local，那两个不是曲库平台，
/// 不接。
///
/// kw / mg 是 2026-11-06 补的：脚本侧一共 12 份，11 份声明 kw、10 份声明 mg
/// （实测见 docs/audio-sources.md）。此前只接 wy/tx/kg，于是酷我的歌被听书那
/// 七条链路抢走（只能拿 128K），咪咕的歌干脆没人接 —— 脚本明明会，GT 不问。
/// 接进来之后，同一份脚本按曲目来源分别问 kw / mg / wy / tx / kg，这才是
/// 「脚本内部的多源」在 GT 这边的落点。
///
/// mg 目前还不会有歌走过来（咪咕侧只有检索行，没有可播曲目），这条 spec 先
/// 接上，等咪咕链路补齐自动生效。
const Map<String, MusicPlatform> kLxPlatforms = <String, MusicPlatform>{
  'wy': MusicPlatform.netease,
  'tx': MusicPlatform.qq,
  'kg': MusicPlatform.kugou,
  'kw': MusicPlatform.kuwo,
  'mg': MusicPlatform.migu,
};

/// LX B 站音源代号。B 站不在 [MusicPlatform] 音乐曲库枚举里，但同样作为
/// 一条完整的 LX 调度链路（`lx-bili`）接进 [SourceRouter]：默认优先于内置
/// `bili.playurl`，没有支持 `bili` 的脚本或取链失败时自动回落原生兜底。
const String kLxBiliSource = 'bili';

/// LX B 站音源允许请求的音质档位（低 → 高，与 `lx-preload.js` 白名单一致）。
const List<MusicQuality> kLxBiliTiers = <MusicQuality>[
  MusicQuality.k128,
  MusicQuality.k320,
  MusicQuality.flac,
  MusicQuality.flac24bit,
  MusicQuality.hires,
];

/// 所有接入 GT 调度器的 LX 音源代号 → 展示名（五家音乐平台 + B 站）。
const Map<String, String> kLxSourceLabels = <String, String>{
  'wy': '网易云',
  'tx': 'QQ音乐',
  'kg': '酷狗',
  'kw': '酷我音乐',
  'mg': '咪咕音乐',
  kLxBiliSource: 'B站',
};

/// 一条脚本挂了之后安静多久。比 [SourceRouter.networkCooldown] 长：
/// 初始化失败通常是脚本本身写坏了，二十秒重试一次纯属浪费。
const Duration kLxScriptCooldown = Duration(minutes: 2);

/// 一条脚本的试跑结果（见 [LxSourceHub.probe]）。
///
/// 「试跑」= 起沙箱、等它上报能力表，但不要直链。导入之后立刻跑一次，用户就能
/// 在行上看到「这条脚本到底能给到哪一档」，而不是等播到某首歌才发现它不支持。
final class LxScriptProbe {
  const LxScriptProbe.ready(this.capabilities) : error = null;

  const LxScriptProbe.broken(this.error)
    : capabilities = const <String, LxSourceCapability>{};

  /// 脚本自报的能力表（LX 平台代号 → 能力）。失败时是空表。
  final Map<String, LxSourceCapability> capabilities;

  /// 跑不起来的原因（成功时为 null）。
  final String? error;

  bool get isReady => error == null;

  /// 一行话，写进脚本行的副标题：它在这个 App 里实际能给到哪些平台、哪一档。
  ///
  /// 只报这个 App 会去要的档：脚本声明的 atmos / atmos_plus 是 LX 侧才认的音质，
  /// GT 的档位表里没有，写出来只会让人以为自己能听全景声。
  String get summary {
    final why = error;
    if (why != null) return '跑不起来：${_oneLine(why)}';
    if (capabilities.isEmpty) return '没声明任何平台';
    final parts = <String>[];
    for (final entry in kLxPlatforms.entries) {
      final cap = capabilities[entry.key];
      if (cap == null || !cap.canMusicUrl) continue;
      final served = <MusicQuality>[
        for (final tier in MusicQuality.tiersOf(entry.value).reversed)
          if (cap.qualitys.contains(tier.id)) tier,
      ];
      if (served.isNotEmpty) {
        parts.add('${entry.key} 最高 ${served.first.label}');
      } else if (cap.qualitys.isNotEmpty) {
        parts.add('${entry.key} 只报 ${cap.qualitys.join('/')}');
      } else {
        parts.add('${entry.key} 不报档位');
      }
    }
    final biliCap = capabilities[kLxBiliSource];
    if (biliCap != null && biliCap.canMusicUrl) {
      final served = <MusicQuality>[
        for (final tier in kLxBiliTiers.reversed)
          if (biliCap.qualitys.contains(tier.id)) tier,
      ];
      if (served.isNotEmpty) {
        parts.add('$kLxBiliSource 最高 ${served.first.label}');
      } else if (biliCap.qualitys.isNotEmpty) {
        parts.add('$kLxBiliSource 只报 ${biliCap.qualitys.join('/')}');
      } else {
        parts.add('$kLxBiliSource 不报档位');
      }
    }
    if (parts.isNotEmpty) return parts.join(' · ');
    final declared = <String>[
      for (final entry in capabilities.entries)
        if (entry.value.canMusicUrl) entry.key,
    ];
    if (declared.isEmpty) return '没声明取链动作';
    return '声明的 ${declared.join('/')} 本 App 没有对应平台';
  }

  /// 引擎抛回来的错误常带着几十行 JS 调用栈（fish_music 那类脚本一炸就是
  /// 两百多行）。行副标题只有一行高，整段贴上去会把整个列表挤成一堵墙，
  /// 所以只留第一行，再按 80 字截断 —— 完整原因仍然在容器（[LxSourceHub]）
  /// 的 errorOf 里，需要看细节的地方还能拿到。
  static String _oneLine(String raw) {
    final first = raw.split('\n').first.trim();
    final text = first.isEmpty ? raw.trim() : first;
    return text.length <= 80 ? text : '${text.substring(0, 80)}…';
  }
}

/// 「测试音源」里一条脚本的一次试取结果。
///
/// 与 [LxScriptProbe] 的分工：probe 只回答「这条脚本声明能干什么」，不发歌；
/// 这里拿一首具体的歌问它要直链，答的是「现在能不能给、给了哪一档、花了多久」。
final class LxScriptTest {
  const LxScriptTest.ok({
    required String this.url,
    required this.served,
    required this.elapsed,
    this.bytes,
    this.format,
    this.mismatch,
  }) : error = null;

  const LxScriptTest.failed(this.error, this.elapsed)
    : url = null,
      served = null,
      bytes = null,
      format = null,
      mismatch = null;

  /// 拿到的直链。失败时为 null。
  final String? url;

  /// 宿主按脚本回报的 data.type 折算出来的档位（认不出就回请求档）。
  final MusicQuality? served;

  /// 失败原因（一行）。成功时为 null。
  final String? error;

  final Duration elapsed;

  /// 直链的真实体积（探测不到为 null）。
  final int? bytes;

  /// 回包容器（flac / mp3 / m4a），认不出为 null。
  final String? format;

  /// 「要的档位和回包实际内容不一致」或「体积小得不像一首歌」的说明；
  /// 一致、或回包认不出（探测失败）时为 null。
  final String? mismatch;

  /// 只有拿到链、而且回包内容配得上请求的档位，才算这条脚本现在能用。
  /// 以前只看「有没有 url」——于是「要 flac 回 1.6MB AAC」的脚本也会打勾。
  bool get ok => url != null && url!.isNotEmpty && mismatch == null;
}

/// 单条脚本、单个档位的一次独立解析结果（供智能换源逐点调用）。
///
/// 与 [LxScriptTest] 的区别：那个是设置页的「测试音源」，会写健康表；这个
/// **不写任何全局状态**，也不写失败冷却 —— 母带档位不符只说明这一档没命中，
/// 绝不连坐同平台的其他脚本或低档位。
final class LxScriptAsk {
  const LxScriptAsk({
    required this.url,
    required this.served,
    required this.measured,
    required this.bytes,
    required this.format,
    required this.mismatch,
    required this.error,
    required this.cancelled,
    required this.unsupported,
    required this.ms,
  });

  /// 拿到直链（失败 / 不支持时为 null）。
  final String? url;

  /// 脚本自报的档位。
  final MusicQuality? served;

  /// 宿主按回包实测出来的档位（探不到时回请求档）。
  final MusicQuality? measured;

  final int? bytes;
  final String? format;

  /// 档位不符的说明；相符 / 认不出回包时为 null。
  final String? mismatch;

  final String? error;

  /// 用户切歌导致放弃。
  final bool cancelled;

  /// 脚本声明不支持这一档（没有发请求）。
  final bool unsupported;

  final int ms;

  bool get playable => (url ?? '').isNotEmpty;

  bool get ok => playable && mismatch == null;
}

/// 一条脚本的「检查更新」结论：有没有新版本、从哪儿下。
final class LxScriptUpdate {
  const LxScriptUpdate({
    required this.script,
    this.updateUrl,
    this.log,
    this.error,
  });

  final LxScript script;

  /// 新脚本的下载地址（脚本 checkUpdate 给的）；没有更新时为 null。
  final String? updateUrl;

  /// 脚本给的更新提示文案（可能是"版本: v27"之类）。
  final String? log;

  /// 检查失败的原因（成功时为 null）。
  final String? error;

  bool get hasUpdate =>
      error == null && updateUrl != null && updateUrl!.isNotEmpty;
}

/// 把 LX 脚本变成三条可调度的链路。
final class LxSourceHub {
  LxSourceHub({
    List<LxScript> scripts = const <LxScript>[],
    LxEngineFactory? engineFactory,
    this.fetch,
    this.preload,
    this.mediaProbe,
    this.attemptTimeout = const Duration(seconds: 10),
    this.backgroundAttemptTimeout = const Duration(seconds: 18),
    this.hedgeDelay = const Duration(milliseconds: 180),
    this.maxRaceConcurrency = 3,
  }) : _scripts = List<LxScript>.of(scripts),
       _engineFactory = engineFactory ?? QuickJsLxEngine.create;

  /// 单条脚本、单个档位最多等多久。比沙箱默认的 15s 短：调度器是「试错式」
  /// 的，一条链路慢到 15s 还不如立刻换下一条。
  final Duration attemptTimeout;

  /// 后台息屏冷握手/代理往返更慢：调用方把这条预算传给 [askScript] 的 timeout。
  final Duration backgroundAttemptTimeout;

  /// 对冲延迟：首个尝试在此时长内没完成才启动下一个脚本。
  /// 脚本在微任务里秒回时后一个根本不会被调用（保留单测调用次数契约）。
  final Duration hedgeDelay;

  /// 同一档位最多同时跑几条脚本（含首个立即启动的）。
  final int maxRaceConcurrency;

  final LxEngineFactory _engineFactory;

  /// 脚本要的 HTTP 从哪儿出。null = 用 dart:io 的默认实现（单测注入假的）。
  final LxFetcher? fetch;

  /// 预载脚本原文。null = 从 assets 里读（单测注入占位串，省掉真文件 IO）。
  final String? preload;

  /// 测试注入：直接给「这条直链的回包是什么」。null = 真去探前 16KB。
  final Future<MediaProbe?> Function(String url)? mediaProbe;

  List<LxScript> _scripts;

  /// 脚本 id → 跑起来的沙箱。惰性创建：没人放歌就不该有 QuickJS 堆。
  final Map<String, Future<LxSandbox>> _sandboxes =
      <String, Future<LxSandbox>>{};

  /// 脚本 id → 它自报的能力表（init 之后才有）。缺 = 还没跑起来过。
  final Map<String, Map<String, LxSourceCapability>> _known =
      <String, Map<String, LxSourceCapability>>{};

  /// 脚本 id → 冷却到什么时候（只在失败后用）。
  final Map<String, DateTime> _badUntil = <String, DateTime>{};

  /// 平台 → 上一次真正给出直链的脚本 id。下一首同平台先问它，
  /// 不再从 12 条脚本从头扫一遍。
  final Map<String, String> _lastGood = <String, String>{};

  /// 脚本 id → 最后一次错误（设置页排错用）。
  final Map<String, String> _lastError = <String, String>{};

  /// 脚本 id → 最近一次「测试音源」的完整结论（含回包体积/容器/档位不符）。
  /// 播放路径上的真失败不写这里 —— 这里是「试过一首歌」的证据，不是统计。
  final Map<String, LxScriptTest> _health = <String, LxScriptTest>{};

  /// `(scriptId, lxSource)` → 成功 RTT 的 EWMA（毫秒）与连续失败次数。
  /// 只影响排序，不改变用户显式顺序的稳定性：没见过的脚本一律保持原序。
  final Map<String, double> _ewmaMs = <String, double>{};
  final Map<String, int> _failStreak = <String, int>{};

  static String _perfKey(String scriptId, String lxSource) =>
      '$scriptId\u0000$lxSource';

  bool _disposed = false;

  /// 当前脚本表（含关掉的）。设置页读它画列表。
  List<LxScript> get scripts => List<LxScript>.unmodifiable(_scripts);

  /// 已经跑起来过的脚本 id → 它自报的能力表。设置页拿它把「上次试跑的结果」
  /// 捡回来，不必为了显示一句话再起一遍沙箱。
  Map<String, Map<String, LxSourceCapability>> get known =>
      <String, Map<String, LxSourceCapability>>{
        for (final entry in _known.entries)
          entry.key: Map<String, LxSourceCapability>.unmodifiable(entry.value),
      };

  /// 已启用的脚本，**严格按用户设置里的顺序**。
  ///
  /// 以前这里硬编码把 ikun / 聆澜提到最前（`_primary`）。那等于把用户的
  /// 排序当成建议：他在设置页把某条脚本拖到第一，播放路径却仍然先跑别的。
  /// 现在顺序 100% 由 `state.lxScripts` 决定（用户明示优先），停用的只过滤、
  /// 不重排。
  List<LxScript> get _enabled => <LxScript>[
    for (final s in _scripts)
      if (s.enabled) s,
  ];

  /// 设置页 / 智能换源用的只读视图：全部脚本（含停用），保持用户顺序。
  List<LxScript> get enabledScripts =>
      List<LxScript>.unmodifiable(_enabled);

  /// 按 id 取脚本（含停用的）。找不到返回 null。
  LxScript? scriptById(String id) {
    for (final s in _scripts) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 某个平台对应的 LX 平台代号（`wy` / `tx` / `kg` / `kw` / `mg`）。
  static String? lxCodeOf(MusicPlatform platform) {
    for (final entry in kLxPlatforms.entries) {
      if (entry.value == platform) return entry.key;
    }
    return null;
  }

  /// 某个平台对应的链路（`lx-tx` 这种）。智能换源用它构造 [Resolved]。
  SourceSpec? specForPlatform(MusicPlatform platform) {
    final code = lxCodeOf(platform);
    if (code == null) return null;
    for (final s in specs) {
      if (s.id == '$kLxSpecPrefix$code') return s;
    }
    return null;
  }

  /// 这条脚本在这个平台、这一档上**值不值得发请求**。
  ///
  /// 三态：还没跑起来过（未知）→ 给机会；已声明支持 → true；已声明不支持 /
  /// 停用 / 冷却中 → false。智能换源据此零成本跳过不支持的档位，把预算留给
  /// 320K / 128K。
  bool canScriptServe(
    String scriptId,
    MusicPlatform platform,
    MusicQuality tier,
  ) {
    final lxSource = lxCodeOf(platform);
    if (lxSource == null) return false;
    final script = scriptById(scriptId);
    if (script == null || !script.enabled) return false;
    return _maybeSupports(script, lxSource, tier);
  }

  /// 单条脚本、单个档位独立解析一次（智能换源的核心探针）。
  ///
  /// 与 [musicUrl] 的分工：**不换脚本、不套档位阶梯、不写 `_lastGood`**，
  /// 只回答「这条脚本、这一档、这首歌，现在给不给」，并把「档位不符但确实
  /// 可播」如实报回来（调用方可以按实测档位暂存，降音质时秒播）。
  Future<LxScriptAsk> askScript({
    required LxScript script,
    required MusicPlatform platform,
    required String rid,
    required MusicQuality tier,
    String? name,
    String? singer,
    int? seconds,
    bool Function()? isCancelled,
    Duration? timeout,
  }) async {
    final lxSource = lxCodeOf(platform);
    final info = lxSource == null
        ? null
        : _infoOf(
            lxSource,
            rid,
            name: name,
            singer: singer,
            seconds: seconds,
          );
    if (lxSource == null || info == null) {
      return LxScriptAsk(
        url: null,
        served: null,
        measured: null,
        bytes: null,
        format: null,
        mismatch: null,
        error: '不是 $lxSource 的曲目标识：$rid',
        cancelled: false,
        unsupported: false,
        ms: 0,
      );
    }
    if (_disposed) {
      return LxScriptAsk(
        url: null,
        served: null,
        measured: null,
        bytes: null,
        format: null,
        mismatch: null,
        error: 'LX 音源已释放',
        cancelled: false,
        unsupported: false,
        ms: 0,
      );
    }
    // 脚本自己声明拿不到这一档：直接说清，不发请求、不写任何状态。
    if (!_maybeSupports(script, lxSource, tier)) {
      return LxScriptAsk(
        url: null,
        served: null,
        measured: null,
        bytes: null,
        format: null,
        mismatch: null,
        error: '${script.name} 不支持 ${platform.label} ${tier.label}',
        cancelled: false,
        unsupported: true,
        ms: 0,
      );
    }

    final watch = Stopwatch()..start();
    try {
      if (isCancelled?.call() ?? false) {
        return _cancelledAsk(watch.elapsed);
      }
      final got = await _ask(
        script,
        lxSource: lxSource,
        tier: tier,
        info: info,
        timeout: timeout,
      );
      if (isCancelled?.call() ?? false) {
        return _cancelledAsk(watch.elapsed);
      }
      final background = timeout != null && timeout > attemptTimeout;
      final client = HttpClient()
        ..connectionTimeout =
            background ? const Duration(seconds: 6) : const Duration(seconds: 5);
      int? bytes;
      String? format;
      MediaProbe? probe;
      try {
        probe = mediaProbe != null
            ? await mediaProbe!(got.url)
            : await SourceRouter.probeMedia(
                client,
                got.url,
                timeout:
                    background
                        ? const Duration(seconds: 6)
                        : const Duration(seconds: 4),
              );
        bytes = probe?.bytes;
        format = probe?.format;
      } finally {
        client.close(force: true);
      }
      if (isCancelled?.call() ?? false) {
        return _cancelledAsk(watch.elapsed);
      }
      watch.stop();
      final served = _served(platform, got.type, tier);
      // 以回包实测为准；探不到才退回脚本自报/请求档（放行优先）。
      final measured = probe == null
          ? served
          : measuredQualityOf(probe, served);
      final mismatch = probe == null
          ? null
          : describeTierMismatch(tier, probe);
      return LxScriptAsk(
        url: got.url,
        served: served,
        measured: measured,
        bytes: bytes,
        format: format,
        mismatch: mismatch,
        error: null,
        cancelled: false,
        unsupported: false,
        ms: watch.elapsedMilliseconds,
      );
    } on Object catch (error) {
      watch.stop();
      final why = error is SourceException ? error.message : '$error';
      if (isCancelled?.call() ?? false) {
        return _cancelledAsk(watch.elapsed);
      }
      return LxScriptAsk(
        url: null,
        served: null,
        measured: null,
        bytes: null,
        format: null,
        mismatch: null,
        error: _plainError(why),
        cancelled: false,
        unsupported: false,
        ms: watch.elapsedMilliseconds,
      );
    }
  }

  static LxScriptAsk _cancelledAsk(Duration elapsed) => LxScriptAsk(
    url: null,
    served: null,
    measured: null,
    bytes: null,
    format: null,
    mismatch: null,
    error: null,
    cancelled: true,
    unsupported: false,
    ms: elapsed.inMilliseconds,
  );

  /// 换一份脚本表。被删掉或内容变了的脚本，沙箱当场释放 —— 否则用户以为
  /// 换成了新版，跑的还是老代码。
  void setScripts(List<LxScript> next) {
    final before = <String, String>{for (final s in _scripts) s.id: s.raw};
    final after = <String, String>{for (final s in next) s.id: s.raw};
    for (final entry in before.entries) {
      // 内容变了或被移出列表：沙箱当场释放；只改 enabled 保留既有沙箱，
      // 避免用户在设置页来回开关时反复冷启 QuickJS（原测试契约）。
      if (after[entry.key] != null && after[entry.key] == entry.value) continue;
      _drop(entry.key);
    }
    // 自适应排序的权重只属于仍保留且 raw 未变的脚本。被移除或内容换过的
    // 脚本，它的历史延迟/失败数据不再代表新代码，连同旧沙箱一起丢弃。
    for (final key in {..._ewmaMs.keys, ..._failStreak.keys}) {
      final id = key.split('\u0000').first;
      if (after[id] == before[id]) continue; // id 和 raw 都没变 → 保留学到的权重
      _ewmaMs.remove(key);
      _failStreak.remove(key);
    }
    // 关掉的脚本同样释放沙箱，没理由留着 QuickJS 堆直到 App 退出。
    // 但用户频繁关/开同一条脚本时会反复冷启（原测试契约是「只改开关不重开」），
    // 所以只释放「被移出列表」的；禁用状态由 _enabled 过滤，不占播放路径。
    // 顺序是用户的明示指令；重排后旧的主用缓存不该继续压过新顺序。
    final reordered = before.keys.length == next.length &&
        before.keys.toList().where((id) => after.containsKey(id)).toList() !=
            next.map((s) => s.id).toList();
    if (reordered) _lastGood.clear();
    _scripts = List<LxScript>.of(next);
  }

  /// 各平台 LX 链路（五家音乐平台 + B 站）。id 不含脚本身份（脚本表会变），
  /// 所以权重按平台累积。
  late final List<SourceSpec> specs = <SourceSpec>[
    for (final entry in kLxPlatforms.entries) _specFor(entry.key, entry.value),
    _specForBili(),
  ];

  SourceSpec _specForBili() => SourceSpec(
    id: '$kLxSpecPrefix$kLxBiliSource',
    platform: '哔哩哔哩',
    name: '扩展音源',
    desc: 'LX 音源脚本（B站，取不到回落官方 DASH 音轨）',
    // 与其它 LX 链路保持一致：scriptsFirst=true 时优先于内置 bili.playurl；
    // 没有启用支持 bili 的脚本时 accepts 返回 false 直接跳过，失败自动回落原兜底。
    priority: 10,
    seed: 20,
    accepts: (rid) => _parseBiliRid(rid) != null && declares(kLxBiliSource),
    // B 站 CDN 的 .m4s 直链按网页身份校验，须附带 Referer + 桌面 UA 防 403。
    headers: BiliEndpoints.playHeaders,
    // 与原生 bili.playurl 一致：B 站音轨没有 181KB 评书试听片，短视频音轨
    // 也可能小于 1.5MB，避免被听书体积门槛误杀。
    trustedMaster: true,
    fetch: (rid) async {
      final got = await musicUrl(lxSource: kLxBiliSource, rid: rid);
      return got.url;
    },
    fetchQuality: (rid, quality) =>
        musicUrl(lxSource: kLxBiliSource, rid: rid, quality: quality),
    fetchExact: (rid, quality) => musicUrl(
      lxSource: kLxBiliSource,
      rid: rid,
      quality: quality,
      exact: true,
    ),
  );

  SourceSpec _specFor(String lxSource, MusicPlatform platform) => SourceSpec(
    id: '$kLxSpecPrefix$lxSource',
    platform: platform.label,
    name: '扩展音源',
    desc: 'LX 音源脚本（用户导入，逐条试）',
    // 用户亲手导入并启用的脚本，明示优先级压过学习出来的权重，
    // 理由见 SourceSpec.priority。
    priority: 10,
    seed: 20,
    accepts: (rid) => rid.startsWith(platform.ridPrefix) && declares(lxSource),
    fetch: (rid) async {
      final got = await musicUrl(lxSource: lxSource, rid: rid);
      return got.url;
    },
    fetchQuality: (rid, quality) =>
        musicUrl(lxSource: lxSource, rid: rid, quality: quality),
    // 只要这一档（跨平台换源用，见 SourceSpec.fetchExact）。
    fetchExact: (rid, quality) =>
        musicUrl(lxSource: lxSource, rid: rid, quality: quality, exact: true),
  );

  /// 有没有「还愿意干这个平台」的脚本。
  ///
  /// 三态：还没跑起来过（不知道）→ 给它机会；跑起来了且声明了 → true；
  /// 跑起来了但没声明，或正处在失败冷却里 → 那个脚本不算。全部脚本都不算
  /// 就返回 false，[SourceSpec.accepts] 会把这条链路整个跳过 —— 不跳过的
  /// 话，每首 qq 歌都要白花一次「脚本不支持 tx」的往返，还要在权重里记一笔。
  bool declares(String lxSource) {
    final list = _enabled;
    if (list.isEmpty) return false;
    final now = DateTime.now();
    for (final script in list) {
      final until = _badUntil[script.id];
      if (until != null && until.isAfter(now)) continue;
      final caps = _known[script.id];
      if (caps == null) return true;
      if (caps[lxSource]?.canMusicUrl == true) return true;
    }
    return false;
  }

  /// 按历史表现给脚本排序（稳定的：同分项保持输入原序）。
  ///
  /// 顺序规则：
  ///   1. 不在 `_badUntil` 冷却里的优先；
  ///   2. 连续失败次数少的优先；
  ///   3. 同一 lxSource 上次给出直链的优先；
  ///   4. 有 EWMA 的按快到慢排；
  ///   5. 都没见过的保持原序 —— 单测里脚本调用顺序 100% 可预测。
  List<T> rankForSource<T>(
    String lxSource,
    Iterable<T> items,
    String Function(T) idOf,
  ) {
    final now = DateTime.now();
    final goodId = _lastGood[lxSource];
    final ordered = items.toList();
    // List.sort 在 Dart 里稳定（TimSort），同分项自然保留用户原序。
    final score = <T, (int, int, int, double, int)>{};
    var index = 0;
    for (final item in items) {
      final id = idOf(item);
      final until = _badUntil[id];
      score[item] = (
        until != null && until.isAfter(now) ? 1 : 0,
        _failStreak[_perfKey(id, lxSource)] ?? 0,
        id == goodId ? 0 : 1,
        _ewmaMs[_perfKey(id, lxSource)] ?? 0,
        index++,
      );
    }
    ordered.sort((a, b) {
      final x = score[a]!;
      final y = score[b]!;
      final c = x.$1.compareTo(y.$1);
      if (c != 0) return c;
      final f = x.$2.compareTo(y.$2);
      if (f != 0) return f;
      final g = x.$3.compareTo(y.$3);
      if (g != 0) return g;
      final e = x.$4.compareTo(y.$4);
      if (e != 0) return e;
      return x.$5.compareTo(y.$5);
    });
    return ordered;
  }

  /// 取直链。[quality] 为 null = 按该平台最高档要（播放器不给档位时）。
  ///
  /// 退档顺序是「档位优先」：先问遍所有脚本要母带，全都不给才问 flac。
  /// 反过来（脚本优先）会在一条只支持 128k 的脚本上直接交出 128k，
  /// 而用户选的是无损 —— 那是错的。
  Future<SourceLink> musicUrl({
    required String lxSource,
    required String rid,
    MusicQuality? quality,
    bool exact = false,
    bool Function()? isCancelled,
  }) async {
    if (_disposed) {
      throw const SourceException('LX 音源已释放', kind: SourceErrorKind.network);
    }
    if (isCancelled?.call() ?? false) {
      throw const SourceException('已取消', kind: SourceErrorKind.network);
    }
    final platform = kLxPlatforms[lxSource];
    final isBili = lxSource == kLxBiliSource;
    if (platform == null && !isBili) {
      throw SourceException('LX 平台 $lxSource 没有对应的 GT 平台');
    }
    final info = _infoOf(lxSource, rid);
    if (info == null) {
      throw SourceException(
        '不是 $lxSource 的曲目标识：$rid',
        kind: SourceErrorKind.invalidUrl,
      );
    }
    // 没带档位（老调用方 / 听书式入口 / B站）也要走完整降级阶梯：只问最高档会让
    // 只支持 128K 的脚本一开口就失败，明明能播的歌却报「没有可用音源」。
    final tiers = isBili
        ? _biliLadderFor(quality, exact: exact && quality != null)
        : MusicQuality.ladderFor(
            platform!,
            quality ?? MusicQuality.highestOf(platform),
            exact: exact && quality != null,
          );
    final errors = <String>[];
    for (final tier in tiers) {
      final ordered = rankForSource(
        lxSource,
        _enabled.where((s) => _maybeSupports(s, lxSource, tier)),
        (s) => s.id,
      );
      if (ordered.isEmpty) continue;

      // 对冲竞速：脚本 0 立刻起；只有它超过 hedgeDelay 还没完成时才起脚本 1，
      // 依此类推到 maxRaceConcurrency。任一条给出直链就取消所有定时器和未决尝试。
      var next = 0;
      var active = 0;
      var done = false;
      final hedgeTimers = <Timer>[];
      final attempts = <Future<void>>[];
      SourceLink? result;
      final completer = Completer<void>();

      void cancelTimers() {
        for (final timer in hedgeTimers) {
          timer.cancel();
        }
        hedgeTimers.clear();
      }

      void Function()? launchRef;

      void scheduleHedge() {
        if (done || next >= ordered.length || active >= maxRaceConcurrency) {
          return;
        }
        hedgeTimers.add(
          Timer(hedgeDelay, () {
            hedgeTimers.clear();
            if (!done && active < maxRaceConcurrency && next < ordered.length) {
              launchRef!();
              scheduleHedge();
            }
          }),
        );
      }

      void launch() {
        if (done || next >= ordered.length || active >= maxRaceConcurrency) {
          return;
        }
        final script = ordered[next++];
        active++;
        attempts.add(() async {
          try {
            final watch = Stopwatch()..start();
            final got = await _ask(
              script,
              lxSource: lxSource,
              tier: tier,
              info: info,
            );
            watch.stop();
            if (!done && !(isCancelled?.call() ?? false)) {
              done = true;
              cancelTimers();
              final key = _perfKey(script.id, lxSource);
              final ms = watch.elapsedMilliseconds.toDouble();
              final prev = _ewmaMs[key];
              _ewmaMs[key] = prev == null ? ms : prev * 0.8 + ms * 0.2;
              _failStreak[key] = 0;
              _lastGood[lxSource] = script.id;
              result = SourceLink(
                got.url,
                quality: isBili
                    ? _servedBili(got.type, tier)
                    : _served(platform!, got.type, tier),
              );
            }
          } on Object catch (error) {
            final key = _perfKey(script.id, lxSource);
            _failStreak[key] = (_failStreak[key] ?? 0) + 1;
            if (!done) {
              if (isCancelled?.call() ?? false) {
                done = true;
                cancelTimers();
              } else {
                errors.add('${script.name}: $error');
              }
            }
          } finally {
            active--;
            if (!done) {
              // 失败立即补位，不必等 hedgeDelay；成功已完成。
              if (active < maxRaceConcurrency && next < ordered.length) {
                launch();
                scheduleHedge();
              } else if (active == 0) {
                done = true;
              }
            }
            if (done && !completer.isCompleted) completer.complete();
          }
        }());
      }
      launchRef = launch;

      launch(); // 脚本 0：立即、同步进入 _ask。
      scheduleHedge(); // 只有它超过 hedgeDelay 仍没完成才起脚本 1。
      // 首个脚本在微任务内成功时 Timer 从未被调度/触发，脚本 1 不会被调用。
      await completer.future;
      if (isCancelled?.call() ?? false) {
        throw const SourceException('已取消', kind: SourceErrorKind.network);
      }
      final link = result;
      if (link != null) return link;
    }
    throw SourceException(
      errors.isEmpty ? '没有启用的脚本支持 $lxSource' : 'LX 脚本都没给：${errors.join('；')}',
      kind: SourceErrorKind.parse,
    );
  }

  /// 启用的脚本合起来，在这个平台上真能给的档位（从高到低）。
  ///
  /// 设置页「测试音源」拿它摆档位、定默认值：脚本多半不声明母带，默认母带
  /// 会把每条都撞成「脚本不支持这一档」，测了等于没测。还没试跑过的脚本不
  /// 算在内 —— 那时 [probe] 还没跑，能力表本来就是空的。
  List<MusicQuality> tiersFor(String lxSource) {
    final isBili = lxSource == kLxBiliSource;
    final platform = kLxPlatforms[lxSource];
    if (platform == null && !isBili) return const <MusicQuality>[];
    final declared = declaredTiersFor(lxSource);
    if (declared.isEmpty) {
      return isBili
          ? kLxBiliTiers.reversed.toList()
          : MusicQuality.tiersOf(platform!).reversed.toList();
    }
    return declared;
  }

  /// 已试跑过的脚本在这个平台上声明的档位（从高到低）；一条都还没跑过就是空。
  ///
  /// 和 [tiersFor] 的区别：[tiersFor] 空的时候会回平台全档，用来摆下拉列表；
  /// 这里只说实话——脚本没表态就返回空，调用方据此回平台默认档而不是最高档。
  List<MusicQuality> declaredTiersFor(String lxSource) {
    final isBili = lxSource == kLxBiliSource;
    final platform = kLxPlatforms[lxSource];
    if (platform == null && !isBili) return const <MusicQuality>[];
    final got = <MusicQuality>{};
    for (final script in _enabled) {
      final cap = _known[script.id]?[lxSource];
      if (cap == null || !cap.canMusicUrl) continue;
      for (final id in cap.qualitys) {
        final tier = _qualityOfAlias(id);
        if (tier != null) got.add(tier);
      }
    }
    if (got.isEmpty) return const <MusicQuality>[];
    // 枚举本身按高→低声明，index 升序就是档位从高到低。
    return got.toList()..sort((a, b) => a.index.compareTo(b.index));
  }

  /// 试跑一条脚本：起沙箱、等能力表，不要直链。
  ///
  /// 成功时沙箱留在缓存里 —— 第一次真的播这个平台的歌就不用再冷启一次 QuickJS；
  /// 失败时走同一套冷却，于是写坏的脚本不会在播放路径上再撞一遍（那时用户正在等）。
  /// 调用方要保证 [scripts] 已经是最新的：内容变了的脚本由 [setScripts] 释放老沙箱。
  Future<LxScriptProbe> probe(LxScript script) async {
    if (_disposed) return const LxScriptProbe.broken('音源已释放');
    try {
      final box = await _sandboxFor(script);
      _known[script.id] = box.capabilities;
      return LxScriptProbe.ready(box.capabilities);
    } on Object {
      // _sandboxFor 已经把原文记进 _lastError；这里再包一层 SourceException
      // 只会让行上多出两句一样的话。
      return LxScriptProbe.broken(_plainError(_lastError[script.id] ?? '没跑起来'));
    }
  }

  /// 检查一条脚本有没有更新（脚本自带的 checkUpdate 在 init 时就会跑）。
  ///
  /// 只负责把 updateUrl 取回来，下不下载、装不装由设置页决定；失败写进 error，不抛。
  Future<LxScriptUpdate> checkUpdate(LxScript script) async {
    try {
      final wasCached = _sandboxes.containsKey(script.id);
      var box = await _sandboxFor(script);
      var url = box.updateUrl;
      if (url == null || url.isEmpty) {
        url = await box.waitUpdateUrl(const Duration(seconds: 4));
      }
      // 老沙箱的 checkUpdate 早跑过了。用户明确点「检查更新」时要重新问一次，
      // 但不能为此关掉正在播放用的沙箱：先尝试读同一只沙箱里的 updateLog，
      // 仍没拿到就重开；重开会释放旧实例，新沙箱就绪前不影响已给出的直链。
      if ((url == null || url.isEmpty) && wasCached) {
        _drop(script.id);
        box = await _sandboxFor(script);
        url =
            box.updateUrl ??
            await box.waitUpdateUrl(const Duration(seconds: 4));
      }
      return LxScriptUpdate(
        script: script,
        updateUrl: (url != null && url.isNotEmpty) ? url : null,
        log: box.updateLog,
      );
    } on Object catch (error) {
      return LxScriptUpdate(script: script, error: _plainError('$error'));
    }
  }

  /// 下载 updateUrl 指向的脚本正文（纯文本 JS）。设置页拿到后 [LxScript.parse]
  /// → 校验同一条（name+author 的 id 不变）→ 写回脚本表。
  Future<String> downloadScript(String url) async {
    HttpClient? ownedClient;
    final fetcher = fetch ?? createLxFetcher(client: ownedClient = HttpClient());
    try {
      final resp = await fetcher(
        LxHttpRequest(
          url: url,
          method: 'get',
          timeout: const Duration(seconds: 20),
        ),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw SourceException(
          '下载更新失败：HTTP ${resp.statusCode}',
          kind: SourceErrorKind.network,
        );
      }
      final body = resp.body;
      if (body.trim().isEmpty) {
        throw const SourceException(
          '下载到的更新是空的',
          kind: SourceErrorKind.parse,
        );
      }
      return body;
    } finally {
      ownedClient?.close(force: true);
    }
  }

  /// 单条脚本、单个档位试取一次直链 —— 设置页「测试音源」用。
  ///
  /// 与 [musicUrl] 的差别：不换脚本、不套档位阶梯，只回答「这条脚本、这一档、
  /// 这首歌，现在给不给链、用了多久」。失败**不写冷却**：用户可能只是拿一首
  /// 冷门歌试，不该因此把整条脚本判死（冷却只该由播放路径上的真失败触发）。
  Future<LxScriptTest> testScript(
    LxScript script, {
    required String lxSource,
    required String rid,
    required MusicQuality quality,
    String? name,
    String? singer,
    int? seconds,
  }) async {
    final isBili = lxSource == kLxBiliSource;
    final platform = kLxPlatforms[lxSource];
    final info = _infoOf(
      lxSource,
      rid,
      name: name,
      singer: singer,
      seconds: seconds,
    );
    if ((platform == null && !isBili) || info == null) {
      return LxScriptTest.failed('不是 $lxSource 的曲目标识：$rid', Duration.zero);
    }
    final watch = Stopwatch()..start();
    try {
      final got = await _ask(
        script,
        lxSource: lxSource,
        tier: quality,
        info: info,
      );
      // 光有 url 不算数：脚本自报的 data.type 常常是假的（要 flac 回 48k AAC
      // 的有的是）。真拿一次前 16KB 看看容器/位深，和请求的档位对不上就判
      // 不健康 —— 设置页据此提前把这条脚本灰掉，不用等播放时才发现。
      int? bytes;
      String? format;
      String? mismatch;
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      try {
        final probe = mediaProbe != null
            ? await mediaProbe!(got.url)
            : await SourceRouter.probeMedia(
                client,
                got.url,
                headers: isBili
                    ? BiliEndpoints.playHeaders
                    : const <String, String>{},
                timeout: const Duration(seconds: 4),
              );
        if (probe != null) {
          bytes = probe.bytes;
          format = probe.format;
          mismatch = describeTierMismatch(quality, probe);
          if (mismatch == null &&
              !isBili &&
              bytes != null &&
              bytes < SourceRouter.minMediaBytes) {
            mismatch = '回包只有 ${(bytes / 1024).round()}KB，不像一首歌';
          }
        }
      } finally {
        client.close(force: true);
      }
      watch.stop();
      final result = LxScriptTest.ok(
        url: got.url,
        served: isBili
            ? _servedBili(got.type, quality)
            : _served(platform!, got.type, quality),
        elapsed: watch.elapsed,
        bytes: bytes,
        format: format,
        mismatch: mismatch,
      );
      _health[script.id] = result;
      return result;
    } on Object catch (error) {
      watch.stop();
      final why = error is SourceException ? error.message : '$error';
      final result = LxScriptTest.failed(_plainError(why), watch.elapsed);
      _health[script.id] = result;
      return result;
    }
  }

  /// 把 LxScriptError(init): xxx 剥成 xxx：行上只放人话，类型前缀留给日志。
  static String _plainError(String raw) {
    final match = RegExp(r'^LxScriptError\([a-z]+\): ').firstMatch(raw);
    return match == null ? raw : raw.substring(match.end);
  }

  // ── 内部 ──────────────────────────────────────────────────────────────────

  /// 已知能力表的脚本先筛一遍；没跑起来过的（能力未知）一律给机会。
  bool _maybeSupports(LxScript script, String lxSource, MusicQuality tier) {
    final until = _badUntil[script.id];
    if (until != null && until.isAfter(DateTime.now())) return false;
    final caps = _known[script.id];
    if (caps == null) return true;
    final cap = caps[lxSource];
    if (cap == null || !cap.canMusicUrl) return false;
    if (cap.qualitys.isEmpty) return true;
    return cap.qualitys.contains(tier.id);
  }

  Future<({String url, String type})> _ask(
    LxScript script, {
    required String lxSource,
    required MusicQuality tier,
    required Map<String, Object?> info,
    Duration? timeout,
  }) async {
    // 长暂停/回后台后，缓存的 QuickJS 沙箱可能已经死了。记下这次调用开始时
    // 有没有缓存：只有「复用旧沙箱」失败才允许自愈重试，新沙箱一上来就报脚本
    // 错误时照原样抛出，绝不把真正的脚本 bug 吞掉。
    final hadCached = _sandboxes.containsKey(script.id);
    final sandbox = await _sandboxFor(script);
    final effectiveTimeout = timeout ?? attemptTimeout;
    late final ({String url, String type}) got;
    try {
      got = await sandbox.musicUrl(
        source: lxSource,
        quality: tier.id,
        info: info,
        timeout: effectiveTimeout,
      );
    } on LxScriptError catch (error) {
      // 修复目标：closed 是明确失效；cached 沙箱上的 timeout 很可能是进程被
      // 回收后残留的死上下文。只重试一次，用新沙箱重问。本版本的 LxErrorKind
      // 没有独立的 runtime 成员；script 是「脚本自己抛错了」，必须照原样抛出，
      // 否则会掩盖真正的脚本 bug。
      final stale = error.kind == LxErrorKind.closed ||
          (hadCached && error.kind == LxErrorKind.timeout);
      if (!stale) rethrow;
      _drop(script.id);
      final fresh = await _sandboxFor(script);
      got = await fresh.musicUrl(
        source: lxSource,
        quality: tier.id,
        info: info,
        timeout: effectiveTimeout,
      );
      _known[script.id] = fresh.capabilities;
      return got;
    }
    _known[script.id] = sandbox.capabilities;
    return got;
  }

  Future<LxSandbox> _sandboxFor(LxScript script) async {
    final cached = _sandboxes[script.id];
    if (cached != null) {
      try {
        final box = await cached;
        if (!box.isClosed) return box;
      } catch (_) {}
      // 缓存里是一只已关闭（或初始化失败）的盒子：只清掉自己看到的那一轮，
      // 免得并发替换的新沙箱被连坐；随后新建，而不是把死盒子交回播放链路。
      if (identical(_sandboxes[script.id], cached)) {
        _drop(script.id);
      }
    }
    final task = LxSandbox.create(
      script: script,
      fetch: fetch,
      preload: preload,
      engineFactory: _engineFactory,
    );
    _sandboxes[script.id] = task;
    try {
      final box = await task;
      if (!identical(_sandboxes[script.id], task)) {
        // 初始化期间被 setScripts/dispose 换掉或 drop 了：这个沙箱已经过期，
        // 不能把它的能力表写回新条目，也不能把它当成可用实例交出去。
        box.dispose();
        throw const LxScriptError('沙箱已释放', kind: LxErrorKind.closed);
      }
      _known[script.id] = box.capabilities;
      _lastError.remove(script.id);
      return box;
    } on Object catch (error) {
      // 只清理自己那一轮；新沙箱可能已经在初始化中，不能被旧失败连坐。
      if (identical(_sandboxes[script.id], task)) {
        _sandboxes.remove(script.id);
        _badUntil[script.id] = DateTime.now().add(kLxScriptCooldown);
        _lastError[script.id] = '$error';
      }
      throw SourceException(
        '脚本《${script.name}》没跑起来：$error',
        kind: SourceErrorKind.network,
      );
    }
  }

  void _drop(String scriptId) {
    final pending = _sandboxes.remove(scriptId);
    _known.remove(scriptId);
    _badUntil.remove(scriptId);
    _lastError.remove(scriptId);
    _health.remove(scriptId);
    if (pending == null) return;
    unawaited(
      pending.then<void>((box) => box.dispose(), onError: (Object _) {}),
    );
  }

  /// 脚本最后一次失败的原文（没失败过返回 null）。
  String? errorOf(String scriptId) => _lastError[scriptId];

  /// 脚本最近一次「测试音源」的结论（没测过返回 null）。
  LxScriptTest? healthOf(String scriptId) => _health[scriptId];

  /// 曲目标识 → 脚本要的 musicInfo。
  ///
  /// 只填「一定对」的字段：id / hash / songmid，QQ 还带歌名歌手时长（那本来
  /// 就装在 rid 里）。歌名歌手对 wy / kg 拿不到 —— 它们在 state 里，而
  /// [SourceSpec] 只收 rid。社区脚本里「拿 id 直接换链」的是绝大多数，
  /// 少数要歌名搜索的会自己报错，用户能看出是哪条脚本不给。
  Map<String, Object?>? _infoOf(
    String lxSource,
    String rid, {
    String? name,
    String? singer,
    int? seconds,
  }) {
    // 歌名/歌手/时长拿到就填：一部分脚本靠它们去站内搜（只认 id 的脚本
    // 不看这几个字段，多给不会坏）。
    final extra = <String, Object?>{
      if (name != null && name.isNotEmpty) 'name': name,
      if (singer != null && singer.isNotEmpty) 'singer': singer,
      if (singer != null && singer.isNotEmpty) 'artist': singer,
      if (seconds != null && seconds > 0) 'interval': seconds.toString(),
    };
    switch (lxSource) {
      case 'wy':
        final id = neteaseIdOf(rid);
        if (id == null) return null;
        // 社区脚本取链字段五花八门：musicId / songmid / id / hash 都填上，
        // 少一个都可能让「拿 id 直接换链」的脚本扑空。
        return <String, Object?>{
          'musicId': id,
          'songmid': id,
          'id': id,
          'hash': '$id',
          ...extra,
        };
      case 'tx':
        final track = qqTrackOf(rid);
        if (track == null) return null;
        return <String, Object?>{
          'songmid': track.mid,
          'musicId': track.mid,
          'name': track.name,
          'singer': track.artist,
          'interval': track.seconds,
        };
      case 'kg':
        final hash = kugouHashOf(rid);
        if (hash == null) return null;
        return <String, Object?>{'hash': hash, 'songmid': hash, ...extra};
      // 酷我：脚本那边只认一个数字。实测 ikun 音源是
      // `musicInfo.hash ?? musicInfo.songmid` 直接拼进 body 的 musicId，
      // 所以三个字段填同一个数字最保险（多余的字段脚本不看）。
      case 'kw':
        final id = kuwoIdOf(rid);
        if (id == null) return null;
        return <String, Object?>{
          'songmid': id,
          'musicId': id,
          'hash': id,
          ...extra,
        };
      // 咪咕：rid 形态 `mg:<contentId>` 或 `mg:<contentId>:<copyrightId>`。
      // 脚本侧（LX 的 mg 实现）同样只读 songmid/hash 一个值，给 contentId。
      case 'mg':
        final body = rid.startsWith(MusicPlatform.migu.ridPrefix)
            ? rid.substring(MusicPlatform.migu.ridPrefix.length)
            : rid;
        final id = body.split(':').first;
        if (id.isEmpty) return null;
        return <String, Object?>{
          'songmid': id,
          'musicId': id,
          'hash': id,
          ...extra,
        };
      // B 站：rid 形如 `bili:BV号:cid`（也兼容测试用的 `bili:BV号`）。
      // LX 侧 cit 等脚本通过 `musicInfo.hash ?? musicInfo.songmid ?? musicInfo.id`
      // 取 BV 号，绝不能把 cid 填到 hash 上；同时附带 bvid / cid 供支持分 P 的脚本读取。
      case kLxBiliSource:
        final parsed = _parseBiliRid(rid);
        if (parsed == null) return null;
        return <String, Object?>{
          'songmid': parsed.bvid,
          'musicId': parsed.bvid,
          'id': parsed.bvid,
          'bvid': parsed.bvid,
          if (parsed.cid != null) 'cid': parsed.cid,
          ...extra,
        };
      default:
        return null;
    }
  }

  /// 解析 B 站 rid：支持标准 `bili:BV号:cid` 以及无 cid 的 `bili:BV号`。
  static ({String bvid, String? cid})? _parseBiliRid(String rid) {
    final full = BiliEndpoints.parseRid(rid);
    if (full != null) return (bvid: full.bvid, cid: full.cid);
    if (!rid.startsWith(BiliEndpoints.ridTag)) return null;
    final bvid = rid.substring(BiliEndpoints.ridTag.length).trim();
    if (!RegExp(r'^BV[0-9A-Za-z]{8,12}$').hasMatch(bvid)) return null;
    return (bvid: bvid, cid: null);
  }

  /// B 站的档位降级顺序（高 → 低），与 [MusicQuality.ladderFor] 语义一致。
  static List<MusicQuality> _biliLadderFor(
    MusicQuality? wanted, {
    bool exact = false,
  }) {
    final target = wanted ?? kLxBiliTiers.last;
    if (exact) {
      return kLxBiliTiers.contains(target)
          ? <MusicQuality>[target]
          : const <MusicQuality>[];
    }
    return <MusicQuality>[
      for (final tier in kLxBiliTiers.reversed)
        if (tier.rank <= target.rank) tier,
    ];
  }

  MusicQuality _servedBili(String type, MusicQuality asked) {
    final got = MusicQuality.tryOf(type.trim());
    if (got == null) return asked;
    return kLxBiliTiers.contains(got) ? got : asked;
  }

  /// 脚本自报的档位 → GT 的档位。认不出（例如 atmos）就按请求档算 ——
  /// 与网易云那边「未知回落请求档」一致，宁可少说也不谎报更高。
  MusicQuality _served(
    MusicPlatform platform,
    String type,
    MusicQuality asked,
  ) {
    final got = _qualityOfAlias(type.trim());
    if (got == null) return asked;
    return MusicQuality.tiersOf(platform).contains(got) ? got : asked;
  }

  /// 脚本自报的档位字符串 → GT 档位。NetEase 社区脚本爱用别名，这里
  /// 统一收口；认不出的仍走 [MusicQuality.tryOf]。
  static MusicQuality? _qualityOfAlias(String? id) {
    if (id == null) return null;
    return switch (id.trim()) {
      'jymaster' => MusicQuality.master,
      'sky' || 'jyeffect' => MusicQuality.atmos,
      'lossless' => MusicQuality.flac,
      'exhigh' => MusicQuality.k320,
      'standard' => MusicQuality.k128,
      _ => MusicQuality.tryOf(id),
    };
  }

  /// 前台恢复 / 后台回到实时播放时调用：后台冷启失败写下的冷却已经过期，
  /// 立刻清掉，不必等 2 分钟。不改 _known / _lastGood，只是放行重试。
  void resetCooldowns() {
    _badUntil.clear();
  }

  /// 智能冷却救援：当支持 [lxSource] 的启用脚本**全部**在冷却里时，清空它们的
  /// 冷却并放行一次重试；只要还有一条可用就保持原状（不冤枉已经冷却的坏脚本）。
  bool ensureAnyAvailable(String lxSource) {
    final candidates = <LxScript>[
      for (final s in _enabled)
        if (_known[s.id]?[lxSource]?.canMusicUrl == true) s,
    ];
    if (candidates.isEmpty) return false;
    final now = DateTime.now();
    var anyAvailable = false;
    for (final s in candidates) {
      final until = _badUntil[s.id];
      if (until == null || !until.isAfter(now)) {
        anyAvailable = true;
        break;
      }
    }
    if (anyAvailable) return false;
    for (final s in candidates) {
      _badUntil.remove(s.id);
    }
    return true;
  }

  /// 后台预热：并发（受限并发）给启用脚本建好沙箱，吞掉单条初始化失败。
  /// 首次播放/后台故障切换不必再等 QuickJS 冷启。
  Future<void> warmUpEnabled({int concurrency = 3}) async {
    if (_disposed || concurrency < 1) return;
    final pending = _enabled.where((s) => !_sandboxes.containsKey(s.id)).toList();
    var next = 0;
    Future<void> worker() async {
      while (next < pending.length && !_disposed) {
        final script = pending[next++];
        try {
          await _sandboxFor(script);
        } on Object catch (_) {
          // 单条初始化失败不影响其余脚本预热。
        }
      }
    }

    final workers = <Future<void>>[
      for (var i = 0; i < concurrency && i < pending.length; i++) worker(),
    ];
    await Future.wait(workers);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final key in _sandboxes.keys.toList()) {
      _drop(key);
    }
    _scripts = const <LxScript>[];
  }
}
