import 'dart:async';

import 'package:flutter/material.dart';

import '../lyric_fallback.dart';
import '../music_lyrics.dart';
import '../music_netease.dart';
import '../music_platform.dart';
import 'lyrics_view.dart' show cleanBiliTitle;
import 'marquee_text.dart';

/// 播放条第二行：正在唱的那一句歌词。
///
/// 取词链路与播放页的歌词格**同一条** —— 网易云按 id 取、其余走酷狗 / lrclib
/// 兜底（[findLyrics]），并且共用它的进程级缓存（128 条，键是
/// 歌名|歌手|时长|网易云id）。所以「播放页先开过歌词」之后这里不再打一次网络，
/// 反过来也一样；每 200ms 的进度重建只是从已解析好的 [Lrc] 里二分取行，不联网。
///
/// 只在「音乐模式 + 这条胶囊就是正在放的那一首」时由父级挂上。听书的 rid 没有
/// wy: / qq: / kg: 前缀，[MusicPlatform.fromRid] 返回 null，这里不会联网，
/// 也不会把上一首的词留在屏上。
class MiniLyricLine extends StatefulWidget {
  const MiniLyricLine({
    super.key,
    required this.rid,
    required this.title,
    required this.artist,
    required this.position,
    required this.fallback,
    required this.style,
    this.duration,
    this.offsetMs = 0,
    this.loader,
    this.chain,
  });

  /// 当前曲目的 rid；音乐平台前缀与 B 站 `bili:` 分 P 才会取词。
  final String rid;

  /// 歌名 / 歌手：兜底链拿它们去别人家查（网易云只认 id）。
  final String title;
  final String artist;

  /// 播放位置，用来选当前行。
  final Duration position;

  /// 取不到词、或还没唱到第一行时显示的那一行（歌手，或「歌手 · 第 N 回」）。
  final String fallback;

  final TextStyle style;

  /// 整首时长：同名异版靠它筛，拿不到就放宽。
  final Duration? duration;

  /// 时间轴校正（毫秒，= 全局 + 本曲）：与播放页歌词吃同一份量。
  ///
  /// 不加这一条，用户在播放页把某首歌校正了 0.5s，播放条上的那一行仍旧按
  /// 原始时间轴选句 —— 两处对不上，等于白调。
  final int offsetMs;

  /// 注入点：单测不联网（与 [LyricsPane] 同形）。
  final Future<Lrc> Function(int id)? loader;
  final List<LyricFetcher>? chain;

  @override
  State<MiniLyricLine> createState() => _MiniLyricLineState();
}

class _MiniLyricLineState extends State<MiniLyricLine> {
  /// 源站原样的词。[_lrc] 是按 [MiniLyricLine.offsetMs] 平移后的结果。
  Lrc _rawLrc = Lrc.empty;
  Lrc _lrc = Lrc.empty;

  void _applyShift() {
    _lrc = widget.offsetMs == 0
        ? _rawLrc
        : _rawLrc.shift(Duration(milliseconds: widget.offsetMs));
  }

  /// 换歌竞态：只认最后一次请求的结果。
  int _seq = 0;

  /// 「这次没连上」时的重试节奏。一首歌最多补三次，成功即清零。
  ///
  /// 播放条只在 initState 取一次词：开播那一秒网络栈往往还没热起来，
  /// 一次失败就整首停在歌手行（YG 2026-11-23：「开始唱了，歌词没动也没显示」）。
  /// 只对「没连上」重试 —— 真没收录（`failed == false`）再问同一家也是白问。
  static const List<Duration> _retryDelays = <Duration>[
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];
  Timer? _retry;
  int _retryIndex = 0;

  /// 第一次空手就松掉时长再问一次。
  ///
  /// 集表里的时长与真实音轨差十几秒的现场版 / 翻唱很常见，而兜底链是按
  /// 「歌名 + 歌手 + 时长」匹配的（±3/5 秒），时长一偏，正主那份词会被当成
  /// 别人家的版本直接剔掉 —— 表现就是整首没词。放掉时长只是放宽精度，
  /// 歌名与歌手仍在。
  bool _loose = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant MiniLyricLine old) {
    super.didUpdateWidget(old);
    final bool sameSong =
        old.rid == widget.rid &&
        old.title == widget.title &&
        old.artist == widget.artist;
    if (!sameSong) {
      // 换歌时先清干净：留着上一条的时间轴会让新歌头几帧按旧词跳行。
      _retry?.cancel();
      _retryIndex = 0;
      _loose = false;
      _rawLrc = Lrc.empty;
      _lrc = Lrc.empty;
      _load();
      return;
    }
    // 同一首歌只是拿到了真实时长：时长只是查询线索，已经取到的词不该被清掉
    // 再赌一次网络（开播瞬间集表时长换成真实时长，清空后那次重取万一失败，
    // 整首就停在歌手行）。没词才用新时长再问一次。
    if (old.duration != widget.duration && _lrc.isEmpty) _load();
    if (old.offsetMs != widget.offsetMs && _rawLrc.isNotEmpty) {
      _applyShift();
    }
    // 播放条在「还没开播」时就挂着，那次取词往往撞上冷网络。真开播时（进度
    // 从 0 走起来）再补一次，并把重试额度重置 —— 只在没词时才做。
    if (_lrc.isEmpty &&
        old.position <= Duration.zero &&
        widget.position > Duration.zero) {
      _retry?.cancel();
      _retryIndex = 0;
      _load();
    }
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final isBili = widget.rid.startsWith('bili:');
    if (MusicPlatform.fromRid(widget.rid) == null && !isBili) return;
    final id = neteaseIdOf(widget.rid);
    // 与全屏歌词一致：B 站把「【Hi-Res】《晴天》现场版」洗成「晴天」，
    // 其余音乐平台沿用原歌名；听书（kw:/qtfm:/t78:…）根本不会走到这里。
    final queryTitle = isBili ? cleanBiliTitle(widget.title) : widget.title;
    final queryArtist = isBili ? '' : widget.artist;
    // 非网易云又没有歌名线索：无从查起，直接留在歌手行。
    if (id == null && queryTitle.trim().isEmpty) return;

    LyricsFound found;
    var threw = false;
    try {
      found = await findLyrics(
        LyricQuery(
          title: queryTitle,
          artist: queryArtist,
          duration: _loose ? null : widget.duration,
          neteaseId: id,
        ),
        chain: widget.chain,
        netease: widget.loader,
      );
    } catch (_) {
      threw = true;
      found = LyricsFound.none;
    }
    if (!mounted || seq != _seq) return;
    if (!threw && found.lrc.isNotEmpty) {
      _retry?.cancel();
      _retryIndex = 0;
      _loose = false;
      if (identical(found.lrc, _rawLrc)) return;
      setState(() {
        _rawLrc = found.lrc;
        _applyShift();
      });
      return;
    }
    // 第一次空手：先松掉时长再问一次（差点被时长过滤剔掉的那类）。
    if (!_loose) {
      _loose = true;
      _scheduleRetry();
      return;
    }
    // 松过之后只剩「没连上」值得再补；「确实没收录」不反复问。留在歌手行
    // 不算错，播放条的职责不是报告网络错误。
    if (threw || found.failed) _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_retryIndex >= _retryDelays.length) return;
    _retry?.cancel();
    _retry = Timer(_retryDelays[_retryIndex++], () {
      if (!mounted) return;
      _load();
    });
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = _lrc.indexAt(widget.position);
    final raw = i >= 0 ? _lrc.lines[i].text.trim() : '';
    final line = raw.isEmpty ? widget.fallback : raw;
    // 换行时给一个新的 State：跑马灯从行首重新读，而不是从上一句的
    // 滚动位置接着跑。
    //
    // 节奏按「一句歌词只挂三到五秒」定，不能照抄标题那套默认值（3 秒起跑 +
    // 视口/13.5 的慢速 + 3 秒收尾 ≈ 一轮十秒）：那样一句唱完动画才刚起步，
    // 屏幕上永远是被裁掉后半句的静止文字（YG 2026-11-19 实拍）。
    // 400ms 起跑 + 60dp/s：普通一句滚完约 1 秒，剩下两秒能看完整的句子。
    return MarqueeText(
      key: ValueKey<String>('mini-lyric-$line'),
      text: line,
      style: widget.style,
      leading: const Duration(milliseconds: 400),
      trailing: const Duration(milliseconds: 600),
      speed: 60,
      // 一轮就够：读开头 → 滚到能看见结尾 → 停住，等下一句换掉它。
      once: true,
      // 不带走完一圈的「呼吸空隙」：那 22dp 会把本来完整的句子推出去两个字。
      // 边缘留 8dp 是「后面还有字」的余量，刚好够。
      spacing: 0,
    );
  }
}
