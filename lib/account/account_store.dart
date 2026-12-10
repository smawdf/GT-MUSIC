/// 登录态落盘 —— 每个平台一段 cookie，存在私有 SharedPreferences 里。
///
/// 四件刻意的取舍：
///   1. **加密**（2026-11-05 改）。值不再是明文 JSON，而是 AndroidKeyStore 里
///      那把 AES-256/GCM 密钥加密后的 Base64（见 secret_box.dart 与
///      android/.../SecretBox.kt）。密钥不可导出，拿到 prefs 文件也解不开。
///      拿不到 Keystore 时（单测 / 个别机器）退回 'plain:' 前缀明文 ——
///      功能优先，绝不让用户因为加密不可用就丢登录态。
///   2. **旧明文自动迁移**：老版本写在 acct.sessions 的明文，读到就地改写成
///      v2 密文并删掉旧键，用户什么都不用做。
///   3. **不整段覆盖**（见 mergeCookie）：一次登录可能只刷新一部分键。
///   4. **读写都吞异常**：落盘层坏了不该让用户进不去 App，这和主题、模式
///      那几个控制器的处理一致。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'account_platform.dart';
import 'secret_box.dart';
import 'session_renew.dart';

/// 一个平台的登录态。
class AccountSession {
  const AccountSession({
    required this.platform,
    required this.cookie,
    this.nickname,
    this.savedAt = 0,
    this.checkedAt = 0,
    this.expiredAt = 0,
  });

  /// 平台 id（AccountPlatform.id）。
  final String platform;

  /// 该平台域的 cookie 串（a=1; b=2）。
  final String cookie;

  /// 登录页里读回来给自己看的名字。取不到就是 null，界面显示「已登录」。
  ///
  /// 为什么不硬取：各家昵称的接口各一套，为了一个副标题去爬四个私有接口
  /// 不划算；真要显示，等首页推荐拉回来之后再顺手补。
  final String? nickname;

  /// 上次更新的毫秒时间戳（登录成功那一刻）。
  final int savedAt;

  /// 上次「站方明确认了这串 cookie」的毫秒时间戳；0 = 从没核过。
  ///
  /// 和 savedAt 分开记：登录时间不等于有效时间。cookie 没有 exp，唯一能确定
  /// 它还能用的证据，是体检通过或续期成功的那一刻。界面拿它算「几天前确认过」，
  /// 也拿它做续期限频（见 AccountStore.renew）。
  final int checkedAt;

  /// 上次「被站方明确拒绝」的毫秒时间戳；0 = 没被拒过。
  ///
  /// 这不是过期时间（cookie 本身没有 exp），而是**观测到的失效证据**：
  /// 某个需要登录的接口回了 400/-460，就说明这串 cookie 站方已经不认了。
  /// 存下来只在界面上提示「可能已失效」，cookie 本身仍留着 —— 用户点一下
  /// 重新登录即可覆盖，不必先手动退出。
  final int expiredAt;

  bool get expired => expiredAt > 0;

  /// 距上次确认有效过了多久。checkedAt 为 0 时返回 null（没核过）。
  Duration? get sinceChecked {
    if (checkedAt <= 0) return null;
    final int d = DateTime.now().millisecondsSinceEpoch - checkedAt;
    return Duration(milliseconds: d < 0 ? 0 : d);
  }

  /// 这个登录态在 [d] 内被确认过（续期限频用）。
  bool checkedWithin(Duration d) {
    final Duration? since = sinceChecked;
    return since != null && since < d;
  }

  AccountPlatform? get meta => AccountPlatform.byId(platform);

  bool get active => meta?.isLoggedIn(cookie) ?? false;

  String get label => nickname?.trim().isNotEmpty == true ? nickname! : '已登录';

  Map<String, Object?> toJson() => <String, Object?>{
    'platform': platform,
    'cookie': cookie,
    'nickname': nickname,
    'savedAt': savedAt,
    if (checkedAt > 0) 'checkedAt': checkedAt,
    if (expiredAt > 0) 'expiredAt': expiredAt,
  };

  static AccountSession? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final p = raw['platform'];
    final c = raw['cookie'];
    if (p is! String || c is! String || p.isEmpty) return null;
    if (AccountPlatform.byId(p) == null) return null;
    final n = raw['nickname'];
    return AccountSession(
      platform: p,
      cookie: c,
      nickname: n is String && n.isNotEmpty ? n : null,
      savedAt: raw['savedAt'] is int ? raw['savedAt'] as int : 0,
      checkedAt: raw['checkedAt'] is int ? raw['checkedAt'] as int : 0,
      expiredAt: raw['expiredAt'] is int ? raw['expiredAt'] as int : 0,
    );
  }
}

/// 所有平台的登录态，按平台 id 索引。
class AccountBook {
  const AccountBook(this.byPlatform);

  static const AccountBook empty = AccountBook(<String, AccountSession>{});

  final Map<String, AccountSession> byPlatform;

  AccountSession? operator [](AccountPlatform p) => byPlatform[p.id];

  bool isLoggedIn(AccountPlatform p) => this[p]?.active ?? false;

  String? cookieOf(AccountPlatform p) {
    final s = this[p];
    if (s == null || !s.active) return null;
    return cookieHeader(s.cookie);
  }

  Iterable<AccountSession> get active =>
      byPlatform.values.where((s) => s.active);

  int get count => active.length;

  /// 这个平台上次是否被站方拒绝过（界面用来提示「可能已失效」）。
  bool expiredOf(AccountPlatform p) => this[p]?.expired ?? false;

  AccountBook withSession(AccountSession s) {
    final m = Map<String, AccountSession>.from(byPlatform);
    m[s.platform] = s;
    return AccountBook(m);
  }

  AccountBook without(AccountPlatform p) {
    final m = Map<String, AccountSession>.from(byPlatform)..remove(p.id);
    return AccountBook(m);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'v': 1,
    'sessions': byPlatform.values.map((s) => s.toJson()).toList(),
  };

  static AccountBook parse(String? body) {
    if (body == null || body.trim().isEmpty) return empty;
    try {
      final raw = jsonDecode(body);
      if (raw is! Map) return empty;
      final list = raw['sessions'];
      if (list is! List) return empty;
      final out = <String, AccountSession>{};
      for (final e in list) {
        final s = AccountSession.tryParse(e);
        if (s != null) out[s.platform] = s;
      }
      return AccountBook(out);
    } catch (_) {
      // 脏数据当没有 —— 用户顶多重新登录一次，不会因此进不去 App。
      return empty;
    }
  }
}

/// 落盘。键名带 acct. 前缀，和 app.mode / skin.* 分得清。
class AccountStore {
  const AccountStore();

  /// v1：明文 JSON。只读，读到就迁移成 [sealedKey] 并删掉自己。
  static const String prefsKey = 'acct.sessions';

  /// v2：密文（Base64），或 'plain:' + JSON。
  static const String sealedKey = 'acct.sessions.v2';

  /// 明文兜底前缀。只在 Keystore 不可用（单测 / 极端机器）时出现。
  static const String plainPrefix = 'plain:';

  /// 续期限频：同一个平台 6 小时内不重复打站方首页。
  static const Duration renewEvery = Duration(hours: 6);

  static const SecretBox _box = SecretBox();

  /// 所有「读-改-写」共用一条队列。后台 touch / markExpired / renew 与用户退出
  /// 的 remove 可能同时在飞：没有这道串行化，先读后写的那个会把刚被删掉的
  /// session 重新写回磁盘（用户退了登录，重启又「已登录」）。
  static Future<void>? _tail;

  /// 原始密文 → 解码结果的缓存。raw key 一变（SharedPreferences.setMockInitialValues
  /// 或用户重登）就自动失效，冷启动后同一份 sealed 只读一次 Keystore / 解密一次。
  static String? _cachedRaw;
  static AccountBook? _cachedBook;

  /// 并发 load() 合并：5 个调用者同时进来只有一个真的去 _open(sealed)。
  static String? _inflightRaw;
  static Future<String?>? _inflightOpen;

  /// 测试用：清掉串行队列与缓存，避免用例之间互相等待 / 串数据。
  @visibleForTesting
  static void resetForTest() {
    _tail = null;
    _cachedRaw = null;
    _cachedBook = null;
    _inflightRaw = null;
    _inflightOpen = null;
  }

  /// 在串行队列里跑一段读-改-写。[load] 本身不排队（纯读），但负责落盘的
  /// 几个方法必须整段占有队列，直到写盘结束。
  static Future<T> _serialized<T>(Future<T> Function() action) {
    // 队列空闲时同步起步，保留原有调用时序（页面体检后立刻落盘再 setState）。
    // 有前序写时排队等它结束，绝不并发。
    final previous = _tail;
    final result = previous == null
        ? Future<T>.sync(action)
        : previous.then((_) => action());
    late final Future<void> settled;
    void release() {
      if (identical(_tail, settled)) _tail = null;
    }

    settled = result.then<void>(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    _tail = settled;
    return result;
  }

  /// 内部状态：解不开密文时给 AccountBook.empty，并带 decryptFailed=true，
  /// 让 markExpired / touch / clearExpired 不把空本子写回磁盘。
  Future<({AccountBook book, bool decryptFailed})> _loadStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sealed = prefs.getString(sealedKey);
      if (sealed != null && sealed.isNotEmpty) {
        if (sealed == _cachedRaw && _cachedBook != null) {
          return (book: _cachedBook!, decryptFailed: false);
        }
        // 并发合并：同一个 sealed 同时只开一次。
        final inflight = _inflightOpen;
        if (inflight != null && sealed == _inflightRaw) {
          final json = await inflight;
          if (json == null) return (book: AccountBook.empty, decryptFailed: true);
          final parsed = AccountBook.parse(json);
          _cachedRaw = sealed;
          _cachedBook = parsed;
          return (book: parsed, decryptFailed: false);
        }
        _inflightRaw = sealed;
        final Future<String?> open = _open(sealed);
        _inflightOpen = open;
        String? json;
        try {
          json = await open;
        } finally {
          if (identical(_inflightOpen, open)) {
            _inflightOpen = null;
            _inflightRaw = null;
          }
        }
        // 密文解不开（换签名重装 / 清了 Keystore）：当没有登录态，但绝不 wipe 磁盘。
        if (json == null) return (book: AccountBook.empty, decryptFailed: true);
        final parsed = AccountBook.parse(json);
        _cachedRaw = sealed;
        _cachedBook = parsed;
        return (book: parsed, decryptFailed: false);
      }
      final legacy = prefs.getString(prefsKey);
      if (legacy != null && legacy.isNotEmpty) {
        final book = AccountBook.parse(legacy);
        final ok = await _write(prefs, jsonEncode(book.toJson()), book);
        // 只有真的写成功才删旧键，否则下次启动还能重试迁移。
        if (ok) await prefs.remove(prefsKey);
        return (book: book, decryptFailed: false);
      }
      return (book: AccountBook.empty, decryptFailed: false);
    } catch (_) {
      return (book: AccountBook.empty, decryptFailed: false);
    }
  }

  /// _serialized 内部专用：绝不 await _tail，避免自锁。
  Future<({AccountBook book, bool decryptFailed})> _loadUnlocked() =>
      _loadStatus();

  /// 公开读：先等前序写排空，保证 put() 之后立刻 load() 能看到新 session。
  Future<AccountBook> load() async {
    final pending = _tail;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    return (await _loadUnlocked()).book;
  }

  Future<AccountBook> save(AccountBook book) => _serialized(() => _saveUnlocked(book));

  Future<AccountBook> _saveUnlocked(AccountBook book) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _write(prefs, jsonEncode(book.toJson()), book);
    } catch (_) {
      // 落盘失败不拦流程：本次会话里内存态仍然生效。
    }
    return book;
  }

  /// 写成密文；Keystore 不可用时退回 plain: 明文。
  ///
  /// 返回是否真的写成功 —— 迁移旧 v1 时只有成功才删旧键。
  Future<bool> _write(
    SharedPreferences prefs,
    String json,
    AccountBook book,
  ) async {
    final String? sealed = await _box.encrypt(json);
    // 拿不到 Keystore 才落到明文分支；能加密就一定是密文。
    final String payload = sealed ?? '$plainPrefix$json';
    var ok = await prefs.setString(sealedKey, payload);
    if (!ok) ok = await prefs.setString(sealedKey, payload);
    String writtenPayload = payload;
    if (!ok && sealed != null) {
      // 密文写不进去（prefs 容量/权限）时退回明文，宁可明文也别丢登录态。
      writtenPayload = '$plainPrefix$json';
      ok = await prefs.setString(sealedKey, writtenPayload);
    }
    if (ok) {
      // 缓存键用「实际落盘的值」：下次 load 命中后零次解密 IPC。
      _cachedRaw = writtenPayload;
      _cachedBook = book;
    }
    return ok;
  }

  /// 读出明文 JSON；解不开返回 null。
  Future<String?> _open(String stored) async {
    if (stored.startsWith(plainPrefix)) {
      return stored.substring(plainPrefix.length);
    }
    return _box.decrypt(stored);
  }

  /// 写入（或合并）一个平台的 cookie。
  ///
  /// fresh 是 CookieManager 刚读回来的串，会和磁盘上已有的同名键合并 ——
  /// 见 mergeCookie 的注释。
  Future<AccountBook> put(
    AccountPlatform platform,
    String fresh, {
    String? nickname,
  }) =>
      _serialized(() async {
        final loaded = await _loadUnlocked();
        // 解不开密文时当空本子：用户仍然能重新登录并覆盖掉坏密文。
        final book = loaded.book;
        final old = book[platform]?.cookie;
        final merged = mergeCookie(old, fresh);
        final int now = DateTime.now().millisecondsSinceEpoch;
        return _saveUnlocked(
          book.withSession(
            AccountSession(
              platform: platform.id,
              cookie: merged,
              nickname: nickname ?? book[platform]?.nickname,
              savedAt: now,
              // 刚登录完，站方当然认这串 —— 顺手记成「已确认」，省一次体检。
              checkedAt: now,
            ),
          ),
        );
      });

  /// 标记「这个登录态已经被站方拒绝」（接口回 400/-460 时调）。
  ///
  /// 只打标记、不动 cookie：cookie 清掉的话，用户下次进账号页看到的是
  /// 「未登录」，得自己想起来是哪一步出的问题；留着它 + 一句「可能已失效」
  /// 才是可操作的提示。重新登录成功时 put() 会写成新的（expiredAt=0）。
  Future<AccountBook> markExpired(AccountPlatform platform) =>
      _serialized(() async {
        final loaded = await _loadUnlocked();
        // 临时解不开（Keystore 争用）时绝不能拿空本子覆盖磁盘。
        if (loaded.decryptFailed) return loaded.book;
        final book = loaded.book;
        final old = book[platform];
        // 后台体检在飞的这会儿用户可能已经退出：别把不存在的 session 写回来。
        if (old == null) return book;
        return _saveUnlocked(
          book.withSession(
            AccountSession(
              platform: old.platform,
              cookie: old.cookie,
              nickname: old.nickname,
              savedAt: old.savedAt,
              checkedAt: old.checkedAt,
              expiredAt: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );
      });

  /// 反悔：站方这回认了这串 cookie，就把之前的失效标记摘掉。
  ///
  /// 只在「主动体检确认有效」时调；被动失败留下的标记不会自己消失，否则
  /// 用户看到的会是一条早就修好了的旧警告。
  Future<AccountBook> clearExpired(AccountPlatform platform) =>
      _serialized(() async {
        final loaded = await _loadUnlocked();
        if (loaded.decryptFailed) return loaded.book;
        final book = loaded.book;
        final old = book[platform];
        if (old == null || !old.expired) return book;
        return _saveUnlocked(
          book.withSession(
            AccountSession(
              platform: old.platform,
              cookie: old.cookie,
              nickname: old.nickname,
              savedAt: old.savedAt,
              checkedAt: old.checkedAt,
            ),
          ),
        );
      });

  /// 记一次「站方刚确认这串 cookie 有效」，并把失效标记摘掉。
  ///
  /// 只更新 checkedAt：cookie 原样、savedAt（登录时间）也不动。界面靠它
  /// 显示「几天前确认过」，续期靠它限频。
  Future<AccountBook> touch(AccountPlatform platform) =>
      _serialized(() async {
        final loaded = await _loadUnlocked();
        if (loaded.decryptFailed) return loaded.book;
        final book = loaded.book;
        final old = book[platform];
        // 体检在飞时用户退出了：别复活这个 session。
        if (old == null) return book;
        return _saveUnlocked(
          book.withSession(
            AccountSession(
              platform: old.platform,
              cookie: old.cookie,
              nickname: old.nickname,
              savedAt: old.savedAt,
              checkedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );
      });

  /// 续期一次：让站方把 cookie 重写一遍（网易云会换 __csrf），并记下确认时间。
  ///
  /// 断网 / 站方没给新值 → 原样返回，不动本地。只有真拿到新 cookie 才落盘，
  /// 免得把一次超时写成「刚刚确认过」。
  ///
  /// 网络请求**不占串行锁**：6 秒里用户完全可以登录另一个平台。拿续期结果
  /// 回来后再进锁重读一次磁盘，合并进那一刻的最新账本（而不是过期的快照）。
  Future<AccountBook> renew(
    AccountPlatform platform, {
    SetCookieGetter get = httpSetCookies,
  }) async {
    // Step 1：读当前 session（load 会等前序写排空，不持有锁）。
    final initial = await load();
    final old = initial[platform];
    if (old == null || !old.active) return initial;

    // Step 2：网络等待在锁外。
    final RenewalResult r = await renewCookie(platform, old.cookie, get: get);
    if (!r.changed) return initial;

    // Step 3：拿最新账本合并，别把网络期间登录的其它平台回滚掉。
    return _serialized(() async {
      final loaded = await _loadUnlocked();
      if (loaded.decryptFailed) return loaded.book;
      final current = loaded.book;
      final latest = current[platform];
      if (latest == null || !latest.active) return current;
      return _saveUnlocked(
        current.withSession(
          AccountSession(
            platform: latest.platform,
            cookie: mergeCookie(latest.cookie, r.cookie),
            nickname: latest.nickname,
            savedAt: latest.savedAt,
            checkedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      );
    });
  }

  Future<AccountBook> remove(AccountPlatform platform) =>
      _serialized(() async {
        final loaded = await _loadUnlocked();
        if (loaded.decryptFailed) return loaded.book;
        return _saveUnlocked(loaded.book.without(platform));
      });
}
