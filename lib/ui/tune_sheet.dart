import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../music_quality.dart';
import '../music_search.dart';
import '../state.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'common.dart';
import 'ios/sheet.dart';
import 'sheet.dart';
import 'smart_failover_sheet.dart';

/// 播放页音质胶囊点开后弹的那张表：上半「换源」，下半「播放音质」。
///
/// 为什么是一张表而不是两个菜单（MeiloX 里是两张）：这个胶囊在用户心里只有
/// 一个含义 —— 「这首听得不对，换一个」。分成两张表，点错了要退出来再点另一张；
/// 合成一张，扫一眼就知道「还有别的源」与「现在只给到 320k」是同一件事的两个
/// 解法。
///
/// 表只负责「摆」与「选了哪个」：真正改状态的两件事（换 rid / 改音质偏好）留在
/// 播放页 —— 那里才有当前集、setState 和重放的时机。
Future<TunePick?> showTuneSheet({
  required BuildContext context,
  required String seed,
  required String currentRid,
  required MusicQuality wanted,
  MusicQuality? actual,

  /// false = 只摆「换源」、不摆「播放音质」（B 站这类没有档位的音轨用）。
  bool showQuality = true,

  /// 底表深浅：必须是 [MeiloSkin.sheetDark] 的结论（跟应用主题走），不是
  /// 播放页那块深色舞台的 dark。浅色主题下弹出的黑底表会跟设置页、搜索页的
  /// 白底完全不是一套 —— 这个坑在 meilo_skin.dart 的 sheetDark 注释里记过。
  bool dark = true,
  MusicSongSearch? search,

  /// 有 AppState 时，表底会多一行「智能换源设置」快捷入口。
  AppState? state,
}) async {
  // 换源目录是一次性用品：表关掉连 HttpClient 一起释放，不在页面上养连接池。
  final owned = search == null ? MusicSongSearch() : null;
  try {
    return await showModalBottomSheet<TunePick>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      isScrollControlled: true,
      useRootNavigator: false,
      builder: (ctx) => SizedBox(
        height: playerSheetHeight(ctx),
        child: SheetPlate(
          dark: dark,
          child: TuneSheetContent(
            seed: seed,
            currentRid: currentRid,
            wanted: wanted,
            actual: actual,
            showQuality: showQuality,
            dark: dark,
            search: search ?? owned!,
            state: state,
          ),
        ),
      ),
    );
  } finally {
    owned?.dispose();
  }
}

/// 用户在表上点出来的结果。
///
/// 用封闭类而不是「两个可空字段」：调用方写 switch 时漏掉一支会编译报错；
/// 可空字段那种写法里「两个都为 null」也是合法值，只能靠人记着。
sealed class TunePick {
  const TunePick();
}

/// 换成这一首（另一家平台上的同一首歌）。
final class TuneSourcePick extends TunePick {
  const TuneSourcePick(this.song);

  final MusicSong song;
}

/// 把当前平台的播放档位改成这一档。
final class TuneQualityPick extends TunePick {
  const TuneQualityPick(this.quality);

  final MusicQuality quality;
}

/// 表的正文。
class TuneSheetContent extends StatefulWidget {
  const TuneSheetContent({
    super.key,
    required this.seed,
    required this.currentRid,
    required this.wanted,
    required this.search,
    this.actual,
    this.showQuality = true,
    this.dark = true,
    this.state,
  });

  /// 预填进搜索框的「歌名 歌手」。
  final String seed;

  /// 正在播的那条的 rid —— 用来自查候选里哪一行就是现在这首。
  final String currentRid;

  /// 设置里给这个平台选的档位（勾打在它身上）。
  final MusicQuality wanted;

  /// 播放器实际解析到的那一档；还没解析出来就是 null。
  final MusicQuality? actual;

  /// false = 只摆换源，不摆音质（B 站这类没有档位）。
  final bool showQuality;

  final MusicSongSearch search;
  final bool dark;

  /// 设置页的 AppState；给 null 时不摆「智能换源设置」那一行（老测试不受影响）。
  final AppState? state;

  @override
  State<TuneSheetContent> createState() => _TuneSheetContentState();
}

class _TuneSheetContentState extends State<TuneSheetContent> {
  late final TextEditingController _kw = TextEditingController(
    text: widget.seed,
  );

  /// 正在放的那首属于哪个平台 —— 下半区（音质）的唯一主语。
  late final MusicPlatform _playing =
      MusicPlatform.fromRid(widget.currentRid) ?? MusicPlatform.netease;

  /// 搜索打在哪个平台上。与「正在放的是哪个平台」是两件事：用户可以把表当成
  /// 「去别家看看」，此时下半区的音质仍只对正在放的这首有意义。
  late MusicPlatform _platform = _playing;

  List<MusicSong> _results = const <MusicSong>[];
  bool _loading = false;
  bool _searched = false;

  /// 每一轮搜索的序号。用户在等结果时切了平台，慢的那一轮回来必须被丢掉，
  /// 否则网易云的旧结果会盖到「QQ 音乐」这一栏上（内容与标题对不上）。
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    // 打开就搜一次：表本来就是「这首不想听了，去别家看看」，再多按一下只是手续。
    unawaited(_run());
  }

  @override
  void dispose() {
    _kw.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final seq = ++_seq;
    final platform = _platform;
    final kw = _kw.text.trim();
    if (kw.isEmpty) {
      setState(() {
        _results = const <MusicSong>[];
        _searched = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _searched = true;
    });
    final got = await widget.search.search(platform, kw);
    // 迟到的一轮：平台已经换了 / 又发起新搜索 —— 结果作废，loading 也归新一轮管。
    if (!mounted || seq != _seq) return;
    setState(() {
      _results = got;
      _loading = false;
    });
  }

  void _pickPlatform(MusicPlatform p) {
    if (p == _platform) return;
    setState(() {
      _platform = p;
      _results = const <MusicSong>[];
    });
    unawaited(_run());
  }

  void _tapSource(MusicSong song) {
    HapticFeedback.selectionClick();
    // 点的就是现在这首：等于「我没事，退下吧」，别白重载一次。
    Navigator.of(context)
        .pop(song.playRid == widget.currentRid ? null : TuneSourcePick(song));
  }

  void _tapQuality(MusicQuality q) {
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(TuneQualityPick(q));
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final tracking = iosTracking(context);
    // 抽屉的深浅压到 Theme 上：IosListRow 的按压底、卡片发丝线都吃 Theme。
    return Theme(
      data: sheetTheme(dark),
      // 抽屉贴屏幕底：不套 SafeArea 的话，手势条 / 圆角屏底部会把最后一行
      // 音质档压在系统条下面，点不到。
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IosSheetGrip(dark: dark),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.showQuality ? '音质与换源' : '换源',
                    style: MeiloType.title3(tracking)
                        .copyWith(color: MeiloSkin.text(dark)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                // 软键盘弹起时把底部让出来，最后一张音质卡不会被键盘顶住。
                padding: EdgeInsets.only(
                  bottom: 12 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                children: [
                  const IosSectionHeader(
                    '换源',
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
                  ),
                  _searchCards(dark, tracking),
                  if (_searched) ...[
                    IosSectionHeader(_header()),
                    _resultCard(dark, tracking),
                  ],
                  if (widget.showQuality) ...[
                    IosSectionHeader('播放音质 · ${_playing.label}'),
                    _qualityCard(dark),
                  ],
                  if (widget.state != null) ...[
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: IosGroupedCard(
                        dark: dark,
                        children: [
                          IosListRow(
                            key: const ValueKey<String>(
                              'tune-smart-failover-entry',
                            ),
                            leading: IosGlyph(
                              AppIcons.swapVert,
                              dark: dark,
                            ),
                            title: '智能换源设置',
                            subtitle: widget.state!.smartFailover.summary(),
                            trailing: Icon(
                              AppIcons.chevronRight,
                              size: 18,
                              color: MeiloSkin.faint(dark),
                            ),
                            onTap: () => showSmartFailoverSheet(
                              context: context,
                              state: widget.state!,
                              dark: dark,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _header() {
    if (_loading) return '${_platform.label} · 正在搜';
    if (_results.isEmpty) return '${_platform.label} · 没搜到';
    return '${_platform.label} · 前 ${_results.length} 首结果';
  }

  Widget _searchCards(bool dark, double tracking) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IosGroupedCard(
            dark: dark,
            children: [
              IosListRow(
                leading: _Badge(platform: _platform, dark: dark),
                title: '音乐平台',
                subtitle: _platform.desc,
                trailing: IosPopUpButton<MusicPlatform>(
                  options: MusicPlatform.values,
                  selected: _platform,
                  labelOf: (p) => p.label,
                  onChanged: _pickPlatform,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _field(dark, tracking)),
              const SizedBox(width: 8),
              _goButton(tracking),
            ],
          ),
        ],
      ),
    );
  }

  Widget _field(bool dark, double tracking) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: MeiloSkin.segmentTrack(dark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
      ),
      child: Row(
        children: [
          Icon(AppIcons.search, size: 17, color: MeiloSkin.sub(dark)),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _kw,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _run(),
              onChanged: (_) => setState(() {}),
              cursorColor: sheetAccent(context, dark),
              style: MeiloType.body(tracking)
                  .copyWith(color: MeiloSkin.text(dark)),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '歌名 歌手',
                hintStyle: MeiloType.body(tracking)
                    .copyWith(color: MeiloSkin.faint(dark)),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (_kw.text.isNotEmpty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(_kw.clear),
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                  AppIcons.close,
                  size: 16,
                  color: MeiloSkin.faint(dark),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _goButton(double tracking) {
    // 不用 FilledButton：它自带的最小尺寸会把整行撑得比输入框高，两边对不齐。
    final accent = sheetAccent(context, widget.dark);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _loading
          ? null
          : () {
              HapticFeedback.selectionClick();
              FocusScope.of(context).unfocus();
              unawaited(_run());
            },
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: _loading ? 0.45 : 1),
          borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
        ),
        child: Text(
          '搜索',
          style: MeiloType.body(tracking).copyWith(
            // 深色主题强调色是近白色，白字会白-on-白看不清（P0）。
            color: MeiloAccent.content(accent),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _resultCard(bool dark, double tracking) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: CupertinoActivityIndicator(
            radius: 10,
            color: sheetAccent(context, dark),
          ),
        ),
      );
    }
    if (_results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
        child: Text(
          '这家没搜到这一首。换个关键词（只留歌名，或歌手换个写法）再试试。',
          style: MeiloType.footnote(tracking)
              .copyWith(color: MeiloSkin.sub(dark), height: 1.45),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IosGroupedCard(
        dark: dark,
        children: [
          for (final song in _results)
            IosListRow(
              // 换源候选也是「歌」，行首给封面，别再用平台首字徽章。
              leading: CoverArt(
                url: song.cover,
                size: 40,
                radius: MeiloSkin.radiusRowCover,
              ),
              title: song.name,
              subtitle: _line(song),
              titleMaxLines: 1,
              // 勾是「就是它」，播放图标是「点它就会放」—— 与 MeiloX 那张表一致。
              trailing: song.playRid == widget.currentRid
                  ? Icon(AppIcons.check, size: 18, color: sheetAccent(context, dark))
                  : Icon(AppIcons.play, size: 20, color: MeiloSkin.sub(dark)),
              onTap: () => _tapSource(song),
            ),
        ],
      ),
    );
  }

  String _line(MusicSong song) {
    final parts = <String>[
      if (song.artist.trim().isNotEmpty) song.artist.trim(),
      if (song.album.trim().isNotEmpty) song.album.trim(),
      if (song.lengthLabel.isNotEmpty) song.lengthLabel,
    ];
    return parts.join(' · ');
  }

  Widget _qualityCard(bool dark) {
    // 七档一律摆出来、一律可点，与 MeiloX 那张「播放音质」表同序同形：左边一枚
    // 码率小牌（Master / Atmos / Hi-Res / 24Bit / FLAC / 320K / 128K）+ 一句人话，
    // 右侧勾或箭头。
    //
    // 勾打在**实际在放的那一档**（[actual]）上，不是设置里请求的那一档：选了母带
    // 但平台只给无损时，若还勾着母带，表里勾母带、胶囊写无损，两处对不上 —— 用户
    // 会以为没切成功。还没解析出实际档（actual == null）才退回设置值。
    //
    // 不压暗、不写「这个源最高只到 X」：用户点哪一档就是「我要哪一档」，链路自己
    // 按 ladderFor 往下退，并在 toast 里报回实际档（见 now_playing 的 _applyQuality）。
    final marked = widget.actual ?? widget.wanted;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IosGroupedCard(
        dark: dark,
        dividerInset: IosKit.dividerTextInset,
        children: [
          for (final q in MusicQuality.displayOrder)
            _qualityRow(q, dark, marked),
        ],
      ),
    );
  }

  Widget _qualityRow(MusicQuality q, bool dark, MusicQuality marked) {
    final picked = q == marked;
    // 勾只有一颗，打在实得档上；其余六档给箭头 —— 点它就是改这一首的档位偏好。
    return IosListRow(
      leading: _QualityBadge(q: q, dark: dark),
      title: _note(q),
      // 七行必须是一排：Hi-Res 那句在 360dp 上差 3dp 就会折成两行。
      titleScaleDown: true,
      trailing: picked
          ? Icon(AppIcons.checkCircle, size: 20, color: sheetAccent(context, dark))
          : Icon(AppIcons.chevronRight, size: 20, color: MeiloSkin.faint(dark)),
      onTap: () => _tapQuality(q),
    );
  }

  /// 一档一句人话，措辞与 MeiloX 那张表逐字对齐 —— 用户拿它当对照物，多一句
  /// 解释就换不来「一模一样」这四个字。体积代价不进这张表：七行要一行一句，
  /// 折行会把「一排档次」看成「七段说明」。
  String _note(MusicQuality q) {
    return switch (q) {
      MusicQuality.master => '母带级音质',
      MusicQuality.atmos => '沉浸式空间音频',
      MusicQuality.hires => '高解析度/高清环绕音质',
      MusicQuality.flac24bit => '24 Bit 无损音质',
      MusicQuality.flac => '无损音质',
      MusicQuality.k320 => '高品质音频',
      MusicQuality.k128 => '标准音质',
    };
  }
}

/// 音质表左侧那枚码率小牌：等化器字形 + 档位写法（Master / Atmos / …）。
///
/// 定宽 74×30 而不是跟着文字自适应：七行的字长短不一（Hi-Res 比 FLAC 多两个
/// 字符），一旦自适应，右边那列中文就从七个不同的 x 起排 —— 卡里看着像手写
/// 的清单。定宽之后左缘、文字左缘都是同一条竖线。
class _QualityBadge extends StatelessWidget {
  const _QualityBadge({required this.q, required this.dark});

  final MusicQuality q;

  /// 抽屉自己的深浅：强调色按它解析（见 [sheetAccent]），不读外层主题。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    // 所有档位一律强调色：这枚小牌只标识「这是哪一档」，不再承担「这一档能不
    // 能拿」的语义 —— 那个判断留在链路里。
    final ink = sheetAccent(context, dark);
    return Container(
      width: 78,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: ink.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.equalizer, size: 13, color: ink),
          const SizedBox(width: 4),
          // FittedBox：Hi-Res / Master 在窄体与测试字体下都会把 78dp 撑破，
          // 缩字比截断好（截断会变成「Maste…」，招牌就没意义了）。
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                q.code,
                style: MeiloType.caption2(iosTracking(context)).copyWith(
                  color: ink,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 平台徽章：30dp 圆角方片 + 单字母。
///
/// 候选列表跨四家，而搜索接口不回报封面，只能靠一个字符区分来源；用字符而不是
/// 平台全名，是因为三行候选的标题已经很挤，再顶一块两字名牌会把歌名挤成省略号。
/// 酷我是唯一的汉字（W/Q/K 让给三家，再添一个拉丁字母就分不清谁是谁）。
class _Badge extends StatelessWidget {
  const _Badge({required this.platform, required this.dark});

  final MusicPlatform platform;

  /// 抽屉自己的深浅：强调色按它解析（见 [sheetAccent]），不读外层主题。
  final bool dark;

  static String glyphOf(MusicPlatform p) => switch (p) {
    MusicPlatform.netease => 'W',
    MusicPlatform.qq => 'Q',
    MusicPlatform.kugou => 'K',
    // 酷我用汉字：W/Q/K 三个字母位已经被占了，再添一个拉丁字母就分不清谁是谁。
    MusicPlatform.kuwo => '酷',
    MusicPlatform.migu => '咪',
  };

  @override
  Widget build(BuildContext context) {
    final accent = sheetAccent(context, dark);
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        glyphOf(platform),
        style: MeiloType.footnote(iosTracking(context))
            .copyWith(color: accent, fontWeight: FontWeight.w700),
      ),
    );
  }
}
