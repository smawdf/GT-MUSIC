import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import '../music_platform.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';

/// 「推荐来源」药丸：一行字 + 向下箭头。首页与发现页共用。
class SourcePill extends StatelessWidget {
  const SourcePill({
    super.key,
    required this.label,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: MeiloSkin.segmentTrack(dark),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              style: MeiloType.style(
                size: 13,
                lineHeight: 16,
                weight: FontWeight.w500,
                tracking: 0,
                color: MeiloSkin.text(dark),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              AppIcons.chevronDown,
              size: 14,
              color: MeiloSkin.sub(dark),
            ),
          ],
        ),
      ),
    );
  }
}

/// 打开「推荐来源」表：勾选开着哪几家 + 上下调顺序（顺序即板块顺序）。
///
/// 只负责摆 UI、把每次改动交给 [onChanged]；落盘与重排由调用方按自己的状态做
/// （首页/发现页各有一份 feed 需要重拉）。首页与发现页共用这一份，避免两页
/// 各写一版又长得不一样。
Future<void> showMusicSourceSheet(
  BuildContext context, {
  required MusicSources sources,
  required ValueChanged<MusicSources> onChanged,
}) {
  final dark = iosIsDark(context);
  var draft = sources;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    isScrollControlled: true,
    useRootNavigator: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        void apply(MusicSources next) {
          draft = next;
          setSheet(() {});
          onChanged(next);
        }

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: iosSheetHeight(ctx)),
          child: IosSheetPlate(
            dark: dark,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  IosSheetGrip(dark: dark),
                  SizedBox(
                    height: 44,
                    child: Center(
                      child: Text(
                        '推荐来源',
                        style: MeiloType.style(
                          size: 17,
                          lineHeight: 22,
                          weight: FontWeight.w600,
                          tracking: _track(ctx, -0.2),
                          color: MeiloSkin.text(dark),
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: IosGroupedCard(
                        dark: dark,
                        dividerInset: 16,
                        children: <Widget>[
                          for (var i = 0; i < draft.order.length; i++)
                            _sourceRow(
                              dark: dark,
                              sources: draft,
                              index: i,
                              apply: apply,
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
                    child: Text(
                      '至少留一个来源，上下箭头调顺序。',
                      textAlign: TextAlign.center,
                      style: MeiloType.style(
                        size: 12,
                        lineHeight: 17,
                        weight: FontWeight.w400,
                        tracking: _track(ctx, 0),
                        color: MeiloSkin.sub(dark),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

Widget _sourceRow({
  required bool dark,
  required MusicSources sources,
  required int index,
  required ValueChanged<MusicSources> apply,
}) {
  final platform = sources.order[index];
  final on = sources.isOn(platform);
  final canUp = index > 0;
  final canDown = index < sources.order.length - 1;
  final switchEnabled = on ? sources.canTurnOff(platform) : true;
  return IosListRow(
    key: ValueKey<String>('rec-source-${platform.id}'),
    title: '${index + 1}. ${platform.label}',
    subtitle: platform.desc,
    onTap: () => apply(sources.toggle(platform)),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _ArrowTap(
          up: true,
          dark: dark,
          onTap: canUp
              ? () => apply(_moveSource(sources, index, index - 1))
              : null,
        ),
        _ArrowTap(
          up: false,
          dark: dark,
          onTap: canDown
              ? () => apply(_moveSource(sources, index, index + 1))
              : null,
        ),
        const SizedBox(width: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 禁用态吸收点击，防止穿透到父级 IosListRow 触发无意义的切换回调。
          onTap: switchEnabled ? null : () {},
          child: IosSwitch(
            value: on,
            enabled: switchEnabled,
            onChanged: (_) => apply(sources.toggle(platform)),
          ),
        ),
      ],
    ),
  );
}

MusicSources _moveSource(MusicSources sources, int from, int to) {
  final list = <MusicPlatform>[...sources.order];
  final moving = list.removeAt(from);
  list.insert(to, moving);
  return sources.reorder(list);
}

/// 来源表里的排序箭头：可用时是正文色，到头了变浅且不响应点击。
class _ArrowTap extends StatelessWidget {
  const _ArrowTap({required this.up, required this.dark, this.onTap});

  final bool up;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: up ? '上移' : '下移',
      child: SizedBox(
        width: 36,
        height: 44,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 禁用态用空回调吸收手势，避免穿透到父级 IosListRow 误切换平台开关。
          onTap: onTap ?? () {},
          child: Center(
            child: Icon(
              up ? AppIcons.chevronUp : AppIcons.chevronDown,
              size: 18,
              color: enabled ? MeiloSkin.text(dark) : MeiloSkin.faint(dark),
            ),
          ),
        ),
      ),
    );
  }
}

double _track(BuildContext context, double table) {
  final base =
      SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
  return base - MeiloType.defaultTracking + table;
}
