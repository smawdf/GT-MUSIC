/// 自建库（Subsonic / Navidrome）—— NAS 用户直接听自己盘里的书。
///
/// 这一条不是爬虫：没有源站可逆向、没有签名要还原。用户把书放在自己的
/// Navidrome 里，App 只按 Subsonic API v1.16.1 说话。同一套协议 Navidrome /
/// Airsonic / Gonic / Jellyfin（插件）都吃，所以接一家等于接一串。
///
/// 认证方式由协议规定，不是我们的发明：
///
///   GET  base/rest/view.view?u=用户&s=每次随机的 salt&t=md5(密码+salt)
///                          &v=协议版本&c=客户端名&f=json
///
/// 明文密码只在算 md5 的那一瞬存在，URL 里带的是每次现算的 token —— 所以
/// 直链可以被播放入口、缓存、日志三层随便存，不会把口令漏出去。这也是
/// [SubsonicUrl.build] 里 salt 必须每次现取、不能进 SharedPreferences 的原因。
///
/// 与内置五个源的关键差别，也是这里所有取舍的来源：
///   · 地址是用户在设置页填的、随时会改：端点每次现拼，不落盘；
///   · 服务器在局域网里、可能没开机：错误必须分得清「连不上」和「口令不对」，
///     否则用户会一直在密码框里改一个本来就正确的密码；
///   · 内容是用户自己的完整文件，没有「181521 字节试听片」这种坑：可以
///     信任母带、跳过字节探测（见 [subsonicSourceSpec]）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'source.dart';

/// Subsonic 协议版本。取 v1.16.1：它是 Navidrome 与 Airsonic 的公共子集；
/// 再往上各家靠插件各加各的字段，没必要押注。
const String kSubsonicApiVersion = '1.16.1';

/// 客户端名（协议里的 c）。服务端日志和「已授权应用」列表里显示这个。
const String kSubsonicClientName = 'GTListen';

/// rid 前缀。自建库的每一回都是 sub: 加上服务端的歌曲 id。
///
/// 加前缀的理由和蜻蜓的 q: 一样：调度器靠 rid 找链路，回声的 bookId:movieId、
/// 酷我的纯数字都在抢同一串字符，不加区分就会把别人的失败记到自己账上
/// （源统计是全局的）。
const String kSubsonicRidTag = 'sub:';

/// 一台自建库的接入参数。
class SubsonicConfig {
  const SubsonicConfig({
    required this.baseUrl,
    required this.user,
    required this.password,
  });

  /// 用户原样填的地址：可能是 192.168.1.10:4533，也可能是从浏览器地址栏
  /// 粘来的整条 http://nas:4533/rest/ping.view?u=...
  final String baseUrl;
  final String user;
  final String password;

  /// 三样齐了才算能用。密码为空也算不可用：token 认证没有密码就一个字节
  /// 都签不出来，放它过去只会在开播那一刻才炸。
  bool get usable =>
      normalizedBase.isNotEmpty &&
      user.trim().isNotEmpty &&
      password.isNotEmpty;

  /// 拼端点用的基地址，见 [normalizeBase]。
  String get normalizedBase => normalizeBase(baseUrl);

  /// 把用户填的地址收拾成「协议 + 主机 + 可选前缀路径」，不含末尾斜杠。
  ///
  /// 面板和文档给出的形态至少有四种，用户会原样粘过来：
  /// 192.168.1.10:4533、http://nas.local:4533/、
  /// https://music.example.com/navidrome/、以及带 /rest/ping.view 的整条链接。
  /// 只在这里归一一次 —— 要求「用户必须填对」是空话，他填的是从别处抄来的
  /// 字符串。
  static String normalizeBase(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    // 整条链接粘进来时 query/fragment 必须切掉，否则会粘在 base 尾巴上被当成
    // 路径的一部分，拼出来的 URL 直接 404。
    final cut = s.indexOf(RegExp(r'[?#]'));
    if (cut >= 0) s = s.substring(0, cut);
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) {
      // 只填了 IP:端口 —— NAS 面板上最常见的复制形态。默认补 http 而不是
      // https：局域网里的 Navidrome 绝大多数没上证书，补 https 只会换来一次
      // 握手指绝，那个报错比「协议不对」难懂得多。要 https 就显式写出来。
      s = 'http://$s';
    }
    s = s.replaceFirst(RegExp(r'/+$'), '');
    // /rest、/rest/、/rest/ping.view 都是把「接口文档里的示例」整条粘进来的
    // 结果，全部收掉。副作用是真有人的库挂在名为 rest 的目录下会被误伤，但
    // 那种部署基本不存在，而粘错地址是每天都会发生的事。
    s = s.replaceFirst(RegExp(r'/rest(/[^/]*)?$'), '');
    return s.replaceFirst(RegExp(r'/+$'), '');
  }
}

/// sub: 加 songId 的编解码。
///
/// 歌曲 id 由服务端给（Navidrome 是 uuid，Airsonic 可能是数字），只允许 URL
/// 安全字符：rid 会原样进 query，允许 & = # 混进来就是自制的注入洞。
class SubsonicRid {
  const SubsonicRid._();

  static const String tag = kSubsonicRidTag;

  /// 与 SourceSpec.accepts 用同一个正则：sub: 之后至少一个 URL 安全字符。
  static final RegExp _pattern = RegExp(r'^sub:[A-Za-z0-9_-]+$');

  static bool accepts(String rid) => _pattern.hasMatch(rid);

  static String of(String songId) => '$tag$songId';

  /// 取回 songId；不是本源的 rid（或格式不合）返回 null。
  static String? songIdOf(String rid) =>
      accepts(rid) ? rid.substring(tag.length) : null;
}

/// 认证参数的拼装。全是纯函数。
///
/// 为什么非纯不可：token 算错的表现是「账号密码明明是对的却一直 401」，
/// 这种错只能靠带固定向量的单元测试钉死，等真机上手点等于没测。
class SubsonicAuth {
  const SubsonicAuth._();

  static final Random _rng = Random.secure();

  /// 每次请求现取一枚 salt（16 位小写 hex）。协议要求随机、服务端不复用；
  /// 固定 salt 会让 token 变成密码的确定性函数，等于把口令存进了 URL 缓存。
  static String salt([int bytes = 8]) {
    const chars = 'abcdef0123456789';
    final codes = List<int>.generate(
      bytes * 2,
      (_) => chars.codeUnitAt(_rng.nextInt(chars.length)),
      growable: false,
    );
    return String.fromCharCodes(codes);
  }

  /// 协议里的 t：md5(password + salt) 的 32 位小写 hex。
  static String token(String password, String salt) =>
      md5.convert(utf8.encode(password + salt)).toString();

  /// 协议要求的六个公共参数（u s t v c f）。salt 可注入，测试靠它拿固定向量。
  static Map<String, String> params(SubsonicConfig config, {String? salt}) {
    final s = salt ?? SubsonicAuth.salt();
    return {
      'u': config.user.trim(),
      's': s,
      't': token(config.password, s),
      'v': kSubsonicApiVersion,
      'c': kSubsonicClientName,
      'f': 'json',
    };
  }
}

/// 端点与 query 的拼装（纯函数，客户端与调度描述共用）。
class SubsonicUrl {
  const SubsonicUrl._();

  /// 拼一条完整请求：base 加 /rest/ 加 view 再加 query。
  ///
  /// [view] 要带 .view 后缀（ping.view / stream.view），与协议文档一致，
  /// 免得调用方一半写一半不写。
  static String build(
    SubsonicConfig config,
    String view, {
    Map<String, String> params = const {},
    String? salt,
  }) {
    // 合并顺序并不代表参数顺序（下面会按名字排序），这里让认证参数盖过同名的
    // 业务参数，只是为了不让调用方意外改掉用户/版本这类协议级字段。
    final all = <String, String>{
      ...params,
      ...SubsonicAuth.params(config, salt: salt),
    };
    return '${config.normalizedBase}/rest/$view?${encodeSorted(all)}';
  }

  /// 按参数名排序后做百分号编码。
  ///
  /// 用 Uri.encodeComponent 而不是 encodeQueryComponent：前者把空格编成 %20、
  /// 把 + 编成 %2B，服务端（Go 的 url.ParseQuery / Java 的 getParameter）两边
  /// 都按字面还原，不会出现「密码里有个 + 就登不上」这类只在部分服务器上
  /// 复现的鬼。
  static String encodeSorted(Map<String, String> params) {
    final keys = params.keys.toList(growable: false)..sort();
    return keys
        .map(
          (k) => '${Uri.encodeComponent(k)}=${Uri.encodeComponent(params[k]!)}',
        )
        .join('&');
  }
}

/// 进程内的「当前配置」。
///
/// SourceSpec.fetch 是同步拼串（给出直链不需要请求），而 SharedPreferences
/// 只能异步读 —— 两者之间的桥就是这一个变量：写在 [SubsonicStore.save] 里，
/// 读在 [subsonicSourceSpec] 里，冷启动时由 [SubsonicStore.load] 填空。
SubsonicConfig? activeSubsonicConfig;

/// 自建库设置的本地存贮。
class SubsonicStore {
  const SubsonicStore();

  /// 键名用 sub. 前缀：与 set.*（应用设置）、hist.*（历史）同一套命名，一眼
  /// 能看出属于哪个模块，也方便以后整组清掉。
  static const String kBase = 'sub.base';
  static const String kUser = 'sub.user';
  static const String kPass = 'sub.pass';

  /// 读回配置，三样缺一样就返回 null（半截配置比没有配置更难排查）。
  Future<SubsonicConfig?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final base = (prefs.getString(kBase) ?? '').trim();
      final user = (prefs.getString(kUser) ?? '').trim();
      final pass = prefs.getString(kPass) ?? '';
      if (base.isEmpty || user.isEmpty || pass.isEmpty) return null;
      return SubsonicConfig(baseUrl: base, user: user, password: pass);
    } catch (e) {
      // 存储坏了不该让设置页白屏：当作「没配过」，让用户重填一次就好。
      if (kDebugMode) debugPrint('[subsonic] load failed: $e');
      return null;
    }
  }

  /// 落盘，并顺手刷新 [activeSubsonicConfig]。
  ///
  /// 密码是明文存的 —— 这是本机的取舍，不是疏忽：口令指向的是用户自己家里的
  /// NAS，出了这台设备一文不值；而引入 flutter_secure_storage 要多一个依赖，
  /// 它在 MIUI 上的 Keystore 兼容性风险远大于「局域网口令被拿到 root 的人
  /// 读到」。SharedPreferences 落在应用私有目录，非 root 设备上别的 App
  /// 读不到（这正是本项目的威胁模型边界）。
  Future<void> save(SubsonicConfig config) async {
    final trimmed = SubsonicConfig(
      baseUrl: config.baseUrl.trim(),
      user: config.user.trim(),
      // 密码不 trim：首尾空格本身就是合法密码的一部分。
      password: config.password,
    );
    activeSubsonicConfig = trimmed;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kBase, trimmed.baseUrl);
      await prefs.setString(kUser, trimmed.user);
      await prefs.setString(kPass, trimmed.password);
    } catch (e) {
      if (kDebugMode) debugPrint('[subsonic] save failed: $e');
    }
  }

  /// 三个键一起删：留着密码却清掉地址，下次只会得到「地址没填」这种误导提示。
  Future<void> clear() async {
    activeSubsonicConfig = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(kBase);
      await prefs.remove(kUser);
      await prefs.remove(kPass);
    } catch (e) {
      if (kDebugMode) debugPrint('[subsonic] clear failed: $e');
    }
  }
}

/// 书目列表里的一张专辑（Subsonic 的「专辑」= 一部书）。
class SubsonicAlbum {
  const SubsonicAlbum({
    required this.id,
    required this.name,
    required this.artist,
    required this.songCount,
    required this.duration,
    this.coverArtId,
  });

  final String id;
  final String name;
  final String artist;

  /// 回数。getAlbumList2 与 search3 都会给，缺的时候是 0（界面按未知处理）。
  final int songCount;

  /// 整张专辑的总秒数，用来在副标题上写「12 回 · 5:31:20」。
  final int duration;

  /// 封面 id（协议里是 coverArt），null 表示这张没封面。
  final String? coverArtId;

  String get displayName => name.isEmpty ? '未命名专辑' : name;

  /// 只要求 id：没有 id 的行既没法入库也没法播，直接丢掉比留个空壳好。
  static SubsonicAlbum? tryFrom(Map<String, dynamic> j) {
    final id = '${j['id'] ?? ''}'.trim();
    if (id.isEmpty) return null;
    final name = '${j['name'] ?? j['album'] ?? ''}'.trim();
    final artist = '${j['artist'] ?? j['artistName'] ?? ''}'.trim();
    final cover = '${j['coverArt'] ?? ''}'.trim();
    return SubsonicAlbum(
      id: id,
      name: name,
      artist: artist,
      songCount: (j['songCount'] as num?)?.toInt() ?? 0,
      duration: (j['duration'] as num?)?.toInt() ?? 0,
      coverArtId: cover.isEmpty ? null : cover,
    );
  }
}

/// 「测试连接」的三种结果。分开的理由很实在：三种情况下用户该做的事完全不同
/// （查网络 / 改口令 / 重新核对地址），合成一个「连接失败」等于让他瞎猜。
enum SubsonicPingKind { ok, denied, offline }

class SubsonicPing {
  const SubsonicPing(this.kind, this.message, {this.version});

  final SubsonicPingKind kind;
  final String message;

  /// 服务端报的协议版本，只在 [SubsonicPingKind.ok] 时有值。
  final String? version;

  bool get ok => kind == SubsonicPingKind.ok;

  /// 解析 ping 的响应。抽成纯函数是为了能离线钉住分类规则 —— 真机上
  /// 「401 被报成网络错误」会让用户以为 NAS 没开机，实际只是密码打错了。
  static SubsonicPing classify(int status, String body) {
    if (status == 401 || status == 403) {
      return SubsonicPing(SubsonicPingKind.denied, '服务器拒绝了这个账号（HTTP $status）');
    }
    if (status != 200) {
      return SubsonicPing(SubsonicPingKind.offline, '服务器返回 HTTP $status');
    }
    final json = asJson(body);
    if (json == null) {
      return const SubsonicPing(
        SubsonicPingKind.offline,
        '服务器回的不是 JSON —— 这个地址可能指向了别的服务（路由器页面？）',
      );
    }
    final node = json['subsonic-response'];
    if (node is! Map) {
      return const SubsonicPing(
        SubsonicPingKind.offline,
        '回包里没有 subsonic-response —— 地址后面不用带 /rest',
      );
    }
    final box = node.cast<String, dynamic>();
    if (box['status'] == 'failed') {
      final err = box['error'];
      final code = err is Map ? (err['code'] as num?)?.toInt() : null;
      // 40 = 用户名/密码错，41 = 不支持 token 认证。都对应用户要改的东西。
      if (code == 40 || code == 41) {
        return const SubsonicPing(SubsonicPingKind.denied, '账号或密码不对');
      }
      final msg = (err is Map ? '${err['message'] ?? ''}' : '').trim();
      return SubsonicPing(
        SubsonicPingKind.denied,
        msg.isEmpty ? '服务器拒绝了请求（错误码 ${code ?? '未知'}）' : msg,
      );
    }
    final version = '${box['version'] ?? ''}'.trim();
    return SubsonicPing(
      SubsonicPingKind.ok,
      version.isEmpty ? '连接正常' : '连接正常 · 协议 $version',
      version: version.isEmpty ? null : version,
    );
  }

  /// 宽松 JSON 解析：服务端配错时会回 HTML（登录页、路由后台），那不是异常
  /// 而是「地址填错了」的证据，必须被分类而不是往上抛。
  static Map<String, dynamic>? asJson(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }
}

/// 自建库请求失败（客户端内部用，不跨层）。
///
/// 不复用 SourceException：那一套是「音源调度」的语义（kind 决定要不要记
/// 失败、要不要换源），而这里失败的是设置页的一次问答，用户就坐在屏幕前
/// 看着，直接给一句人话更有用。
class SubsonicException implements Exception {
  const SubsonicException(this.message);
  final String message;
  @override
  String toString() => '自建库：$message';
}

/// 一台自建库的客户端。
///
/// 生命周期跟着页面或一次浏览走，用完 dispose；不做长连接池 —— 这是局域网里
/// 偶尔翻一下的曲库，为它维持心跳不值得。
class SubsonicClient {
  SubsonicClient(
    this.config, {
    HttpClient? client,
    this.timeout = const Duration(seconds: 8),
  }) : _http = client;

  final SubsonicConfig config;
  final Duration timeout;

  /// 惰性建连接池：只拼直链、只映射 JSON 的调用方（设置页刚打开、离线测试）
  /// 不该为一次都没发生的请求占一个 socket，也不该在测试里碰到平台通道。
  HttpClient? _http;

  HttpClient get _client =>
      _http ??= (HttpClient()..connectionTimeout = const Duration(seconds: 5));

  /// 自带 UA。不像爬虫那边需要装成浏览器（会被盾卡），这里是自家服务，
  /// 老老实实报名字，Navidrome 的「正在播放」里能看见是哪个客户端。
  static const String _ua = '$kSubsonicClientName/1.0 (Flutter; Android)';

  /// 入库后的书 id：字母 s 加专辑 id。
  ///
  /// 一位字母前缀是整个库的约定（k 酷我 / t 酷我TS / q 蜻蜓 / v B 站 / e 回声），
  /// AppState 的历史记录靠首字母反推 sourceId。用 s 是因为别的都被占了。
  static String localBookId(String albumId) => 's$albumId';

  /// 直链。播放链路只认这个 —— 签名就在 URL 里，不需要先请求换一次跳转。
  String streamUrl(String songId, {String? salt}) => SubsonicUrl.build(
    config,
    'stream.view',
    params: {'id': songId},
    salt: salt,
  );

  /// 封面直链。size 让服务端按需缩放；500px 与酷我封面对齐，[CoverPalette]
  /// 取色的结果在视觉上才一致。
  String coverUrl(String coverId, {int size = 500}) => SubsonicUrl.build(
    config,
    'getCoverArt.view',
    params: {'id': coverId, 'size': '$size'},
  );

  /// 探活。三种结果分开返回而不是抛异常：调用方是设置页，它要把结果画成
  /// 一行彩色提示，而不是弹一个谁都看不懂的异常。
  Future<SubsonicPing> ping() async {
    if (!config.usable) {
      return const SubsonicPing(SubsonicPingKind.offline, '地址、用户名、密码还没填全');
    }
    try {
      final r = await _request(SubsonicUrl.build(config, 'ping.view'));
      return SubsonicPing.classify(r.status, r.body);
    } catch (e) {
      return SubsonicPing(SubsonicPingKind.offline, _networkText(e));
    }
  }

  /// 书库列表。协议里 size 上限 500，这里默认 100（第一屏够看）。
  ///
  /// 带 offset 是因为设置页没有自己的滚动容器（整页在 CustomScrollView 里），
  /// 一次铺 100 行会让 100 张封面同时走网络解码；那边按 40 本一批取，翻到底
  /// 再要下一批。翻页顺序由服务端按 alphabeticalByArtist 定，客户端不排序。
  Future<List<SubsonicAlbum>> albums({int size = 100, int offset = 0}) async {
    final node = await _get('getAlbumList2.view', {
      'type': 'alphabeticalByArtist',
      'size': '$size',
      'offset': '$offset',
    });
    return _albumsIn(node['albumList2']);
  }

  /// 搜索。search3 能同时搜歌/专辑/艺人，这里只要专辑（= 书）。其余三个
  /// count 显式写 0：不写的话 Navidrome 会按默认值回一堆歌单，白传几十 KB。
  Future<List<SubsonicAlbum>> search(String keyword) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    final node = await _get('search3.view', {
      'query': q,
      'artistCount': '0',
      'artistOffset': '0',
      'albumCount': '50',
      'albumOffset': '0',
      'songCount': '0',
      'songOffset': '0',
    });
    return _albumsIn(node['searchResult3']);
  }

  /// 把一张专辑读成一部书：专辑名当书名、artist 当作者/播讲、歌当回目。
  ///
  /// 走 BookAudio.fromJson 而不是直接 new：模型层有「倒序上传摆正」和「回次
  /// 自洽才印第 N 回」两层处理，NAS 上的书同样会倒着传、同样会有 01_第1回
  /// 这种名字，没必要在 Subsonic 这边另写一套。
  Future<BookAudio> album(String albumId) async {
    final id = albumId.trim();
    if (id.isEmpty) {
      throw const SubsonicException('专辑 id 是空的');
    }
    final node = await _get('getAlbum.view', {'id': id});
    final album = node['album'];
    if (album is! Map) {
      throw const SubsonicException('服务器没给这本专辑的详情');
    }
    return bookFromAlbum(album.cast<String, dynamic>());
  }

  /// getAlbum 的 album 节点 → BookAudio。
  ///
  /// 单独一个方法，是为了能离线钉死映射规则（回次、时长、rid 前缀、封面取
  /// 哪一张）：这些规则一旦错，错的是整库的书，却要连一台真 NAS 才测得到。
  BookAudio bookFromAlbum(Map<String, dynamic> box) {
    final id = '${box['id'] ?? ''}'.trim();

    // 只收有 id 的条目：playlist 里可能混进 podcastEpisode 之类没有 id 的行，
    // 放进去会拼出 id= 的空 query，播到那一回必然 404。
    final songs = <Map<String, dynamic>>[];
    for (final it in (box['song'] as List? ?? const [])) {
      if (it is! Map) continue;
      final song = it.cast<String, dynamic>();
      if ('${song['id'] ?? ''}'.trim().isEmpty) continue;
      songs.add(song);
    }
    if (songs.isEmpty) {
      throw const SubsonicException('这本专辑里没有可播的音频');
    }

    final title = '${box['name'] ?? box['title'] ?? ''}'.trim();
    final artist = '${box['artist'] ?? box['artistName'] ?? ''}'.trim();
    // 封面优先用专辑自己的，退回第一首的：Navidrome 对整张不一致的封面会把它
    // 挂在 song 上，专辑层是空的。
    final albumCover = '${box['coverArt'] ?? ''}'.trim();
    final songCover = '${songs.first['coverArt'] ?? ''}'.trim();
    final coverId = albumCover.isNotEmpty
        ? albumCover
        : (songCover.isNotEmpty ? songCover : id);

    final episodes = <Map<String, dynamic>>[];
    for (var i = 0; i < songs.length; i++) {
      final song = songs[i];
      episodes.add({
        'index': i + 1,
        'rid': SubsonicRid.of('${song['id']}'.trim()),
        'name': '${song['title'] ?? ''}'.trim(),
        // 协议里叫 duration、单位秒；缺失就是 0，界面会显示「时长未知」。
        'duration': (song['duration'] as num?)?.toInt() ?? 0,
      });
    }

    return BookAudio.fromJson(localBookId(id), {
      // albumId 是酷我专辑号的语义位，自建库没有这个东西 —— 填 0 比编一个假
      // id 诚实：真有人拿它去拼酷我接口，0 会当场失败而不是悄悄查错专辑。
      'albumId': 0,
      'title': title.isEmpty ? '未命名专辑' : title,
      'artist': prettyArtist(artist),
      'total': episodes.length,
      'cover': coverUrl(coverId),
      'palette': null,
      'episodes': episodes,
    });
  }

  void dispose() {
    try {
      _http?.close(force: true);
    } catch (_) {
      // flutter_test 的 mock client 不接受 force 参数，关不掉就算了。
    }
  }

  /// 一次 GET，返回状态码与正文（ping 需要看状态码，所以这里不直接解 JSON）。
  ///
  /// 超时分三层（连接、首字节、读完）而不是只给一个总超时：NAS 换硬盘时可能
  /// 3 秒才回第一个字节，但一旦开始回就是满速，一个总超时会把慢盘误判成掉线。
  Future<({int status, String body})> _request(String url) async {
    final req = await _client.getUrl(Uri.parse(url)).timeout(timeout);
    req.headers
      ..set(HttpHeaders.userAgentHeader, _ua)
      ..set(HttpHeaders.acceptHeader, 'application/json, */*');
    final resp = await req.close().timeout(timeout);
    final body = await utf8.decodeStream(resp).timeout(timeout);
    return (status: resp.statusCode, body: body);
  }

  Future<Map<String, dynamic>> _get(
    String view, [
    Map<String, String> params = const {},
  ]) async {
    final r = await _request(SubsonicUrl.build(config, view, params: params));
    return _decode(r.status, r.body);
  }

  Map<String, dynamic> _decode(int status, String body) {
    if (status == 401 || status == 403) {
      throw SubsonicException('服务器拒绝了登录（HTTP $status），检查用户名和密码');
    }
    if (status != 200) {
      throw SubsonicException('服务器返回 HTTP $status');
    }
    final json = SubsonicPing.asJson(body);
    if (json == null) {
      throw const SubsonicException('回的不是 JSON：这个地址可能不是 Subsonic 服务');
    }
    final node = json['subsonic-response'];
    if (node is! Map) {
      throw const SubsonicException('回包里没有 subsonic-response：地址不用带 /rest');
    }
    final box = node.cast<String, dynamic>();
    if (box['status'] == 'failed') {
      final err = box['error'];
      final code = err is Map ? (err['code'] as num?)?.toInt() : null;
      if (code == 40) throw const SubsonicException('账号或密码不对');
      final msg = (err is Map ? '${err['message'] ?? ''}' : '').trim();
      throw SubsonicException(
        msg.isEmpty ? '服务器拒绝了请求（错误码 ${code ?? '未知'}）' : msg,
      );
    }
    return box;
  }

  static List<SubsonicAlbum> _albumsIn(dynamic node) {
    if (node is! Map) return const [];
    final rows = node['album'];
    if (rows is! List) return const [];
    final out = <SubsonicAlbum>[];
    for (final it in rows) {
      if (it is! Map) continue;
      final album = SubsonicAlbum.tryFrom(it.cast<String, dynamic>());
      if (album != null) out.add(album);
    }
    return out;
  }

  /// 把 IO 异常翻成人话。用户能做的动作只有三个：开机、查同网段、改口令 ——
  /// 提示里必须出现其中之一，否则这行字等于没说。
  String _networkText(Object e) {
    final host = Uri.tryParse(config.normalizedBase)?.host ?? config.baseUrl;
    if (e is TimeoutException) {
      return '$host 在 ${timeout.inSeconds} 秒内没响应：NAS 没开机，或端口不通';
    }
    if (e is HandshakeException) {
      return '$host 的证书不被信任：自签名的 https 换成 http 试试';
    }
    if (e is SocketException) {
      // 0.0.0.0 是用户填了「本机」却没意识到手机不是 NAS 的常见形态。
      if (host == '0.0.0.0' || host == 'localhost' || host == '127.0.0.1') {
        return '连不上 $host：这个地址在手机上指的是手机自己，要填 NAS 的局域网 IP';
      }
      return '连不上 $host：检查地址/端口，以及手机和 NAS 是否在同一个 Wi-Fi';
    }
    return '$host 请求失败：$e';
  }
}

/// 自建库这一源的调度描述。
///
/// [config] 在每次取直链时现调：设置页存完配置要立刻能播，而 SourceRouter 是
/// 长生命周期的，把配置闭包死在里面就会「改完地址必须重启 App」。
/// 不传就退回 [activeSubsonicConfig]，再退回磁盘。
SourceSpec subsonicSourceSpec({SubsonicConfig Function()? config}) {
  return SourceSpec(
    id: 'subsonic',
    platform: 'Subsonic',
    name: '自建库',
    desc: '你家 NAS 上的 Subsonic / Navidrome 曲库',
    // 130 夹在蜻蜓(120)和酷我(140+)之间：seed 只是源之间的固定次序，自建库
    // 不该抢在内置源前面 —— 用户没配过它，让它先试听只会白等一次超时。
    seed: 130,
    accepts: SubsonicRid.accepts,
    // 用户自己的完整文件，不存在「181521 字节的试听片」，所以关掉字节探测
    // 不只是省一次请求：SourceRouter 的 minMediaBytes 是 1.5MB，有声书里
    // 三十秒的片头、番外小段会被判成试听残片直接拒掉，那是纯粹的误伤。
    // 播放侧的伪源判定（player 的 120 秒）仍然在，防的是别的东西。
    trustedMaster: true,
    fetch: (rid) async {
      final songId = SubsonicRid.songIdOf(rid);
      if (songId == null) {
        throw SourceException('不是自建库的回目：$rid', kind: SourceErrorKind.parse);
      }
      var cfg = config?.call() ?? activeSubsonicConfig;
      if (cfg == null || !cfg.usable) {
        // 冷启动时调度器可能先于设置页被调用，同步缓存还是空的 —— 补一次
        // 磁盘读取，否则「刚填完地址就点播放」会报一个莫名其妙的未配置。
        cfg = await const SubsonicStore().load();
        activeSubsonicConfig = cfg;
      }
      if (cfg == null || !cfg.usable) {
        throw const SourceException('未配置自建库', kind: SourceErrorKind.parse);
      }
      return SubsonicUrl.build(cfg, 'stream.view', params: {'id': songId});
    },
  );
}

/// 设置页那一行的副标题。
///
/// 只报本地能确定的事实：「已配置」= 存过配置，「N 本」= 库里已入库的本数。
/// 不说「已连接」—— 那一行不联网，说了就是骗人；真的通没通由页面里的
/// 测试连接回答。
String subsonicStatusLabel({required bool configured, required int books}) {
  // 行尾最多放得下 8 个汉字，多一个字就被省略号吃掉：话要短。
  if (!configured) return '未配置';
  return books > 0 ? '已配置 · $books 本' : '已配置 · 还没入库';
}

/// 库里已经入库的自建库书数。
///
/// 判据是回目的 rid 前缀（sub:），不是 book id 的首字母：首字母那套是历史
/// 记录按源归档的约定（k/t/q/v…），以后别的源也可能用到 s 开头，而 rid 前缀
/// 是协议事实 —— 只有这套客户端会写出它。
int subsonicBookCount(Iterable<BookAudio> books) {
  var count = 0;
  for (final book in books) {
    if (book.episodes.isEmpty) continue;
    if (book.episodes.first.rid.startsWith(kSubsonicRidTag)) count++;
  }
  return count;
}
