/// 播放日志查看弹层。
///
/// 从设置 →「关于与更新」进入：倒序展示 [AppState.eventLog]，按分类筛选，
/// 展开技术原文，复制整段或清空。实时订阅 [AppState.eventLogChanges]，
/// 后台新写的事件在弹层里自动出现，不需要退出再进。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/player_log_formatter.dart';
import '../core/skin_controller.dart';
import '../state.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'toast.dart';

/// 供测试替换剪贴板写入，生产路径即 [Clipboard.setData]。
@visibleForTesting
Future<void> Function(ClipboardData data) playerLogClipboardWriter =
    Clipboard.setData;

/// 打开播放日志弹层。浅/深由当前主题决定，与更新日志一样走统一毛玻璃底衬。
Future<void> showPlayerLogSheet(
  BuildContext context, {
  required AppState state,
}) {
  return showIosModalSheet<void>(
    context: context,
    builder: (context) => PlayerLogSheet(
      state: state,
      dark: Theme.of(context).brightness == Brightness.dark,
    ),
  );
}

/// 供设置页入口直接使用的公开组件（测试也可直接 pump）。
class PlayerLogSheet extends StatefulWidget {
  const PlayerLogSheet({
    super.key,
    required this.state,
    required this.dark,
  });

  final AppState state;
  final bool dark;

  @override
  State<PlayerLogSheet> createState() => _PlayerLogSheetState();
}

class _PlayerLogSheetState extends State<PlayerLogSheet> {
  /// null = 全部；其余为六类之一。
  PlayerLogCategory? _filter;

  /// 每条详情的展开状态，按原始行定位 —— 新日志进来时旧条不丢状态。
  final Set<String> _openDetails = <String>{};

  @override
  void initState() {
    super.initState();
    widget.state.eventLogChanges.addListener(_onLogChanged);
  }

  @override
  void dispose() {
    widget.state.eventLogChanges.removeListener(_onLogChanged);
    super.dispose();
  }

  void _onLogChanged() {
    if (mounted) setState(() {});
  }

  /// 最新在前。
  List<FormattedPlayerLog> get _entries => widget.state.eventLog
      .map(FormattedPlayerLog.parse)
      .toList(growable: false)
      .reversed
      .toList(growable: false);

  List<FormattedPlayerLog> get _visible {
    final filter = _filter;
    if (filter == null) return _entries;
    return _entries.where((e) => e.category == filter).toList(growable: false);
  }

  Future<void> _clear() async {
    HapticFeedback.selectionClick();
    if (widget.state.eventLog.isEmpty) {
      showToast('暂无播放日志可清空');
      return;
    }
    await widget.state.clearEventLog();
    if (!mounted) return;
    showToast('播放日志已清空');
  }

  Future<void> _copy() async {
    HapticFeedback.selectionClick();
    // 复制原始行，顺序与时间线一致（最新在前）。
    final text = _entries.map((e) => e.raw).join('\n');
    if (text.isEmpty) {
      showToast('暂无播放日志可复制');
      return;
    }
    await playerLogClipboardWriter(ClipboardData(text: text));
    if (!mounted) return;
    showToast('播放日志已复制');
  }

  Widget _filterPill(
    String label,
    bool active, {
    required Color accent,
    required VoidCallback onTap,
  }) {
    final dark = widget.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? accent.withValues(alpha: dark ? 0.24 : 0.14)
              : MeiloSkin.fill(dark),
          borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
        ),
        child: Text(
          label,
          style: MeiloType.caption1(
            SkinScope.maybeOf(context)?.letterSpacing ??
                MeiloType.defaultTracking,
          ).copyWith(
            color: active ? accent : MeiloSkin.sub(dark),
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final accent = iosAccent(context);
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final entries = _entries;
    final visible = _visible;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              IosSheetGrip(dark: dark),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '播放日志',
                            style: MeiloType.headline(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                          ),
                          Text(
                            entries.isEmpty
                                ? '暂无播放日志'
                                : '共 ${entries.length} 条 · 最新在上',
                            style: MeiloType.caption1(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ],
                      ),
                    ),
                    IosRowAction(
                      label: '清空',
                      color: MeiloSkin.destructive(dark),
                      onTap: _clear,
                    ),
                    const SizedBox(width: 8),
                    IosRowAction(
                      label: '复制日志',
                      color: accent,
                      onTap: _copy,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      _filterPill(
                        '全部',
                        _filter == null,
                        accent: accent,
                        onTap: () => setState(() => _filter = null),
                      ),
                      for (final category in PlayerLogCategory.values) ...<Widget>[
                        const SizedBox(width: 6),
                        _filterPill(
                          category.label,
                          _filter == category,
                          accent: category.color,
                          onTap: () => setState(() => _filter = category),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Flexible(
                child: entries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                        child: Text(
                          '暂无播放日志。播放、换源、音质变化与播放问题都会记在这里；'
                          '遇到问题时可以整段复制出来排查。',
                          style: MeiloType.footnote(tracking).copyWith(
                                height: 1.5,
                                color: MeiloSkin.sub(dark),
                              ),
                        ),
                      )
                    : visible.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                            child: Text(
                              '这个分类下暂无播放日志。',
                              style: MeiloType.footnote(tracking).copyWith(
                                    height: 1.5,
                                    color: MeiloSkin.sub(dark),
                                  ),
                            ),
                          )
                        : ListView.builder(
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                            itemCount: visible.length,
                            itemBuilder: (context, i) => _PlayerLogRow(
                              key: ValueKey<String>('${visible[i].raw}-$i'),
                              entry: visible[i],
                              dark: dark,
                              tracking: tracking,
                              expanded: _openDetails.contains(visible[i].raw),
                              onToggle: () => setState(() {
                                if (_openDetails.contains(visible[i].raw)) {
                                  _openDetails.remove(visible[i].raw);
                                } else {
                                  _openDetails.add(visible[i].raw);
                                }
                              }),
                            ),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerLogRow extends StatelessWidget {
  const _PlayerLogRow({
    super.key,
    required this.entry,
    required this.dark,
    required this.tracking,
    required this.expanded,
    required this.onToggle,
  });

  final FormattedPlayerLog entry;
  final bool dark;
  final double tracking;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final category = entry.category;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: IosSheetPlate.cardColor(context, dark),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: category.color
                        .withValues(alpha: dark ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(category.icon, size: 12, color: category.color),
                      const SizedBox(width: 4),
                      Text(
                        category.label,
                        style: MeiloType.caption2(tracking).copyWith(
                              color: category.color,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (entry.time.isNotEmpty)
                  Text(
                    entry.time,
                    style: MeiloType.withTabular(
                      MeiloType.caption1(tracking),
                    ).copyWith(
                      color: MeiloSkin.faint(dark),
                      fontFamily: 'monospace',
                      fontFamilyFallback: const <String>[
                        'Roboto Mono',
                        'Menlo',
                        'Courier New',
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              entry.summary,
              style: MeiloType.body(tracking).copyWith(
                    height: 1.45,
                    color: MeiloSkin.text(dark),
                  ),
            ),
            if (entry.hasDetail) ...<Widget>[
              const SizedBox(height: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onToggle();
                },
                child: Text(
                  expanded ? '收起详情' : '技术详情',
                  style: MeiloType.caption1(tracking)
                      .copyWith(color: iosAccent(context)),
                ),
              ),
              if (expanded)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                    decoration: BoxDecoration(
                      color: IosSheetPlate.cardColor(context, dark),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      entry.rawDetail!,
                      style: MeiloType.caption1(tracking).copyWith(
                            height: 1.45,
                            fontFamily: 'monospace',
                            fontFamilyFallback: const <String>[
                              'Roboto Mono',
                              'Menlo',
                              'Courier New',
                            ],
                            color: MeiloSkin.sub(dark),
                          ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
