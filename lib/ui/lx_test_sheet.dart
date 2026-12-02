import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../lx_script.dart';
import '../lx_source.dart';
import '../music_feed.dart';
import '../music_platform.dart';
import '../music_quality.dart';
import '../music_search.dart';
import 'ios/kit.dart';
import 'pressable.dart';
import 'toast.dart';

/// 找样本歌的出口（单测注入假实现，别真的联网）。
typedef LxSampleFinder = Future<MusicSong?> Function(
  MusicPlatform platform,
  String keyword,
);

Future<MusicSong?> _searchSample(MusicPlatform platform, String keyword) async {
  final search = MusicSongSearch();
  try {
    final songs = await search.search(platform, keyword, limit: 1);
    return songs.isEmpty ? null : songs.first;
  } on Object {
    return null;
  } finally {
    search.dispose();
  }
}

/// 设置 →「社区音源脚本」→「测试音源」。
///
/// 为什么要这个表：脚本行上那句「wy 无损」是 init 时脚本自报的能力，不等于
/// 这一刻真能换出链来。LX 桌面版的做法是留一个测试口：给一首歌、点一下，
/// 逐条看谁真的给链。这里照做，只是样本歌由我们自己搜 —— 用户多半不知道
/// 平台侧的 songid，让他手填只会填错。
///
/// 三条克制：
///  1. 只读：不改脚本开关、不写播放队列、不碰任何设置；
///  2. 串行：QuickJS 求值在同一条 isolate 上，并发只是把初始化交错起来；
///  3. 失败只显示一行原因，不写冷却（见 [LxSourceHub.testScript]）。
Future<void> showLxTestSheet(
  BuildContext context, {
  required LxSourceHub hub,
  required List<LxScript> scripts,
  LxSampleFinder? findSample,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    useRootNavigator: false,
    isScrollControlled: true,
    builder: (ctx) => _LxTestSheet(
      hub: hub,
      scripts: scripts,
      findSample: findSample ?? _searchSample,
    ),
  );
}

class _LxTestSheet extends StatefulWidget {
  const _LxTestSheet({
    required this.hub,
    required this.scripts,
    required this.findSample,
  });

  final LxSourceHub hub;
  final List<LxScript> scripts;
  final LxSampleFinder findSample;

  @override
  State<_LxTestSheet> createState() => _LxTestSheetState();
}

class _LxTestSheetState extends State<_LxTestSheet> {
  final TextEditingController _keyword = TextEditingController();

  /// 平台下拉的键（wy / tx / kg），顺序即控件里的顺序。
  static final List<String> _sources = kLxPlatforms.keys.toList(
    growable: false,
  );

  int _source = 0;
  bool _running = false;

  /// 一句话状态：正在找样本 / 没搜到 / 空。
  String? _note;

  MusicSong? _sample;

  /// 脚本 id → 结果。跑完一条冒一条，别让人对着空白等六次初始化。
  final Map<String, LxScriptTest> _results = <String, LxScriptTest>{};

  late MusicQuality _quality = _defaultQuality();

  MusicPlatform get _platform => kLxPlatforms[_sources[_source]]!;

  String get _lx => _sources[_source];

  /// 启用的脚本合起来能给的档位；还没试跑过（能力表空）时退回平台全档，
  /// 免得弹出一个空菜单。
  List<MusicQuality> get _tiers {
    final tiers = widget.hub.tiersFor(_lx);
    return tiers.isEmpty
        ? MusicQuality.tiersOf(_platform).reversed.toList()
        : tiers;
  }

  /// 默认档取「启用的脚本合起来真能给的最高一档」：脚本多半不声明母带，
  /// 一开口就母带只会把每条都撞成「脚本不支持这一档」。能力表还空的时候
  /// 用平台默认档（网易云无损 / QQ、酷狗 320k）——那是脚本最常报的档，
  /// 总比一上来就母带强。
  MusicQuality _defaultQuality() {
    final declared = widget.hub.declaredTiersFor(_lx);
    if (declared.isNotEmpty) return declared.first;
    return MusicQualityPrefs.defaults[_platform] ??
        MusicQuality.highestOf(_platform);
  }

  List<LxScript> get _enabled => <LxScript>[
    for (final s in widget.scripts)
      if (s.enabled) s,
  ];

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  void _pickSource(int index) {
    if (index == _source) return;
    HapticFeedback.selectionClick();
    setState(() {
      _source = index;
      // 换平台就换档位表：QQ 没有母带，留着上一档会请求一个它根本不出的档。
      _quality = _defaultQuality();
      _results.clear();
      _sample = null;
      _note = null;
    });
  }

  Future<void> _run() async {
    final keyword = _keyword.text.trim();
    if (keyword.isEmpty) {
      showToast('先写个歌名或歌手');
      return;
    }
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    setState(() {
      _running = true;
      _results.clear();
      _sample = null;
      _note = '正在找样本…';
    });
    final song = await widget.findSample(_platform, keyword);
    if (!mounted) return;
    if (song == null) {
      setState(() {
        _running = false;
        _note = '没搜到样本，换个关键词再试';
      });
      return;
    }
    setState(() {
      _sample = song;
      _note = null;
    });
    for (final script in _enabled) {
      if (!mounted) return;
      final got = await widget.hub.testScript(
        script,
        lxSource: _lx,
        rid: song.rid,
        quality: _quality,
        name: song.name,
        singer: song.artist,
        seconds: song.seconds,
      );
      if (!mounted) return;
      setState(() => _results[script.id] = got);
    }
    if (!mounted) return;
    setState(() => _running = false);
  }

  Future<void> _copy(String url) async {
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    showToast('已复制直链');
  }

  Widget _kvRow(BuildContext context, String label, Widget child) => Padding(
    padding: const EdgeInsets.fromLTRB(
      IosKit.rowInset,
      10,
      IosKit.rowInset,
      10,
    ),
    child: Row(
      children: <Widget>[
        SizedBox(
          width: 52,
          child: Text(
            label,
            style: MeiloType.footnote(iosTracking(context))
                .copyWith(color: MeiloSkin.sub(iosIsDark(context))),
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );

  String _statusOf(LxScript script) {
    final got = _results[script.id];
    if (got == null) return _running ? '排队中…' : '还没测';
    if (got.ok) {
      final ms = got.elapsed.inMilliseconds;
      final tier = got.served?.label ?? '未知档';
      final size = got.bytes == null
          ? ''
          : ' · ${(got.bytes! / 1048576).toStringAsFixed(1)}MB';
      return '成功 · $tier$size · $ms ms';
    }
    // 拿到链但回包配不上请求的档位：别打勾，说清「要什么、实际给了什么」。
    if (got.url != null && got.mismatch != null) {
      return '档位不符 · ${got.mismatch}';
    }
    return '失败 · ${got.mismatch ?? got.error ?? '没给链'}';
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          MeiloSkin.pagePad,
          0,
          MeiloSkin.pagePad,
          10,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: ListView(
            shrinkWrap: true,
            // 键盘弹起时整条列表多让出底部这一段：否则输入框贴在键盘上沿，
            // 下面「开始测试」被挡住，用户以为按钮没了。
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 5,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: MeiloSkin.hairline(dark),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              IosGroupedCard(
                dark: dark,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      IosKit.rowInset,
                      16,
                      IosKit.rowInset,
                      14,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text('测试音源', style: MeiloType.headline(tracking)),
                        const SizedBox(height: 6),
                        Text(
                          '挑一首歌，逐条脚本试一次直链。只测不播，不改任何设置。',
                          textAlign: TextAlign.center,
                          style: MeiloType.footnote(tracking)
                              .copyWith(color: MeiloSkin.sub(dark)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              IosGroupedCard(
                dark: dark,
                children: <Widget>[
                  _kvRow(
                    context,
                    '平台',
                    IosSegmented(
                      labels: <String>[
                        for (final key in _sources) kLxPlatforms[key]!.label,
                      ],
                      selected: _source,
                      onChanged: _pickSource,
                    ),
                  ),
                  _kvRow(
                    context,
                    '音质',
                    Align(
                      alignment: Alignment.centerRight,
                      child: IosPopUpButton<MusicQuality>(
                        options: _tiers,
                        selected: _quality,
                        labelOf: (q) => q.label,
                        onChanged: (q) => setState(() => _quality = q),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      IosKit.rowInset,
                      0,
                      IosKit.rowInset,
                      12,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        // `elevated` 在浅色抽屉里几乎和卡片同色，输入框看不出
                        // 边界 —— 换成 segmentTrack 轨道底 + 0.5dp 描边，
                        // 深浅两档都有清晰的输入区轮廓。
                        color: MeiloSkin.segmentTrack(dark),
                        borderRadius: BorderRadius.circular(
                          MeiloSkin.radiusHero,
                        ),
                        border: Border.all(
                          color: MeiloSkin.hairline(dark),
                          width: 0.5,
                        ),
                      ),
                      child: TextField(
                        controller: _keyword,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _run(),
                        style: MeiloType.footnote(tracking)
                            .copyWith(color: MeiloSkin.text(dark)),
                        cursorColor: accent,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          hintText: '歌名或歌手，例如 晴天 周杰伦',
                          hintStyle: MeiloType.footnote(tracking)
                              .copyWith(color: MeiloSkin.faint(dark)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Pressable(
                onTap: _running ? null : _run,
                builder: (context, pressed) => Container(
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _running
                        ? MeiloSkin.elevated(dark)
                        : accent.withValues(alpha: pressed ? 0.72 : 1),
                    borderRadius: BorderRadius.circular(MeiloSkin.radiusHero),
                  ),
                  child: Text(
                    _running ? '正在测…' : '开始测试',
                    style: MeiloType.body(tracking).copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: _running
                          ? MeiloSkin.sub(dark)
                          : MeiloAccent.content(accent),
                    ),
                  ),
                ),
              ),
              if (_note != null) ...<Widget>[
                const SizedBox(height: 8),
                IosGroupedCard(
                  dark: dark,
                  children: <Widget>[
                    IosListRow(title: _note!, titleMaxLines: 2),
                  ],
                ),
              ],
              if (_sample != null) ...<Widget>[
                const SizedBox(height: 8),
                IosGroupedCard(
                  dark: dark,
                  children: <Widget>[
                    IosListRow(
                      title: '${_sample!.name} · ${_sample!.artist}',
                      subtitle: '拿它测 ${_enabled.length} 条启用的脚本',
                      titleMaxLines: 1,
                    ),
                  ],
                ),
              ],
              if (_sample != null) ...<Widget>[
                const SizedBox(height: 8),
                IosGroupedCard(
                  dark: dark,
                  children: <Widget>[
                    for (final script in _enabled)
                      IosListRow(
                        title: script.name,
                        subtitle: _statusOf(script),
                        titleMaxLines: 1,
                        trailing: _results[script.id]?.ok == true
                            ? IosRowAction(
                                label: '复制',
                                color: accent,
                                onTap: () => _copy(_results[script.id]!.url!),
                              )
                            : null,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
