import 'ios/app_icons.dart';

import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../source.dart';
import '../source_rules.dart';
import 'ios/kit.dart';

/// 设置 →「听书源」线路状态页。
///
/// 这一页只做一件事：把「现在有哪几条听书线路、各自什么状态」如实摊开。用户遇到
/// 「某本书放不出来」时，最需要知道的不是「请检查网络」，而是「回声那条链路
/// 刚被 412 顶回来，冷却还剩 38 秒」。这些都是运行时已有的数据（SourceStat），
/// 不额外发请求，也不做任何联网 —— 打开就能看。音乐扩展音源、自建库、内置音乐
/// 兜底都不属于这里，全部过滤掉。
///
/// 与 lib/ui/sheet.dart 里的「音源说明」不是一回事：那张 sheet 讲的是每个平台
/// 是什么、为什么接得进或接不进；这一页讲的是**此刻**这十几条链路的健康度。
///
/// 版式：与设置栈同一套**通栏列表**（`IosPlainList` + 分节小标题），不再用
/// 分组卡 —— 这一页是设置页的下钻层，卡面会把主题纸面盖死，两层材质看着像
/// 两个 App。短值是行内右对齐的值，长值（来源、白名单、告警）折到标题下面，
/// 免得右列被挤成一串省略号。
class SourceRulesPage extends StatelessWidget {
  const SourceRulesPage({
    super.key,
    required this.router,
    required this.rules,
    this.deadSourceIds = const <String>{},
  });

  /// 正在用的调度器。统计与冷却都长在它身上，所以直接读实例，不复制快照。
  final SourceRouter router;

  /// 随包 / 远程下发的那份规则文件。只读，用来解释「多出来的链路哪来的」。
  final SourceRuleSet rules;

  /// 最近一次音源体检里一档都没成功的链路；这些不再摆进清单。
  final Set<String> deadSourceIds;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = MeiloSkin.sub(dark);
    final accent = iosAccent(context);
    final danger = MeiloSkin.destructive(dark);
    // 「不能用的删掉」：试过 ≥3 次、一次都没成功过的链路不再摆出来。
    // 只影响展示，不删调度器里的 spec —— 源站恢复后它还在候选里，
    // 体检页仍能看到完整清单。
    bool neverWorks(SourceSpec spec) {
      if (deadSourceIds.contains(spec.id)) return true;
      final st = router.statOf(spec.id);
      return st != null && st.samples >= 3 && st.ok == 0;
    }

    // 这一页是听书线路状态页：音乐扩展音源、自建库、内置音乐兜底都不摆进来。
    bool isListenSpec(SourceSpec s) =>
        !s.id.startsWith(kLxSpecPrefix) &&
        s.id != 'subsonic' &&
        s.id != 'kuwo.music';
    final specs = <SourceSpec>[
      for (final s in router.specs)
        if (isListenSpec(s) && !neverWorks(s)) s,
    ];
    final hiddenCount =
        router.specs.where(isListenSpec).length - specs.length;
    // 规则源那一坨（版本 v0 / 来源 / 条数 0 / 白名单）在没有规则时纯是噪音，
    // 整段收起；只有真的有规则、白名单或装载告警时才出现。
    final showRules =
        rules.rules.isNotEmpty ||
        rules.hosts.isNotEmpty ||
        rules.errors.isNotEmpty ||
        rules.remote;

    Widget inlineValue(String text) => Text(
      text,
      textAlign: TextAlign.right,
      style: MeiloType.body(tracking).copyWith(color: muted),
    );

    /// 二级页内的分组小标题：左内距归零（外层已经是设置列的 16dp 页边距）。
    Widget sectionHeader(String text) => IosSectionHeader(
      text,
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
    );

    Widget chainRow(SourceSpec spec) {
      final stat = router.statOf(spec.id);
      final cooling = stat?.cooling ?? false;
      final left = stat?.cooldownLeft;
      final bits = <String>[];
      // 「种子」是调度器内部的装配序号：用户看到只会问「种子是什么」。
      // 换成「默认顺序」，说的是它真正的作用 —— 还没实测数据时按这个先后试。
      if (spec.seed != 0) bits.add('默认排第 ${spec.seed} 位');
      if (stat != null && stat.samples > 0) {
        bits.add('成功率 ${stat.availabilityText}');
        bits.add('${stat.ok}/${stat.samples} 成功');
        if (stat.lastMs > 0) bits.add('${stat.lastMs} ms');
      } else {
        bits.add('暂无播放记录（按默认顺序尝试）');
      }
      if (cooling && left != null) {
        bits.add('暂不可用（还剩 ${left.inSeconds}s）');
      }
      final reason = cooling ? (stat?.cooldownReason ?? '') : '';

      return IosListRow(
        title: spec.name,
        subtitle: bits.join(' · '),
        titleColor: MeiloSkin.text(dark),
        // 标签只放在行尾：标题区留给链路名，名字长的时候宁可行尾换行也不截断名字。
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (spec.fromRule) ...[
              _Chip(text: '规则', color: accent),
              const SizedBox(width: 6),
            ],
            // 平台名可能是远程规则里带来的长串，直接铺会把链路名挤成一条缝：
            // 先封顶再省略，宁可看不清平台名也不能丢链路名。
            _Chip(text: spec.platform, color: muted, maxWidth: 96),
            if (cooling) ...[
              const SizedBox(width: 6),
              // 冷却不是错误，但它是这一页最该被看见的状态；皮肤里没有 warn 档，
              // 借用 destructive 这一支上色，靠标签而不是整段文字变红来降温。
              _Chip(text: '冷却', color: danger),
            ],
          ],
        ),
        footer: reason.isEmpty
            ? null
            : Text(
                reason,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.footnote(tracking)
                    .copyWith(color: muted, height: 1.45),
              ),
      );
    }

    final hostText = rules.hosts.isEmpty
        ? '未声明（远程规则一律不采用）'
        : rules.hosts.join('、');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showRules) ...[
          sectionHeader('规则源'),
          IosPlainList(
            dark: dark,
            children: [
              IosListRow(
                title: '版本',
                trailing: inlineValue('v${rules.version}'),
              ),
              // 来源与白名单是长句，放进 subtitle 让它自然折行；挤进右列会被截断，
              // 而这两行恰恰是排错时要逐字看的。
              IosListRow(
                title: '来源',
                subtitle: rules.remote
                    ? '云端同步规则（已缓存在本地）'
                    : '应用内置默认规则',
              ),
              IosListRow(
                title: '条数',
                trailing: inlineValue('${rules.rules.length} 条'),
              ),
              IosListRow(title: '白名单', subtitle: hostText),
              if (rules.errors.isNotEmpty)
                IosListRow(
                  title: '配置异常提醒',
                  footer: Text(
                    rules.errors.take(3).join('\n'),
                    style: MeiloType.footnote(tracking)
                        .copyWith(color: danger, height: 1.45),
                  ),
                ),
            ],
          ),
        ],
        sectionHeader(
          hiddenCount == 0
              ? '听书线路（共 ${specs.length} 条）'
              : '听书线路（共 ${specs.length} 条 · 已隐藏 $hiddenCount 条从未成功）',
        ),
        IosFooterText(
          '用于有声书与评书播放，播不了时会自动尝试下一条可用线路。',
        ),
        if (specs.isEmpty)
          IosEmpty(icon: AppIcons.linkOff, title: '暂无可用听书线路')
        else
          IosPlainList(
            dark: dark,
            children: [for (final spec in specs) chainRow(spec)],
          ),
        IosFooterText(
          '用于有声书与评书播放，播不了时会自动尝试下一条可用线路。',
        ),
        if (hiddenCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: IosFooterText(
              '已隐藏 $hiddenCount 条试过多次、一次都没成功的链路；'
              '完整清单与最近一次检测见「可用性检测」。',
            ),
          ),
      ],
    );
  }
}

/// 一个只读小标签。规则来源与平台名都用它，靠颜色区分轻重。
class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color, this.maxWidth});

  final String text;
  final Color color;

  /// 内容来自外部（平台名、规则文件）时封顶，其余标签用它自己的宽度。
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      constraints: maxWidth == null
          ? null
          : BoxConstraints(maxWidth: maxWidth!),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: MeiloType.caption1(iosTracking(context))
            .copyWith(height: 1.2, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}
