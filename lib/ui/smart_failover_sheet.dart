import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../lx_script.dart';
import '../music_platform.dart';
import '../smart_failover.dart';
import '../state.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'sheet.dart';

/// 「智能换源」设置面板。
///
/// 一张表装完六件事：策略开关、策略顺序、跨平台顺序、三类通知、按平台指定
/// 音源、跨脚本顺序。所有改动直接写回 [AppState]（`set.smartFailover` 与
/// `lxScripts` 各存各的）——面板本身不持有配置副本，退出去也不会丢。
///
/// 停用某条脚本时**只**改 `state.lxScripts`；平台指定映射原封不动留在配置里，
/// 重新启用后自动恢复（这条行为有单测覆盖）。
Future<void> showSmartFailoverSheet({
  required BuildContext context,
  required AppState state,
  bool? dark,
}) {
  final isDark = dark ?? MeiloSkin.sheetDark(context);
  return showIosModalSheet(
    context: context,
    builder: (ctx) => SizedBox(
      height: playerSheetHeight(ctx),
      child: IosSheetPlate(
        dark: isDark,
        child: SmartFailoverSheet(state: state, dark: isDark),
      ),
    ),
  );
}

/// 面板正文。公开出来是为了单测能直接 pump 它（不必真的弹一层路由）。
class SmartFailoverSheet extends StatelessWidget {
  const SmartFailoverSheet({
    super.key,
    required this.state,
    required this.dark,
  });

  final AppState state;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: sheetTheme(dark),
      child: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: state.structuralChanges,
          builder: (context, _) => _body(context),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final tracking = iosTracking(context);
    final cfg = state.smartFailover;
    final scripts = state.lxScripts;
    final refs = <LxScriptRef>[
      for (final s in scripts)
        LxScriptRef(id: s.id, name: s.name, enabled: s.enabled),
    ];
    final active = cfg.effectiveActiveScript(refs);

    void save(SmartFailoverConfig next) => state.markSmartFailover(next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IosSheetGrip(dark: dark),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '智能换源',
                style: MeiloType.title3(tracking).copyWith(
                  color: MeiloSkin.text(dark),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _lead(cfg),
                style: MeiloType.footnote(tracking).copyWith(
                  color: MeiloSkin.sub(dark),
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 20),
            children: [
              IosSectionHeader(
                '策略',
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              ),
              _card(<Widget>[
                _switchRow(
                  key: 'smart-enabled',
                  title: '启用智能换源',
                  subtitle: '按平台绑定与备用顺序自动解析播放链接',
                  value: cfg.enabled,
                  onChanged: (v) => save(cfg.copyWith(enabled: v)),
                ),
                _switchRow(
                  key: 'smart-to128k',
                  title: '降级到 128K',
                  subtitle: '执行降音质策略时直接尝试 128K',
                  value: cfg.qualityMode == QualityFallbackMode.to128k,
                  onChanged: (v) => save(cfg.withTo128k(v)),
                ),
                _switchRow(
                  key: 'smart-stepdown',
                  title: '逐级降音质',
                  subtitle: '从首选音质依次向下尝试至 128K，与直接降级互斥',
                  value: cfg.qualityMode == QualityFallbackMode.stepDown,
                  onChanged: (v) => save(cfg.withStepDown(v)),
                ),
                _switchRow(
                  key: 'smart-cross-script',
                  title: '自动切换其他音源',
                  subtitle: '当前音源失败后，依次尝试其他已启用的备用音源',
                  value: cfg.crossScript,
                  onChanged: (v) => save(cfg.copyWith(crossScript: v)),
                ),
                _switchRow(
                  key: 'smart-cross-platform',
                  title: '跨平台换源',
                  subtitle: '按优先级在其他平台搜索并匹配可播版本',
                  value: cfg.crossPlatform,
                  onChanged: (v) => save(cfg.copyWith(crossPlatform: v)),
                ),
                _switchRow(
                  key: 'smart-auto-next',
                  title: '播放失败自动下一首',
                  subtitle: '关闭时提示播放失败并终止当前歌曲',
                  value: cfg.autoNextOnError,
                  onChanged: (v) => save(cfg.copyWith(autoNextOnError: v)),
                ),
              ]),
              IosSectionHeader('策略执行顺序'),
              IosFooterText('首选音源解析失败后按此顺序执行；关闭的策略会跳过。'),
              const SizedBox(height: 8),
              _card(<Widget>[
                for (var i = 0; i < cfg.strategyOrder.length; i++)
                  _orderRow(
                    key: 'smart-strategy-${cfg.strategyOrder[i].id}',
                    index: i,
                    total: cfg.strategyOrder.length,
                    title: cfg.strategyOrder[i].label,
                    onUp: () => save(
                      cfg.moveStrategy(cfg.strategyOrder[i], -1),
                    ),
                    onDown: () => save(
                      cfg.moveStrategy(cfg.strategyOrder[i], 1),
                    ),
                  ),
              ]),
              IosSectionHeader('跨平台顺序'),
              IosFooterText('先同名同艺术家，再同名其他艺术家；同级按此顺序尝试，跳过原平台。'),
              const SizedBox(height: 8),
              _card(<Widget>[
                for (var i = 0; i < cfg.platformOrder.length; i++)
                  _orderRow(
                    key: 'smart-platform-${cfg.platformOrder[i].id}',
                    index: i,
                    total: cfg.platformOrder.length,
                    title: smartPlatformLabel(cfg.platformOrder[i]),
                    onUp: () => save(
                      cfg.movePlatform(cfg.platformOrder[i], -1),
                    ),
                    onDown: () => save(
                      cfg.movePlatform(cfg.platformOrder[i], 1),
                    ),
                  ),
              ]),
              IosSectionHeader('通知'),
              const SizedBox(height: 8),
              _card(<Widget>[
                _switchRow(
                  key: 'smart-notify-quality',
                  title: '音质降级通知',
                  subtitle: '尝试更低音质时显示顶部轻提示',
                  value: cfg.notifyQualityDowngrade,
                  onChanged: (v) =>
                      save(cfg.copyWith(notifyQualityDowngrade: v)),
                ),
                _switchRow(
                  key: 'smart-notify-script',
                  title: '切换音源时提醒我',
                  subtitle: '切换到下一个音源脚本时显示顶部轻提示',
                  value: cfg.notifyCrossScript,
                  onChanged: (v) => save(cfg.copyWith(notifyCrossScript: v)),
                ),
                _switchRow(
                  key: 'smart-notify-autonext',
                  title: '自动下一首通知',
                  subtitle: '播放失败并跳过歌曲时显示顶部轻提示',
                  value: cfg.notifyAutoNext,
                  onChanged: (v) => save(cfg.copyWith(notifyAutoNext: v)),
                ),
              ]),
              IosSectionHeader('按音乐平台指定音源'),
              const SizedBox(height: 8),
              _card(<Widget>[
                for (final p in const <MusicPlatform>[
                  MusicPlatform.netease,
                  MusicPlatform.qq,
                  MusicPlatform.kuwo,
                  MusicPlatform.kugou,
                  MusicPlatform.migu,
                ])
                  _bindingRow(context, p, cfg, refs, active, save),
              ]),
              IosSectionHeader('扩展音源切换顺序'),
              IosFooterText(
                '停用的音源不会参与智能换源；已有的平台指定会保留，重新启用后自动恢复。',
              ),
              const SizedBox(height: 8),
              if (scripts.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Text(
                    '还没有添加扩展音源。请先到「设置 → 音源 → 扩展音源」导入后再设置。',
                    style: TextStyle(height: 1.45),
                  ),
                )
              else
                _card(<Widget>[
                  for (var i = 0; i < scripts.length; i++)
                    _scriptRow(scripts, i, active),
                ]),
            ],
          ),
        ),
      ],
    );
  }

  static String _lead(SmartFailoverConfig cfg) {
    final mode = switch (cfg.qualityMode) {
      QualityFallbackMode.stepDown => '逐级降低到 128K',
      QualityFallbackMode.to128k => '直接降级到 128K',
      QualityFallbackMode.off => '已关闭降音质',
    };
    return '$mode；两种降级方式只能开启一个。';
  }

  Widget _card(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: IosGroupedCard(dark: dark, children: children),
  );

  Widget _switchRow({
    required String key,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => KeyedSubtree(
    key: ValueKey<String>(key),
    child: IosListRow(
      title: title,
      subtitle: subtitle,
      trailing: IosSwitch(value: value, onChanged: onChanged),
      onTap: () => onChanged(!value),
    ),
  );

  Widget _orderRow({
    required String key,
    required int index,
    required int total,
    required String title,
    required VoidCallback onUp,
    required VoidCallback onDown,
  }) => KeyedSubtree(
    key: ValueKey<String>(key),
    child: IosListRow(
      leading: _NumberBadge(index + 1, dark: dark),
      title: title,
      titleScaleDown: true,
      trailing: _ReorderButtons(
        dark: dark,
        canUp: index > 0,
        canDown: index < total - 1,
        onUp: onUp,
        onDown: onDown,
      ),
    ),
  );

  Widget _bindingRow(
    BuildContext context,
    MusicPlatform platform,
    SmartFailoverConfig cfg,
    List<LxScriptRef> refs,
    LxScriptRef? active,
    void Function(SmartFailoverConfig) save,
  ) {
    final bound = cfg.boundScriptFor(platform, refs);
    final label = bound == null
        ? '跟随 ${active?.name ?? '当前激活音源'}'
        : '${bound.name}${bound.enabled ? '' : '（已停用）'}';
    return KeyedSubtree(
      key: ValueKey<String>('smart-binding-${platform.id}'),
      child: IosListRow(
        title: smartPlatformLabel(platform),
        titleScaleDown: true,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: MeiloType.footnote(
                  iosTracking(context),
                ).copyWith(color: MeiloSkin.sub(dark)),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              AppIcons.chevronRight,
              size: 18,
              color: MeiloSkin.faint(dark),
            ),
          ],
        ),
        onTap: () => _pickBinding(context, platform, cfg, refs, save),
      ),
    );
  }

  Future<void> _pickBinding(
    BuildContext context,
    MusicPlatform platform,
    SmartFailoverConfig cfg,
    List<LxScriptRef> refs,
    void Function(SmartFailoverConfig) save,
  ) async {
    HapticFeedback.selectionClick();
    final active = cfg.effectiveActiveScript(refs);
    final picked = await showIosModalSheet<String?>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: IosSheetPlate(
          dark: dark,
          child: Theme(
            data: sheetTheme(dark),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                IosSheetGrip(dark: dark),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    '${smartPlatformLabel(platform)} · 指定音源',
                    style: MeiloType.title3(
                      iosTracking(context),
                    ).copyWith(color: MeiloSkin.text(dark)),
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    children: [
                      IosGroupedCard(
                        dark: dark,
                        children: [
                          IosListRow(
                            key: const ValueKey<String>(
                              'smart-binding-follow',
                            ),
                            title: '跟随当前激活音源',
                            subtitle: active == null
                                ? '没有已启用的脚本'
                                : active.name,
                            trailing: cfg.platformScriptBindings[platform] ==
                                    null
                                ? Icon(
                                    AppIcons.check,
                                    size: 18,
                                    color: sheetAccent(context, dark),
                                  )
                                : null,
                            onTap: () => Navigator.of(ctx).pop(''),
                          ),
                          for (final s in refs)
                            IosListRow(
                              key: ValueKey<String>(
                                'smart-binding-script-${s.id}',
                              ),
                              title: s.name,
                              subtitle: s.enabled ? '备用音源' : '已停用',
                              trailing:
                                  cfg.platformScriptBindings[platform] == s.id
                                  ? Icon(
                                      AppIcons.check,
                                      size: 18,
                                      color: sheetAccent(context, dark),
                                    )
                                  : null,
                              onTap: () => Navigator.of(ctx).pop(s.id),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked == null) return;
    save(cfg.withPlatformScript(platform, picked));
  }

  Widget _scriptRow(
    List<LxScript> scripts,
    int index,
    LxScriptRef? active,
  ) {
    final script = scripts[index];
    final id = script.id;
    final name = script.name;
    final enabled = script.enabled;
    final isActive = active?.id == id;
    return KeyedSubtree(
      key: ValueKey<String>('smart-script-$id'),
      child: IosListRow(
        leading: _NumberBadge(index + 1, dark: dark),
        title: name,
        subtitle: isActive ? '当前激活音源' : '备用音源',
        titleMaxLines: 1,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ReorderButtons(
              dark: dark,
              canUp: index > 0,
              canDown: index < scripts.length - 1,
              onUp: () => _moveScript(scripts, index, -1),
              onDown: () => _moveScript(scripts, index, 1),
            ),
            const SizedBox(width: 4),
            IosSwitch(
              value: enabled,
              onChanged: (v) => _toggleScript(scripts, index, v),
            ),
          ],
        ),
      ),
    );
  }

  void _moveScript(List<LxScript> scripts, int index, int delta) {
    final next = moveByOne<LxScript>(scripts, index, delta);
    state.markLxScripts(next);
  }

  void _toggleScript(List<LxScript> scripts, int index, bool enabled) {
    final next = <LxScript>[...scripts];
    next[index] = next[index].copyWith(enabled: enabled);
    state.markLxScripts(next);
  }
}

/// 行首的序号小盾牌：1..N，和标题左缘对齐。
class _NumberBadge extends StatelessWidget {
  const _NumberBadge(this.number, {required this.dark});

  final int number;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final accent = sheetAccent(context, dark);
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$number',
        style: MeiloType.footnote(iosTracking(context)).copyWith(
          color: accent,
          fontWeight: FontWeight.w700,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 右侧的 ↑ ↓ 调序按钮。首行的 ↑、末行的 ↓ 自动禁灰（而不是消失：
/// 消失会让整列按钮左右跳动）。
class _ReorderButtons extends StatelessWidget {
  const _ReorderButtons({
    required this.dark,
    required this.canUp,
    required this.canDown,
    required this.onUp,
    required this.onDown,
  });

  final bool dark;
  final bool canUp;
  final bool canDown;
  final VoidCallback onUp;
  final VoidCallback onDown;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(AppIcons.chevronUp, canUp, onUp, '上移'),
        const SizedBox(width: 2),
        _button(AppIcons.chevronDown, canDown, onDown, '下移'),
      ],
    );
  }

  Widget _button(
    IconData icon,
    bool enabled,
    VoidCallback onTap,
    String label,
  ) {
    final color = enabled
        ? MeiloSkin.text(dark)
        : MeiloSkin.faint(dark).withValues(alpha: 0.45);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                onTap();
              }
            : null,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }
}
