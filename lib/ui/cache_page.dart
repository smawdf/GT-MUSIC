import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import '../app_mode.dart';
import '../audio_cache.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/motion.dart';
import '../downloads.dart';
import '../preload.dart';
import 'confirm_sheet.dart';
import 'ios/kit.dart';
import 'pressable.dart';
import 'toast.dart';

/// 把字节数说成人话。列表里每行都要出现，所以别用 intl。
String formatCacheBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

/// 预加载档位的人话：0 就是关，其余按档位数报。
///
/// 单位跟着内容模式走 —— 预加载不只给听书用，音乐模式下一档就是下面一首歌；
/// 听书的「回」摆在音乐里会让人以为只对有声书生效。
String preloadLabel(int ahead, {bool music = false}) {
  if (ahead <= 0) return '关闭';
  return '$ahead ${music ? '首' : '回'}';
}

int _cachePercent(int bytes, int total) =>
    total <= 0 ? 0 : (bytes * 100 / total).round().clamp(0, 100);

/// 音频缓存容量：有限预算时显示进度与百分比，不限时只显示文字。
/// 数据变化走隐式动画；减动效时时长归零，直接落终值。
class _CacheCapacityBar extends StatelessWidget {
  const _CacheCapacityBar({
    required this.audioBytes,
    required this.budgetMb,
  });

  final int audioBytes;
  final int budgetMb;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final unlimited = budgetMb <= 0;
    final capacityBytes = budgetMb * 1024 * 1024;
    final occupied = unlimited || audioBytes <= 0
        ? 0.0
        : (audioBytes / capacityBytes).clamp(0.0, 1.0).toDouble();
    final warm = !unlimited && occupied >= 0.8;
    final audioColor = warm ? const Color(0xFFF59E0B) : iosAccent(context);
    final duration = Motion.reduced(context)
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final captionStyle = MeiloType.caption1(iosTracking(context)).copyWith(
      color: MeiloSkin.sub(dark),
    );

    if (unlimited) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Semantics(
          container: true,
          label: '音频缓存',
          value: '音频缓存不限',
          child: Text(
            '音频缓存不限',
            style: captionStyle,
          ),
        ),
      );
    }

    final status = '${_cachePercent(audioBytes, capacityBytes)}%';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            container: true,
            label: '音频缓存占用',
            value: status,
            child: ExcludeSemantics(
              child: SizedBox(
                height: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: MeiloSkin.segmentTrack(dark),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        widthFactor: occupied,
                        heightFactor: 1.0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: audioColor),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  '音频 ${formatCacheBytes(audioBytes)} / ${cacheBudgetLabel(budgetMb)}',
                  style: captionStyle,
                ),
                Text(status, style: captionStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 预加载后面几首/ 几回（单位随内容模式）。
///
/// 版式照 Apple Music 的设置页：一句标题在左、当前值在右，横轴另起一行压在
/// 同一段列表里。滑杆用 [IosSlider] 而不只是 Material 的 Slider —— 后者自带
/// 刻度、value indicator 气泡和 32dp 的 overlay，铺在 44dp 的行里会顶出行间距。
///
/// 档位仍然是 0〜kMaxPreloadAhead 的整数：IosSlider 没有 divisions，取整落在
/// 回调里做，同档位不重复上报（拖动时它会连续回调）。
class PreloadSlider extends StatelessWidget {
  const PreloadSlider({
    super.key,
    required this.ahead,
    required this.onChanged,
  });

  final int ahead;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final tracking = iosTracking(context);
    final muted = MeiloSkin.sub(dark);
    final on = ahead > 0;
    final music = ModeScope.isMusic(context);
    final unit = music ? '首' : '回';
    final title = '预加载后面几$unit';

    return IosPlainList(
      dark: dark,
      children: [
        IosListRow(
          title: title,
          trailing: Text(
            preloadLabel(ahead, music: music),
            style: MeiloType.body(tracking).copyWith(
              fontWeight: FontWeight.w600,
              color: on ? iosAccent(context) : muted,
            ),
          ),
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 读屏要念出「预加载后面几首，3 首」：滑动本身没有文字，不给语义就
              // 只剩一个没有名字的轨道。
              Semantics(
                label: title,
                value: preloadLabel(ahead, music: music),
                child: IosSlider(
                  value: ahead.toDouble(),
                  min: 0,
                  max: kMaxPreloadAhead.toDouble(),
                  step: 1,
                  valueLabel: (v) => v.round() == 0
                      ? '关闭'
                      : '${v.round()} $unit',
                  onChanged: (value) {
                    final next = value.round();
                    if (next != ahead) onChanged(next);
                  },
                ),
              ),
              Row(
                children: [
                  Text(
                    '0',
                    style: MeiloType.caption1(tracking).copyWith(color: muted),
                  ),
                  const Spacer(),
                  Text(
                    '$kMaxPreloadAhead $unit',
                    style: MeiloType.caption1(tracking).copyWith(color: muted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 缓存板块第二行：当前占用 + 清空。
///
/// 清空是会丢数据的动作，颜色走 [MeiloSkin.destructive]（这套皮肤里唯一的
/// 「要注意」色）；没东西可清时降到 faint 并且点不动，而不是弹一个「确定吗」
/// —— 没有缓存时连确认都多余。
class CacheUsageRow extends StatelessWidget {
  const CacheUsageRow({
    super.key,
    required this.usage,
    required this.clearing,
    required this.onClear,
    this.onRetry,
    this.budgetMb = 512,
  });

  /// null = 还在统计。
  final CacheUsage? usage;
  final bool clearing;
  final VoidCallback onClear;
  final VoidCallback? onRetry;
  final int budgetMb;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final current = usage;
    final failed = onRetry != null;
    final empty = !failed && (current == null || current.isEmpty);
    final blocked = failed || empty || clearing;
    // 单位跟着内容模式走：缓存下来的每一个文件在音乐模式里是一首歌（首），
    // 在听书模式里是一回（集）。全站只有一个量词会让人以为「缓存只属于听书」。
    final unit = ModeScope.isMusic(context) ? '首' : '集';

    return IosPlainList(
      dark: dark,
      children: [
        IosListRow(
          leading: IosGlyph(AppIcons.download),
          title: '已缓存',
          subtitle: failed
              ? '统计失败，点击重试'
              : current == null
                  ? '统计中…'
                  : '${current.count} $unit · ${formatCacheBytes(current.bytes)}',
          onTap: onRetry,
          trailing: IosRowAction(
            label: clearing ? '正在清空…' : '清空',
            onTap: blocked ? null : onClear,
            color: blocked
                ? MeiloSkin.faint(dark)
                : MeiloSkin.destructive(dark),
          ),
          footer: failed || current == null
              ? null
              : _CacheCapacityBar(
                  audioBytes: current.bytes,
                  budgetMb: budgetMb,
                ),
        ),
      ],
    );
  }
}

/// 缓存上限的人话：0 是「不限」，≥1024 按 GB 报。
String cacheBudgetLabel(int mb) {
  if (mb <= 0) return '不限';
  if (mb >= 1024) return '${mb ~/ 1024} GB';
  return '$mb MB';
}

/// 音频缓存上限：五档弹层（256 MB / 512 MB / 1 GB / 2 GB / 不限）。
///
/// 档位真值在 [AppState.audioCacheBudgetMb]，写回时由它同步
/// [AudioCache.maxBudgetBytes] 并立刻按新预算收一遍 —— 这一行只负责选。
class CacheBudgetRow extends StatelessWidget {
  const CacheBudgetRow({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// 与 `kCacheBudgetMbChoices` 同序：四档具体额度 + 0（不限）。
  static const List<int> choices = <int>[256, 512, 1024, 2048, 0];

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final current = choices.contains(value) ? value : choices[1];
    return IosPlainList(
      dark: dark,
      children: <Widget>[
        IosListRow(
          leading: const IosGlyph(AppIcons.download),
          title: '音频缓存上限',
          subtitle: current <= 0 ? '不限制空间，保留全部已缓存音频' : '超出上限后自动清理较久未播的缓存',
          trailing: IosPopUpButton<int>(
            options: choices,
            selected: current,
            labelOf: cacheBudgetLabel,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// 一块「附属缓存」（封面图 / 歌词）的占用与清理。
///
/// 不并进 [CacheUsageRow]：那一条报的是**音频**缓存（集数与体积，和
/// [AudioCache] 的预算直接挂钩），而封面与歌词是另一批文件、另一种单位
/// （张 / 首）—— 混成一行会让「已缓存 37 集 · 21 MB」变得说不清是什么。
///
/// 占用靠注入的 [load] 现算：真实链路读磁盘，测试里换成假数据，免得在
/// widget 测试的假时钟里等真实文件 IO。
class CacheBucketRow extends StatefulWidget {
  const CacheBucketRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.load,
    required this.clear,
    required this.clearActionKey,
    this.unit = '项',
  });

  final IconData icon;
  final String title;

  /// 一句话说明这块缓存是干什么的。
  final String subtitle;
  final Future<CacheUsage> Function() load;
  final Future<void> Function() clear;

  /// 清理按钮的 key（`cache-clear-cover` / `cache-clear-lyric`）。
  final Key clearActionKey;
  final String unit;

  @override
  State<CacheBucketRow> createState() => _CacheBucketRowState();
}

class _CacheBucketRowState extends State<CacheBucketRow> {
  CacheUsage? _usage;
  bool _loading = true;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<CacheUsage?> _reload() async {
    if (!_loading) setState(() => _loading = true);
    CacheUsage? usage;
    try {
      usage = await widget.load();
    } catch (_) {
      usage = null;
    }
    if (!mounted) return null;
    setState(() {
      _loading = false;
      if (usage != null) _usage = usage;
    });
    return usage;
  }

  Future<void> _clear() async {
    if (_clearing) return;
    HapticFeedback.mediumImpact();
    final freed = _usage?.bytes ?? 0;
    setState(() => _clearing = true);
    CacheUsage? remaining;
    try {
      await widget.clear();
      if (!mounted) return;
      remaining = await _reload();
    } catch (_) {
      // 清理或复查失败都不能再报「已清空」；不清空本地统计，用户可以重试。
    }
    if (!mounted) return;
    setState(() => _clearing = false);
    final actuallyFreed =
        remaining == null ? 0 : (freed - remaining.bytes).clamp(0, freed);
    if (remaining == null || remaining.bytes > 0) {
      showToast('${widget.title}未清空，请重试');
    } else {
      showToast(
        actuallyFreed <= 0
            ? '${widget.title}已清空'
            : '${widget.title}已清空，腾出 ${formatCacheBytes(actuallyFreed)}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = iosIsDark(context);
    final current = _usage;
    final failed = current == null && !_loading;
    final blocked = _loading || current == null || current.isEmpty || _clearing;
    // 占用写进副标（`张 · 大小`），行尾只留那一颗动作键。
    //
    // 早先两者挤在 trailing 里：窄屏上 118dp 的数字被截成「23 张 · 1…」，
    // 「清理」两个字也跟着贴到屏幕边缘。副标本来就是「这一行是什么、占多少」
    // 的位置，数字放这儿既读得全，也不跟按钮抢宽度。
    final usageText = current == null
        ? (failed ? '统计失败，点击重试' : '正在统计…')
        : '当前 ${current.count} ${widget.unit} · '
              '${formatCacheBytes(current.bytes)}';
    return IosPlainList(
      dark: dark,
      children: <Widget>[
        IosListRow(
          leading: IosGlyph(widget.icon),
          title: widget.title,
          subtitle: '${widget.subtitle}$usageText。',
          onTap: failed ? _reload : null,
          trailing: KeyedSubtree(
            key: widget.clearActionKey,
            child: IosRowAction(
              label: _clearing ? '正在清理…' : '清理',
              onTap: blocked ? null : _clear,
              color: blocked
                  ? MeiloSkin.faint(dark)
                  : MeiloSkin.destructive(dark),
            ),
          ),
        ),
      ],
    );
  }
}

/// 正在下载 / 最近下过的任务列表（设置 → 下载与缓存）。
///
/// 听书整本与「下载全部」共用同一个 [DownloadManager] 队列；这里把它摊开：
/// 支持单条暂停、全部暂停，以及长按/多选后批量删除（连本地文件一起删）。
class DownloadTasksCard extends StatefulWidget {
  const DownloadTasksCard({super.key, required this.downloads, this.onChanged});

  final DownloadManager downloads;

  /// 删除任务（以及随之删除的本地文件）后通知外层重算缓存占用。
  final VoidCallback? onChanged;

  @override
  State<DownloadTasksCard> createState() => _DownloadTasksCardState();
}

class _DownloadTasksCardState extends State<DownloadTasksCard> {
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  Future<void> _deleteSelected(BuildContext context) async {
    final activeKeys = <String>{
      for (final t in widget.downloads.tasks) t.bookId,
    };
    final keys = _selected.intersection(activeKeys).toList(growable: false);
    if (keys.isEmpty) return;
    final ok = await confirmDestructive(
      context,
      title: '删除 ${keys.length} 个下载任务？',
      message: '会同时删除本地已下载的文件，不可恢复。',
      action: '删除',
    );
    if (!ok || !mounted) return;
    setState(() {
      _selected.clear();
      _selecting = false;
    });
    await widget.downloads.deleteTasks(keys);
    widget.onChanged?.call();
    HapticFeedback.mediumImpact();
  }

  void _resume(DownloadTask task) {
    if (task.isBatch) {
      widget.downloads.resume(task);
      return;
    }
    if (task.isSingle) {
      final ep = task.single!.first;
      widget.downloads.startSingle(
        bookId: task.storageBookId,
        rid: ep.rid,
        title: task.title,
      );
    } else {
      widget.downloads.start(task.bookId);
    }
  }

  Widget _progressBar(DownloadTask task, Color accent, Color track) {
    // 单集下载按字节算（progressRatio），整本才按集数；两者都要求「已知总量」。
    // 还不知道总字节 / 还没清点完时给 null —— 不定进度条，而不是一条永远 0%。
    // 已经停下 / 下完的任务不给 null：不定进度条会一直转，看起来像还在跑。
    final known = task.isSingle
        ? (task.expectedBytes ?? 0) > 0
        : task.total > 0;
    final double? value = known
        ? task.progressRatio
        : (task.running ? null : task.progress);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          height: 5,
          child: DecoratedBox(
            decoration: BoxDecoration(color: track),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AnimatedFractionallySizedBox(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                widthFactor: (value ?? 0.25).clamp(0.0, 1.0),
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
    );
  }

  Widget _action(String label, VoidCallback? onTap, {Color? color}) {
    final tracking = iosTracking(context);
    final dark = iosIsDark(context);
    return Pressable(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap();
            },
      builder: (context, pressed) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          label,
          style: MeiloType.footnote(tracking).copyWith(
            color: onTap == null
                ? MeiloSkin.faint(dark)
                : (color ?? iosAccent(context)),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.downloads,
      builder: (context, _) {
        final tasks = widget.downloads.tasks;
        if (tasks.isEmpty) return const SizedBox.shrink();
        final keys = <String>{for (final t in tasks) t.bookId};
        final activeSelected = _selected.intersection(keys);
        final dark = iosIsDark(context);
        final tracking = iosTracking(context);
        final muted = MeiloSkin.sub(dark);
        final anyRunning = tasks.any((t) => t.running);
        final selectedCount = activeSelected.length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _selecting ? '已选 $selectedCount 项' : '下载任务',
                      style: MeiloType.body(tracking).copyWith(
                        fontWeight: FontWeight.w600,
                        color: MeiloSkin.text(dark),
                      ),
                    ),
                  ),
                  if (_selecting) ...<Widget>[
                    _action('全选', () {
                      HapticFeedback.selectionClick();
                      setState(() => _selected.addAll(keys));
                    }),
                    _action(
                      '删除',
                      selectedCount == 0
                          ? null
                          : () => _deleteSelected(context),
                      color: MeiloSkin.destructive(dark),
                    ),
                    _action('取消', () {
                      setState(() {
                        _selecting = false;
                        _selected.clear();
                      });
                    }),
                  ] else ...<Widget>[
                    if (anyRunning)
                      _action('全部暂停', () => widget.downloads.cancelAll()),
                    _action('选择', () {
                      setState(() => _selecting = true);
                    }),
                  ],
                ],
              ),
            ),
            IosPlainList(
              dark: dark,
              children: <Widget>[
                for (final task in tasks)
                  IosListRow(
                    leading: _selecting
                        ? Icon(
                            _selected.contains(task.bookId)
                                ? AppIcons.selectCircleFilled
                                : AppIcons.selectCircle,
                            size: 20,
                            color: _selected.contains(task.bookId)
                                ? iosAccent(context)
                                : muted,
                          )
                        : Icon(
                            AppIcons.download,
                            size: IosKit.iconSize,
                            color: muted,
                          ),
                    title: task.title,
                    subtitle: task.statusText,
                    footer: _progressBar(
                      task,
                      iosAccent(context),
                      MeiloSkin.segmentTrack(dark),
                    ),
                    onTap: _selecting
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              if (!_selected.remove(task.bookId)) {
                                _selected.add(task.bookId);
                              }
                            });
                          }
                        : null,
                    onLongPress: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selecting = true;
                        _selected.add(task.bookId);
                      });
                    },
                    trailing: _selecting
                        ? null
                        : task.running
                        ? Semantics(
                            button: true,
                            label: '暂停下载',
                            child: Pressable(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                widget.downloads.cancel(task.bookId);
                              },
                              builder: (context, pressed) => SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(
                                  child: Icon(
                                    AppIcons.pause,
                                    size: 20,
                                    color: pressed
                                        ? MeiloSkin.text(dark)
                                        : muted,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : task.isComplete
                        ? Icon(AppIcons.checkCircle, size: 20, color: muted)
                        : Semantics(
                            button: true,
                            label: '继续下载',
                            child: Pressable(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                _resume(task);
                              },
                              builder: (context, pressed) => SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(
                                  child: Icon(
                                    AppIcons.play,
                                    size: 20,
                                    color: pressed
                                        ? MeiloSkin.text(dark)
                                        : muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
