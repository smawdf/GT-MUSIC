/// 网页登录页 —— 四家平台共用一套：开对方的网页版、让用户自己登录、
/// 登录完把 cookie 从系统 CookieManager 里读回来。
///
/// 为什么不做「自己的账号密码表单」：
///   · 四家的密码登录都要额外过一遍风控（网易云的 weapi 要 RSA 加密的
///     手机号与密码、酷狗要 md5 签名、QQ 要 ptlogin 跳转），任何一家改
///     协议就全废；
///   · 二维码 / 短信 / 一键登录是对方页面自己的强项，用人家的页面就顺带
///     把这些方式全支持了；
///   · 密码输进对方的登录页，比输进一个第三方 App 的表单更可信。
///
/// 读 cookie 用 WebViewCookieManager.getCookies(domain:) —— 它读的是系统
/// CookieManager 的 cookie jar，**HttpOnly 的也能读到**（网易云的 MUSIC_U
/// 就是 HttpOnly，document.cookie 拿不到它）。这一点决定了整个方案能不能成。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../ui/ios/app_icons.dart';

import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../ui/ios/kit.dart';
import '../ui/ios/nav.dart';
import 'account_platform.dart';

/// 打开某个平台的登录页。登录成功返回 cookie 串，取消返回 null。
///
/// [CupertinoPageRoute] + `fullscreenDialog: true`：iOS 的原生模态形态 ——
/// 自下而上弹起、左上角是「取消」。网页登录本来就是一屏独立任务，
/// 用 Material 的整页推入会让它看起来像站点里的下一层内容。
Future<String?> openAccountLogin(
  BuildContext context,
  AccountPlatform p, {
  bool clearCookies = false,
}) {
  return Navigator.of(context).push<String>(
    CupertinoPageRoute<String>(
      fullscreenDialog: true,
      builder: (_) => AccountLoginPage(platform: p, clearCookies: clearCookies),
    ),
  );
}

/// 清空 WebView CookieJar。退出登录 / 过期重登前调用，避免旧 cookie
/// 在新一轮登录后被立刻读回来。没有 WebView 平台实现时静默跳过。
Future<void> clearAccountWebViewCookies() async {
  if (WebViewPlatform.instance == null) return;
  try {
    await WebViewCookieManager().clearCookies();
  } catch (_) {
    // CookieManager 清失败不该拦住退出/重登流程。
  }
}

/// 页面报错回传的 console 前缀，见 [AccountLoginPageState._watchPageError]。
const String _kPageErrorTag = '[ptlogin] ';

class AccountLoginPage extends StatefulWidget {
  const AccountLoginPage({
    super.key,
    required this.platform,
    this.clearCookies = false,
  });

  final AccountPlatform platform;

  /// true = 打开页面前先清空 WebView cookie（过期重登时避免旧 cookie 被读回）。
  final bool clearCookies;

  @override
  State<AccountLoginPage> createState() => AccountLoginPageState();
}

class AccountLoginPageState extends State<AccountLoginPage> {
  late final WebViewController _web;
  final WebViewCookieManager _jar = WebViewCookieManager();

  /// 0..1，网页加载进度。薄薄一条进度条，不挡页面。
  double _progress = 0;

  /// 正在读 cookie。按钮在这期间变灰，避免连点读到半截。
  bool _reading = false;

  /// 上一次读到的判断结果，用来给顶栏换文案。
  bool _loggedIn = false;

  String? _error;

  /// 登录诊断：一切关键节点都打 `[qqlogin]` 前缀。release 包里 `debugPrint`
  /// 仍会进 logcat（tag `flutter`），所以 `adb logcat -s flutter` 就能看到
  /// 打开地址、每次跳转、页面 JS 报错、最终读到的 cookie 名。
  void _diag(String message) => debugPrint('[qqlogin] $message');

  @override
  void initState() {
    super.initState();
    _buildController();
    if (widget.clearCookies && WebViewPlatform.instance != null) {
      // 过期重登：先同步把 _web 建好（避免首帧 build 读 late _web 抛错），
      // 再异步清空旧 cookie 后再 loadRequest，防止立刻读回旧失效凭证。
      unawaited(_clearAndLoad());
    } else {
      _loadLoginUrl();
    }
  }

  Future<void> _clearAndLoad() async {
    try {
      await _jar.clearCookies();
    } catch (_) {
      // 清失败就照常加载，不拦登录。
    }
    if (!mounted) return;
    _loadLoginUrl();
  }

  void _loadLoginUrl() {
    unawaited(_web.loadRequest(Uri.parse(widget.platform.loginUrl)));
    _diag('open ${widget.platform.id}: ${widget.platform.loginUrl}');
  }

  void _buildController() {
    // 排查登录页问题用：打开 WebView 的 DevTools 调试口（adb forward 到
    // webview_devtools_remote_<pid> 后走 CDP 就能看到页面报错和网络请求）。
    // 只在 debug 构建或显式 --dart-define=WEBVIEW_DEBUG=true 时开，正式包不留口子。
    const bool wantWebViewDebug =
        kDebugMode || bool.fromEnvironment('WEBVIEW_DEBUG');
    if (wantWebViewDebug &&
        WebViewPlatform.instance is AndroidWebViewPlatform) {
      unawaited(AndroidWebViewController.enableDebugging(true));
    }
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        widget.platform.desktopUa
            // 桌面 UA：QQ 音乐与酷狗的登录入口只存在于桌面站，移动站首页
            // 连一个「登录」都没有（只有「下载APP」），所以这两个平台必须
            // 假装成桌面浏览器。理由见 AccountPlatform.desktopUa 的注释。
            ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'
            // 移动 UA：网易云 / 喜马拉雅的登录页是移动站，移动 UA 直接出
            // 「手机号登录」和二维码，比桌面站干净得多。
            : 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      )
      // 网页登录最大的坑是「白屏但没有任何错误」：主文档 200、进度到 100、
      // 页面上什么都没有，只有 JS 报错能说明原因。这条日志落 logcat，
      // 排查时 `adb logcat | grep 登录页` 即可，正常使用不打扰任何人。
      ..setOnConsoleMessage((m) {
        // 页面自己把 ptlogin 的报错文案吐上来（见 _watchPageError）：服务端
        // 回的「提交参数错误」只写在页面 DOM 里，翻成顶栏提示才看得见。
        if (m.message.startsWith(_kPageErrorTag)) {
          final text = m.message.substring(_kPageErrorTag.length).trim();
          if (text.isNotEmpty && mounted && text != _error) {
            setState(() => _error = text);
          }
          return;
        }
        if (m.message.contains('[qqlogin]')) {
          _diag('JS ${m.message}');
          return;
        }
        if (m.level == JavaScriptLogLevel.error) {
          _diag('JS-ERROR ${m.message}');
        }
      })
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (v) {
            if (mounted) setState(() => _progress = v / 100);
          },
          onPageStarted: (url) => _diag('start $url'),
          onPageFinished: (_) async {
            if (mounted) setState(() => _progress = 1);
            final url = await _web.currentUrl();
            _diag('finished $url');
            // 桌面站按 1200px 宽排版，720px 屏幕上只露左边一截，登录按钮
            // 正好在最右边。这里量一次 scrollWidth，宽了就整页等比缩回来。
            if (widget.platform.desktopUa) await _fitDesktopPage();
            await _watchPageError();
            await _installDiagHook();
            await _refreshState();
          },
          onWebResourceError: (e) {
            _diag(
              'resourceError main=${e.isForMainFrame} code=${e.errorCode} '
              '${e.description} ${e.url}',
            );
            // 单页失败不致命（登录流程里广告域、埋点域经常失败），
            // 只有主文档失败才提示。
            if (e.isForMainFrame == true && mounted) {
              setState(() => _error = e.description);
            }
          },
        ),
      );
  }

  /// 把页面里的报错文案捞到顶栏。
  ///
  /// ptlogin 的失败原因（「提交参数错误」「验证码错误」…）是服务端的 ptuiCB
  /// 文案，只写进页面的 #err_m 节点，WebView 读不到别人的 DOM。这里注入一段
  /// 轮询，值一变就带前缀 console.log 出来，由 setOnConsoleMessage 落到顶栏。
  Future<void> _watchPageError() async {
    if (!widget.platform.loginUrl.contains('ptlogin2.qq.com')) return;
    try {
      await _web.runJavaScript(r'''
        (function () {
          if (window.__gtErrHook) return;
          window.__gtErrHook = 1;
          var last = '';
          setInterval(function () {
            var e = document.querySelector('#err_m') ||
                    document.querySelector('.err_m') ||
                    document.querySelector('#error_tips');
            var t = e ? (e.innerText || e.textContent || '').trim() : '';
            if (t && t !== last) { last = t; console.log('[ptlogin] ' + t); }
          }, 700);
        })();
      ''');
    } catch (_) {
      // 注入失败只是少一条提示，不影响登录本身。
    }
  }

  /// 每个页面注入一次诊断钩子：URL / 标题 / 可见报错文案一变就 console.log
  /// 出去（setOnConsoleMessage 里转成 [qqlogin]）。OAuth 授权页（graph.qq.com）
  /// 的失败原因常常只写在页面文字里，靠这个抓。
  Future<void> _installDiagHook() async {
    try {
      await _web.runJavaScript(r'''
        (function () {
          if (window.__gtDiagHook) return;
          window.__gtDiagHook = 1;
          var last = '';
          setInterval(function () {
            try {
              var el = document.querySelector(
                '#err_m,.err_m,#error_tips,.error_tips,.err,.ui-error,.login-error');
              var err = el ? (el.innerText || el.textContent || '').trim() : '';
              var s = location.href + ' | ' + (document.title || '') + ' | ' + err;
              if (s !== last) { last = s; console.log('[qqlogin] ' + s.slice(0, 500)); }
            } catch (e) {}
          }, 800);
        })();
      ''');
    } catch (_) {
      // 注入失败不影响登录。
    }
  }

  /// 把比屏幕宽的桌面页等比缩到屏幕宽。
  ///
  /// 用 scrollWidth 现量而不是写死一个缩放值：QQ 的 ptlogin 本来就是窄页
  /// （不缩），酷狗首页是 1200px 的桌面排版（缩到 0.6 左右才看得见头部
  /// 的登录按钮）。写死一个数必然两头不讨好。
  Future<void> _fitDesktopPage() async {
    try {
      await _web.runJavaScript(r'''
        (function () {
          var w = document.documentElement.scrollWidth || 0;
          var vw = window.innerWidth || 0;
          if (w > vw && vw > 0) {
            var z = Math.max(0.4, Math.floor((vw / w) * 100) / 100);
            document.documentElement.style.zoom = String(z);
          }
          // 桌面站的登录入口在头部最右，窄屏上常常被挤出视口。按文字找
          // （不猜 class，站改版也不怕）并滚到屏幕中间，免得用户以为打不开。
          var nodes = document.querySelectorAll('a,button,span,div');
          for (var i = 0; i < nodes.length; i++) {
            if ((nodes[i].textContent || '').trim() === '登录' &&
                nodes[i].offsetParent !== null) {
              nodes[i].scrollIntoView({ block: 'center' });
              break;
            }
          }
        })();
      ''');
    } catch (_) {
      // 页面自己不让改就算了，缩不缩都只是体验问题，不影响登录。
    }
  }

  /// 读一次 cookie jar。
  ///
  /// 只读登录页那个域：登录流程会跳到第三方（QQ 的 ptlogin、酷狗的
  /// passport），那些域的 cookie 不是我们要的，混进来还会把判定搞脏。
  Future<String> _readCookie() async {
    final uri = Uri.parse('https://${widget.platform.loginHost}/');
    final list = await _jar.getCookies(domain: uri);
    // 只打 cookie 名与长度，不打值（值就是登录凭证）。
    _diag(
      'cookie ${uri.host}: [${list.map((c) => '${c.name}(${c.value.length})').join(',')}]',
    );
    return list.map((c) => '${c.name}=${c.value}').join('; ');
  }

  Future<void> _refreshState() async {
    try {
      final cookie = await _readCookie();
      final ok = widget.platform.isLoggedIn(cookie);
      if (!mounted) return;
      setState(() {
        _loggedIn = ok;
        if (ok) _error = null;
      });
    } catch (_) {
      // 读失败只在按「完成」时报，翻页时静默 —— 用户还没打算提交。
    }
  }

  Future<void> _finish() async {
    setState(() => _reading = true);
    try {
      final cookie = await _readCookie();
      if (!mounted) return;
      final ok = widget.platform.isLoggedIn(cookie);
      _diag('finish: isLoggedIn=$ok');
      if (ok) {
        Navigator.of(context).pop(cookie);
        return;
      }
      setState(() => _error = '尚未检测到 ${widget.platform.short} 登录状态，请先在下方网页中完成登录');
    } catch (_) {
      if (mounted) setState(() => _error = '读取登录状态失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.platform;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tracking = iosTracking(context);
    // 画布与全站同源：纯色 / 渐变 / 封面取色统一走 pageDecoration，
    // Scaffold 透明，登录页与其它页之间不再有色差。
    return DecoratedBox(
      decoration: MeiloSkin.pageDecoration(isDark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
              child: Row(
                children: <Widget>[
                  IosGlassPillButton(
                    semanticLabel: '关闭',
                    dark: isDark,
                    width: 38,
                    height: 38,
                    onTap: () => Navigator.of(context).pop(),
                    child: Icon(
                      AppIcons.close,
                      size: 19,
                      color: MeiloSkin.text(isDark),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '登录 ${p.name}',
                          style: MeiloType.headline(tracking)
                              .copyWith(color: MeiloSkin.text(isDark)),
                        ),
                        Text(
                          _loggedIn ? '已读到登录凭证' : '在下面的网页里完成登录',
                          style: MeiloType.footnote(tracking).copyWith(
                            color: _loggedIn
                                ? iosAccent(context)
                                : MeiloSkin.sub(isDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IosGlassPillButton(
                    semanticLabel: '完成',
                    dark: isDark,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    onTap: _reading ? null : _finish,
                    child: _reading
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CupertinoActivityIndicator(
                              radius: 8,
                              color: iosAccent(context),
                            ),
                          )
                        : Text(
                            '完成',
                            style: MeiloType.body(tracking).copyWith(
                              fontSize: 15,
                              color: iosAccent(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ],
              ),
            ),
            if (_progress < 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    height: 2.5,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        widthFactor: _progress <= 0
                            ? 0.18
                            : _progress.clamp(0.05, 1.0),
                        child: ColoredBox(color: iosAccent(context)),
                      ),
                    ),
                  ),
                ),
              ),
            if (_error != null)
              Container(
                width: double.infinity,
                color: iosAccent(context).withValues(alpha: 0.10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Text(
                  _error!,
                  style: MeiloType.footnote(tracking)
                      .copyWith(color: iosAccent(context)),
                ),
              ),
            Expanded(child: WebViewWidget(controller: _web)),
          ],
        ),
        ),
      ),
    );
  }
}
