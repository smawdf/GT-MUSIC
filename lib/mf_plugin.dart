import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SharedPreferences key holding the JSON-encoded plugin list.
const String kMfPluginsKey = 'mf.plugins.v1';

/// One installed MusicFree plugin.
final class MfPluginEntry {
  const MfPluginEntry({
    required this.id,
    required this.name,
    required this.platform,
    this.version = '',
    this.author = '',
    this.srcUrl = '',
    this.enabled = true,
    this.supportedSearchType = const <String>[],
    this.userVariables = const <Map<String, String>>[],
    this.userVariableValues = const <String, String>{},
    this.addedAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final String platform;
  final String version;
  final String author;
  final String srcUrl;
  final bool enabled;
  final List<String> supportedSearchType;
  final List<Map<String, String>> userVariables;
  final Map<String, String> userVariableValues;
  final int addedAt;
  final int updatedAt;

  /// Stable 16-hex md5 of `platform|nameOrUrl`.
  static String idOf(String platform, String nameOrUrl) {
    final bytes = md5.convert(utf8.encode('$platform|$nameOrUrl')).bytes;
    final buffer = StringBuffer();
    for (final b in bytes.take(8)) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  String get fileName => '$id.js';

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'platform': platform,
        'version': version,
        'author': author,
        'srcUrl': srcUrl,
        'enabled': enabled,
        'supportedSearchType': supportedSearchType,
        'userVariables': userVariables,
        'userVariableValues': userVariableValues,
        'addedAt': addedAt,
        'updatedAt': updatedAt,
      };

  factory MfPluginEntry.fromJson(Map<String, Object?> j) {
    final name = (j['name'] ?? '').toString();
    final srcUrl = (j['srcUrl'] ?? '').toString();
    return MfPluginEntry(
      id: (j['id'] ?? '').toString().isNotEmpty
          ? (j['id'] as Object).toString()
          : idOf((j['platform'] ?? '').toString(),
              srcUrl.isNotEmpty ? srcUrl : name),
      name: name,
      platform: (j['platform'] ?? '').toString(),
      version: (j['version'] ?? '').toString(),
      author: (j['author'] ?? '').toString(),
      srcUrl: srcUrl,
      enabled: j['enabled'] != false,
      supportedSearchType: <String>[
        for (final item in (j['supportedSearchType'] as List? ?? const <Object?>[]))
          item.toString(),
      ],
      userVariables: <Map<String, String>>[
        for (final item in (j['userVariables'] as List? ?? const <Object?>[]))
          if (item is Map)
            <String, String>{
              for (final e in item.entries)
                e.key.toString(): e.value.toString(),
            },
      ],
      userVariableValues: <String, String>{
        for (final e in (j['userVariableValues'] as Map? ?? const <String, String>{}).entries)
          e.key.toString(): e.value.toString(),
      },
      addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
      updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }

  MfPluginEntry copyWith({
    String? id,
    String? name,
    String? platform,
    String? version,
    String? author,
    String? srcUrl,
    bool? enabled,
    List<String>? supportedSearchType,
    List<Map<String, String>>? userVariables,
    Map<String, String>? userVariableValues,
    int? addedAt,
    int? updatedAt,
  }) =>
      MfPluginEntry(
        id: id ?? this.id,
        name: name ?? this.name,
        platform: platform ?? this.platform,
        version: version ?? this.version,
        author: author ?? this.author,
        srcUrl: srcUrl ?? this.srcUrl,
        enabled: enabled ?? this.enabled,
        supportedSearchType: supportedSearchType ?? this.supportedSearchType,
        userVariables: userVariables ?? this.userVariables,
        userVariableValues: userVariableValues ?? this.userVariableValues,
        addedAt: addedAt ?? this.addedAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

/// An entry from an MF subscription JSON file.
final class MfSubscriptionItem {
  const MfSubscriptionItem({
    required this.name,
    required this.url,
    this.version = '',
  });

  final String name;
  final String url;
  final String version;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'url': url,
        'version': version,
      };
}

final RegExp _kMfAudioName = RegExp(
  r'喜马拉雅|懒人|番茄|博看|猫耳|荔枝|蜻蜓|评书|相声|听书|有声|电台|播客|'
  r'ximalaya|lrts|fanqie-audio|bokan|missevan|lizhi|qingting|pingshu|neteaseradio',
  caseSensitive: false,
);

/// Parse `{ "plugins": [ {name,url,version} ] }` or a bare JSON array.
/// Entries without a valid http(s) URL are skipped.
List<MfSubscriptionItem> parseMfSubscription(String body) {
  Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return const <MfSubscriptionItem>[];
  }
  final list = decoded is Map
      ? decoded['plugins']
      : decoded is List
          ? decoded
          : null;
  if (list is! List) return const <MfSubscriptionItem>[];
  final result = <MfSubscriptionItem>[];
  for (final item in list) {
    if (item is! Map) continue;
    final url = (item['url'] ?? '').toString().trim();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      continue;
    }
    result.add(MfSubscriptionItem(
      name: (item['name'] ?? '').toString(),
      url: url,
      version: (item['version'] ?? '').toString(),
    ));
  }
  return result;
}

/// Heuristic: does this subscription look like an audiobook/radio plugin?
bool looksLikeAudiobookPlugin(String name, String url) =>
    _kMfAudioName.hasMatch(name) || _kMfAudioName.hasMatch(url);

/// Disk + SharedPreferences persistence for MF plugins and their JS code.
final class MfPluginStore {
  MfPluginStore({this._baseDir});

  final Directory? _baseDir;

  Future<Directory> _root() async {
    Directory base;
    if (_baseDir != null) {
      base = _baseDir;
    } else if (Platform.isAndroid &&
        Directory.systemTemp.path.endsWith('/cache')) {
      final filesSibling = Directory('${Directory.systemTemp.parent.path}/files');
      base = await filesSibling.exists() ? filesSibling : Directory.systemTemp;
    } else {
      base = Directory.systemTemp;
    }
    final dir = Directory('${base.path}${Platform.pathSeparator}mf_plugins');
    await dir.create(recursive: true);
    return dir;
  }

  Future<File> _fileOf(MfPluginEntry entry) async {
    final dir = await _root();
    return File('${dir.path}${Platform.pathSeparator}${entry.fileName}');
  }

  static String encodeEntries(List<MfPluginEntry> list) =>
      jsonEncode(<Object?>[
        for (final entry in list) entry.toJson(),
      ]);

  static List<MfPluginEntry> decodeEntries(String? raw) {
    if (raw == null || raw.isEmpty) return const <MfPluginEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <MfPluginEntry>[];
      return <MfPluginEntry>[
        for (final item in decoded)
          if (item is Map) MfPluginEntry.fromJson(Map<String, Object?>.from(item)),
      ];
    } on FormatException {
      return const <MfPluginEntry>[];
    }
  }

  static Future<void> saveEntries(List<MfPluginEntry> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kMfPluginsKey, encodeEntries(list));
  }

  static Future<List<MfPluginEntry>> loadEntries() async {
    final prefs = await SharedPreferences.getInstance();
    return decodeEntries(prefs.getString(kMfPluginsKey));
  }

  Future<String?> readCode(MfPluginEntry entry) async {
    try {
      return await (await _fileOf(entry)).readAsString();
    } on FileSystemException {
      return null;
    }
  }

  Future<void> writeCode(MfPluginEntry entry, String code) async {
    await (await _fileOf(entry)).writeAsString(code);
  }

  Future<void> deleteCode(MfPluginEntry entry) async {
    try {
      await (await _fileOf(entry)).delete();
    } on FileSystemException {
      // Already gone — nothing to do.
    }
  }
}
