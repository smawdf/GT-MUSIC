import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'account/bili_auth.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// 哔哩哔哩音源：把「视频的音轨」当成一回书来播。
///
/// 结构上和其它三个源不一样：B 站没有「专辑 → 单曲」API，音频藏在视频的
/// DASH 流里，一条地址 = 一个 cid。所以 rid 是复合标识 `bili:BV号:cid`，
/// 分 P 即章节，合集（ugc_season）就是整本书。
///
/// 两件必须自己做的事：
///
/// 1. **WBI 签名**。playurl 自 2023 起要 `w_rid`：参数按键名排序、值剔掉
///    `!'()*`、encodeURIComponent 拼串，末尾再拼 32 位 mixinKey 取 MD5；
///    密钥来自 `x/web-interface/nav` 的 `wbi_img`（游客也返回）。签名随
///    `wts` 每秒在变，**不能落盘**，只能现签现用。
///
/// 2. **游客指纹**。没有 buvid3/buvid4 的裸请求会被风控打回 -352 / -412，
///    和 HTTP 412 一个意思。所以先打 `x/frontend/finger/spi` 要一对游客
///    指纹（这是官方给未登录 web 用的口子），再带 Cookie 发业务请求。
///
/// 地址本身还挑身份：按桌面网页的 Referer + UA 签出来的 .m4s，换成安卓 UA
/// 去拉会被 403 —— 所以 [playHeaders] 必须一路带到播放器（SourceSpec.headers）
/// 和字节探测里，不能只在 Dart 侧请求时带。
/// ─────────────────────────────────────────────────────────────────────────────

class BiliException implements Exception {
  final String message;

  /// true = 这一轮被风控挡下（-352 / -412 / -509，或 HTTP 412/403/429）。
  /// 调度器据此不把这次失败记进链路权重 —— 换个游客指纹通常就能恢复，
  /// 和「这条链路坏了」不是一回事，见 source.dart 的 SourceErrorKind。
  final bool risk;

  const BiliException(this.message, {this.risk = false});
  @override
  String toString() => '哔哩哔哩：$message';
}

/// WBI 签名（算法来自 bilibili-API-collect 与 abts 的实现，逐字节对齐）。
class BiliWbi {
  /// 官方前端 `encWbi` 的混排表，64 项，顺序不能改。
  static const mixinKeyEncTab = <int>[
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
    37,
    48,
    7,
    16,
    24,
    55,
    40,
    61,
    26,
    17,
    0,
    1,
    60,
    51,
    30,
    4,
    22,
    25,
    54,
    21,
    56,
    59,
    6,
    63,
    57,
    62,
    11,
    36,
    20,
    34,
    44,
    52,
  ];

  /// imgKey + subKey 按混排表取前 32 位 —— 这就是本次的 mixinKey。
  ///
  /// 密钥来自 nav 的 `wbi_img.img_url` / `sub_url` 的文件名（去扩展名），
  /// 服务端按北京时间零点换一次，所以缓存别超过一天。
  static String mixinKey(String imgKey, String subKey) {
    final raw = '$imgKey$subKey';
    final buf = StringBuffer();
    for (var i = 0; i < 32; i++) {
      final idx = mixinKeyEncTab[i];
      if (idx >= raw.length) break;
      buf.write(raw[idx]);
    }
    return buf.toString();
  }

  /// 参数 → `k=v&…&wts=…&w_rid=…`。
  ///
  /// 顺序细节（错一处服务端就判签名无效）：
  ///   · 把手写参数里的 `!'()*` 剔掉（官方前端就是先剔再编码）；
  ///   · 键名升序；
  ///   · 值走 encodeURIComponent —— Dart 的 [Uri.encodeComponent] 保留字符集
  ///     与它一致，所以空格是 %20 而不是 +；
  ///   · `wts` 参与签名但排在排序后的位置（它是普通键，'w' 在末尾附近）；
  ///   · `w_rid = md5(query + mixinKey)`，不参与自己的哈希。
  static String signQuery(
    Map<String, String> params,
    String mixinKey, {
    int? wts,
  }) {
    final p = <String, String>{};
    params.forEach((k, v) => p[k] = v.replaceAll(RegExp(r"[!'()*]"), ''));
    p['wts'] = '${wts ?? DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    final keys = p.keys.toList()..sort();
    final query = keys
        .map((k) => '${Uri.encodeComponent(k)}=${Uri.encodeComponent(p[k]!)}')
        .join('&');
    final wRid = md5.convert(utf8.encode('$query$mixinKey')).toString();
    return '$query&w_rid=$wRid';
  }

  /// 不需要签名的接口（view / spi / nav）用的普通查询串。
  static String plainQuery(Map<String, String> params) {
    final keys = params.keys.toList()..sort();
    return keys
        .map(
          (k) => '${Uri.encodeComponent(k)}=${Uri.encodeComponent(params[k]!)}',
        )
        .join('&');
  }
}

class BiliEndpoints {
  BiliEndpoints(this._client);

  final HttpClient _client;

  static const apiHost = 'https://api.bilibili.com';
  static const referer = 'https://www.bilibili.com/';

  /// 桌面 UA。不是随便挑的：音轨地址按申请时的身份绑定，网页身份签出来的
  /// .m4s 用安卓 UA 拉会被 403，连优先探测那一发都会被拦。
  static const desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// 播放器与字节探测必须带的头（SourceSpec.headers 会原样带给 just_audio）。
  static const playHeaders = <String, String>{
    'Referer': referer,
    'User-Agent': desktopUa,
  };

  /// rid 前缀。回声是 `bookId:movieId`、蜻蜓是 `q:cid:pid`，都含冒号，
  /// 不加前缀会被彼此的 accepts 抢走。
  static const ridTag = 'bili:';

  /// playurl 实测 0.6–1.2s；给 8s 是为了 4G 抖动，不是常态。
  static const _timeout = Duration(seconds: 15);

  /// WBI 密钥的本地寿命。服务端每天零点换密钥，6 小时足够保守。
  static const _keyTtl = Duration(hours: 6);

  static bool accepts(String rid) => parseRid(rid) != null;

  /// `bili:BV1xx411c7mD:123456789` → (bvid, cid)。格式不对返回 null。
  static ({String bvid, String cid})? parseRid(String rid) {
    if (!rid.startsWith(ridTag)) return null;
    final parts = rid.substring(ridTag.length).split(':');
    if (parts.length != 2) return null;
    final bvid = parts[0].trim();
    final cid = parts[1].trim();
    if (!RegExp(r'^BV[0-9A-Za-z]{8,12}$').hasMatch(bvid)) return null;
    if (!RegExp(r'^\d+$').hasMatch(cid)) return null;
    return (bvid: bvid, cid: cid);
  }

  static String ridOf(String bvid, Object cid) => '$ridTag$bvid:$cid';

  /// 风控码。这三个和 HTTP 412 是一回事：不是「这一集没有音轨」，而是
  /// 「这次请求不像真人」。换一对游客指纹再试一次通常就好了。
  static bool isRiskCode(int? code) =>
      code == -412 || code == -352 || code == -509;

  String? _buvid3;
  String? _buvid4;
  String? _mixinKey;
  DateTime? _keyAt;

  /// 备齐游客指纹 + WBI 密钥。两者缺一，playurl 必然被风控。
  Future<void> ensureSession() async {
    final fresh =
        _mixinKey != null &&
        _buvid3 != null &&
        _keyAt != null &&
        DateTime.now().difference(_keyAt!) < _keyTtl;
    if (fresh) return;
    await _fetchBuvid();
    await _fetchWbiKey();
  }

  Future<void> _fetchBuvid() async {
    try {
      final map = await _send('/x/frontend/finger/spi', '');
      final data = map['data'];
      if (data is Map) {
        final b3 = '${data['b_3'] ?? ''}'.trim();
        final b4 = '${data['b_4'] ?? ''}'.trim();
        if (b3.isNotEmpty) {
          _buvid3 = b3;
          _buvid4 = b4;
        }
      }
    } catch (_) {
      // 指纹口挂了不在这里判死：playurl 那边失败会如实抛，不能凭空造一个。
    }
  }

  Future<void> _fetchWbiKey() async {
    final map = await _send('/x/web-interface/nav', '');
    // 未登录时 nav 的 code 是 -101，但 data.wbi_img 照样给 —— 只看字段。
    final data = map['data'];
    final img = data is Map ? data['wbi_img'] : null;
    final imgKey = _keyOf(img is Map ? '${img['img_url'] ?? ''}' : '');
    final subKey = _keyOf(img is Map ? '${img['sub_url'] ?? ''}' : '');
    if (imgKey.isEmpty || subKey.isEmpty) {
      throw const BiliException('拿不到 WBI 密钥');
    }
    _mixinKey = BiliWbi.mixinKey(imgKey, subKey);
    _keyAt = DateTime.now();
  }

  /// `https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png`
  /// → `7cd084941338484aae1ad9425b84077c`。
  static String _keyOf(String url) {
    if (url.isEmpty) return '';
    final path = Uri.tryParse(url)?.path ?? url;
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /// 带签名的业务接口。风控码自动换指纹重试一次（只一次，避免把退避打成死循环）。
  Future<Map<String, dynamic>> api(
    String path,
    Map<String, String> params, {
    bool wbi = true,
    bool retry = true,
  }) async {
    await ensureSession();
    final query = wbi
        ? BiliWbi.signQuery(params, _mixinKey!)
        : BiliWbi.plainQuery(params);
    Map<String, dynamic> map;
    try {
      map = await _send(path, query);
    } on BiliException catch (e) {
      // HTTP 412/403/429 也是风控：这一对游客指纹/WBI 密钥可能已被盯上，
      // 清掉重取一次（只重试一次，retry=false 防止死循环）。
      if (retry && e.risk) {
        _mixinKey = null;
        _buvid3 = null;
        _keyAt = null;
        return api(path, params, wbi: wbi, retry: false);
      }
      rethrow;
    }
    final code = (map['code'] as num?)?.toInt() ?? 0;
    if (retry && isRiskCode(code)) {
      // 指纹可能是这一轮被风控盯上的那个：全丢掉，下一次重新要一份。
      _mixinKey = null;
      _buvid3 = null;
      _keyAt = null;
      return api(path, params, wbi: wbi, retry: false);
    }
    if (code != 0) {
      throw BiliException(
        '接口 ${map['code']}: ${map['message'] ?? ''}',
        risk: isRiskCode(code),
      );
    }
    return map;
  }

  /// 关掉底层 HttpClient（目录自己持有时用；调度器共享的连接由路由统一关）。
  void close() {
    try {
      _client.close(force: true);
    } catch (_) {
      // flutter_test 注入的 HttpClient 不接受带参数的 close。
    }
  }

  Future<Map<String, dynamic>> _send(String path, String query) async {
    final uri = Uri.parse(
      query.isEmpty ? '$apiHost$path' : '$apiHost$path?$query',
    );
    final req = await _client.getUrl(uri).timeout(_timeout);
    req.headers
      ..set(HttpHeaders.userAgentHeader, desktopUa)
      ..set(HttpHeaders.refererHeader, referer)
      ..set(HttpHeaders.acceptHeader, 'application/json, text/plain, */*');
    // buvid3/4 是匿名设备标记；登录后把 SESSDATA 那段一起带上，
    // playurl 才会给大会员的 Hi-Res/杜比音轨。
    final parts = <String>[];
    final b3 = _buvid3;
    if (b3 != null && b3.isNotEmpty) parts.add('buvid3=$b3');
    final b4 = _buvid4;
    if (b4 != null && b4.isNotEmpty) parts.add('buvid4=$b4');
    final login = BiliAuth.cookie?.trim() ?? '';
    if (login.isNotEmpty) parts.add(login);
    if (parts.isNotEmpty) {
      req.headers.set(HttpHeaders.cookieHeader, parts.join('; '));
    }
    final resp = await req.close().timeout(_timeout);
    final body = await utf8.decodeStream(resp).timeout(_timeout);
    if (resp.statusCode != 200) {
      final code = resp.statusCode;
      // 412 是 B 站的招牌风控码，403/429 同一性质：这一轮请求不像真人。
      throw BiliException(
        'HTTP $code',
        risk: code == 412 || code == 403 || code == 429,
      );
    }
    // 几百集的 view 响应（含 ugc_season 的全部 pages）能到几十万字符：
    // jsonDecode 是纯 CPU 活，放到 isolate 里跑，别让主线程掉帧。小响应走
    // 同步路径，省掉 isolate 的启动/拷贝成本。
    final decoded = body.length > 32768
        ? await Isolate.run(() => jsonDecode(body))
        : jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const BiliException('返回的不是 JSON 对象');
    }
    return decoded;
  }

  /// rid → 可直接喂给 just_audio 的 DASH 音轨地址。
  ///
  /// 解析不出来就抛：调度器靠异常记这条链路的失败并换下一条；返回空串会被
  /// 当成「成功但没地址」，反而污染权重。
  Future<String> resolveUrl(String rid, {bool? allowHiRes}) async {
    final parts = parseRid(rid);
    if (parts == null) {
      throw const BiliException('rid 格式不对');
    }
    final map = await api('/x/player/wbi/playurl', {
      'bvid': parts.bvid,
      'cid': parts.cid,
      // qn=80 = 1080P，只影响视频；音轨由 fnval 决定的 DASH 列表里挑。
      'qn': '80',
      // 4048 = DASH（含杜比/无损位），fnver=0 必带。
      'fnval': '4048',
      'fnver': '0',
      'fourk': '1',
      // 未登录也能拿到 720P/音轨：try_look 让服务端按「试看」放行。
      'try_look': '1',
      'gaia_source': 'prefer-ua',
    });
    final data = map['data'];
    final url = pickAudioUrl(
      data is Map<String, dynamic> ? data : const {},
      // 登录（大会员）时优先 Hi-Res/杜比；未登录维持普通 192K，免得白等。
      // 显式传入 allowHiRes（蜂窝省流关、整本下载走 Wi-Fi）可覆盖；默认不变。
      preferHiRes: allowHiRes ?? BiliAuth.loggedIn,
    );
    if (url == null) {
      throw const BiliException('这一回没有可用音轨');
    }
    return url;
  }

  /// 从 playurl 的 data 里挑一条音轨。纯函数，单测直接喂样本。
  ///
  /// 挑法：只认 `dash.audio` 这一组，按 bandwidth 降序取第一条 —— 也就是
  /// 192K（30280）> 132K（30232）> 64K（30216）。杜比（30250）/ 无损（30251）
  /// 故意不作为首选：听书要的是「进得快、断得少」，一首 30 分钟的书用无损
  /// 就是几十 MB 起步，收益全在频谱图上。只有普通音轨缺失时才轮到它们，
  /// 再不行退到 durl（老视频 / fnval 不支持 DASH 时的 mp4 单段）。
  static String? pickAudioUrl(
    Map<String, dynamic> data, {
    bool preferHiRes = false,
  }) {
    final tracks = <({int bw, String url})>[];
    void take(Object? raw, {int bw = 0}) {
      if (raw is! Map) return;
      final url = '${raw['baseUrl'] ?? raw['base_url'] ?? ''}'.trim();
      if (!url.startsWith('http')) return;
      final bandwidth = (raw['bandwidth'] as num?)?.toInt() ?? bw;
      tracks.add((bw: bandwidth, url: url));
    }

    final dash = data['dash'];
    if (dash is Map) {
      if (preferHiRes) {
        // 大会员：优先无损(FLAC)再杜比，带宽权重压在普通音轨之上。
        final flac = dash['flac'];
        if (flac is Map) take(flac['audio'], bw: 4 << 20);
        final dolby = dash['dolby'];
        if (dolby is Map) {
          final dAudio = dolby['audio'];
          if (dAudio is List) {
            for (final t in dAudio) {
              take(t, bw: 2 << 20);
            }
          }
        }
      }
      final audio = dash['audio'];
      if (audio is List) {
        for (final t in audio) {
          take(t);
        }
      }
      if (tracks.isEmpty) {
        final flac = dash['flac'];
        if (flac is Map) take(flac['audio']);
        final dolby = dash['dolby'];
        if (dolby is Map) {
          final dAudio = dolby['audio'];
          if (dAudio is List) {
            for (final t in dAudio) {
              take(t, bw: 1 << 20);
            }
          }
        }
      }
    }
    if (tracks.isNotEmpty) {
      tracks.sort((a, b) => b.bw.compareTo(a.bw));
      return tracks.first.url;
    }

    final durl = data['durl'];
    if (durl is List) {
      for (final seg in durl) {
        if (seg is! Map) continue;
        final url = '${seg['url'] ?? ''}'.trim();
        if (url.startsWith('http')) return url;
      }
    }
    return null;
  }
}
