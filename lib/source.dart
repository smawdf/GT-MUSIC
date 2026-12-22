import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bili.dart';
import 'kuwo.dart';
import 'mekui.dart';
import 'music_platform.dart';
import 'music_quality.dart';
import 'qtfm_catalog.dart';
import 'source_rules.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 音源调度：**权重 = 可用性**（实测，不写死）。
///
/// 规则：先拿权重最高的源当基座；它解析不了这一回，就按权重依次往下试，
/// 直到有一条链路给出可播直链，或者全部失败（如实抛错，绝不返回假地址 ——
/// 假地址会让播放器拿到 404 流：时长恒 0、进度条不动、按钮像失灵）。
///
/// 权重怎么算：
///   availability = (成功次数 + 1) / (成功 + 失败 + 2)      // Laplace 平滑
///   排序 = 可用性降序 → 实测延迟升序 → 种子权重降序
///
/// Laplace 平滑的意义：0/3 的源 p=0.20，赢一次就变 0.40，不会因为开局连败
/// 被永久钉死在队尾；反之突然全挂的源也会很快掉下去。统计按 id 持久化到
/// SharedPreferences，重启接着算。
///
/// 一个「源」= 一条能独立把 rid 换成直链的链路，所以同一个平台的多个接口
/// （酷我签名口 / anti.s mp3 / anti.s aac / 移动端备用口）算四条独立链路，
/// 各自计权重 —— 不再是一个平台一个布尔「在线」。
/// ─────────────────────────────────────────────────────────────────────────────

/// 探测一条直链的总字节数。返回 null = 探测不了（放行，不拦）。
typedef ByteProbe = Future<int?> Function(String url);

/// 探一条直链「有多大 + 是什么」。返回 null = 探不到（放行，不拦）。
typedef MediaProbeFn = Future<MediaProbe?> Function(
  String url,
  Map<String, String> headers,
);

/// 一次失败的性质。权重只该惩罚「这条链路真的不行」，不该惩罚「源站这一轮
/// 抽风」。
///
/// 依据是实测：B 站风控码 -352/-412/-509 与 HTTP 412 是同一件事 —— 这一轮请求
/// 不像真人，换个游客指纹再来通常就好，链路本身没坏；网络抖动、超时同理。这两
/// 类如果照记失败，[SourceStat.availability] 会把好源越压越低，几轮下来调度顺
/// 序全乱。反过来 parse / invalidUrl / copyright 是真结论，必须记。
enum SourceErrorKind {
  /// 接口通了，但返回的不是我们要的东西（字段缺、JSON 变样、地址无效）。
  parse,

  /// 给出的地址本身不成立：404/410/416、非 http、明显的试听残片。
  invalidUrl,

  /// 版权或地域限制：这一集在这个源上就是没有。
  copyright,

  /// 风控：这一轮被判成非常规请求，换指纹或退避能恢复。
  riskControl,

  /// 网络层失败：断开、超时、DNS。与链路好坏无关。
  network;

  /// 这次失败要不要记进链路权重。
  bool get countsAsFailure =>
      this == SourceErrorKind.parse ||
      this == SourceErrorKind.invalidUrl ||
      this == SourceErrorKind.copyright;
}

class SourceException implements Exception {
  final String message;
  final SourceErrorKind kind;

  /// 源站给的「过多久再来」——HTTP `Retry-After` 的值。
  ///
  /// 只有真拿到头的时候才有；没拿到就按 [SourceRouter.riskCooldown] 的默认值。
  /// 带上它是因为 429 说 30 秒就是 30 秒，我们不该自己拍一个更长的数。
  final Duration? retryAfter;

  const SourceException(
    this.message, {
    this.kind = SourceErrorKind.parse,
    this.retryAfter,
  });
  @override
  String toString() => '音源解析失败：$message';
}

/// 从任意异常里找「源站让我们等多久」。只有 [SourceException] 会带这个信息。
Duration? retryAfterOf(Object e) => e is SourceException ? e.retryAfter : null;

/// 解析阶段的任意异常 → 失败种类。
SourceErrorKind classifyResolveError(Object e) {
  if (e is SourceException) return e.kind;
  if (e is BiliException) {
    return e.risk ? SourceErrorKind.riskControl : SourceErrorKind.parse;
  }
  if (e is SocketException || e is TimeoutException || e is HttpException) {
    return SourceErrorKind.network;
  }
  final msg = '$e';
  if (msg.contains('SocketException') ||
      msg.contains('TimeoutException') ||
      msg.contains('Connection') ||
      msg.contains('Handshake')) {
    return SourceErrorKind.network;
  }
  return SourceErrorKind.parse;
}

/// 播放器侧的异常 → 失败种类。
///
/// just_audio 把 HTTP 状态塞在异常消息里（`PlayerException: ... Response
/// code: 404`），拿不到结构化字段，只能按文本判。
SourceErrorKind classifyPlaybackError(Object e) {
  if (e is SourceException) return e.kind;
  final msg = '$e';
  if (msg.contains('412') || msg.contains('403') || msg.contains('429')) {
    return SourceErrorKind.riskControl;
  }
  if (msg.contains('404') || msg.contains('410') || msg.contains('416')) {
    return SourceErrorKind.invalidUrl;
  }
  if (msg.contains('SocketException') ||
      msg.contains('TimeoutException') ||
      msg.contains('Connection closed') ||
      msg.contains('Connection reset')) {
    return SourceErrorKind.network;
  }
  return SourceErrorKind.parse;
}

/// 社区脚本链路（`lx-wy` / `lx-tx` / `lx-kg`）的 id 前缀。
///
/// 只有调度器需要认这个前缀：脚本链路的明示优先级是用户可关的（见
/// [SourceRouter.scriptsFirst]），其余链路的优先级写死在各自的装配处。
const String kLxSpecPrefix = 'lx-';

/// 一条可参与调度的链路。
class SourceSpec {
  const SourceSpec({
    required this.id,
    required this.platform,
    required this.name,
    required this.desc,
    required this.seed,
    required this.fetch,
    this.fetchQuality,
    this.fetchExact,
    this.fetchLink,
    this.accepts,
    this.trustedMaster = false,
    this.headers = const {},
    this.lifetime,
    this.fromRule = false,
    this.priority = 0,
  });

  /// 稳定标识（持久化权重用它，改名不影响历史统计）。
  final String id;
  final String platform;
  final String name;
  final String desc;

  /// 首启权重种子：只在没有任何实测数据时决定初始顺序。
  final int seed;

  /// 明示优先级（越大越先试），压过学习出来的权重。
  ///
  /// 权重（[SourceStat.availability]）是「历史表现」的估计，天然偏向老链路：
  /// 一条跑了 500 次、98% 成功的写死链路，永远排在一条刚装上、还没测过的
  /// 用户脚本前面 —— 这不是错，但**用户亲手启用的脚本是明示指令，不是猜测**，
  /// 该由它先跑。翻车的代价有兜底：脚本失败一律按 [SourceErrorKind.network]
  /// 上报（进冷却、不记失败分），最坏情况是多花一次失败的往返，然后在
  /// [SourceRouter.networkCooldown] 里安静二十秒。
  final int priority;

  final Future<String> Function(String rid) fetch;

  /// 带档位的取链入口。给出时优先于 [fetch]。
  ///
  /// 为什么不干脆把 [fetch] 改成「多收一个可选档位」：规则源与写死链路
  /// （回声 / 酷我 / B 站 / 自建库）本来就没有档位概念，它们的 lambda 是
  /// `(rid) async => ...`，签名一变全都要改、还要各自忽略掉那个参数。所以
  /// 真有档位的两条（网易云 / QQ 代播）单独挂一个入口，其余链路照旧。
  final Future<SourceLink> Function(String rid, MusicQuality quality)?
  fetchQuality;

  /// 只要这一档的入口：给了它就不许链路自己沿 ladder 往下退。
  ///
  /// 与 [fetchQuality] 的分工不是「精确 vs 模糊」，而是**谁决定退档**：
  /// 单平台播放时退档由链路自己判断最省事（[fetchQuality]）；跨平台换源时
  /// 顺序是「档位在外层、平台在内层」，必须由调用方统一决定，链路只需要
  /// 如实回答「这一档给不给」。为空即退回 [fetchQuality]。
  final Future<SourceLink> Function(String rid, MusicQuality quality)?
  fetchExact;

  /// 返回带动态请求头的直链入口（插件源用）。
  ///
  /// 与 [fetch] 的区别是能随每次换链返回一组新的 [SourceLink.headers]
  /// （比如 B 站按申请时刻绑定的 Referer/UA）。为空即退回 [fetch]。
  final Future<SourceLink> Function(String rid)? fetchLink;

  /// 这条链路是从规则文件（assets/sources/rules.json 或远程下发）来的，
  /// 不是随包写死的。UI 上要标出来 —— 用户排错时第一个该怀疑的就是它。
  final bool fromRule;

  /// 这条链路给出的直链能活多久。null = 用调度器的默认值
  /// （[SourceRouter.directLinkTtl]，按酷我签名链 ~20 分钟倒推的 18 分钟）。
  ///
  /// 显式写出来是为了让「链接什么时候会过期」变成链路自己的知识：自建库的
  /// 直链是永久 URL，B 站的 .m4s 绑定申请时刻，两者不该共用同一个假设值。
  final Duration? lifetime;

  /// 这条链路是否稳定给「整段母带」。
  ///
  /// true 时跳过逐条字节探测（实测一次 360–450ms，正好是冷启动的一大块）。
  /// 依据不是猜的：回声两条链路实测每次都是 20–28MB audio/mpeg，从未出现
  /// 酷我那种 181521B 的「请在官方手机端播放」提示片。判断权不丢 —— 播放器
  /// 拿到时长后仍会结合回目表识别明显残片、自动换源并回到原进度
  /// （这条路径有测试覆盖）。探测只是提前知道，播放器兜底才是保证。
  final bool trustedMaster;

  /// 这条链路能不能处理该标识。
  ///
  /// 现在库里有两类标识：酷我是纯数字 rid，回声是 `bookId:movieId`。
  /// 不适用的链路必须直接跳过 —— 否则每播一次就把别的平台的失败记进
  /// 自己的权重里，几轮下来调度顺序就全乱了。
  final bool Function(String rid)? accepts;

  /// 拉音频时必须带的请求头。
  ///
  /// 绝大多数源的地址自带签名，裸 URL 谁拉都一样；B 站不同：.m4s 按申请时的
  /// 身份绑定，桌面网页的 Referer + UA 换成安卓 UA 会被 403。所以头不能只留在
  /// Dart 侧请求里，得一路带到播放器（[Resolved.headers] → just_audio）和
  /// 字节探测里，否则「能解析、放不出」。
  final Map<String, String> headers;

  bool handles(String rid) => accepts?.call(rid) ?? true;

  String get label => '$platform·$name';
}

/// 一条链路的运行时统计。
class SourceStat {
  int ok = 0;
  int fail = 0;
  int lastMs = 0;
  String? lastError;
  DateTime? lastAt;

  /// 冷却到期时刻。null = 这条链路现在可以试。
  ///
  /// 冷却和权重的分工：权重说「这条链路长期行不行」，冷却说「这一分钟别碰
  /// 它」。被 412/429 顶回来的时候两边都不该记失败 —— 链路本身没坏，但立刻
  /// 重试只会换来第二次 429，所以先按秒级时间窗把它摘出去。
  DateTime? cooldownUntil;

  /// 进冷却时留下的原因（诊断与 UI 照实显示用）。
  String? cooldownReason;

  int get samples => ok + fail;

  /// 可用性（0.5 = 从没测过）。
  double get availability => (ok + 1) / (samples + 2);

  String get availabilityText => '${(availability * 100).round()}%';

  bool get cooling {
    final until = cooldownUntil;
    return until != null && until.isAfter(DateTime.now());
  }

  /// 冷却还剩多久；没在冷却返回 null。
  Duration? get cooldownLeft {
    final until = cooldownUntil;
    if (until == null) return null;
    final left = until.difference(DateTime.now());
    return left.isNegative ? null : left;
  }
}

/// 第三方听书站的实测结论（2026-10-20 用本机网络逐站探测，非猜测）。
enum ProbeStatus {
  /// 站点可达，且有能直接取到音频地址的公开接口。
  alive,

  /// 站点可达，但音频地址只在 JS 播放器里拼出来，没有可复用的接口。
  noApi,

  /// 触发了站点 WAF / 「系统安全验证」，普通 HTTP 请求拿不到内容。
  blocked,

  /// 有公开接口，但接口本身做了风控（需设备指纹或登录态）。
  risk,

  /// 域名不解析，或 TCP 连不上（站点已死）。
  dead,
}

/// 一条「探测过但没能接入」的站。调度器不会尝试它。
class PlatformProbe {
  const PlatformProbe(this.platform, this.host, this.status, this.note);
  final String platform;
  final String host;
  final ProbeStatus status;

  /// 实测细节：状态码、DNS 结果、接口返回。
  final String note;

  String get statusText => switch (status) {
    ProbeStatus.alive => '可接入',
    ProbeStatus.noApi => '无公开接口',
    ProbeStatus.blocked => '站点拦截',
    ProbeStatus.risk => '接口风控',
    ProbeStatus.dead => '域名失联',
  };
}

/// 一条链路交回来的东西：能播的直链 + 这次实际是哪一档。
///
/// 为什么直链要单包一层：只有链路自己知道「要无损却只给了 320k」。把它当纯
/// 字符串一路传下去，界面上就只能猜档位。null = 这条链路没有档位概念。
class SourceLink {
  const SourceLink(this.url, {this.quality, this.headers = const <String, String>{}});
  final String url;
  final MusicQuality? quality;

  /// 这次换链要带上的请求头（会与 [SourceSpec.headers] 合并，同名以这里为准）。
  final Map<String, String> headers;
}

/// 体检结论：只针对「一条链路 × 一个档位」的一次试取。
///
/// 它与 [Resolved] 的区别是**不参与调度**：不写权重、不写直链缓存、不碰冷却。
/// 体检要的是「这条链路此刻到底能不能给出这个档」，而不是「现在该用哪条」，
/// 所以不能影响用户接下来的真实播放顺序。
class SourceProbeResult {
  const SourceProbeResult({
    required this.ok,
    this.url,
    this.quality,
    this.probe,
    this.ms = 0,
    this.error,
    this.measured,
    this.mismatch,
  });

  /// 这条链路在这个档位上是否给出了可播直链。
  final bool ok;

  /// 拿到的直链（失败时是 null）。
  final String? url;

  /// 链路自报的档位（可能高于/低于请求档，[probe] 才是证据）。
  final MusicQuality? quality;

  /// 真实回包探测：字节数 + 容器/采样率/位深/码率。
  final MediaProbe? probe;

  /// 从发起取链到探测完成的毫秒数。
  final int ms;

  /// 实测档位（认不出回包时为 null）。
  final MusicQuality? measured;

  /// 档位不符的说明（相符 / 认不出回包时为 null）。
  final String? mismatch;

  /// 失败原因（人话，可直接展示）。
  final String? error;

  int? get bytes => probe?.bytes;
}

/// 解析结果：直链 + 是哪条链路给的 + 耗时 + 播放时要带的头。
class Resolved {
  const Resolved(
    this.url,
    this.source,
    this.ms, {
    this.headers = const {},
    this.expiresAt,
    this.quality,
  });
  final String url;
  final SourceSpec source;
  final int ms;

  /// 这条直链是按哪一档换来的（链路不报档位时为 null）。
  ///
  /// 它不是码率。网易云这边报的是 ladder 里真正成功的那一档；酷我 carSign
  /// 那边只能报「按哪一档要的」—— 同一个 rid 的 320k 与 192k 常落到同一份
  /// 母带，服务端不会回报真实码率。
  final MusicQuality? quality;

  /// 这条直链的绝对过期时刻（不知道就是 null，按调用方自己的保守假设处理）。
  ///
  /// 播放器要它是因为「解析成功」不等于「现在还能播」：预取来的地址可能在
  /// 队列里躺了十几分钟，边听边缓存写完一整本更要几十分钟。到了临界点还去
  /// 拉，只会拿到 403 —— 与其让播放器报错，不如解析前就知道该重取。
  final DateTime? expiresAt;

  /// 已过期（留 [SourceRouter.urlExpiryMargin] 的余量）。
  bool get expired {
    final at = expiresAt;
    if (at == null) return false;
    return !DateTime.now().isBefore(at.subtract(SourceRouter.urlExpiryMargin));
  }

  /// 播放器拉这条地址时要附上的请求头（见 [SourceSpec.headers]）。
  /// 空表示裸链可拉。
  final Map<String, String> headers;
}

class _Cached {
  _Cached(
    this.url,
    this.at,
    this.expiresAt,
    this.sourceId,
    this.ms, {
    this.wanted,
    this.actual,
    this.headers = const <String, String>{},
  });
  final String url;
  final DateTime at;

  /// 这条缓存是「按哪一档要来的」。命中判断必须拿它和本次请求的档位比 ——
  /// 否则用户在设置里把 128k 改成无损，第一次点播会静默播 128k。
  final MusicQuality? wanted;

  /// 这条缓存实际是哪一档（链路报不出来就是 null）。
  final MusicQuality? actual;

  /// 这条地址什么时候失效。命中缓存时要拿它和现在比，而不是只比「存了多久」。
  final DateTime expiresAt;
  final String sourceId;
  final int ms;

  /// 换链时带上的动态请求头（缓存命中时与 spec.headers 合并）。
  final Map<String, String> headers;

  /// 还能用吗 —— 留 [SourceRouter.urlExpiryMargin] 的余量。
  bool get fresh =>
      DateTime.now().isBefore(expiresAt.subtract(SourceRouter.urlExpiryMargin));
}

/// 音乐侧酷我 rid 的前缀。听书的酷我标识是裸数字（`kuwoRid = ^\d+$`），
/// 音乐侧必须带 `kw:` 才分得开 —— 两套链路的字段、档位、失败模式都不同。
const String kKuwoMusicPrefix = 'kw:';

/// `kw:123` → `123`。不带前缀的原样返回（老数据兜底）。
String kwMusicIdOf(String rid) => rid.startsWith(kKuwoMusicPrefix)
    ? rid.substring(kKuwoMusicPrefix.length)
    : rid;

/// GT 档位 → 酷我 carSign 的 br。酷我没有母带/全景声，一律按 flac 请求。
String _kuwoBrFor(MusicQuality q) => switch (q) {
  MusicQuality.master ||
  MusicQuality.hires ||
  MusicQuality.flac24bit ||
  MusicQuality.atmos ||
  MusicQuality.flac => 'flac',
  MusicQuality.k320 => '320kmp3',
  MusicQuality.k128 => '128kmp3',
};

/// 一次媒体探测的结果：有多大（[bytes]）+ 到底是什么（容器/编码参数）。
///
/// 只有字节数是不够的 —— 酷我对「请求无损」会回一份 1,619,592B 的 48kbps
/// AAC，字节数轻松越过 [SourceRouter.minMediaBytes]，界面就敢标 24Bit。
/// 所以探测要往前读 16KB，把容器和采样率/位深/码率认出来（见
/// [describeTierMismatch]）。
class MediaProbe {
  const MediaProbe({
    this.bytes,
    this.format,
    this.sampleRate,
    this.bits,
    this.channels,
    this.bitrate,
  });

  /// 总字节数（问不到就是 null）。
  final int? bytes;

  /// `flac` / `mp3` / `m4a`；认不出来是 null（这时不做档位校验，放行）。
  final String? format;
  final int? sampleRate;
  final int? bits;
  final int? channels;

  /// kbps，只有 mp3 帧头给得出。
  final int? bitrate;

  String describe() {
    if (format == null) return '认不出容器';
    final parts = <String>[format!];
    if (bitrate != null) parts.add('${bitrate}kbps');
    if (sampleRate != null) parts.add('${sampleRate}Hz');
    if (bits != null) parts.add('${bits}bit');
    if (channels != null) parts.add('${channels}ch');
    return parts.join(' ');
  }
}

/// 请求的档位与回包实际内容不符时，回一句人话；相符或认不出回包返回 null。///
/// 这是「档位一致性」的唯一判据，[SourceRouter] 在解析成功前调用它：不符就
/// 当作这条链路失败、继续换下一条，而不是把 128k 冒充成无损塞给播放器。
String? describeTierMismatch(MusicQuality wanted, MediaProbe p) {
  final f = p.format;
  if (f == null) return null;
  // 全景声单独放行：5.1/6 声道 FLAC（网易云 sky、QQ Q000）与 E-AC-3 的
  // m4a 容器都算命中，不走下面的「无损必须是 flac」判据。
  if (wanted == MusicQuality.atmos) {
    if (f == 'flac' || f == 'm4a') return null;
    return '要的是全景声，回包是 $f';
  }
  const lossless = <MusicQuality>{
    MusicQuality.master,
    MusicQuality.hires,
    MusicQuality.flac24bit,
    MusicQuality.flac,
  };
  if (lossless.contains(wanted)) {
    if (f != 'flac') return '要的是无损，回包是 $f';
    if (wanted == MusicQuality.master) {
      if ((p.bits ?? 0) < 24) return '要的是 Master，回包只有 ${p.bits ?? '?'}bit';
      if ((p.sampleRate ?? 0) < 88200) {
        return '要的是 Master，回包采样率只有 ${p.sampleRate ?? '?'}Hz';
      }
    } else if (wanted == MusicQuality.hires ||
        wanted == MusicQuality.flac24bit) {
      if ((p.bits ?? 0) < 24) return '要的是 24Bit，回包只有 ${p.bits ?? '?'}bit';
    }
    return null;
  }
  // 给得比要的更好（要 320K/128K 却回了无损）：不拦，播放器能吃下，还省一次换源。
  if (f == 'flac' &&
      (wanted == MusicQuality.k320 || wanted == MusicQuality.k128)) {
    return null;
  }
  if (wanted == MusicQuality.k320) {
    if (f == 'mp3') {
      final br = p.bitrate ?? 0;
      if (br > 0 && br < 256) return '要的是 320K，回包是 ${br}kbps 的 mp3';
      return null;
    }
    if (f == 'm4a') return null;
    return '要的是 320K，回包是 $f';
  }
  if (f == 'mp3' || f == 'm4a') return null;
  return '要的是 128K，回包是 $f';
}

/// 回包实测内容的档位。认不出容器时回 [fallback]（放行优先）。
///
/// 智能换源用它判断「要母带却回了 FLAC / 320K」：这时直链**是可播的**，
/// 只是没命中请求档。把实测档位记下来，降音质阶段就能零请求直接复用。
MusicQuality measuredQualityOf(MediaProbe probe, MusicQuality fallback) {
  final format = probe.format;
  if (format == null) return fallback;
  if (format == 'flac') {
    final bits = probe.bits ?? 16;
    final rate = probe.sampleRate ?? 44100;
    final channels = probe.channels ?? 2;
    // 多声道 FLAC 就是 5.1/6 声道「全景声」（网易云 sky / QQ Q000）。
    if (channels > 2) return MusicQuality.atmos;
    // 平台把空间音频下混成 2 声道 24bit（网易云 jyeffect）：按请求档认全景声。
    if (fallback == MusicQuality.atmos && bits >= 24) {
      return MusicQuality.atmos;
    }
    // 真母带：24bit 起、采样率 ≥ 176.4kHz。
    if (bits >= 24 && rate >= 176400) return MusicQuality.master;
    // 88.2~96kHz 24bit：请求母带时仍按母带放行，否则如实报 Hi-Res。
    if (bits >= 24 && rate >= 88200) {
      return fallback == MusicQuality.master
          ? MusicQuality.master
          : MusicQuality.hires;
    }
    // 24bit 但不足 88.2kHz：请求 Hi-Res 的平台按 Hi-Res 放行，否则 24Bit。
    if (bits >= 24) {
      return fallback == MusicQuality.hires
          ? MusicQuality.hires
          : MusicQuality.flac24bit;
    }
    return MusicQuality.flac;
  }
  if (format == 'mp3') {
    final br = probe.bitrate ?? 0;
    if (br >= 256) return MusicQuality.k320;
    if (br > 0) return MusicQuality.k128;
    // 帧头没读到码率：按请求档保守回落，不凭空抬高。
    return fallback.rank >= MusicQuality.k320.rank
        ? MusicQuality.k320
        : MusicQuality.k128;
  }
  if (format == 'm4a') {
    // E-AC-3 全景声装在 m4a 里，码率判据会把它误报成 320K。
    if (fallback == MusicQuality.atmos) return MusicQuality.atmos;
    final br = probe.bitrate ?? 0;
    return br >= 256 ? MusicQuality.k320 : MusicQuality.k128;
  }
  return fallback;
}

class SourceRouter {
  SourceRouter({
    HttpClient? client,
    List<SourceSpec>? customSpecs,
    List<SourceRule> extraRules = const [],
    List<SourceSpec> extraSpecs = const [],
    ByteProbe? byteProbe,
    this.mediaProbe,
    this.verifyCachedUrls = false,
    bool includeMusicBuiltin = true,
  }) {
    final c =
        client ??
        (HttpClient()..connectionTimeout = const Duration(seconds: 5));
    _client = c;
    _customProbe = byteProbe != null;
    _probe = byteProbe ?? _httpProbe;
    _kuwo = KuwoEndpoints(c);
    _mekui = MekuiEndpoints(c);
    _qtfm = QtfmCatalog(c);
    _bili = BiliEndpoints(c);
    // 酷我的链路只认纯数字 rid。库里的回声标识是 `bookId:movieId`，
    // 一旦喂给酷我，anti 口会 200 返回一张 181521 字节的人声提示片
    // （实测 rid=331:1 → 181521B），播放器又把它当成功加载 —— 这就是
    // 「听几秒钟就断、还得手动换源」的来源。结构上先拒绝非数字 rid。
    bool kuwoRid(String rid) => RegExp(r'^\d+$').hasMatch(rid);
    // 回声的 rid 是 bookId:movieId，两段都是纯数字。必须收紧到这个正则：
    // 蜻蜓（q:cid:pid）和 B 站（bili:BV号:cid）同样含冒号，宽口径会把它们的
    // 失败记到回声账上，几轮下来调度顺序就乱了。
    bool echoRid(String rid) => RegExp(r'^\d+:\d+$').hasMatch(rid);
    // 音乐侧的酷我标识一律带 `kw:`（见 music_feed.dart 的 playRid）。
    // 与上面的裸数字严格分开：评书口拿音乐 id 会回人声提示片，音乐口拿
    // 书号也只会 404 —— 互相串味比「少一条链路」糟得多。
    bool kwMusicRid(String rid) => rid.startsWith(kKuwoMusicPrefix);
    // 实测（rid 38545692 · 2026-10-20）：br=128kmp3 / 320kmp3 / 128kaac / flac
    // 四档拿到的是**同一份 24.0MB audio/mpeg**，酷我对评书只放一种母带，
    // 码率参数被忽略。ant aac 口也回同一份 mp3 —— 这些重复链路已从调度里摘掉，
    // 只留 car / anti.mp3 / mobile 三条真正独立的入口。
    final baseSpecs =
        customSpecs ??
        <SourceSpec>[
          // 回声听书排在最前：它给的是整段母带，酷我对「第三方发行」专辑
          // 已改成只放 181521 字节试听片。种子给到 200，让首启就优先它。
          SourceSpec(
            id: 'mekui.signed',
            platform: '回声听书',
            name: '主线路',
            desc: 'm.mekui.com · mp3.aikeu.com 母带',
            seed: 200,
            trustedMaster: true,
            // 只认 bookId:movieId 这种纯数字复合 id，别抢蜻蜓/B 站的 rid。
            accepts: echoRid,
            fetch: (rid) => _mekui.resolveOn(MekuiEndpoints.hosts[0], rid),
          ),
          SourceSpec(
            id: 'mekui.mirror',
            platform: '回声听书',
            name: '备用镜像',
            desc: 'm.shuyinfm.com · 同后端备域名',
            seed: 180,
            trustedMaster: true,
            // 只认 bookId:movieId 这种纯数字复合 id，别抢蜻蜓/B 站的 rid。
            accepts: echoRid,
            fetch: (rid) => _mekui.resolveOn(MekuiEndpoints.hosts[1], rid),
          ),
          // 蜻蜓 FM：官方 webapi 全匿名，连签名都不用，是第三条独立源站 ——
          // 回声（m.mekui.com / mp3.aikeu.com）和酷我（mobi.kuwo.cn）同时抽风
          // 时，它是唯一还能出手的。
          //
          // 不标 trustedMaster：它给的是 24kbps 的 m4a，单回 2–4MB，确实不是
          // 母带。所以照常走字节探测，宁可多花 400ms 也别把「能播」当「好音质」。
          SourceSpec(
            id: 'qtfm.m4a',
            platform: '蜻蜓FM',
            name: '官方线路',
            desc: 'webapi.qtfm.cn · 302 到 vohwod-sign 的 m4a',
            seed: 120,
            accepts: QtfmCatalog.accepts,
            fetch: _qtfm.resolveUrl,
          ),
          // 哔哩哔哩：唯一一条「地址挑身份」的链路。音轨地址按申请时的
          // 桌面网页身份绑定，换 UA 就 403，所以 headers 必须一路带到播放器。
          // 一次 playurl 给的就是整段音轨，没有 181521B 那种人声提示片，
          // 所以连字节探测也省掉，见下。
          SourceSpec(
            id: 'bili.playurl',
            platform: '哔哩哔哩',
            name: '音频线路',
            desc: 'api.bilibili.com · WBI 签名 playurl',
            seed: 90,
            accepts: BiliEndpoints.accepts,
            headers: BiliEndpoints.playHeaders,
            // 一次 playurl 给的就是整段视频音轨，没有「试听片」这回事；
            // 地址有效期也远长于酷我的 20 分钟。信任它，省掉 300ms 探测。
            trustedMaster: true,
            fetch: _bili.resolveUrl,
          ),
          // 酷我畅听只保留三条实测独立的入口；车机 320k/aac/flac 是同一份
          // 母带，anti.aac 与 anti.mp3 是同一地址，都已从调度里摘掉。
          SourceSpec(
            id: 'kuwo.car',
            platform: '酷我畅听',
            name: '主线路',
            desc: 'mobi.kuwo.cn · 128k 母带签名口',
            seed: 100,
            accepts: kuwoRid,
            fetch: _kuwo.carSign,
          ),
          SourceSpec(
            id: 'kuwo.anti.mp3',
            platform: '酷我畅听',
            name: '应急线路',
            desc: 'antiserver.kuwo.cn · 防盗链直链',
            seed: 80,
            accepts: kuwoRid,
            fetch: (rid) => _kuwo.anti(rid, 'mp3'),
          ),
          SourceSpec(
            id: 'kuwo.mobile',
            platform: '酷我畅听',
            name: '备用线路',
            desc: 'mobi.kuwo.cn · kwplayer 通用口',
            seed: 40,
            accepts: kuwoRid,
            fetch: _kuwo.mobileAlt,
          ),
          // 酷我「音乐」自己的链路。音乐库跟评书不一样：320k 与无损是真有
          // 区别的（评书那边 br 被忽略，四档回同一份母带），所以按档位挂
          // fetchQuality，让用户选的档位真的生效。
          //
          // 排序上它排在 LX 脚本之后（脚本 priority 10 压过种子权重）：脚本
          // 先试，脚本都不给才轮到它 —— 这正是「脚本失败回落内置链路」。
          SourceSpec(
            id: 'kuwo.music',
            platform: '酷我音乐',
            name: '车机签名',
            desc: 'mobi.kuwo.cn · 音乐签名口（320K / 无损）',
            seed: 70,
            accepts: kwMusicRid,
            fetch: (rid) => _kuwo.carSign(kwMusicIdOf(rid), br: '320kmp3'),
            fetchQuality: (rid, quality) => _kwMusicLink(rid, quality),
            fetchExact: (rid, quality) =>
                _kwMusicLink(rid, quality, exact: true),
          ),
        ];
    // 声明式链路排在写死链路之后。它们的 id 与写死的不重名（重名在
    // parseSourceRuleSet 里就被挡了），所以排序仍然只看权重。
    specs = <SourceSpec>[
      ...baseSpecs,
      // 外部注入的写死链路（自建库这类「地址得运行时才能知道」的源）。
      ...extraSpecs,
      ...extraRules.map(_specFromRule),
    ];
    // 取消「内置音乐兜底」时，把写死在 baseSpecs 里的酷我音乐链也摘掉；
    // 听书那几条（酷我畅听 / 回声 / 蜻蜓…）不属于音乐兜底，保持不动。
    if (!includeMusicBuiltin) {
      specs.removeWhere((s) => s.id == 'kuwo.music');
    }
    for (final s in specs) {
      _stats[s.id] = SourceStat();
    }
  }

  /// 酷我音乐链路的带档位取链：`ladderFor(kuwo, …)` 从高到低试 br。
  ///
  /// 与听书那三条的区别：那三条是「同一份母带的不同签名出口」，档位无意义；
  /// 这里档位是用户偏好，退档顺序必须按 [MusicQuality.ladderFor] 走，不能自己
  /// 决定先给 128K。
  Future<SourceLink> _kwMusicLink(
    String rid,
    MusicQuality quality, {
    bool exact = false,
  }) async {
    Object? last;
    for (final level in MusicQuality.ladderFor(
      MusicPlatform.kuwo,
      quality,
      exact: exact,
    )) {
      try {
        return SourceLink(
          await _kuwo.carSign(kwMusicIdOf(rid), br: _kuwoBrFor(level)),
          quality: level,
        );
      } on Object catch (error) {
        last = error;
      }
    }
    throw last is SourceException
        ? last
        : SourceException('酷我音乐换链失败：$last', kind: SourceErrorKind.parse);
  }

  /// 酷我链接口的签名有效期约 20 分钟，缓存窗口必须小于它。
  static const directLinkTtl = Duration(minutes: 18);

  /// 直链使用余量：剩 30 秒就当成已过期，重新解析。
  ///
  /// 不留这个余量会出现「缓存里还剩 2 秒，播放器一拉就 403」——解析本身也要
  /// 几百毫秒到几秒，等播放器真开始拉，地址已经死了。30 秒是「一次解析 +
  /// 一次播放器握手」的宽松上限。
  static const urlExpiryMargin = Duration(seconds: 30);

  /// 风控冷却：被 412 / 403 / 429 顶回来时，60 秒内不再碰这条链路。
  static const riskCooldown = Duration(seconds: 60);

  /// 网络抖动的冷却要短得多：可能只是一次握手失败，20 秒后值得再试。
  static const networkCooldown = Duration(seconds: 20);

  /// 冷却上限。源站可在 `Retry-After` 里给更长的时间，但不许超过 15 分钟 ——
  /// 一条链路因为一次离奇响应被雪藏半天，等于把它从调度里删了。
  static const maxCooldown = Duration(minutes: 15);

  /// 听书试听残片判定线（字节）。音乐可能本来很短，由播放器核对目录时长。
  ///
  /// 酷我对「第三方发行」专辑只放 181521 字节的人声提示片（「请在官方手机端
  /// 播放」那几句，约 11 秒），真正的单回母带是 15–30MB。这一步判定放在
  /// 播放器之前，是因为字节数现在就能拿到（Content-Range），而时长要等
  /// just_audio 加载完 —— 先拦住，用户就永远不会听到那句提示。
  static const minMediaBytes = 1500000;

  late final HttpClient _client;

  /// 缓存命中的直链是否要再验一次死活（Range 探测）。默认关：单元测试与
  /// 离线路径不该因为这一下额外请求失败；宿主（main）打开它。
  final bool verifyCachedUrls;
  late final ByteProbe _probe;

  /// 注入过假的字节探针（测试用）：此时只问「多大」，跳过容器解析。
  late final bool _customProbe;

  /// 测试注入：直接给「这条链路的回包是什么」。null = 真去探。
  final MediaProbeFn? mediaProbe;
  late final KuwoEndpoints _kuwo;
  late final MekuiEndpoints _mekui;
  late final QtfmCatalog _qtfm;
  late final BiliEndpoints _bili;

  final _stats = <String, SourceStat>{};
  final _cache = <String, _Cached>{};

  /// 正在解析中的 rid。预取与点播撞车时只发一轮请求。
  final _inFlight = <String, Future<Resolved>>{};

  /// 每个在飞任务是按哪一档发起的。档位不同就不能复用那一轮：预取按默认档
  /// 换来的直链，用户临时切成无损后不能拿它顶数。
  final _inFlightQuality = <String, MusicQuality?>{};

  /// 每个在飞任务是否要求「精确档位」。精确体检 / 跨平台换源与正常播放的
  /// 语义不同：前者不许链路自己降级，后者会把降级结果如实带回来。两轮不能
  /// 互相复用。
  final _inFlightExact = <String, bool>{};

  /// 直链缓存上限（条）。每条只有 url + 时间戳，200 条不到几十 KB。
  static const _cacheLimit = 200;
  Timer? _saveTimer;

  bool ready = false;

  final _readySignal = Completer<void>();

  /// init() 完成后 resolve。预取要等权重读完（顺序定了才值得预取）。
  Future<void> get whenReady => _readySignal.future;

  /// 已接入的链路，按权重种子排列（真正的顺序见 [order]）。
  late final List<SourceSpec> specs;

  /// 探测过但接不进来的第三方站 —— 每条都附实测证据，UI 里如实显示，
  /// 不再含糊地写「未接入」。这些站不进调度，也不计权重。
  static const probes = <PlatformProbe>[
    PlatformProbe(
      '喜马拉雅',
      'm.ximalaya.com',
      ProbeStatus.risk,
      '首页 200 可达；web 搜索返回 riskLevel 5「risk invalid」，'
          'mobile 专辑接口 ret -1 —— 需设备指纹/登录态',
    ),
    PlatformProbe(
      '懒人听书',
      'm.lrts.me',
      ProbeStatus.noApi,
      'H5 首页 200（209KB）可达；无公开 JSON 接口，列表由前端渲染',
    ),
    PlatformProbe(
      '小十听书',
      'ting13.cc',
      ProbeStatus.blocked,
      'https 403（WAF），http 301 强跳 https',
    ),
    PlatformProbe(
      '小凡听书',
      'ysts.cc',
      ProbeStatus.blocked,
      'https 403（WAF），http 301 强跳 https',
    ),
    PlatformProbe(
      '小体听书',
      'azybk.tingyou8.vip',
      ProbeStatus.blocked,
      '308 跳转后 200 但响应体 0 字节（CDN 空回）',
    ),
    PlatformProbe(
      '猫手听书',
      '70ts.net',
      ProbeStatus.dead,
      'DNS 到 Cloudflare，但 10s 内 0 字节超时',
    ),
    PlatformProbe(
      '听78',
      '78ting.com',
      ProbeStatus.dead,
      'DNS 到 Cloudflare，TLS 握手被 reset',
    ),
    PlatformProbe('小兰听书', 'wyts.cc', ProbeStatus.dead, '域名不解析（getaddrinfo 失败）'),
    PlatformProbe(
      '小蜻听书',
      'qtingshu.cn',
      ProbeStatus.dead,
      '域名不解析（getaddrinfo 失败）',
    ),
    PlatformProbe(
      '幻听网',
      'huan-ting.com',
      ProbeStatus.dead,
      '域名不解析（getaddrinfo 失败）',
    ),
  ];

  /// 把一条声明式规则接成可调度的链路。
  ///
  /// 规则自己只知道「怎么拼 URL、从哪个字段取地址」，HTTP 归调度器出 ——
  /// 这样规则跑的是同一个配好超时的 [HttpClient]，而不是每套规则各建一个。
  SourceSpec _specFromRule(SourceRule rule) => SourceSpec(
    id: rule.id,
    platform: rule.platform,
    name: rule.name,
    desc: rule.desc,
    seed: rule.seed,
    trustedMaster: rule.trustedMaster,
    fromRule: true,
    headers: rule.playHeaders,
    accepts: rule.accepts == null ? null : (rid) => rule.accepts!.hasMatch(rid),
    fetch: (rid) async {
      try {
        return await rule.resolve(_ruleGet, rid);
      } on SourceRuleError catch (e) {
        throw SourceException(
          e.message,
          kind: _ruleErrorKind(e.kind),
          retryAfter: e.retryAfter,
        );
      }
    },
  );

  /// 规则源的 HTTP 出口。状态码在这里就先分好类，别让 403 一路走到播放器
  /// 才被当成「解析失败」记进权重。
  Future<String> _ruleGet(Uri uri, Map<String, String> headers) async {
    final req = await _client.getUrl(uri).timeout(const Duration(seconds: 8));
    headers.forEach(req.headers.set);
    final resp = await req.close().timeout(const Duration(seconds: 8));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      // 429 / 503 常带 Retry-After（秒数或 HTTP 日期）。只有秒数这种形态才
      // 采信：日期要按本机时钟解释，车机/模拟器的时钟不可靠，算出来的等待
      // 可能是负数或半年。
      final raw = resp.headers.value('retry-after');
      final seconds = raw == null ? null : int.tryParse(raw.trim());
      throw SourceRuleError(
        '规则源 HTTP ${resp.statusCode}',
        kind: switch (resp.statusCode) {
          403 || 412 || 429 => RuleErrorKind.risk,
          404 || 410 || 416 => RuleErrorKind.invalidUrl,
          _ => RuleErrorKind.parse,
        },
        retryAfter: seconds == null || seconds <= 0
            ? null
            : Duration(seconds: seconds),
      );
    }
    return body;
  }

  static SourceErrorKind _ruleErrorKind(RuleErrorKind kind) => switch (kind) {
    RuleErrorKind.parse => SourceErrorKind.parse,
    RuleErrorKind.invalidUrl => SourceErrorKind.invalidUrl,
    RuleErrorKind.network => SourceErrorKind.network,
    RuleErrorKind.risk => SourceErrorKind.riskControl,
  };

  SourceStat stat(String id) => _stats[id]!;

  /// 只读诊断用：还没测过的链路返回 null，不抛。
  ///
  /// [stat] 走 `!`，因为它只该被「刚刚 resolve 过的那条链路」调用；设置页
  /// 的链路面板不一样，它要能对着一次都没试过的链路也画出进度。
  SourceStat? statOf(String id) => _stats[id];

  /// 社区脚本是否排在内置链路之前（设置 →「音源优先级」的唯一开关）。
  ///
  /// 默认 true：用户亲手导入的脚本是明示指令（见 [SourceSpec.priority]）。
  /// 关掉它等于把脚本降成兜底 —— 内置链路全试完仍拿不到直链，才轮到脚本。
  /// 两种只是先后，谁都不会被永久排除。
  bool scriptsFirst = true;

  /// 改先后顺序。下一次 [order] 就生效，不碰直链缓存也不清冷却。
  void setScriptsFirst(bool value) {
    if (scriptsFirst == value) return;
    scriptsFirst = value;
  }

  /// 「按体检结果排序」定下的链路顺序（sourceId 列表，只含链路不含档位）。
  ///
  /// 空 = 没定过，一切照旧走 [order] 那三层。非空时它压在最上面：体检是一轮
  /// 全平台真跑，比平时零散的播放样本可靠，所以它盖过明示优先级与学来的权重 ——
  /// 用户按下「排序」就是要一个确定的顺序，再被历史权重打乱等于白按。
  List<String> manualOrder = <String>[];

  /// 换了顺序就立刻生效（下一次 [order]），并落盘给下次启动。
  Future<void> setManualOrder(List<String> ids) async {
    manualOrder = List<String>.of(ids);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('src.order.v1', ids.join('\n'));
    } catch (_) {
      // 顺序是优化项，写不进去也不能影响播放。
    }
  }

  /// 退回自动排序（三层权重），并清掉盘上的那份。
  Future<void> clearManualOrder() async {
    manualOrder = <String>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('src.order.v1');
    } catch (_) {}
  }

  int _manualRank(SourceSpec spec) {
    final i = manualOrder.indexOf(spec.id);
    return i < 0 ? 1 << 20 : i;
  }

  /// 明示优先级的实际值：社区脚本在「内置优先」时被压到负值。
  ///
  /// 不直接改 [SourceSpec.priority] 是因为它属于链路的声明（谁写的、什么
  /// 意图），用户的开关属于运行时，混在一起就分不清「脚本被降级」和
  /// 「脚本自己要求低优先级」了。
  int _priorityOf(SourceSpec spec) {
    if (!spec.id.startsWith(kLxSpecPrefix)) return spec.priority;
    return scriptsFirst ? spec.priority : -spec.priority;
  }

  /// 真正的尝试顺序：明示优先级 → 学来的权重（可用性、延迟）→ 种子。
  ///
  /// 只有第一层给人动（脚本优先/兜底）；后两层全自动，没有手选基座。
  List<SourceSpec> order() {
    final list = [...specs];
    list.sort(_compare);
    return list;
  }

  int _compare(SourceSpec a, SourceSpec b) {
    // 体检排序压在最上面：用户按过一次「排序」，那就是他要的顺序。
    final ma = _manualRank(a), mb = _manualRank(b);
    if (ma != mb) return ma.compareTo(mb);
    // 明示优先级排在最前面：它是用户的指令，不该被历史权重盖掉
    // （理由见 [SourceSpec.priority] 与 [_priorityOf]）。
    final pa = _priorityOf(a), pb = _priorityOf(b);
    if (pa != pb) return pb.compareTo(pa);
    final sa = _stats[a.id]!, sb = _stats[b.id]!;
    // 有实测数据的排在没测过的前面：未知不该盖过实测。唯一例外是「测过但
    // 一次都没成」——0/N 的链路不该排在还没机会证明自己的 0/0 前面。
    if ((sa.samples > 0) != (sb.samples > 0)) {
      final tested = sa.samples > 0 ? sa : sb;
      if (tested.ok == 0) {
        return sa.samples > 0 ? 1 : -1;
      }
      return sa.samples > 0 ? -1 : 1;
    }
    final byAvail = sb.availability.compareTo(sa.availability);
    if (byAvail != 0) return byAvail;
    final byLatency = sa.lastMs.compareTo(sb.lastMs);
    if (byLatency != 0) return byLatency;
    return b.seed.compareTo(a.seed);
  }

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final s in specs) {
        final st = _stats[s.id]!;
        st.ok = prefs.getInt('src.${s.id}.ok') ?? 0;
        st.fail = prefs.getInt('src.${s.id}.fail') ?? 0;
        st.lastMs = prefs.getInt('src.${s.id}.ms') ?? 0;
        st.lastError = prefs.getString('src.${s.id}.err');
      }
      final order = prefs.getString('src.order.v1');
      if (order != null && order.isNotEmpty) {
        manualOrder = order.split('\n').where((e) => e.isNotEmpty).toList();
      }
    } catch (e) {
      debugPrint('音源权重载入失败: $e');
    }
    ready = true;
    if (!_readySignal.isCompleted) _readySignal.complete();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        for (final s in specs) {
          final st = _stats[s.id]!;
          await prefs.setInt('src.${s.id}.ok', st.ok);
          await prefs.setInt('src.${s.id}.fail', st.fail);
          await prefs.setInt('src.${s.id}.ms', st.lastMs);
          final e = st.lastError;
          if (e == null) {
            await prefs.remove('src.${s.id}.err');
          } else {
            await prefs.setString('src.${s.id}.err', e);
          }
        }
      } catch (_) {
        // 权重是优化项，写不进去也不能影响播放。
      }
    });
  }

  /// 清掉所有链路的冷却（回前台/手动重试用），但保留 ok/fail/lastMs/权重：
  /// 冷却说的是「这一分钟别碰」，恢复播放时应该立刻放行；学到的长期可用性
  /// 仍然是排序依据，不能被一次 resume 抹掉。
  void clearCooldowns() {
    for (final st in _stats.values) {
      st
        ..cooldownUntil = null
        ..cooldownReason = null;
    }
  }

  void _recordOk(SourceSpec s, int ms) {
    _stats[s.id]!
      ..ok += 1
      ..lastMs = ms
      ..lastError = null
      ..lastAt = DateTime.now();
    _clearCooldown(s);
    _scheduleSave();
  }

  /// 成功就是「它现在能用」的直接证据，冷却没有理由继续挂着。
  void _clearCooldown(SourceSpec s) {
    final st = _stats[s.id]!;
    if (st.cooldownUntil == null) return;
    st
      ..cooldownUntil = null
      ..cooldownReason = null;
  }

  void _recordFail(
    SourceSpec s,
    String err, {
    SourceErrorKind kind = SourceErrorKind.parse,
    Duration? retryAfter,
  }) {
    final st = _stats[s.id]!;
    // 风控 / 网络抖动说的是「这一轮不行」，不是「这条链路不行」：不记进分母，
    // 只把最后一次错误留作诊断。
    if (kind.countsAsFailure) st.fail += 1;
    st
      ..lastError = err
      ..lastAt = DateTime.now();
    // 只有「被挡回来」和「连不上」进冷却。解析字段变了、地址 404 了这类问题
    // 冷却也没用 —— 那条链路是真坏了，交给权重慢慢沉底。
    final cool = switch (kind) {
      SourceErrorKind.riskControl => retryAfter ?? riskCooldown,
      SourceErrorKind.network => retryAfter ?? networkCooldown,
      _ => null,
    };
    if (cool != null) {
      final capped = cool > maxCooldown ? maxCooldown : cool;
      st
        ..cooldownUntil = DateTime.now().add(capped)
        ..cooldownReason = err;
    }
    _scheduleSave();
  }

  /// rid → 可播直链。按权重依次试，第一个成功的即结果。
  /// 是否已有针对该 rid 的有效直链缓存。
  bool hasCached(String rid, {MusicQuality? quality}) {
    final hit = _cache[rid];
    return hit != null && hit.fresh && _wantedOk(hit, quality);
  }

  /// 本次请求的档位要不要接受这条缓存。
  ///
  /// [quality] 为 null（听书 / 规则源 / 自建库）时任何缓存都认。普通播放只要
  /// 「按同一档要来的」；精确请求还要求链路实际给出的就是那一档 —— 降级过的
  /// 直链不能拿去冒充精确档。
  static bool _wantedOk(
    _Cached hit,
    MusicQuality? quality, {
    bool exactQuality = false,
  }) {
    if (quality == null) return true;
    if (hit.wanted != quality) return false;
    return !exactQuality || hit.actual == quality;
  }

  /// 缓存里这条直链的过期时刻（诊断/测试用；没有缓存返回 null）。
  DateTime? cachedExpiry(String rid) => _cache[rid]?.expiresAt;

  /// 某条链路还要冷却多久（诊断用；没在冷却返回 null）。
  Duration? cooldownLeft(String id) => _stats[id]?.cooldownLeft;

  /// 体检专用：只试 [s] 这一条链路、这一个档位，**不写权重 / 不写直链缓存 /
  /// 不动冷却**。判据与真实播放完全一致（同一套取链入口 + 同一次 16KB 探测 +
  /// 同一个 [describeTierMismatch]），所以这里说「能用」，播放时就不会因为
  /// 「其实拿不到这一档」而卡住。
  ///
  /// [quality] 为 null 表示这条链路没有档位概念（听书源）。
  Future<SourceProbeResult> probeSource(
    SourceSpec s,
    String rid, {
    MusicQuality? quality,
    bool exact = true,
    int? expectedSeconds,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final SourceLink link;
      if (quality == null) {
        link = s.fetchLink != null
            ? await s.fetchLink!(rid)
            : SourceLink(await s.fetch(rid));
      } else if (exact && s.fetchExact != null) {
        link = await s.fetchExact!(rid, quality);
      } else if (s.fetchQuality != null) {
        link = await s.fetchQuality!(rid, quality);
      } else {
        link = SourceLink(await s.fetch(rid));
      }
      final result = await probeAndValidateLink(
        link.url,
        quality: quality,
        reported: link.quality,
        headers: <String, String>{...s.headers, ...link.headers},
        exact: exact,
        expectedSeconds: expectedSeconds,
        rid: rid,
      );
      sw.stop();
      return SourceProbeResult(
        ok: result.ok,
        url: result.url,
        quality: result.quality,
        probe: result.probe,
        measured: result.measured,
        mismatch: result.mismatch,
        ms: sw.elapsedMilliseconds,
        error: result.error,
      );
    } catch (e) {
      sw.stop();
      return SourceProbeResult(
        ok: false,
        ms: sw.elapsedMilliseconds,
        error: e is SourceException ? e.message : '$e',
      );
    }
  }

  /// 单链接探测 + 校验：判断这条直链「是不是能播 / 到底是什么档」。
  ///
  /// 抽出来给三个调用点共用（体检、智能换源逐点尝试、LX 单脚本解析）：
  /// 判定口径一旦分叉，就会出现「体检说能用、播放却卡住」这种最伤人的错。
  ///
  /// [quality] 为 null = 这条链路没有档位概念（听书源）。[reported] 是链路
  /// 自报的档位；[exact] 为 false 时以自报档位为准（诚实降级的链不算错）。
  /// **档位不符只会返回 [SourceProbeResult.mismatch]，不会把平台/脚本判死**。
  Future<SourceProbeResult> probeAndValidateLink(
    String url, {
    MusicQuality? quality,
    MusicQuality? reported,
    Map<String, String> headers = const <String, String>{},
    bool exact = true,
    int? expectedSeconds,
    String? rid,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final parsed = Uri.tryParse(url);
      if (parsed == null ||
          (parsed.scheme != 'http' && parsed.scheme != 'https') ||
          parsed.host.isEmpty) {
        throw SourceException('无效直链: $url', kind: SourceErrorKind.invalidUrl);
      }
      // 体检一定要探：它报的就是「回包到底是什么」，字节数只有探测给得出。
      final probe = await _probeMedia(url, headers);
      final bytes = probe?.bytes;
      final bitrate = probe?.bitrate;
      final seconds = bytes != null && bitrate != null && bitrate > 0
          ? bytes * 8 / (bitrate * 1000)
          : null;
      final knownPreview =
          expectedSeconds != null &&
          expectedSeconds > 0 &&
          seconds != null &&
          seconds < 120 &&
          expectedSeconds - seconds > 3 &&
          seconds * 4 < expectedSeconds * 3;
      if (bytes != null &&
          bytes < minMediaBytes &&
          ((rid != null && MusicPlatform.fromRid(rid) == null) ||
              knownPreview)) {
        throw SourceException(
          '试听残片 ${(bytes / 1024).round()}KB',
          kind: SourceErrorKind.invalidUrl,
        );
      }
      MusicQuality? measured;
      String? mismatch;
      if (probe != null) {
        final base = reported ?? quality;
        if (base != null) measured = measuredQualityOf(probe, base);
        if (quality != null) {
          // exact=true 时链路不许降级，仍按请求档严格核对；否则以链路如实回报的
          // 档位为准，别拿 MP3 去对 FLAC 的判据。
          final expectedTier = exact ? quality : (reported ?? quality);
          mismatch = describeTierMismatch(expectedTier, probe);
          if (mismatch != null && exact) {
            throw SourceException(
              '档位不符：$mismatch',
              kind: SourceErrorKind.invalidUrl,
            );
          }
        }
      }
      sw.stop();
      return SourceProbeResult(
        ok: true,
        url: url,
        quality: reported,
        probe: probe,
        measured: measured,
        mismatch: mismatch,
        ms: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return SourceProbeResult(
        ok: false,
        ms: sw.elapsedMilliseconds,
        error: e is SourceException ? e.message : '$e',
      );
    }
  }

  /// rid → 可播直链。
  /// [excludedSourceIds] 在本轮播放尝试中已试过但实际加载失败的链路集合。
  /// [forceRefresh] 为 true 时忽略缓存直接重新解析。
  Future<Resolved> resolve(
    String rid, {
    Set<String>? excludedSourceIds,
    bool forceRefresh = false,
    MusicQuality? quality,
    bool exactQuality = false,
    bool Function()? isCancelled,
  }) => _resolve(
    rid,
    excludedSourceIds: excludedSourceIds,
    forceRefresh: forceRefresh,
    countStats: true,
    quality: quality,
    exactQuality: exactQuality,
    isCancelled: isCancelled,
  );

  /// [countStats] = false 时不动权重统计：预取是 App 自己的小动作，
  /// 它失败了不该让某条链路在用户面前掉分（否则「预取失败」会把可用性
  /// 越拉越低，而「预取成功」又从不加分 —— 一边倒的偏斜）。
  Future<Resolved> _resolve(
    String rid, {
    Set<String>? excludedSourceIds,
    bool forceRefresh = false,
    required bool countStats,
    MusicQuality? quality,
    bool exactQuality = false,
    bool Function()? isCancelled,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    if (cancelled()) {
      throw const SourceException('已取消解析', kind: SourceErrorKind.network);
    }
    if (forceRefresh) {
      return _resolveNow(
        rid,
        excludedSourceIds: excludedSourceIds,
        countStats: countStats,
        quality: quality,
        exactQuality: exactQuality,
        isCancelled: isCancelled,
      );
    }

    final hit = _cache[rid];
    // 档位对不上就当没缓存：128k 的直链拿去播无损是静默降级，用户选了无损却
    // 听到 128k，比多等 300ms 重换一次糟得多。
    if (hit != null &&
        hit.fresh &&
        _wantedOk(hit, quality, exactQuality: exactQuality)) {
      if (excludedSourceIds == null ||
          !excludedSourceIds.contains(hit.sourceId)) {
        // 缓存的 sourceId 必须还在当前链路表里。远程规则下发可能把某条链路
        // 删掉；这时拿 specs.first 的 headers 去播别的源的直链会带错
        // Referer/UA（B 站最明显）。找不到就按未命中处理，重解析一次。
        final spec = specs.where((s) => s.id == hit.sourceId).firstOrNull;
        if (spec == null) {
          _cache.remove(rid);
        } else {
          final effectiveHeaders = hit.headers.isEmpty
              ? spec.headers
              : hit.headers;
          // 缓存命中也验一下死活：TTL 内被源站提前作废的地址很常见。
          if (!verifyCachedUrls ||
              await probeAlive(hit.url, effectiveHeaders)) {
            return Resolved(
              hit.url,
              spec,
              hit.ms,
              headers: effectiveHeaders,
              expiresAt: hit.expiresAt,
              quality: hit.actual,
            );
          }
          _cache.remove(rid);
        }
      }
    }

    // 同一个 rid 正在解析（预取与用户点播撞车）时复用那一轮，不重复发请求。
    // 只有「允许全部链路」的调用才走复用：带排除集的调用语义不同。
    final reusable = excludedSourceIds == null || excludedSourceIds.isEmpty;
    if (reusable) {
      final pending = _inFlight[rid];
      if (pending != null &&
          _inFlightQuality[rid] == quality &&
          _inFlightExact[rid] == exactQuality) {
        return pending;
      }
    }
    final task = _resolveNow(
      rid,
      excludedSourceIds: excludedSourceIds,
      countStats: countStats,
      quality: quality,
      exactQuality: exactQuality,
      isCancelled: isCancelled,
    );
    if (reusable) {
      _inFlight[rid] = task;
      _inFlightQuality[rid] = quality;
      _inFlightExact[rid] = exactQuality;
      // 先把错误吞进一个专门的 void 分支再收尾：直接对 task 挂 whenComplete
      // 会派生出一个同样失败的 Future，没人 await 就成了未捕获异步异常。
      final settled = task.then<void>((_) {}, onError: (Object _) {});
      // 注意用语句块收尾：`() => _inFlight.remove(rid)` 会把刚存进去的那个
      // 失败 Future 当返回值交还给 whenComplete 并再次抛出 —— 那就白吞了。
      unawaited(
        settled.whenComplete(() {
          // 只收自己那一轮：换过档之后同一 rid 可能已经有一轮新的在飞。
          if (identical(_inFlight[rid], task)) {
            _inFlight.remove(rid);
            _inFlightQuality.remove(rid);
            _inFlightExact.remove(rid);
          }
        }),
      );
    }
    return task;
  }

  Future<Resolved> _resolveNow(
    String rid, {
    Set<String>? excludedSourceIds,
    bool countStats = true,
    MusicQuality? quality,
    bool exactQuality = false,
    bool Function()? isCancelled,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    if (cancelled()) {
      throw const SourceException('已取消解析', kind: SourceErrorKind.network);
    }
    final errors = <String>[];
    final cooled = <SourceSpec>[];

    Future<Resolved?> attempt(SourceSpec s) async {
      final sw = Stopwatch()..start();
      try {
        // 有档位就走带档位的入口：链路自己沿 ladder 往下退，并把「实际拿到
        // 哪一档」报回来 —— 报告档位，界面才有机会说清「你要无损，这次只有
        // 320k」，而不是让用户以为无损在放。
        // exactQuality：跨平台换源要「只问这一档」，链路不许自己往下退。
        Future<SourceLink> linkFor() async {
          if (quality == null) {
            if (s.fetchLink != null) return s.fetchLink!(rid);
            return SourceLink(await s.fetch(rid));
          }
          if (exactQuality && s.fetchExact != null) {
            return s.fetchExact!(rid, quality);
          }
          if (s.fetchQuality != null) return s.fetchQuality!(rid, quality);
          if (s.fetchQuality == null && s.fetchLink != null) {
            return s.fetchLink!(rid);
          }
          return SourceLink(await s.fetch(rid));
        }

        final link = await linkFor();
        final url = link.url;
        final effectiveHeaders = link.headers.isEmpty
            ? s.headers
            : (s.headers.isEmpty
                ? link.headers
                : <String, String>{...s.headers, ...link.headers});
        sw.stop();
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            (parsed.scheme != 'http' && parsed.scheme != 'https') ||
            parsed.host.isEmpty) {
          throw SourceException('无效直链: $url', kind: SourceErrorKind.invalidUrl);
        }
        // 拿到直链还不算数：酷我会给一条「请在官方手机端播放」的人声提示片
        // （181521B ≈ 11 秒），它是一条能正常加载、正常播放的 mp3 —— 播放器
        // 分辨不出来。所以在这里先按总字节数把假源剔除，换下一条链路。
        // 探测也要带该链路的请求头：B 站的 .m4s 不带 Referer 直接 403，
        // 那样探不到字节数，等于白花一次判断。
        // 拿到直链还不算数，得知道它到底是什么。以前 trustedMaster 直接跳过
        // 探测 —— 于是「请求无损、回 1.6MB AAC」的虚标一路过关。现在只要带
        // 了档位，无论链路自不自称 trusted 都探一次（一次 Range 读 16KB）。
        final probe = (quality != null || !s.trustedMaster)
            ? await _probeMedia(url, effectiveHeaders)
            : null;
        final bytes = probe?.bytes;
        if (bytes != null &&
            bytes < minMediaBytes &&
            MusicPlatform.fromRid(rid) == null) {
          throw SourceException(
            '试听残片 ${(bytes / 1024).round()}KB',
            kind: SourceErrorKind.invalidUrl,
          );
        }
        if (probe != null && quality != null) {
          // exactQuality=true（体检 / 跨源精确档）仍严格核对用户点名的档；
          // 正常播放按链路回报的实际档核对，让诚实的降级链通过。
          final expectedTier =
              exactQuality ? quality : (link.quality ?? quality);
          final why = describeTierMismatch(expectedTier, probe);
          if (why != null) {
            throw SourceException(
              '档位不符：$why',
              kind: SourceErrorKind.invalidUrl,
            );
          }
        }
        // 解析成功即落缓存：预取来的直链等真正播放时直接命中，不必等
        // markAudioLoaded（那是「播放器真的播起来了」的统计口径）。
        // 顺手把冷却摘掉：这条链路刚刚没被挡，没理由下一首还先跳过它。
        _clearCooldown(s);
        final expiresAt = _remember(
          rid,
          url,
          s,
          sw.elapsedMilliseconds,
          wanted: quality,
          actual: link.quality,
          headers: effectiveHeaders,
        );
        return Resolved(
          url,
          s,
          sw.elapsedMilliseconds,
          headers: effectiveHeaders,
          expiresAt: expiresAt,
          quality: link.quality,
        );
      } catch (e) {
        sw.stop();
        excludedSourceIds?.add(s.id);
        if (countStats) {
          _recordFail(
            s,
            '$e',
            kind: classifyResolveError(e),
            retryAfter: retryAfterOf(e),
          );
        }
        errors.add('${s.label}: $e');
        return null;
      }
    }

    for (final s in order()) {
      // 用户切歌后立刻放弃：绝不霸占正在跑的脚本/网络，也不把旧结果写回缓存。
      if (cancelled()) {
        throw const SourceException('已取消解析', kind: SourceErrorKind.network);
      }
      if (!s.handles(rid)) {
        continue;
      }
      if (excludedSourceIds != null && excludedSourceIds.contains(s.id)) {
        continue;
      }
      // 冷却中的链路先跳过。冷却不是失败，所以本地不计任何账。
      if (_stats[s.id]!.cooling) {
        cooled.add(s);
        continue;
      }
      final hit = await attempt(s);
      if (cancelled()) {
        throw const SourceException('已取消解析', kind: SourceErrorKind.network);
      }
      if (hit != null) return hit;
    }

    // 一圈下来全被冷却挡着：用户按了播放，空手回去是最差的结果。
    // 与其报「都在冷却」，不如按顺序再撞一次 —— 最坏情况就是再吃一个 429。
    for (final s in cooled) {
      if (excludedSourceIds != null && excludedSourceIds.contains(s.id)) {
        continue;
      }
      final left = _stats[s.id]!.cooldownLeft?.inSeconds ?? 0;
      errors.add('${s.label}: 冷却中（${left}s），仍试了一次');
      final hit = await attempt(s);
      if (hit != null) return hit;
    }

    throw SourceException(errors.isEmpty ? '没有可用的音源' : errors.join('；'));
  }

  /// 预加载用：和 [resolve] 走同一条链路，但不动权重统计。
  ///
  /// 理由与 [prefetch] 相同 —— 预加载是 App 自己的小动作，它失败了不该让
  /// 某条链路在用户面前掉分。
  Future<Resolved> resolveForCache(
    String rid, {
    MusicQuality? quality,
    Set<String>? excludedSourceIds,
  }) => _resolve(
    rid,
    countStats: false,
    quality: quality,
    excludedSourceIds: excludedSourceIds,
  );

  /// 后台预取：把下一回的直链提前换好，切集时命中缓存就是零等待。
  ///
  /// 失败静默 —— 预取只是省时间，不承担「这一集能不能播」的判断，也不该
  /// 在 UI 上留下任何痕迹。
  void prefetch(String rid, {MusicQuality? quality}) {
    // 权重还没读完时顺序未定，这时候预取可能白跑一趟，等 init 完再来。
    if (!ready) return;
    if (rid.isEmpty ||
        hasCached(rid, quality: quality) ||
        _inFlightExact.containsKey(rid)) {
      return;
    }
    unawaited(() async {
      try {
        await _resolve(rid, countStats: false, quality: quality);
      } catch (_) {
        // 预取失败不算错：真正播放时还会完整试一遍，也不该记进权重。
      }
    }());
  }

  /// 预热域名解析。首次冷启动的第一条请求要 2.9s、第二条只要 1.2s，
  /// 差的 ~1.7s 全在 DNS + TLS 握手上，提前 lookup 能把这段挪到用户点之前。
  void warmup() {
    for (final host in const [
      'm.mekui.com',
      'm.shuyinfm.com',
      'mobi.kuwo.cn',
      'antiserver.kuwo.cn',
      // 封面图床也一起预热：首页/发现的首屏全是封面，先解析完 DNS 能让
      // 第一批图少等一次冷解析（只 lookup，不发请求，也不建 TLS）。
      'p1.music.126.net',
      'p2.music.126.net',
      'imge.kugou.com',
      'y.gtimg.cn',
      'img2.kuwo.cn',
    ]) {
      unawaited(
        InternetAddress.lookup(host).then((_) {}, onError: (Object _) {}),
      );
    }
  }

  /// 写缓存并维持 LRU 上限：2775 集全听一遍也不会把内存撑爆。
  ///
  /// 返回这条地址的过期时刻，让调用方能把它一路带到 [Resolved.expiresAt]。
  DateTime _remember(
    String rid,
    String url,
    SourceSpec spec,
    int ms, {
    MusicQuality? wanted,
    MusicQuality? actual,
    Map<String, String> headers = const <String, String>{},
  }) {
    final at = DateTime.now();
    final expiresAt = at.add(spec.lifetime ?? directLinkTtl);
    _cache[rid] = _Cached(
      url,
      at,
      expiresAt,
      spec.id,
      ms,
      wanted: wanted,
      actual: actual,
      headers: headers,
    );
    if (_cache.length <= _cacheLimit) return expiresAt;
    String? oldestKey;
    DateTime? oldestAt;
    for (final e in _cache.entries) {
      if (oldestAt == null || e.value.at.isBefore(oldestAt)) {
        oldestAt = e.value.at;
        oldestKey = e.key;
      }
    }
    if (oldestKey != null) _cache.remove(oldestKey);
    return expiresAt;
  }

  /// 诊断/计时台用：直接问一次某条直链的字节数（探测本身就有超时保护）。
  Future<int?> probeBytes(String url) => _probe(url);

  /// 问一次「这条直链总共多大」。
  ///
  /// 只要 1 个字节，代价极小：服务端在 Content-Range 里给的 total 就够用，
  /// 退一步用 Content-Length。问不出来（不支持 Range、网络抖动）返回 null
  /// —— 放行优先，宁可漏判也不要把本来能播的源挡在外面。
  Future<int?> _httpProbe(String url) => _probeBytes(url, const {});

  Future<int?> _probeBytes(String url, Map<String, String> headers) async =>
      (await _probeMedia(url, headers))?.bytes;

  /// 一次 Range 请求同时问出「多大」和「是什么」。
  ///
  /// 只要前 16KB：FLAC 的 STREAMINFO 在第 18 字节，mp3 帧头就在 ID3 之后，
  /// m4a 的 ftyp 在第 4 字节 —— 都在这段里。服务端不支持 Range 时会整份
  /// 往下灌，所以读满 16KB 就主动断开（不会把 113MB 的无损拖下来）。
  Future<MediaProbe?> _probeMedia(
    String url,
    Map<String, String> headers,
  ) async {
    // 测试注入了假探针：只问字节数，跳过容器解析（没有真网络可读）。
    if (mediaProbe != null) return mediaProbe!(url, headers);
    if (_customProbe) return MediaProbe(bytes: await _probe(url));
    return probeMedia(_client, url, headers: headers);
  }

  /// 一次 Range 请求问出「多大 + 是什么」。别的模块（LX 脚本测试）也用它，
  /// 所以做成静态、自带 client。
  static Future<MediaProbe?> probeMedia(
    HttpClient client,
    String url, {
    Map<String, String> headers = const <String, String>{},
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-16383');
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(timeout);
      final status = resp.statusCode;
      // 只认 200/206：错误响应带的 Content-Length 不是音频的真实大小，
      // 拿它当证据会把能播的源误杀（测试环境的假 HttpClient 就返回 400 + 0）。
      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        await resp.drain<void>();
        return null;
      }
      int? total;
      final range = resp.headers.value(HttpHeaders.contentRangeHeader);
      if (range != null) {
        final slash = range.lastIndexOf('/');
        if (slash >= 0) total = int.tryParse(range.substring(slash + 1));
      }
      total ??= resp.contentLength;
      final head = await _readHead(resp, 16384);
      // 0 或 -1 不是「很小」，是没问到。放行优先，宁可漏判也不误杀。
      if (total <= 0) total = null;
      if (head.isEmpty && total == null) return null;
      return parseMediaHead(head, total);
    } catch (_) {
      return null;
    }
  }

  /// 直链是否还活着（只发 `Range: bytes=0-1`，看 200/206）。
  ///
  /// 缓存命中的地址也可能在 TTL 内被源站提前作废（QQ/网易云的直链很多是
  /// 分钟级），直接交给播放器就会 404、起播失败并刷错误日志。这里先探一下，
  /// 死了就当缓存不存在、重新解析。网络抖动返回 true（宁可放行，不误杀）。
  Future<bool> probeAlive(String url, Map<String, String> headers) async {
    try {
      final req = await _client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 5));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(const Duration(seconds: 5));
      final status = resp.statusCode;
      await resp.drain<void>();
      return status == HttpStatus.ok || status == HttpStatus.partialContent;
    } catch (_) {
      return true;
    }
  }

  /// 从响应里最多读 [max] 字节就收手（不 drain，避免把大文件拖完）。 */
  static Future<Uint8List> _readHead(HttpClientResponse resp, int max) async {
    final buf = <int>[];
    try {
      await for (final chunk in resp.timeout(const Duration(seconds: 6))) {
        buf.addAll(chunk);
        if (buf.length >= max) break;
      }
    } catch (_) {
      // 读一半断了也算：能读到多少解析多少。
    }
    final n = buf.length < max ? buf.length : max;
    return Uint8List.fromList(buf.sublist(0, n));
  }

  /// 认容器：FLAC 读 STREAMINFO，mp3 读帧头，m4a 看 ftyp。认不出 format=null。 */
  static MediaProbe parseMediaHead(Uint8List head, int? total) {
    if (head.length >= 4 &&
        head[0] == 0x66 &&
        head[1] == 0x4C &&
        head[2] == 0x61 &&
        head[3] == 0x43) {
      if (head.length >= 26) {
        final sr = (head[18] << 12) | (head[19] << 4) | (head[20] >> 4);
        final ch = ((head[20] >> 1) & 0x07) + 1;
        final bits = (((head[20] & 0x01) << 4) | (head[21] >> 4)) + 1;
        return MediaProbe(
          bytes: total,
          format: 'flac',
          sampleRate: sr,
          bits: bits,
          channels: ch,
        );
      }
      return MediaProbe(bytes: total, format: 'flac');
    }
    if (head.length >= 8 &&
        head[4] == 0x66 &&
        head[5] == 0x74 &&
        head[6] == 0x79 &&
        head[7] == 0x70) {
      return MediaProbe(bytes: total, format: 'm4a');
    }
    final mp3 = _parseMp3(head);
    if (mp3 != null) {
      return MediaProbe(
        bytes: total,
        format: 'mp3',
        bitrate: mp3.$1,
        sampleRate: mp3.$2,
      );
    }
    return MediaProbe(bytes: total);
  }

  /// 跳过 ID3v2 找 mp3 帧头，回 (kbps, 采样率)；找不到回 null。 */
  static (int?, int?)? _parseMp3(Uint8List head) {
    var i = 0;
    if (head.length >= 10 &&
        head[0] == 0x49 &&
        head[1] == 0x44 &&
        head[2] == 0x33) {
      final size =
          ((head[6] & 0x7F) << 21) |
          ((head[7] & 0x7F) << 14) |
          ((head[8] & 0x7F) << 7) |
          (head[9] & 0x7F);
      i = 10 + size;
    }
    const mpeg1L3 = [
      0,
      32,
      40,
      48,
      56,
      64,
      80,
      96,
      112,
      128,
      160,
      192,
      224,
      256,
      320,
    ];
    const mpeg2L3 = [
      0,
      8,
      16,
      24,
      32,
      40,
      48,
      56,
      64,
      80,
      96,
      112,
      128,
      144,
      160,
    ];
    const srTable = <int, List<int>>{
      3: [44100, 48000, 32000],
      2: [22050, 24000, 16000],
      0: [11025, 12000, 8000],
    };
    while (i + 4 <= head.length) {
      if (head[i] == 0xFF && (head[i + 1] & 0xE0) == 0xE0) {
        final verBits = (head[i + 1] >> 3) & 0x03;
        final layer = (head[i + 1] >> 1) & 0x03;
        final brIdx = (head[i + 2] >> 4) & 0x0F;
        final srIdx = (head[i + 2] >> 2) & 0x03;
        // layer == 01 才是 Layer III
        if (layer == 0x01 && brIdx > 0 && brIdx < 15) {
          final br = verBits == 3 ? mpeg1L3[brIdx] : mpeg2L3[brIdx];
          final row = srTable[verBits];
          final sr = (row != null && srIdx < 3) ? row[srIdx] : null;
          return (br, sr);
        }
      }
      i++;
    }
    return null;
  }

  /// 让特定 rid 的缓存失效（例如播放器网络加载失败）。
  void invalidate(String rid, {String? sourceId}) {
    final hit = _cache[rid];
    if (hit != null) {
      if (sourceId == null || hit.sourceId == sourceId) {
        _cache.remove(rid);
      }
    }
  }

  /// 当且仅当音频真正成功加载进播放器时调用：计为成功并写入缓存。
  void markAudioLoaded(
    String sourceId,
    String url,
    String rid,
    int ms, {
    MusicQuality? wanted,
    MusicQuality? actual,
  }) {
    final spec = specs.firstWhere(
      (s) => s.id == sourceId,
      orElse: () => specs.first,
    );
    _recordOk(spec, ms);
    // 播放成功这一笔也要把档位带上：这里写的是「同一份直链」的第二遍缓存，
    // 少了 wanted 会让下一次同档请求全部落空、白白重换一次。
    _remember(rid, url, spec, ms, wanted: wanted, actual: actual);
  }

  /// 音源返回了 URL，但 AudioPlayer 加载失败时调用：计为失败并废弃该缓存。
  void markAudioFailed(
    String sourceId,
    String rid,
    String err, {
    SourceErrorKind? kind,
  }) {
    invalidate(rid, sourceId: sourceId);
    final spec = specs.firstWhere(
      (s) => s.id == sourceId,
      orElse: () => specs.first,
    );
    _recordFail(spec, err, kind: kind ?? classifyPlaybackError(err));
  }

  void dispose() {
    _saveTimer?.cancel();
    _client.close(force: true);
    _cache.clear();
    _inFlight.clear();
    _inFlightQuality.clear();
    _inFlightExact.clear();
  }
}
