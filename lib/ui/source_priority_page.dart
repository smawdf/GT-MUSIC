import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../lx_script.dart';
import '../source.dart';
import '../state.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';

/// 设置 →「音源优先级」（音乐扩展音源）。
///
/// 这一页只管在线听歌的扩展音源先后顺序，听书源与自建库都不在这里出现。
/// 换源顺序是三层叠出来的，这一页只给人动**第一层**（明示），另外两层原样
/// 摊开当预览，让「这条为什么排在后面」有据可查：
///
/// 1. 明示：社区脚本排在内置音乐链路之前还是之后；脚本之间谁先谁后。
/// 2. 学来的权重：`SourceStat` 的成功率与延迟，每放一次就更新（见
///    [SourceRouter.order]）。
/// 3. 种子：一次都没测过时按装配顺序兜底。
///
/// 线上配置没有内置音乐兜底时，「优先使用扩展音源」开关是无意义的，直接隐藏；
/// 下方预览也只列音乐相关线路（扩展音源 / 内置音乐兜底）。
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

  /// 拖拽落位：跟上下移箭头共用同一条写回路径（改脚本表 = 改试链优先级）。
  /// 用 onReorder（而非新的 onReorderItem）是因为旧回调的 newIndex 是「移除前
  /// 的目标行号」，往下拖时要 -1 才是移除后的插入位；需求明确要求这层换算，
  /// 也兼容老版本 Flutter。
  // ignore: deprecated_member_use
  void _reorder(int oldIndex, int newIndex, List<LxScript> scripts) {
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= scripts.length ||
        newIndex < 0 ||
        newIndex >= scripts.length) {
      return;
    }
    HapticFeedback.selectionClick();
    final next = <LxScript>[...scripts];
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    widget.state.markLxScripts(next);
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
    // 只有还留着内置音乐兜底时，「扩展音源是否优先」才是一个有意义的问题。
    final hasMusicBuiltin = widget.router.specs
        .any((s) => s.id == 'kuwo.music');
    // 预览只列音乐相关线路：音乐扩展音源 + 内置音乐兜底。听书源与自建库
    // 跟「听歌先试谁」无关，不能混进这张表误导用户。
    final musicOrder = widget.router
        .order()
        .where(
          (s) => s.id.startsWith(kLxSpecPrefix) || s.id == 'kuwo.music',
        )
        .toList();
    final scripts = widget.state.lxScripts;
    const int preview = 6;

    Widget scriptRow(int index) {
      final script = scripts[index];
      final bits = <String>[
        if (script.versionLabel.isNotEmpty) script.versionLabel,
        if (script.author.isNotEmpty) script.author,
        if (!script.enabled) '已关闭',
      ];
      // 拖拽手柄：独立于整行的无障碍点击，长按时才启动排序；行首与行尾各一
      // 枚，照顾单手握持时拇指够不到另一端的情形。语义标签把「拖」和「上移/
      // 下移箭头」分开，读屏不会把两件操作念成同一个。
      Widget dragHandle(bool leading) => Semantics(
        button: true,
        label: '拖拽调整 ${script.name} 顺序',
        child: ReorderableDragStartListener(
          index: index,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Icon(
              AppIcons.dragIndicator,
              size: 20,
              color: MeiloSkin.faint(dark),
            ),
          ),
        ),
      );
      return IosListRow(
        key: ValueKey<String>('prio-script-${script.id}'),
        title: '${index + 1}. ${script.name}',
        titleMaxLines: 2,
        subtitle: bits.isEmpty ? script.description : bits.join(' · '),
        leading: dragHandle(true),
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
            dragHandle(false),
          ],
        ),
      );
    }

    Widget sectionHeader(String text) => IosSectionHeader(
      text,
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
    );

    Widget chainRow(SourceSpec spec, int rank) {
      final stat = widget.router.statOf(spec.id);
      final measured = stat != null && stat.samples > 0;
      final bits = <String>[
        '第 $rank 顺位',
        if (spec.fromRule) '规则源',
        if (measured) '成功率 ${stat.availabilityText}',
        if (measured) '${stat.ok}/${stat.samples} 成功',
        if (measured && stat.cooling) '暂不可用',
      ];
      final latency = measured ? '${stat.lastMs} ms' : '未实测';
      // 窄屏或放大字体时，把延迟并入副标题，避免和状态文字抢一行。
      final narrow = MediaQuery.sizeOf(context).width < 360 ||
          MediaQuery.textScalerOf(context).scale(14) > 15.4;
      if (narrow) bits.add(latency);
      return IosListRow(
        title: spec.label,
        subtitle: bits.join(' · '),
        trailing: narrow
            ? null
            : Text(
                latency,
                style: MeiloType.body(tracking).copyWith(color: muted),
              ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (hasMusicBuiltin) ...[
          sectionHeader('先试谁'),
          IosPlainList(
            children: <Widget>[
              Semantics(
                container: true,
                toggled: widget.state.scriptsFirst,
                label: '优先使用扩展音源',
                child: MergeSemantics(
                  child: IosListRow(
                    leading: IosGlyph(AppIcons.tune),
                    title: '优先使用扩展音源',
                    // 副标把「优先」到底改变什么说清楚。
                    subtitle: widget.state.scriptsFirst
                        ? '开启后先通过扩展音源播放，失败后再切回内置线路'
                        : '关闭后先使用内置线路播放，失败后再用扩展音源补救',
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
        ],
        if (widget.router.manualOrder.isNotEmpty) ...[
          sectionHeader('体检排序'),
          IosPlainList(
            children: <Widget>[
              IosListRow(
                leading: IosGlyph(AppIcons.speed),
                title: '按体检结果排序已启用',
                subtitle:
                    '已按最近一次检测的成功率为 ${widget.router.manualOrder.length} 条音源线路排序。',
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
        sectionHeader('扩展音源顺序'),
        IosFooterText('拖动两侧的拖拽手柄，或按下面的箭头调整音乐扩展音源的尝试顺序，越靠前越先试。'),
        if (scripts.isEmpty)
          IosPlainList(
            children: <Widget>[
              const IosListRow(
                title: '还没有导入音乐扩展音源',
                subtitle: '去「扩展音源」导入或启用后即可排序',
                enabled: false,
              ),
            ],
          )
        else
          // 直接拖手柄排序；箭头按钮完整保留，键盘/无障碍仍可逐行挪动。
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderStart: (_) => HapticFeedback.mediumImpact(),
            // 用旧回调以便按需求自行做 newIndex -= 1 的换算（onReorderItem
            // 已自动调整，不符合这里的口径）。
            // ignore: deprecated_member_use
            onReorder: (oldIndex, newIndex) =>
                _reorder(oldIndex, newIndex, scripts),
            itemCount: scripts.length,
            proxyDecorator: (child, index, animation) {
              // 抬起的 Row 做柔和玻璃抬升 + 1.02 轻缩，松手自然落回原位。
              final eased = Curves.easeOutCubic.transform(animation.value);
              return AnimatedBuilder(
                animation: animation,
                builder: (context, child) => Transform.scale(
                  scale: 1 + 0.02 * eased,
                  child: Material(
                    elevation: 6,
                    color: Theme.of(context).colorScheme.surface
                        .withValues(alpha: 0.88),
                    shadowColor: Theme.of(context).shadowColor
                        .withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: child,
                  ),
                ),
                child: child,
              );
            },
            itemBuilder: (context, i) => scriptRow(i),
          ),
        const SizedBox(height: MeiloSkin.gapTight),
        if (musicOrder.isEmpty)
          IosEmpty(
            icon: AppIcons.hub,
            title: '暂无已启用的音乐音源',
            message: '去「扩展音源」导入或启用，之后这里会显示实际尝试顺序。',
          )
        else ...[
          sectionHeader(
            '当前生效顺序 · 此刻最先尝试 ${musicOrder.length > preview ? preview : musicOrder.length} 条',
          ),
          IosPlainList(
            children: <Widget>[
              for (final (i, spec) in musicOrder.take(preview).indexed)
                chainRow(spec, i + 1),
            ],
          ),
        ],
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
