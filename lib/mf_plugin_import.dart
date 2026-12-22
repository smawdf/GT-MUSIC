import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mf_hub.dart';
import 'mf_isolate.dart';
import 'mf_plugin.dart';
import 'mf_sandbox.dart';

/// Fetches raw UTF-8 text for a URL (overridable in tests).
typedef MfUrlTextFetcher = Future<String> Function(Uri uri);

const String _kUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// GET [uri] over HTTP(S) using dart:io's HttpClient.
Future<String> defaultMfUrlFetcher(
  Uri uri, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw FormatException('仅支持 http/https 链接：$uri');
  }
  final client = HttpClient()..autoUncompress = true;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.followRedirects = true;
    request.headers.set(HttpHeaders.userAgentHeader, _kUserAgent);
    final response = await request.close().timeout(timeout);
    final bytes = await response
        .fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (acc, chunk) => acc..add(chunk),
        )
        .timeout(timeout)
        .then((b) => b.takeBytes());
    if (response.statusCode < 200 || response.statusCode > 299) {
      throw HttpException(
        '下载失败（HTTP ${response.statusCode}）：$uri',
        uri: uri,
      );
    }
    return utf8.decode(bytes, allowMalformed: true);
  } finally {
    client.close(force: true);
  }
}

/// Extracts http/https URLs from multi-line or pasted free text,
/// splitting on whitespace, quotes and brackets. Deduplicated in order.
List<Uri> extractMfUrls(String raw) {
  final tokens = raw.split(RegExp(r'''[\s"'`<>()\[\]{}，。；、]+'''));
  final seen = <String>{};
  final urls = <Uri>[];
  for (final token in tokens) {
    if (token.isEmpty) continue;
    final uri = Uri.tryParse(token);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      continue;
    }
    final key = uri.toString();
    if (seen.add(key)) urls.add(uri);
  }
  return urls;
}

/// One candidate plugin to validate and import.
final class MfImportItem {
  const MfImportItem({
    required this.code,
    this.srcUrl,
    this.fallbackName,
  });

  final String code;
  final String? srcUrl;
  final String? fallbackName;
}

/// Result of an import batch.
final class MfImportOutcome {
  const MfImportOutcome({
    required this.entries,
    this.added = 0,
    this.updated = 0,
    this.errors = const <String>[],
  });

  final List<MfPluginEntry> entries;
  final int added;
  final int updated;
  final List<String> errors;

  String summaryText() {
    final parts = <String>[];
    if (added > 0) parts.add('新增 $added 个');
    if (updated > 0) parts.add('更新 $updated 个');
    if (errors.isNotEmpty) parts.add('失败 ${errors.length} 个');
    return parts.isEmpty ? '未导入有效插件' : parts.join('，');
  }
}

/// Result of a single-plugin online check.
final class MfPluginCheckResult {
  const MfPluginCheckResult({
    required this.ok,
    required this.ms,
    this.hits = 0,
    this.sampleTitle = '',
    this.error = '',
  });

  final bool ok;
  final int ms;
  final int hits;
  final String sampleTitle;
  final String error;

  String get summary => ok
      ? (hits == 0
          ? '可用 · 无命中 · ${ms}ms'
          : '可用 · $hits 条 · ${ms}ms')
      : '失败：$error';
}

/// Validation and import helpers for MusicFree plugins.
final class MfPluginImporter {
  /// Fetch a MusicFree subscription manifest and return its plugin links.
  static Future<List<MfSubscriptionItem>> fetchSubscription(
    Uri url, {
    MfUrlTextFetcher? fetch,
  }) async {
    final body = await (fetch ?? defaultMfUrlFetcher)(url);
    final items = parseMfSubscription(body);
    if (items.isEmpty) {
      throw FormatException('订阅清单中没有可用的插件链接');
    }
    return items;
  }

  /// Compile-and-inspect [code] in a temporary sandbox, always disposing it.
  /// 真实运行（未注入假 engineFactory）时放到后台 Isolate，避免批量导入卡 UI。
  static Future<MfPluginEntry> parseAndValidate(
    String code, {
    String? srcUrl,
    String? fallbackName,
    MfEngineFactory? engineFactory,
    String? preload,
  }) async {
    if (code.trim().isEmpty) {
      throw const FormatException('插件代码为空');
    }
    late final MfPluginMeta meta;
    if (engineFactory == null && preload == null) {
      meta = await sharedMfValidateWorker().validatePlugin(code);
    } else {
      final sandbox = await MfSandbox.create(
        code: code,
        engineFactory: engineFactory,
        preload: preload,
      );
      try {
        meta = sandbox.meta;
      } finally {
        sandbox.dispose();
      }
    }
    if (!(meta.hasMethod('search') ||
        meta.hasMethod('getMediaSource') ||
        meta.hasMethod('getAlbumInfo') ||
        meta.hasMethod('getMusicSheetInfo'))) {
      throw const FormatException('不是有效的 MusicFree 插件');
    }
    final platform = meta.platform.isNotEmpty
        ? meta.platform
        : (fallbackName ?? 'plugin');
    final name = (fallbackName != null && fallbackName.isNotEmpty)
        ? fallbackName
        : platform;
    final resolvedSrcUrl = (srcUrl != null && srcUrl.isNotEmpty)
        ? srcUrl
        : meta.srcUrl;
    final now = DateTime.now().millisecondsSinceEpoch;
    return MfPluginEntry(
      id: MfPluginEntry.idOf(
        platform,
        resolvedSrcUrl.isNotEmpty ? resolvedSrcUrl : name,
      ),
      name: name,
      platform: platform,
      version: meta.version,
      author: meta.author,
      srcUrl: resolvedSrcUrl,
      enabled: true,
      supportedSearchType: meta.supportedSearchType,
      userVariables: meta.userVariables,
      addedAt: now,
      updatedAt: now,
    );
  }

  /// Validate and import [items], isolating failures per item.
  static Future<MfImportOutcome> importItems({
    required List<MfImportItem> items,
    required List<MfPluginEntry> existing,
    required MfPluginStore store,
    MfEngineFactory? engineFactory,
    String? preload,
  }) async {
    final entries = List<MfPluginEntry>.from(existing);
    final errors = <String>[];
    var added = 0;
    var updated = 0;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      try {
        final entry = await parseAndValidate(
          item.code,
          srcUrl: item.srcUrl,
          fallbackName: item.fallbackName,
          engineFactory: engineFactory,
          preload: preload,
        );
        await store.writeCode(entry, item.code);
        final index = entries.indexWhere((e) => e.id == entry.id);
        if (index >= 0) {
          final old = entries[index];
          entries[index] = entry.copyWith(
            enabled: old.enabled,
            userVariableValues: old.userVariableValues,
            addedAt: old.addedAt,
          );
          updated++;
        } else {
          entries.add(entry);
          added++;
        }
      } on Object catch (e) {
        errors.add('第 ${i + 1} 个插件：${_readableError(e)}');
      }
    }
    return MfImportOutcome(
      entries: entries,
      added: added,
      updated: updated,
      errors: errors,
    );
  }

  /// Fetch [urls] as raw plugin JS, then validate and import them.
  static Future<MfImportOutcome> importFromUrls({
    required List<Uri> urls,
    required List<MfPluginEntry> existing,
    required MfPluginStore store,
    Map<String, String> namesByUrl = const <String, String>{},
    MfUrlTextFetcher? fetch,
    MfEngineFactory? engineFactory,
    String? preload,
  }) async {
    final fetcher = fetch ?? defaultMfUrlFetcher;
    final items = <MfImportItem>[];
    final errors = <String>[];
    for (final url in urls) {
      try {
        final body = await fetcher(url);
        items.add(MfImportItem(
          code: body,
          srcUrl: url.toString(),
          fallbackName: namesByUrl[url.toString()],
        ));
      } on Object catch (e) {
        errors.add('$url：${_readableError(e)}');
      }
    }
    final outcome = await importItems(
      items: items,
      existing: existing,
      store: store,
      engineFactory: engineFactory,
      preload: preload,
    );
    return MfImportOutcome(
      entries: outcome.entries,
      added: outcome.added,
      updated: outcome.updated,
      errors: <String>[...errors, ...outcome.errors],
    );
  }

  /// Check a plugin by running a real search through [hub] with a timeout.
  static Future<MfPluginCheckResult> checkPlugin(
    MfPluginEntry entry, {
    required MfHub hub,
    String keyword = '凡人修仙传',
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final sw = Stopwatch()..start();
    try {
      final books = await hub
          .searchSinglePlugin(entry, keyword, timeout: timeout)
          .timeout(timeout);
      return MfPluginCheckResult(
        ok: true,
        ms: sw.elapsedMilliseconds,
        hits: books.length,
        sampleTitle: books.isEmpty ? '' : books.first.title,
      );
    } on Object catch (e) {
      return MfPluginCheckResult(
        ok: false,
        ms: sw.elapsedMilliseconds,
        error: _readableError(e),
      );
    } finally {
      sw.stop();
    }
  }

  static String _readableError(Object e) {
    if (e is MfSandboxError) return e.message;
    if (e is FormatException) {
      return e.message.isEmpty ? '格式错误' : e.message;
    }
    if (e is HttpException) return e.message;
    if (e is TimeoutException) return '请求超时';
    final text = e.toString();
    return text.isEmpty ? '未知错误' : text;
  }
}
