import 'dart:math' as math;

import 'music_lyrics.dart';

/// TTML 逐字歌词解析（Apple Music 的官方歌词格式，AMLL / Lunabeat 都是它）。
///
/// 为什么值得单独一层：LRC 只有「整行什么时候亮」，TTML 每个字都有
/// begin/end。拿到它，当前行才能按真实演唱速度一个字一个字扫过去，而不是
/// 我们自己拿行时长除字数去猜。
///
/// 只解析我们真正会用到的部分，不做通用 XML 实现（不引入依赖）：
/// * <p begin="17.184" end="21.260" ttm:agent="v1">  —— 一行（`v1`/`v2` 是对唱声部）
/// * <span begin="17.184" end="17.360">我</span> —— 一个字 / 一个词
/// * ttm:role="x-translation" 的段落是译文，挂到时间最接近的那一行
/// * ttm:role="x-bg" 是背景和声：内嵌在主行 span 里的、以及单独成段的两种写法
///   都收，挂在主行的 [LyricLine.bgLines] 上（画在主行下方的小字里，不跟主行
///   抢同一行高度之外的位置）
///
/// 时间写法兼容 17.184（秒）、0:17.184、00:00:17.184、17184ms。
class LyricTtml {
  LyricTtml._();

  static final RegExp _pBlock = RegExp(r'<p\b([^>]*)>(.*?)</p>', dotAll: true);

  static final RegExp _spanBlock = RegExp(
    r'<span\b([^>]*)>(.*?)</span>',
    dotAll: true,
  );

  /// 任意一个 span 的开/闭标记，给「数嵌套层级、找配对闭合」用。
  static final RegExp _spanTag = RegExp(r'<span\b[^>]*>|</span>');

  static final RegExp _tag = RegExp(r'<[^>]*>');

  static final RegExp _numericEntity = RegExp(r'&#(x?)([0-9a-fA-F]+);');

  /// 单字没有给 end 时的兜底时长。
  static const int fallbackWordMs = 200;

  /// 译文与正文配对的容差：TTML 的译文行一般与正文同一起点。
  static const int translationToleranceMs = 1000;

  /// 这份文本看起来是不是 TTML（防止把 HTML 错误页当歌词解析）。
  static bool looksLikeTtml(String? raw) {
    if (raw == null) return false;
    final t = raw.trimLeft();
    return t.startsWith('<tt') || t.contains('<tt ');
  }

  /// 解析成 Lrc。解析不出任何带时间的行时返回 Lrc.empty。
  static Lrc parse(String? raw) {
    if (raw == null) return Lrc.empty;
    final text = raw.trim();
    if (text.isEmpty || !looksLikeTtml(text)) return Lrc.empty;

    final lines = <LyricLine>[];
    // 每条主行的演唱终点（<p> 的 end，缺失时取字尾）：独立成段的和声按它判断
    // 「落在哪一行的演唱时间窗里」。
    final lineEnds = <Duration>[];
    final translations = <_TimedText>[];
    final looseBg = <LyricLine>[];

    for (final m in _pBlock.allMatches(text)) {
      final attrs = m.group(1) ?? '';
      final inner = m.group(2) ?? '';
      final role = _attr(attrs, 'ttm:role') ?? '';
      final begin = _seconds(_attr(attrs, 'begin'));
      final agent = _attr(attrs, 'ttm:agent');

      // 独立成段的背景和声：先收着，等所有主行都出来再按时间挂上去。
      // （过去这里直接 continue 丢掉 —— 和声是「同一句的叠唱」，扔了就是残缺。）
      if (role == 'x-bg') {
        final bg = _bgLine(inner, attrs, lineBegin: begin, agent: agent);
        if (bg != null) looseBg.add(bg);
        continue;
      }

      if (role == 'x-translation') {
        final words = _words(inner, lineBegin: begin);
        final lineText = words.isEmpty ? _plain(inner) : _textOf(words);
        final at = begin ?? (words.isEmpty ? null : words.first.at);
        if (at != null && lineText.isNotEmpty) {
          translations.add(_TimedText(at: at, text: lineText));
        }
        continue;
      }

      // 主行里内嵌的和声块（Apple Music 的常见写法）：
      //   <p ttm:agent="v1"><span>主唱词</span><span ttm:role="x-bg">…</span></p>
      // 先把它们整块抠出来，正文从此不含和声文字（否则屏幕上会两层字叠在一起）。
      final bgBlocks = _bgBlocks(inner);
      var body = inner;
      if (bgBlocks.isNotEmpty) {
        final kept = StringBuffer();
        var cursor = 0;
        for (final b in bgBlocks) {
          kept.write(inner.substring(cursor, b.start));
          cursor = b.end;
        }
        kept.write(inner.substring(cursor));
        body = kept.toString();
      }

      final words = _words(body, lineBegin: begin);
      final lineText = words.isEmpty ? _plain(body) : _textOf(words);
      if (lineText.isEmpty) continue; // 间奏的空段落
      final at = begin ?? (words.isEmpty ? null : words.first.at);
      if (at == null) continue; // 没有时间就不是同步歌词

      final glyphs = words.isEmpty
          ? const <LyricGlyph>[]
          : LyricParser.glyphsOf(words);
      final bgLines = <LyricLine>[];
      for (final b in bgBlocks) {
        final bg = _bgLine(
          b.inner,
          b.attrs,
          lineBegin: b.begin ?? begin,
          agent: agent,
        );
        // 正文里本来就重复写了一遍的和声不再挂第二份。
        if (bg == null || bg.text == lineText) continue;
        bgLines.add(bg);
      }
      lines.add(
        LyricLine(
          at: at,
          text: lineText,
          words: words,
          // 词 → 字：TTML 给的是词级（有时一整句一个 span），均分到字才会
          // 匀速扫光，跟 yrc 那套一致。
          glyphs: glyphs,
          agent: agent,
          bgLines: bgLines,
        ),
      );
      lineEnds.add(_lineEnd(attrs, words, at));
    }

    if (lines.isEmpty) return Lrc.empty;
    final attached = _attachBgLines(lines, lineEnds, looseBg);
    return Lrc.fromLines(_attachTranslations(attached, translations));
  }

  /// 主行的演唱终点：`<p end>` 有就用它，否则取最后一个字的终点。
  static Duration _lineEnd(String attrs, List<LyricWord> words, Duration at) {
    final end = _seconds(_attr(attrs, 'end'));
    if (end != null && end > at) return end;
    if (words.isNotEmpty && words.last.end > at) return words.last.end;
    return at;
  }

  /// 把和声行挂到对应主行上。配不上就丢掉 —— 宁缺毋滥。
  ///
  /// 判定顺序（对应 TTML 里两种常见排法）：
  /// 1. `begin` 落在某条主行的 `at..end` 演唱时间窗内 → 就是它；
  /// 2. 否则取起点最近的主行，差值 ≤ [_tolerance] 也收（和声常常比主行晚
  ///    几十毫秒开口）；
  /// 3. 都够不上 = 孤立段落（前奏里单独一句和声、或文件本身就是错位的），
  ///    丢掉，免得它把别的句子顶出画面。
  static List<LyricLine> _attachBgLines(
    List<LyricLine> lines,
    List<Duration> lineEnds,
    List<LyricLine> loose,
  ) {
    if (loose.isEmpty) return lines;
    final buckets = List<List<LyricLine>>.generate(lines.length, (_) => []);
    for (final bg in loose) {
      final at = bg.at;
      var pick = -1;
      // 起点不晚于和声的最后一条主行：和声总是跟在它那一句里唱。
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].at <= at) pick = i;
      }
      if (pick >= 0) {
        final start = lines[pick].at;
        final end = lineEnds[pick];
        final inside = at <= end || at - start <= _tolerance;
        if (!inside) {
          // 落在两条主行之间的缝里：贴到下一行（差得不多时）。
          final next = pick + 1;
          if (next < lines.length && lines[next].at - at <= _tolerance) {
            pick = next;
          } else {
            pick = -1;
          }
        }
      } else {
        pick = lines.first.at - at <= _tolerance ? 0 : -1;
      }
      if (pick < 0) continue;
      buckets[pick].add(bg);
    }
    final out = <LyricLine>[];
    for (var i = 0; i < lines.length; i++) {
      final extra = buckets[i];
      if (extra.isEmpty) {
        out.add(lines[i]);
        continue;
      }
      extra.sort((a, b) => a.at.compareTo(b.at));
      out.add(lines[i].withBgLines(<LyricLine>[...lines[i].bgLines, ...extra]));
    }
    return out;
  }

  /// 和声与主行起点之间允许的容差（比译文的宽一点：和声常常晚半拍进）。
  static const Duration _tolerance = Duration(milliseconds: 1000);

  /// 一条和声行（内嵌 / 独立成段都用它）。
  static LyricLine? _bgLine(
    String inner,
    String attrs, {
    Duration? lineBegin,
    String? agent,
  }) {
    // 和声块**自己**的 begin 优先；内嵌块通常只有里面的字带时间，那就用第一个
    // 字的起点 —— 和声往往比主行晚半拍进，拿主行的起点会让它提前亮。
    final ownBegin = _seconds(_attr(attrs, 'begin'));
    final words = _words(inner, lineBegin: ownBegin ?? lineBegin);
    final raw = words.isEmpty ? _plain(inner) : _textOf(words);
    // 外层括号由界面统一补齐，这里先剥掉文件里自带的那一层（有些文件写成
    // 「（和声）」、甚至套两层），否则屏幕上会出现「((和声))」。
    final text = _trimParens(raw);
    if (text.isEmpty) return null;
    final at = ownBegin ?? (words.isEmpty ? lineBegin : words.first.at);
    if (at == null) return null;
    return LyricLine(
      at: at,
      text: text,
      words: words,
      glyphs: words.isEmpty
          ? const <LyricGlyph>[]
          : LyricParser.glyphsOf(words),
      agent: agent,
    );
  }

  /// 剥掉整串被括号包住的文字：`(和声)` / `（和声）` / `((和声))` → `和声`。
  static String _trimParens(String s) {
    var runes = s.trim().runes.toList();
    while (runes.length >= 2) {
      final open = runes.first;
      final close = runes.last;
      final wrapped =
          (open == 0x28 && close == 0x29) || // ( )
          (open == 0xFF08 && close == 0xFF09) || // （ ）
          (open == 0x5B && close == 0x5D); // [ ]
      if (!wrapped) break;
      runes = String.fromCharCodes(runes.sublist(1, runes.length - 1))
          .trim()
          .runes
          .toList();
    }
    return String.fromCharCodes(runes).trim();
  }

  /// 抠出主行里所有 `ttm:role="x-bg"` 的 span 块（含嵌套写法）。
  static List<_SpanBlock> _bgBlocks(String inner) {
    final out = <_SpanBlock>[];
    var consumed = 0;
    for (final open in _spanTag.allMatches(inner)) {
      if (open.start < consumed) continue; // 已经包含在上一个和声块里了
      final token = open.group(0)!;
      if (token.startsWith('</')) continue;
      final attrs = token.substring(5, token.length - 1).trim();
      if (_attr(attrs, 'ttm:role') != 'x-bg') continue;
      final close = _matchingSpanEnd(inner, open.end);
      if (close == null) continue; // 没闭合：当作没有，别吞掉后面的正文
      consumed = close + 7; // '</span>'.length
      out.add(
        _SpanBlock(
          start: open.start,
          end: consumed,
          attrs: attrs,
          inner: inner.substring(open.end, close),
          begin: _seconds(_attr(attrs, 'begin')),
        ),
      );
    }
    return out;
  }

  /// 从 [from] 往后找和开标签配对的 `</span>`（按嵌套层级数，不是取第一个）。
  static int? _matchingSpanEnd(String s, int from) {
    var depth = 1;
    for (final m in _spanTag.allMatches(s, from)) {
      if (m.group(0)!.startsWith('</')) {
        depth -= 1;
        if (depth == 0) return m.start;
      } else {
        depth += 1;
      }
    }
    return null;
  }

  /// 把 span 拆成词块。span 里的文字是标记之后那块，跟 yrc 一样。
  static List<LyricWord> _words(String inner, {Duration? lineBegin}) {
    final out = <LyricWord>[];
    for (final s in _spanBlock.allMatches(inner)) {
      final attrs = s.group(1) ?? '';
      final text = _plain(s.group(2) ?? '');
      if (text.isEmpty) continue;
      final at = _seconds(_attr(attrs, 'begin')) ?? lineBegin;
      if (at == null) continue;
      final end = _seconds(_attr(attrs, 'end'));
      var dur = end == null ? Duration.zero : end - at;
      if (dur <= Duration.zero) {
        // 有的文件只给 begin，或 end == begin：按字数给个最短时长，免得
        // 后面的字全挤在同一刻、上色变成一次性全亮。
        dur = Duration(
          milliseconds: math.max(fallbackWordMs, text.runes.length * 120),
        );
      }
      out.add(LyricWord(text: text, at: at, dur: dur));
    }
    return out;
  }

  static String _textOf(List<LyricWord> words) =>
      words.map((w) => w.text).join().trim();

  /// 译文挂到起点最近、且在容差内的正文行上；配不上就丢掉（宁缺毋滥）。
  static List<LyricLine> _attachTranslations(
    List<LyricLine> lines,
    List<_TimedText> translations,
  ) {
    if (translations.isEmpty) return lines;
    final out = <LyricLine>[];
    for (final line in lines) {
      _TimedText? best;
      var bestGap = 1 << 30;
      for (final t in translations) {
        final gap = (t.at.inMilliseconds - line.at.inMilliseconds).abs();
        if (gap < bestGap) {
          bestGap = gap;
          best = t;
        }
      }
      final use = (best != null && bestGap <= translationToleranceMs)
          ? best.text
          : null;
      out.add(use == null ? line : line.withTranslation(use));
    }
    return out;
  }

  /// 取一个属性值。属性名里可能带冒号（ttm:role），按字面拼正则。
  static String? _attr(String attrs, String name) {
    final escaped = RegExp.escape(name);
    final dq = RegExp('(?:^|\\s)$escaped\\s*=\\s*"([^"]*)"').firstMatch(attrs);
    if (dq != null) return dq.group(1);
    // 单引号写法（少数生成器会这么写）
    final single = RegExp("(?:^|\\s)$escaped\\s*=\\s*'([^']*)'")
        .firstMatch(attrs);
    return single?.group(1);
  }

  /// 时间字符串 → Duration。支持 17.184 / 0:17.184 / 00:00:17.184 /
  /// 17184ms / 17.184s。
  static Duration? _seconds(String? raw) {
    if (raw == null) return null;
    var v = raw.trim().toLowerCase();
    if (v.isEmpty) return null;
    if (v.endsWith('ms')) {
      final n = int.tryParse(v.substring(0, v.length - 2).trim());
      return n == null ? null : Duration(milliseconds: n);
    }
    if (v.endsWith('s')) v = v.substring(0, v.length - 1).trim();
    var total = 0.0;
    for (final part in v.split(':')) {
      final d = double.tryParse(part.trim());
      if (d == null) return null;
      total = total * 60 + d;
    }
    return Duration(milliseconds: (total * 1000).round());
  }

  /// 去标签 + 解实体 + 收紧空白。
  static String _plain(String html) {
    final noTags = html.replaceAll(_tag, '');
    final decoded = _decodeEntities(noTags);
    return decoded.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _decodeEntities(String s) {
    var out = s
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&');
    out = out.replaceAllMapped(_numericEntity, (m) {
      final hex = m.group(1) == 'x';
      final code = int.tryParse(m.group(2)!, radix: hex ? 16 : 10);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return out;
  }
}

class _TimedText {
  const _TimedText({required this.at, required this.text});

  final Duration at;
  final String text;
}

/// 主行里抠出来的一个内嵌和声块（`<span ttm:role="x-bg">…</span>`）。
class _SpanBlock {
  const _SpanBlock({
    required this.start,
    required this.end,
    required this.attrs,
    required this.inner,
    required this.begin,
  });

  /// 整块（含开闭标签）在正文里的范围，抠掉时按它切片。
  final int start;
  final int end;
  final String attrs;
  final String inner;
  final Duration? begin;
}
