/// 设置 →「账号」。
///
/// 三家音乐平台各一行：登录态、登录 / 退出。推荐内容不放这里 —— 它属于首页
/// （「每日推荐」一栏），账号页只管登录与登录态。
/// 不推 Navigator 路由，理由和设置页其它二级板块一致（单壳 + 底部玻璃簇），
/// 所以这一页是一个纯 Column，由设置页塞进同一个 CustomScrollView —— 因此
/// 这里不画 Scaffold、不铺底色，也不再加左右 16：外层分组已经给过了。
/// 行控件的全部数值来自 `ios/kit.dart`（与设置页同一份），不在这里另写。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import '../account/account_platform.dart';
import '../account/account_store.dart';
import '../account/kugou_qr_page.dart';
import '../account/login_page.dart';
import '../account/my_music.dart';
import '../account/recommend.dart';
import '../account/session_check.dart';
import '../account/session_renew.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import 'common.dart';
import 'confirm_sheet.dart';
import 'ios/kit.dart';
import 'toast.dart';

/// 平台方图标 29dp（iOS 设置行的方形图标边长），圆角走 radiusRowCover。
const double _iconBox = IosKit.iconSize + 6;

/// 方形图标里的字形 16dp：字号比行标题小一档，方块才不会显得塞得满。
const double _iconGlyph = 16;

/// 账号板块。
class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    this.onChanged,
    this.get = httpGetText,
    this.setCookies = httpSetCookies,
  });

  /// 登录态变化后回传，让目录页那一行立刻改副标题。
  final ValueChanged<AccountBook>? onChanged;

  /// 推荐请求的出口。默认是真 HTTP，单测里换成假响应 —— 三家的 JSON 形状
  /// 都已经在 recommend.dart 里各自有解析器覆盖，这里只需要证明「登录态变了
  /// 就去要一次」。
  final RecommendGetter get;

  /// 续期请求的出口（只取响应里的 Set-Cookie）。默认真 HTTP，单测换成空表 ——
  /// 让账号页在测试里不会因为一次续期去打真网络。
  final SetCookieGetter setCookies;

  @override
  State<AccountPage> createState() => AccountPageState();
}

class AccountPageState extends State<AccountPage> {
  AccountBook _book = AccountBook.empty;
  bool _loadingBook = true;

  /// 每次手动改 [_book] 就 +1。后台体检拿到的是某一瞬间的快照，若这期间
  /// 用户已经登录 / 退出，旧快照绝不能写回来把新状态盖掉。
  int _bookEpoch = 0;

  /// 当前正在走登录或退出流程的平台 id：挡住连点与并发。
  String? _busy;

  /// 只有真正走登录页时才在行尾显示转圈与「正在打开登录页…」，
  /// 退出确认期间仅互斥挡连点，不改文案、不挂无限转圈动画。
  bool _busyIsLogin = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final book = await const AccountStore().load();
    if (!mounted) return;
    setState(() {
      _book = book;
      _bookEpoch++;
      _loadingBook = false;
    });
    widget.onChanged?.call(book);
    if (book.count > 0) {
      unawaited(_verifySessions(book));
    }
  }

  /// 打开账号页顺手做两件事：先体检，再续期。
  ///
  /// 体检：cookie 没有过期时间，只能问站方还认不认。只对有核验能力的平台
  /// 动手（目前只有网易云）；判不出来的一律不动，免得把网络抖动写成一辈子
  /// 的「已失效」。
  ///
  /// 续期：访问一次平台首页，把响应里的 Set-Cookie 合并回本地（网易云会重写
  /// 短命的 __csrf，这是真续期；QQ / 喜马拉雅没有可续的东西，等于顺手确认）。
  /// 6 小时内不重复打，不把账号页变成心跳包。
  Future<void> _verifySessions(AccountBook book) async {
    final epoch = _bookEpoch;
    // 旧快照不许覆盖手动登录 / 退出后的新状态；下面每一次 await 之后都复查。
    bool fresh() => mounted && epoch == _bookEpoch;
    AccountBook current = book;
    var changed = false;
    for (final AccountPlatform p in AccountPlatform.values) {
      if (!fresh()) return;
      final AccountSession? session = current[p];
      if (session == null || !session.active) continue;

      final SessionCheck r = await checkAccountSession(
        p,
        current.cookieOf(p),
        get: widget.get,
      );
      if (!fresh()) return;
      if (r.verdict == SessionVerdict.expired) {
        if (!current.expiredOf(p)) {
          current = await const AccountStore().markExpired(p);
          if (!fresh()) return;
          changed = true;
        }
        continue; // 站方都说没登录了，不用再去续。
      }
      if (r.verdict == SessionVerdict.valid) {
        // 必须在 touch() 之前取！touch 刚把 checkedAt 写成 now，之后再问
        // checkedWithin(renewEvery) 永远为真，__csrf 续期就成了死代码。
        final bool needsRenew =
            !(current[p]?.checkedWithin(AccountStore.renewEvery) ?? true);
        // 体检通过就记一次 checkedAt：清掉旧的失效标记，也给续期限频用。
        // 行副标题只写「已登录」，不替站方下「确认过」这种结论。
        current = await const AccountStore().touch(p);
        if (!fresh()) return;
        changed = true;
        if (!needsRenew) continue;
      } else if (current[p]?.checkedWithin(AccountStore.renewEvery) ?? true) {
        continue;
      }
      final String? before = current[p]?.cookie;
      final AccountBook next = await const AccountStore().renew(
        p,
        get: widget.setCookies,
      );
      if (!fresh()) return;
      if (next[p]?.cookie != before) {
        current = next;
        changed = true;
      }
    }
    if (!fresh() || !changed) return;
    setState(() => _book = current);
    widget.onChanged?.call(current);
  }

  Future<void> _login(AccountPlatform p) async {
    if (_busy != null) return;
    HapticFeedback.selectionClick();
    // 失效重登：行尾按钮 / 整行点进来都算 stale，登录前先清 WebView cookie。
    final stale = _book.isLoggedIn(p) && _book.expiredOf(p);
    setState(() {
      _busy = p.id;
      _busyIsLogin = true;
    });
    try {
      // 酷狗网页登录被站方 WAF 全封，只有扫码通道能用（qrLogin = true）：
      // 弹自己的二维码页，登录成功后它回一段 token=…; userid=… 的 cookie 串，
      // 与网页通道回到这里的形状一致，下面的落盘逻辑不分叉。
      final cookie = p.qrLogin
          ? await openKugouLogin(context)
          : await openAccountLogin(context, p, clearCookies: stale);
      if (cookie == null || !mounted) return;
      // 落盘前即递增代次：防止后台 _verifySessions 竞态把刚写入的新 cookie 错标失效。
      _bookEpoch++;
      final book = await const AccountStore().put(p, cookie);
      // 换账号 / 重新登录：把缓存里那张「我喜欢」清掉，别让库页显示上一个
      // 账号的红心歌（缓存键里带 cookie，这里是双保险，也顺手放掉旧条目）。
      clearMyMusicCache();
      if (!mounted) return;
      setState(() {
        _book = book;
        _bookEpoch++;
      });
      widget.onChanged?.call(book);
      showToast('已登录 ${p.short}');
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _busyIsLogin = false;
        });
      }
    }
  }

  Future<void> _logout(AccountPlatform p) async {
    if (_busy != null) return;
    _busy = p.id;
    _busyIsLogin = false;
    try {
      // 退出是回不来的动作：cookie 一删，「我喜欢」「我的歌单」立刻从库里消失，
      // 想再看到得重新走一遍网页登录。所以先问一句，别让行尾那个小叉一点就掉线。
      final ok = await confirmDestructive(
        context,
        title: '退出${p.short}？',
        message: '退出后需登录的「我喜欢」与个人歌单将暂时移除，重新登录即可恢复。',
        action: '退出登录',
      );
      if (!ok || !mounted) return;
      HapticFeedback.mediumImpact();
      _bookEpoch++;
      final book = await const AccountStore().remove(p);
      if (!p.qrLogin) unawaited(clearAccountWebViewCookies());
      clearMyMusicCache();
      if (!mounted) return;
      setState(() {
        _book = book;
        _bookEpoch++;
      });
      widget.onChanged?.call(book);
      showToast('已退出 ${p.short}');
    } finally {
      _busy = null;
      _busyIsLogin = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final sub = MeiloSkin.sub(dark);
    final faint = MeiloSkin.faint(dark);

    /// 平台图标只在界面层出现：account_platform.dart 是纯 Dart 的登记表，
    /// 不 import Flutter（那样单测里就得起一个 Flutter 绑定）。
    IconData iconOf(AccountPlatform p) => switch (p) {
      AccountPlatform.netease => AppIcons.platformNetease,
      AccountPlatform.qq => AppIcons.platformQq,
      AccountPlatform.kugou => AppIcons.platformKugou,
    };

    /// 分组小标题：与设置页同一套 16/8 内距，这里左内距归零（外层已经缩进）。
    Widget sectionLabel(String text, {double top = 0}) => IosSectionHeader(
      text,
      padding: EdgeInsets.fromLTRB(0, top, 0, MeiloSkin.gapTight),
    );

    Widget platformRow(AccountPlatform p) {
      final ok = _book.isLoggedIn(p);
      final busy = _busy == p.id && _busyIsLogin;
      // 「可能已失效」= cookie 还在，但某个要登录的接口回过 400/-460。
      // 这时行内的主动作从「退出」换成「重新登录」：用户真正要的是把登录态
      // 修好，退出只是副作用。退出仍留在行尾那枚小叉上。
      final stale = ok && _book.expiredOf(p);
      final tint = ok ? accent : faint;
      Widget statusLed(Color color) => Semantics(
        excludeSemantics: true,
        child: SizedBox(
          width: 10,
          height: 10,
          child: CustomPaint(painter: _AccountDotMatrixLed(color: color)),
        ),
      );
      return IosListRow(
        leading: Container(
          width: _iconBox,
          height: _iconBox,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // 未登录时是同尺寸的灰方块：行高不变，列表不会因为登录与否而跳。
            color: tint.withValues(alpha: dark ? 0.22 : 0.14),
            borderRadius: BorderRadius.circular(MeiloSkin.radiusRowCover),
          ),
          child: Icon(iconOf(p), size: _iconGlyph, color: tint),
        ),
        title: p.name,
        subtitle: busy
            ? '正在打开登录页…'
            : ok
            ? (stale ? '已登录 · 登录可能已失效，点此重登' : '已登录')
            : p.loginHint,
        trailing: busy
            ? SizedBox(
                width: 16,
                height: 16,
                child: CupertinoActivityIndicator(radius: 8, color: accent),
              )
            : stale
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFB020).withValues(
                        alpha: dark ? 0.24 : 0.16,
                      ),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: const Color(0xFFFFD27A).withValues(
                          alpha: dark ? 0.85 : 0.7,
                        ),
                        width: 1,
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: const Color(0xFFFFB020).withValues(
                            alpha: dark ? 0.28 : 0.18,
                          ),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        statusLed(const Color(0xFFFFB020)),
                        const SizedBox(width: 4),
                        Text(
                          '需重登',
                          style: MeiloType.footnote(tracking).copyWith(
                            color: const Color(0xFFFFD27A),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Pressable(
                    onTap: () => _login(p),
                    builder: (context, pressed) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: Text(
                        '重新登录',
                        style: MeiloType.body(tracking).copyWith(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Semantics(
                    button: true,
                    label: '退出 ${p.short}',
                    child: Pressable(
                      onTap: () => _logout(p),
                      builder: (context, pressed) => SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: Icon(
                            AppIcons.close,
                            size: 16,
                            color: pressed ? MeiloSkin.text(dark) : faint,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : ok
            // 已登录：勾选表示状态，「退出」是行尾一个明写的动作 —— 行本身
            // 不再当退出键用（一次误触就掉线，而且找不到是谁点的）。
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  statusLed(accent),
                  const SizedBox(width: 6),
                  Icon(AppIcons.checkCircle, size: 18, color: accent),
                  const SizedBox(width: 8),
                  Pressable(
                    onTap: () => _logout(p),
                    builder: (context, pressed) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: Text(
                        '退出',
                        style: MeiloType.body(tracking).copyWith(color: faint),
                      ),
                    ),
                  ),
                ],
              )
            : p.webLoginBlocked && !p.qrLogin
            ? Text(
                '不可用',
                style: MeiloType.body(tracking).copyWith(color: faint),
              )
            : Text(
                p.qrLogin ? '扫码登录' : '登录',
                style: MeiloType.body(tracking)
                    .copyWith(color: accent, fontWeight: FontWeight.w600),
              ),
        titleColor: ok ? MeiloSkin.text(dark) : sub,
        // 已登录的行整行点不动：登录态没有详情页可进，退出这个动作已经
        // 单独摆在行尾；让整行继续兼任退出，跟「点一行去看它」的直觉相反。
        // 例外：登录可能已失效时，整行和行尾的「重新登录」都要能重登。
        // 酷狗虽然 webLoginBlocked，但二维码通道是好的，行要能点。
        onTap: stale
            ? () => _login(p)
            : ok
            ? null
            : p.qrLogin
            ? () => _login(p)
            : p.webLoginBlocked
            ? () => showToast('${p.short}暂不支持网页登录，请稍后再试')
            : () => _login(p),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: MeiloSkin.gapTight),
          child: Text(
            '登录走各家网页，密码不经过本 App；登录态只存本机。',
            style: MeiloType.footnote(tracking)
                .copyWith(color: sub, height: 1.55),
          ),
        ),
        if (_loadingBook)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CupertinoActivityIndicator(radius: 10, color: faint),
              ),
            ),
          )
        else ...<Widget>[
          sectionLabel('音乐', top: MeiloSkin.gapCard),
          IosPlainList(
            children: <Widget>[
              for (final p in AccountPlatform.forDomain(AccountDomain.music))
                platformRow(p),
            ],
          ),
        ],
      ],
    );
  }
}

/// 账号行状态灯：3×3 菱形微点阵 + 柔和外发光，静态绘制无 `repeat()` 动画。
/// 与设置目录页的状态灯同一口径，颜色由调用方按登录态决定。
class _AccountDotMatrixLed extends CustomPainter {
  const _AccountDotMatrixLed({required this.color});

  final Color color;

  static const List<Offset> _offsets = <Offset>[
    Offset(1, 0),
    Offset(0, 1),
    Offset(2, 1),
    Offset(1, 2),
    Offset(1, 1),
    Offset(0.5, 0.5),
    Offset(1.5, 0.5),
    Offset(0.5, 1.5),
    Offset(1.5, 1.5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / 3;
    final center = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(
      center,
      size.width * 0.48,
      Paint()
        ..color = color.withValues(alpha: 0.20)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, size.width * 0.42),
    );
    for (var i = 0; i < _offsets.length; i++) {
      final p = _offsets[i];
      final core = i == 4;
      final radius = step * (core ? 0.28 : i < 4 ? 0.22 : 0.15);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCircle(
            center: Offset(p.dx * step, p.dy * step),
            radius: radius,
          ),
          const Radius.circular(1),
        ),
        Paint()
          ..color = color.withValues(alpha: core ? 1.0 : i < 4 ? 0.88 : 0.54),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AccountDotMatrixLed old) => old.color != color;
}
