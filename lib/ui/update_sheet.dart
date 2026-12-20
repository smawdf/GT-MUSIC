/// 应用内更新的两张底部表：检查更新 / 更新日志。
///
/// 两张表都坐在全 App 统一的半透明毛玻璃底衬上（[showIosModalSheet] +
/// [IosSheetPlate]），尺寸、圆角、抓手与播放页那三张表一致。
///
/// 分工：
/// - [showAppUpdateSheet]：当前版本 vs 最新版本、发布时间、包大小、更新说明，
///   「下载并安装」（实时进度 + 速度 + 取消 → 自动拉起系统安装器）与
///   「浏览器下载」兜底；已是最新时明确写出来。
/// - [showChangelogSheet]：GitHub Releases 时间线（版本徽章、当前/最新版标签、
///   日期、条目化说明），支持下拉刷新与出错重试。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app_info.dart';
import '../app_update.dart';
import '../core/meilo_accent.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/skin_controller.dart';
import 'ios/app_icons.dart';
import 'ios/kit.dart';
import 'ios/sheet.dart';
import 'toast.dart';

/// 检查更新表。检查结果已经拿到时用 [initialCheck] 传进来，避免重复请求。
///
/// [autoPrompt] 为 `true`（启动自动更新提醒）时提供「稍后提醒」与「跳过此版本」
/// 快捷操作；点「跳过此版本」会触发 [onSkipVersion] 并关闭弹窗。
Future<void> showAppUpdateSheet(
  BuildContext context, {
  required AppUpdateService service,
  AppUpdateCheck? initialCheck,
  bool autoPrompt = false,
  ValueChanged<String>? onSkipVersion,
}) {
  return showIosModalSheet<void>(
    context: context,
    builder: (context) => AppUpdateSheet(
      service: service,
      initialCheck: initialCheck,
      autoPrompt: autoPrompt,
      onSkipVersion: onSkipVersion,
    ),
  );
}

/// 更新日志表。
Future<void> showChangelogSheet(
  BuildContext context, {
  required AppUpdateService service,
}) {
  return showIosModalSheet<void>(
    context: context,
    builder: (context) => AppChangelogSheet(service: service),
  );
}

// ── 检查更新 ──────────────────────────────────────────────────────────────

class AppUpdateSheet extends StatefulWidget {
  const AppUpdateSheet({
    super.key,
    required this.service,
    this.initialCheck,
    this.autoPrompt = false,
    this.onSkipVersion,
  });

  final AppUpdateService service;
  final AppUpdateCheck? initialCheck;

  /// 是否来自启动时的自动更新提醒。
  final bool autoPrompt;

  /// 用户点击「跳过此版本」时的回调，入参为 GitHub Release tag。
  final ValueChanged<String>? onSkipVersion;

  @override
  State<AppUpdateSheet> createState() => _AppUpdateSheetState();
}

class _AppUpdateSheetState extends State<AppUpdateSheet> {
  AppUpdateCheck? _check;
  Object? _error;
  bool _loading = false;

  bool _preparingDownload = false;
  bool _downloading = false;
  bool _cancelling = false;
  AppDownloadCancelToken? _cancelToken;
  AppDownloadProgress? _progress;
  File? _file;

  /// 已经下载完成、但还没能拉起安装器（多半是没开「安装未知应用」）。
  bool _needPermission = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCheck;
    if (initial != null) {
      _check = initial;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    // 表被划走时顺手停掉下载：没人看着的进度条没有意义，还白耗流量。
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final check = await widget.service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _check = check;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  AppRelease? get _latest => _check?.latest;

  AppAsset? get _apk => _latest?.apk;

  Future<void> _openUrl(String url) async {
    final ok = await widget.service.openUrl(url);
    if (!mounted) return;
    if (!ok) showToast('没能打开浏览器，可手动访问 GitHub Releases');
  }

  /// 主按钮：没有安装包先下载，已有安装包就拉起安装器。
  Future<void> _downloadAndInstall() async {
    if (_preparingDownload || _downloading || _cancelling) return;
    final apk = _apk;
    if (apk == null) {
      showToast('这个版本没有可用的 APK 附件');
      return;
    }
    _preparingDownload = true;
    try {
      final existing = _file;
      if (existing != null && await existing.exists()) {
        if (!mounted) return;
        await _install(existing.path);
        return;
      }
      // 先问一次权限：没开就当场引导，别让用户白下几十兆再被系统拦下。
      final canInstall = await widget.service.canInstallPackages();
      if (!mounted) return;
      if (!canInstall) {
        setState(() => _needPermission = true);
        return;
      }
      await _startDownload(apk);
    } finally {
      _preparingDownload = false;
    }
  }

  Future<void> _downloadLanzouAndInstall(AppRelease release) async {
    if (_preparingDownload || _downloading || _cancelling) return;
    _preparingDownload = true;
    try {
      final existing = _file;
      if (existing != null && await existing.exists()) {
        if (!mounted) return;
        await _install(existing.path);
        return;
      }
      final canInstall = await widget.service.canInstallPackages();
      if (!mounted) return;
      if (!canInstall) {
        setState(() => _needPermission = true);
        return;
      }
      await _startLanzouDownload(release);
    } finally {
      _preparingDownload = false;
    }
  }

  Future<void> _startLanzouDownload(AppRelease release) async {
    if (_downloading || _cancelling) return;
    final token = AppDownloadCancelToken();
    setState(() {
      _downloading = true;
      _cancelling = false;
      _needPermission = false;
      _progress = const AppDownloadProgress(
        receivedBytes: 0,
        totalBytes: 0,
        bytesPerSecond: 0,
      );
      _cancelToken = token;
    });
    try {
      final file = await widget.service.downloadLanzou(
        release,
        cancelToken: token,
        onProgress: (progress) {
          if (!mounted || !identical(_cancelToken, token) || token.isCancelled) {
            return;
          }
          setState(() => _progress = progress);
        },
      );
      if (!mounted || !identical(_cancelToken, token)) return;
      if (token.isCancelled) throw const AppDownloadCancelled();
      setState(() {
        _file = file;
        _downloading = false;
        _cancelling = false;
        _cancelToken = null;
      });
      await _install(file.path);
    } on AppDownloadCancelled {
      if (!mounted || !identical(_cancelToken, token)) return;
      setState(() {
        _downloading = false;
        _cancelling = false;
        _cancelToken = null;
        _progress = null;
      });
      showToast('已取消下载');
    } catch (e) {
      if (!mounted || !identical(_cancelToken, token)) return;
      if (token.isCancelled) {
        setState(() {
          _downloading = false;
          _cancelling = false;
          _cancelToken = null;
          _progress = null;
        });
        showToast('已取消下载');
        return;
      }
      setState(() => _progress = null);
      final apk = release.apk;
      if (apk == null) {
        if (!mounted || !identical(_cancelToken, token)) return;
        setState(() {
          _downloading = false;
          _cancelling = false;
          _cancelToken = null;
        });
        showToast('下载失败：${_shortError(e)}');
        return;
      }
      showToast('蓝奏云不可用，自动改用 GitHub 下载');
      await _startDownload(apk, cancelToken: token);
    }
  }

  void _cancelDownload() {
    final token = _cancelToken;
    if (token == null || _cancelling) return;
    token.cancel();
    setState(() => _cancelling = true);
  }

  Future<void> _startDownload(
    AppAsset apk, {
    AppDownloadCancelToken? cancelToken,
  }) async {
    if (_cancelling) return;
    final token = cancelToken ?? AppDownloadCancelToken();
    if (!identical(_cancelToken, token)) {
      if (_downloading) return;
      setState(() {
        _downloading = true;
        _cancelling = false;
        _needPermission = false;
        _progress = const AppDownloadProgress(
          receivedBytes: 0,
          totalBytes: 0,
          bytesPerSecond: 0,
        );
        _cancelToken = token;
      });
    } else {
      setState(() {
        _cancelling = false;
        _progress = const AppDownloadProgress(
          receivedBytes: 0,
          totalBytes: 0,
          bytesPerSecond: 0,
        );
      });
    }
    try {
      final file = await widget.service.downloadAsset(
        apk,
        cancelToken: token,
        onProgress: (progress) {
          if (!mounted ||
              !identical(_cancelToken, token) ||
              token.isCancelled) {
            return;
          }
          setState(() => _progress = progress);
        },
      );
      if (!mounted || !identical(_cancelToken, token)) return;
      if (token.isCancelled) {
        setState(() {
          _downloading = false;
          _cancelling = false;
          _cancelToken = null;
          _progress = null;
        });
        showToast('已取消下载');
        return;
      }
      setState(() {
        _file = file;
        _downloading = false;
        _cancelling = false;
        _cancelToken = null;
      });
      // 下载完成自动拉起系统安装器 —— 用户点的是「下载并安装」，不是
      // 「下载完再研究一次怎么装」。
      await _install(file.path);
    } on AppDownloadCancelled {
      if (!mounted || !identical(_cancelToken, token)) return;
      setState(() {
        _downloading = false;
        _cancelling = false;
        _cancelToken = null;
        _progress = null;
      });
      showToast('已取消下载');
    } catch (e) {
      if (!mounted || !identical(_cancelToken, token)) return;
      setState(() {
        _downloading = false;
        _cancelling = false;
        _cancelToken = null;
        _progress = null;
      });
      showToast('下载失败：${_shortError(e)}');
    }
  }

  Future<void> _install(String path) async {
    final result = await widget.service.installApk(path);
    if (!mounted) return;
    if (result == 'ok') {
      setState(() => _needPermission = false);
      showToast('已交给系统安装器');
      return;
    }
    if (result == 'need_permission') {
      setState(() => _needPermission = true);
      return;
    }
    showToast(result);
  }

  String _shortError(Object error) => _friendlyError(error);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final accent = iosAccent(context);
    final size = MediaQuery.sizeOf(context);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: size.height * 0.86),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              IosSheetGrip(dark: dark),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        widget.autoPrompt ? '更新提醒' : '检查更新',
                        style: MeiloType.headline(tracking)
                            .copyWith(color: MeiloSkin.text(dark)),
                      ),
                    ),
                    IosRowAction(
                      label: widget.autoPrompt ? '稍后提醒' : '关闭',
                      color: accent,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: _children(dark, tracking, accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _children(bool dark, double tracking, Color accent) {
    if (_loading) {
      return <Widget>[
        const SizedBox(height: 24),
        Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: accent),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            '正在检查更新…',
            style: MeiloType.footnote(tracking)
                .copyWith(color: MeiloSkin.sub(dark)),
          ),
        ),
        const SizedBox(height: 24),
      ];
    }

    final error = _error;
    if (error != null) {
      return <Widget>[
        const SizedBox(height: 12),
        _NoticeCard(
          dark: dark,
          icon: AppIcons.cloudOff,
          title: '检查更新失败',
          message: _shortError(error),
        ),
        const SizedBox(height: 14),
        _SheetButton(
          label: '重试',
          icon: AppIcons.refresh,
          accent: accent,
          dark: dark,
          onTap: _load,
        ),
        const SizedBox(height: 8),
        _SheetButton(
          label: '在浏览器打开 Releases',
          icon: AppIcons.arrowUpRight,
          accent: accent,
          dark: dark,
          filled: false,
          onTap: () => _openUrl(kAppUpdateReleasesPageUrl),
        ),
      ];
    }

    final check = _check;
    final latest = _latest;
    if (check == null || latest == null) {
      return <Widget>[
        const SizedBox(height: 12),
        _NoticeCard(
          dark: dark,
          icon: AppIcons.inbox,
          title: '暂无发布记录',
          message: '当前暂无可用的正式版本，请稍后再试。',
        ),
        const SizedBox(height: 14),
        _SheetButton(
          label: '重新检查',
          icon: AppIcons.refresh,
          accent: accent,
          dark: dark,
          onTap: _load,
        ),
        const SizedBox(height: 8),
        _SheetButton(
          label: '在浏览器打开 Releases',
          icon: AppIcons.arrowUpRight,
          accent: accent,
          dark: dark,
          filled: false,
          onTap: () => _openUrl(kAppUpdateReleasesPageUrl),
        ),
      ];
    }

    final apk = latest.apk;
    final hasUpdate = check.hasUpdate;
    return <Widget>[
      _VersionCompareCard(
        dark: dark,
        tracking: tracking,
        localLabel: kAppVersionLabel,
        latest: latest,
        hasUpdate: hasUpdate,
      ),
      const SizedBox(height: 12),
      if (!hasUpdate)
        _NoticeCard(
          dark: dark,
          icon: AppIcons.checkCircleOutline,
          title: '当前已是最新版本',
          message:
              '你正在使用 $kAppVersionLabel，GitHub 上的最新正式版是 '
              '${latest.version.label}。',
        ),
      if (hasUpdate) ...<Widget>[
        if (_needPermission) _permissionPanel(dark, tracking, accent),
        if (_needPermission) const SizedBox(height: 10),
        if (_downloading) ...<Widget>[
          _DownloadProgressCard(
            dark: dark,
            tracking: tracking,
            progress: _progress,
            accent: accent,
          ),
          const SizedBox(height: 10),
          _SheetButton(
            label: _cancelling ? '正在取消…' : '取消下载',
            icon: AppIcons.close,
            accent: accent,
            dark: dark,
            filled: false,
            onTap: _cancelDownload,
          ),
        ] else ...<Widget>[
          _SheetButton(
            label: _file != null ? '立即安装' : '下载并安装',
            icon: _file != null ? AppIcons.downloadDone : AppIcons.downloading,
            accent: accent,
            dark: dark,
            onTap: latest.preferredLanzouUrl == null
                ? _downloadAndInstall
                : () => _downloadLanzouAndInstall(latest),
          ),
          const SizedBox(height: 8),
          _SheetButton(
            label: apk == null ? '浏览器打开 Releases' : '浏览器下载',
            icon: AppIcons.arrowUpRight,
            accent: accent,
            dark: dark,
            filled: false,
            onTap: () => _openUrl(apk?.downloadUrl ?? latest.htmlUrl),
          ),
          const SizedBox(height: 6),
          Text(
            '优先使用蓝奏云，失败时自动切换到 GitHub。',
            textAlign: TextAlign.center,
            style: MeiloType.caption1(tracking)
                .copyWith(color: MeiloSkin.faint(dark)),
          ),
          if (widget.autoPrompt && widget.onSkipVersion != null) ...<Widget>[
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                key: const ValueKey<String>('update-skip-version'),
                onPressed: () {
                  widget.onSkipVersion!(latest.tag);
                  Navigator.of(context).maybePop();
                },
                child: Text(
                  '跳过此版本 (${latest.version.label})',
                  style: MeiloType.footnote(tracking)
                      .copyWith(color: MeiloSkin.sub(dark)),
                ),
              ),
            ),
          ],
        ],
      ] else ...<Widget>[
        _SheetButton(
          label: '浏览器打开 Releases',
          icon: AppIcons.arrowUpRight,
          accent: accent,
          dark: dark,
          filled: false,
          onTap: () => _openUrl(latest.htmlUrl),
        ),
      ],
      const SizedBox(height: 16),
      _SectionLabel(text: '更新说明', dark: dark, tracking: tracking),
      const SizedBox(height: 6),
      _NotesBlock(notes: latest.noteLines, dark: dark, tracking: tracking),
    ];
  }

  Widget _permissionPanel(bool dark, double tracking, Color accent) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: dark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusRowCover + 4),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(AppIcons.lock, size: 18, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '需要允许「安装未知应用」',
                  style: MeiloType.subheadline(tracking)
                      .copyWith(color: MeiloSkin.text(dark)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _file != null
                ? '请在系统设置中允许安装未知应用，返回后轻点「立即安装」即可。'
                : '请在系统设置中允许安装未知应用，返回后轻点「立即安装」开始更新。',
            style: MeiloType.footnote(tracking)
                .copyWith(height: 1.5, color: MeiloSkin.sub(dark)),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _SheetButton(
                  label: '去开启',
                  icon: AppIcons.settings,
                  accent: accent,
                  dark: dark,
                  onTap: () async {
                    await widget.service.openInstallPermissionSettings();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SheetButton(
                  label: '立即安装',
                  icon: AppIcons.downloadDone,
                  accent: accent,
                  dark: dark,
                  filled: false,
                  onTap: _downloadAndInstall,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── 更新日志 ──────────────────────────────────────────────────────────────

class AppChangelogSheet extends StatefulWidget {
  const AppChangelogSheet({super.key, required this.service});

  final AppUpdateService service;

  @override
  State<AppChangelogSheet> createState() => _AppChangelogSheetState();
}

class _AppChangelogSheetState extends State<AppChangelogSheet> {
  List<AppRelease>? _releases;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final releases = await widget.service.fetchChangelog(refresh: refresh);
      if (!mounted) return;
      setState(() {
        _releases = releases;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final accent = iosAccent(context);
    final size = MediaQuery.sizeOf(context);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: size.height * 0.86),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              IosSheetGrip(dark: dark),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '更新日志',
                            style: MeiloType.headline(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                          ),
                          Text(
                            '历史版本记录 · 下拉刷新',
                            style: MeiloType.caption1(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ],
                      ),
                    ),
                    IosRowAction(
                      label: '关闭',
                      color: accent,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: RefreshIndicator(
                  color: accent,
                  onRefresh: () => _load(refresh: true),
                  child: ListView(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    children: _children(dark, tracking, accent),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _children(bool dark, double tracking, Color accent) {
    final error = _error;
    if (error != null) {
      return <Widget>[
        const SizedBox(height: 10),
        _NoticeCard(
          dark: dark,
          icon: AppIcons.cloudOff,
          title: '更新日志加载失败',
          message: '${_friendlyError(error)}\n下拉或点下面的按钮重试。',
        ),
        const SizedBox(height: 14),
        _SheetButton(
          label: '重试',
          icon: AppIcons.refresh,
          accent: accent,
          dark: dark,
          onTap: _load,
        ),
        const SizedBox(height: 8),
        _SheetButton(
          label: '在浏览器打开 Releases',
          icon: AppIcons.arrowUpRight,
          accent: accent,
          dark: dark,
          filled: false,
          onTap: () => widget.service.openUrl(kAppUpdateReleasesPageUrl),
        ),
      ];
    }

    final releases = _releases;
    if (releases == null) {
      return <Widget>[
        const SizedBox(height: 28),
        Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: accent),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            '正在拉取发布记录…',
            style: MeiloType.footnote(tracking)
                .copyWith(color: MeiloSkin.sub(dark)),
          ),
        ),
        const SizedBox(height: 28),
      ];
    }
    if (releases.isEmpty) {
      return <Widget>[
        const SizedBox(height: 10),
        _NoticeCard(
          dark: dark,
          icon: AppIcons.inbox,
          title: '暂无发布记录',
          message: '当前暂无可展示的历史版本。',
        ),
      ];
    }

    final local = widget.service.localVersion;
    final latestStable = releases.firstWhere(
      (r) => !r.prerelease && !r.draft,
      orElse: () => releases.first,
    );
    return <Widget>[
      for (var i = 0; i < releases.length; i++) ...<Widget>[
        _TimelineEntry(
          dark: dark,
          tracking: tracking,
          accent: accent,
          release: releases[i],
          localVersion: local,
          isLatest: identical(releases[i], latestStable),
          onDownload: () => showAppUpdateSheet(
            context,
            service: widget.service,
            initialCheck: AppUpdateCheck(local: local, latest: releases[i]),
          ),
        ),
        if (i != releases.length - 1) const SizedBox(height: 14),
      ],
    ];
  }
}

// ── 共用小部件 ────────────────────────────────────────────────────────────

/// 把网络异常翻成一句用户能读懂的话（更新表里的错误提示都用它）。
String _friendlyError(Object error) {
  final text = switch (error) {
    AppUpdateException e => e.message,
    TimeoutException _ => '请求超时，请稍后重试',
    SocketException _ => '网络连接失败，请检查网络',
    HttpException _ => '网络请求失败，请稍后重试',
    _ => '操作未能完成，请稍后重试',
  };
  return text.replaceFirst('更新失败：', '');
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.text,
    required this.dark,
    required this.tracking,
  });

  final String text;
  final bool dark;
  final double tracking;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: MeiloType.footnote(tracking).copyWith(color: MeiloSkin.sub(dark)),
  );
}

class _VersionCompareCard extends StatelessWidget {
  const _VersionCompareCard({
    required this.dark,
    required this.tracking,
    required this.localLabel,
    required this.latest,
    required this.hasUpdate,
  });

  final bool dark;
  final double tracking;
  final String localLabel;
  final AppRelease latest;
  final bool hasUpdate;

  @override
  Widget build(BuildContext context) {
    final accent = iosAccent(context);
    final apk = latest.apk;
    final rows = <(String, String)>[
      ('当前版本', localLabel),
      ('最新版本', latest.version.label),
      ('发布时间', latest.publishedDateTimeLabel),
      if (apk != null) ('安装包大小', apk.sizeLabel),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: IosSheetPlate.cardColor(context, dark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusCard + 4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                hasUpdate ? AppIcons.sparkle : AppIcons.checkCircleOutline,
                size: 18,
                color: hasUpdate ? accent : MeiloSkin.sub(dark),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasUpdate ? '发现新版本' : '当前已是最新版本',
                  style: MeiloType.subheadline(
                    tracking,
                  ).copyWith(color: hasUpdate ? accent : MeiloSkin.text(dark)),
                ),
              ),
              if (latest.prerelease)
                _Pill(
                  text: '预发布',
                  color: MeiloSkin.sub(dark),
                  dark: dark,
                  tracking: tracking,
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 76,
                    child: Text(
                      row.$1,
                      style: MeiloType.footnote(tracking)
                          .copyWith(color: MeiloSkin.sub(dark)),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      row.$2,
                      style: MeiloType.footnote(tracking)
                          .copyWith(color: MeiloSkin.text(dark)),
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

class _DownloadProgressCard extends StatelessWidget {
  const _DownloadProgressCard({
    required this.dark,
    required this.tracking,
    required this.progress,
    required this.accent,
  });

  final bool dark;
  final double tracking;
  final AppDownloadProgress? progress;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: IosSheetPlate.cardColor(context, dark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusCard + 4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  p == null ? '准备下载…' : '正在下载 ${(p.fraction * 100).round()}%',
                  style: MeiloType.footnote(tracking)
                      .copyWith(color: MeiloSkin.text(dark)),
                ),
              ),
              Text(
                p == null ? '' : p.speedLabel,
                style: MeiloType.caption1(tracking)
                    .copyWith(color: MeiloSkin.sub(dark)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: p == null || p.totalBytes <= 0 ? null : p.fraction,
              minHeight: 6,
              color: accent,
              backgroundColor: MeiloSkin.hairline(dark),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            p == null ? '' : p.sizeLabel,
            style: MeiloType.caption1(tracking)
                .copyWith(color: MeiloSkin.sub(dark)),
          ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.dark,
    required this.icon,
    required this.title,
    required this.message,
  });

  final bool dark;
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: IosSheetPlate.cardColor(context, dark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusCard + 4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: MeiloSkin.sub(dark)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: MeiloType.subheadline(tracking)
                      .copyWith(color: MeiloSkin.text(dark)),
                ),
                if (message.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    message,
                    style: MeiloType.footnote(tracking)
                        .copyWith(height: 1.5, color: MeiloSkin.sub(dark)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NotesBlock extends StatelessWidget {
  const _NotesBlock({
    required this.notes,
    required this.dark,
    required this.tracking,
  });

  final List<String> notes;
  final bool dark;
  final double tracking;

  @override
  Widget build(BuildContext context) {
    if (notes.isEmpty) {
      return Text(
        '这个版本没有附带更新说明。',
        style: MeiloType.footnote(tracking)
            .copyWith(color: MeiloSkin.sub(dark)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final line in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 8),
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: MeiloSkin.faint(dark),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    line,
                    style: MeiloType.footnote(tracking)
                        .copyWith(height: 1.55, color: MeiloSkin.text(dark)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    required this.color,
    required this.dark,
    required this.tracking,
  });

  final String text;
  final Color color;
  final bool dark;
  final double tracking;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
      ),
      child: Text(
        text,
        style: MeiloType.caption2(tracking).copyWith(color: color),
      ),
    );
  }
}

class _TimelineEntry extends StatelessWidget {
  const _TimelineEntry({
    required this.dark,
    required this.tracking,
    required this.accent,
    required this.release,
    required this.localVersion,
    required this.isLatest,
    required this.onDownload,
  });

  final bool dark;
  final double tracking;
  final Color accent;
  final AppRelease release;
  final AppReleaseVersion localVersion;
  final bool isLatest;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final isCurrent = release.version == localVersion;
    final apk = release.apk;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: IosSheetPlate.cardColor(context, dark),
        borderRadius: BorderRadius.circular(MeiloSkin.radiusCard + 4),
        border: isLatest
            ? Border.all(color: accent.withValues(alpha: 0.32))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _Pill(
                    text: release.version.badge,
                    color: accent,
                    dark: dark,
                    tracking: tracking,
                  ),
                  if (isCurrent)
                    _Pill(
                      text: '当前版本',
                      color: const Color(0xFF2F9E6E),
                      dark: dark,
                      tracking: tracking,
                    ),
                  if (isLatest)
                    _Pill(
                      text: '最新版',
                      color: accent,
                      dark: dark,
                      tracking: tracking,
                    ),
                  if (release.prerelease)
                    _Pill(
                      text: '预发布',
                      color: MeiloSkin.sub(dark),
                      dark: dark,
                      tracking: tracking,
                    ),
                ],
              ),
              if (release.publishedLabel.isNotEmpty)
                Text(
                  release.publishedLabel,
                  style: MeiloType.caption1(tracking)
                      .copyWith(color: MeiloSkin.faint(dark)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            release.titleOrTag,
            style: MeiloType.subheadline(tracking)
                .copyWith(color: MeiloSkin.text(dark)),
          ),
          const SizedBox(height: 6),
          _NotesBlock(notes: release.noteLines, dark: dark, tracking: tracking),
          if (isLatest && !isCurrent && apk != null) ...<Widget>[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: _SheetButton(
                label: '下载最新版',
                icon: AppIcons.download,
                accent: accent,
                dark: dark,
                compact: true,
                onTap: onDownload,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    required this.label,
    required this.icon,
    required this.accent,
    required this.dark,
    required this.onTap,
    this.filled = true,
    this.compact = false,
  });

  final String label;
  final IconData icon;
  final Color accent;
  final bool dark;
  final VoidCallback onTap;
  final bool filled;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final ink = filled ? MeiloAccent.content(accent) : MeiloSkin.text(dark);
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 16,
            vertical: compact ? 7 : 12,
          ),
          decoration: BoxDecoration(
            color: filled ? accent : Colors.transparent,
            borderRadius: BorderRadius.circular(
              compact ? MeiloSkin.radiusPill : MeiloSkin.radiusCard + 4,
            ),
            border: filled ? null : Border.all(color: MeiloSkin.hairline(dark)),
          ),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: compact ? 14 : 17, color: ink),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeiloType.subheadline(tracking)
                      .copyWith(color: ink, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
