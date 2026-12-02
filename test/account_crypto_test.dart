import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/account/account_platform.dart';
import 'package:gt_listen/account/account_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secret_box_stub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const store = AccountStore();

  setUp(() {
    installSecretBoxStub();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('登录态加密落盘', () {
    test('新写入走 v2：不再出现 v1 明文键', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccountStore.prefsKey), isNull);
      final sealed = prefs.getString(AccountStore.sealedKey);
      expect(sealed, isNotNull);
      // 落盘的是密文：看不出登录态原文，也不该出现 plain: 前缀。
      expect(sealed!.contains('MUSIC_U'), isFalse);
      expect(sealed.startsWith(AccountStore.plainPrefix), isFalse);
      // 读回来还是原来那份登录态。
      expect(
        (await store.load()).cookieOf(AccountPlatform.netease),
        'MUSIC_U=abc',
      );
    });

    test('老的 v1 明文会自动迁移成 v2，并删掉旧键', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.prefsKey: jsonEncode(
          AccountBook.empty
              .withSession(
                const AccountSession(
                  platform: 'netease',
                  cookie: 'MUSIC_U=legacy',
                  savedAt: 7,
                ),
              )
              .toJson(),
        ),
      });
      final book = await store.load();
      expect(book.cookieOf(AccountPlatform.netease), 'MUSIC_U=legacy');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AccountStore.prefsKey), isNull, reason: '旧明文要删');
      expect(prefs.getString(AccountStore.sealedKey), isNotNull);
    });

    test('没有 Keystore 的机器退回明文落盘，不丢登录态', () async {
      // 通道查无实现时 SecretBox 返回 null，v2 那一格退回 plain: 前缀。
      // 真机上对应「Keystore 不可用的定制 ROM / 通道没接上」。
      installUnavailableSecretBox();
      addTearDown(installSecretBoxStub);
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      final prefs = await SharedPreferences.getInstance();
      final sealed = prefs.getString(AccountStore.sealedKey);
      expect(sealed!.startsWith(AccountStore.plainPrefix), isTrue);
      expect(
        (await store.load()).cookieOf(AccountPlatform.netease),
        'MUSIC_U=abc',
      );
    });

    test('解不开的密文当没有登录态，不崩', () async {
      // 换签名重装 / 清了 Keystore 之后，旧的密文再也解不开。
      SharedPreferences.setMockInitialValues(<String, Object>{
        AccountStore.sealedKey: 'AAAAAAAAAAAAAAAA',
      });
      final book = await store.load();
      expect(book.count, 0);
    });
  });

  group('会话新鲜度（checkedAt）', () {
    test('登录成功即记一次「已确认」，并写进 JSON', () async {
      final book = await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      final s = book[AccountPlatform.netease]!;
      expect(s.checkedAt, greaterThan(0));
      expect(s.checkedWithin(const Duration(hours: 6)), isTrue);
      final json = book.toJson()['sessions']! as List;
      expect((json.single as Map)['checkedAt'], isA<int>());
    });

    test('没核过的会话不算「确认过」；行副标题只写「已登录」，不报时间', () {
      const never = AccountSession(platform: 'netease', cookie: 'MUSIC_U=a');
      expect(never.checkedWithin(const Duration(hours: 6)), isFalse);

      final now = DateTime.now();
      final threeDaysAgo = AccountSession(
        platform: 'netease',
        cookie: 'MUSIC_U=a',
        savedAt: now.subtract(const Duration(days: 3)).millisecondsSinceEpoch,
      );
      expect(threeDaysAgo.checkedWithin(const Duration(hours: 6)), isFalse);
      // 界面上只写「已登录」：不再有把登录时间报到副标题里的 getter。
      expect(threeDaysAgo.nickname, isNull);
    });

    test('touch 只更新 checkedAt，cookie 与 savedAt 都不动', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      final before = (await store.load())[AccountPlatform.netease]!;
      final touched = (await store.touch(
        AccountPlatform.netease,
      ))[AccountPlatform.netease]!;
      expect(touched.cookie, 'MUSIC_U=abc');
      expect(touched.savedAt, before.savedAt);
      expect(touched.checkedAt, greaterThanOrEqualTo(before.checkedAt));
    });

    test('touch 顺手摘掉失效标记（站方这回认了）', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      await store.markExpired(AccountPlatform.netease);
      expect((await store.load()).expiredOf(AccountPlatform.netease), isTrue);
      final after = (await store.touch(
        AccountPlatform.netease,
      ))[AccountPlatform.netease]!;
      expect(after.expired, isFalse);
      expect(after.cookie, 'MUSIC_U=abc');
    });
  });

  group('续期接进落盘层', () {
    test('站方写了新 __csrf 就落盘，并刷新 checkedAt', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc; __csrf=OLD');
      final book = await store.renew(
        AccountPlatform.netease,
        get: (Uri uri, Map<String, String> headers) async => <String>[
          '__csrf=NEW; Path=/',
        ],
      );
      final s = book[AccountPlatform.netease]!;
      expect(cookieValue(s.cookie, '__csrf'), 'NEW');
      expect(cookieValue(s.cookie, 'MUSIC_U'), 'abc');
      expect(s.checkedWithin(const Duration(minutes: 5)), isTrue);
    });

    test('站方没给新 cookie：一个字节都不动', () async {
      await store.put(AccountPlatform.netease, 'MUSIC_U=abc');
      final before = (await store.load())[AccountPlatform.netease]!;
      final book = await store.renew(
        AccountPlatform.netease,
        get: (Uri uri, Map<String, String> headers) async => const <String>[],
      );
      final after = book[AccountPlatform.netease]!;
      expect(after.cookie, before.cookie);
      expect(after.checkedAt, before.checkedAt);
    });

    test('没登录过的平台续期是空操作', () async {
      final book = await store.renew(
        AccountPlatform.qq,
        get: (Uri uri, Map<String, String> headers) async => <String>[
          'a=1; Path=/',
        ],
      );
      expect(book.count, 0);
    });
  });
}
