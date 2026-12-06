/// 酷狗登录 —— 手机号验证码 / 扫码，并行的两条路，都不走它被封死的网页。
///
/// 为什么唯独酷狗不用 WebView（其余三家都走 lib/account/login_page.dart）：
/// 酷狗把网页登录入口整个封了，`/newuc/login/` 之类的路由一律回
/// 「Access Deny ! No Actions !」（27 字节），桌面 UA、移动 UA、带不带 cookie
/// 都一样 —— 是 WAF 按环境指纹拒，不是我们参数不对。但它的**登录接口**
/// 是活的（`login-user.kugou.com` / `gateway.kugou.com`），酷狗 App 用的
/// 就是这套：`/v7/send_mobile_code` 发短信、`/v7/login_by_verifycode` 校验、
/// `/v2/qrcode` 出码。所以这页做两个页签，和酷狗 App 一样并行：
///   · 手机号登录：11 位手机号 + 短信验证码（默认页签，最常用）
///   · 扫码登录：手机酷狗扫二维码
///
/// 这套协议有三段加密（AES-128-CBC 随机 key + RSA 包 key + md5 签名），
/// 不是我们自己写的：用 pub.dev 的 `kugou_api` 0.2.0（vendored 到
/// packages/kugou_api，只把 pointycastle 钉回 3.x 与本仓一致）。
///
/// 两条路拿到的都是 token + userid，落盘形式仍是 cookie 串
/// （`token=…; userid=…`），和另外三家走同一套 AccountStore。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kugou_api/kugou_api.dart' as kg;

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../ui/ios/nav.dart';
import '../core/motion.dart';
import '../core/meilo_type.dart';
import '../ui/ios/app_icons.dart';
import '../ui/ios/kit.dart';
import '../ui/pressable.dart';
import 'account_platform.dart';

/// 打开酷狗登录页。登录成功返回 cookie 串，取消返回 null。
///
/// 与另外三家的网页登录同一条规矩：[CupertinoPageRoute] +
/// `fullscreenDialog: true`，iOS 原生「自下而上」的模态形态。
Future<String?> openKugouLogin(BuildContext context) {
  return Navigator.of(context).push<String>(
    CupertinoPageRoute<String>(
      fullscreenDialog: true,
      builder: (_) => const KugouLoginPage(),
    ),
  );
}

class KugouLoginPage extends StatefulWidget {
  const KugouLoginPage({super.key});

  @override
  State<KugouLoginPage> createState() => _KugouLoginPageState();
}

class _KugouLoginPageState extends State<KugouLoginPage> {
  final kg.KuGouApi _api = kg.KuGouApi();

  /// 0 = 手机号（默认，日常最常用），1 = 扫码。
  int _tab = 0;

  // ---- 扫码 ----
  StreamSubscription<kg.QrCodeState>? _qrSub;
  Uint8List? _png;
  String _qrHint = '正在取二维码…';
  bool _qrDone = false;

  // ---- 手机号 ----
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _code = TextEditingController();
  Timer? _tick;
  int _left = 0; // 验证码倒计时剩余秒数
  bool _sending = false;
  bool _logging = false;

  String? _error;

  @override
  void initState() {
    super.initState();
    // 刻意不在这里 `_startQr()`：默认页签是手机号登录，多数人根本不会切过去；
    // 一进页面就先打一次 `/v2/qrcode` 是白花的请求 + 白跑的轮询流（还会在
    // 用户已经关掉页面之后继续回包）。切换页签时才启动（见 IosSegmented）。
  }

  @override
  void dispose() {
    unawaited(_qrSub?.cancel());
    _tick?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  // ============================ 扫码 ============================

  void _startQr() {
    unawaited(_qrSub?.cancel());
    setState(() {
      _png = null;
      _qrHint = '正在取二维码…';
      _qrDone = false;
    });
    _qrSub = _api.login
        .qrCodeStream(qrimg: true)
        .listen(
          (state) {
            if (!mounted || _tab != 1) return;
            switch (state) {
              case kg.QrCodeState.waiting:
                setState(() {
                  _png = _decodeDataUrl(_api.login.qrInfo?.qrImg);
                  _qrHint = '用酷狗 App 扫一扫';
                });
              case kg.QrCodeState.scanned:
                setState(() => _qrHint = '已扫描，请在手机上确认登录');
              case kg.QrCodeState.confirmed:
                final token = _api.login.token;
                final userid = _api.login.userid;
                if (token == null || token.isEmpty) {
                  setState(() => _error = '未能获取登录凭证，请重新扫码');
                  return;
                }
                _qrDone = true;
                Navigator.of(context)
                    .pop(kugouCookie(token: token, userid: userid ?? 0));
              case kg.QrCodeState.expired:
                setState(() {
                  _png = null;
                  _qrHint = '二维码已过期，点下面刷新';
                });
              case kg.QrCodeState.error:
                setState(() {
                  _png = null;
                  _error = '取二维码失败，检查网络后刷新';
                });
            }
          },
          onError: (Object e) {
            // 已经切回手机号页签时，扫码流的失败不该在验证码那一屏弹红条。
            if (mounted && _tab == 1) {
              setState(() => _error = '取二维码失败：$e');
            }
          },
        );
  }

  /// 接口回的图片是 data URL（`data:image/png;base64,…`），要剥掉前缀再解码。
  Uint8List? _decodeDataUrl(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final comma = raw.indexOf(',');
    final b64 = comma >= 0 ? raw.substring(comma + 1) : raw;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  // =========================== 手机号 ===========================

  /// 必须先自己卡这一道：库里的 byCaptcha 会对手机号做 substring(0,2)/(10)，
  /// 传 11 位以下的串会直接抛 RangeError（实测 '123' 就把进程打挂了）。
  bool get _phoneOk => RegExp(r'^1\d{10}$').hasMatch(_phone.text.trim());

  Future<void> _sendCode() async {
    if (_sending) return;
    if (!_phoneOk) {
      setState(() => _error = '手机号要 11 位，且以 1 开头');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final r = await _api.login.sendCaptcha(phone: _phone.text.trim());
      if (!mounted) return;
      if (r.success) {
        setState(() => _left = 60);
        _tick?.cancel();
        _tick = Timer.periodic(const Duration(seconds: 1), (t) {
          if (!mounted) {
            t.cancel();
            return;
          }
          setState(() {
            _left = _left - 1;
            if (_left <= 0) t.cancel();
          });
        });
      } else {
        setState(() => _error = _captchaError(r.errorCode, r.message));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '验证码没发出去：$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 库把失败包成 CaptchaResult(success:false, errorCode:?, message:'请求失败: KuGouApiException(… code: 20010 …)')，
  /// errorCode 经常是 null，真正的码藏在 message 文本里 —— 两个来源都试。
  int? _codeOf(String? msg) {
    final m = RegExp(r'code:\s*(\d+)').firstMatch(msg ?? '');
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  String _captchaError(int? code, String? msg) {
    switch (code ?? _codeOf(msg)) {
      case 20010:
        return '该手机号无法用于登录，请核对后重试';
      case 20015:
        return '今日验证码次数已达上限，请明天再试';
      case 20016:
        return '发送过于频繁，请 1 分钟后重试';
      case 20017:
        return '手机号格式不正确';
      default:
        return msg ?? '验证码发送失败，请稍后重试';
    }
  }

  Future<void> _loginByCode() async {
    if (_logging) return;
    if (!_phoneOk) {
      setState(() => _error = '请输入 11 位有效手机号');
      return;
    }
    if (_code.text.trim().length < 4) {
      setState(() => _error = '请输入收到的短信验证码');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _logging = true;
      _error = null;
    });
    try {
      final r = await _api.login.byCaptcha(
        phone: _phone.text.trim(),
        captcha: _code.text.trim(),
      );
      if (!mounted) return;
      final token = r.token;
      if (token != null && token.isNotEmpty && r.success == true) {
        Navigator.of(context)
            .pop(kugouCookie(token: token, userid: r.userId ?? 0));
        return;
      }
      setState(() => _error = _loginError(r.message));
    } catch (_) {
      if (mounted) setState(() => _error = '登录失败，请检查网络后重试');
    } finally {
      if (mounted) setState(() => _logging = false);
    }
  }

  /// byCaptcha 失败时把异常折进 message（形如 KuGouApiException(… code: 20021 …)），
  /// 从里面把 code 抠出来翻成可读提示；抠不到就给一句通用提示。
  String _loginError(String? msg) {
    switch (_codeOf(msg)) {
      case 20021:
        return '验证码错误或已过期，请重新获取';
      case 20028:
        return '请切换至二维码扫码登录';
      case 20010:
        return '手机号无效，请核对后重试';
      default:
        return '登录失败，请稍后重试';
    }
  }

  // ============================ 界面 ============================

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    // 画布与全站同源：纯色 / 渐变 / 封面取色统一走 pageDecoration，
    // Scaffold 透明 —— 登录页不再是一块孤立的平色。
    return DecoratedBox(
      decoration: MeiloSkin.pageDecoration(dark),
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
                      dark: dark,
                      width: 38,
                      height: 38,
                      onTap: () => Navigator.of(context).pop(),
                      child: Icon(
                        AppIcons.close,
                        size: 19,
                        color: MeiloSkin.text(dark),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '登录 酷狗音乐',
                            style: MeiloType.headline(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                          ),
                          Text(
                            _tab == 0 ? '手机号收验证码登录' : '手机酷狗扫二维码，不用输密码',
                            style: MeiloType.footnote(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: IosSegmented(
                  labels: const <String>['手机号登录', '扫码登录'],
                  selected: _tab,
                  onChanged: (i) {
                    if (i == _tab) return;
                    HapticFeedback.selectionClick();
                    setState(() {
                      _tab = i;
                      _error = null;
                    });
                    // 只在扫码页签里轮询：切到手机号就把流停掉，免得后台
                    // 一直打登录接口，回来时再重新取一张新码。
                    if (i == 1) {
                      _startQr();
                    } else {
                      unawaited(_qrSub?.cancel());
                    }
                  },
                ),
              ),
              if (_error != null)
                Container(
                  width: double.infinity,
                  color: accent.withValues(alpha: 0.10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Text(
                    _error!,
                    style: MeiloType.footnote(tracking).copyWith(color: accent),
                  ),
                ),
              Expanded(
                child: _tab == 0
                    ? _phonePane(dark, tracking, accent)
                    : _qrPane(dark, tracking, accent),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _qrPane(bool dark, double tracking, Color accent) {
    // 二维码是固定的 260dp 方块 + 两行说明：横屏 / 分屏时纵向空间常常不到
    // 340dp，不给滚动容器就会直接溢出（黄黑条）。这里中心对齐只在够高时生效，
    // 不够高就从上往下滚。
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 260,
              height: 260,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(IosKit.cardRadius),
              ),
              child: _png == null
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CupertinoActivityIndicator(
                        radius: 11,
                        color: Color(0xFF3C3C43),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(12),
                      child: Image.memory(
                        _png!,
                        filterQuality: FilterQuality.none,
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            Text(
              _qrHint,
              textAlign: TextAlign.center,
              style: MeiloType.body(tracking)
                  .copyWith(color: _qrDone ? accent : MeiloSkin.sub(dark)),
            ),
            const SizedBox(height: 20),
            _pillButton(
              label: '刷新二维码',
              icon: AppIcons.refresh,
              color: accent,
              filled: false,
              onTap: () {
                if (!_qrDone) _startQr();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _phonePane(bool dark, double tracking, Color accent) {
    final labelStyle = MeiloType.body(tracking)
        .copyWith(color: MeiloSkin.text(dark));
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            decoration: BoxDecoration(
              color: MeiloSkin.card(dark),
              borderRadius: BorderRadius.circular(IosKit.cardRadius),
            ),
            child: Column(
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: IosKit.rowInset,
                    vertical: 6,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 64,
                        child: Text('手机号', style: labelStyle),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _phone,
                          keyboardType: TextInputType.phone,
                          inputFormatters: <TextInputFormatter>[
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(11),
                          ],
                          style: labelStyle,
                          cursorColor: accent,
                          onChanged: (_) => setState(() => _error = null),
                          decoration: InputDecoration(
                            hintText: '11 位手机号',
                            hintStyle: MeiloType.body(tracking)
                                .copyWith(color: MeiloSkin.faint(dark)),
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  indent: IosKit.rowInset,
                  endIndent: IosKit.rowInset,
                  color: MeiloSkin.hairline(dark),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: IosKit.rowInset,
                    vertical: 6,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 64,
                        child: Text('验证码', style: labelStyle),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _code,
                          keyboardType: TextInputType.number,
                          inputFormatters: <TextInputFormatter>[
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          style: labelStyle,
                          cursorColor: accent,
                          onChanged: (_) => setState(() => _error = null),
                          decoration: InputDecoration(
                            hintText: '短信里的 6 位数字',
                            hintStyle: MeiloType.body(tracking)
                                .copyWith(color: MeiloSkin.faint(dark)),
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _pillButton(
                        label: _left > 0
                            ? '${_left}s 后重发'
                            : (_sending ? '发送中…' : '获取验证码'),
                        color: accent,
                        filled: false,
                        compact: true,
                        onTap: (_left > 0 || _sending) ? null : _sendCode,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _pillButton(
            label: _logging ? '登录中…' : '登录',
            color: accent,
            filled: true,
            busy: _logging,
            onTap: _logging ? null : _loginByCode,
          ),
          const SizedBox(height: 14),
          Text(
            '验证码由酷狗官方发送，本应用不会保存你的手机号，仅存储登录凭证。',
            textAlign: TextAlign.center,
            style: MeiloType.footnote(tracking)
                .copyWith(color: MeiloSkin.faint(dark)),
          ),
        ],
      ),
    );
  }

  Widget _pillButton({
    required String label,
    required Color color,
    required bool filled,
    IconData? icon,
    bool compact = false,
    bool busy = false,
    VoidCallback? onTap,
  }) {
    final fg = filled ? MeiloAccent.content(color) : color;
    // 紧凑档（验证码行）旁边还挤着输入框，正文字号在 320dp 上会把
    // 「120s 后重发」顶到行外：降到 footnote，并给一个最小宽度，倒计时
    // 位数变化时按钮也不会左右跳。
    final labelText = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 1,
      softWrap: false,
      style:
          (compact
                  ? MeiloType.footnote(iosTracking(context))
                  : MeiloType.body(iosTracking(context)))
              .copyWith(color: fg, fontWeight: FontWeight.w600),
    );
    final labelWidget = compact
        ? ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 64),
            child: labelText,
          )
        : labelText;
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => AnimatedOpacity(
        duration: Motion.fast,
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: compact ? 34 : 50,
          padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 18),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled
                ? color
                : (pressed
                      ? color.withValues(alpha: 0.12)
                      : Colors.transparent),
            borderRadius: BorderRadius.circular(999),
            border: filled
                ? null
                : Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CupertinoActivityIndicator(radius: 8, color: fg),
                )
              else if (icon != null)
                Icon(icon, size: 16, color: fg),
              if (busy || icon != null) const SizedBox(width: 6),
              labelWidget,
            ],
          ),
        ),
      ),
    );
  }
}
