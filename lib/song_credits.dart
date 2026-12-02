/// 结构化「制作人员（Credits）」。
///
/// 歌词头部那几行（`作词：方文山` / `Producer: …`）是各家源站唯一稳定给到
/// 的词曲制作信息，但从来没有人把它拆成结构化的表。这一层只做纯字符串解析：
/// 扫歌词前 20 行、认出约定的角色名、按分隔符拆人名并去重。解析不出来就是空
/// 表，界面据此收起「创作与制作」分组 —— 不编造演职员。
library;

import 'music_lyrics.dart';

/// 一种角色下的一组人员，例如 `作词 / [方文山, 林夕]`。
class CreditRoleEntry {
  const CreditRoleEntry(this.role, this.names);

  final String role;
  final List<String> names;

  @override
  String toString() => '$role: ${names.join(' / ')}';

  @override
  bool operator ==(Object other) =>
      other is CreditRoleEntry &&
      other.role == role &&
      _namesEqual(other.names, names);

  @override
  int get hashCode => Object.hash(role, Object.hashAll(names));

  static bool _namesEqual(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// 一首歌在「制作人员」面板上要用的全部信息。
class SongCredits {
  const SongCredits({
    required this.title,
    required this.artist,
    required this.album,
    required this.cover,
    required this.sourceLabel,
    required this.qualityLabel,
    required this.durationSec,
    this.production = const <CreditRoleEntry>[],
  });

  final String title;
  final String artist;
  final String album;
  final String cover;
  final String sourceLabel;
  final String qualityLabel;
  final int durationSec;

  /// 词曲制作人员，按角色聚合；解析不到就是空表。
  final List<CreditRoleEntry> production;

  bool get hasProduction => production.isNotEmpty;

  /// 从歌词前 20 行抽取制作人员。
  ///
  /// 角色名规范成中文七档：作词 / 作曲 / 编曲 / 制作人 / 混音 / 母带 / 吉他 /
  /// 钢琴 / 监制 / 出品。识别中英文两种写法（含常见的 `Lyrics by:`、
  /// `Composer:`、`Producer:`），人名按 `/` `、` `,` `&` 拆开、去重、保持首次
  /// 出现的顺序。同一个角色写多行的，人名合并到同一条下。
  factory SongCredits.fromLines({
    required List<LyricLine> lines,
    required String title,
    required String artist,
    String album = '',
    String cover = '',
    String sourceLabel = '',
    String qualityLabel = '',
    int durationSec = 0,
  }) {
    final byRole = <String, List<String>>{};
    for (final line in lines.take(20)) {
      final parsed = _parseLine(line.text);
      if (parsed == null) continue;
      final (role, names) = parsed;
      final bucket = byRole.putIfAbsent(role, () => <String>[]);
      for (final name in names) {
        if (!bucket.contains(name)) bucket.add(name);
      }
    }
    // 角色顺序固定，不随歌词里出现的先后乱跳；同一角色里的人名维持发现顺序。
    final production = <CreditRoleEntry>[
      for (final role in _roleOrder)
        if (byRole[role]?.isNotEmpty == true)
          CreditRoleEntry(role, List<String>.unmodifiable(byRole[role]!)),
    ];
    return SongCredits(
      title: title,
      artist: artist,
      album: album,
      cover: cover,
      sourceLabel: sourceLabel,
      qualityLabel: qualityLabel,
      durationSec: durationSec,
      production: production,
    );
  }

  static const List<String> _roleOrder = <String>[
    '作词',
    '作曲',
    '编曲',
    '制作人',
    '混音',
    '母带',
    '吉他',
    '钢琴',
    '监制',
    '出品',
  ];

  /// 角色别名 → 规范中文角色名。写得长的放前面，避免 `作词` 抢掉 `作词人`。
  static const Map<String, String> _aliases = <String, String>{
    'lyrics by': '作词',
    'lyric by': '作词',
    'lyrics': '作词',
    'lyricist': '作词',
    '作词人': '作词',
    '填词': '作词',
    '作词': '作词',
    '词': '作词',
    'composer': '作曲',
    'composed by': '作曲',
    'music by': '作曲',
    '曲': '作曲',
    '作曲': '作曲',
    'arrangement': '编曲',
    'arranged by': '编曲',
    'arranger': '编曲',
    '编曲': '编曲',
    'producer': '制作人',
    'produced by': '制作人',
    '制作人': '制作人',
    '制片人': '制作人',
    'mixing': '混音',
    'mixed by': '混音',
    'mixer': '混音',
    '混音': '混音',
    '混音师': '混音',
    'mastering': '母带',
    'mastered by': '母带',
    '母带': '母带',
    '母带处理': '母带',
    'guitar': '吉他',
    '吉他': '吉他',
    '吉他手': '吉他',
    'piano': '钢琴',
    '钢琴': '钢琴',
    '钢琴演奏': '钢琴',
    'executive producer': '监制',
    '监制': '监制',
    '出品人': '出品',
    '出品': '出品',
  };

  /// 拆一行 `作词 : 方文山` / `Lyrics by: Vincent Fang / 林夕`。
  ///
  /// 先看 `:`（中英文冒号都认），再看中文冒号常见的空格写法；冒号左边整个当
  /// 角色名（去空白），命中别名表才算数。人名这一侧按四种分隔符拆、去空、去重。
  static (String, List<String>)? _parseLine(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    // 逐字歌词的内联标记不属于制作信息；LRC 行首时间戳要剥掉（歌词头常带）。
    text = text.replaceAll(RegExp(r'<[^>]*>'), '').trim();
    text = text.replaceAll(RegExp(r'^\s*\[\s*\d{1,3}:\d{2}(?:[.:]\d{1,3})?\s*\]\s*'), '').trim();
    if (text.isEmpty || text.startsWith('[')) return null;
    final colon = text.indexOf(RegExp(r'[:：]'));
    if (colon <= 0) return null;
    final label = text.substring(0, colon).trim().toLowerCase();
    final role = _aliases[label];
    if (role == null) return null;
    final rest = text.substring(colon + 1).trim();
    if (rest.isEmpty) return null;
    final names = <String>[];
    for (final piece in rest.split(RegExp(r'\s*[/、,，&]\s*'))) {
      final name = piece.trim();
      if (name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    if (names.isEmpty) return null;
    return (role, List<String>.unmodifiable(names));
  }
}
