import 'package:flutter/material.dart';

import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../downloads.dart';
import 'ios/kit.dart';
import 'pressable.dart';

/// 底栏上方那条「正在下载」胶囊（2026-11-05）。
///
/// 下载入口散在专辑页 / 歌单页 / 播放页三处，进度却只有在 设置 → 下载与缓存
/// 里看得到 —— 点完「下载全部」等于把任务丢进黑洞。这条胶囊只在真有任务在跑
/// 时出现，点开是任务表，可以单个停。
class DownloadBadge extends StatelessWidget {
  const DownloadBadge({
    super.key,
    required this.task,
    required this.more,
    required this.dark,
    required this.onTap,
  });

  final DownloadTask task;

  /// 除这一条之外还在排队的任务数；0 时不显示「+N」。
  final int more;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = iosAccent(context);
    final tracking = iosTracking(context);
    // 单集下载在「还不知道总字节」时没有百分比可报：此时传 null 让转圈保持
    // 不定进度，别把一条永远停在 0% 的进度条摆给用户看。已经停下 / 下完的
    // 任务不给 null —— 不定进度条会一直转，看起来像还在跑。
    final known = task.isSingle
        ? (task.expectedBytes ?? 0) > 0
        : task.total > 0;
    final double? barValue = known
        ? task.progressRatio
        : (task.running ? null : task.progress);
    return Pressable(
      onTap: onTap,
      builder: (context, pressed) => AnimatedScale(
        scale: pressed ? 0.97 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Container(
          // 左右各让 16dp：胶囊贴着屏幕边缘时，长标题会顶到刘海 / 圆角上。
          margin: const EdgeInsets.symmetric(horizontal: 16),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width - 32,
          ),
          padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
          decoration: BoxDecoration(
            color: MeiloSkin.card(dark).withValues(alpha: dark ? 0.92 : 0.94),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: MeiloSkin.hairline(dark)),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 14,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  value: barValue,
                  strokeWidth: 2,
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              // 书名 + 失败原因都可能很长：给它一个可收缩的槽位并单行省略，
              // 不让标题把胶囊撑出屏幕（原来 Row 里是裸 Text，只能硬顶）。
              Flexible(
                child: Text(
                  '正在下载 · ${task.statusText}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.caption1(tracking).copyWith(
                    color: MeiloSkin.text(dark),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (more > 0)
                Text(
                  ' +$more',
                  style: MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 点胶囊弹出来的任务表：在跑的在上面，跑到一半停下的排在后面，
/// 已经下完的不列（一次「下载全部」几百首，全堆上来没法看）。
Future<void> showDownloadTasksSheet(
  BuildContext context, {
  required DownloadManager downloads,
  required bool dark,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (BuildContext ctx) =>
        _DownloadTasksSheet(downloads: downloads, dark: dark),
  );
}

class _DownloadTasksSheet extends StatelessWidget {
  const _DownloadTasksSheet({required this.downloads, required this.dark});

  final DownloadManager downloads;
  final bool dark;

  static bool _visible(DownloadTask t) =>
      t.running || (!t.isComplete && t.processed > 0);

  @override
  Widget build(BuildContext context) {
    final tracking = iosTracking(context);
    final accent = iosAccent(context);
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: MeiloSkin.card(dark),
          borderRadius: BorderRadius.circular(20),
        ),
        child: ListenableBuilder(
          listenable: downloads,
          builder: (context, _) {
            final tasks = downloads.tasks.where(_visible).toList();
            tasks.sort(
              (DownloadTask a, DownloadTask b) =>
                  (b.running ? 1 : 0).compareTo(a.running ? 1 : 0),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '下载任务',
                        style: MeiloType.style(
                          size: 17,
                          weight: FontWeight.w700,
                          color: MeiloSkin.text(dark),
                          tracking: tracking,
                        ),
                      ),
                    ),
                    if (tasks.any((DownloadTask t) => t.running))
                      // 不用裸 TextButton：M3 默认主题会给它一块紫底 + 水波纹，
                      // 在这张 iOS 卡片里像外挂控件。行尾动作统一走 IosRowAction。
                      IosRowAction(
                        label: '全部停止',
                        color: MeiloSkin.destructive(dark),
                        onTap: () {
                          for (final DownloadTask t in tasks) {
                            if (t.running) downloads.cancel(t.bookId);
                          }
                        },
                      ),
                  ],
                ),
                if (tasks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      '现在没有下载任务。专辑页或歌单页点「下载全部」就会出现在这里。',
                      style: MeiloType.caption1(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  )
                else
                  ConstrainedBox(
                    // 几百条任务也只占半屏，超出的自己滚。
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.5,
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final DownloadTask t in tasks)
                          _TaskRow(
                            task: t,
                            dark: dark,
                            accent: accent,
                            tracking: tracking,
                            onStop: () => downloads.cancel(t.bookId),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.dark,
    required this.accent,
    required this.tracking,
    required this.onStop,
  });

  final DownloadTask task;
  final bool dark;
  final Color accent;
  final double tracking;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.caption1(tracking).copyWith(
                    color: MeiloSkin.text(dark),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 状态文案也会带失败原因（可能一整句），给它一个上限并允许省略，
              // 长报错不该把标题和「停止」挤出卡片。
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  task.statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
              ),
              if (task.running) ...<Widget>[
                const SizedBox(width: 4),
                IosRowAction(
                  label: '停止',
                  color: MeiloSkin.destructive(dark),
                  onTap: onStop,
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              // 单曲任务按已收字节推进；原来固定用集数进度 progress，
              // 而单曲的 total/done 始终是 0/1，进度条就一直卡在 0%。
              // 总量未知时传 null 走不定进度，和上方圆形指示器保持一致。
              value: (task.isSingle && (task.expectedBytes ?? 0) <= 0)
                  ? null
                  : task.progressRatio,
              minHeight: 3,
              color: accent,
              backgroundColor: MeiloSkin.hairline(dark),
            ),
          ),
        ],
      ),
    );
  }
}
