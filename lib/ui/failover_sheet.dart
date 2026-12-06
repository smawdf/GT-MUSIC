import 'ios/app_icons.dart';

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../failover.dart';
import '../models.dart';
import '../player.dart';
import '../state.dart';
import 'common.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'sheet.dart';
import 'toast.dart';

/// 打开「换源试试」底部抽屉，返回用户选中的候选（没选返回 null）。
///
/// 抽屉只负责「摆候选」；换 rid、重试、提示都由这里收口 —— 那样播放页的
/// 失败态只需要一个 onTap，而候选行在测试里可以单独 pump，不必背上播放器。
///
/// [search] 只为测试注入。线上留空，现场建一套真实目录（四个 HttpClient），
/// 抽屉关掉时连同目录一起释放：兜底是一次性行为，没必要把连接池留在页面上。
Future<void> showFailoverSheet({
  required BuildContext context,
  required AppState state,
  required PlayerService player,
  required BookAudio book,
  required int epIndex,
  bool dark = true,
  FailoverSearch? search,
}) async {
  if (epIndex < 1 || epIndex > book.episodes.length) return;
  final episode = book.episodes[epIndex - 1];
  final originalRid = episode.rid;
  final shown = episode.shownIndex;
  final owned = search == null ? FailoverService.live() : null;

  try {
    final picked = await showModalBottomSheet<FailoverCandidate>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      isScrollControlled: true,
      useRootNavigator: false,
      builder: (ctx) => SizedBox(
        height: playerSheetHeight(ctx),
        child: SheetPlate(
          dark: dark,
          child: FailoverSheetContent(
            bookTitle: book.title,
            episodeTitle: episode.displayTitle,
            shownIndex: shown,
            duration: state.epSecondsOf(episode) > 0
                ? Duration(seconds: state.epSecondsOf(episode))
                : null,
            search: search ?? owned!.search,
            dark: dark,
          ),
        ),
      ),
    );
    if (picked == null) return;

    // 抽屉打开期间播放状态可能已切换（换书/换集/站内换源）；此刻若目标集
    // 与快照不再一致，就放弃本次换源，避免把 rid 写到别的书/别的集上。
    if (state.bookId != book.id || state.epIndex != epIndex) return;
    final currentEpisodes = state.book(book.id)?.episodes;
    if (currentEpisodes == null ||
        epIndex < 1 ||
        epIndex > currentEpisodes.length ||
        currentEpisodes[epIndex - 1].rid != originalRid) {
      return;
    }

    // 顺序：先换 rid 再重试。retry() 会重新读 state 里的这一集，反过来的话
    // 它拿到的还是那条已经挂掉的 rid，白重试一次。
    state.swapEpisodeRid(
      book.id,
      epIndex,
      picked.rid,
      title: picked.title,
      duration: picked.duration,
    );
    // 这条 rid 属于另一个源站，路由里可能还留着它上一次的失败/命中记录。
    player.sources.invalidate(picked.rid);
    final label = picked.label;
    state.logEvent('换源：第 $shown 回 → $label');
    if (state.bookId == book.id && state.epIndex == epIndex) {
      unawaited(player.retry());
    }
    showToast('已换到$label · 第 $shown 回');
  } finally {
    owned?.dispose();
  }
}

/// 抽屉内容：loading → 候选列表 / 空态。
class FailoverSheetContent extends StatefulWidget {
  const FailoverSheetContent({
    super.key,
    required this.bookTitle,
    required this.episodeTitle,
    required this.shownIndex,
    required this.duration,
    required this.search,
    this.onPick,
    this.dark = true,
  });

  final String bookTitle;

  /// 当前这一回的回名（用来算「标题相近」，也印在标题副行里）。
  final String episodeTitle;

  /// 当前这一回印在界面上的回号。
  final int shownIndex;

  /// 当前这一回的真实时长；未知传 null —— 未知不否决候选，只降一档分。
  final Duration? duration;

  final FailoverSearch search;

  /// 选中候选后的去向。不传就按「抽屉返回这个候选」处理。
  final ValueChanged<FailoverCandidate>? onPick;

  final bool dark;

  @override
  State<FailoverSheetContent> createState() => _FailoverSheetContentState();
}

class _FailoverSheetContentState extends State<FailoverSheetContent> {
  bool _loading = true;
  List<FailoverCandidate> _items = const [];

  /// 序号守旧结果：用户连点两次「再找一次」时，先发的那一轮可能后回来，
  /// 直接 setState 会把新结果盖成旧的。
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
    });
    List<FailoverCandidate> hits;
    try {
      hits = await widget.search(
        widget.bookTitle,
        widget.episodeTitle,
        widget.shownIndex,
        widget.duration,
      );
    } catch (_) {
      // 每一路的异常都已经在 FailoverService 里吞掉了，能走到这里说明是
      // 注入的实现直接抛的。对用户来说这和「没找到」没有区别，不另开错误态。
      hits = const [];
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      _items = hits;
    });
  }

  void _pick(FailoverCandidate c) {
    HapticFeedback.selectionClick();
    if (widget.onPick != null) {
      widget.onPick!(c);
      return;
    }
    Navigator.of(context).pop(c);
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final tracking = iosTracking(context);
    // 抽屉自带的深浅要压到 Theme 上：IosListRow 的按压高亮、卡片发丝线都从
    // Theme 取色，只把文字染白的话，墨底上会亮起一条浅灰的按压底。
    return Theme(
      data: sheetTheme(dark),
      // 底部安全区：候选列表一直排到屏幕底，不套 SafeArea 的话最后一条会压在
      // 手势条下面点不到。
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IosSheetGrip(dark: dark),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '换源试试',
                          style: MeiloType.title3(tracking)
                              .copyWith(color: MeiloSkin.text(dark)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '选一家换过去',
                          style: MeiloType.footnote(tracking)
                              .copyWith(color: MeiloSkin.sub(dark)),
                        ),
                      ],
                    ),
                  ),
                  _PlatformCount(dark: dark, count: _items.length),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.base),
                switchInCurve: Motion.standard,
                switchOutCurve: Motion.exit,
                child: _loading
                    ? _loadingView(dark, tracking)
                    : _items.isEmpty
                    ? _emptyView(dark, tracking)
                    : _listView(dark, tracking),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loadingView(bool dark, double tracking) {
    return Center(
      key: const ValueKey('loading'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoActivityIndicator(
            radius: 10,
            color: sheetAccent(context, dark),
          ),
          const SizedBox(height: MeiloSkin.gapCard),
          Text(
            '正在问回声、酷我听书、蜻蜓…',
            style: MeiloType.footnote(tracking)
                .copyWith(color: MeiloSkin.text(dark)),
          ),
        ],
      ),
    );
  }

  Widget _emptyView(bool dark, double tracking) {
    return Center(
      key: const ValueKey('empty'),
      child: IosEmpty(
        icon: AppIcons.magnifierOff,
        title: '别的源站没找到这一回',
        // 「再找一次」做成实心小胶囊：空态里只有它是可点的，描边在这种暗底上
        // 弱到几乎看不见，点不点得动全靠猜。
        action: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            _run();
          },
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: MeiloSkin.gapCard),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: MeiloSkin.segmentTrack(dark),
              borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
            ),
            child: Text(
              '再找一次',
              style: MeiloType.footnote(tracking).copyWith(
                fontWeight: FontWeight.w600,
                color: MeiloSkin.text(dark),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _listView(bool dark, double tracking) {
    return ListView(
      key: const ValueKey('list'),
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      children: [
        // 候选是「同一件事的几个来源」，天然属于一张分组卡；分行上色反而会让
        // 人以为每一行是不同性质的条目。
        IosGroupedCard(
          dark: dark,
          children: [
            for (final c in _items)
              IosListRow(
                leading: _badge(c, tracking),
                title: c.title,
                subtitle: _subtitle(c),
                trailing: Icon(
                  AppIcons.chevronRight,
                  size: 18,
                  color: MeiloSkin.faint(dark),
                ),
                onTap: () => _pick(c),
              ),
          ],
        ),
      ],
    );
  }

  /// 平台徽章：40dp 圆角方块 + 首字。
  ///
  /// 用首字而不是全名：40dp 里塞不下「酷我听书」，缩到 8px 又读不清；全名
  /// 已经在副行里了，这里只需要一个「哪一家」的视觉锚点。
  Widget _badge(FailoverCandidate c, double tracking) {
    final initial = c.label.isEmpty ? '?' : c.label.substring(0, 1);
    final ink = MeiloSkin.text(widget.dark);
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: ink.withValues(alpha: widget.dark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusCard),
      ),
      child: Text(
        initial,
        style: MeiloType.subheadline(tracking)
            .copyWith(fontWeight: FontWeight.w600, color: ink),
      ),
    );
  }

  /// 副行：源站 · 时长 · 匹配理由。三段都是事实，没有「相似度 87%」这种
  /// 算得出却验不了的数字。
  String _subtitle(FailoverCandidate c) {
    final dur = c.duration;
    final parts = <String>[
      c.label,
      dur == null ? '时长未知' : fmtDur(dur),
      ...matchReasons(
        c,
        episodeTitle: widget.episodeTitle,
        shownIndex: widget.shownIndex,
        duration: widget.duration,
      ),
    ];
    return parts.join(' · ');
  }
}

/// 标题右侧的「找到几家」：让用户一眼知道这一屏是不是全部。
class _PlatformCount extends StatelessWidget {
  const _PlatformCount({required this.dark, required this.count});

  final bool dark;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Text(
        count == 0 ? '暂无' : '$count 家',
        style: MeiloType.footnote(iosTracking(context))
            .copyWith(color: MeiloSkin.sub(dark)),
      ),
    );
  }
}
