import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/app_info.dart';
import 'package:gt_listen/app_update.dart';

/// 应用内更新（GitHub Releases）的纯逻辑契约。
///
/// 这一组测试不碰真实网络：release 列表喂 JSON 字符串，下载喂伪造的分块字节流，
/// 落盘目录用临时目录。这样「版本比较 / arm64 挑选 / 流式进度 / 取消 / 代理回退」
/// 都能在毫秒级跑完，也不依赖 GitHub 是否可达。
void main() {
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
            List<int>.filled(10, 1),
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
            yield List<int>.filled(10, 1);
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
            bytes: Stream<List<int>>.value(List<int>.filled(40, 7)),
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
          bytes: Stream<List<int>>.value(List<int>.filled(40, 1)),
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
      final service = serviceWith(
        opener: (_) async => AppDownloadStream(
          statusCode: 404,
          bytes: Stream<List<int>>.value(<int>[1, 2, 3]),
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
          totalBytes: 1,
          bytes: Stream<List<int>>.value(<int>[9]),
        ),
      );
      await service.downloadAsset(apk(size: 1));

      expect(await stale.exists(), isFalse, reason: '40 分钟前的残骸该删');
      expect(await fresh.exists(), isTrue, reason: '可能是另一个下载的临时文件');
    });
  });
}
