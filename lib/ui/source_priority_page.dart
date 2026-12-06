import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../lx_script.dart';
import '../source.dart';
import '../state.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';

/// 设置 →「音源优先级」。
///
/// 换源顺序是三层叠出来的，这一页只给人动**第一层**（明示），另外两层原样
/// 摊开当预览，让「这条为什么排在后面」有据可查：
///
/// 1. 明示：社区脚本排在内置链路之前还是之后；脚本之间谁先谁后。
/// 2. 学来的权重：`SourceStat` 的成功率与延迟，每放一次就更新（见
///    [SourceRouter.order]）。
/// 3. 种子：一次都没测过时按装配顺序兜底。
///
/// 刻意不做「把某条链路拖到第一位」：权重层是实测出来的，手拖会在下一次失败
/// 之后自相矛盾 —— 用户看到它在第一位，实际它一直失败。能表达「我就要这条」
/// 的手段只有关掉脚本那一个开关，那就够了。
class SourcePriorityPage extends StatefulWidget {
  const SourcePriorityPage({
    super.key,
    required this.state,
    required this.router,
  });

  final AppState state;
  final SourceRouter router;

  @override
  State<SourcePriorityPage> createState() => _SourcePriorityPageState();
}

class _SourcePriorityPageState extends State<SourcePriorityPage> {
  void _setFirst(bool value) {
    HapticFeedback.selectionClick();
    // 先改路由器：下一次换源立刻按新顺序试；再改 state（落盘 + 各页跟着重建）。
    widget.router.setScriptsFirst(value);
    widget.state.markScriptsFirst(value);
    setState(() {});
  }

  void _move(int index, int delta, List<LxScript> scripts) {
    final target = index + delta;
    if (target < 0 || target >= scripts.length) return;
    final next = List<LxScript>.of(scripts);
    next.insert(target, next.removeAt(index));
    HapticFeedback.selectionClick();
    // 顺序本身就是脚本之间的优先级（`LxSourceHub.musicUrl` 按 `_enabled` 的
    // 顺序逐条试），所以改顺序 = 改优先级，不用另存一份排序表。
    widget.state.markLxScripts(next);
    // 不需要 setState：ListenableBuilder 监听 structuralChanges，markLxScripts
    // 会通知它重建本页，脚本顺序自然跟着变。
  }

  @override
  Widget build(BuildContext context) {
    // AppState 是脚本表的唯一真相：外部（体检页「按结果排序」、导入页）改过
    // 之后，本页必须跟着重建，而不是捧着一份进页时的旧快照。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = MeiloSkin.sub(dark);
    final order = widget.router.order();
    final scripts = widget.state.lxScripts;
    const int preview = 6;

    Widget scriptRow(int index) {
      final script = scripts[index];
      final bits = <String>[
        if (script.versionLabel.isNotEmpty) script.versionLabel,
        if (script.author.isNotEmpty) script.author,
        if (!script.enabled) '已关闭',
      ];
      return IosListRow(
        key: ValueKey<String>('prio-script-${script.id}'),
        title: '${index + 1}. ${script.name}',
        titleMaxLines: 1,
        subtitle: bits.isEmpty ? script.description : bits.join(' · '),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _ArrowTap(
              up: true,
              dark: dark,
              onTap: index > 0 ? () => _move(index, -1, scripts) : null,
            ),
            _ArrowTap(
              up: false,
              dark: dark,
              onTap: index < scripts.length - 1
                  ? () => _move(index, 1, scripts)
                  : null,
            ),
          ],
        ),
      );
    }

    Widget sectionHeader(String text) => IosSectionHeader(
      text,
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
    );

    Widget chainRow(SourceSpec spec) {
      final stat = widget.router.statOf(spec.id);
      final measured = stat != null && stat.samples > 0;
      final bits = <String>[
        if (spec.fromRule) '规则源',
        // 「明示 / 种子」是调度器内部的术语：用户看到只会问「明示什么？」
        // 「种子是什么种子？」。换成动作本身的说法 —— 手动置顶的优先级，
        // 以及还没实测数据时用的默认顺序。
        if (spec.priority != 0) '手动置顶 ${spec.priority}',
        '默认顺序 ${spec.seed}',
        if (measured) '可用性 ${stat.availabilityText}',
        if (measured) '${stat.ok}/${stat.samples} 成功',
        if (measured && stat.cooling) '冷却中',
      ];
      return IosListRow(
        title: spec.label,
        titleMaxLines: 1,
        subtitle: bits.join(' · '),
        trailing: Text(
          measured ? '${stat.lastMs} ms' : '未实测',
          style: MeiloType.body(tracking).copyWith(color: muted),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        sectionHeader('先试谁'),
        IosPlainList(
          children: <Widget>[
            Semantics(
              container: true,
              toggled: widget.state.scriptsFirst,
              label: '社区脚本优先',
              child: MergeSemantics(
                child: IosListRow(
                  leading: IosGlyph(AppIcons.tune),
                  title: '社区脚本优先',
                  // 副标把「优先」到底改变什么说清楚：开 = 先问社区脚本，
                  // 关 = 先走内置链路、脚本只在前面的都失败时兜底。
                  subtitle: widget.state.scriptsFirst
                      ? '先问社区脚本，取不到再退到内置链路'
                      : '先走内置链路，社区脚本只在全都失败时兜底',
                  onTap: () => _setFirst(!widget.state.scriptsFirst),
                  trailing: ExcludeSemantics(
                    child: IgnorePointer(
                      child: IosSwitch(
                        value: widget.state.scriptsFirst,
                        onChanged: _setFirst,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (widget.router.manualOrder.isNotEmpty) ...[
          sectionHeader('体检排序'),
          IosPlainList(
            children: <Widget>[
              IosListRow(
                leading: IosGlyph(AppIcons.speed),
                title: '按体检结果排序已启用',
                subtitle:
                    '${widget.router.manualOrder.length} 条调度链路按最近一轮体检的成绩排先后；脚本表按每条脚本各自的成绩排。',
                trailing: IosRowAction(
                  label: '还原',
                  color: MeiloSkin.destructive(dark),
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    await widget.router.clearManualOrder();
                    if (mounted) setState(() {});
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: MeiloSkin.gapTight),
        ],
        const SizedBox(height: MeiloSkin.gapTight),
        sectionHeader('脚本顺序'),
        IosPlainList(
          children: <Widget>[
            if (scripts.isEmpty)
              const IosListRow(title: '还没有导入脚本', enabled: false),
            for (var i = 0; i < scripts.length; i++) scriptRow(i),
          ],
        ),
        const SizedBox(height: MeiloSkin.gapTight),
        sectionHeader(
          '此刻的前 ${order.length > preview ? preview : order.length} 条链路',
        ),
        IosPlainList(
          children: <Widget>[
            for (final spec in order.take(preview)) chainRow(spec),
          ],
        ),
      ],
    );
  }
}

/// 上下移的两枚箭头。
///
/// 字形与尺寸照搬首页「推荐来源」那一对（见 lib/ui/home.dart 的 `_ArrowTap`）：
/// Cupertino 的 chevron 是官方字形，本地裁剪的图标字体里那枚箭头会画成带方框
/// 的小三角。
class _ArrowTap extends StatelessWidget {
  const _ArrowTap({required this.up, required this.dark, this.onTap});

  final bool up;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 30,
      height: 36,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Icon(
            up ? AppIcons.chevronUp : AppIcons.chevronDown,
            size: 18,
            color: onTap != null ? MeiloSkin.text(dark) : MeiloSkin.faint(dark),
          ),
        ),
      ),
    );
  }
}
