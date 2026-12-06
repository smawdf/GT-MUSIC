import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lx_sandbox.dart';
import 'lx_script.dart';
import 'lx_script_file.dart';
import 'lx_script_store.dart';

/// 从网络抓脚本正文的注入点：测试可给一个假 fetcher，宿主可复用自己的网络栈。
typedef LxUrlTextFetcher = Future<String> Function(String url);

/// URL 导入里可预期的失败：都带一句用户能看懂的中文，不把栈信息甩给界面。
final class LxUrlImportException implements Exception {
  const LxUrlImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

const Map<String, String> _kScriptHeaders = <String, String>{
  'User-Agent': 'lx-music-mobile/2.0.0',
  'Accept': 'application/javascript, text/javascript, text/plain, */*',
};

/// 下载一条 LX 脚本直链。
///
/// 用 dart:io 直连并按块累加体积：超限立刻断开，不让几百 KB 的混淆包
/// 先全部进入内存再判断（见 kLxScriptMaxBytes 的注释）。
Future<String> downloadLxScriptFromUrl(
  String url, {
  LxFetcher? fetch,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw const LxUrlImportException('不是有效的 http/https 链接');
  }

  if (fetch != null) {
    try {
      final resp = await fetch(
        LxHttpRequest(
          url: url,
          method: 'get',
          headers: _kScriptHeaders,
          timeout: timeout,
        ),
      ).timeout(timeout, onTimeout: () => throw TimeoutException(''));
      final bodyBytes = utf8.encode(resp.body).length;
      if (bodyBytes > kLxScriptMaxBytes) {
        throw LxUrlImportException(
          '体积 ${_kb(bodyBytes)}，超过 512 KB 上限：这种多半是混淆打包，沙箱里跑会把进程弄死',
        );
      }
      return _checkResponse(resp.statusCode, resp.body);
    } on TimeoutException {
      throw const LxUrlImportException('下载超时，请检查网络或稍后再试');
    } on LxUrlImportException {
      rethrow;
    } on Object catch (e) {
      throw LxUrlImportException('下载失败：$e');
    }
  }

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  // dart:io 没有 HttpClient 级重定向开关：HttpClientRequest.followRedirects
  // 默认即为 true、maxRedirects 默认 5，正对应这里要的策略，不另设私有字段。
  try {
    final request = await client.getUrl(uri).timeout(
      timeout,
      onTimeout: () => throw TimeoutException(''),
    );
    _kScriptHeaders.forEach((key, value) => request.headers.set(key, value));
    final response = await request.close().timeout(
      timeout,
      onTimeout: () => throw TimeoutException(''),
    );
    final chunks = <List<int>>[];
    var total = 0;
    try {
      await for (final chunk in response.timeout(timeout)) {
        total += chunk.length;
        if (total > kLxScriptMaxBytes) {
          throw LxUrlImportException(
            '体积 ${_kb(total)}，超过 512 KB 上限：这种多半是混淆打包，沙箱里跑会把进程弄死',
          );
        }
        chunks.add(chunk);
      }
    } on LxUrlImportException {
      response.detachSocket().then((s) => s.destroy()).catchError((Object _) {});
      rethrow;
    }
    final bytes = chunks.expand((c) => c).toList();
    return _checkResponse(
      response.statusCode,
      utf8.decode(bytes, allowMalformed: true),
    );
  } on TimeoutException {
    throw const LxUrlImportException('下载超时，请检查网络或稍后再试');
  } on LxUrlImportException {
    rethrow;
  } on Object catch (e) {
    throw LxUrlImportException('下载失败：$e');
  } finally {
    client.close(force: true);
  }
}

String _checkResponse(int code, String body) {
  if (code == 401 || code == 403) {
    throw LxUrlImportException('链接拒绝访问（HTTP $code），请检查 key 或权限');
  }
  if (code == 404) {
    throw const LxUrlImportException('链接不存在（HTTP 404）');
  }
  if (code < 200 || code >= 300) {
    throw LxUrlImportException('下载失败：HTTP $code');
  }
  if (body.trim().isEmpty) {
    throw const LxUrlImportException('链接返回的内容是空的');
  }
  if (LxScript.looksLikeHtml(body)) {
    throw const LxUrlImportException(
      '链接返回的是网页而不是脚本（请使用直链 / Raw 链接）',
    );
  }
  return body;
}

String _kb(int bytes) => '${(bytes / 1024).round()} KB';

final class LxScriptUrlImport {
  const LxScriptUrlImport._();

  static const String _invisible =
      '\uFEFF\u200B\u200C\u200D\u2060\u00A0';

  /// 去掉聊天软件爱加的零宽字符、BOM、包裹引号和句尾标点。
  static String normalizeUrl(String raw) {
    var s = raw.trim();
    for (final ch in _invisible.split('')) {
      s = s.replaceAll(ch, '');
    }
    s = s.trim();
    const leading = '"\'`<([{（【《';
    const trailing = '.,!?;:。，！？；：、）)】》"\'`>)]}';
    while (s.isNotEmpty && leading.contains(s[0])) {
      s = s.substring(1).trimLeft();
    }
    while (s.isNotEmpty && trailing.contains(s[s.length - 1])) {
      s = s.substring(0, s.length - 1).trimRight();
    }

    final uri = Uri.tryParse(s);
    if (uri == null) return s;
    final host = uri.host.toLowerCase();
    final parts = uri.pathSegments;
    if (parts.length >= 5 && (host == 'github.com' || host == 'www.github.com')) {
      if (parts[2] == 'blob') {
        return uri
            .replace(
              host: 'raw.githubusercontent.com',
              pathSegments: <String>[parts[0], parts[1], ...parts.sublist(3)],
            )
            .toString();
      }
    }
    if (parts.length >= 5 && (host == 'gitee.com' || host == 'www.gitee.com')) {
      if (parts[2] == 'blob') {
        return uri
            .replace(
              host: 'gitee.com',
              pathSegments: <String>[
                parts[0],
                parts[1],
                'raw',
                ...parts.sublist(3),
              ],
            )
            .toString();
      }
    }
    return s;
  }

  /// 从任意文本里抽出 URL（支持一行多条、网页/聊天文字混排、括号包裹）。
  /// 遇到中文字符或中文标点即止，避免把紧跟链接后的中文说明吞进 query。
  static List<String> extractUrls(String input) {
    final re = RegExp(
      r'''https?://[^\s<>"'`\u3000-\u303F\uFF00-\uFFEF\u4E00-\u9FFF]+''',
    );
    final out = <String>[];
    for (final match in re.allMatches(input)) {
      final url = normalizeUrl(match.group(0)!);
      final uri = Uri.tryParse(url);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        continue;
      }
      if (!out.contains(url)) out.add(url);
    }
    return out;
  }

  /// 剪贴板/粘贴框里的内容是不是「以链接为主」，还是脚本正文。
  static bool looksLikeUrlInput(String input) {
    if (input.trim().isEmpty) return false;
    if (input.contains('@name') && input.contains('/*')) return false;
    if (LxScript.looksLikeLxScript(input)) return false;
    for (final token in const <String>[
      'const ',
      'var ',
      'let ',
      'function ',
      '=>',
      'module.exports',
    ]) {
      if (input.contains(token)) return false;
    }
    return extractUrls(input).isNotEmpty;
  }

  /// 报错列表里只显示 host + path，绝不露出 `?key=...`。
  static String displayLabel(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return url;
    final path = uri.path;
    return '${uri.host}$path';
  }

  /// 批量下载、解析并合并 URL 脚本；单条失败只记 skipped，不抛异常。
  static Future<LxImportResult> run({
    required List<String> urls,
    required List<LxScript> existing,
    LxUrlTextFetcher? fetchText,
  }) async {
    final fetcher = fetchText ?? downloadLxScriptFromUrl;
    var table = List<LxScript>.of(existing);
    final added = <String>[];
    final updated = <String>[];
    final skipped = <LxImportSkip>[];

    for (final rawUrl in urls) {
      final url = normalizeUrl(rawUrl);
      final label = displayLabel(url);
      try {
        final body = await fetcher(url);
        if (body.trim().isEmpty) {
          skipped.add(LxImportSkip(label, '链接返回的内容是空的'));
          continue;
        }
        if (utf8.encode(body).length > kLxScriptMaxBytes) {
          skipped.add(
            LxImportSkip(
              label,
              '体积 ${_kb(utf8.encode(body).length)}，超过 512 KB 上限：'
              '这种多半是混淆打包，沙箱里跑会把进程弄死',
            ),
          );
          continue;
        }
        if (LxScript.looksLikeHtml(body)) {
          skipped.add(
            LxImportSkip(label, '链接返回的是网页而不是脚本（请使用直链 / Raw 链接）'),
          );
          continue;
        }
        final script = LxScript.parse(
          body,
          fallbackName: LxScript.nameFromUrl(url),
          sourceUrl: url,
        );
        if (script == null) {
          skipped.add(LxImportSkip(label, '链接内容不像是 LX 脚本'));
          continue;
        }
        final existed = table.any((s) => s.id == script.id);
        table = LxScriptStore.upsert(table, script);
        final bucket = existed ? updated : added;
        if (!bucket.contains(script.name)) bucket.add(script.name);
      } on Object catch (e) {
        skipped.add(LxImportSkip(label, '$e'));
      }
    }

    return LxImportResult(
      scripts: List<LxScript>.unmodifiable(table),
      added: List<String>.unmodifiable(added),
      updated: List<String>.unmodifiable(updated),
      skipped: List<LxImportSkip>.unmodifiable(skipped),
      total: urls.length,
    );
  }
}
