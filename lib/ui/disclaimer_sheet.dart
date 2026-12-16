/// 免责声明底部表：首次启动确认 + 设置页随时查阅共用同一套 iOS 26 抽屉。
library;

import 'package:flutter/material.dart';

import '../app_info.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';

class DisclaimerClause {
  const DisclaimerClause({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;
}

/// GT Music 免责声明条款（与当前版本「无内置音源、纯自定义扩展播放器」定位一致）。
const List<DisclaimerClause> kDisclaimerClauses = <DisclaimerClause>[
  DisclaimerClause(
    icon: AppIcons.support,
    title: '软件性质与使用范围',
    body:
        'GT Music 为免费、非营利性质的本地与自定义扩展音频播放器，仅供个人学习、交流与技术研究使用，严禁用于任何商业用途或违反法律法规的场景。',
  ),
  DisclaimerClause(
    icon: AppIcons.source,
    title: '不内置音源与内容免责',
    body:
        '本应用安装包内不内置、不托管、不提供任何受版权保护的音频文件、直链或第三方音源脚本。您播放的在线内容均来自您自行导入或配置的外部脚本与公开接口。',
  ),
  DisclaimerClause(
    icon: AppIcons.books,
    title: '版权归属与合规责任',
    body:
        '通过本应用访问或解析的歌曲、歌词、封面等所有资源的著作权均归原权利人及对应平台所有。请尊重正版并支持创作者；使用前请确认符合当地法律法规，因不当使用引发的一切法律责任均由使用者自行承担。',
  ),
  DisclaimerClause(
    icon: AppIcons.checkCircle,
    title: '免费防骗提示',
    body:
        '本软件完全免费，无任何付费会员或收费解锁项。如您通过付费渠道购买本应用或所谓「整合会员版」，请立即申请退款并谨防上当受骗。',
  ),
  DisclaimerClause(
    icon: AppIcons.lock,
    title: '本地隐私与数据说明',
    body:
        '您的歌单收藏、播放历史、自定义音源脚本与平台登录凭证均仅保存在本机设备中。本应用不设自有云端账号服务器，不会主动收集或上传您的个人隐私数据。',
  ),
];

/// 打开免责声明抽屉。
///
/// - [requireAcceptance] 为 `true`（首次启动）时不可点击空白处、下滑或返回键跳过，
///   用户点击「我已阅读并同意」返回 `true`，点击「不同意并退出」返回 `false`。
/// - [requireAcceptance] 为 `false`（设置页查阅）时可自由关闭，返回 `null`。
Future<bool?> showDisclaimerSheet(
  BuildContext context, {
  bool requireAcceptance = false,
}) {
  return showIosModalSheet<bool>(
    context: context,
    isDismissible: !requireAcceptance,
    enableDrag: !requireAcceptance,
    builder: (context) =>
        DisclaimerSheet(requireAcceptance: requireAcceptance),
  );
}

class DisclaimerSheet extends StatelessWidget {
  const DisclaimerSheet({
    super.key,
    this.requireAcceptance = false,
  });

  final bool requireAcceptance;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final skin = SkinScope.maybeOf(context);
    final tracking = skin?.letterSpacing ?? MeiloType.defaultTracking;
    final accent = MeiloSkin.musicBrandAccent(context, override: skin?.accent);
    final size = MediaQuery.sizeOf(context);
    final ink = MeiloAccent.content(accent);

    final Widget sheet = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: size.height * 0.86),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (!requireAcceptance)
                IosSheetGrip(dark: dark)
              else
                const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '免责声明',
                            key: const ValueKey<String>('disclaimer-title'),
                            style: MeiloType.title3(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            requireAcceptance
                                ? '首次使用 GT Music $kAppVersionLabel 前请仔细阅读'
                                : 'GT Music $kAppVersionLabel · 使用条款与合规说明',
                            style: MeiloType.footnote(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ],
                      ),
                    ),
                    if (!requireAcceptance)
                      IosRowAction(
                        label: '关闭',
                        color: accent,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                  itemCount: kDisclaimerClauses.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final clause = kDisclaimerClauses[index];
                    return _ClauseCard(
                      dark: dark,
                      tracking: tracking,
                      accent: accent,
                      clause: clause,
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                child: requireAcceptance
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _ActionPill(
                            key: const ValueKey<String>('disclaimer-accept'),
                            label: '我已阅读并同意',
                            fill: accent,
                            ink: ink,
                            tracking: tracking,
                            onTap: () => Navigator.of(context).pop(true),
                          ),
                          const SizedBox(height: 8),
                          _ActionPill(
                            key: const ValueKey<String>('disclaimer-decline'),
                            label: '不同意并退出',
                            fill: IosSheetPlate.cardColor(context, dark),
                            ink: MeiloSkin.sub(dark),
                            borderColor:
                                IosSheetPlate.cardDividerColor(context, dark),
                            tracking: tracking,
                            onTap: () => Navigator.of(context).pop(false),
                          ),
                        ],
                      )
                    : _ActionPill(
                        key: const ValueKey<String>('disclaimer-close'),
                        label: '我知道了',
                        fill: accent,
                        ink: ink,
                        tracking: tracking,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!requireAcceptance) return sheet;
    return PopScope(canPop: false, child: sheet);
  }
}

class _ClauseCard extends StatelessWidget {
  const _ClauseCard({
    required this.dark,
    required this.tracking,
    required this.accent,
    required this.clause,
  });

  final bool dark;
  final double tracking;
  final Color accent;
  final DisclaimerClause clause;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: IosSheetPlate.cardColor(context, dark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusRowCover + 4),
        border: Border.all(
          color: IosSheetPlate.cardDividerColor(context, dark),
          width: 0.5,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(clause.icon, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  clause.title,
                  style: MeiloType.subheadline(tracking).copyWith(
                    fontWeight: FontWeight.w600,
                    color: MeiloSkin.text(dark),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  clause.body,
                  style: MeiloType.footnote(tracking).copyWith(
                    height: 1.55,
                    color: MeiloSkin.sub(dark),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    super.key,
    required this.label,
    required this.fill,
    required this.ink,
    required this.tracking,
    required this.onTap,
    this.borderColor,
  });

  final String label;
  final Color fill;
  final Color ink;
  final double tracking;
  final VoidCallback onTap;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: fill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeiloSkin.radiusRowCover + 4),
        side: borderColor == null
            ? BorderSide.none
            : BorderSide(color: borderColor!, width: 0.5),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MeiloSkin.radiusRowCover + 4),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Center(
            child: Text(
              label,
              style: MeiloType.subheadline(tracking).copyWith(
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
