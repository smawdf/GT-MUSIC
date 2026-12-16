/// 歌曲搜索结果的「原唱优先 / 热度最高优先」排序。
///
/// 纯函数、不依赖网络与 Flutter：既可给搜索页 `rows()` 整表重排，
/// 也可给「最佳结果」卡挑一张。所有分数都是启发式，目的是让官方录音压住
/// 翻唱 / DJ / 伴奏 / 现场等衍生版本，而不是替平台断言哪首是真的原唱。
library;

import 'music_search_rows.dart';

/// 强衍生（翻唱 / DJ / 伴奏 / 变调 / 乐器版 …）惩罚。
const double _kStrongDerivativePenalty = -480;
/// 现场 / 演唱会的中度惩罚。
const double _kLivePenalty = -180;
/// 平台显式翻唱惩罚。
const double _kExplicitCoverPenalty = -420;
/// 平台显式原唱奖励。
const double _kExplicitOriginalBonus = 30;

const List<String> _kStrongTerms = <String>[
  '伴奏', '纯音乐', 'instrumental', 'off vocal', 'karaoke', 'ktv',
  '消音', '跟唱', '铃声', '高潮版', '剪辑', '串烧', '合集', 'dj', 'cover',
  'remix', '翻唱', '翻自', '原唱:', '原唱：', '0.8x', '0.9x', '1.2x',
  '降调', '升调', '加速版', '变速', '慢摇', '越鼓', '烟嗓',
  '女声版', '男声版', '童声版', '戏腔版', '国风版', '吉他版',
  '钢琴版', '弹唱', '清唱', '唢呐', '口哨', '八音盒', '尤克里里',
  '二胡', '古筝', '笛子', '萨克斯', '小提琴', '大提琴', '架子鼓',
  '教学', '试听', 'demo',
];
const List<String> _kLiveTerms = <String>[
  'live', '现场', '演唱会', '音乐节', '晚会', '春晚', '巡演',
];
const List<String> _kLiveQueryTerms = <String>[
  'live', '现场', '演唱会', '音乐节', 'acoustic', 'unplugged',
];

/// 去掉标题末尾的 `(...)` / `（...）` / `[...]` / `【...】` 注释。
String stripTitleSuffix(String title) {
  var t = title.trim();
  final re = RegExp(r'\s*(?:\([^()]*\)|（[^（）]*）|\[[^\[\]]*\]|【[^【】]*】)\s*$');
  var previous = '';
  while (t != previous) {
    previous = t;
    t = t.replaceFirst(re, '').trim();
  }
  return t;
}

/// 归一化：小写 + 合并空白 / 常见分隔符。
String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[_\-—·/\\|]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 跨源共识键：核心标题 | 主歌手。
String canonicalSongKey(MusicSearchRow row) {
  final title = _norm(stripTitleSuffix(row.title));
  final artistRaw = row.song?.artist ?? row.subtitle.split(' · ').first;
  final artist = _norm(artistRaw).split(' / ').first.trim();
  return '$title|$artist';
}

String _metaText(MusicSearchRow row) => _norm(<String>[
      row.title,
      row.versionNote,
      row.song?.album ?? '',
      row.song?.artist ?? row.subtitle,
    ].join(' '));

bool _containsWord(String text, String word) {
  if (word.contains(RegExp(r'^\w'))) {
    return RegExp('(?:^|[^a-z0-9])${RegExp.escape(word)}(?![a-z0-9])')
        .hasMatch(text);
  }
  return text.contains(word);
}

bool _isStrongDerivative(String meta, String query) {
  for (final term in _kStrongTerms) {
    if (query.contains(term)) continue;
    if (term == 'dj' || term == 'cover') {
      if (_containsWord(meta, term)) return true;
    } else if (meta.contains(term)) {
      return true;
    }
  }
  // dj 的中文常见组合词（用户搜 "dj" 时不罚）。
  if (!query.contains('dj')) {
    for (final term in const <String>['dj版', 'dj舞曲', 'dj慢摇', 'dj加速']) {
      if (meta.contains(term)) return true;
    }
  }
  return false;
}

bool _isLive(String meta, String query) {
  for (final term in _kLiveQueryTerms) {
    if (query.contains(term)) return false;
  }
  for (final term in _kLiveTerms) {
    if (term == 'live') {
      if (_containsWord(meta, 'live')) return true;
    } else if (meta.contains(term)) {
      return true;
    }
  }
  return false;
}

/// 跨源共识：同一首歌在多少个不同平台的前 N 条里出现过。
///
/// 无命中查询（「找不着」）不算共识，避免把旧列表顺序搅乱。
bool _hasTextRelevance(Iterable<MusicSearchRow> rows, String lower) {
  if (lower.isEmpty) return false;
  final tokens = lower.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  for (final row in rows) {
    final title = _norm(stripTitleSuffix(row.title));
    final artist = _norm(row.song?.artist ?? row.subtitle);
    if (title.contains(lower) || artist.contains(lower)) return true;
    if (tokens.length >= 2 &&
        tokens.every((t) => title.contains(t) || artist.contains(t))) {
      return true;
    }
  }
  return false;
}

Map<String, int> _consensusOf(Iterable<MusicSearchRow> rows) {
  final byKey = <String, Set<MusicSearchSource>>{};
  for (final row in rows) {
    if (row.kind != MusicSearchKind.song) continue;
    if (row.platformRank != null && row.platformRank! >= 10) continue;
    final meta = _metaText(row);
    // 衍生版本不算共识——否则 DJ / 伴奏版跨源满天飞会把原唱压下去。
    if (_isStrongDerivative(meta, '')) continue;
    if (row.isOriginal == false) continue;
    (byKey[canonicalSongKey(row)] ??= <MusicSearchSource>{}).add(row.source);
  }
  return <String, int>{
    for (final e in byKey.entries) e.key: e.value.length,
  };
}

/// 给一行歌曲打分。分数越高越像「用户想找的原唱 / 最热版本」。
double scoreSongSearchRow(
  MusicSearchRow row,
  String query, {
  Map<String, int> consensusCounts = const <String, int>{},
  List<MusicSearchSource> preferredSources = const <MusicSearchSource>[],
}) {
  final lower = _norm(query);
  final titleLower = _norm(row.title);
  final coreLower = _norm(stripTitleSuffix(row.title));
  final artistRaw = row.song?.artist ?? row.subtitle.split(' · ').first;
  final artistLower = _norm(artistRaw);
  final meta = _metaText(row);
  var score = 0.0;

  // 1. 版本类型：用户没主动找衍生版时才罚。
  final strong = _isStrongDerivative(meta, lower);
  final strongPenalty = strong ? _kStrongDerivativePenalty : 0.0;
  final explicitCoverPenalty = (row.isOriginal == false &&
          !lower.contains('翻唱') &&
          !lower.contains('cover'))
      ? _kExplicitCoverPenalty
      : 0.0;
  // 不再叠加：同一首翻唱/DJ 只吃一次重罚。
  final derivativePenalty =
      strongPenalty < explicitCoverPenalty ? strongPenalty : explicitCoverPenalty;
  score += derivativePenalty;
  // 现场惩罚只在没有衍生重罚时才叠；cover + live 不三连罚。
  if (derivativePenalty == 0 && _isLive(meta, lower)) score += _kLivePenalty;
  if (row.isOriginal == true) {
    score += _kExplicitOriginalBonus;
  }

  // 2. 跨源共识。
  if (!strong && row.isOriginal != false) {
    final k = consensusCounts[canonicalSongKey(row)] ?? 0;
    if (k >= 2) score += (k - 1) * 140 > 420 ? 420.0 : ((k - 1) * 140).toDouble();
  }

  // 3. 文本相关性。
  if (titleLower == lower) {
    score += 1000;
  } else if (coreLower == lower && coreLower.isNotEmpty && coreLower != titleLower) {
    // 括号注释后缀的核心命中；但「歌手名 (别的歌)」这种拼盘 spam 按旧口径压 -200。
    final spam = artistLower.contains(lower) &&
        (titleLower.startsWith('$lower ') ||
            titleLower.startsWith('$lower(') ||
            titleLower.startsWith('$lower（') ||
            titleLower.startsWith('$lower-'));
    score += spam ? -200 : 920;
  } else if (titleLower.startsWith(lower) && lower.isNotEmpty) {
    final spam = artistLower.contains(lower) &&
        (titleLower.startsWith('$lower ') ||
            titleLower.startsWith('$lower(') ||
            titleLower.startsWith('$lower（') ||
            titleLower.startsWith('$lower-'));
    score += spam ? -200 : 500;
  } else if (lower.isNotEmpty && titleLower.contains(lower)) {
    score += 260;
  }
  if (artistLower == lower && lower.isNotEmpty) {
    score += 320;
  } else if (lower.isNotEmpty && artistLower.contains(lower)) {
    score += 220;
  }
  // 多 token 组合查询（如 "周杰伦 晴天" / "晴天 周杰伦" 或 "晴天 Live" / "晴天 伴奏"）。
  final tokens = lower.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  if (tokens.length >= 2) {
    final versionLower = _norm(row.versionNote);
    final albumLower = _norm(row.song?.album ?? '');
    final matchesTitleArtist =
        tokens.every((t) => titleLower.contains(t) || artistLower.contains(t)) &&
        tokens.any((t) => titleLower.contains(t)) &&
        tokens.any((t) => artistLower.contains(t));
    final matchesWithVersion = !matchesTitleArtist &&
        tokens.every(
          (t) =>
              titleLower.contains(t) ||
              artistLower.contains(t) ||
              versionLower.contains(t) ||
              albumLower.contains(t),
        ) &&
        tokens.any((t) => titleLower.contains(t)) &&
        tokens.any(
          (t) =>
              (versionLower.isNotEmpty && versionLower.contains(t)) ||
              (albumLower.isNotEmpty && albumLower.contains(t)) ||
              (titleLower != coreLower && !coreLower.contains(t) && titleLower.contains(t)),
        );
    if (matchesTitleArtist || matchesWithVersion) {
      score += 900;
    }
  }

  // 4. 平台排名与热度。没有平台排名时不动，保证手工 fixture 的平局口径。
  if (row.platformRank != null) {
    final v = 220 - row.platformRank! * 18;
    score += v > 0 ? v : 0;
  }
  // 热度以 50 为中性锚点，避免「没热度字段」的平台被有字段的平台碾压。
  if (row.popularity != null) {
    score += (row.popularity!.clamp(0, 100) - 50) * 1.6;
  }

  // 6. 首页偏好平台顺序（仅「全部」时传入，至少两家才有意义）。
  // 阶梯奖励只用于同档原唱之间的平局决胜：顶格 +240 能压过网易云的
  // (+80 热度 +30 显式原唱)，但盖不过翻唱 -480 或 rank>=10 的冷门歌。
  if (preferredSources.length >= 2) {
    final idx = preferredSources.indexOf(row.source);
    final bonus = switch (idx) {
      0 => 240.0,
      1 => 120.0,
      2 => 60.0,
      3 => 20.0,
      _ => 0.0,
    };
    score += bonus;
  }

  // 5. 质量 / 元数据小分。
  final quality = row.quality.toLowerCase();
  if (quality.contains('母带') || quality.contains('全景声')) {
    score += 60;
  } else if (quality.contains('hi-res') || quality.contains('24bit')) {
    score += 50;
  } else if (quality.contains('无损')) {
    score += 40;
  } else if (quality.contains('320k')) {
    score += 20;
  } else if (quality.contains('128k')) {
    score += 5;
  }
  if (row.cover.trim().isNotEmpty) score += 15;
  final album = (row.song?.album ?? '').trim();
  if (album.isNotEmpty &&
      !<String>['翻唱', '合集', '串烧', '热歌', 'dj'].any(album.toLowerCase().contains)) {
    score += 25;
  }
  return score;
}

/// 稳定排序：分数严格大于才交换，平局保留原顺序。
List<MusicSearchRow> rankSongSearchRows(
  List<MusicSearchRow> rows,
  String query,
  {List<MusicSearchSource> preferredSources = const <MusicSearchSource>[],
  }) {
  final lower = _norm(query);
  final consensus = _hasTextRelevance(rows, lower)
      ? _consensusOf(rows)
      : const <String, int>{};
  final indexed = <({MusicSearchRow row, int index, double score})>[];
  for (var i = 0; i < rows.length; i++) {
    indexed.add((
      row: rows[i],
      index: i,
      score: scoreSongSearchRow(
        rows[i],
        query,
        consensusCounts: consensus,
        preferredSources: preferredSources,
      ),
    ));
  }
  indexed.sort((a, b) {
    final cmp = b.score.compareTo(a.score);
    return cmp != 0 ? cmp : a.index.compareTo(b.index);
  });
  return <MusicSearchRow>[for (final e in indexed) e.row];
}

/// 最佳结果：空词 / 少于两首歌时不抬卡；严格 `>` 保留首个平局。
MusicSearchRow? pickBestSongSearchRow(
  List<MusicSearchRow> rows,
  String query,
  {List<MusicSearchSource> preferredSources = const <MusicSearchSource>[],
  }) {
  if (query.trim().isEmpty || rows.length < 2) return null;
  final songs = <MusicSearchRow>[
    for (final row in rows)
      if (row.kind == MusicSearchKind.song) row,
  ];
  if (songs.length < 2) return null;
  final lower = _norm(query.trim());
  final consensus = _hasTextRelevance(songs, lower)
      ? _consensusOf(songs)
      : const <String, int>{};
  var best = songs.first;
  var bestScore = double.negativeInfinity;
  for (final row in songs) {
    final score = scoreSongSearchRow(
      row,
      query.trim(),
      consensusCounts: consensus,
      preferredSources: preferredSources,
    );
    if (score > bestScore) {
      bestScore = score;
      best = row;
    }
  }
  return best;
}
