import 'package:flutter_test/flutter_test.dart';
import 'package:gt_listen/lyric_fallback.dart';
import 'package:gt_listen/music_lyrics.dart';

/// 固定返回一份歌词的假歌本站。
class _FixedFetcher implements LyricFetcher {
  _FixedFetcher(this.name, this.lrc);

  @override
  final String name;

  final Lrc lrc;
  int calls = 0;

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    calls += 1;
    return lrc;
  }
}

/// 慢到离谱的假站：验证「逐字慢到不该拖着行级一起等」。
class _DelayedFetcher implements LyricFetcher {
  _DelayedFetcher(this.name, this.lrc, this.delay);

  @override
  final String name;

  final Lrc lrc;
  final Duration delay;

  @override
  Future<Lrc?> fetch(LyricQuery q) async {
    await Future<void>.delayed(delay);
    return lrc;
  }
}

void main() {
  setUp(clearLyricFallbackCache);

  final lineLevel = LyricParser.parse('[00:01.00]一句话\n[00:05.00]第二句');
  final wordLevel = LyricParser.parseYrc(
    '[1000,2000](1000,500,0)逐(1500,500,0)字',
  );

  test('链上有逐字就用逐字，行级只当兜底', () async {
    final line = _FixedFetcher('kugou', lineLevel);
    final word = _FixedFetcher('lunabeat', wordLevel);
    final found = await findLyrics(
      const LyricQuery(title: '晴天', artist: '周杰伦'),
      chain: <LyricFetcher>[line, word],
    );
    expect(found.source, 'lunabeat');
    expect(found.lrc.hasWords, isTrue);
    expect(line.calls, 1, reason: '行级那家还是要问 —— 它可能更早给出结果');
  });

  test('只有行级时用第一个非空结果', () async {
    final empty = _FixedFetcher('kugou', Lrc.empty);
    final line = _FixedFetcher('lrclib', lineLevel);
    final found = await findLyrics(
      const LyricQuery(title: '晴天'),
      chain: <LyricFetcher>[empty, line],
    );
    expect(found.source, 'lrclib');
    expect(found.lrc.hasWords, isFalse);
  });

  test('先拿到逐字就不再往下问', () async {
    final word = _FixedFetcher('lunabeat', wordLevel);
    final later = _FixedFetcher('lrclib', lineLevel);
    final found = await findLyrics(
      const LyricQuery(title: '晴天'),
      chain: <LyricFetcher>[word, later],
    );
    expect(found.source, 'lunabeat');
    expect(later.calls, 0);
  });

  test('行级先到就先用，逐字慢到也不干等（upgradeWindow）', () async {
    final line = _FixedFetcher('kugou', lineLevel);
    final slowWord = _DelayedFetcher(
      'lunabeat',
      wordLevel,
      const Duration(seconds: 2),
    );
    final sw = Stopwatch()..start();
    final found = await findLyrics(
      const LyricQuery(title: '晴天', artist: '周杰伦'),
      chain: <LyricFetcher>[line, slowWord],
      upgradeWindow: const Duration(milliseconds: 200),
    );
    sw.stop();
    // 行级一到手，最多再等 200ms 就上屏，绝不等 2 秒的逐字。
    expect(found.source, 'kugou');
    expect(found.lrc.hasWords, isFalse);
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('逐字是别人的歌（时长对不上）不能顶掉行级真词', () async {
    final line = _FixedFetcher('kugou', lineLevel);
    // 别人的歌：比这一版音频长出一大截。
    final wrongSong = _FixedFetcher(
      'lunabeat',
      LyricParser.parseYrc(
        '[1000,1000](1000,500,0)逐(1500,500,0)字\n'
        '[300000,1000](300000,500,0)末(300500,500,0)句',
      ),
    );
    final found = await findLyrics(
      const LyricQuery(
        title: '晴天',
        artist: '周杰伦',
        duration: Duration(seconds: 60),
      ),
      chain: <LyricFetcher>[line, wrongSong],
    );
    expect(found.source, 'kugou', reason: '该由正确的行级词交付');
    expect(found.lrc.hasWords, isFalse);
    expect(found.isEmpty, isFalse, reason: '正确的词不能被后面的错词挤成空态');
  });

  test('唯一候选是别人的歌：宁可空态，也不摆错词', () async {
    final wrongSong = _FixedFetcher(
      'lunabeat',
      LyricParser.parseYrc(
        '[1000,1000](1000,500,0)逐(1500,500,0)字\n'
        '[300000,1000](300000,500,0)末(300500,500,0)句',
      ),
    );
    final found = await findLyrics(
      const LyricQuery(title: '晴天', duration: Duration(seconds: 60)),
      chain: <LyricFetcher>[wrongSong],
    );
    expect(found.isEmpty, isTrue);
  });

  test('网易云给了词就不再走链（它自带 yrc）', () async {
    final line = _FixedFetcher('kugou', lineLevel);
    var asked = 0;
    final found = await findLyrics(
      const LyricQuery(title: '晴天', neteaseId: 1),
      chain: <LyricFetcher>[line],
      netease: (id) async {
        asked += 1;
        return lineLevel;
      },
    );
    expect(asked, 1);
    expect(found.source, 'netease');
    expect(line.calls, 0);
  });
}
