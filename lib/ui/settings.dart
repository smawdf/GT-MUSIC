import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import '../account/account_store.dart';
import '../audio_crossfade.dart';
import '../app_info.dart';
import '../audio_cache.dart';
import '../core/lyric_style.dart';
import '../core/liquid_theme_reveal.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../app_mode.dart';
import '../audio_eq.dart';
import '../core/settings_backup.dart';
import '../core/skin_controller.dart';
import '../core/theme_controller.dart';
import '../core/motion.dart';
import '../cover_cache.dart';
import '../custom_playlist_store.dart';
import '../downloaded_library.dart';
import '../lyric_fallback.dart';
import '../listening_stats.dart';
import '../local_music.dart';
import '../miui_island.dart';
import '../models.dart';
import '../lx_source.dart';
import '../music_platform.dart';
import '../music_quality.dart';
import '../player.dart';
import '../source_audit.dart';
import '../source_rules.dart';
import '../state.dart';
import '../subsonic.dart';
import 'account_page.dart';
import 'appearance.dart';
import '../downloads.dart';
import 'cache_page.dart';
import 'common.dart';
import 'data_page.dart';
import 'eq_page.dart';
import 'lx_scripts_page.dart';
import 'lyric_rows.dart';
import 'sleep_sheet.dart';
import 'source_audit_page.dart';
import 'source_priority_page.dart';
import 'source_rules_page.dart';
import 'subsonic_page.dart';
import 'toast.dart';

/// 播放模式四档，顺序与 player.dart 的 mode 字符串一一对应。
const List<String> _kPlayModes = ['all', 'one', 'shuffle', 'off'];

/// 倍速档位，与 player.dart 的合法区间、播放页 `_PlayViewState._speeds` 同序。
/// 两处读的是同一档值（state.speed），多一档少一档都会让设置页与播放页
/// 显示不同的数字。
const List<double> _kSpeeds = [0.5, 1.0, 1.25, 1.5, 2.0];

/// 设置页的板块。一级只摆板块入口，具体开关收进各自的二级页。
///
/// 六项的顺序照 MeiloX 的设置页：账号置顶（先弄清「连着谁」），然后是
/// 播放 → 外观 → 下载 → 数据 → 支持。原来只有五项，且归类含糊 —— 缓存叫
/// 「我的缓存」、备份恢复没有落脚点、倍速与片头片尾只在播放页里改得到。
enum SettingsGroup {
  account('账号', '网易云 / QQ 音乐 / 酷狗 / B站', AppIcons.account),
  playback('播放与歌词', null, AppIcons.playback),
  appearance('外观与界面', null, AppIcons.appearance),
  download('下载与缓存', null, AppIcons.download),
  data('数据与存储', null, AppIcons.data),
  sources('音源', null, AppIcons.hub),
  support('服务与支持', null, AppIcons.support);

  const SettingsGroup(this.title, this.summary, this.icon);

  final String title;

  /// 目录行「还没有可报的值」时的兜底副标，只有账号用得上（没登录时要说明
  /// 能连哪几家）。
  ///
  /// 其余五项一律由 [SettingsViewState.groupRow] 现算 —— 倍速多少、缓存多大、
  /// 几条链路。枚举里再写一句名词表（「续听、倍速、片头片尾」）读起来像目录页
  /// 的自我重复：用户要看的是「我现在是什么样」，不是「这一页有什么」。
  final String? summary;

  final IconData icon;
}

/// 设置。
///
/// 一级是只有几行的板块目录，二级才是具体开关 —— 功能不再平铺在最外层。
/// 两级都是一段**通栏列表**（`IosPlainList`）：这一页背后是主题纸面（封面取色
/// 时是双色渐变），卡面会把背景整块盖住，所以设置栈不铺卡。
/// 这里不推 Navigator 路由：全站是单壳 + 底部玻璃簇，推整页会把簇盖住，
/// 也会把页面底色换成不透明 Scaffold 底；用同页下钻保持底栏与主题背景不变。
class SettingsView extends StatefulWidget {
  final AppState state;
  final CoverPalette palette;
  final PlayerService player;
  final ThemeController? themeController;

  /// 二级板块展开/收起时通知外壳。二级页不是 Navigator 路由，系统返回键
  /// 归 Shell 收口，Shell 得知道当前是不是停在二级页。
  final ValueChanged<bool>? onDeepChanged;

  /// 「我的缓存」的占用统计入口。默认扫真实缓存目录；测试里换成假数据，
  /// 免得在 widget 测试的假时钟里等真实文件 IO（那里的 Future 不会被 pump 到）。
  final Future<CacheUsage> Function()? loadCacheUsage;

  /// 封面图缓存 / 歌词缓存的占用统计入口，同上：测试里换成假数据。
  final Future<CacheUsage> Function()? loadCoverUsage;
  final Future<CacheUsage> Function()? loadLyricUsage;

  /// 当前生效的音源规则（随包资产或远程下发）。只用来在「音源链路」里解释
  /// 多出来的链路是哪来的、白名单放行了谁；调度器自己拿着同一份。
  final SourceRuleSet rules;

  /// LX 音源脚本的运行容器。设置页只读它的错误表（「这条脚本为什么没生效」），
  /// 不参与调度；为 null 时（测试与旧调用点）脚本页照样能用，只是不报错因。
  final LxSourceHub? lxHub;

  /// 下载队列（听书整本 + 音乐「下载全部」）。null 时下载页只显示缓存统计。
  final DownloadManager? downloads;

  const SettingsView({
    super.key,
    required this.state,
    required this.palette,
    required this.player,
    this.rules = SourceRuleSet.empty,
    this.themeController,
    this.onDeepChanged,
    this.loadCacheUsage,
    this.loadCoverUsage,
    this.loadLyricUsage,
    this.lxHub,
    this.downloads,
  });

  @override
  State<SettingsView> createState() => SettingsViewState();
}

class SettingsViewState extends State<SettingsView> {
  /// 强调色跟随皮肤（accentFor 按深浅解析成系统红 / 其深色版）。
  Color get _accent => iosAccent(context);

  /// 当前展开的板块；null = 停在目录页。
  SettingsGroup? _open;

  /// 「服务与支持」里再下钻一层到自建库设置。
  ///
  /// 没有为它往 [SettingsGroup] 里加枚举值：那一层只属于支持板块，
  /// 加进去会让目录页多出一行没有任何意义的板块入口。一个布尔量更诚实。
  bool _subOpen = false;

  /// 「服务与支持」里再下钻的第二层：音源链路面板。
  ///
  /// 和自建库一样是一个布尔量。它不是配置页，是诊断页 —— 摆的是每条链路此刻
  /// 的可用性、冷却剩余和最近错误，用户排「这本放不出来」时才会点进来。
  bool _srcOpen = false;

  /// 一级「扩展」再下钻的第四层：音源优先级（脚本先试还是内置先试）。
  ///
  /// 它和「社区音源脚本」是两件事：那一页管「收哪些脚本进来」，这一页管
  /// 「试的先后」。分成两页是因为一个是一次性动作、一个是随时要回来看的
  /// 当前状态。
  bool _prioOpen = false;

  /// 一级「扩展」再下钻的第三层：社区音源脚本管理。
  ///
  /// 与自建库、音源链路同样是布尔量：目录页不该为一个「增删脚本」的功能
  /// 多出一行板块入口。
  bool _lxOpen = false;

  /// 一级「扩展」再下钻的第五层：音源体检报告。
  ///
  /// 它和「音源链路」正好互补：那一页读运行时统计（不联网、即时），这一页
  /// 真的去每个平台取一遍链（联网、慢、要后台跑）。因为跑一轮要几十秒，
  /// 它必须能脱离页面继续 —— 状态与报告都在 [SourceAuditService] 单例里，
  /// 这个布尔量只负责「现在显示的是哪一页」。
  bool _auditOpen = false;

  /// 均衡器是独立整页，走 Navigator（与「外观」页同一层），返回时由系统返回键
  /// 自己处理，不占设置栈的布尔面板位。
  bool _eqOpen = false;

  /// 音源体检服务（全局单例）。体检比本页活得久：用户退出去它照跑，
  /// 回来时报告已经在这儿了，所以这里拿的是单例而不是自己 new 一个。
  final SourceAuditService _auditService = SourceAuditService.instance;

  /// 已保存的自建库配置。支持板块那一行要报「未配置 / 已配置 · N 本」，
  /// 只读盘不联网 —— 目录页不该为了一个副标题去 ping 用户的 NAS。
  SubsonicConfig? _subConfig;

  /// 当前占用；null = 还在统计。板块行的一句话摘要直接读它。
  CacheUsage? _cacheUsage;

  /// 正在清空：清空按钮变灰，避免连点。
  bool _clearing = false;

  /// 正在导出 / 恢复设置备份。两个按钮共用一个 busy 态：备份是同一段
  /// 剪贴板内容的读与写，同时来一次会互相覆盖。
  bool _exporting = false;
  bool _restoring = false;

  /// 扫描序号：每次统计 +1，晚回来的旧结果直接丢掉。
  int _cacheScan = 0;

  /// 已登录的平台数。目录页那一行要报「N 个已登录」，只读盘不联网。
  int _acctCount = 0;

  /// 「音乐回忆」里累计的听歌事件条数。清空听歌统计那一行要报它，
  /// 进设置与进「数据与存储」时各读一次（只在本地账本里，不联网）。
  int _listeningEventCount = 0;

  /// 主题模式切换行锚点：液体切换以按钮底部中心作为流出起点。
  final GlobalKey _themeRowKey = GlobalKey();

  /// 每个平台音质那一行的锚点：档位菜单要贴着它弹。
  ///
  /// 用整页的 `context` 算 anchor 会弹到屏幕外（同播放页的胶囊，见
  /// lib/ui/now_playing.dart 的 `_qualityChipKey`）。

  /// 是否停在二级板块。Shell 的返回键靠它决定「退一层」还是「退出 App」。
  ///
  /// 自建库与音源链路现在从一级「扩展」直接进，`_open` 仍是 null，所以这两个
  /// 布尔量也得算「在深层」—— 漏掉它们，系统返回键会当场退出 App。
  bool get hasDeepPage =>
      _open != null ||
      _subOpen ||
      _srcOpen ||
      _lxOpen ||
      _prioOpen ||
      _auditOpen ||
      _eqOpen;

  /// 把「现在还在深层吗」告诉 Shell。
  ///
  /// 判据统一取 [hasDeepPage]：Shell 侧自带同值短路（lib/main.dart 的
  /// onDeepChanged），多喊一次不会重绘。早先只有 [_setOpen] 喊这一句，而
  /// 自建库 / 音源链路 / 社区音源脚本 / 音源优先级这四张页面是从目录页直接
  /// 进的、`_open` 一直是 null —— 开了却不喊，Shell 仍以为停在目录页，
  /// 系统返回键当场跳去了首页，刚填一半的地址也跟着没了。
  void _syncDeep() => widget.onDeepChanged?.call(hasDeepPage);

  /// Home 头像入口：直接跳到账号板块。
  void openGroup(SettingsGroup group) => _setOpen(group);

  /// 滚动位移只驱动顶栏与大标题的局部重建，不重建整张设置表。
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0);

  /// 内层四张诊断页的开关都从这里走：改完状态立刻同步一次给 Shell。
  void _togglePanel(VoidCallback change) {
    _scrollOffset.value = 0;
    setState(change);
    _syncDeep();
  }

  /// 系统返回键被 Shell 拦下时调这里：先退板块，再轮到 Shell 退出 App。
  ///
  /// 自建库那一层要先单独收：它在「关于」里又下钻了一层，直接整组退出去会
  /// 一次跳两级 —— 用户按一下返回却回到了目录，刚填一半的地址也跟着没了。
  void closeDeepPage() {
    if (_auditOpen) {
      _togglePanel(() => _auditOpen = false);
      return;
    }
    if (_eqOpen) {
      _togglePanel(() => _eqOpen = false);
      return;
    }
    if (_prioOpen) {
      _togglePanel(() => _prioOpen = false);
      return;
    }
    if (_lxOpen) {
      _togglePanel(() => _lxOpen = false);
      return;
    }
    if (_srcOpen) {
      _togglePanel(() => _srcOpen = false);
      return;
    }
    if (_subOpen) {
      _togglePanel(() => _subOpen = false);
      return;
    }
    _setOpen(null);
  }

  void _setOpen(SettingsGroup? group) {
    if (_open == group) {
      // 同一个板块再进来也要收掉内层：否则从「关于」退出去再点回来，会直接
      // 落在自建库那一页上，看起来像「关于」变成了另一个页面。
      if (group != null &&
          (_subOpen ||
              _srcOpen ||
              _lxOpen ||
              _prioOpen ||
              _auditOpen ||
              _eqOpen)) {
        _scrollOffset.value = 0;
        setState(() {
          _subOpen = false;
          _srcOpen = false;
          _lxOpen = false;
          _prioOpen = false;
          _auditOpen = false;
          _eqOpen = false;
        });
        _syncDeep();
      }
      return;
    }
    _scrollOffset.value = 0;
    setState(() {
      _open = group;
      _subOpen = false;
      _srcOpen = false;
      _lxOpen = false;
      _prioOpen = false;
      _auditOpen = false;
      _eqOpen = false;
    });
    // 进下载板块要重新数一遍：上一次进来之后可能又听了几集。
    if (group == SettingsGroup.download) _reloadUsage();
    // 听歌统计会在播放时一直长，进数据板块前重新数一遍。
    if (group == SettingsGroup.data) _reloadListeningEvents();
    // 数据板块那行「已下载 N 首」读的是磁盘索引，进页面前对齐一次。
    if (group == SettingsGroup.data) unawaited(_reloadDownloaded());
    _syncDeep();
  }

  /// 重新数一遍缓存占用。
  ///
  /// 统计要扫目录，得走异步；进页面时读一次就够，播放中新增的缓存下次
  /// 进来再看得到（这里不做监听，避免播放时反复扫盘）。
  Future<void> _reloadUsage() async {
    final scan = ++_cacheScan;
    CacheUsage usage;
    try {
      usage = await (widget.loadCacheUsage ?? AudioCache.usage)();
    } catch (_) {
      usage = CacheUsage.empty;
    }
    // 清空后紧跟着又统计一次时，两次扫描可能并发；只认最后发起的那次。
    if (!mounted || scan != _cacheScan) return;
    setState(() => _cacheUsage = usage);
  }

  /// 改完上限之后的「再数一遍」。
  ///
  /// [AppState.markAudioCacheBudgetMb] 里的 trim 是不等结果的：这里补一次同样的
  /// trim 并等它落定，占用行读到的才是删完之后的大小（两个 trim 并发是安全的，
  /// 各自按当前目录重算一遍）。
  Future<void> _reloadUsageAfterTrim() async {
    try {
      await AudioCache.trim();
    } catch (_) {
      // 清理失败只影响数字准不准，不影响下面的统计。
    }
    if (!mounted) return;
    await _reloadUsage();
  }

  /// 读一次「已下载」索引，给数据页那行报数用。
  ///
  /// 数据页原来只数内存里的 [DownloadTask]：那些是「这次会话点过下载」的任务，
  /// 上次下载完、这次没进队列的曲目一条都数不到 —— 用户明明有 30 首离线可播，
  /// 页面写着「已下载 0 首」。真值在 [DownloadedLibraryStore] 的磁盘索引里。
  Future<void> _reloadDownloaded() async {
    try {
      await DownloadedLibraryStore.shared.loadVerified(state: widget.state);
    } catch (_) {
      // 读不出来就退回队列口径，不弹错。
    }
    if (!mounted) return;
    setState(() {});
  }

  /// 已下载曲目数：磁盘索引与本会话队列取并集（任何一个都不会重复计数）。
  int get _downloadTotal {
    final indexed = DownloadedLibraryStore.shared.index.length;
    final queued =
        widget.downloads?.tasks.where((t) => t.isComplete).length ?? 0;
    return indexed > queued ? indexed : queued;
  }

  /// 系统侧诊断信息，进设置时读一次；只用来给「复制诊断信息」补机型那一行，
  /// 读不到就空着，不影响其它设置项。
  IslandDiagnostics? _island;

  @override
  void initState() {
    super.initState();
    _reloadIsland();
    // 目录页的「下载与缓存」行就要显示占用，所以进设置时先数一遍。
    _reloadUsage();
    // 自建库的配置也只有读一次盘的代价，顺手读掉，省得进「关于」时还空着。
    _reloadSubsonic();
    // 账号同理：只读一段本地 JSON，不联网。
    _reloadAccounts();
    // 听歌统计只读一段本地账本：读了才知道「清空」那一行该不该是灰的。
    _reloadListeningEvents();
    // 音源体检的报告可能已经跑完了：加载出来，目录页那一行才有结论可报。
    _auditService.load();
    _auditService.addListener(_onAuditChanged);
  }

  /// 最近一次看到的「体检是否在跑」。只在开始 / 结束时刷目录页那一行 ——
  /// 体检每 100ms 就会 notify 一次，逐次 setState 会把整张设置页重建得发烫。
  bool _auditRunning = false;

  /// 体检在后台跑完时刷新一次目录页的行尾结论（只在挂牌阶段需要）。
  void _onAuditChanged() {
    final running = _auditService.running;
    if (running == _auditRunning) return;
    _auditRunning = running;
    if (mounted && !_auditOpen) setState(() {});
  }

  @override
  void dispose() {
    _auditService.removeListener(_onAuditChanged);
    _scrollOffset.dispose();
    super.dispose();
  }

  /// 读一次账号落盘，只用来给「账号」那一行换副标题。
  Future<void> _reloadAccounts() async {
    final book = await const AccountStore().load();
    if (!mounted) return;
    setState(() => _acctCount = book.count);
  }

  /// 读一次自建库配置，只用来给支持板块那一行换副标题。
  ///
  /// 没配过是常态（大多数用户没有 NAS），所以这里读不到什么都不提示：
  /// 副标题写着「未配置」本身就是答案。
  Future<void> _reloadSubsonic() async {
    final cfg = await const SubsonicStore().load();
    if (!mounted) return;
    setState(() => _subConfig = cfg);
  }

  /// 重新问一次系统（机型 / 系统版本）。播放前后通知形态不同，复制诊断前顺手刷新一次。
  Future<void> _reloadIsland() async {
    final value = await readIslandDiagnostics(playing: widget.state.playing);
    if (!mounted || value == null) return;
    setState(() => _island = value);
  }

  /// 清空全部缓存：删文件 → 重新数一遍 → 报一句腾出多少。
  Future<void> _clearAll() async {
    final freed = _cacheUsage?.bytes ?? 0;
    if (_clearing) return;
    HapticFeedback.mediumImpact();
    setState(() => _clearing = true);
    await AudioCache.clear();
    if (!mounted) return;
    setState(() => _clearing = false);
    await _reloadUsage();
    if (!mounted) return;
    showToast(freed <= 0 ? '缓存已清空' : '缓存已清空，腾出 ${formatCacheBytes(freed)}');
  }

  /// 清空收听历史：没有历史时直接返回（按钮本来也是灰的）。
  Future<void> _clearHistory() async {
    if (widget.state.history.isEmpty) return;
    HapticFeedback.mediumImpact();
    await widget.state.clearHistory();
    if (!mounted) return;
    setState(() {});
    showToast('收听历史已清空');
  }

  /// 读一次「音乐回忆」的账本条数。
  ///
  /// 账本读写本身就把异常吞掉了；这里再兜一层，统计读不出来也不该让设置页
  /// 抛红 —— 那一行只是报个数字，读不到就当 0。
  Future<void> _reloadListeningEvents() async {
    int count;
    try {
      final events = await ListeningStatsStore().load();
      count = events.length;
    } catch (_) {
      count = 0;
    }
    if (!mounted) return;
    setState(() => _listeningEventCount = count);
  }

  /// 清空听歌统计：只动「音乐回忆」的账本，收藏、歌单与历史都不碰。
  Future<void> _clearListeningStats() async {
    if (_listeningEventCount <= 0) return;
    HapticFeedback.mediumImpact();
    await ListeningStatsStore().clear();
    if (!mounted) return;
    setState(() => _listeningEventCount = 0);
    showToast('听歌统计已清空');
  }

  /// 导出设置：只导白名单里的键（见 SettingsBackup），一段 JSON 进剪贴板。
  ///
  /// 走剪贴板而不是存文件：听书 App 没有「文件管理器」这一层，用户要的只是
  /// 「换机时把开关带过去」。微信/备忘录粘贴一下就走了，不涉及存储权限。
  Future<void> _exportSettings() async {
    if (_exporting || _restoring) return;
    HapticFeedback.selectionClick();
    setState(() => _exporting = true);
    try {
      final body = await const SettingsBackup().exportJson();
      await Clipboard.setData(ClipboardData(text: body));
      if (!mounted) return;
      showToast('设置与数据已复制到剪贴板');
    } catch (e) {
      if (!mounted) return;
      showToast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// 恢复设置：读剪贴板 → 校验 → 写盘 → 让四份内存副本就地重读。
  Future<void> _importSettings() async {
    if (_exporting || _restoring) return;
    HapticFeedback.selectionClick();
    // 控制器在 await 之前取好：之后再用 context 会被
    // use_build_context_synchronously 拦下，而且那时 Scope 可能已经不在。
    final skin = SkinScope.maybeOf(context);
    final mode = ModeScope.maybeOf(context);
    final theme = widget.themeController;
    setState(() => _restoring = true);
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      await _applyBackup(skin: skin, mode: mode, theme: theme, body: data?.text ?? '');
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  /// 导出成 .json 文件（FilePicker 自己负责写盘，见 saveFile 的 bytes 参数）。
  ///
  /// 剪贴板那条路适合「换机时粘到微信里」，但一份带收藏与历史的备份能有几十 KB，
  /// 剪贴板里丢了就只能重来 —— 文件更耐放，也能丢进网盘。
  Future<void> _exportSettingsToFile() async {
    if (_exporting || _restoring) return;
    HapticFeedback.selectionClick();
    setState(() => _exporting = true);
    try {
      final body = await const SettingsBackup().exportJson();
      final uri = await FilePicker.saveFile(
        dialogTitle: '导出设置与数据',
        fileName: 'gt_listen_backup.json',
        mimeType: 'application/json',
        bytes: Uint8List.fromList(utf8.encode(body)),
      );
      if (!mounted) return;
      showToast(uri == null ? '已取消导出' : '备份已导出到文件');
    } on Object catch (e) {
      if (!mounted) return;
      // 桌面 / 部分机型没有文件选择器实现：别让用户以为备份成了。
      showToast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// 从 .json 文件恢复：选文件 → 读 UTF-8 → 走和剪贴板同一条校验与重载链路。
  Future<void> _importSettingsFromFile() async {
    if (_exporting || _restoring) return;
    HapticFeedback.selectionClick();
    final skin = SkinScope.maybeOf(context);
    final mode = ModeScope.maybeOf(context);
    final theme = widget.themeController;
    setState(() => _restoring = true);
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: '导入设置与数据',
        type: FileType.custom,
        allowedExtensions: const <String>['json'],
      );
      if (!mounted) return;
      if (picked == null) {
        showToast('已取消导入');
        return;
      }
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      await _applyBackup(
        skin: skin,
        mode: mode,
        theme: theme,
        body: utf8.decode(bytes, allowMalformed: true),
        emptyError: '备份文件是空的',
      );
    } on Object catch (e) {
      if (!mounted) return;
      showToast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  /// 备份正文 → 落盘 → 把四份内存副本与新写进去的值对齐。
  ///
  /// 为什么四个都要重读：state 自己一份，皮肤 / 主题 / 内容模式各由独立的
  /// ChangeNotifier 持有，三者的 Scope 都握着旧对象 —— 只重读 state 会出现
  /// 「开关回来了但界面颜色没回来」。
  Future<void> _applyBackup({
    required SkinController? skin,
    required ModeController? mode,
    required ThemeController? theme,
    required String body,
    String emptyError = '剪贴板是空的',
  }) async {
    final result = await const SettingsBackup().applyJson(
      body,
      emptyError: emptyError,
    );
    if (!mounted) return;
    if (!result.ok) {
      showToast(result.message);
      return;
    }
    await widget.state.reloadFromPrefs();
    // 恢复的 set.playMode / set.queueMode 只写了盘，player 的模式还在内存里，
    // 不重读就出现「设置页写的是单曲循环，播放器还在列表循环」。
    await widget.player.restoreMode();
    // 内容段里的自建歌单是新写进 prefs 的，通知列表页重新读一遍。
    CustomPlaylistStore.revision.value++;
    // 听歌统计账本也可能被内容段整段换掉：入口那行「N 次播放」得重新报数，
    // 否则「恢复完备份，音乐回忆还是 0 条」。
    unawaited(_reloadListeningEvents());
    if (skin != null) await skin.reload();
    if (theme != null) await theme.reload();
    if (mode != null) await mode.reload();
    kAmbientBreath = widget.state.ambientBreath;
    kGlassHiTrans = widget.state.hiTransGlass;
    // 材质档也是全局读口：皮肤重读之后这里必须再同步一次，否则底栏会停在
    // 恢复前的档位（比如备份里是纯色，界面仍是液态玻璃）。
    kNavBarMaterial = skin?.navBarMaterial ?? NavBarMaterial.liquid;
    if (!mounted) return;
    setState(() {});
    showToast(result.message);
  }

  /// 恢复默认设置：只复位开关与偏好，账号 / 收藏 / 歌单 / 下载全部保留。
  Future<void> _resetDefaults() async {
    HapticFeedback.mediumImpact();
    // 皮肤控制器在 await 之前取好：复位要走一次异步，之后 context 可能已失效。
    final skin = SkinScope.maybeOf(context);
    await widget.state.resetAppDefaults();
    if (skin != null) await skin.reset();
    // 主题模式也是「设置」的一部分：留在深色模式里，用户会以为复位没生效。
    await widget.themeController?.setThemeMode(ThemeMode.system);
    if (!mounted) return;
    kAmbientBreath = widget.state.ambientBreath;
    kGlassHiTrans = widget.state.hiTransGlass;
    kNavBarMaterial = skin?.navBarMaterial ?? NavBarMaterial.liquid;
    setState(() {});
    showToast('已恢复默认设置');
  }

  /// 把诊断信息拼成一段纯文本塞进剪贴板。
  ///
  /// 后台出错时用户什么都看不见，能给的只有「它就是不响」。这里把界面上散落
  /// 的机器事实（版本、机型、模式、链路数、最近日志）一次凑齐。机型这一行仍取自
  /// [readIslandDiagnostics] —— 全 App 只有它能一次拿到品牌 / 型号 / 系统版本。
  Future<void> _copyDiagnostics() async {
    HapticFeedback.selectionClick();
    final d = _island;
    final log = widget.state.eventLog;
    final tail = log.length <= 12 ? log : log.sublist(log.length - 12);
    final mode = ModeScope.of(context);
    final lines = <String>[
      'GT Listen $kAppVersionLabel',
      if (d != null)
        '系统 ${d.brand} ${d.model} · Android ${d.sdkInt} · ${d.osVersionName}',
      '内容模式 ${mode.label}',
      '音源 ${widget.player.sources.specs.length} 条 · 规则 v${widget.rules.version}',
      '自建库 ${_subConfig == null ? '未配置' : '已配置 · $_subBooks 本'}',
      if (tail.isNotEmpty) '最近日志：',
      ...tail,
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    showToast('诊断信息已复制');
  }

  int get _sleepMinutes => widget.state.sleepMinutes;

  /// 已入库的自建库书数。
  ///
  /// 按回目 rid 的前缀数，不按 book id 首字母：首字母那套是历史记录归档的
  /// 约定，别的源以后也可能用到 s 开头，rid 前缀才是协议事实。
  int get _subBooks => subsonicBookCount(widget.state.db.values);

  Future<void> _pickSleep() async {
    final picked = await showSleepSheet(
      context: context,
      minutes: _sleepMinutes,
    );
    if (picked == null || !mounted) return;
    widget.player.setSleep(picked);
    setState(() {});
    showToast(picked == 0 ? '已关闭定时睡眠' : '定时关闭：$picked 分钟后停止');
  }

  /// 推到独立的「外观」页。
  ///
  /// 这是全站唯一用 Navigator 推整页的地方：那一页有自己的版式（返回圆钮 +
  /// 34dp 大标题 + 色点 + 滑杆），塞进设置这套 44dp 行里两边节奏都会塌。
  /// 皮肤控制器就地取（SkinScope 在 main.dart 里罩着全树，推出去的页面也在
  /// 它下面），主题控制器则与「界面主题模式」那行共用同一份。
  void _openAppearance() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      AppearancePage.route(
        skin: SkinScope.maybeOf(context),
        themeController: widget.themeController,
        state: widget.state,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 整页内容必须在 builder 内部构造：放在外面会被当成常量子树，
    // 开关的 value 与 onTap 里捕获的旧值一起僵住 —— 点第二次不生效。
    return ListenableBuilder(
      listenable: widget.state.structuralChanges,
      builder: (context, _) => _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 强调色 / 字间距一律走皮肤控制器：外观页改一处，这里跟着变。
    final skin = SkinScope.maybeOf(context);
    final accent = skin?.accentFor(isDark) ?? _accent;
    final letterSpacing = skin?.letterSpacing ?? MeiloType.defaultTracking;

    /// 一行开关：iOS 开关 + 整行可点。
    ///
    /// 行高、内距、开关几何都在 appearance.dart 的 IosListRow / IosSwitch 里 ——
    /// 两页共用一套数值，改一次两边同时变。
    Widget switchTile({
      required IconData icon,
      required String title,
      String? subtitle,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      void toggle() {
        HapticFeedback.selectionClick();
        onChanged(!value);
      }

      return Semantics(
        container: true,
        toggled: value,
        label: title,
        child: MergeSemantics(
          child: IosListRow(
            leading: IosGlyph(icon),
            title: title,
            subtitle: subtitle,
            onTap: toggle,
            trailing: ExcludeSemantics(
              child: IgnorePointer(
                child: IosSwitch(value: value, onChanged: onChanged),
              ),
            ),
          ),
        ),
      );
    }

    Widget actionTile({
      required IconData icon,
      required String title,
      required String value,
      required VoidCallback onTap,
      Color? valueColor,
      String? subtitle,
    }) => IosListRow(
      leading: IosGlyph(icon),
      title: title,
      // 标题只能放得下四五个汉字：长出来的部分要挪到副标题，否则行尾那段
      // 状态文字会把标题挤成两行，行高一变整段都歪。
      subtitle: subtitle,
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeiloType.body(letterSpacing)
                  .copyWith(color: valueColor ?? MeiloSkin.sub(isDark)),
            ),
          ),
          const SizedBox(width: 2),
          Icon(AppIcons.chevronRight, size: 18, color: MeiloSkin.faint(isDark)),
        ],
      ),
    );

    /// 只读信息行：没有箭头、不可点，避免看起来像入口。
    Widget infoTile({
      required IconData icon,
      required String title,
      required String value,
    }) => IosListRow(
      leading: IosGlyph(icon),
      title: title,
      // 值可能是一整句（「五个公开源 + 自建库 · 自动切换」），给它两行，
      // 别在右边缘把半句话切掉。
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 170),
        child: Text(
          value,
          maxLines: 2,
          textAlign: TextAlign.right,
          style: MeiloType.body(letterSpacing)
              .copyWith(color: MeiloSkin.sub(isDark)),
        ),
      ),
    );

    /// 某一平台的默认音质档。
    ///
    /// 菜单里摆的是**和播放页「切换音质」那张表同一份七档**（[MusicQuality.displayOrder]），
    /// 不再按平台只摆「能拿到的那几档」：两处列表不一致时，用户会以为设置里的
    /// 默认音质少了档、切来切去不是同一个东西。
    ///
    /// 档位是「上限」不是「保证」：选高了取不到就沿 [MusicQuality.ladderFor] 往下退，
    /// 副标题如实写本平台最高到哪一档，不写死码率 —— 参数化的是请求，平台给什么
    /// 才是结果（QQ 匿名直连只到 128K，会员曲连 128K 都拿不到）。
    Widget qualityRow(MusicPlatform platform) {
      final prefs = MusicQualityPrefs.decode(widget.state.musicQualitySpec);
      final current = prefs.of(platform);

      return IosListRow(
        leading: IosGlyph(AppIcons.musicNote),
        title: '${platform.label}音质',
        subtitle:
            '本平台最高 ${MusicQuality.highestOf(platform).label}，取不到自动降级',
        trailing: IosPopUpButton<MusicQuality>(
          options: MusicQuality.displayOrder,
          selected: current,
          labelOf: (q) => q.label,
          onChanged: (picked) {
            HapticFeedback.selectionClick();
            widget.state.markMusicQuality(
              prefs.withQuality(platform, picked).encode(),
            );
            setState(() {});
            // 正在放的若是这个平台的歌，当场按新档重换一次：写在设置里的档位
            // 与耳朵听到的对不上，比不给这个开关更让人迷惑。
            final s = widget.state;
            final rid = s.episode(s.bookId, s.epIndex)?.rid ?? '';
            if (rid.isNotEmpty && MusicPlatform.fromRid(rid) == platform) {
              widget.player.reloadForQuality(rid);
            }
          },
        ),
      );
    }

    /// 播放故障现场：最近几条播放事件。
    ///
    /// 后台出错时用户看不见任何东西，回来只能描述「它就是不响了」。这里把
    /// 起播/断流/换源/重建/放弃按秒记下来，出问题照着念就行。
    Widget playerLogTile() {
      final log = widget.state.eventLog;
      // 只摆一行入口：日志整段内联会把「服务与支持」挤出屏幕，设置页看着更乱。
      if (log.isEmpty) {
        return infoTile(
          icon: AppIcons.receipts,
          title: '播放日志',
          value: '暂无记录',
        );
      }
      return actionTile(
        icon: AppIcons.receipts,
        title: '播放日志',
        value: '共 ${log.length} 条',
        onTap: () {
          HapticFeedback.selectionClick();
          _openPlayerLogSheet(context, log);
        },
      );
    }

    /// 一级/二级页的正文：一段通栏列表，行间只画一根发丝线。
    ///
    /// 不用 [IosGroupedCard]：设置栈的背景是主题纸面（封面取色时是双色渐变），
    /// 卡面那块不透明底会把整页背景盖死 —— 换主题只剩一页白/黑方块。列表
    /// 直接坐在纸面上，分组靠 [section] 小标题和组间留白表达。
    ///
    /// 分隔线走 [IosPlainList] 的默认 0 内距：线从列表左缘起，才读得出是
    /// 一条列表；卡里那套 16 内距是给圆角让位的。
    Widget list(List<Widget> children) => IosPlainList(children: children);

    String themeModeLabel(ThemeMode mode) => switch (mode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色模式',
      ThemeMode.dark => '深色模式',
    };

    Widget themeTile() {
      final controller = widget.themeController;
      if (controller == null) {
        return actionTile(
          icon: AppIcons.appearance,
          title: '界面主题模式',
          value: isDark ? '深色模式' : '浅色模式',
          onTap: () => showToast('主题跟随系统设置'),
        );
      }
      final LiquidThemeRevealController? reveal =
          LiquidThemeRevealScope.maybeOf(context);
      final Listenable listenable = reveal == null
          ? controller
          : Listenable.merge(<Listenable>[controller, reveal]);
      return ListenableBuilder(
        listenable: listenable,
        builder: (context, _) {
          final ThemeMode currentMode =
              reveal?.effectiveThemeMode(controller.themeMode) ??
              controller.themeMode;
          return KeyedSubtree(
            key: _themeRowKey,
            child: actionTile(
              icon: AppIcons.appearance,
              title: '界面主题模式',
              value: themeModeLabel(currentMode),
              onTap: () {
                HapticFeedback.selectionClick();
                final ThemeMode nextMode = switch (currentMode) {
                  ThemeMode.system => ThemeMode.light,
                  ThemeMode.light => ThemeMode.dark,
                  ThemeMode.dark => ThemeMode.system,
                };
                final LiquidThemeRevealController? activeReveal =
                    LiquidThemeRevealScope.readOf(context);
                if (activeReveal != null) {
                  activeReveal.requestThemeMode(
                    context: context,
                    currentMode: controller.themeMode,
                    targetMode: nextMode,
                    origin: LiquidThemeRevealController.originFromKey(
                      _themeRowKey,
                    ),
                    onCommit: controller.setThemeMode,
                  );
                } else {
                  controller.setThemeMode(nextMode);
                }
                showToast('主题已切换为：${themeModeLabel(nextMode)}');
              },
            ),
          );
        },
      );
    }

    /// 倍速的显示写法：与播放页 $_PlayViewState.speedLabel 一致
    /// （1.25x 而不是 1.2x），两处读同一档倍速时不能给出两种数字。
    String speedShort(double v) {
      final t = v.toStringAsFixed(2);
      return '${t.endsWith('0') ? t.substring(0, t.length - 1) : t}x';
    }

    /// 账号板块：四个平台各一行 + 按平台分组的推荐预览。
    Widget accountPage() => AccountPage(
      onChanged: (book) {
        if (book.count != _acctCount) setState(() => _acctCount = book.count);
      },
    );

    /// 播放板块摘要：倍速 + EQ + 淡化。
    ///
    /// 「跳片 0/2」是听书时代留在这行的尾巴：音乐模式下它永远是 0，占着位置
    /// 却什么也没说。换成 EQ —— 音乐模式下它才真的常被改。详细取值在二级页。
    String playbackSummary() {
      final eq = widget.state.eqEnabled
          ? EqPreset.fromId(widget.state.eqPreset).label
          : '关';
      final fade = widget.state.crossFadeSeconds > 0
          ? '淡化 ${widget.state.crossFadeSeconds}s'
          : '淡化${widget.state.crossFade ? '开' : '关'}';
      return '${speedShort(widget.state.speed)} · EQ $eq · $fade';
    }

    /// 外观板块摘要：主题模式 + 封面环境光开关。
    String appearanceSummary() {
      final mode = widget.themeController?.modeLabel ?? '跟随系统';
      final glow = widget.state.ambientBreath ? '开' : '关';
      return '$mode · 环境光$glow';
    }

    /// 下载板块的一句话摘要：当前预加载档位 + 已占多少。
    String downloadSummary() {
      final usage = _cacheUsage;
      final ahead =
          '预加载 ${preloadLabel(widget.state.preloadAhead, music: ModeScope.isMusic(context))}';
      if (usage == null) return '$ahead · 统计中…';
      if (usage.isEmpty) return '$ahead · 暂无缓存';
      return '$ahead · ${formatCacheBytes(usage.bytes)}';
    }

    /// 数据板块摘要：历史几条、收藏几部。
    String dataSummary() {
      final history = widget.state.history.length;
      final favs = widget.state.favs.length;
      if (history == 0 && favs == 0) return '暂无记录';
      return '历史 $history · 收藏 $favs';
    }

    /// 音源板块摘要：链路条数 + 已导入脚本数。数字比"规则 v0"有用。
    String sourcesSummary() {
      final links = widget.player.sources.specs.length;
      final scripts = widget.state.lxScripts.length;
      return scripts == 0 ? '$links 条链路' : '$links 条链路 · $scripts 个脚本';
    }

    /// 支持板块摘要：版本号（音源条数已经归到「音源」那一行了，不再重复）。
    String supportSummary() => kAppVersionLabel;

    /// 板块入口行：名字 + 此刻的状态 + 箭头。
    Widget groupRow(SettingsGroup g) => _GroupRow(
      group: g,
      // 每一行都报当前值：枚举里那句静态介绍（「续听、倍速、片头片尾」）
      // 只是名词表，用户要判断的是「我现在是什么样」。
      summary: switch (g) {
        SettingsGroup.account => _acctCount == 0 ? null : '$_acctCount 个已登录',
        SettingsGroup.playback => playbackSummary(),
        SettingsGroup.appearance => appearanceSummary(),
        SettingsGroup.download => downloadSummary(),
        SettingsGroup.data => dataSummary(),
        SettingsGroup.sources => sourcesSummary(),
        SettingsGroup.support => supportSummary(),
      },
      onTap: () {
        HapticFeedback.selectionClick();
        _setOpen(g);
      },
    );

    /// 分组小标题：应用 / 音源 / 诊断与信息，一段一个标题（账号那段不要标题）。
    ///
    /// 平铺六个板块时读起来是一串入口，看不出哪几个是同一类事；分出段落之后，
    /// 「这台机器怎么表现」「声音从哪来」「排障看什么」三件事一眼可辨。
    Widget section(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
      child: Text(
        text,
        style: MeiloType.footnote(letterSpacing)
            .copyWith(color: MeiloSkin.sub(isDark)),
      ),
    );

    /// 二级页内的分组小标题：比目录页的 [section] 更紧（上 12 / 下 4）。
    ///
    /// 目录页的段落之间还夹着大标题与整页留白，二级页只是一张长列表 ——
    /// 用同一档间距会让二十多行被撑成三四个断层，第一屏只剩两组。
    Widget subSection(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
      child: Text(
        text,
        style: MeiloType.footnote(letterSpacing)
            .copyWith(color: MeiloSkin.sub(isDark)),
      ),
    );

    /// 自建库入口：从「服务与支持」的二级页提到一级「扩展」里 ——
    /// 它是一次性配置，和版本 / 诊断不是一类事，藏在支持里等于没人找得到。
    Widget subsonicRow() => actionTile(
      icon: AppIcons.server,
      // 没配置时把「未配置」这个状态改写成邀请，而不是把一行动作写成坏消息。
      title: _subConfig == null ? '连接自建库' : '自建库',
      subtitle: 'Subsonic / Navidrome',
      value: _subConfig == null
          ? ''
          : subsonicStatusLabel(configured: true, books: _subBooks),
      valueColor: _subConfig == null ? null : accent,
      onTap: () {
        HapticFeedback.selectionClick();
        _togglePanel(() => _subOpen = true);
      },
    );

    /// 音源链路入口：同样归「扩展」——平时不用看，只在「这本为什么放不出来」
    /// 的时候才需要它。
    Widget sourcesRow() => actionTile(
      icon: AppIcons.hub,
      title: '音源链路',
      // 没有规则包里那套东西时，别再写「规则 v0」——用户看不懂，也占掉
      // 一行副标。有规则才报版本。
      subtitle: widget.rules.rules.isEmpty
          ? '可用性与冷却'
          : '规则 v${widget.rules.version}',
      value: '${widget.player.sources.specs.length} 条',
      onTap: () {
        HapticFeedback.selectionClick();
        _togglePanel(() => _srcOpen = true);
      },
    );

    /// 社区音源脚本入口：归「扩展」，和自建库、音源链路并列 —— 三者都是
    /// 「要不要接别人的东西进来」。行尾报条数，副标只留一句它是干什么的。
    Widget lxScriptsRow() {
      final scripts = widget.state.lxScripts;
      final on = scripts.where((s) => s.enabled).length;
      return actionTile(
        icon: AppIcons.listArticle,
        title: '社区音源脚本',
        subtitle: '洛雪 LX 格式',
        value: scripts.isEmpty ? '未导入' : '$on/${scripts.length} 个已启用',
        valueColor: scripts.isEmpty ? null : accent,
        onTap: () {
          HapticFeedback.selectionClick();
          _togglePanel(() => _lxOpen = true);
        },
      );
    }

    /// 音源优先级入口：紧挨着脚本那一行 —— 「收进来了」之后第一件想问的就是
    /// 「它和内置链路谁先跑」。行尾直接报当前答案，不用点进去才知道。
    Widget sourcePriorityRow() => actionTile(
      icon: AppIcons.swapVert,
      title: '音源优先级',
      value: widget.state.scriptsFirst ? '脚本优先' : '脚本兜底',
      valueColor: widget.state.scriptsFirst ? accent : null,
      onTap: () {
        HapticFeedback.selectionClick();
        _togglePanel(() => _prioOpen = true);
      },
    );

    /// 音源体检入口：排在「音源优先级」之后 —— 前面几行是「接什么、谁先试」，
    /// 这一行是「这些接进来的东西现在还灵不灵」。行尾报上次的结论，没跑过就
    /// 写「未体检」，用户一眼知道要不要点进去。
    Widget sourceAuditRow() {
      final rep = _auditService.report;
      // 行尾只报「可用/总数」：完整 summary 太长，被裁成「347 项 · 148 可…」。
      final okCount = rep?.rows.where((r) => r.ok).length ?? 0;
      return actionTile(
        icon: AppIcons.speed,
        title: '音源体检',
        subtitle: '全部平台 × 全部档位',
        value: rep == null || rep.rows.isEmpty
            ? '未体检'
            : '$okCount/${rep.rows.length} 可用',
        valueColor: rep == null ? null : accent,
        onTap: () {
          HapticFeedback.selectionClick();
          _togglePanel(() => _auditOpen = true);
        },
      );
    }

    Widget catalogue() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 账号置顶，且不给它节标题：这一段里只有一行，标题与行名都是「账号」，
        // 那句小标题唯一的效果是把整页推低 34dp。
        list(<Widget>[groupRow(SettingsGroup.account)]),
        section('应用'),
        list(<Widget>[
          groupRow(SettingsGroup.playback),
          // 均衡器从「播放与歌词」里提一行到目录：它是这一版最常被调的开关，
          // 藏在 24 行里要点两层才够得着。行尾直接报当前预设，不用进去看。
          KeyedSubtree(
            key: const ValueKey<String>('settings-root-eq-entry'),
            child: actionTile(
              icon: AppIcons.equalizer,
              title: '均衡器与音效',
              subtitle: '5 段频响 · 预设与主开关',
              value: EqPreset.fromId(widget.state.eqPreset).label,
              valueColor: widget.state.eqEnabled ? accent : null,
              onTap: () {
                HapticFeedback.selectionClick();
                _togglePanel(() => _eqOpen = true);
              },
            ),
          ),
          groupRow(SettingsGroup.appearance),
          groupRow(SettingsGroup.download),
          groupRow(SettingsGroup.data),
        ]),
        // 音源只用一行入口：链路 / 脚本 / 自建库 / 体检四件事都在二级页里分组。
        // 一级页原来摊五行，加上小标题把整页挤成十三行，第一屏看不到底。
        section('音源'),
        list(<Widget>[groupRow(SettingsGroup.sources)]),
        // 排障与信息合成一段：都是「平时不看、出事才看」的只读内容。
        section('诊断与信息'),
        list(<Widget>[playerLogTile(), groupRow(SettingsGroup.support)]),
      ],
    );

    /// 音源二级页：三组各司其职 —— 在线音源（链路 / 脚本 / 谁先跑）、
    /// 自建库（一次性配置）、诊断（体检）。一级页只留一行入口。
    Widget sourcesPage() => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        list(<Widget>[sourcesRow(), lxScriptsRow(), sourcePriorityRow()]),
        const SizedBox(height: MeiloSkin.gapCard),
        list(<Widget>[subsonicRow()]),
        const SizedBox(height: MeiloSkin.gapCard),
        list(<Widget>[sourceAuditRow()]),
      ],
    );

    /// 播放与歌词板块：五段各有小标题 —— 音效 / 播放行为 / 歌词显示 / 音质与网络 /
    /// 定时与隐私。
    ///
    /// 二十多行平铺时是一堵没有段落的墙，找「歌词翻译」得逐行扫；分组之后
    /// 每一段只说一件事，扫一眼就知道该去哪一段。倍速与歌词字号做成行尾弹层
    /// 而不是开关 —— 一个五档一个三档，开关表达不了。
    Widget playbackPage() => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        subSection('音效与均衡'),
        list(<Widget>[
          KeyedSubtree(
            key: const ValueKey<String>('settings-sound-check-switch'),
            child: switchTile(
              icon: AppIcons.volumeUp,
              title: '音量平衡',
              subtitle: '自动平衡不同歌曲与音源的响度',
              value: widget.state.soundCheck,
              onChanged: widget.state.markSoundCheck,
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-eq-entry'),
            child: actionTile(
              icon: AppIcons.equalizer,
              title: '均衡器',
              subtitle: 'Apple Music 风格 5 段音效预设',
              value: EqPreset.fromId(widget.state.eqPreset).label,
              valueColor: widget.state.eqPreset == 'off' ? null : accent,
              onTap: () {
                HapticFeedback.selectionClick();
                _togglePanel(() => _eqOpen = true);
              },
            ),
          ),
        ]),
        subSection('播放行为'),
        list(<Widget>[
          switchTile(
            icon: AppIcons.history,
            title: '断点自动续听',
            value: widget.state.autoResume,
            onChanged: widget.state.markAutoResume,
          ),
          // 焦点与「同时播放」排在淡化三项之后：先讲这一首怎么起、怎么接，
          // 再讲「别的 App 出声时我怎么反应」。
          switchTile(
            icon: AppIcons.equalizer,
            title: '切集淡入',
            // 「淡入」与下面的「交叉淡化」是两件事：这里只管单曲起播那一下，
            // 交叉淡化才是两首交叠。副标写清楚，免得用户以为重复了。
            subtitle: '单曲起播平滑淡入，不改变两首之间的交叠',
            value: widget.state.crossFade,
            onChanged: widget.state.markCrossFade,
          ),
          Semantics(
            container: true,
            label: '交叉淡化',
            value: widget.state.crossFadeSeconds == 0
                ? '关'
                : '${widget.state.crossFadeSeconds} 秒',
            child: KeyedSubtree(
              key: const ValueKey<String>('settings-crossfade-slider'),
              child: IosListRow(
                leading: IosGlyph(AppIcons.equalizer),
                title: '交叉淡化',
                trailing: Text(
                  widget.state.crossFadeSeconds == 0
                      ? '关'
                      : '${widget.state.crossFadeSeconds} 秒',
                  style: MeiloType.body(letterSpacing)
                      .copyWith(color: accent),
                ),
                footer: IosSlider(
                  value: widget.state.crossFadeSeconds.toDouble(),
                  min: 0,
                  max: CrossfadeController.maxSeconds.toDouble(),
                  step: 1,
                  onChanged: (value) =>
                      widget.state.markCrossFadeSeconds(value.round()),
                ),
              ),
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-gapless-switch'),
            child: switchTile(
              icon: AppIcons.musicNote,
              title: '无缝衔接',
              subtitle: widget.state.crossFadeSeconds > 0
                  ? '当前已开启交叉淡化（${widget.state.crossFadeSeconds} 秒），关闭交叉淡化后生效'
                  : '关闭交叉淡化时，下一首预装载完成后瞬间接上',
              value: widget.state.gaplessPlayback,
              onChanged: widget.state.markGaplessPlayback,
            ),
          ),
          switchTile(
            icon: AppIcons.volumeUp,
            title: '允许与其他应用同时播放',
            subtitle: '关闭时，其他应用播放音频会暂停极听',
            value: widget.state.allowAudioMixing,
            onChanged: widget.state.markAllowAudioMixing,
          ),
          IosListRow(
            leading: IosGlyph(AppIcons.speed),
            title: '默认倍速',
            trailing: IosPopUpButton<double>(
              options: _kSpeeds,
              selected: widget.state.speed,
              labelOf: speedShort,
              onChanged: (value) {
                widget.player.setSpeed(value);
                setState(() {});
              },
            ),
          ),
          // 模式统一读取队列，包含队列页独立控制的「播完即停」。
          IosListRow(
            leading: IosGlyph(AppIcons.repeat),
            title: '播放模式',
            trailing: SizedBox(
              width: 190,
              child: IosSegmented(
                // 「单曲」而不是「单回」：那个「回」是听书时代的量词，
                // 摆在音乐里没人知道它指的是一首歌。
                labels: const ['顺序', '单曲', '随机', '播完停'],
                selected: () {
                  final modeIdx = _kPlayModes.indexOf(widget.player.mode);
                  return modeIdx < 0 ? 0 : modeIdx;
                }(),
                onChanged: (index) {
                  HapticFeedback.selectionClick();
                  widget.player.setMode(_kPlayModes[index]);
                  setState(() {});
                },
              ),
            ),
          ),
        ]),
        subSection('歌词显示'),
        list(<Widget>[
          LyricFontSizeRow(
            state: widget.state,
            leading: IosGlyph(AppIcons.textSize),
          ),
          // 对齐与字体是「同一句话怎么排」，跟字号摆在一起：用户调这三项时
          // 心里是同一个动作。
          IosListRow(
            leading: IosGlyph(AppIcons.alignLeft),
            title: '歌词对齐',
            trailing: SizedBox(
              width: 150,
              child: IosSegmented(
                labels: const ['居中', '靠左'],
                selected: widget.state.lyricAlign == LyricAlign.left ? 1 : 0,
                onChanged: (index) {
                  HapticFeedback.selectionClick();
                  widget.state.markLyricAlign(
                    index == 1 ? LyricAlign.left : LyricAlign.center,
                  );
                  setState(() {});
                },
              ),
            ),
          ),
          IosListRow(
            leading: IosGlyph(AppIcons.font),
            title: '歌词字体',
            trailing: IosPopUpButton<LyricFont>(
              options: LyricFont.values,
              selected: widget.state.lyricFont,
              labelOf: (font) => font.label,
              onChanged: (value) {
                HapticFeedback.selectionClick();
                widget.state.markLyricFont(value);
                setState(() {});
              },
            ),
          ),
          LyricGlowSpeedRow(
            state: widget.state,
            leading: IosGlyph(AppIcons.speed),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-lyric-trans'),
            child: switchTile(
              icon: AppIcons.catCantonese,
              title: '显示歌词翻译',
              subtitle: '有译文的歌在原文下方多显示一行',
              value: widget.state.showLyricTranslation,
              onChanged: widget.state.markShowLyricTranslation,
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-lyric-romaji'),
            child: switchTile(
              icon: AppIcons.catMandarin,
              title: '显示罗马音',
              subtitle: '日文歌显示发音行，方便跟唱',
              value: widget.state.showLyricRomaji,
              onChanged: widget.state.markShowLyricRomaji,
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-lyric-offset-reset'),
            child: IosListRow(
              leading: IosGlyph(AppIcons.timer),
              title: '重置歌词时间偏移',
              subtitle:
                  '全局偏移 ${lyricOffsetLabel(widget.state.lyricOffsetMs)}，'
                  '按曲校正一并清零',
              trailing: IosRowAction(
                label: '重置',
                color: accent,
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.state.resetAllLyricOffsets();
                  setState(() {});
                  showToast('歌词时间偏移已全部重置');
                },
              ),
            ),
          ),
        ]),
        subSection('音质与移动网络'),
        // 移动网络省流：只在蜂窝网络下把实际音质封顶，不影响 Wi-Fi。
        list(<Widget>[
          KeyedSubtree(
            key: const ValueKey<String>('settings-cellular-saver'),
            child: switchTile(
              icon: AppIcons.speed,
              title: '移动网络限制音质',
              subtitle: '使用蜂窝数据时按下方上限降低音质，省流量',
              value: widget.state.cellularDataSaver,
              onChanged: widget.state.markCellularDataSaver,
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-cellular-quality'),
            child: IosListRow(
              leading: IosGlyph(AppIcons.musicNote),
              title: '移动网络最高音质',
              enabled: widget.state.cellularDataSaver,
              trailing: IosPopUpButton<MusicQuality>(
                enabled: widget.state.cellularDataSaver,
                options: const [
                  MusicQuality.k128,
                  MusicQuality.k320,
                  MusicQuality.flac,
                ],
                selected: widget.state.cellularQuality,
                labelOf: (q) => q.label,
                onChanged: (q) {
                  HapticFeedback.selectionClick();
                  widget.state.markCellularQuality(q);
                  setState(() {});
                },
              ),
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-wifi-only-preload'),
            child: switchTile(
              icon: AppIcons.cloud,
              title: '仅在 Wi-Fi 下预加载',
              subtitle: '蜂窝网络下不主动预下载下一首，正在放的照常播',
              value: widget.state.wifiOnlyPreload,
              onChanged: widget.state.markWifiOnlyPreload,
            ),
          ),
        ]),
        const SizedBox(height: MeiloSkin.gapCard),
        // 音质只给真有档位的平台（≥ 2 档）：B 站、评书、自建库都不分档。
        list(<Widget>[
          for (final platform in MusicQualityPrefs.selectable)
            qualityRow(platform),
        ]),
        subSection('定时与隐私'),
        list(<Widget>[
          actionTile(
            icon: AppIcons.timer,
            title: '定时关闭',
            value: _sleepMinutes == 0 ? '关闭' : '$_sleepMinutes 分钟',
            onTap: _pickSleep,
            valueColor: _sleepMinutes == 0 ? null : accent,
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-pause-history'),
            child: switchTile(
              icon: AppIcons.lock,
              title: '暂停记录听歌历史',
              subtitle: '开启后不写入最近播放与音乐回忆统计',
              value: widget.state.pauseListeningHistory,
              onChanged: widget.state.markPauseListeningHistory,
            ),
          ),
          // 片头片尾只对有声内容生效（音乐单曲不剪），副标如实写出来。
          switchTile(
            icon: AppIcons.skipNext,
            title: '跳过片头',
            subtitle: '每集开头 15 秒 · 有声内容生效',
            value: widget.state.skipIntro,
            onChanged: widget.state.markSkipIntro,
          ),
          switchTile(
            icon: AppIcons.skipPrevious,
            title: '跳过片尾',
            subtitle: '每集结尾 20 秒 · 有声内容生效',
            value: widget.state.skipOutro,
            onChanged: widget.state.markSkipOutro,
          ),
        ]),
      ],
    );

    /// 外观二级页：只留四行 —— 整页入口、主题模式、底栏材质、封面环境光。
    ///
    /// 整页入口那一行原先也叫「外观与界面」，和这一层（以及目录页那一行）
    /// 三处同名：点进去之前没人分得清「哪一层是哪个外观」。现在它叫
    /// 「高级外观与主题定制」，副标写明里面有什么。
    Widget appearancePage() {
      final material = skin?.navBarMaterial ?? kNavBarMaterial;
      // 与外观页同一条口径：总开关关着时 liquid 实际画成纯色面（见
      // `navGlassShell`），分段与副标就该显示纯色，否则勾着一档不存在的材质。
      final effective = material == NavBarMaterial.liquid &&
              !widget.state.hiTransGlass
          ? NavBarMaterial.solid
          : material;
      final selected = switch (effective) {
        NavBarMaterial.liquid => 0,
        NavBarMaterial.frosted => 1,
        NavBarMaterial.solid => 2,
      };
      return list(<Widget>[
        IosListRow(
          leading: IosGlyph(AppIcons.tune),
          title: '高级外观与主题定制',
          subtitle: '主题配色 · 强调色 · 播放页与动态封面',
          onTap: _openAppearance,
          trailing: Icon(
            AppIcons.chevronRight,
            size: 18,
            color: MeiloSkin.faint(isDark),
          ),
        ),
        themeTile(),
        // 材质档就地可改：省电模式是这一页最实用的一项，不该为了它再下钻一层。
        KeyedSubtree(
          key: const ValueKey<String>('settings-appearance-bar-material'),
          child: IosListRow(
            leading: IosGlyph(AppIcons.glass),
            title: '底栏与播放条材质',
            subtitle: switch (effective) {
              NavBarMaterial.liquid => '真折射与高光，视觉最通透（GPU 开销较高）',
              NavBarMaterial.frosted => '轻磨砂模糊，显著省电流畅',
              NavBarMaterial.solid => '零模糊纯色，老机型首选',
            },
            footer: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2),
              child: IosSegmented(
                labels: const <String>['液态玻璃', '轻磨砂', '纯色'],
                selected: selected,
                onChanged: (index) {
                  HapticFeedback.selectionClick();
                  final next = NavBarMaterial.values[index];
                  skin?.setNavBarMaterial(next);
                  kNavBarMaterial = next;
                  // 选「液态玻璃」时总开关必须是亮的：`navGlassShell` 判的是
                  // 「材质档 = liquid 且 kGlassHiTrans」，关着会退成纯色面。
                  if (next == NavBarMaterial.liquid &&
                      !widget.state.hiTransGlass) {
                    widget.state.markHiTransGlass(true);
                    kGlassHiTrans = true;
                  }
                  setState(() {});
                  showToast('底栏材质：${next.label}');
                },
              ),
            ),
          ),
        ),
        switchTile(
          icon: AppIcons.blur,
          title: '封面环境光',
          subtitle: '封面取色在播放页边缘缓慢呼吸',
          value: widget.state.ambientBreath,
          onChanged: (value) {
            widget.state.markAmbientBreath(value);
            kAmbientBreath = value;
          },
        ),
      ]);
    }

    /// 信息板块：版本、曲库、音源这些「它是什么」的事实，外加一份能直接
    /// 粘给开发者的诊断摘要。播放日志在目录页「诊断」那一节，排障时才看。
    Widget supportPage() => list([
      infoTile(icon: AppIcons.version, title: '版本', value: kAppVersionLabel),
      infoTile(
        icon: AppIcons.books,
        title: '曲库',
        value: '${widget.state.db.length} 项 · ${widget.state.totalEpisodes} 首',
      ),
      infoTile(
        icon: AppIcons.cloud,
        title: '音源',
        value: '${widget.player.sources.specs.length} 条链路 · 自动换源',
      ),
      // 诊断摘要：把上面几行散落的机器事实拼成一段纯文本。用户报「它就是
      // 不响」时，来回问三轮才凑齐的也就是这些。
      IosListRow(
        leading: IosGlyph(AppIcons.copyAll),
        title: '复制诊断信息',
        subtitle: '版本、机型与最近日志。',
        trailing: IosRowAction(
          label: '复制',
          onTap: _copyDiagnostics,
          color: accent,
        ),
      ),
    ]);

    /// 自建库板块：填地址口令、测试连接、保存、浏览书库入库。
    ///
    /// 配置的真相在页面里（用户可能改到一半就退出去），设置页只留一份
    /// 「保存过的」，靠回调更新 —— 副标题要报的是已保存的那份。
    Widget subsonicPage() => SubsonicPage(
      state: widget.state,
      config: _subConfig,
      onConfigChanged: (cfg) => setState(() => _subConfig = cfg),
    );

    /// 音源链路面板：规则源 + 每条链路此刻的连接状态。
    Widget sourceRulesPage() => SourceRulesPage(
      router: widget.player.sources,
      rules: widget.rules,
      deadSourceIds: _auditService.deadSourceIds,
    );

    /// 社区脚本页：页内自己读写 state.lxScripts，设置页只提供入口。
    Widget lxScriptsPage() =>
        LxScriptsPage(state: widget.state, hub: widget.lxHub);

    /// 音源优先级页：开关与脚本顺序都直接写回 state，路由器跟着 [AppState] 走。
    Widget sourcePriorityPage() =>
        SourcePriorityPage(state: widget.state, router: widget.player.sources);

    /// 音源体检页：报告与进度都在单例里，这一页只负责展示与「开始/停止」。
    Widget sourceAuditPage() => SourceAuditPage(
      router: widget.player.sources,
      state: widget.state,
      hub: widget.lxHub,
      service: _auditService,
    );

    /// 下载与缓存板块：预加载 → 网络与上限 → 三块缓存（音频 / 封面 / 歌词）。
    ///
    /// 每块各自是一段通栏列表，靠 16dp 留白断开：没有卡面替它们分界，缝再小
    /// 就连成一条读不出分组的行列了。
    Widget downloadPage() => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.downloads != null)
          DownloadTasksCard(
            downloads: widget.downloads!,
            onChanged: _reloadUsage,
          ),
        if (widget.downloads != null && widget.downloads!.tasks.isNotEmpty)
          const SizedBox(height: MeiloSkin.gapCard),
        PreloadSlider(
          ahead: widget.state.preloadAhead,
          onChanged: (ahead) {
            HapticFeedback.selectionClick();
            widget.state.markPreloadAhead(ahead);
          },
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        list(<Widget>[
          // 与播放页那一行同一个值（state.wifiOnlyPreload）：找「下载」的人
          // 会先来这里，找「网络」的人会去播放页，两处都能改。
          KeyedSubtree(
            key: const ValueKey<String>('settings-download-wifi-preload'),
            child: switchTile(
              icon: AppIcons.cloud,
              title: '仅在 Wi-Fi 下预加载',
              subtitle: '蜂窝网络下不主动预下载，正在放的照常播',
              value: widget.state.wifiOnlyPreload,
              onChanged: widget.state.markWifiOnlyPreload,
            ),
          ),
        ]),
        const SizedBox(height: MeiloSkin.gapCard),
        CacheBudgetRow(
          key: const ValueKey<String>('settings-cache-budget'),
          value: widget.state.audioCacheBudgetMb,
          onChanged: (mb) {
            HapticFeedback.selectionClick();
            widget.state.markAudioCacheBudgetMb(mb);
            setState(() {});
            // 调小上限会立刻 trim（markAudioCacheBudgetMb 里 fire-and-forget），
            // 占用行必须等那一轮删完再统计：立刻扫盘只会读到旧占用，
            // 用户看到「刚设成 256MB，占用还是 1.8GB」，以为没生效。
            unawaited(_reloadUsageAfterTrim());
            showToast(
              mb <= 0 ? '音频缓存已设为不限' : '音频缓存上限：${cacheBudgetLabel(mb)}',
            );
          },
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        CacheUsageRow(
          usage: _cacheUsage,
          clearing: _clearing,
          onClear: _clearAll,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        // 封面图与歌词是另外两批文件、另外两种单位（张 / 首），单独成行才
        // 说得清「清掉的到底是什么」。
        CacheBucketRow(
          icon: AppIcons.image,
          title: '封面图缓存',
          subtitle: '专辑与歌手封面，清了下次联网重新下载。',
          unit: '张',
          clearActionKey: const ValueKey<String>('cache-clear-cover'),
          load: widget.loadCoverUsage ?? CoverCache.usage,
          clear: CoverCache.clear,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        CacheBucketRow(
          icon: AppIcons.lyrics,
          title: '歌词缓存',
          subtitle: '已取到的歌词，清了下次播放重新抓取。',
          unit: '首',
          clearActionKey: const ValueKey<String>('cache-clear-lyric'),
          load: widget.loadLyricUsage ?? LyricDiskCache.usage,
          clear: LyricDiskCache.clear,
        ),
      ],
    );

    /// 数据与存储板块：先报有多少东西，再给能挪走它 / 复位它的动作。
    ///
    /// 顺序刻意是「统计 → 备份 → 隐私 → 清空 → 恢复默认」：清空永远挨着恢复
    /// 默认那一行之前，而且**都在最后**——不给它们任何挨着备份按钮的机会。
    Widget dataPage() => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DataSummaryCard(
          historyCount: widget.state.history.length,
          favCount: widget.state.favs.length,
          libraryCount: widget.state.db.length,
          episodeCount: widget.state.totalEpisodes,
          // 已下载的曲目数：磁盘索引（DownloadedLibraryStore）+ 本会话队列。
          downloadCount: _downloadTotal,
          // 本机扫描 / 导入的曲目数：这一行老调用点没有数据源，只有这里给。
          localCount: LocalMusicStore.shared.tracks.length,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        BackupCard(
          exporting: _exporting,
          importing: _restoring,
          onExport: _exportSettings,
          onImport: _importSettings,
          onExportFile: _exportSettingsToFile,
          onImportFile: _importSettingsFromFile,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        // 隐私开关的镜像：用户找「我的听歌记录怎么不记了」时会翻数据页，
        // 而不是播放页。写的是同一个 state.pauseListeningHistory。
        PauseHistoryRow(
          value: widget.state.pauseListeningHistory,
          onChanged: (value) {
            widget.state.markPauseListeningHistory(value);
            setState(() {});
          },
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        ClearHistoryRow(
          count: widget.state.history.length,
          onClear: _clearHistory,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        // 听歌统计与收听历史是两本账：前者是「音乐回忆」的累计，后者是最近
        // 听了什么。分成两行，用户才能只清想清的那一本。
        ClearListeningStatsRow(
          count: _listeningEventCount,
          onClear: _clearListeningStats,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        ResetDefaultsRow(
          key: const ValueKey<String>('data-reset-defaults'),
          onReset: _resetDefaults,
        ),
      ],
    );

    final open = _open;
    // 自建库与音源链路是从一级「扩展」直接进的诊断页，不再挂在「信息」下面：
    // 判定只看这两个布尔量，`_open` 保持 null，返回时回到目录页。
    final subsonic = _subOpen;
    final srcPanel = _srcOpen;
    final lxPanel = _lxOpen;
    final prioPanel = _prioOpen;
    final auditPanel = _auditOpen;
    final eqPanel = _eqOpen;
    final Widget body;
    // 先判两个下钻页：它们现在从目录页直接进，`_open` 一直是 null ——
    // 若先判 `open == null`，点「自建库」会永远停在目录页，看着像没反应。
    if (subsonic) {
      body = subsonicPage();
    } else if (eqPanel) {
      body = EqPage(state: widget.state);
    } else if (srcPanel) {
      body = sourceRulesPage();
    } else if (lxPanel) {
      body = lxScriptsPage();
    } else if (prioPanel) {
      body = sourcePriorityPage();
    } else if (auditPanel) {
      body = sourceAuditPage();
    } else if (open == null) {
      body = catalogue();
    } else {
      body = switch (open) {
        SettingsGroup.account => accountPage(),
        SettingsGroup.playback => playbackPage(),
        SettingsGroup.appearance => appearancePage(),
        SettingsGroup.download => downloadPage(),
        SettingsGroup.data => dataPage(),
        SettingsGroup.sources => sourcesPage(),
        SettingsGroup.support => supportPage(),
      };
    }

    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 目录页大标题与首页 / 发现 / 书库同一条基线（74dp 盒顶）。
          // 早先只留 10dp，四个 Tab 切过去标题会往上跳一下；纸面版没有这层
          // 交叠，换皮后并排看才发现。子页有自己的返回顶栏，仍用窄内距。
          // 判据是 hasDeepPage 而不是 `open`：自建库 / 音源链路 / 社区音源脚本
          // 这三个面板从目录页直接进，`open` 一直是 null，早先因此漏掉了自己的
          // 标题与返回键（页面上只剩一个「设置」大标题，退不回去）。
          final bool deep = hasDeepPage;
          final double top = deep
              ? (constraints.maxHeight < 600 ? 4.0 : 10.0)
              : 74.0;
          // 每条页面一个 key：早先所有页面共用 'view-settings'，从滚到一半的
          // 目录页点进深层页，会直接落在那页的第 500px 处（PageStorage 按 key
          // 还了目录页的偏移）。分开之后深层页一律从顶部开始，回目录页仍记得
          // 原来的位置。
          final String pageKey = auditPanel
              ? 'audit'
              : (eqPanel
                    ? 'eq'
                    : (prioPanel
                          ? 'prio'
                          : (lxPanel
                                ? 'lx'
                                : (srcPanel
                                      ? 'src'
                                      : (subsonic
                                            ? 'sub'
                                            : (open?.name ?? 'home'))))));
          final groupTitle = auditPanel
              ? '音源体检'
              : (eqPanel
                    ? '均衡器'
                    : (prioPanel
                          ? '音源优先级'
                          : (lxPanel
                                ? '社区音源脚本'
                                : (srcPanel
                                      ? '音源链路'
                                      : (subsonic
                                            ? '自建库'
                                            : (open?.title ?? '设置'))))));
          final String currentPageKey = 'view-settings-$pageKey';
          final Widget scopedView = NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.vertical) {
                _scrollOffset.value = notification.metrics.pixels;
              }
              return false;
            },
            child: CustomScrollView(
              key: PageStorageKey<String>(currentPageKey),
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                if (deep)
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _SettingsHeaderDelegate(
                      topPad: top,
                      notifier: _scrollOffset,
                      title: groupTitle,
                      onBack: () {
                        HapticFeedback.selectionClick();
                        closeDeepPage();
                      },
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(16, top, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
                        child: ValueListenableBuilder<double>(
                          valueListenable: _scrollOffset,
                          builder: (context, offset, _) {
                            final opacity = (1 - offset / 36).clamp(0.0, 1.0);
                            return Opacity(
                              opacity: opacity,
                              child: const KeyedSubtree(
                                key: Key('settings-large-title'),
                                child: _SettingsLargeTitle(),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    calculateBottomInset(
                          context,
                          hasActiveTrack: widget.state.hasActiveTrack,
                          measured: widget.state.bottomClusterHeight,
                        ) +
                        24,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: AnimatedSwitcher(
                      duration: Motion.fast,
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: KeyedSubtree(
                        key: ValueKey<String>(pageKey),
                        child: body,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          if (deep) return scopedView;
          return Stack(
            children: [
              scopedView,
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _scrollOffset,
                  builder: (context, offset, _) {
                    final progress = (offset / 36).clamp(0.0, 1.0);
                    if (progress <= 0.01) return const SizedBox.shrink();
                    return ClipRect(
                      child: BackdropFilter(
                        filter:
                            ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: MeiloSkin.page(isDark)
                                .withValues(alpha: 0.82 * progress),
                            border: Border(
                              bottom: BorderSide(
                                color: MeiloSkin.hairline(isDark)
                                    .withValues(alpha: progress),
                                width: IosKit.hairline,
                              ),
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '设置',
                            style: MeiloType.headline(letterSpacing)
                                .copyWith(
                              color: MeiloSkin.text(isDark)
                                  .withValues(alpha: progress),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 目录页的一行：图标片 + 板块名 + 一句话说明 + 箭头。
class _GroupRow extends StatelessWidget {
  const _GroupRow({required this.group, this.summary, required this.onTap});

  final SettingsGroup group;

  /// 覆盖板块说明：缓存那行要显示实时占用，枚举里写死的那句做不到。
  final String? summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IosListRow(
      // 行首是裸字形：板块之间不再靠彩色方片分类，靠的是上方那行分组小标题。
      leading: IosGlyph(group.icon),
      title: group.title,
      subtitle: summary ?? group.summary,
      onTap: onTap,
      trailing: Icon(
        AppIcons.chevronRight,
        size: 18,
        color: MeiloSkin.faint(dark),
      ),
    );
  }
}

/// 目录页大标题。单独抽出来，ValueListenableBuilder 只重建这一段。
class _SettingsLargeTitle extends StatelessWidget {
  const _SettingsLargeTitle();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    return Text(
      '设置',
      style: MeiloType.largeTitle(tracking)
          .copyWith(color: MeiloSkin.text(isDark)),
    );
  }
}

/// 二级页吸顶顶栏代理：静止时完全透明以透出纸面/渐变背景，滚动后渐入毛玻璃。
class _SettingsHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _SettingsHeaderDelegate({
    required this.topPad,
    required this.notifier,
    required this.title,
    required this.onBack,
  });

  final double topPad;
  final ValueNotifier<double> notifier;
  final String title;
  final VoidCallback onBack;

  double get _extent => topPad + MeiloSkin.iconButton + 16;

  @override
  double get minExtent => _extent;

  @override
  double get maxExtent => _extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return ValueListenableBuilder<double>(
      valueListenable: notifier,
      builder: (context, offset, _) {
        final progress = (offset / 16).clamp(0.0, 1.0);
        return _GroupHeaderContent(
          topPad: topPad,
          title: title,
          onBack: onBack,
          frosted: offset > 2,
          progress: progress,
        );
      },
    );
  }

  @override
  bool shouldRebuild(covariant _SettingsHeaderDelegate old) =>
      old.topPad != topPad ||
      old.notifier != notifier ||
      old.title != title ||
      old.onBack != onBack;
}

class _GroupHeaderContent extends StatelessWidget {
  const _GroupHeaderContent({
    required this.topPad,
    required this.title,
    required this.onBack,
    required this.frosted,
    required this.progress,
  });

  final double topPad;
  final String title;
  final VoidCallback onBack;
  final bool frosted;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final header = Padding(
      padding: EdgeInsets.fromLTRB(16, topPad, 16, 16),
      child: Row(
          children: [
            Semantics(
              button: true,
              label: '返回设置',
              child: Pressable(
                onTap: onBack,
                builder: (context, pressed) => Container(
                  width: MeiloSkin.iconButton,
                  height: MeiloSkin.iconButton,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: (dark
                            ? MeiloSkin.elevated(true)
                            : MeiloSkin.card(false))
                        .withValues(alpha: pressed ? 0.8 : 1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    AppIcons.chevronLeft,
                    size: 24,
                    color: MeiloSkin.text(dark),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeiloType.title1(tracking)
                    .copyWith(color: MeiloSkin.text(dark)),
              ),
            ),
          ],
        ),
      );
    if (!frosted) return header;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18 * progress, sigmaY: 18 * progress),
        child: Container(
          decoration: BoxDecoration(
            color: MeiloSkin.page(dark).withValues(alpha: 0.82 * progress),
            border: Border(
              bottom: BorderSide(
                color: MeiloSkin.hairline(dark).withValues(alpha: progress),
                width: IosKit.hairline,
              ),
            ),
          ),
          child: header,
        ),
      ),
    );
  }
}

/// 播放日志二级弹层：全文可滚，不占设置目录的版面。
Future<void> _openPlayerLogSheet(BuildContext context, List<String> log) async {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final tracking =
      SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MeiloSkin.elevated(dark),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.62,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(
                    color: MeiloSkin.hairline(dark),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '播放日志',
                      style: MeiloType.headline(tracking)
                          .copyWith(color: MeiloSkin.text(dark)),
                    ),
                  ),
                  IosRowAction(
                    label: '复制',
                    color: iosAccent(context),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: log.join('\n')));
                      showToast('播放日志已复制');
                    },
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                itemCount: log.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    log[i],
                    style: MeiloType.footnote(tracking)
                        .copyWith(height: 1.5, color: MeiloSkin.sub(dark)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
