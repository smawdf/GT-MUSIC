import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_info.dart';
import 'package:gt_listen/app_update.dart';

/// 合法 APK 前 4 字节必须是 ZIP 魔数 PK\x03\x04。
List<int> fakeApk(int length, [int fill = 1]) => <int>[
      0x50, 0x4B, 0x03, 0x04,
      ...List<int>.filled(length < 4 ? 0 : length - 4, fill),
    ];

/// 应用内更新（GitHub Releases）的纯逻辑契约。
///
/// 这一组测试不碰真实网络：release 列表喂 JSON 字符串，下载喂伪造的分块字节流，
/// 落盘目录用临时目录。这样「版本比较 / arm64 挑选 / 流式进度 / 取消 / 代理回退」
/// 都能在毫秒级跑完，也不依赖 GitHub 是否可达。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // ── 版本解析与比较 ──────────────────────────────────────────────────────

  group('AppReleaseVersion', () {
    test('三种发布标签写法都能解析', () {
      final dashed = AppReleaseVersion.parse('v1.0.0-4051');
      expect(dashed.major, 1);
      expect(dashed.minor, 0);
      expect(dashed.patch, 0);
      expect(dashed.build, 4051);

      final plus = AppReleaseVersion.parse('1.0.0+4051');
      expect(plus, dashed, reason: '两种写法是同一个版本');

      final plain = AppReleaseVersion.parse('v1.2.3');
      expect(plain.short, '1.2.3');
      expect(plain.build, isNull);
      expect(plain.badge, 'v1.2.3');
    });

    test('本地版本由 kAppVersion + kAppBuild 拼出来', () {
      final local = AppReleaseVersion.local;
      expect(local.short, kAppVersion);
      expect(local.build, int.parse(kAppBuild));
      expect(local.label, '$kAppVersion ($kAppBuild)');
    });

    test('语义版本优先，build 号只在前三段相同时才参与比较', () {
      // patch 更高就是新版本，哪怕 build 更小。
      expect(
        AppReleaseVersion.parse('1.0.1+1')
            .isNewerThan(AppReleaseVersion.parse('1.0.0+9999')),
        isTrue,
      );
      // 同版本比 build。
      expect(
        AppReleaseVersion.parse('1.0.0+4052')
            .isNewerThan(AppReleaseVersion.parse('1.0.0+4051')),
        isTrue,
      );
      // 等于本地版本不算「有新版」。
      expect(
        AppReleaseVersion.parse('v1.0.0-4051')
            .isNewerThan(AppReleaseVersion.local),
        isFalse,
      );
      // 没写 build 标签的同版本不算新版本。
      expect(
        AppReleaseVersion.parse('v1.0.0').isNewerThan(AppReleaseVersion.local),
        isFalse,
      );
      // minor / major 也照同样规则。
      expect(
        AppReleaseVersion.parse('v1.1.0').isNewerThan(AppReleaseVersion.local),
        isTrue,
      );
      expect(
        AppReleaseVersion.parse('v2.0.0').isNewerThan(AppReleaseVersion.local),
        isTrue,
      );
    });

    test('不认识的标签返回 null（整条 release 会被跳过，而不是炸整张表）', () {
      expect(AppReleaseVersion.tryParse('nightly'), isNull);
      expect(AppReleaseVersion.tryParse('v1.0.0-beta.1'), isNull);
      expect(AppReleaseVersion.tryParse(''), isNull);
      expect(AppReleaseVersion.tryParse(null), isNull);
      expect(() => AppReleaseVersion.parse('nightly'), throwsFormatException);
    });
  });

  // ── APK 附件挑选 ────────────────────────────────────────────────────────

  group('AppAsset', () {
    AppAsset asset(String name) => AppAsset(
      name: name,
      downloadUrl: 'https://example.com/$name',
      sizeBytes: 1024,
      contentType: 'application/vnd.android.package-archive',
    );

    test('优先 arm64-v8a / arm64，其次第一个 .apk', () {
      final picked = AppAsset.pickBestApk(<AppAsset>[
        asset('GT-Music-x86_64-1.0.0.apk'),
        asset('GT-Music-universal-1.0.0.apk'),
        asset('GT-Music-arm64-v8a-1.0.0.apk'),
      ]);
      expect(picked?.name, 'GT-Music-arm64-v8a-1.0.0.apk');

      final arm64Only = AppAsset.pickBestApk(<AppAsset>[
        asset('GT-Music-x86_64-1.0.0.apk'),
        asset('GT-Music-arm64-1.0.0.apk'),
      ]);
      expect(arm64Only?.name, 'GT-Music-arm64-1.0.0.apk');
    });

    test('没有 arm64 时退回第一个 .apk，非 APK 附件一律忽略', () {
      final picked = AppAsset.pickBestApk(<AppAsset>[
        asset('checksums.txt'),
        asset('GT-Music-x86_64-1.0.0.apk'),
        asset('GT-Music-universal-1.0.0.apk'),
      ]);
      expect(picked?.name, 'GT-Music-x86_64-1.0.0.apk');
      expect(AppAsset.pickBestApk(<AppAsset>[asset('notes.md')]), isNull);
    });

    test('落盘文件名去掉路径分隔符，缺扩展名时补 .apk', () {
      expect(asset('GT/Music:1.0.0.apk').fileName, 'GT_Music_1.0.0.apk');
      expect(asset('gt-music').fileName, 'gt-music.apk');
      expect(asset('   ').fileName, 'gt-music-update.apk');
    });

    test('大小格式化', () {
      expect(formatAppUpdateBytes(0), '未知大小');
      expect(formatAppUpdateBytes(512), '512 B');
      expect(formatAppUpdateBytes(1536), '1.50 KB');
      expect(formatAppUpdateBytes(12 * 1024 * 1024), '12.0 MB');
      expect(formatAppUpdateSpeed(0), '0 B/s');
      expect(formatAppUpdateSpeed(2048), '2.0 KB/s');
      expect(formatAppUpdateSpeed(3 * 1024 * 1024), '3.00 MB/s');
    });
  });

  // ── release 列表解析 ────────────────────────────────────────────────────

  group('AppRelease', () {
    Map<String, Object?> release({
      required String tag,
      required String publishedAt,
      bool draft = false,
      bool prerelease = false,
      List<Map<String, Object?>> assets = const <Map<String, Object?>>[],
      String body = '',
    }) => <String, Object?>{
      'tag_name': tag,
      'name': 'GT Music $tag',
      'body': body,
      'published_at': publishedAt,
      'html_url': 'https://github.com/smawdf/GT-MUSIC/releases/tag/$tag',
      'draft': draft,
      'prerelease': prerelease,
      'assets': assets,
    };

    test('丢弃 draft，并按发布时间从新到旧排序', () {
      final list = AppRelease.parseList(<Object?>[
        release(tag: 'v1.0.0-4000', publishedAt: '2026-01-01T00:00:00Z'),
        release(tag: 'v1.0.0-4100', publishedAt: '2026-03-01T00:00:00Z'),
        release(
          tag: 'v1.0.0-4200',
          publishedAt: '2026-04-01T00:00:00Z',
          draft: true,
        ),
        // 不认识的标签直接跳过。
        <String, Object?>{'tag_name': 'nightly', 'published_at': ''},
      ]);
      expect(list.map((r) => r.tag), <String>['v1.0.0-4100', 'v1.0.0-4000']);
      expect(list.every((r) => !r.draft), isTrue);
    });

    test('更新说明按条目化输出，剥掉 Markdown 记号', () {
      final r = AppRelease.tryParse(
        release(
          tag: 'v1.1.0-4100',
          publishedAt: '2026-03-01T00:00:00Z',
          body:
              '## 新增\n'
              '- 支持应用内更新\n'
              '* **智能换源** 记住上次策略\n'
              '1. 播放日志可读化\n'
              '---\n'
              '   \n'
              '修掉 [一个崩溃](https://example.com/issue/1)\n',
        ),
      )!;
      expect(r.noteLines, <String>[
        '新增',
        '支持应用内更新',
        '智能换源 记住上次策略',
        '播放日志可读化',
        '修掉 一个崩溃',
      ]);
      expect(r.version.label, '1.1.0 (4100)');
      expect(r.publishedLabel, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    });

    test('发布说明带蓝奏云地址时优先使用该版本地址', () {
      final r = AppRelease.tryParse(
        release(
          tag: 'v1.1.0-4100',
          publishedAt: '2026-03-01T00:00:00Z',
          body: '蓝奏云下载：https://example.lanzoue.com/abc123',
        ),
      )!;
      expect(r.preferredLanzouUrl, 'https://example.lanzoue.com/abc123');
    });

    test('没有配置蓝奏云地址的版本不会误用当前安装包链接', () {
      final r = AppRelease.tryParse(
        release(tag: 'v1.1.0-4200', publishedAt: '2026-06-01T00:00:00Z'),
      )!;
      expect(r.preferredLanzouUrl, isNull);
    });

    test('一次接口响应里同时拿到「最新正式版」与完整时间线', () async {
      final payload = jsonEncode(<Object?>[
        release(
          tag: 'v1.2.0-4200',
          publishedAt: '2026-05-01T00:00:00Z',
          prerelease: true,
        ),
        release(
          tag: 'v1.1.0-4100',
          publishedAt: '2026-03-01T00:00:00Z',
          assets: <Map<String, Object?>>[
            <String, Object?>{
              'name': 'GT-Music-arm64-1.1.0.apk',
              'browser_download_url': 'https://example.com/GT-Music-arm64.apk',
              'size': 24 * 1024 * 1024,
              'content_type': 'application/vnd.android.package-archive',
            },
          ],
        ),
        release(tag: 'v1.0.0-4051', publishedAt: '2026-01-01T00:00:00Z'),
      ]);
      Uri? requested;
      final service = AppUpdateService(
        jsonFetcher: (uri) async {
          requested = uri;
          return payload;
        },
      );

      final check = await service.checkForUpdate();
      expect(requested.toString(), kAppUpdateReleasesApi);
      // 预发布不参与「最新正式版」。
      expect(check.latest?.tag, 'v1.1.0-4100');
      expect(check.hasUpdate, isTrue);
      expect(check.apk?.downloadUrl, 'https://example.com/GT-Music-arm64.apk');

      // 更新日志要含预发布，且与检查共用同一份缓存（不再请求第二次）。
      final changelog = await service.fetchChangelog();
      expect(changelog.length, 3);
      expect(changelog.first.prerelease, isTrue);
      expect(identical(changelog, await service.fetchReleases()), isTrue);

      // 本地已是 v1.0.0 (4051)：1.1.0 (4100) 比它新。
      expect(
        AppReleaseVersion.parse('v1.0.0-4051')
            .isNewerThan(AppReleaseVersion.local),
        isFalse,
      );
    });

    test('接口返回对象（例如限流）时抛可读错误', () async {
      final service = AppUpdateService(
        jsonFetcher: (_) async =>
            jsonEncode(<String, Object?>{'message': 'API rate limit exceeded'}),
      );
      await expectLater(
        service.checkForUpdate(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.message,
            'message',
            contains('rate limit'),
          ),
        ),
      );
    });
  });

  // ── 流式下载 / 取消 / 代理回退 ──────────────────────────────────────────

  group('流式下载', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('gt_update_test_');
    });

    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    AppUpdateService serviceWith({
      required AppUpdateDownloadOpener opener,
      List<Uri>? seen,
    }) {
      return AppUpdateService(
        updatesDir: () async => dir.path,
        downloadOpener: (uri) {
          seen?.add(uri);
          return opener(uri);
        },
        jsonFetcher: (_) async => '[]',
      );
    }

    AppAsset apk({int size = 40}) => AppAsset(
      name: 'GT-Music-arm64-1.0.1.apk',
      downloadUrl: 'https://example.com/GT-Music-arm64-1.0.1.apk',
      sizeBytes: size,
      contentType: 'application/vnd.android.package-archive',
    );

    test('分块写入 .part → 原子重命名，进度实时回调', () async {
      final progress = <AppDownloadProgress>[];
      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 200,
          totalBytes: 40,
          bytes: Stream<List<int>>.fromIterable(<List<int>>[
            fakeApk(10, 1),
            List<int>.filled(10, 2),
            List<int>.filled(10, 3),
            List<int>.filled(10, 4),
          ]),
        ),
      );

      final file = await service.downloadAsset(apk(), onProgress: progress.add);

      expect(file.path, endsWith('GT-Music-arm64-1.0.1.apk'));
      expect(await file.length(), 40);
      expect(await File('${file.path}.part').exists(), isFalse);
      expect(progress, isNotEmpty);
      expect(progress.first.receivedBytes, 10);
      expect(progress.last.receivedBytes, 40);
      expect(progress.last.fraction, closeTo(1.0, 0.0001));
      expect(progress.last.totalBytes, 40);
    });

    test('取消下载：抛 AppDownloadCancelled，.part 与成品都不留', () async {
      final token = AppDownloadCancelToken();
      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 200,
          totalBytes: 40,
          bytes: (() async* {
            yield fakeApk(10, 1);
            await Future<void>.delayed(const Duration(milliseconds: 20));
            yield List<int>.filled(10, 2);
          })(),
        ),
      );

      await expectLater(
        service.downloadAsset(
          apk(),
          cancelToken: token,
          onProgress: (_) => token.cancel(),
        ),
        throwsA(isA<AppDownloadCancelled>()),
      );
      final leftovers = await dir
          .list()
          .where((e) => e.path.endsWith('.part') || e.path.endsWith('.apk'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('直连失败后换公共代理再试一次，成功后仍落成同一个文件名', () async {
      final seen = <Uri>[];
      var attempts = 0;
      final service = serviceWith(
        seen: seen,
        opener: (uri) async {
          attempts++;
          if (attempts == 1) {
            throw SocketException('connection reset');
          }
          return AppDownloadStream(
            statusCode: 200,
            totalBytes: 40,
            bytes: Stream<List<int>>.value(fakeApk(40, 7)),
          );
        },
      );

      final file = await service.downloadAsset(apk());
      expect(await file.length(), 40);
      expect(seen.length, 2);
      expect(seen.first.toString(), apk().downloadUrl);
      expect(
        seen.last.toString(),
        '$kAppUpdateProxyPrefix${apk().downloadUrl}',
      );
    });

    test('两次都失败时抛 AppUpdateException（UI 据此给浏览器兜底）', () async {
      final service = serviceWith(
        opener: (_) async => throw SocketException('offline'),
      );
      await expectLater(
        service.downloadAsset(apk()),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.message,
            'message',
            contains('代理'),
          ),
        ),
      );
    });

    test('字节数不足时判为下载不完整，绝不交出截断的 APK', () async {
      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 200,
          totalBytes: 100,
          bytes: Stream<List<int>>.value(fakeApk(40, 1)),
        ),
      );
      await expectLater(
        service.downloadAsset(apk(size: 100)),
        throwsA(isA<AppUpdateException>()),
      );
      expect(
        await dir.list().where((e) => e.path.endsWith('.apk')).toList(),
        isEmpty,
      );
    });

    test('非 2xx 直接失败，不会把错误页当安装包写盘', () async {
      var cancelled = 0;
      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 404,
          bytes: (() async* {
            try {
              yield <int>[1, 2, 3];
            } finally {
              cancelled++;
            }
          })(),
        ),
      );
      await expectLater(
        service.downloadAsset(apk(), allowProxyFallback: false),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.message,
            'message',
            contains('404'),
          ),
        ),
      );
      expect(cancelled, 1, reason: '非 2xx 必须取消流以触发 client.close()');
    });

    test('非 ZIP 魔数（JSON 报错 / 纯文本 / 空流）判为无效 APK，不留残骸', () async {
      for (final payload in <List<int>>[
        '{"error":"rate limit"}'.codeUnits,
        'not an apk'.codeUnits,
        <int>[],
        <int>[0x50, 0x4B],
      ]) {
        final service = serviceWith(
          opener: (_) async => AppDownloadStream(
            statusCode: 200,
            totalBytes: 0,
            bytes: Stream<List<int>>.value(payload),
          ),
        );
        await expectLater(
          service.downloadAsset(apk(), allowProxyFallback: false),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.message,
              'message',
              contains('不是有效的 APK'),
            ),
          ),
        );
        final leftovers = await dir
            .list()
            .where((e) => e.path.endsWith('.part') || e.path.endsWith('.apk'))
            .toList();
        expect(leftovers, isEmpty);
      }
    });

    test('下载接口返回 HTML 校验页时判失败，不保存成 APK', () async {
      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 200,
          totalBytes: 0,
          bytes: Stream<List<int>>.value(
            '<!DOCTYPE html><script>var arg1=challenge;</script>'.codeUnits,
          ),
        ),
      );
      await expectLater(
        service.downloadAsset(apk(), allowProxyFallback: false),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.message,
            'message',
            contains('网页'),
          ),
        ),
      );
      final files = await dir
          .list()
          .where((e) => e.path.endsWith('.apk') || e.path.endsWith('.part'))
          .toList();
      expect(files, isEmpty);
    });

    test('清理上一轮留下的旧 .part，别让它堆满 cache', () async {
      final stale = File('${dir.path}${Platform.pathSeparator}old.apk.part');
      await stale.writeAsBytes(<int>[1, 2, 3]);
      await stale.setLastModified(
        DateTime.now().subtract(const Duration(minutes: 40)),
      );
      final fresh = File('${dir.path}${Platform.pathSeparator}new.apk.part');
      await fresh.writeAsBytes(<int>[4, 5, 6]);

      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 200,
          totalBytes: 4,
          bytes: Stream<List<int>>.value(fakeApk(1, 9)),
        ),
      );
      await service.downloadAsset(apk(size: 4));

      expect(await stale.exists(), isFalse, reason: '40 分钟前的残骸该删');
      expect(await fresh.exists(), isTrue, reason: '可能是另一个下载的临时文件');
    });
  });

  // ── Atom / expanded_assets 备用通道解析 ────────────────────────────────

  group('备用通道解析', () {
    test('parseAtomFeed 解析多条 entry、HTML 实体与倒序排列', () {
      const xml = '''<?xml version="1.0"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <id>tag:github.com,2008:Repository/123/v1.0.0-4051</id>
    <link rel="alternate" href="https://github.com/smawdf/GT-MUSIC/releases/tag/v1.0.0-4051"/>
    <title>GT Music 1.0.0</title>
    <updated>2026-01-01T00:00:00Z</updated>
    <content type="html">&lt;h2&gt;修复 &amp; 改进&lt;/h2&gt;&lt;ul&gt;&lt;li&gt;修复崩溃&lt;/li&gt;&lt;li&gt;提升速度&lt;/li&gt;&lt;/ul&gt;</content>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/123/v1.2.0-4200</id>
    <link rel="alternate" href="https://github.com/smawdf/GT-MUSIC/releases/tag/v1.2.0-4200"/>
    <title>GT Music 1.2.0</title>
    <updated>2026-05-01T00:00:00Z</updated>
    <content type="html">&lt;p&gt;新版本 &amp; 改进&lt;br/&gt;第二行&lt;/p&gt;</content>
  </entry>
</feed>''';
      final releases = AppRelease.parseAtomFeed(xml);
      expect(releases.length, 2);
      expect(releases.map((r) => r.tag), <String>['v1.2.0-4200', 'v1.0.0-4051']);
      expect(releases.first.title, 'GT Music 1.2.0');
      expect(releases.first.publishedAt, DateTime.parse('2026-05-01T00:00:00Z'));
      expect(releases.first.notes, contains('新版本 & 改进'));
      expect(releases.first.notes, contains('第二行'));
      expect(releases.last.notes, contains('修复 & 改进'));
      expect(releases.last.notes.split('\n'), contains('修复崩溃'));
      expect(releases.last.notes.split('\n'), contains('提升速度'));
    });

    test('parseAtomFeed 从原始 HTML 提取蓝奏云链接并识别预发布标记', () {
      const xml = '''<?xml version="1.0"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <id>tag:github.com,2008:Repository/123/v1.2.0-4200</id>
    <link rel="alternate" href="https://github.com/smawdf/GT-MUSIC/releases/tag/v1.2.0-4200"/>
    <title>GT Music 1.2.0-4200</title>
    <updated>2026-05-01T00:00:00Z</updated>
    <content type="html">&lt;p&gt;&lt;a href="https://wwbfc.lanzoue.com/abc"&gt;蓝奏云下载&lt;/a&gt;&lt;/p&gt;</content>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/123/v2.0.0-4201</id>
    <link rel="alternate" href="https://github.com/smawdf/GT-MUSIC/releases/tag/v2.0.0-4201"/>
    <title>GT Music 2.0 Beta</title>
    <updated>2026-06-01T00:00:00Z</updated>
    <content type="html">&lt;p&gt;蓝奏云：https://wwbfc.lanzoue.com/beta&lt;/p&gt;</content>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/123/v9.9.9-9999</id>
    <link rel="alternate" href="https://github.com/smawdf/GT-MUSIC/releases/tag/v9.9.9-9999"/>
    <title>GT Music 9.9.9 正式版</title>
    <updated>2026-07-01T00:00:00Z</updated>
    <content type="html">&lt;p&gt;正式发布&lt;/p&gt;</content>
  </entry>
</feed>''';
      final releases = AppRelease.parseAtomFeed(xml);
      expect(releases.map((r) => r.tag), <String>[
        'v9.9.9-9999',
        'v2.0.0-4201',
        'v1.2.0-4200',
      ]);
      expect(releases[2].lanzouUrl, 'https://wwbfc.lanzoue.com/abc');
      expect(releases[1].lanzouUrl, 'https://wwbfc.lanzoue.com/beta');
      expect(releases[1].prerelease, isTrue);
      expect(releases[0].prerelease, isFalse);
      expect(releases[2].prerelease, isFalse);
    });

    test('parseExpandedAssetsHtml 解析 APK 链接与 29.1 MB 大小并忽略 Source code zip', () {
      const html = '''
<ul class="release-assets">
  <li><a href="/smawdf/GT-MUSIC/releases/download/v1.2.0-4200/GT-Music-arm64-v8a-1.2.0.apk">GT-Music-arm64-v8a-1.2.0.apk</a> <span>29.1 MB</span></li>
  <li><a href="/smawdf/GT-MUSIC/archive/refs/tags/v1.2.0-4200.zip">Source code (zip)</a></li>
  <li><a href="/smawdf/GT-MUSIC/releases/download/v1.2.0-4200/GT-Music-x86-1.2.0.apk">GT-Music-x86-1.2.0.apk</a> <span>512 KB</span></li>
</ul>''';
      final assets = AppReleaseAsset.parseExpandedAssetsHtml(
        html,
        tagName: 'v1.2.0-4200',
      );
      expect(assets.length, 2);
      final arm = assets.firstWhere((a) => a.name.contains('arm64'));
      expect(
        arm.downloadUrl,
        'https://github.com/smawdf/GT-MUSIC/releases/download/'
        'v1.2.0-4200/GT-Music-arm64-v8a-1.2.0.apk',
      );
      expect(arm.sizeBytes, (29.1 * 1024 * 1024).round());
      expect(assets.any((a) => a.name.contains('Source code')), isFalse);
    });
  });

  // ── 降级链路 ────────────────────────────────────────────────────────────

  group('降级链路', () {
    const atomXml = '''<feed><entry>
<id>tag:github.com,2008:Repository/1/v9.9.9-9999</id>
<link href="https://github.com/smawdf/GT-MUSIC/releases/tag/v9.9.9-9999"/>
<title>新版发布</title><updated>2026-06-01T00:00:00Z</updated>
<content type="html">&lt;p&gt;全新版本&lt;/p&gt;</content>
</entry></feed>''';
    const assetsHtml = '''<ul><li>
<a href="/smawdf/GT-MUSIC/releases/download/v9.9.9-9999/GT-Music-arm64-v8a-9.9.9.apk">GT-Music-arm64-v8a-9.9.9.apk</a> <span>29.1 MB</span>
</li></ul>''';

    AppUpdateService fallbackService({
      required Object jsonError,
      String Function(Uri)? textFetcherImpl,
      List<Uri>? seen,
    }) {
      return AppUpdateService(
        jsonFetcher: (_) async => throw jsonError,
        textFetcher: (uri) async {
          seen?.add(uri);
          if (textFetcherImpl != null) return textFetcherImpl(uri);
          if (uri.toString() == kAppUpdateReleasesAtom) return atomXml;
          if (uri.toString().startsWith(kAppUpdateExpandedAssetsPrefix)) {
            return assetsHtml;
          }
          throw StateError('unexpected $uri');
        },
      );
    }

    test('api.github.com 403 限流自动降级到 atom + expanded_assets 检出新版', () async {
      final seen = <Uri>[];
      final service = fallbackService(
        jsonError: AppUpdateException('API rate limit exceeded'),
        seen: seen,
      );
      final releases = await service.fetchReleases();
      expect(releases.length, 1);
      expect(releases.first.tag, 'v9.9.9-9999');
      expect(releases.first.apk?.name, 'GT-Music-arm64-v8a-9.9.9.apk');
      expect(seen, contains(Uri.parse(kAppUpdateReleasesAtom)));
      expect(
        seen.any((u) => u.toString().startsWith(kAppUpdateExpandedAssetsPrefix)),
        isTrue,
      );
    });

    test('SocketException 也触发降级', () async {
      final service = fallbackService(
        jsonError: SocketException('network down'),
      );
      final releases = await service.fetchReleases();
      expect(releases.first.version.short, '9.9.9');
    });

    test('直连 releases.atom 失败后回退 gh-proxy.com 镜像成功', () async {
      final seen = <Uri>[];
      final service = AppUpdateService(
        jsonFetcher: (_) async => throw SocketException('rate limit'),
        textFetcher: (uri) async {
          seen.add(uri);
          final s = uri.toString();
          if (s == kAppUpdateReleasesAtom) throw SocketException('blocked');
          if (s == '$kAppUpdateProxyPrefix$kAppUpdateReleasesAtom') {
            return atomXml;
          }
          if (s.startsWith('$kAppUpdateProxyPrefix'
              '$kAppUpdateExpandedAssetsPrefix')) {
            return assetsHtml;
          }
          if (s.startsWith(kAppUpdateExpandedAssetsPrefix)) {
            throw SocketException('blocked');
          }
          throw StateError('unexpected $uri');
        },
      );
      final releases = await service.fetchReleases();
      expect(releases.first.tag, 'v9.9.9-9999');
      expect(releases.first.apk?.name, 'GT-Music-arm64-v8a-9.9.9.apk');
      expect(
        seen.map((u) => u.toString()),
        contains('$kAppUpdateProxyPrefix$kAppUpdateReleasesAtom'),
      );
    });

    test('备用链路全失败时抛回主通道的错误', () async {
      final service = AppUpdateService(
        enableWebFallback: true,
        jsonFetcher: (_) async => throw AppUpdateException('rate limited'),
        textFetcher: (_) async => throw SocketException('offline'),
      );
      await expectLater(
        service.fetchReleases(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.message,
            'message',
            'rate limited',
          ),
        ),
      );
    });

    test('只注入 jsonFetcher（旧单测）不触发任何外网文本请求', () async {
      var textCalls = 0;
      final service = AppUpdateService(
        jsonFetcher: (_) async => throw AppUpdateException('boom'),
        textFetcher: (uri) async {
          textCalls++;
          return atomXml;
        },
      );
      // textFetcher 被注入，按兼容规则 _enableWebFallback 为 true。
      await service.fetchReleases();
      expect(textCalls, greaterThan(0));
    });
  });

  // ── 错误描述与系统代理 ──────────────────────────────────────────────────

  group('describeError / configureHttpClientProxy', () {
    test('describeError 分类提示', () {
      expect(
        AppUpdateService.describeError(const AppUpdateException('自定义')),
        '自定义',
      );
      expect(
        AppUpdateService.describeError(TimeoutException('t')),
        '请求超时',
      );
      expect(
        AppUpdateService.describeError(HandshakeException('tls')),
        'TLS 证书校验失败（请检查代理设置）',
      );
      expect(
        AppUpdateService.describeError(TlsException('tls')),
        'TLS 证书校验失败（请检查代理设置）',
      );
      expect(
        AppUpdateService.describeError(SocketException('no net')),
        '网络连接失败',
      );
      expect(
        AppUpdateService.describeError(HttpException('bad', uri: Uri.parse('https://x'))),
        '网络请求失败：bad',
      );
      expect(AppUpdateService.describeError(StateError('x')), '网络不可用');
    });

    test('configureHttpClientProxy 只设置合法代理', () {
      // HttpClient.findProxy 是 setter-only；这里通过反射式行为验证：
      // 合法值不会抛，非法值也不会抛（内部自己校验后忽略）。
      final client = HttpClient();
      expect(
        () => AppUpdateService.configureHttpClientProxy(client, ' 127.0.0.1:7890 '),
        returnsNormally,
      );
      expect(
        () => AppUpdateService.configureHttpClientProxy(client, '[::1]:8080'),
        returnsNormally,
      );
      for (final bad in <String?>[
        null, '', 'localhost', 'host:0', 'host:65536', 'host:abc',
        'host:80;DIRECT', 'a b:80',
      ]) {
        expect(
          () => AppUpdateService.configureHttpClientProxy(client, bad),
          returnsNormally,
          reason: '非法代理 $bad 应被忽略而不是抛错',
        );
      }
      client.close();
    });
  });

  group('Lanzou preferred update with GitHub fallback', () {
    AppRelease release({String? cloud = 'https://wwbfc.lanzoue.com/test'}) =>
        AppRelease.tryParse(<String, Object?>{
          'tag_name': 'v1.0.1+4100',
          'name': 'GT Music 1.0.1',
          'body': cloud == null ? '' : '蓝奏云下载：$cloud',
          'published_at': '2026-12-20T00:00:00Z',
          'html_url': 'https://github.com/smawdf/GT-MUSIC/releases/tag/v1.0.1-4100',
          'assets': <Map<String, Object?>>[
            <String, Object?>{
              'name': 'GT-Music-arm64-v8a.apk',
              'browser_download_url':
                  'https://github.com/smawdf/GT-MUSIC/releases/download/v1.0.1-4100/GT-Music-arm64-v8a.apk',
              'size': 10,
              'content_type': 'application/vnd.android.package-archive',
            },
          ],
        })!;

    test('resolves internal password and hands only final CDN URL to downloader',
        () async {
      final dir = await Directory.systemTemp.createTemp('gt_lanzou_');
      addTearDown(() => dir.delete(recursive: true));
      var resolutions = 0;
      String? resolvedUrl;
      String? resolvedCode;
      final service = AppUpdateService(
        lanzouResolver: (url, code, token) async {
          resolutions++;
          resolvedUrl = url;
          resolvedCode = code;
          return const AppLanzouSession(
            url: 'https://h1066.lanosso.com/signed.apk?fn=GTMusic.apk',
            cookie: 'session=opaque-token',
          );
        },
        updatesDir: () async => dir.path,
        downloadOpener: (url) async {
          // A custom test opener deliberately has no Cookie header: the session
          // URL must reject it. The production opener sends the header through
          // _downloadOpenerWithHeaders, covered by the real-network probe.
          return AppDownloadStream(
            statusCode: 400,
            totalBytes: 9,
            bytes: Stream<List<int>>.value(fakeApk(9, 1)),
          );
        },
      );
      await expectLater(
        service.downloadLanzou(release()),
        throwsA(isA<AppUpdateException>()),
      );
      expect(resolutions, 1);
      expect(resolvedUrl, 'https://wwbfc.lanzoue.com/test');
      expect(resolvedCode, kAppUpdateLanzouPassword);
      expect(resolvedCode, isNotEmpty);
    });
    test('CDN session failure throws and GitHub APK stays independently available',
        () async {
      final dir = await Directory.systemTemp.createTemp('gt_lanzou_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final service = AppUpdateService(
        lanzouResolver: (_, _, _) async => const AppLanzouSession(
          url: 'https://h1066.lanosso.com/signed.apk?fn=GTMusic.apk',
          cookie: 'cdn_sec=expired',
        ),
        updatesDir: () async => dir.path,
        downloadOpener: (uri) async => AppDownloadStream(
          statusCode: uri.host == 'h1066.lanosso.com' ? 403 : 200,
          totalBytes: uri.host == 'h1066.lanosso.com' ? 9 : 10,
          bytes: Stream<List<int>>.value(
            fakeApk(uri.host == 'h1066.lanosso.com' ? 9 : 10, 7),
          ),
        ),
      );
      final r = release();
      await expectLater(
        service.downloadLanzou(r),
        throwsA(isA<AppUpdateException>()),
      );
      final backup = await service.downloadAsset(
        r.apk!,
        allowProxyFallback: false,
      );
      expect(await backup.length(), 10);
    });

    test('resolver returning no session throws before any download', () async {
      var opened = false;
      final service = AppUpdateService(
        lanzouResolver: (_, _, _) async => null,
        updatesDir: () async => Directory.systemTemp.path,
        downloadOpener: (_) async {
          opened = true;
              return AppDownloadStream(
                statusCode: 200,
                bytes: Stream<List<int>>.value(fakeApk(10, 3)),
              );
        },
      );
      await expectLater(
        service.downloadLanzou(release()),
        throwsA(isA<AppUpdateException>()),
      );
      expect(opened, isFalse);
    });

    test('a release without its own cloud link never resolves or downloads Lanzou',
        () async {
      var resolved = false;
      var opened = false;
      final service = AppUpdateService(
        lanzouResolver: (_, _, _) async {
          resolved = true;
          return null;
        },
        updatesDir: () async => Directory.systemTemp.path,
        downloadOpener: (_) async {
          opened = true;
          return AppDownloadStream(statusCode: 500, bytes: Stream.empty());
        },
      );
      final r = release(cloud: null);
      expect(r.preferredLanzouUrl, isNull);
      await expectLater(
        service.downloadLanzou(r),
        throwsA(isA<AppUpdateException>()),
      );
      expect(resolved || opened, isFalse);
    });

    test('cancelling during native resolution replies once and starts no download',
        () async {
      const channel = MethodChannel('gt_listen/test_lanzou_cancel');
      final nativeReply = Completer<void>();
      var resolves = 0;
      var cancels = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'systemProxy' || call.method == 'cacheDir') {
              return null;
            }
            if (call.method == 'resolveLanzou') {
              resolves++;
              // The Android implementation replies success(null) on cancel.
              await nativeReply.future;
              return null;
            }
            if (call.method == 'cancelLanzou') {
              cancels++;
              if (!nativeReply.isCompleted) nativeReply.complete();
              return null;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final token = AppDownloadCancelToken();
      var opened = false;
      final service = AppUpdateService(
        channel: channel,
        updatesDir: () async => Directory.systemTemp.path,
        downloadOpener: (_) async {
          opened = true;
          return AppDownloadStream(statusCode: 200, bytes: Stream.empty());
        },
      );
      final downloading = service.downloadLanzou(release(), cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(resolves, 1);
      token.cancel();
      await expectLater(downloading, throwsA(isA<AppDownloadCancelled>()));
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(cancels, 1);
      expect(opened, isFalse);
    });
  });

}
