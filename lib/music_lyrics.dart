import 'dart:math' as math;

/// LRC 解析：把「[mm:ss.xx] 文本」的纯文本变成可查询的时间轴。
///
/// 为什么要自己解析：源站给的就是 LRC 字符串（网易云 \`/api/song/lyric\` 的
/// \`lrc.lyric\`），播放器只认 mp3，没有任何一方替我们把时间对齐。这一层是纯
/// 字符串运算，因此能单测 —— 时间轴算错会让歌词永远慢半句，这种错在真机上
/// 只表现为「感觉不对」，靠肉眼是抓不住的。
///
/// 支持的写作方式（源站之间不统一，干脆全收）：
/// * 一行一个时间戳 \`[01:23.45] 文本\`
/// * 一行多个时间戳（副歌复用）\`[00:10.00][01:10.00] 文本\`
/// * 秒的小数位 1–3 位，或干脆没有 \`[01:23]\`
/// * 全局偏移标签 \`[offset:-500]\`（毫秒，负数表示整体提前）
/// * 逐字歌词里夹的 \`<00:01.00>\` / \`<0,300>\` 内联标记：直接剔掉，只留整行
class LyricLine {
  const LyricLine({
    required this.at,
    required this.text,
    this.translation,
    this.romaji,
    this.words = const <LyricWord>[],
    this.glyphs = const <LyricGlyph>[],
    this.agent,
    this.bgLines = const <LyricLine>[],
  });

  /// 这一行该在什么时刻亮起。
  final Duration at;

  final String text;

  /// 译文（网易云的 \`tlyric\`）。按时间戳对齐，对不上就没有 —— 宁可少一行
  /// 译文，也不把别的句子按顺序硬塞进来。
  final String? translation;

  /// 发音 / 罗马音 / 音译行（网易云的 `romalrc` / `yromalrc`，QQ 的 `roma`）。
  ///
  /// 与译文同样按时间戳对齐；对不上、为空、`//`、或与原文完全一致时留 null。
  /// 罗马音允许是拉丁字母、假名或拼音，**不按中文判断过滤** —— 外语歌的罗马音
  /// 常常就是假名/拉丁混排，只有原句本身是纯中文且音译与原句相同才丢弃。
  final String? romaji;

  /// 逐字时间轴（网易云 yrc 的 `(start,dur,0)` 词块）。整行 LRC 没有这一段，
  /// 此时为空 —— 界面按「整行高亮」画，不假装逐字。
  final List<LyricWord> words;

  /// [words] 摊平成单字：每个字带自己的起止时间，界面照着它一格格上色。
  ///
  /// 源站给的是**词**级时间（一个英文词、一个中文词组），不是字级。这里把词的
  /// 时长均分给它的字，纯粹为了让上色平滑 —— 中文词组两三个字一次全亮会像跳帧，
  /// 均分后是匀速扫过去。字级精度源站没有，也不编。
  final List<LyricGlyph> glyphs;

  /// 声部标识（TTML 的 `ttm:agent`，Apple Music 对唱写作 `v1` / `v2`）。
  ///
  /// 单人歌曲为 null —— 旧调用点（LRC / yrc / KRC）一概不传，行为与以前完全一致。
  /// 界面靠 [Lrc.hasDuet] + [Lrc.isSecondaryVocal] 决定这一句摆左还是摆右。
  final String? agent;

  /// 挂在这一行上的**背景和声**（TTML 的 `ttm:role="x-bg"`）。
  ///
  /// 和声不是独立的一句：它跟着主行走（同一个时间窗），画在主行正文下方的小字
  /// 里。每条和声行自带 `at` / `text` / `words` / `glyphs` / `translation`，
  /// 所以照样能按自己的时间戳逐字点亮。
  final List<LyricLine> bgLines;

  bool get hasWords => glyphs.isNotEmpty;

  bool get hasBg => bgLines.isNotEmpty;

  /// 这一行唱完的时刻（最后一个字的终点）。没有逐字数据时就是 [at]。
  Duration get endAt => glyphs.isEmpty ? at : glyphs.last.end;

  /// 没有逐字时间轴时，按「这一行唱多久」把字平均分片，得到一条**伪逐字**
  /// 时间轴，只给界面的扫光用。
  ///
  /// 源站（QQ / 酷狗 / lrclib）多数只给行级 LRC，词级时间根本没有；这里不写回
  /// [glyphs]，[hasWords] 仍为 false —— 数据层照实说「这不是逐字歌词」，是界面
  /// 决定「没有真逐字也按字匀速扫一遍」，两者别混。
  List<LyricGlyph> sweepGlyphs(Duration span, {int charMs = sweepCharMs}) {
    final chars = text.runes.map(String.fromCharCode).toList();
    if (chars.isEmpty || span <= Duration.zero) return const <LyricGlyph>[];
    final sweep = sweepSpan(span, charMs: charMs);
    if (sweep <= Duration.zero) return const <LyricGlyph>[];
    final slice = sweep.inMicroseconds ~/ chars.length;
    if (slice <= 0) return const <LyricGlyph>[];
    return <LyricGlyph>[
      for (var i = 0; i < chars.length; i++)
        LyricGlyph(
          ch: chars[i],
          at: at + Duration(microseconds: slice * i),
          dur: Duration(microseconds: slice),
        ),
    ];
  }

  /// 扫光时长估算：**不要**把「到下一句的间隔」当成本行的演唱时长。
  ///
  /// 间奏一插，25 个字的行会被摊到 10 秒，一个字 0.4 秒 —— 看着像卡住，
  /// 唱完了还在那里慢慢爬（AM++ 用源站给的词时长，我们行级 LRC 没有，
  /// 只能按语速估）。估出来再被真实间隔封顶，绝不越过下一句的起点。
  Duration sweepSpan(Duration available, {int charMs = sweepCharMs}) {
    if (available <= Duration.zero) return Duration.zero;
    final chars = text.runes.length;
    if (chars == 0) return Duration.zero;
    // charMs 是「每字多久」的语速估值：默认 220ms/字，界面会传这首歌实测的
    // 中位语速（见 [Lrc.sweepCharMs]）。末尾 +200ms 让最后一个字亮得住。
    final est = Duration(milliseconds: chars * charMs + 200);
    final spanned = est < available ? est : available;
    const floor = Duration(milliseconds: sweepMinMs);
    if (spanned >= floor) return spanned;
    // 间隔本身比下限还短（连着唱的短句）时按间隔走；否则至少给 floor，
    // 让一个字也能看出「亮起来」的过程，而不是瞬间跳满。
    return available < floor ? available : floor;
  }

  /// 伪逐字每字时长（ms）。
  static const int sweepCharMs = 220;

  /// 伪逐字最短扫光时长（ms）。
  static const int sweepMinMs = 700;

  /// 复制一份、只换掉给定字段。
  ///
  /// 所有字段都得原样带过去：以前 [withTranslation] 是手写重建，新增
  /// `agent` / `bgLines` 后漏一个就会让对唱声部或和声在「贴译文」这一步整段
  /// 消失（TTML 走的就是这条路），所以统一收在这里。
  LyricLine copyWith({
    Duration? at,
    String? text,
    String? translation,
    String? romaji,
    List<LyricWord>? words,
    List<LyricGlyph>? glyphs,
    String? agent,
    List<LyricLine>? bgLines,
  }) => LyricLine(
    at: at ?? this.at,
    text: text ?? this.text,
    translation: translation ?? this.translation,
    romaji: romaji ?? this.romaji,
    words: words ?? this.words,
    glyphs: glyphs ?? this.glyphs,
    agent: agent ?? this.agent,
    bgLines: bgLines ?? this.bgLines,
  );

  LyricLine withTranslation(String? t) =>
      t == null ? this : copyWith(translation: t);

  /// 挂上罗马音；null 时原样返回（不多造一个对象）。
  LyricLine withRomaji(String? r) =>
      r == null ? this : copyWith(romaji: r);

  /// 挂上和声行；空表时原样返回（不多造一个对象）。
  LyricLine withBgLines(List<LyricLine> bg) =>
      bg.isEmpty ? this : copyWith(bgLines: bg);
}

/// 一个词块的时间：yrc 的 `(start,dur,0)` 直接给出，毫秒绝对时间。
class LyricWord {
  const LyricWord({required this.text, required this.at, required this.dur});

  final String text;
  final Duration at;
  final Duration dur;

  Duration get end => at + dur;
}

/// 一个字的时间片（由词块均分而来）。
class LyricGlyph {
  const LyricGlyph({required this.ch, required this.at, required this.dur});

  final String ch;
  final Duration at;
  final Duration dur;

  Duration get end => at + dur;

  /// 这个字在 [pos] 时刻亮了百分之几（0–1）。当前行靠它做连续渐亮，
  /// 而不是走一步跳一格。
  double litAt(Duration pos) {
    if (dur <= Duration.zero) return pos >= at ? 1 : 0;
    final e = pos - at;
    if (e <= Duration.zero) return 0;
    if (e >= dur) return 1;
    return e.inMicroseconds / dur.inMicroseconds;
  }
}

/// 一整首的歌词。行按时间升序，同一时刻的多行合并成一行（\`文本 / 文本\`）：
/// 两行同时亮起时，屏幕上摆两行大字只会互相顶掉，合成一行还读得下去。
class Lrc {
  const Lrc._(this.lines);

  /// 外部解析器（TTML 等）用的入口：按时间排好、丢掉空行，不在这里做合并
  /// —— 同一时刻的重复句只有 LRC 的「一行多时间戳」写法才会出现。
  factory Lrc.fromLines(Iterable<LyricLine> lines) {
    final kept = <LyricLine>[
      for (final l in lines)
        if (l.text.trim().isNotEmpty) l,
    ]..sort((a, b) => a.at.compareTo(b.at));
    return kept.isEmpty ? empty : Lrc._(List<LyricLine>.unmodifiable(kept));
  }

  static const empty = Lrc._(<LyricLine>[]);

  final List<LyricLine> lines;

  bool get isEmpty => lines.isEmpty;
  bool get isNotEmpty => lines.isNotEmpty;

  /// 整首有没有非空译文（歌词页据此显示「译」快捷胶囊）。
  bool get hasTranslation =>
      lines.any((l) => (l.translation ?? '').trim().isNotEmpty);

  /// 整首有没有非空发音 / 罗马音（歌词页据此显示「音」快捷胶囊）。
  bool get hasRomaji => lines.any((l) => (l.romaji ?? '').trim().isNotEmpty);

  /// 这一首有没有逐字时间轴（网易云 yrc）。没有就走整行高亮 —— 界面上
  /// 「整行」与「逐字」是两种画法，得能一眼分出来。
  bool get hasWords => lines.any((l) => l.hasWords);

  /// 是不是**对唱**：整首出现两种以上不同的非空声部（`v1` 与 `v2`）。
  ///
  /// 只看主行，不看背景和声 —— 和声是同一句的叠唱，不构成第二个声部。
  /// 遇到第二种声部就提前收工（列表里常见的写法是前两句就换人）。
  bool get hasDuet {
    String? first;
    for (final line in lines) {
      final a = line.agent;
      if (a == null || a.isEmpty) continue;
      if (first == null) {
        first = a;
        continue;
      }
      if (a != first) return true;
    }
    return false;
  }

  /// 第一个出现的非空声部，也就是主声部（通常 `v1`）。
  String? get primaryAgent {
    for (final line in lines) {
      final a = line.agent;
      if (a != null && a.isNotEmpty) return a;
    }
    return null;
  }

  /// 这一行是不是对唱里的**次声部**（换人唱的那一半）。
  ///
  /// 单人歌曲恒为 false —— 没有第二个声部就谈不上主次，界面必须完全沿用用户
  /// 设置的对齐方式。
  bool isSecondaryVocal(LyricLine line) {
    if (!hasDuet) return false;
    final a = line.agent;
    if (a == null || a.isEmpty) return false;
    return a != primaryAgent;
  }

  /// 整首的「每字语速」估值（毫秒/字），供伪逐字扫光按真实节奏走。
  ///
  /// 伪逐字没有词级时间，只能估。固定 220ms/字 在慢歌上会把一行提前唱完 ——
  /// 字冲到人声前面先亮（「还没唱就已经高亮」）。这里改用**这首歌自己的节奏**：
  /// 逐行取「到下一句的间隔 ÷ 字数」，剔除间奏（>8s 的长空档）与极短片段
  /// （<0.9s），对剩下的取中位数。样本不足 3 句就回落到 [LyricLine.sweepCharMs]。
  /// 结果夹在 180–520ms：既不会快过饶舌，也不会慢到一眼看得出在爬。
  int get sweepCharMs {
    final rates = <int>[];
    for (var i = 0; i + 1 < lines.length; i++) {
      final line = lines[i];
      if (line.hasWords) continue; // 真逐字自带时间，不参与估算
      final chars = line.text.runes.length;
      if (chars < 3) continue;
      final gapMs = (lines[i + 1].at - line.at).inMilliseconds;
      if (gapMs < 900 || gapMs > 8000) continue;
      final rate = gapMs / chars;
      if (rate >= 120 && rate <= 600) rates.add(rate.round());
    }
    if (rates.length < 3) return LyricLine.sweepCharMs;
    rates.sort();
    return math.max(180, math.min(520, rates[rates.length >> 1]));
  }

  /// 当前该亮第几行；还没到第一行时返回 -1。
  ///
  /// 二分查找：歌词页每帧都要问一次，线性扫 60 行在低端机上也是白烧的电。
  int indexAt(Duration position) {
    if (lines.isEmpty) return -1;
    if (position < lines.first.at) return -1;
    var lo = 0;
    var hi = lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (lines[mid].at <= position) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// 整首平移 [d]（正数=推后，负数=提前），用给「时间轴校正」。
  ///
  /// 平移落在 [LyricLine] / [LyricWord] / [LyricGlyph] 三层上，界面那边只换
  /// `_lrc`，扫光与逐字高亮的相对关系不变。负数把时刻夹到 0：提前太多时宁可
  /// 让开头几句挤在 0，也不要出现负时间（`indexAt` 与渲染都假设从 0 起）。
  /// 行序不变，所以不用重排。
  Lrc shift(Duration d) {
    if (lines.isEmpty || d == Duration.zero) return this;
    Duration move(Duration at) {
      final next = at + d;
      return next < Duration.zero ? Duration.zero : next;
    }

    LyricLine shiftLine(LyricLine line) => LyricLine(
      at: move(line.at),
      text: line.text,
      translation: line.translation,
      romaji: line.romaji,
      words: <LyricWord>[
        for (final w in line.words)
          LyricWord(text: w.text, at: move(w.at), dur: w.dur),
      ],
      glyphs: <LyricGlyph>[
        for (final g in line.glyphs)
          LyricGlyph(ch: g.ch, at: move(g.at), dur: g.dur),
      ],
      agent: line.agent,
      // 和声行有自己的时间戳，必须跟着一起平移 —— 否则和声会比主行早/晚到。
      bgLines: <LyricLine>[for (final bg in line.bgLines) shiftLine(bg)],
    );

    return Lrc._(<LyricLine>[for (final line in lines) shiftLine(line)]);
  }

  /// 从 [index] 那一行到唱完还剩多少时间 —— 用来估算「这一行该亮多久」。
  Duration spanAt(int index) {
    if (index < 0 || index >= lines.length) return Duration.zero;
    final next = index + 1 < lines.length ? lines[index + 1].at : null;
    return next == null ? Duration.zero : next - lines[index].at;
  }
}

/// LRC 解析器。全部是静态纯函数，不碰网络也不碰 UI。
class LyricParser {
  LyricParser._();

  /// 行首的一串时间戳。分钟允许 1–3 位（长音频里出现过 \`[123:45.67]\`）。
  static final RegExp _stamp = RegExp(
    r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]',
  );

  static final RegExp _offset = RegExp(r'\[offset:\s*([+-]?\d+)\s*\]');

  /// 逐字标记：\`<00:01.00>\` 与网易云的 \`<0,300>\`（起点 ms, 时长 ms）。
  static final RegExp _inlineTag = RegExp(r'<[^>]*>');

  /// 纯音乐段落常见写法。
  static const _instrumental = '纯音乐，请欣赏';

  /// 译文是否值得显示：中文原句不摆第二行（用户明确：中文不需要第二行）；
  /// 空、`//`、与原文相同的也丢掉。日文/韩文（含假名/谚文）不算中文，照常保留译文。
  static bool _isMostlyChinese(String s) {
    if (RegExp(r'[\u3040-\u30ff\uac00-\ud7af]').hasMatch(s)) {
      return false;
    }
    final cjk = RegExp(r'[\u4e00-\u9fff]').allMatches(s).length;
    if (cjk == 0) return false;
    final latin = RegExp(r'[A-Za-z]').allMatches(s).length;
    final nonSpace = s.replaceAll(RegExp(r'\s'), '').length;
    return cjk >= latin && cjk * 2 >= nonSpace;
  }

  static String? _translationFor(String text, String? paired) {
    if (paired == null) return null;
    final t = paired.trim();
    if (t.isEmpty || t == '//' || t == text.trim()) return null;
    if (_isMostlyChinese(text)) return null;
    return paired;
  }

  /// 罗马音是否值得显示。
  ///
  /// 空、`//`、与原文完全相同的一律丢掉。与译文不同，罗马音不会被
  /// [_isMostlyChinese] 挡掉 —— 日语假名、韩文谚文、拉丁转写都算有效音译；
  /// 只有「原句本身是纯中文，音译又和原句一样」这一种重复需要过滤。
  static String? _romajiFor(String text, String? paired) {
    if (paired == null) return null;
    final t = paired.trim();
    if (t.isEmpty || t == '//' || t == text.trim()) return null;
    if (_isMostlyChinese(text) && t == text.trim()) return null;
    return paired;
  }

  /// 把 `translation` / `romaji` 两种 LRC 文本解析成按毫秒索引的时间表。
  ///
  /// [inheritOffsetMs] 是主 LRC 的 `[offset:N]`（毫秒）：译文/罗马音自己没写
  /// `[offset:]` 时，必须继承主 LRC 的偏移，否则主词整体挪了 500ms、译文还在
  /// 原时刻，配对窗口只有 80ms，整首译文/罗马音全对不上。写了自己的 offset
  /// 则以它为准（源站偶尔会给独立偏移）。
  static ({Map<int, String> table, List<int> keys}) _pairTable(
    String? raw, {
    int inheritOffsetMs = 0,
  }) {
    final text = raw ?? '';
    final hasOwnOffset = _offset.hasMatch(text);
    final effectiveOffset = hasOwnOffset ? 0 : inheritOffsetMs;
    final parsed = parseLines(text, offsetMs: effectiveOffset);
    final table = <int, String>{
      for (final entry in parsed) entry.at.inMilliseconds: entry.text,
    };
    final keys = table.keys.toList()..sort();
    return (table: table, keys: keys);
  }

  static Lrc parse(String? raw, {String? translation, String? romaji}) {
    if (raw == null) return Lrc.empty;
    final text = raw.trim();
    if (text.isEmpty) return Lrc.empty;

    final offsetMatch = _offset.firstMatch(text);
    final offsetMs = offsetMatch == null
        ? 0
        : (int.tryParse(offsetMatch.group(1)!) ?? 0);

    // 译文与罗马音都按「毫秒 → 文本」索引，配对时找最近的一行、容忍 80ms 以内：
    // 源站时间戳精度经常只到 0.01 秒（甚至和正文差个几十毫秒），硬等值比较几乎
    // 永远配不上，而放宽到「这句附近」又容易把上一句串到下一行。
    // 译文/罗马音本身没有 [offset:] 时继承主 LRC 的偏移（默认 0）。
    final trans = _pairTable(translation, inheritOffsetMs: offsetMs);
    final roma = _pairTable(romaji, inheritOffsetMs: offsetMs);

    final collected = <int, List<String>>{};
    for (final line in text.split('\n')) {
      final matches = _stamp.allMatches(line).toList();
      if (matches.isEmpty) continue;
      // 文本从最后一个时间戳之后开始 —— 中间那段可能还夹着内联逐字标记。
      var body = line.substring(matches.last.end);
      body = body.replaceAll(_inlineTag, '').trim();
      if (body.isEmpty) continue;
      if (isCreditLine(body)) continue;
      for (final m in matches) {
        final at = _toDuration(m, offsetMs);
        // 同一时刻重复出现（副歌复用同一句）时别把同一句写两遍。
        final bucket = collected.putIfAbsent(
          at.inMilliseconds,
          () => <String>[],
        );
        if (!bucket.contains(body)) bucket.add(body);
      }
    }
    if (collected.isEmpty) return Lrc.empty;

    final keys = collected.keys.toList()..sort();
    final lines = <LyricLine>[];
    for (final ms in keys) {
      final text = collected[ms]!.join(' / ');
      final paired = _nearest(trans.keys, ms, trans.table);
      final t = _translationFor(text, paired);
      final pairedRoma = _nearest(roma.keys, ms, roma.table);
      final r = _romajiFor(text, pairedRoma);
      lines.add(
        LyricLine(
          at: Duration(milliseconds: ms),
          text: text,
          translation: t,
          romaji: r,
        ),
      );
    }
    return Lrc._(lines);
  }

  /// yrc 行头：`[行起始ms,行时长ms]`，后面跟着一串 `(词起始ms,词时长ms,?)`。
  static final RegExp _yrcHead = RegExp(r'^\s*\[(\d+),(\d+)\]');

  /// yrc 词块标记。第三个数字是哨兵位（实测恒为 0），不参与计算。
  static final RegExp _yrcWord = RegExp(r'\((\d+),(\d+),(-?\d*)\)');

  /// KRC 行头：`[行起始ms,行时长ms]`（酷狗逐字）。
  static final RegExp _krcHead = RegExp(r'^\s*\[(\d+),(\d+)\]');

  /// KRC 词块标记：`<词相对偏移ms,词时长ms,哨兵>`，偏移相对行首。
  static final RegExp _krcWord = RegExp(r'<(\d+),(\d+),(-?\d*)>');

  /// 从歌词文本头部的 `[offset:N]` 提取毫秒偏移；没有时返回 0。
  static int _embeddedOffsetMs(String raw) {
    final m = _offset.firstMatch(raw);
    if (m == null) return 0;
    return int.tryParse(m.group(1)!) ?? 0;
  }

  /// 逐字歌词（酷狗 KRC，已解密后的文本）。
  ///
  /// 格式：`[1234,3000]<0,500,0>你<500,400,0>好`——词偏移相对行首，
  /// 与 yrc 的绝对毫秒不同，所以每个词要加 lineStart。
  /// 若 KRC 文本头部自带 `[offset:xxx]`，会与 [offsetMs] 叠加生效。
  static Lrc parseKrc(
    String? raw, {
    String? translation,
    String? romaji,
    int offsetMs = 0,
  }) {
    if (raw == null || raw.trim().isEmpty) return Lrc.empty;

    final totalOffset = offsetMs + _embeddedOffsetMs(raw);
    final trans = _pairTable(translation, inheritOffsetMs: totalOffset);
    final roma = _pairTable(romaji, inheritOffsetMs: totalOffset);

    final lines = <LyricLine>[];
    final seen = <int>{};
    for (final line in raw.split('\n')) {
      final head = _krcHead.firstMatch(line);
      if (head == null) continue;
      final lineStart = int.parse(head.group(1)!) + totalOffset;
      final body = line.substring(head.end);
      final marks = _krcWord.allMatches(body).toList();
      final words = <LyricWord>[];
      for (var i = 0; i < marks.length; i++) {
        final m = marks[i];
        final from = m.end;
        final to = i + 1 < marks.length ? marks[i + 1].start : body.length;
        final text = body.substring(from, to);
        if (text.isEmpty) continue;
        final wordAt = math.max(0, lineStart + int.parse(m.group(1)!));
        words.add(
          LyricWord(
            text: text,
            at: Duration(milliseconds: wordAt),
            dur: Duration(milliseconds: int.parse(m.group(2)!)),
          ),
        );
      }
      if (words.isEmpty) continue;
      if (!seen.add(lineStart)) continue;
      final text = words.map((w) => w.text).join();
      if (isCreditLine(text)) continue;
      final paired = _nearest(trans.keys, lineStart, trans.table);
      final pairedRoma = _nearest(roma.keys, lineStart, roma.table);
      lines.add(
        LyricLine(
          at: Duration(milliseconds: math.max(0, lineStart)),
          text: text,
          translation: _translationFor(text, paired),
          romaji: _romajiFor(text, pairedRoma),
          words: words,
          glyphs: glyphsOf(words),
        ),
      );
    }
    if (lines.isEmpty) return Lrc.empty;
    lines.sort((a, b) => a.at.compareTo(b.at));
    return Lrc._(lines);
  }

  /// 把 [source] 里的译文按时间戳贴到 [base] 的行上（用于「逐字来自 A、翻译来自 B」）。
  static Lrc attachTranslations(Lrc base, Lrc source) {
    final transMs = <int, String>{
      for (final line in source.lines)
        if ((line.translation ?? '').trim().isNotEmpty)
          line.at.inMilliseconds: line.translation!.trim(),
    };
    if (transMs.isEmpty) return base;
    final keys = transMs.keys.toList()..sort();
    return Lrc.fromLines(<LyricLine>[
      for (final line in base.lines)
        line.withTranslation(
          _nearest(keys, line.at.inMilliseconds, transMs),
        ),
    ]);
  }

  /// 逐字歌词（网易云 yrc）。
  ///
  /// 格式：`[23400,3210](23400,700,0)Look(24100,600,0) at ...` —— 行头给整行的
  /// 起止，每个 `(…)` **后面**的文字才属于它，所以取「标记之后到下一个标记
  /// 之前」，而不是标记之前。词时间是绝对毫秒（实测与行头同量级），不是相对
  /// 行首，所以直接取值。译文用 `ytlrc`（行级、带毫秒）就近配对。
  static Lrc parseYrc(
    String? raw, {
    String? translation,
    String? romaji,
    int offsetMs = 0,
  }) {
    if (raw == null || raw.trim().isEmpty) return Lrc.empty;

    final totalOffset = offsetMs + _embeddedOffsetMs(raw);
    final trans = _pairTable(translation, inheritOffsetMs: totalOffset);
    final roma = _pairTable(romaji, inheritOffsetMs: totalOffset);

    final lines = <LyricLine>[];
    final seen = <int>{};
    for (final line in raw.split('\n')) {
      final head = _yrcHead.firstMatch(line);
      if (head == null) continue;
      final lineStart = int.parse(head.group(1)!) + totalOffset;
      final body = line.substring(head.end);
      final marks = _yrcWord.allMatches(body).toList();
      final words = <LyricWord>[];
      for (var i = 0; i < marks.length; i++) {
        final m = marks[i];
        final from = m.end;
        final to = i + 1 < marks.length ? marks[i + 1].start : body.length;
        final text = body.substring(from, to);
        if (text.isEmpty) continue; // 空词只是停顿，别当成一个字
        final wordAt = math.max(0, int.parse(m.group(1)!) + totalOffset);
        words.add(
          LyricWord(
            text: text,
            at: Duration(milliseconds: wordAt),
            dur: Duration(milliseconds: int.parse(m.group(2)!)),
          ),
        );
      }
      if (words.isEmpty) continue;
      if (!seen.add(lineStart)) continue; // 副歌复用同一时刻，只留一条
      final text = words.map((w) => w.text).join();
      if (isCreditLine(text)) continue;
      final paired = _nearest(trans.keys, lineStart, trans.table);
      final pairedRoma = _nearest(roma.keys, lineStart, roma.table);
      lines.add(
        LyricLine(
          at: Duration(milliseconds: math.max(0, lineStart)),
          text: text,
          translation: _translationFor(text, paired),
          romaji: _romajiFor(text, pairedRoma),
          words: words,
          glyphs: glyphsOf(words),
        ),
      );
    }
    if (lines.isEmpty) return Lrc.empty;
    lines.sort((a, b) => a.at.compareTo(b.at));
    return Lrc._(lines);
  }

  /// 词 → 字：把每个词的时长按字数均分（源站只有词级精度，见 [LyricGlyph]）。
  static List<LyricGlyph> glyphsOf(List<LyricWord> words) {
    final out = <LyricGlyph>[];
    for (final w in words) {
      final chars = w.text.runes.toList(growable: false);
      if (chars.isEmpty) continue;
      final total = w.dur.inMicroseconds;
      final n = chars.length;
      final base = w.at.inMicroseconds;
      for (var i = 0; i < n; i++) {
        final from = base + total * i ~/ n;
        final to = base + total * (i + 1) ~/ n;
        out.add(
          LyricGlyph(
            ch: String.fromCharCode(chars[i]),
            at: Duration(microseconds: from),
            dur: Duration(microseconds: to - from),
          ),
        );
      }
    }
    return out;
  }

  /// 制作名单：`作词 : 张三` / `Composed by …` 这类行不是歌词。
  ///
  /// 它们通常挂在 `[00:00.000]`，比第一句唱的早十几到几十秒。留在时间轴上，
  /// 一开歌词页它就成「当前行」：扫光在走、列表停在那儿，可歌手还没开口 ——
  /// 用户读到的是「歌词和歌对不上」「没唱就动」（YG 2026-11-23）。
  ///
  /// 只在「角色词 + 冒号」开头时判：`你说作词的人很傻` 这种真歌词不能误杀。
  static final RegExp _creditZh = RegExp(
    r'^(?:作词|作曲|编曲|制作人|监制|出品人|出品|统筹|企划|混音|母带|录音|和声|'
    r'配唱|吉他|贝斯|鼓|键盘|弦乐|人声|发行|演唱|词曲|词|曲)\s*[:：]',
  );

  /// 英文名单是「Lyrics by X」这种，没有冒号。
  static final RegExp _creditEn = RegExp(
    r'^(?:lyrics?|composed?|arranged?|produced?|mixed?|written|mastered?)\s+by\b',
    caseSensitive: false,
  );

  static bool isCreditLine(String text) {
    final t = text.trim();
    // 名单可以很长（`词: A/B/C/D…` 一长串），别拿长度当判据。
    if (t.isEmpty || t.length > 120) return false;
    return _creditZh.hasMatch(t) || _creditEn.hasMatch(t);
  }

  /// 只解析时间戳与文本，不做翻译配对（配对在上面按毫秒差来一次就够）。
  static List<LyricLine> parseLines(String raw, {int offsetMs = 0}) {
    final out = <LyricLine>[];
    for (final line in raw.split('\n')) {
      final matches = _stamp.allMatches(line).toList();
      if (matches.isEmpty) continue;
      var body = line
          .substring(matches.last.end)
          .replaceAll(_inlineTag, '')
          .trim();
      if (body.isEmpty) continue;
      if (isCreditLine(body)) continue;
      for (final m in matches) {
        out.add(LyricLine(at: _toDuration(m, offsetMs), text: body));
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// 译文表里离 [ms] 最近、且相差不超过 80ms 的那一句。
  static String? _nearest(List<int> keys, int ms, Map<int, String> table) {
    if (keys.isEmpty) return null;
    var lo = 0;
    var hi = keys.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (keys[mid] < ms) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final candidates = <int>[
      keys[lo],
      if (lo > 0) keys[lo - 1],
      if (lo + 1 < keys.length) keys[lo + 1],
    ];
    candidates.sort((a, b) => (a - ms).abs().compareTo((b - ms).abs()));
    final best = candidates.first;
    if ((best - ms).abs() > 80) return null;
    return table[best];
  }

  static Duration _toDuration(RegExpMatch m, int offsetMs) {
    final min = int.parse(m.group(1)!);
    final sec = int.parse(m.group(2)!);
    final fracText = m.group(3);
    var ms = 0;
    if (fracText != null && fracText.isNotEmpty) {
      // 「5」= 0.5s、「45」= 0.45s、「456」= 0.456s
      final digits = fracText.length;
      final frac = int.parse(fracText);
      ms = digits == 1
          ? frac * 100
          : digits == 2
          ? frac * 10
          : frac;
    }
    final total = min * 60000 + sec * 1000 + ms + offsetMs;
    return Duration(milliseconds: math.max(0, total));
  }

  /// 空歌词占位：源站对没有歌词的曲子会回一句「纯音乐，请欣赏」或直接空串。
  /// 前者是「没有歌词」，不是歌词内容，界面上应当落到空态。
  static Lrc normalize(Lrc lrc) {
    if (lrc.lines.length != 1) return lrc;
    if (lrc.lines.first.text != _instrumental) return lrc;
    return Lrc.empty;
  }

  /// 判断候选歌词 [candidate] 与已确认同步的参考歌词 [reference] 是否属于同一版
  /// 时间轴（用于「用别家逐字词替换本平台行级官方词」前的防错位门控）。
  ///
  /// 过去只要 `ttml-hub` / 酷狗拿到逐字词，就会直接顶掉 QQ / 酷我 / 酷狗官方
  /// 行级词；若两者对应不同母带（前奏差 2–5 秒、Live 版、剪辑版），结果反而
  /// 整首错位。这里在参考词中均匀抽样（含首尾与中段），与候选词最近行比对
  /// 时间差：中位偏差 > 450ms 或首尾偏移过大时一律拒绝替换。
  static bool alignsInTime(Lrc candidate, Lrc reference) {
    if (candidate.isEmpty || reference.isEmpty) return false;
    final refLines = reference.lines;
    final candLines = candidate.lines;

    // 单行测试/极短片段：只校首行起点差。
    if (refLines.length < 2 || candLines.length < 2) {
      final firstGap = (candLines.first.at - refLines.first.at).inMilliseconds
          .abs();
      return firstGap <= 1200;
    }

    // 首行与末行差太多，说明前奏长度或版本裁剪不同。
    final headGap = (candLines.first.at - refLines.first.at).inMilliseconds
        .abs();
    final tailGap = (candLines.last.at - refLines.last.at).inMilliseconds.abs();
    if (headGap > 1500 || tailGap > 2500) return false;

    final sampleCount = math.min(8, refLines.length);
    final diffs = <int>[];
    for (var s = 0; s < sampleCount; s++) {
      final idx = sampleCount == 1
          ? 0
          : ((refLines.length - 1) * s / (sampleCount - 1)).round();
      final refMs = refLines[idx].at.inMilliseconds;
      var bestDiff = 1 << 30;
      for (final c in candLines) {
        final d = (c.at.inMilliseconds - refMs).abs();
        if (d < bestDiff) bestDiff = d;
      }
      diffs.add(bestDiff);
    }
    diffs.sort();
    final median = diffs[diffs.length >> 1];
    return median <= 450;
  }
}
