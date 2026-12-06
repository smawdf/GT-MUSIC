import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../lx_script.dart';
import '../lx_source.dart';
import '../source.dart';
import '../source_audit.dart';
import '../state.dart';
import 'confirm_sheet.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'toast.dart';

/// 设置 →「音源体检」。
///
/// 与「音源链路」页的分工：那一页读的是**运行时统计**（权重、冷却、上次耗时），
/// 打开就能看、不发请求；这一页真的去每个平台取一遍链，回答「换台手机、换个
/// 时间，这些源还灵不灵」。所以它慢、它要联网、它必须在后台跑 —— 页面只是
/// [SourceAuditService] 的一个订阅者，退出去照跑，回来接着看。
///
/// 版式沿用设置栈的通栏列表：状态一段、每组平台一段，一行一个「链路 × 档位」。
/// 分组小标题的左内距归零 —— 外层已经是设置列的 16dp 页边距，标题再缩 16 就是
/// 双重缩进，看着比行文字还往右一点。
class SourceAuditPage extends StatefulWidget {
  const SourceAuditPage({
    super.key,
    required this.router,
    this.state,
    this.hub,
    this.service,
  });

  final SourceRouter router;

  /// 一键「按体检结果排序」要把脚本表也重排，所以这里要拿得到 AppState；
  /// 只读进度 / 跑体检时可以不传。
  final AppState? state;
  final LxSourceHub? hub;

  /// 测试注入点；不传就用全局单例（生产路径）。
  final SourceAuditService? service;

  @override
  State<SourceAuditPage> createState() => _SourceAuditPageState();
}

class _SourceAuditPageState extends State<SourceAuditPage> {
  late final SourceAuditService _svc =
      widget.service ?? SourceAuditService.instance;

  @override
  void initState() {
    super.initState();
    // 上次的报告可能还在盘里：先读出来，用户一进页面就有东西看。
    _svc.load();
  }

  void _start() {
    HapticFeedback.selectionClick();
    _svc.start(router: widget.router, hub: widget.hub);
  }

  void _cancel() {
    HapticFeedback.selectionClick();
    _svc.cancel();
  }

  /// 一键把体检成绩变成顺序：路由器按 [SourceAuditReport.specRanking] 排，脚本表
  /// 按 [SourceAuditReport.scriptRanking] 排（跨平台合计，没测到的沉到底）。
  Future<void> _applySort(SourceAuditReport rep) async {
    final ids = rep.specRanking;
    if (ids.isEmpty) return;
    await widget.router.setManualOrder(ids);
    var scripts = 0;
    final state = widget.state;
    if (state != null) {
      final rank = <String, int>{
        for (var i = 0; i < rep.scriptRanking.length; i++)
          rep.scriptRanking[i]: i,
      };
      final next = <LxScript>[...state.lxScripts]
        ..sort(
          (a, b) => (rank[a.id] ?? 1 << 20).compareTo(rank[b.id] ?? 1 << 20),
        );
      // 顺序本身就是脚本之间的优先级（见 SourcePriorityPage._move）。
      state.markLxScripts(next);
      scripts = next.length;
    }
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    setState(() {});
    showToast(
      scripts > 0
          ? '已按体检结果排序：${ids.length} 条调度链路 + $scripts 条音源脚本'
          : '已按体检结果排序：${ids.length} 条调度链路',
    );
  }

  /// 清理「托管源里」在体检中一条都没成功的脚本。手动源的死链一律不碰。
  Future<void> _pruneDead(SourceAuditReport rep) async {
    final state = widget.state;
    if (state == null) return;
    final prefs = await SharedPreferences.getInstance();
    final managed = <String>{};
    final raw = prefs.getString('lx.catalog.managed.v1');
    if (raw != null && raw.isNotEmpty) {
      final dec = jsonDecode(raw);
      if (dec is List) {
        for (final e in dec) {
          managed.add('$e');
        }
      }
    }
    if (!mounted) return;
    if (managed.isEmpty) {
      showToast('还没有托管脚本：先「同步公益音源」');
      return;
    }
    final dead = _svc.deadLxScripts(
      state.lxScripts,
      report: rep,
      managedIds: managed,
    );
    if (dead.isEmpty) {
      showToast('托管脚本里没有死链');
      return;
    }
    final ok = await confirmDestructive(
      context,
      title: '清理 ${dead.length} 条托管死链？',
      message: '仅删除体检全部失败的公益托管脚本，手动导入的脚本不会受影响。',
      action: '清理死链',
    );
    if (!ok || !mounted) return;
    final next = _svc.pruneDeadLxScripts(
      state.lxScripts,
      report: rep,
      managedIds: managed,
    );
    state.markLxScripts(next);
    for (final s in dead) {
      managed.remove(s.id);
    }
    await prefs.setString(
      'lx.catalog.managed.v1',
      jsonEncode(managed.toList()),
    );
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    setState(() {});
    showToast('已删除 ${dead.length} 条托管死链（手动源未动）');
  }

  Future<void> _restoreAuto() async {
    HapticFeedback.selectionClick();
    await widget.router.clearManualOrder();
    if (!mounted) return;
    setState(() {});
    showToast('已退回自动权重排序');
  }

  Future<void> _copy(SourceAuditReport rep) async {
    final buf = StringBuffer()
      ..writeln('GT Listen 音源体检报告')
      ..writeln('开始：${_time(rep.startedAt)}')
      ..writeln('结束：${rep.finishedAt == null ? '未完成' : _time(rep.finishedAt!)}')
      ..writeln('结论：${rep.summary}');
    for (final n in rep.notes) {
      buf.writeln('说明：$n');
    }
    buf.writeln('');
    buf.writeln('【按音源 · 能解析的站】');
    for (final s in rep.sourceSiteSummaries) {
      final parts = <String>[
        for (final p in s.platforms)
          if (p.usable) '${p.platformLabel} ${p.ok}/${p.total}档',
      ];
      buf.writeln(
        '  ${s.sourceName}：${parts.isEmpty ? '无可用站' : parts.join('，')}',
      );
    }
    for (final g in rep.groups) {
      final rows = rep.rowsOf(g);
      final ok = rows.where((r) => r.ok).length;
      buf.writeln('');
      buf.writeln('【${rep.groupLabel(g)}】$ok/${rows.length} 可用');
      for (final r in rows) {
        buf.writeln(
          '  ${r.sourceName} · ${r.tierText} · '
          '${r.ok ? '可用' : '不可用'} · ${r.detailText}',
        );
      }
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    showToast('报告已复制');
  }

  static String _time(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.month}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = MeiloSkin.sub(dark);
    final accent = iosAccent(context);
    final danger = MeiloSkin.destructive(dark);

    return AnimatedBuilder(
      animation: _svc,
      builder: (context, _) {
        final rep = _svc.report;
        final running = _svc.running;

        Widget statusRow(String title, String value) => IosListRow(
          title: title,
          trailing: ConstrainedBox(
            // 结论 / 时间戳这类值能长到一整句：不限宽的话，320–360dp 上右侧
            // 文本会把标题挤成一列竖排并横向溢出。给出上限 + 两行省略。
            constraints: const BoxConstraints(maxWidth: 190),
            child: Text(
              value,
              maxLines: 2,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.body(tracking).copyWith(color: muted),
            ),
          ),
        );

        final status = running
            ? '进行中'
            : rep == null
            ? '还没体检'
            : rep.cancelled
            ? '已停止'
            : rep.complete
            ? '已完成'
            : '未完成';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sectionHeader('体检'),
            IosPlainList(
              dark: dark,
              children: [
                statusRow('状态', status),
                if (running || _svc.total > 0)
                  statusRow('进度', '${_svc.done}/${_svc.total}'),
                if (rep != null) statusRow('结论', rep.summary),
                if (rep != null)
                  statusRow(
                    '时间',
                    '${_time(rep.startedAt)}'
                        '${rep.finishedAt == null ? '' : ' → ${_time(rep.finishedAt!)}'}',
                  ),
                if (running)
                  IosListRow(
                    title: _svc.stage,
                    footer: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: SizedBox(
                          height: 5,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: MeiloSkin.segmentTrack(dark),
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: AnimatedFractionallySizedBox(
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOutCubic,
                                widthFactor: (_svc.progress <= 0
                                        ? 0.16
                                        : _svc.progress)
                                    .clamp(0.0, 1.0),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                IosListRow(
                  leading: IosGlyph(AppIcons.speed),
                  title: running ? '正在体检…' : (rep == null ? '开始体检' : '重新体检'),
                  subtitle: '全部平台 × 全部档位，逐条链路实测；可以退出这一页，后台照跑。',
                  trailing: IosRowAction(
                    label: running ? '停止' : '开始',
                    onTap: running ? _cancel : _start,
                    color: running ? danger : accent,
                  ),
                ),
                if (rep != null && rep.rows.isNotEmpty)
                  IosListRow(
                    leading: IosGlyph(AppIcons.copyAll),
                    title: '复制报告',
                    subtitle: '纯文本，带每条链路的状态与原因。',
                    trailing: IosRowAction(
                      label: '复制',
                      onTap: () => _copy(rep),
                      color: accent,
                    ),
                  ),
                if (rep != null && rep.complete && rep.rows.isNotEmpty)
                  IosListRow(
                    leading: IosGlyph(AppIcons.tune),
                    title: '按体检结果排序',
                    subtitle: widget.router.manualOrder.isEmpty
                        ? '一条音源一行比成绩：成功率高的排前面，下次换源就按这个顺序试；随时能还原。'
                        : '已启用：${rep.sourceScores.length} 条音源按体检成绩排（脚本表也照排）。再点一次重排。',
                    trailing: IosRowAction(
                      label: '排序',
                      onTap: () => _applySort(rep),
                      color: accent,
                    ),
                  ),
                if (rep != null && rep.complete && widget.state != null)
                  IosListRow(
                    leading: IosGlyph(AppIcons.close, color: danger),
                    title: '清理托管死链',
                    subtitle: '体检里一条都没成功的「公益托管源」删掉；手动导入的一律不碰。',
                    trailing: IosRowAction(
                      label: '清理',
                      onTap: () => _pruneDead(rep),
                      color: danger,
                    ),
                  ),
                if (widget.router.manualOrder.isNotEmpty)
                  IosListRow(
                    leading: IosGlyph(AppIcons.close, color: danger),
                    title: '还原自动排序',
                    subtitle: '退回「明示优先级 → 学来的权重 → 种子」那三层。',
                    trailing: IosRowAction(
                      label: '还原',
                      onTap: _restoreAuto,
                      color: danger,
                    ),
                  ),
              ],
            ),
            if (rep != null && rep.rows.isNotEmpty) ...[
              _sectionHeader('小结 · 一条音源一行'),
              IosPlainList(
                dark: dark,
                children: [
                  for (final line in rep.summaryLines)
                    IosListRow(title: line, titleMaxLines: 2),
                ],
              ),
            ],
            if (rep != null && rep.rows.isNotEmpty) ...[
              _sectionHeader('按音源 · 能解析的站'),
              IosPlainList(
                dark: dark,
                children: [
                  for (final s in rep.sourceSiteSummaries)
                    IosListRow(
                      title: s.sourceName,
                      titleMaxLines: 1,
                      subtitle: s.platforms.where((p) => p.usable).isEmpty
                          ? '没有能用的站'
                          : s.platforms
                                .where((p) => p.usable)
                                .map(
                                  (p) =>
                                      '${p.platformLabel} ${p.ok}/${p.total}档',
                                )
                                .join(' · '),
                      trailing: _Chip(text: '${s.sites} 站', color: muted),
                    ),
                ],
              ),
            ],
            if (rep != null && rep.notes.isNotEmpty) ...[
              _sectionHeader('未纳入'),
              IosPlainList(
                dark: dark,
                children: [
                  for (final n in rep.notes)
                    IosListRow(title: n, titleColor: muted),
                ],
              ),
            ],
            if (rep != null && rep.rows.isNotEmpty)
              for (final g in rep.groups)
                _group(context, rep, g, muted, accent, danger),
            if (rep == null || rep.rows.isEmpty)
              const IosEmpty(
                icon: AppIcons.hub,
                title: '还没有报告',
                message: '点上面的「开始」，它会逐条问一遍所有音源。',
              ),
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }

  Widget _group(
    BuildContext context,
    SourceAuditReport rep,
    String groupId,
    Color muted,
    Color accent,
    Color danger,
  ) {
    final dark = iosIsDark(context);
    final rows = rep.rowsOf(groupId);
    final ok = rows.where((r) => r.ok).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader('${rep.groupLabel(groupId)}（$ok/${rows.length} 可用）'),
        IosPlainList(
          dark: dark,
          children: [
            for (final r in rows)
              IosListRow(
                leading: IosGlyph(
                  r.ok ? AppIcons.checkCircle : AppIcons.close,
                  color: r.ok ? accent : danger,
                ),
                title: r.sourceName,
                titleMaxLines: 1,
                subtitle: r.detailText,
                trailing: _Chip(text: r.tierText, color: muted),
              ),
          ],
        ),
      ],
    );
  }
}

/// 分组小标题：左内距归零（外层已有 16dp 页边距）。
Widget _sectionHeader(String text) =>
    IosSectionHeader(text, padding: const EdgeInsets.fromLTRB(0, 24, 0, 8));

/// 只读小标签（档位）。
class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: MeiloType.caption1(iosTracking(context))
            .copyWith(height: 1.2, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}
