import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:gt_listen/account/secret_box.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const store = AccountStore();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    AccountStore.resetForTest();
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    AccountStore.resetForTest();
  });

  Future<void> seed(AccountBook book) async {
    final prefs = await SharedPreferences.getInstance();
    final json = jsonEncode(book.toJson());
    await prefs.setString(
      AccountStore.sealedKey,
      'stub:${base64Encode(utf8.encode(json))}',
    );
  }

  Future<String?> disk() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AccountStore.sealedKey);
  }

  String stubEncrypt(String plain) =>
      'stub:${base64Encode(utf8.encode(plain))}';

  String stubDecrypt(String blob) => utf8.decode(base64Decode(blob.substring(5)));

  group('并发 load 合并 + raw key 缓存', () {
    test('5 次并发 load 只解密一次；后续 load 命中缓存；改 prefs 自动失效', () async {
      final book = AccountBook.empty.withSession(
        const AccountSession(
          platform: 'netease',
          cookie: 'MUSIC_U=fresh',
          savedAt: 1,
        ),
      );
      await seed(book);

      var decrypts = 0;
      messenger.setMockMethodCallHandler(secretBoxChannel, (call) async {
        if (call.method == 'decrypt') {
          decrypts++;
          // 故意加一点延迟，让 5 个调用者都挤进同一个 inflight。
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return stubDecrypt((call.arguments as Map)['blob']! as String);
        }
        return stubEncrypt((call.arguments as Map)['plain']! as String);
      });
      addTearDown(installSecretBoxStub);

      final loaded = await Future.wait<AccountBook>(
        List<Future<AccountBook>>.generate(5, (_) => store.load()),
      );
      for (final b in loaded) {
        expect(b.cookieOf(AccountPlatform.netease), 'MUSIC_U=fresh');
      }
      expect(decrypts, 1, reason: '5 次并发只读一次 Keystore');

      // 缓存命中：后续 load 零次解密。
      await store.load();
      expect(decrypts, 1, reason: 'raw key 未变应命中缓存');

      // setMockInitialValues 换 sealed：raw key 变了，缓存自动失效。
      final second = AccountBook.empty.withSession(
        const AccountSession(
          platform: 'qq',
          cookie: 'qqmusic_key=new',
          savedAt: 2,
        ),
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.sealedKey: stubEncrypt(jsonEncode(second.toJson())),
      });
      final after = await store.load();
      expect(after.cookieOf(AccountPlatform.qq), 'qqmusic_key=new');
      expect(decrypts, 2, reason: 'raw key 变化必须重新解密');
    });
  });

  group('SecretBox 重试与写盘保护', () {
    test('瞬时解密失败重试一次后恢复；两次都失败不覆盖磁盘', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(secretBoxChannel, (call) async {
        if (call.method == 'decrypt') {
          calls++;
          if (calls == 1) return null; // 第一次瞬时失败
          return stubDecrypt((call.arguments as Map)['blob']! as String);
        }
        return stubEncrypt((call.arguments as Map)['plain']! as String);
      });
      addTearDown(installSecretBoxStub);

      final book = AccountBook.empty.withSession(
        const AccountSession(
          platform: 'netease',
          cookie: 'MUSIC_U=recovered',
          savedAt: 1,
        ),
      );
      await seed(book);
      final loaded = await store.load();
      expect(loaded.cookieOf(AccountPlatform.netease), 'MUSIC_U=recovered');
      expect(calls, 2, reason: '瞬时失败要重试一次');

      // 两次都解不开：markExpired / touch 都不能把空本子写回磁盘。
      messenger.setMockMethodCallHandler(secretBoxChannel, (call) async => null);
      AccountStore.resetForTest();
      final before = await disk();
      final expired = await store.markExpired(AccountPlatform.netease);
      final touched = await store.touch(AccountPlatform.netease);
      expect(expired.count, 0);
      expect(touched.count, 0);
      expect(await disk(), before, reason: '解不开时不能 wipe 磁盘');
    });

    test('MissingPluginException 立即返回 null，不挂起', () async {
      messenger.setMockMethodCallHandler(secretBoxChannel, null);
      final before = DateTime.now();
      final result = await const SecretBox().decrypt('whatever');
      final elapsed = DateTime.now().difference(before);
      expect(result, isNull);
      expect(elapsed.inMilliseconds, lessThan(100),
          reason: '无 handler 应立即返回');
    });
  });

  group('renew 不持锁、合并最新账本', () {
    test('renew(netease) 期间 put(qq) 不被回滚', () async {
      await seed(
        AccountBook.empty.withSession(
          const AccountSession(
            platform: 'netease',
            cookie: 'MUSIC_U=abc; __csrf=OLD',
            savedAt: 1,
          ),
        ),
      );

      final renew = store.renew(
        AccountPlatform.netease,
        get: (uri, headers) async {
          // 网络等待期间，另一个平台完成登录。
          await store.put(AccountPlatform.qq, 'qqmusic_key=concurrent');
          return <String>['__csrf=NEW; Path=/'];
        },
      );
      final result = await renew;
      expect(
        cookieValue(result.cookieOf(AccountPlatform.netease)!, '__csrf'),
        'NEW',
      );
      final finalBook = await store.load();
      expect(
        cookieValue(finalBook.cookieOf(AccountPlatform.netease)!, 'MUSIC_U'),
        'abc',
      );
      expect(finalBook.cookieOf(AccountPlatform.qq), 'qqmusic_key=concurrent',
          reason: '网络期间登录的 QQ 不能被过期快照回滚');
    });
  });

  group('load 等待 in-flight put', () {
    test('put 后立即 load 看到新 session', () async {
      final put = store.put(AccountPlatform.netease, 'MUSIC_U=fresh');
      final read = store.load();
      await put;
      expect((await read).cookieOf(AccountPlatform.netease), 'MUSIC_U=fresh');
    });
  });

  group('遗留 bili 会话 JSON 被忽略', () {
    test('load 静默丢掉 bili，只保留三个音乐平台', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(<String, Object?>{
          'v': 1,
          'sessions': <Object?>[
            <String, Object?>{
              'platform': 'bili',
              'cookie': 'SESSDATA=old',
              'savedAt': 1,
            },
            <String, Object?>{
              'platform': 'netease',
              'cookie': 'MUSIC_U=ok',
              'savedAt': 2,
            },
            <String, Object?>{
              'platform': 'qq',
              'cookie': 'qqmusic_key=ok',
              'savedAt': 3,
            },
            <String, Object?>{
              'platform': 'kugou',
              'cookie': 'token=t; userid=1',
              'savedAt': 4,
            },
          ],
        }),
      });
      final book = await store.load();
      expect(book.count, 3);
      expect(book.cookieOf(AccountPlatform.netease), 'MUSIC_U=ok');
      expect(book.cookieOf(AccountPlatform.qq), 'qqmusic_key=ok');
      expect(book.cookieOf(AccountPlatform.kugou), 'token=t; userid=1');
      expect(book.byPlatform.containsKey('bili'), isFalse);
    });
  });
}
