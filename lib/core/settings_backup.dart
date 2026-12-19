import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../audio_eq.dart';
import '../core/lyric_style.dart';
import '../custom_playlist_store.dart';
import '../fav_store.dart';
import '../library_store.dart';
import '../lx_script_store.dart';
import '../models.dart';
import '../music_quality.dart';
import '../preload.dart' show kMaxPreloadAhead;
import '../smart_failover.dart';

/// 「数据与存储 → 备份与恢复」的唯一实现。
///
/// 分两块写：
/// - `prefs`：开关类设置，逐键白名单（见 [keys]）；
/// - `content`：内容数据（断点 / 收藏的书 / 收听历史 / 音乐库收藏），先按前缀
///   收集候选键，再校验已知键的类型与结构，避免备份损坏现有内容。
///
/// 仍然是白名单，不是整包导出 —— 下面三类明确不备份：
/// - `src.*`（每个源的成功/失败/延迟）：是运行统计，换设备等于换网络，带过去只会
///   让新设备一开始就误判某个源坏了；
/// - 账号 cookie 与自建库密码：长期可用的凭据，不写进备份；
/// - `data.*`（集时长缓存 / 换源记录）：能由网络重建，且容易和新设备上的书对不上。
class SettingsBackup {
  const SettingsBackup();

  /// 备份格式版本。加键不用升版（旧版本读新备份只会把新键记成 unknown）；
  /// 只有「同一个键的含义变了」才需要升。
  static const int formatVersion = 1;

  /// 用来认领备份的标记。剪贴板里什么东西都可能出现，先认这一行再谈内容。
  static const String appTag = 'gt_listen';

  /// 内容数据键的候选前缀；导出和导入仍须通过已知键的结构校验。
  static const List<String> contentPrefixes = <String>[
    'pb.',
    'fav.',
    'listen.',
    'library.',
    'custom.',
    'listening.',
  ];

  /// 这个键算不算内容数据（断点 / 收藏 / 历史 / 音乐库）。
  static bool isContentKey(String key) {
    for (final prefix in contentPrefixes) {
      if (key.startsWith(prefix)) return true;
    }
    return false;
  }

  /// 会备份的设置键。顺序只影响可读性，导出时按这里遍历。
  static const List<String> keys = <String>[
    'app.mode',
    'app.theme_mode',
    'set.autoResume',
    'set.autoCheckUpdate',
    'set.crossFade',
    'set.crossFadeSec',
    'set.gaplessPlayback',
    'set.allowAudioMixing',
    'set.breath',
    'set.hiTrans',
    'set.preloadAhead',
    'set.playMode',
    'set.queueMode',
    'set.moreSort',
    'set.moreOrder',
    'set.soundCheck',
    'set.eqPreset',
    // 「关掉 EQ 之前用的是哪一支」：不备份的话，换台机器恢复完再打开 EQ
    // 永远只剩 bassBoost，用户的自定义档位白调。
    'set.eqLastPreset',
    // 自定义曲线在关闭 EQ 主开关时仍然要留住，否则恢复备份后第一次打开
    // EQ 就只剩一支预设，用户调了半天的 5 段曲线全没了。
    'set.eqLastCustomBands',
    'set.eqBands',
    'pref.speed',
    'pref.lyricScale',
    'pref.lyricAlign',
    'pref.lyricFont',
    'pref.lyricGlowSpeed',
    'pref.lyricOffset',
    'pref.lyricOffsetByRid',
    'set.lyricTrans',
    'set.lyricRomaji',
    // 「歌词自动转简体」：纯显示偏好，换设备也该跟着走。
    'set.lyricSimplified',
    'set.homeRecEnabled',
    'set.homeRecOrder',
    'set.meshStatic',
    'set.musicDiscoverCat',
    'set.musicQuality',
    'set.cellularSaver',
    'set.cellularQuality',
    'set.pauseHistory',
    'set.scriptsFirst',
    'set.lxScripts',
    // 智能换源：策略顺序 / 平台顺序 / 平台指定脚本 / 三类通知全是纯设置。
    'set.smartFailover',
    'pref.skipIntro',
    'pref.skipOutro',
    'skin.dynamic_theme',
    'skin.accent',
    'skin.letter_spacing',
    'skin.glass',
    'skin.theme_preset',
    'skin.theme_style',
    'skin.theme_source',
    'skin.cover_mood',
    'skin.liquid_sound',
    'skin.liquid_sound_volume',
    'skin.full_bleed_cover',
    'skin.animated_art',
    // 液态玻璃的两个连续参数（旧备份里的 `skin.nav_bar_material` 不再认领：
    // 它不在白名单里，恢复时只会记成 unknown，不会报错，也不会覆盖新键）。
    'skin.glass_refraction',
    'skin.glass_transparency',
    'skin.dock_auto_collapse',
    'skin.dock_labels',
    'player.background',
    'set.cacheBudgetMb',
    'set.wifiOnlyPreload',
  ];

  /// 导出当前设置。没有值的键直接不写（不是写 null）——恢复时「缺失」和
  /// 「被清空」必须能区分开，否则一份空备份会把设备上的设置全抹平。
  Future<String> exportJson({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final out = <String, Object>{};
    for (final key in keys) {
      final value = prefs.get(key);
      final clean = _sanitizeSetting(key, value);
      if (clean != null) out[key] = clean;
    }
    // 扫描内容前缀，再按实际键的类型和 JSON 结构过滤。
    final content = <String, Object>{};
    for (final key in prefs.getKeys()) {
      if (!isContentKey(key)) continue;
      final clean = _sanitizeContentForExport(key, prefs.get(key));
      if (clean != null) content[key] = clean;
    }
    return jsonEncode(<String, Object>{
      'app': appTag,
      'version': formatVersion,
      'savedAt': (now ?? DateTime.now()).millisecondsSinceEpoch,
      'prefs': out,
      'content': content,
    });
  }

  /// 应用一段备份。永不抛异常：剪贴板里的内容来自用户，什么都可能粘进来，
  /// 抛出去只会让按钮看起来「点了没反应」。
  ///
  /// [emptyError] 是「正文为空」时回给界面的那句话：剪贴板只给「剪贴板是空的」，
  /// 文件导入要给的是「备份文件是空的」—— 同一个空串，两条路不该说同一句话。
  Future<SettingsRestore> applyJson(
    String body, {
    String emptyError = '剪贴板是空的',
  }) async {
    final text = body.trim();
    if (text.isEmpty) return SettingsRestore(error: emptyError);

    final Object? raw;
    try {
      raw = jsonDecode(text);
    } catch (_) {
      return const SettingsRestore(error: '不是有效的 JSON');
    }
    if (raw is! Map) return const SettingsRestore(error: '不是 gt_music 的设置备份');
    final head = Map<String, Object?>.from(raw);
    if (head['app'] != appTag) {
      return const SettingsRestore(error: '不是 gt_music 的设置备份');
    }
    final version = head['version'];
    if (version is! int || version < 1) {
      return const SettingsRestore(error: '备份缺少版本号');
    }
    if (version > formatVersion) {
      return SettingsRestore(error: '备份版本过新（v$version），请升级 App');
    }
    final prefsIn = head['prefs'];
    if (prefsIn is! Map) return const SettingsRestore(error: '备份里没有设置内容');

    final prefs = await SharedPreferences.getInstance();
    var applied = 0;
    var skipped = 0;
    var unknown = 0;
    for (final entry in Map<String, Object?>.from(prefsIn).entries) {
      final key = entry.key;
      if (!keys.contains(key)) {
        unknown++;
        continue;
      }
      final clean = _sanitizeSetting(key, entry.value);
      if (clean == null) {
        skipped++;
        continue;
      }
      // 旧版备份里的 'app.mode': 'book' 会把用户丢回已经没有出口的旧听书界面。
      // 音乐模式是本 App 唯一可达的落点：恢复时强制归一到 'music'，不覆盖本机
      // 当前值（既不写 'book'，也不把本机已有的 'music' 抹掉）。
      if (key == 'app.mode' && clean == 'book') {
        skipped++;
        continue;
      }
      try {
        if (await _write(prefs, key, clean)) {
          // 旧版备份只有三档模式，不能让本机残留的新格式盖住这次恢复。
          if (key == 'set.playMode' &&
              _sanitizeSetting('set.queueMode', prefsIn['set.queueMode']) ==
                  null &&
              const ['all', 'one', 'shuffle', 'off'].contains(clean)) {
            await prefs.remove('set.queueMode');
          }
          applied++;
        } else {
          skipped++;
        }
      } catch (_) {
        skipped++;
      }
    }

    // 内容数据段（断点 / 收藏 / 历史 / 音乐库）。v1 备份没有这一段，
    // 缺失就视为「这次只恢复设置」，不能当成把内容清空。
    var content = 0;
    final contentIn = head['content'];
    if (contentIn is Map) {
      for (final entry in Map<String, Object?>.from(contentIn).entries) {
        if (!isContentKey(entry.key) || !_isKnownContentKey(entry.key)) {
          unknown++;
          continue;
        }
        final clean = _sanitizeContent(entry.key, entry.value);
        if (clean == null) {
          skipped++;
          continue;
        }
        try {
          if (await _write(prefs, entry.key, clean)) {
            content++;
          } else {
            skipped++;
          }
        } catch (_) {
          skipped++;
        }
      }
    }
    return SettingsRestore(
      applied: applied,
      content: content,
      skipped: skipped,
      unknown: unknown,
    );
  }

  /// Writes one value and restores the in-memory cache when persistence fails.
  static Future<bool> _write(
    SharedPreferences prefs,
    String key,
    Object value,
  ) async {
    final hadValue = prefs.containsKey(key);
    final previous = prefs.get(key);
    try {
      final saved = await _writeValue(prefs, key, value);
      if (saved) return true;
    } catch (_) {
      await _restoreCache(prefs, key, hadValue, previous);
      rethrow;
    }
    await _restoreCache(prefs, key, hadValue, previous);
    return false;
  }

  static Future<bool> _writeValue(
    SharedPreferences prefs,
    String key,
    Object value,
  ) {
    if (value is bool) return prefs.setBool(key, value);
    if (value is int) return prefs.setInt(key, value);
    if (value is double) return prefs.setDouble(key, value);
    if (value is String) return prefs.setString(key, value);
    if (value is List<String>) return prefs.setStringList(key, value);
    throw ArgumentError('Unsupported preference type: ${value.runtimeType}');
  }

  static Future<void> _restoreCache(
    SharedPreferences prefs,
    String key,
    bool hadValue,
    Object? previous,
  ) async {
    try {
      if (!hadValue) {
        await prefs.remove(key);
      } else if (previous is bool) {
        await prefs.setBool(key, previous);
      } else if (previous is int) {
        await prefs.setInt(key, previous);
      } else if (previous is double) {
        await prefs.setDouble(key, previous);
      } else if (previous is String) {
        await prefs.setString(key, previous);
      } else if (previous is List && previous.every((item) => item is String)) {
        await prefs.setStringList(key, previous.cast<String>());
      }
    } catch (_) {
      // The setter updates the local cache before reporting a platform error.
    }
  }

  static Object? _sanitizeSetting(String key, Object? value) {
    switch (key) {
      case 'set.queueMode':
        if (value is! String) return null;
        try {
          final mode = jsonDecode(value);
          if (mode is Map &&
              const ['off', 'all', 'one'].contains(mode['repeat']) &&
              mode['shuffle'] is bool &&
              (!mode.containsKey('autoPlay') || mode['autoPlay'] is bool)) {
            return value;
          }
        } catch (_) {}
        return null;
      case 'set.eqPreset':
      case 'set.eqLastPreset':
        if (value is! String || !EqPreset.isValidId(value)) return null;
        return value;
      case 'set.eqBands':
      case 'set.eqLastCustomBands':
        return _validEqBandsJson(value) ? value : null;
      case 'pref.lyricOffsetByRid':
        return value is String && _validLyricOffsetByRidJson(value)
            ? value
            : null;
      case 'set.cellularQuality':
        // 音质档存的是枚举 name（k128 / k320 / flac …），只认合法档名。
        if (value is! String) return null;
        for (final q in MusicQuality.values) {
          if (q.name == value) return value;
        }
        return null;
      case 'skin.glass_refraction':
      case 'skin.glass_transparency':
        // 0..1 的连续参数：只认有限数，越界按边界夹住（旧备份可能是 0/1 整数）。
        if (value is! num) return null;
        final double v = value.toDouble();
        if (!v.isFinite) return null;
        return v.clamp(0.0, 1.0).toDouble();
      case 'set.cacheBudgetMb':
        // 缓存上限只认设置页那五档（0 = 不限）。写着 300MB 的备份不该能写进本机。
        return value is int &&
                const <int>[0, 256, 512, 1024, 2048].contains(value)
            ? value
            : null;
      case 'app.mode':
      case 'app.theme_mode':
      case 'set.moreSort':
      case 'set.musicDiscoverCat':
      case 'set.musicQuality':
      case 'skin.theme_preset':
      case 'skin.theme_style':
      case 'skin.theme_source':
      case 'skin.cover_mood':
      case 'player.background':
        return value is String ? value : null;
      case 'set.soundCheck':
      case 'set.cellularSaver':
      case 'set.pauseHistory':
      case 'set.meshStatic':
      case 'set.autoResume':
      case 'set.autoCheckUpdate':
      case 'set.lyricTrans':
      case 'set.lyricRomaji':
      case 'set.lyricSimplified':
      case 'set.crossFade':
      case 'set.gaplessPlayback':
      case 'set.allowAudioMixing':
      case 'set.breath':
      case 'set.hiTrans':
      case 'set.scriptsFirst':
      case 'pref.skipIntro':
      case 'pref.skipOutro':
      case 'skin.dynamic_theme':
      case 'skin.glass':
      case 'skin.liquid_sound':
      case 'skin.full_bleed_cover':
      case 'skin.animated_art':
      case 'skin.dock_auto_collapse':
      case 'skin.dock_labels':
      case 'set.wifiOnlyPreload':
        return value is bool ? value : null;
      case 'set.playMode':
        return value is String &&
                const ['all', 'one', 'shuffle', 'off'].contains(value)
            ? value
            : null;
      case 'pref.lyricAlign':
        return value is String &&
                LyricAlign.values.any((mode) => mode.id == value)
            ? value
            : null;
      case 'pref.lyricFont':
        return value is String &&
                LyricFont.values.any((font) => font.id == value)
            ? value
            : null;
      case 'set.preloadAhead':
        return value is int && value >= 0 && value <= kMaxPreloadAhead
            ? value
            : null;
      case 'pref.lyricOffset':
        return value is int && value >= kLyricOffsetMin && value <= kLyricOffsetMax ? value : null;
      case 'skin.accent':
        return value is int ? value : null;
      case 'set.crossFadeSec':
        return value is int && value >= 0 && value <= 12 ? value : null;
      case 'pref.speed':
        return value is double &&
                value.isFinite &&
                value > 0.1 &&
                value <= 4.0
            ? value
            : null;
      case 'pref.lyricScale':
        return value is double &&
                value.isFinite &&
                value >= kLyricScaleMin &&
                value <= kLyricScaleMax
            ? value
            : null;
      case 'pref.lyricGlowSpeed':
        return value is double &&
                value.isFinite &&
                value >= 0.5 &&
                value <= 2.0
            ? value
            : null;
      case 'skin.letter_spacing':
        return value is double && value.isFinite ? value : null;
      case 'skin.liquid_sound_volume':
        return value is double && value.isFinite && value >= 0.0 && value <= 1.0
            ? value
            : null;
      case 'set.moreOrder':
      case 'set.homeRecEnabled':
      case 'set.homeRecOrder':
        return _stringList(value);
      case 'set.lxScripts':
        return value is String && _validScriptsJson(value) ? value : null;
      case 'set.smartFailover':
        // 智能换源配置是 JSON 对象字符串：结构坏了整键拒收，绝不让一份畸形
        // 备份把「平台指定脚本」写成一张乱七八糟的表。
        return SmartFailoverConfig.isValidEncoding(value) ? value : null;
      default:
        return null;
    }
  }

  /// set.eqBands 是 JSON 数组字符串：必须是 5 段有限数，夹在 ±12 dB 内。
  static bool _validEqBandsJson(Object? value) {
    if (value is! String) return false;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! List || decoded.length != kEqBandCount) return false;
      for (final v in decoded) {
        if (v is! num || !v.isFinite || v < kEqBandMinDb || v > kEqBandMaxDb) {
          return false;
        }
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  /// pref.lyricOffsetByRid 是 JSON 对象字符串：键是 rid，值是 ±3s 内的毫秒数。
  /// 上限按「一首歌一条」给个宽裕但可防注入的值，避免备份带进一张巨大表。
  static const int _maxLyricOffsetByRidEntries = 4096;
  static const int _maxLyricOffsetByRidChars = 256 * 1024;

  static bool _validLyricOffsetByRidJson(String value) {
    if (value.length > _maxLyricOffsetByRidChars) return false;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
        return false;
      }
      if (decoded.length > _maxLyricOffsetByRidEntries) return false;
      for (final entry in decoded.entries) {
        if ((entry.key as String).isEmpty) return false;
        final ms = entry.value;
        if (ms is! int || ms < kLyricOffsetMin || ms > kLyricOffsetMax) {
          return false;
        }
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  static bool _isKnownContentKey(String key) => const <String>{
    'pb.book',
    'pb.ep',
    'pb.pos',
    'pb.bookResume.v1',
    'fav.books',
    'fav.books.meta',
    'listen.history',
    'library.v1',
    'library.liked',
    'custom.playlists.v1',
    'library.pins.v1',
    'library.entries.layout.v1',
    'listening.stats.v1',
  }.contains(key);

  static Object? _sanitizeContentForExport(String key, Object? value) =>
      _sanitizeContent(key, value);

  static Object? _sanitizeContent(String key, Object? value) {
    switch (key) {
      case 'pb.book':
        return value is String ? value : null;
      case 'pb.ep':
      case 'pb.pos':
        return value is int ? value : null;
      case 'pb.bookResume.v1':
        return value is String && _validResumeJson(value) ? value : null;
      case 'fav.books':
      case 'library.liked':
        return _stringList(value);
      case 'fav.books.meta':
        // 收藏快照：一行一条 JSON。整键结构坏掉就整键拒收（宁可退回「只有
        // id 的旧收藏」，也不写一半进去让收藏页显示错书）。
        final rows = _stringList(value);
        if (rows == null) return null;
        for (final row in rows) {
          try {
            if (!FavMeta.hasValidJsonShape(jsonDecode(row))) return null;
          } on FormatException {
            return null;
          }
        }
        return rows;
      case 'listen.history':
        return value is String && _validHistoryJson(value) ? value : null;
      case 'library.v1':
        final rows = _stringList(value);
        if (rows == null) return null;
        for (final row in rows) {
          try {
            if (!LibraryEntry.hasValidJsonShape(jsonDecode(row))) return null;
          } on FormatException {
            return null;
          }
        }
        return rows;
      case 'custom.playlists.v1':
        // 一条歌单一行 JSON，存的是 List<String>。整键结构坏掉就整键拒收。
        final rows = _stringList(value);
        if (rows == null || rows.length > kMaxContentRows) return null;
        for (final row in rows) {
          if (row.length > kMaxContentRowChars) return null;
          try {
            if (!CustomPlaylist.hasValidJsonShape(jsonDecode(row))) return null;
          } on FormatException {
            return null;
          }
        }
        return rows;
      case 'library.pins.v1':
        // 同 library.v1：一条置顶一行 JSON 的 List<String>，最多 6 条。
        final rows = _stringList(value);
        if (rows == null || rows.length > kMaxContentRows) return null;
        for (final row in rows) {
          if (row.length > kMaxContentRowChars) return null;
          try {
            if (!LibraryPin.hasValidJsonShape(jsonDecode(row))) return null;
          } on FormatException {
            return null;
          }
        }
        return rows;
      case 'library.entries.layout.v1':
        // 入口布局是单个 JSON 对象字符串（order / hidden 两个字符串数组）。
        return value is String && _validLayoutJson(value) ? value : null;
      case 'listening.stats.v1':
        // 听歌事件账本：一条事件一行 JSON 的 List<String>。
        final rows = _stringList(value);
        if (rows == null || rows.length > kMaxContentRows) return null;
        for (final row in rows) {
          if (row.length > kMaxContentRowChars) return null;
          try {
            if (!_validListeningEventJson(row)) return null;
          } on FormatException {
            return null;
          }
        }
        return rows;
      default:
        return null;
    }
  }

  /// 内容段整键的行数/单行长度上限：防一份畸形备份把磁盘和 UI 撑爆。
  static const int kMaxContentRows = 2048;
  static const int kMaxContentRowChars = 256 * 1024;

  static bool _validLayoutJson(String value) {
    if (value.length > kMaxContentRowChars) return false;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
        return false;
      }
      for (final key in <String>['order', 'hidden']) {
        if (!decoded.containsKey(key)) continue;
        final list = decoded[key];
        if (list is! List || list.any((item) => item is! String)) return false;
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  static bool _validListeningEventJson(String row) {
    final decoded = jsonDecode(row);
    if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
      return false;
    }
    final map = Map<String, Object?>.from(decoded);
    for (final key in <String>['bookId', 'title', 'artist', 'cover']) {
      if (map.containsKey(key) && map[key] is! String) return false;
    }
    for (final key in <String>['seconds', 'atMs']) {
      if (map.containsKey(key) && map[key] is! int) return false;
    }
    return true;
  }

  static List<String>? _stringList(Object? value) {
    if (value is! List) return null;
    final result = <String>[];
    for (final item in value) {
      if (item is! String) return null;
      result.add(item);
    }
    return result;
  }

  static bool _validHistoryJson(String value) {
    try {
      final rows = jsonDecode(value);
      if (rows is! List) return false;
      return rows.every((row) {
        if (row is! Map || row.keys.any((key) => key is! String)) return false;
        final item = Map<String, Object?>.from(row);
        if (item['id'] is! String || (item['id'] as String).isEmpty) {
          return false;
        }
        for (final key in <String>['src', 'rid', 'title', 'artist', 'cover']) {
          if (item.containsKey(key) && item[key] is! String) return false;
        }
        for (final key in <String>['total', 'ep', 'at']) {
          if (item.containsKey(key) && item[key] is! int) return false;
        }
        return HistoryEntry.fromJson(item) != null;
      });
    } on FormatException {
      return false;
    }
  }

  static bool _validResumeJson(String value) {
    try {
      final data = jsonDecode(value);
      if (data is! Map || data.keys.any((key) => key is! String)) return false;
      for (final entry in data.entries) {
        final item = entry.value;
        if (entry.key.isEmpty ||
            item is! Map ||
            item.keys.any((key) => key is! String) ||
            item['ep'] is! int ||
            item['pos'] is! int ||
            item['at'] is! int) {
          return false;
        }
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  static bool _validScriptsJson(String value) {
    try {
      final data = jsonDecode(value);
      if (data is! List) return false;
      for (final row in data) {
        if (row is! Map || row.keys.any((key) => key is! String)) return false;
        final item = Map<String, Object?>.from(row);
        if (item['name'] is! String || (item['name'] as String).isEmpty) {
          return false;
        }
        if (item['raw'] is! String || (item['raw'] as String).isEmpty) {
          return false;
        }
        if (item.containsKey('id') && item['id'] is! String) return false;
        if (item.containsKey('enabled') && item['enabled'] is! bool) {
          return false;
        }
        for (final key in <String>[
          'description',
          'version',
          'author',
          'homepage',
        ]) {
          if (item.containsKey(key) && item[key] is! String) return false;
        }
      }
      return LxScriptStore.decode(value).length == data.length;
    } on FormatException {
      return false;
    }
  }
}

/// 一次恢复的结果。UI 只需要一句人话，所以把三档计数分开报。
class SettingsRestore {
  const SettingsRestore({
    this.applied = 0,
    this.content = 0,
    this.skipped = 0,
    this.unknown = 0,
    this.error,
  });

  /// 成功写回的设置键数。
  final int applied;

  /// 成功写回的内容数据键数（断点 / 收藏 / 历史 / 音乐库）。
  final int content;

  /// 类型不认识/写入失败而跳过的键数。
  final int skipped;

  /// 备份里有、但不在 [SettingsBackup.keys] 里的键数（多半是更高版本写的）。
  final int unknown;

  /// 非 null 表示整段不可用。
  final String? error;

  bool get ok => error == null;

  /// 给 toast 用的一句话。没有变化时也要说清楚，否则用户不知道成功没有。
  String get message {
    if (error != null) return error!;
    if (applied == 0 && content == 0 && skipped == 0) {
      return unknown > 0 ? '备份里没有这项版本的设置' : '备份是空的';
    }
    final parts = <String>['已恢复 $applied 项设置'];
    if (content > 0) parts.add('$content 项内容数据');
    if (skipped > 0) parts.add('跳过 $skipped 项');
    if (unknown > 0) parts.add('忽略 $unknown 项未知设置');
    return parts.join(' · ');
  }
}
