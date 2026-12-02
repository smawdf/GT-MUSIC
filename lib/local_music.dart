import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// 本机媒体库里的一首音频。
///
/// `uri` 在 Android 上通常是 MediaStore 的 `content://` URI；目录导入与桌面
/// 单元测试则是绝对路径或 `file://`。rID 统一带 [ridPrefix]，播放器据此把
/// 本地曲目和在线音源彻底分开，绝不走 SourceRouter。
class LocalTrack {
  const LocalTrack({
    required this.id,
    required this.uri,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSec = 0,
    this.sizeBytes = 0,
    this.dateAddedMs = 0,
    this.mimeType = '',
  });

  /// 本地曲目在播放队列里的 rid 前缀。
  static const String ridPrefix = 'local:';

  final String id;
  final String uri;
  final String title;
  final String artist;
  final String album;
  final int durationSec;
  final int sizeBytes;
  final int dateAddedMs;
  final String mimeType;

  /// 本曲对应的播放 rid。播放器只认这个前缀，不会拿它去解析在线直链。
  String get rid => localRidFor(id);

  static String localRidFor(String id) => '$ridPrefix$id';

  static bool isLocalRid(String rid) => rid.startsWith(ridPrefix);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'uri': uri,
    'title': title,
    'artist': artist,
    'album': album,
    'durationSec': durationSec,
    'sizeBytes': sizeBytes,
    'dateAddedMs': dateAddedMs,
    'mimeType': mimeType,
  };

  factory LocalTrack.fromJson(Map<String, dynamic> json) => LocalTrack(
    id: '${json['id'] ?? ''}',
    uri: '${json['uri'] ?? ''}',
    title: '${json['title'] ?? ''}',
    artist: '${json['artist'] ?? ''}',
    album: '${json['album'] ?? ''}',
    durationSec: (json['durationSec'] as num?)?.toInt() ?? 0,
    sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
    dateAddedMs: (json['dateAddedMs'] as num?)?.toInt() ?? 0,
    mimeType: '${json['mimeType'] ?? ''}',
  );

  /// 转成一集单曲的 [BookAudio]：本地曲目不分层、不取封面，rid 带前缀，
  /// 这样 [PlayerService] 能在解析前一步拦下来直接装载本地文件。
  BookAudio toBookAudio() => BookAudio(
    id: '$ridPrefix$id',
    albumId: 0,
    title: title,
    artist: artist.trim().isEmpty ? '未知歌手' : artist,
    total: 1,
    cover: '',
    palette: null,
    episodes: <Episode>[
      Episode(
        index: 1,
        rid: localRidFor(id),
        name: title,
        duration: durationSec,
      ),
    ],
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LocalTrack &&
          other.id == id &&
          other.uri == uri &&
          other.title == title &&
          other.artist == artist &&
          other.album == album &&
          other.durationSec == durationSec &&
          other.sizeBytes == sizeBytes &&
          other.dateAddedMs == dateAddedMs &&
          other.mimeType == mimeType;

  @override
  int get hashCode => Object.hash(
    id,
    uri,
    title,
    artist,
    album,
    durationSec,
    sizeBytes,
    dateAddedMs,
    mimeType,
  );
}

/// 扫描结果：[permissionDenied] 单独返回，和「扫到 0 首」严格区分，界面才能
/// 给出「去授权」而不是「本机没歌」这两种完全不同的引导。
class LocalScanResult {
  const LocalScanResult({
    required this.tracks,
    this.permissionDenied = false,
    this.error,
  });

  final List<LocalTrack> tracks;
  final bool permissionDenied;
  final String? error;
}

/// 本机扫描后端。默认实现走 Android MediaStore；目录扫描是纯 Dart，单测和
/// Windows 上也能真实跑通。
abstract interface class LocalMusicBackend {
  Future<LocalScanResult> scanMediaStore();

  Future<List<LocalTrack>> scanDirectory(String path);
}

const String _localMusicChannelName = 'com.yg.gt_listen/local_music';

/// Android 通道 + 纯 Dart 目录扫描。
class PlatformLocalMusicBackend implements LocalMusicBackend {
  PlatformLocalMusicBackend({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_localMusicChannelName);

  /// Windows 单元测试里没有注册任何 Android 通道；这里直接空转，绝不 invoke。
  static bool get _supported => !kIsWeb && Platform.isAndroid;

  final MethodChannel _channel;

  static const Set<String> _audioExtensions = <String>{
    '.mp3',
    '.flac',
    '.m4a',
    '.aac',
    '.wav',
    '.ogg',
    '.opus',
  };

  @override
  Future<LocalScanResult> scanMediaStore() async {
    if (!_supported) {
      return const LocalScanResult(
        tracks: <LocalTrack>[],
        permissionDenied: false,
      );
    }
    try {
      final value = await _channel.invokeMapMethod<String, Object>('scan');
      if (value == null) {
        return const LocalScanResult(
          tracks: <LocalTrack>[],
          permissionDenied: false,
          error: '扫描返回为空',
        );
      }
      final raw = value['tracks'];
      final tracks = <LocalTrack>[];
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map) continue;
          final map = Map<String, Object?>.from(item);
          final id = '${map['id'] ?? ''}';
          if (id.isEmpty) continue;
          tracks.add(
            LocalTrack(
              id: id,
              uri: '${map['uri'] ?? ''}',
              title: '${map['title'] ?? ''}',
              artist: '${map['artist'] ?? ''}',
              album: '${map['album'] ?? ''}',
              durationSec:
                  (map['durationSec'] as num?)?.toInt() ?? 0,
              sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
              dateAddedMs: (map['dateAddedMs'] as num?)?.toInt() ?? 0,
              mimeType: '${map['mimeType'] ?? ''}',
            ),
          );
        }
      }
      return LocalScanResult(
        tracks: tracks,
        permissionDenied: value['permissionDenied'] == true,
        error: value['error'] == null ? null : '${value['error']}',
      );
    } catch (e) {
      return LocalScanResult(
        tracks: const <LocalTrack>[],
        permissionDenied: false,
        error: '$e',
      );
    }
  }

  @override
  Future<List<LocalTrack>> scanDirectory(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) return const <LocalTrack>[];
    final tracks = <LocalTrack>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = _fileName(entity.path);
      final ext = _extension(name);
      if (!_audioExtensions.contains(ext)) continue;
      final bare = name.substring(0, name.length - ext.length);
      final (artist, title) = splitArtistTitle(bare);
      int size = 0;
      int modified = 0;
      try {
        final stat = await entity.stat();
        size = stat.size;
        modified = stat.modified.millisecondsSinceEpoch;
      } catch (_) {
        // 文件刚好被删 / 不可读：收下条目，体积与时间留 0。
      }
      tracks.add(
        LocalTrack(
          id: _stableId(entity.path),
          uri: entity.path,
          title: title,
          artist: artist,
          durationSec: 0,
          sizeBytes: size,
          dateAddedMs: modified,
          mimeType: _mimeOf(ext),
        ),
      );
    }
    tracks.sort((a, b) => b.dateAddedMs.compareTo(a.dateAddedMs));
    return tracks;
  }

  /// `歌手 - 歌名.mp3` → ('歌手', '歌名')；没有分隔符时整体当歌名。
  static (String, String) splitArtistTitle(String bare) {
    final parts = bare.split(RegExp(r'\s+-\s+'));
    if (parts.length == 2 && parts[0].trim().isNotEmpty) {
      return (parts[0].trim(), parts[1].trim());
    }
    return ('', bare.trim());
  }

  static String _fileName(String path) {
    final normalized = path.replaceAll(r'\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash < 0 ? normalized : normalized.substring(slash + 1);
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot).toLowerCase();
  }

  static String _mimeOf(String ext) => switch (ext) {
    '.mp3' => 'audio/mpeg',
    '.flac' => 'audio/flac',
    '.m4a' => 'audio/mp4',
    '.aac' => 'audio/aac',
    '.wav' => 'audio/wav',
    '.ogg' => 'audio/ogg',
    '.opus' => 'audio/opus',
    _ => '',
  };

  /// URI 作 id：同一目录重复扫描能稳定合并，不产生重复行。
  static String stableIdFor(String path) =>
      'file:${path.replaceAll(r'\', '/')}';

  static String _stableId(String path) => stableIdFor(path);
}

/// 本机曲库的唯一状态源。持久化的是精简索引，URI 永远留在内存注册表里供
/// 播放器同步取用 —— 播放器不能为了拿一条路径再等一次 SharedPreferences。
class LocalMusicStore extends ChangeNotifier {
  /// 主壳持有的共享实例；单测可注入 fake backend，不污染全局。
  static final LocalMusicStore shared = LocalMusicStore();

  LocalMusicStore({
    LocalMusicBackend? backend,
    SharedPreferences? preferences,
  }) : _backend = backend ?? PlatformLocalMusicBackend(),
       _prefs = preferences;

  /// 扫描结果落盘键。
  static const String prefsKey = 'local.music.tracks.v1';

  final LocalMusicBackend _backend;
  final SharedPreferences? _prefs;

  List<LocalTrack> _tracks = <LocalTrack>[];
  bool _scanning = false;
  bool _permissionDenied = false;
  String? _lastError;

  /// 是否已经从磁盘读过一次。任何会改 _tracks 的操作都先保证它为 true，
  /// 否则「还没 load 完就 importFiles」会把盘上已有的曲库整包抹掉。
  bool _loaded = false;

  /// 所有会读写 _tracks / 落盘的操作共用一条串行队列。
  ///
  /// 单个 Future 尾巴就够了：下一位等号上的前一位安顿完（成功或失败都算）
  /// 再动手，所以 load / importFiles / remove / scan 交错调用时不会互相覆盖
  /// local.music.tracks.v1。
  Future<void> _tail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    final settled = result.then<void>(
      (_) => null,
      onError: (Object _, StackTrace _) => null,
    );
    _tail = settled;
    return result;
  }

  /// 本地音源注册表：rid → content://、file:// 或绝对路径。
  static final Map<String, String> _uriRegistry = <String, String>{};

  List<LocalTrack> get tracks => List<LocalTrack>.unmodifiable(_tracks);
  bool get scanning => _scanning;
  bool get permissionDenied => _permissionDenied;
  String? get lastError => _lastError;

  static String? uriForRid(String rid) => _uriRegistry[rid];

  /// 测试专用：不依赖 MethodChannel 也能给播放器喂一个本地 URI。
  static void debugRegisterUri(String rid, String uri) {
    _uriRegistry[rid] = uri;
  }

  static void debugClearRegistry() => _uriRegistry.clear();

  Future<SharedPreferences> get _preferences async =>
      _prefs ?? await SharedPreferences.getInstance();

  Future<void> load() => _serialized(() async {
    await _loadLocked();
    notifyListeners();
  });

  /// 内部读盘（调用方必须已经排在串行队列里）。
  Future<void> _loadLocked() async {
    try {
      final prefs = await _preferences;
      final raw = prefs.getStringList(prefsKey) ?? const <String>[];
      _tracks = raw
          .map((s) => LocalTrack.fromJson(
            Map<String, dynamic>.from(
              (jsonDecodeSafe(s) as Map?) ?? const <String, dynamic>{},
            ),
          ))
          .where((t) => t.id.isNotEmpty && t.uri.isNotEmpty)
          .toList();
      _syncRegistry();
    } catch (_) {
      _tracks = <LocalTrack>[];
      _lastError = '读取本地曲库失败';
    }
    _loaded = true;
  }

  /// 扫描本机媒体库，并把结果与已有列表按 id 合并（新结果覆盖旧元数据）。
  Future<void> scan() => _serialized(() async {
    if (_scanning) return;
    if (!_loaded) await _loadLocked();
    _scanning = true;
    notifyListeners();
    try {
      final result = await _backend.scanMediaStore();
      _permissionDenied = result.permissionDenied;
      _lastError = result.error;
      if (result.permissionDenied == false && result.error == null) {
        // 扫描成功 = 盘上现状。content:// 的 MediaStore 曲目按 id 整批替换：
        // 已经从设备删掉的必须跟着消失；手动导入的绝对路径/file:// 以及外部登记的
        // 已下载曲目（local:dl:...）不动，只摘掉真正被删掉的 MediaStore rid。
        final scanned = <String>{for (final t in result.tracks) t.id};
        _tracks.removeWhere((t) {
          final dropped =
              t.uri.startsWith('content://') && !scanned.contains(t.id);
          if (dropped) _uriRegistry.remove(t.rid);
          return dropped;
        });
      }
      _merge(result.tracks);
      await _persist();
    } catch (e) {
      _lastError = '$e';
    } finally {
      _scanning = false;
      notifyListeners();
    }
  });

  /// 递归导入一个目录里的全部音频文件。
  Future<void> importDirectory(String dirPath) => _serialized(() async {
    if (_scanning) return;
    if (!_loaded) await _loadLocked();
    _scanning = true;
    notifyListeners();
    try {
      final found = await _backend.scanDirectory(dirPath);
      _merge(found);
      await _persist();
    } catch (e) {
      _lastError = '$e';
    } finally {
      _scanning = false;
      notifyListeners();
    }
  });

  /// 文件选择器选中的曲目直接并入。
  Future<void> importFiles(List<LocalTrack> picked) => _serialized(() async {
    if (!_loaded) await _loadLocked();
    _merge(picked);
    _lastError = null;
    await _persist();
    notifyListeners();
  });

  Future<void> remove(String id) => _serialized(() async {
    if (!_loaded) await _loadLocked();
    _tracks.removeWhere((t) => t.id == id);
    _uriRegistry.remove(LocalTrack.localRidFor(id));
    await _persist();
    notifyListeners();
  });

  Future<void> clear() => _serialized(() async {
    if (!_loaded) await _loadLocked();
    for (final t in _tracks) {
      _uriRegistry.remove(LocalTrack.localRidFor(t.id));
    }
    _tracks = <LocalTrack>[];
    _permissionDenied = false;
    _lastError = null;
    await _persist();
    notifyListeners();
  });

  void _merge(List<LocalTrack> incoming) {
    final merged = <String, LocalTrack>{for (final t in _tracks) t.id: t};
    for (final t in incoming) {
      if (t.id.isEmpty) continue;
      merged[t.id] = t;
    }
    _tracks = merged.values.toList(growable: true)
      ..sort((a, b) => b.dateAddedMs.compareTo(a.dateAddedMs));
    _syncRegistry();
  }

  void _syncRegistry() {
    for (final t in _tracks) {
      _uriRegistry[t.rid] = t.uri;
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await _preferences;
      final rows = _tracks.map((t) => jsonEncodeSafe(t.toJson())).toList();
      await prefs.setStringList(prefsKey, rows);
    } catch (_) {
      _lastError ??= '保存本地曲库失败';
    }
  }
}

/// 坏 JSON 不会把整个曲库页带崩。
Object? jsonDecodeSafe(String raw) {
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}

String jsonEncodeSafe(Map<String, dynamic> map) => jsonEncode(map);
