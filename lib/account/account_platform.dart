/// 账号平台登记表 —— 四个能登录、能拿「当前账号推荐」的平台。
///
/// 为什么是「登录 + cookie」而不是逆向各家的登录签名：
///
///   1. 网易云要 weapi（AES + RSA 两段加密）、QQ 音乐要 zzc 签名 + g_tk、
///      酷狗要 md5 签名链、喜马拉雅要 WAF 放行的 1&_token。四套协议各自
///      都能还原，但那是四份独立的逆向工程，任何一家改一版就全部作废。
///   2. 这四家的登录页都是网页版，且网页登录成功后 cookie 就是全站通行证。
///      用一个 WebView 让用户自己登录、把 CookieManager 里的 cookie 读回来，
///      等于免维护地跟上了他们所有的登录改动（扫码、短信、密码、风控挑战
///      全部由对方页面自己处理）。
///   3. cookie 只存在本机 SharedPreferences 的私有目录里，不上传任何服务器。
///
/// 事实校正（写代码前实探过，别按传闻写）：
///   · 网易云 GET /api/personalized/playlist **匿名也 200** —— 匿名时返回
///     「游客热门歌单」，带上 MUSIC_U 之后同一个地址返回的就是「推荐给
///     当前账号」的列表。所以「首页拿账号推荐」在这个接口上不需要新协议，
///     只是 cookie 有无的区别。
///   · 喜马拉雅 /revision/ 系列**没有 cookie 一律 400**（nginx 直接拒），
///     带上 cookie 头就放行到业务逻辑（实测：假 token 也能拿到 200 的业务
///     错误码而不是 400）。这条决定了喜马拉雅必须走登录。
///   · 酷狗 mobilecdn.kugou.com/api/v3/rank/list 匿名可用；user/recommand
///     与 plist/index 返回 Access Deny !!!，要真 token。
library;

/// 一个可登录的平台。
enum AccountPlatform {
  /// MUSIC_U 是唯一需要在 Cookie 里出现的登录凭证（HttpOnly，
  /// 所以只能由 WebView 的 CookieManager 读，读 document.cookie 读不到）。
  netease(
    id: 'netease',
    name: '网易云音乐',
    short: '网易云',
    loginUrl: 'https://y.music.163.com/m/login',
    loginHost: 'music.163.com',
    cookieKeys: <String>['MUSIC_U'],
    kind: AccountDomain.music,
    loginHint: '扫码 / 短信登录',
  ),

  /// QQ 音乐网页版登录后写 qqmusic_key（老接口写作 qm_keyst），
  /// 同时带 uin。两个 key 任一存在就算登录。
  qq(
    id: 'qq',
    name: 'QQ 音乐',
    short: 'QQ 音乐',
    // 登录走 **QQ 互联（QQ Connect）授权**，不再自拼 ptlogin 的 xlogin 参数。
    //
    // 之前直接拼 xui.ptlogin2.qq.com/cgi-bin/xlogin?appid=716027609... 的账号
    // 密码表单，服务端反复回「提交参数错误」——那套 appid/daid/s_url/verifycode
    // 是 QQ 音乐站内自己用的，第三方照抄对不上，改哪个都治不了本。
    //
    // QQ 音乐网页版真正的登录入口就是 QQ 互联：client_id=100497308，授权后回跳
    // y.qq.com/portal/wx_redirect.html?login_type=1，那一页用拿到的 code 调
    // QQConnectLogin.LoginServer.QQLogin，把 qqmusic_key / qm_keyst 写进 y.qq.com
    // 的 cookie。这里直接开它的授权页：账号密码 / 扫码都由腾讯自己的页面处理，
    // 我们只管事后从 y.qq.com 读 cookie。
    loginUrl:
        'https://graph.qq.com/oauth2.0/show?which=Login&display=pc'
        '&response_type=code&client_id=100497308'
        '&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html'
        '%3Flogin_type%3D1%26surl%3Dhttps%3A%2F%2Fy.qq.com%2F'
        '&state=state&scope=get_user_info%2Cget_app_friends',
    loginHost: 'y.qq.com',
    cookieKeys: <String>['qqmusic_key', 'qm_keyst'],
    kind: AccountDomain.music,
    loginHint: 'QQ 账号密码 / 扫码授权',
    desktopUa: true,
  ),

  /// 酷狗登录后是 token + userid 成对出现，只有 token 不算数
  /// （userid 缺了取不到「我的」任何东西）。
  kugou(
    id: 'kugou',
    name: '酷狗音乐',
    short: '酷狗',
    // 实探结论：酷狗所有网页登录路由都被自己的 WAF 拦掉（见
    // webLoginBlocked 的注释）。这里留首页地址只作记录，实际不会打开。
    loginUrl: 'https://www.kugou.com/',
    loginHost: 'www.kugou.com',
    cookieKeys: <String>['token', 'userid'],
    requiresAllKeys: true,
    kind: AccountDomain.music,
    loginHint: '用酷狗 App 扫码登录',
    webLoginBlocked: true,
    qrLogin: true,
  ),

  /// B 站（哔哩哔哩）：视频与有声合集这边用它的分 P 合集 + 大会员音轨。
  /// 登录后 CookieManager 里会写 SESSDATA —— 带上它 playurl 才会回
  /// Hi-Res/杜比音轨（见 bili.dart 的 pickAudioUrl(preferHiRes:)）。
  bili(
    id: 'bili',
    name: '哔哩哔哩',
    short: 'B站',
    loginUrl: 'https://passport.bilibili.com/login',
    loginHost: 'bilibili.com',
    cookieKeys: <String>['SESSDATA'],
    kind: AccountDomain.book,
    loginHint: '扫码 / 账号密码登录',
    desktopUa: true,
  );

  const AccountPlatform({
    required this.id,
    required this.name,
    required this.short,
    required this.loginUrl,
    required this.loginHost,
    required this.cookieKeys,
    required this.kind,
    required this.loginHint,
    this.requiresAllKeys = false,
    this.desktopUa = false,
    this.webLoginBlocked = false,
    this.qrLogin = false,
  });

  /// 落盘用的稳定标识。改这里等于把用户已有的登录态丢掉。
  final String id;

  /// 全名，用在账号页标题。
  final String name;

  /// 短名，用在行尾和按钮上（一行放不下全名）。
  final String short;

  /// 网页版登录地址。
  final String loginUrl;

  /// 登录页所在的 host。WebView 只在这个 host 下读 cookie ——
  /// 登录流程中间会跳第三方（QQ 的 ptlogin、酷狗的 passport），
  /// 那些域名的 cookie 不是我们要的。
  final String loginHost;

  /// 判定「已登录」需要的 cookie 名。
  final List<String> cookieKeys;

  /// true = 全部 key 都要在（酷狗），false = 任一即可。
  final bool requiresAllKeys;

  /// 这个平台的内容属于音乐还是听书。
  final AccountDomain kind;

  /// true = 这个平台的登录页要桌面 UA 才给登录入口。
  ///
  /// 实探记录（2026-10-28，720x1280 模拟器）：
  ///   · 网易云手机站的登录页在 y.music.163.com/m/login，移动 UA 直接出
  ///     「手机号登录」+ 第三方账号，移动 UA 就够。
  ///   · QQ 音乐的移动站（i2.y.qq.com）整页只有「下载APP」，**没有任何
  ///     登录入口**；登录页只在桌面路由 y.qq.com/n/ryqq/login 下。
  ///   · 酷狗同理：m.kugou.com 首页只有「下载酷狗 / 成为会员」，登录链接
  ///     在 www.kugou.com 桌面头部。
  ///   · 喜马拉雅移动 UA 正常出二维码 + 验证码登录。
  /// 所以「移动 UA 一定更好」是错的，这条要按平台实测决定。
  final bool desktopUa;

  /// true = 这家的网页登录被对方站点的风控挡死，点了也只会得到一页白字。
  ///
  /// 实探证据（2026-10-28，同一台雷电模拟器）：
  ///   · `/newuc/login/`、`/newuc/login/index`、`/yy/login/` 直接返回
  ///     「Access Deny ! No Actions !」（27 / 15 字节的纯文本），桌面 UA
  ///     也一样 —— 不是 UA 问题，是 WAF 按环境指纹拒。
  ///   · `/newuc/user/login`、首页这类路由要登录态才给内容，匿名只回首页。
  ///   · 首页本身能开，但它的登录按钮在 1200px 桌面头部最右端，720px 屏
  ///     上被挤出视口，滚也滚不到（头部是 fixed + 固定最小宽度）。
  /// 与其给用户一个必然失败的入口，不如把这一行标成不可用并写清原因 ——
  /// 酷狗的个性化推荐接口（user/recommand）同样要真 token，本来就用不上。
  final bool webLoginBlocked;

  /// 登录页会给的登录方式，写进副标题让用户知道点进去要准备什么。
  /// 只是提示语：真正用哪种方式由对方页面决定，改了我们也不用跟着改。
  final String loginHint;

  /// true = 这家不走 WebView，改用自己的登录通道弹窗（目前只有酷狗）。
  ///
  /// 酷狗网页登录被它自己的 WAF 全封（见 webLoginBlocked 的证据），但登录
  /// **接口**是活的，酷狗手机 App 走的就是这套。所以这一家改成扫码：
  /// lib/account/kugou_qr_page.dart 打开二维码轮询页，拿到的 token + userid
  /// 拼成同样形状的 cookie 串落盘，下游取「我的」的逻辑一行都不用改。
  final bool qrLogin;

  /// 某个域下的全部平台，顺序即 values 里的声明顺序。
  static List<AccountPlatform> forDomain(AccountDomain d) => [
    for (final p in AccountPlatform.values)
      if (p.kind == d) p,
  ];

  static AccountPlatform? byId(String id) {
    for (final p in AccountPlatform.values) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// 这段 cookie 算不算「已登录这个平台」。
  ///
  /// 只认键名与「值非空」，不校验格式：各家的 token 形态（长度、字符集、
  /// 是否 JWT）都可能在无通知的情况下变，多校验一次只会在某天把
  /// 正常登录判成没登录。
  bool isLoggedIn(String cookie) {
    if (cookie.trim().isEmpty) return false;
    if (requiresAllKeys) {
      return cookieKeys.every((k) => cookieValue(cookie, k) != null);
    }
    return cookieKeys.any((k) => cookieValue(cookie, k) != null);
  }
}

/// 平台内容域。听书与音乐在界面上分属两个模式（见 lib/app_mode.dart）。
enum AccountDomain { music, book }

/// 从一段 a=1; b=2 的 cookie 串里取 key 的值。取不到返回 null。
///
/// 手写解析而不用 Cookie 类：喜马拉雅的键名是 1&_token，带 & 号，
/// Cookie.fromSetCookieValue 那套是按 RFC 名字符集写的，见到 & 会当成
/// 分隔符切坏。
String? cookieValue(String cookie, String key) {
  for (final part in cookie.split(';')) {
    final s = part.trim();
    if (s.isEmpty) continue;
    final eq = s.indexOf('=');
    if (eq <= 0) continue;
    if (s.substring(0, eq).trim() == key) {
      final v = s.substring(eq + 1).trim();
      return v.isEmpty ? null : v;
    }
  }
  return null;
}

/// 把新读到的一段 cookie 合并进旧的：同名以新值为准，旧的其余键保留。
///
/// 为什么不能直接整段覆盖：CookieManager 给的串可能只覆盖当前 host，
/// 而上一轮登录换来的 _xmLog、userid 这些还在别的域名下 —— 整段覆盖
/// 会把它们弄丢，表现为「重新登录一次反而取不到推荐了」。
String mergeCookie(String? old, String fresh) {
  final out = <String, String>{};
  void eat(String s) {
    for (final part in s.split(';')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      final eq = t.indexOf('=');
      if (eq <= 0) continue;
      out[t.substring(0, eq).trim()] = t.substring(eq + 1).trim();
    }
  }

  if (old != null) eat(old);
  eat(fresh);
  return out.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// 把 cookie 串转成发请求时要带的 Cookie 头。空串返回 null（别发一个空头）。
String? cookieHeader(String cookie) {
  final t = cookie.trim();
  return t.isEmpty ? null : t;
}

/// 酷狗扫码登录成功后，把接口给的 token + userid 拼成 cookie 串。
///
/// 为什么还要拼成 cookie：AccountPlatform.kugou 的 cookieKeys 就是
/// ['token','userid'] 且 requiresAllKeys，下游 AccountStore / isLoggedIn /
/// 取推荐全部按这个形状读。扫码通道只是换了「怎么拿到这两个值」，
/// 落盘形状保持一致，才是最小的改动面。
String kugouCookie({required String token, required int userid}) =>
    'token=$token; userid=$userid';
