import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import 'confirm_sheet.dart';
import 'ios/kit.dart';

/// 「数据与存储」页的三段列表。
///
/// 拆成独立文件而不是塞进 settings.dart：那一页已经 900 多行，且这里的三段
/// 只吃纯数据（计数 + 回调），没有任何 SettingsView 的内部状态 —— 分开后可以
/// 直接 pump 出来验证「空历史时清空按钮点不动」这类行为。
///
/// 文案统一口径：副标题是一句完整的说明（带句号），行尾才是当前值。整站设置页
/// 都按这个来，用户扫一眼不用分辨哪句是状态、哪句是解释。

/// 收听统计：历史、收藏、本次会话加载到的内容、本地曲目。
///
/// 首屏数字滚动只在卡片第一次挂载时跑一遍；之后的刷新直接写终值，避免每次
/// 文件导出 / 缓存统计回来都把已经看过的数字重新数一遍。
class DataSummaryCard extends StatefulWidget {
  const DataSummaryCard({
    super.key,
    required this.historyCount,
    required this.favCount,
    required this.libraryCount,
    required this.episodeCount,
    this.playlistCount,
    this.downloadCount,
    this.localCount,
  });

  final int historyCount;
  final int favCount;
  final int libraryCount;
  final int episodeCount;

  /// 自建歌单条数；null 时不渲染那一行（老调用点没有这个数据源）。
  final int? playlistCount;

  /// 已下载到本地的曲目数；null 时同样不渲染。
  final int? downloadCount;

  /// 本机扫描 / 导入的曲目数；null 时不渲染「本地音乐」那一行。
  final int? localCount;

  @override
  State<DataSummaryCard> createState() => _DataSummaryCardState();
}

class _DataSummaryCardState extends State<DataSummaryCard> {
  bool _animateOnce = true;

  static const Duration _countDuration = Duration(milliseconds: 280);
  static const int _staggerStep = 35;

  /// 每项淡入只做轻微位移（不碰布局）；进度由 TweenAnimationBuilder 推，
  /// 单个数字 280ms 到终值，错峰淡入 35ms/项，不重复播放。
  Widget _animatedValue(
    BuildContext context,
    double progress,
    int index,
    int value,
    String suffix, {
    String? tail,
  }) {
    final appear = ((progress * _countDuration.inMilliseconds / _staggerStep) -
            index)
        .clamp(0.0, 1.0)
        .toDouble();
    final shown = (value * progress).round();
    final text = tail == null
        ? '$shown$suffix'
        : '$shown$suffix · ${tail.split(' ').first} 首';
    return Opacity(
      opacity: appear,
      child: Transform.translate(
        offset: Offset(0, 4 * (1 - appear)),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MeiloType.body(iosTracking(context))
              .copyWith(color: MeiloSkin.sub(iosIsDark(context))),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    final animate = _animateOnce && !reduced;
    if (_animateOnce) _animateOnce = false;
    // 减动效 / 后续刷新都把动画挂到终值：TweenAnimationBuilder 不会重新起跳。
    final begin = animate ? 0.0 : 1.0;
    final dark = iosIsDark(context);
    final accent = iosAccent(context);
    Widget progressiveList(double progress) {
      final historyCount = widget.historyCount;
      final favCount = widget.favCount;
      final libraryCount = widget.libraryCount;
      final episodeCount = widget.episodeCount;
      final localCount = widget.localCount;
      final playlistCount = widget.playlistCount;
      final downloadCount = widget.downloadCount;
      return IosPlainList(
        dark: dark,
        children: <Widget>[
        _statRow(
          context,
          icon: AppIcons.history,
          title: '收听历史',
          // 「最多 30 条」不是随口写的：AppState.touchHistory 里就是 30。
          subtitle: '最多保留 30 条。',
          value: _animatedValue(context, progress, 0, historyCount, ' 条'),
          accent: accent,
          dark: dark,
        ),
        _statRow(
          context,
          icon: AppIcons.favorite,
          title: '收藏内容',
          value: _animatedValue(context, progress, 1, favCount, ' 条'),
          accent: accent,
          dark: dark,
        ),
        _statRow(
          context,
          icon: AppIcons.books,
          title: '会话曲库',
          subtitle: '本次已加载内容，重启后重新获取。',
          dualCount: true,
          value: _animatedValue(
            context,
            progress,
            2,
            libraryCount,
            ' 项',
            tail: '$episodeCount 首',
          ),
          accent: accent,
          dark: dark,
        ),
        if (localCount != null)
          _statRow(
            context,
            icon: AppIcons.musicNote,
            title: '本地音乐',
            subtitle: '本机扫描与导入的音频。',
            value: _animatedValue(context, progress, 3, localCount, ' 首'),
            accent: accent,
            dark: dark,
          ),
        if (playlistCount != null)
          _statRow(
            context,
            icon: AppIcons.playlistPlay,
            title: '自建歌单',
            subtitle: '存在本机，随备份一起走。',
            value: _animatedValue(context, progress, 4, playlistCount, ' 个'),
            accent: accent,
            dark: dark,
          ),
        if (downloadCount != null)
          _statRow(
            context,
            icon: AppIcons.downloadDone,
            title: '已下载',
            subtitle: '离线可播，清空音频缓存时会一并移除。',
            value: _animatedValue(context, progress, 5, downloadCount, ' 首'),
            accent: accent,
            dark: dark,
          ),
        ],
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: begin, end: 1),
      duration: animate ? _countDuration : Duration.zero,
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) => progressiveList(progress),
    );
  }

  Widget _statRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    required Widget value,
    required Color accent,
    required bool dark,
    bool dualCount = false,
  }) {
    final compact = MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 14;
    if (compact && dualCount) {
      return IosListRow(
        leading: IosGlyph(icon),
        title: title,
        subtitle: subtitle,
        footer: Align(
          alignment: Alignment.centerRight,
          child: value,
        ),
      );
    }
    return IosListRow(
      leading: IosGlyph(icon),
      title: title,
      subtitle: subtitle,
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 150),
        child: value,
      ),
    );
  }
}

/// 备份与恢复：导出到剪贴板、从剪贴板恢复。
///
/// 两方面都没做「自动备份到文件」：Android 的存储权限在车机/模拟器上经常给不到，
/// 而剪贴板是所有机型都通的路 —— 用户自己粘到微信里就是一次云备份。
///
/// 从 2026-11 起备份带内容数据段：断点、收藏的书、收听历史、音乐库收藏一起走
/// （见 SettingsBackup.contentPrefixes）。账号 cookie 与自建库密码仍然不进备份。
class BackupCard extends StatelessWidget {
  const BackupCard({
    super.key,
    required this.exporting,
    required this.importing,
    required this.onExport,
    required this.onImport,
    this.onExportFile,
    this.onImportFile,
  });

  final bool exporting;
  final bool importing;
  final VoidCallback onExport;
  final VoidCallback onImport;

  /// 存成 .json 文件 / 从文件恢复。为 null 时不渲染那两行（旧调用点）。
  ///
  /// 剪贴板那条路适合「换机时粘到微信里」，但一份带收藏与历史的备份能有
  /// 几十 KB —— 剪贴板里丢了就只能重来。文件那条路更耐放，两条并存。
  final VoidCallback? onExportFile;
  final VoidCallback? onImportFile;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final accent = iosAccent(context);
    final busy = exporting || importing;
    return IosPlainList(
      dark: dark,
      children: <Widget>[
        IosListRow(
          leading: IosGlyph(AppIcons.upload),
          title: '备份设置与数据',
          subtitle: '设置、进度、收藏、收听历史一起导出成 JSON。',
          trailing: IosRowAction(
            label: exporting ? '正在导出…' : '复制',
            color: busy ? MeiloSkin.faint(dark) : accent,
            onTap: busy ? null : onExport,
          ),
        ),
        IosListRow(
          leading: IosGlyph(AppIcons.restore),
          title: '恢复设置与数据',
          subtitle: '粘贴后覆盖本机的设置、进度与收藏，不合并。',
          trailing: IosRowAction(
            label: importing ? '正在恢复…' : '粘贴',
            color: busy ? MeiloSkin.faint(dark) : accent,
            onTap: busy ? null : onImport,
          ),
        ),
        if (onExportFile != null)
          KeyedSubtree(
            key: const ValueKey<String>('data-export-file'),
            child: IosListRow(
              leading: IosGlyph(AppIcons.upload),
              title: '导出到文件',
              subtitle: '存成 gt_listen_backup.json，可放到网盘或电脑上。',
              trailing: IosRowAction(
                label: exporting ? '正在导出…' : '导出',
                color: busy ? MeiloSkin.faint(dark) : accent,
                onTap: busy ? null : onExportFile,
              ),
            ),
          ),
        if (onImportFile != null)
          KeyedSubtree(
            key: const ValueKey<String>('data-import-file'),
            child: IosListRow(
              leading: IosGlyph(AppIcons.restore),
              title: '从文件恢复',
              subtitle: '选一个 .json 备份，覆盖本机设置与数据。',
              trailing: IosRowAction(
                label: importing ? '正在恢复…' : '选择',
                color: busy ? MeiloSkin.faint(dark) : accent,
                onTap: busy ? null : onImportFile,
              ),
            ),
          ),
      ],
    );
  }
}

/// 清空收听历史。和缓存清理一样：没有可清的东西就置灰且点不动。
///
/// 与缓存不同的是，历史清了没法再生成 —— 所以真点下去之前先确认一次
/// （空的时候仍然不问，那句「确定吗」本来就没有意义）。
class ClearHistoryRow extends StatelessWidget {
  const ClearHistoryRow({
    super.key,
    required this.count,
    required this.onClear,
  });

  final int count;
  final VoidCallback onClear;

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await confirmDestructive(
      context,
      title: '清空收听历史？',
      message: '将移除全部 $count 条收听记录，此操作无法撤销。收藏、缓存与进度不受影响。',
      action: '清空收听历史',
    );
    if (!context.mounted) return;
    if (ok) onClear();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final empty = count <= 0;
    return IosPlainList(
      dark: dark,
      children: <Widget>[
        IosListRow(
          // 行首走裸字形：红字只留给右侧动作，行首图标一律灰一档。
          leading: const IosGlyph(AppIcons.clear),
          title: '清空收听历史',
          subtitle: '不动收藏、缓存与断点。',
          trailing: IosRowAction(
            label: '清空',
            color: empty ? MeiloSkin.faint(dark) : MeiloSkin.destructive(dark),
            onTap: empty ? null : () => _confirmClear(context),
          ),
        ),
      ],
    );
  }
}

/// 清空听歌统计（「音乐回忆」的累计账本）。
///
/// 与「清空收听历史」分开：历史是最近听过什么，听歌统计是累计时长、常听曲目
/// 与艺人排行。用户想重来一遍音乐回忆时，不该被迫连收听历史一起丢掉。
class ClearListeningStatsRow extends StatelessWidget {
  const ClearListeningStatsRow({
    super.key,
    required this.count,
    required this.onClear,
  });

  final int count;
  final VoidCallback onClear;

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await confirmDestructive(
      context,
      title: '清空听歌统计？',
      message: '将清空「音乐回忆」中的时长与常听记录，收藏和歌单不受影响。',
      action: '清空统计',
    );
    if (!context.mounted) return;
    if (ok) onClear();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final empty = count <= 0;
    return KeyedSubtree(
      key: const ValueKey<String>('data-clear-stats'),
      child: IosPlainList(
        dark: dark,
        children: <Widget>[
          IosListRow(
            leading: const IosGlyph(AppIcons.equalizer),
            title: '清空听歌统计',
            subtitle: empty
                ? '暂无听歌统计记录'
                : '共 $count 条记录，清空后将重新统计',
            trailing: IosRowAction(
              // 空账本时行尾只说「无记录」而不是挂一个灰掉的「清空」：
              // 「数据与存储」里已经有「清空收听历史」那颗同名按钮，两个
              // 「清空」并排既会读错，查找与读屏也会指到错的那一行。
              label: empty ? '无记录' : '清空',
              color: empty
                  ? MeiloSkin.faint(dark)
                  : MeiloSkin.destructive(dark),
              onTap: empty ? null : () => _confirmClear(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「暂停记录听歌历史」的镜像开关。
///
/// 播放页那一份在「定时与隐私」里，可用户找隐私开关时更常翻「数据与存储」。
/// 两处写的是同一个 [AppState.pauseListeningHistory]，不存在两个值。
class PauseHistoryRow extends StatelessWidget {
  const PauseHistoryRow({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return IosPlainList(
      dark: dark,
      children: <Widget>[
        Semantics(
          container: true,
          toggled: value,
          label: '暂停记录听歌历史',
          child: MergeSemantics(
            child: IosListRow(
              leading: const IosGlyph(AppIcons.lock),
              title: '暂停记录听歌历史',
              subtitle: '开启后不写入最近播放与音乐回忆统计。',
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged(!value);
              },
              trailing: ExcludeSemantics(
                child: IgnorePointer(
                  child: IosSwitch(value: value, onChanged: onChanged),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 「恢复默认设置」：只复位开关与偏好，不动内容数据。
///
/// 与「清空缓存」「清空历史」不同，这一行不会删掉任何用户产出的东西
/// （账号、收藏、自建歌单、已下载文件全保留）—— 副标题必须把这句话说出来，
/// 否则没人敢点。
class ResetDefaultsRow extends StatelessWidget {
  const ResetDefaultsRow({super.key, required this.onReset});

  /// 已确认后的真正复位动作（由设置页拼 state + skin 两处）。
  final Future<void> Function() onReset;

  Future<void> _confirm(BuildContext context) async {
    final ok = await confirmDestructive(
      context,
      title: '恢复默认设置？',
      message: '播放、歌词、网络与外观开关回到出厂值。'
          '账号、收藏、自建歌单与已下载文件都会保留。',
      action: '恢复默认',
    );
    if (!ok || !context.mounted) return;
    await onReset();
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    return IosPlainList(
      dark: dark,
      children: <Widget>[
        IosListRow(
          leading: const IosGlyph(AppIcons.restore),
          title: '恢复默认设置',
          subtitle: '只重置开关与偏好，账号、收藏、歌单与下载都在。',
          trailing: IosRowAction(
            label: '恢复',
            color: MeiloSkin.destructive(dark),
            onTap: () => _confirm(context),
          ),
        ),
      ],
    );
  }
}
