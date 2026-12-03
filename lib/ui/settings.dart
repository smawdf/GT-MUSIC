import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ios/app_icons.dart';
import 'ios/sheet.dart';
import 'ios/subpage_stack.dart';
import '../account/account_store.dart';
import '../audio_crossfade.dart';
import '../app_info.dart';
import '../app_update.dart';
import '../audio_cache.dart';
import '../audio_output.dart';
import '../core/lyric_style.dart';
import '../core/liquid_theme_reveal.dart';
import '../core/meilo_skin.dart';
import '../core/meilo_type.dart';
import '../core/player_log_formatter.dart';
import '../app_mode.dart';
import '../audio_eq.dart';
import '../core/settings_backup.dart';
import '../core/skin_controller.dart';
import '../core/theme_controller.dart';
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
import 'audio_output_sheet.dart';
import '../downloads.dart';
import 'cache_page.dart';
import 'common.dart';
import 'data_page.dart';
import 'eq_page.dart';
import 'lx_scripts_page.dart';
import 'lyric_rows.dart';
import 'sleep_sheet.dart';
import 'smart_failover_sheet.dart';
import 'source_audit_page.dart';
import 'source_priority_page.dart';
import 'source_rules_page.dart';
import 'subsonic_page.dart';
import 'toast.dart';
import 'update_sheet.dart';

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
/// 也会把页面底色换成不透明 Scaffold 底。三级（目录 → 板块 → 深层页）改由
/// [IosSubpageStack] 在本页矩形里演 iOS 推入动画：底栏与透底画布原地不动，
/// 父页全程挂载，左边缘还能跟手右滑返回。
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

  /// 检查更新 / 下载安装 / 更新日志的服务入口。默认自己 new 一个（真实网络 +
  /// 原生通道）；测试可注入假实现，免得在 widget 测试里等真实网络。
  final AppUpdateService? appUpdateService;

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
    this.appUpdateService,
  });

  @override
  State<SettingsView> createState() => SettingsViewState();
}

/// 设置栈里可以再下钻一层的页面。
///
/// 早先这里是 6 个各自的布尔量（`_subOpen` / `_srcOpen` / `_lxOpen` /
/// `_prioOpen` / `_auditOpen` / `_eqOpen`）：每加一个面板要改 declare / 开 /
/// 关 / 复位 / 判定 / 选页 六处，漏一处就是「点进去退不出来」或「标题写着
/// 音源链路、页面却是自建库」。现在只存「停在哪一页」，其余全是推导。
///
/// 它们都不是 [SettingsGroup]：目录页上不该为「自建库」「音源体检」这类一次性
/// 配置 / 诊断多出六行入口，它们挂在「音源」与「应用」二级页下面。
enum _DeepPage {
  subsonic('自建库', 'sub'),
  eq('均衡器', 'eq'),
  sourceRules('音源链路', 'src'),
  lxScripts('社区音源脚本', 'lx'),
  sourcePriority('音源优先级', 'prio'),
  sourceAudit('音源体检', 'audit');

  const _DeepPage(this.title, this.key);

  /// 二级页顶栏标题。
  final String title;

  /// 页面标识的尾段（拼进推入栈的 entry id 与滚动视图的 ValueKey）：
  /// 每页一个，换页时不会串用上一页的滚动状态。
  final String key;
}

class SettingsViewState extends State<SettingsView> {
  /// 强调色跟随皮肤（accentFor 按深浅解析成系统红 / 其深色版）。
  Color get _accent => iosAccent(context);

  /// 当前展开的板块；null = 停在目录页。
  SettingsGroup? _open;

  /// 当前停在哪个深层页；null = 没下钻。
  ///
  /// 一个值就够：这些页彼此互斥（同屏只显示一页），也就不存在「两个都开着」
  /// 这种要靠布尔量互相兜底的状态。
  _DeepPage? _deep;

  /// 音频输出设备（蓝牙 / 耳机 / 扬声器）的控制器。
  ///
  /// 设置页自己持有一份：播放页那份是随播放舞台建的，用户从设置里换输出时
  /// 播放页可能还没被创建过。`start()` 只订阅一次热插拔，重复调用是空操作。
  late final AudioOutputController _audioOutput = AudioOutputController();

  /// 自建歌单条数。数据页那行「自建歌单」要报的数，进页面前读一次。
  int _playlistCount = 0;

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

  /// 检查更新的服务。只在「服务与支持 → 检查更新 / 更新日志」里用到，
  /// 所以懒建：绝大多数用户从进设置到退出都不会碰它。
  AppUpdateService? _updateService;

  /// 上一次检查的结果。不为 null 且 [AppUpdateCheck.hasUpdate] 时，
  /// 「检查更新」那一行右侧亮起「发现新版」。
  AppUpdateCheck? _updateCheck;

  /// 正在检查：连点两次不该打两遍 GitHub 接口。
  bool _checkingUpdate = false;

  /// 每个平台音质那一行的锚点：档位菜单要贴着它弹。
  ///
  /// 用整页的 `context` 算 anchor 会弹到屏幕外（同播放页的胶囊，见
  /// lib/ui/now_playing.dart 的 `_qualityChipKey`）。

  /// 是否停在二级页面（板块页或深层页）。Shell 的返回键靠它决定「退一层」还是
  /// 「退出 App」。
  ///
  /// 判据只取这两处状态：板块页看 [_open]，下钻页看 [_deep]。早先那 6 个布尔量
  /// 各自代表一页，加一页就要在这里补一行 —— 漏掉的结果是系统返回键当场退出
  /// App，刚填一半的地址也跟着没了。
  bool get hasDeepPage => _open != null || _deep != null;

  /// 把「现在还在深层吗」告诉 Shell。
  ///
  /// 判据统一取 [hasDeepPage]：Shell 侧自带同值短路（lib/main.dart 的
  /// onDeepChanged），多喊一次不会重绘。所有改变深度的入口（[_openDeep] /
  /// [_setOpen] / [closeDeepPage]）都必须经过 [_togglePanel] 或 [_setOpen]，
  /// 漏喊一次 Shell 就以为停在目录页，系统返回键当场退出 App。
  void _syncDeep() => widget.onDeepChanged?.call(hasDeepPage);

  /// Home 头像入口：直接跳到账号板块。
  void openGroup(SettingsGroup group) => _setOpen(group);

  /// 内层深层页的开关都从这里走：改完状态立刻同步一次给 Shell。
  ///
  /// 滚动位移不再在这里归零：每一层子页自己持有一份滚动状态（见
  /// [_SettingsLayerPage]），切页时父页的偏移根本不会被碰到 —— 早先共用
  /// 一个 `_scrollOffset` 并强行写 0，返回时顶栏会先变透明一帧再补回来。
  void _togglePanel(VoidCallback change) {
    setState(change);
    _syncDeep();
  }

  /// 打开一个深层页。
  void _openDeep(_DeepPage page) {
    HapticFeedback.selectionClick();
    _togglePanel(() => _deep = page);
  }

  /// 系统返回键被 Shell 拦下时调这里：先退深层页，再退板块，最后才轮到 Shell
  /// 退出 App。
  ///
  /// 深层页必须先单独收：它们挂在某个板块下面（音源 / 应用），直接整组退出去
  /// 会一次跳两级 —— 用户按一下返回却回到了目录，刚填一半的地址也跟着没了。
  void closeDeepPage() {
    if (_deep != null) {
      _togglePanel(() => _deep = null);
      return;
    }
    _setOpen(null);
  }

  void _setOpen(SettingsGroup? group) {
    if (_open == group) {
      // 同一个板块再进来也要收掉内层：否则从深层页退出去再点回来，会直接
      // 落在那一页上，看起来像「音源」变成了另一个页面。
      if (group != null && _deep != null) {
        _togglePanel(() => _deep = null);
      }
      return;
    }
    setState(() {
      _open = group;
      _deep = null;
    });
    // 进下载板块要重新数一遍：上一次进来之后可能又听了几集。
    if (group == SettingsGroup.download) _reloadUsage();
    // 听歌统计会在播放时一直长，数据页与「自建歌单」行进页面前各对齐一次。
    if (group == SettingsGroup.data) {
      _reloadListeningEvents();
      unawaited(_reloadPlaylists());
      // 数据板块那行「已下载 N 首」读的是磁盘索引。
      unawaited(_reloadDownloaded());
    }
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
    // 自建歌单条数：数据页的统计要报「有几个歌单」，同样是本地 JSON。
    unawaited(_reloadPlaylists());
    // 别处新建 / 删除歌单（或恢复备份后 revision++）时这里要重新数一遍，
    // 否则数据页的「自建歌单」会一直停在进设置那一刻的数字。
    CustomPlaylistStore.revision.addListener(_onPlaylistsChanged);
    // 输出设备列表只列一次并订阅热插拔：拔掉蓝牙后设置页那行要跟着变。
    unawaited(_audioOutput.start());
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
    if (mounted && _deep != _DeepPage.sourceAudit) setState(() {});
  }

  @override
  void dispose() {
    CustomPlaylistStore.revision.removeListener(_onPlaylistsChanged);
    _auditService.removeListener(_onAuditChanged);
    _audioOutput.dispose();
    super.dispose();
  }

  /// 读一次账号落盘，只用来给「账号」那一行换副标题。
  Future<void> _reloadAccounts() async {
    final book = await const AccountStore().load();
    if (!mounted) return;
    setState(() => _acctCount = book.count);
  }

  /// 自建歌单条数变了（新建 / 删除 / 恢复备份）时重新读一遍。
  void _onPlaylistsChanged() => unawaited(_reloadPlaylists());

  /// 读一次自建歌单条数。
  ///
  /// 数据页原来没传 `playlistCount`，那一行「自建歌单」在 `data_page.dart` 里
  /// 明明写好了却永远是隐藏的：用户备份完想知道自己带走几个歌单，页面上找不到。
  Future<void> _reloadPlaylists() async {
    int count;
    try {
      count = (await CustomPlaylistStore.load()).length;
    } catch (_) {
      count = 0;
    }
    if (!mounted || count == _playlistCount) return;
    setState(() => _playlistCount = count);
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
      await _applyBackup(
        skin: skin,
        mode: mode,
        theme: theme,
        body: data?.text ?? '',
      );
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
    // 「数据与存储」页那行「自建歌单 N」也要立刻跟着变：revision 的监听方
    // 会重读，这里再主动补一次，避免页面不在树上时错过通知。
    unawaited(_reloadPlaylists());
    // 听歌统计账本也可能被内容段整段换掉：入口那行「N 次播放」得重新报数，
    // 否则「恢复完备份，音乐回忆还是 0 条」。
    unawaited(_reloadListeningEvents());
    if (skin != null) await skin.reload();
    if (theme != null) await theme.reload();
    if (mode != null) await mode.reload();
    kAmbientBreath = widget.state.ambientBreath;
    kGlassHiTrans = widget.state.hiTransGlass;
    // 液态玻璃的折射 / 透明度也是全局读口：皮肤重读之后这里必须再同步一次，
    // 否则底栏会停在恢复前的参数上（备份里是清透水滴，界面仍是旧观感）。
    kGlassRefraction = skin?.glassRefraction ?? kDefaultGlassRefraction;
    kGlassTransparency = skin?.glassTransparency ?? kDefaultGlassTransparency;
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
    kGlassRefraction = skin?.glassRefraction ?? kDefaultGlassRefraction;
    kGlassTransparency = skin?.glassTransparency ?? kDefaultGlassTransparency;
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

  /// 更新服务的懒建入口。
  ///
  /// 放在 getter 里而不是 initState：设置页是全 App 最常打开的一页，
  /// 而「检查更新」可能一整年都没人点 —— 不该为它提前建一份 HttpClient。
  AppUpdateService get _updates =>
      _updateService ??= widget.appUpdateService ?? AppUpdateService();

  /// 「检查更新」：拉一次 GitHub Releases，弹出检查结果表。
  ///
  /// 一次请求同时服务两件事（需求如此）：检查最新正式版 + 更新日志时间线。
  /// 结果留一份在 [_updateCheck]，行尾据此亮「发现新版」；下次进来不用重查
  /// 也能看见上一次的结论。
  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    HapticFeedback.selectionClick();
    setState(() => _checkingUpdate = true);
    AppUpdateCheck? check;
    Object? failure;
    try {
      check = await _updates.checkForUpdate();
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      _updateCheck = check;
    });
    if (failure != null) {
      final reason = switch (failure) {
        AppUpdateException e => e.message,
        TimeoutException _ => '请求超时',
        _ => '网络不可用',
      };
      showToast('检查更新失败：$reason');
      return;
    }
    // 已是最新时也弹：需求要的是「明确提示当前已是最新版本」，点完没反应
    // 会让人以为按钮坏了。
    await showAppUpdateSheet(context, service: _updates, initialCheck: check);
  }

  /// 「更新日志」：GitHub Releases 时间线。
  Future<void> _openChangelog() async {
    HapticFeedback.selectionClick();
    await showChangelogSheet(context, service: _updates);
  }

  int get _sleepMinutes => widget.state.sleepMinutes;

  /// 有没有任何歌词偏移可清：全局偏移，或正在听的那一首的按曲校正。
  ///
  /// 两处都是 0 时「重置」按钮不亮也不可点 —— 挂了颗能点的按钮却什么也不会变，
  /// 用户会怀疑是不是没生效。按曲那部分只能查当前曲：`AppState` 没有对外暴露
  /// 按曲偏移表的遍历口（那张表是「哪首偏了就记哪首」的稀疏表）。
  bool get _lyricOffsetDirty {
    if (widget.state.lyricOffsetMs != 0) return true;
    final s = widget.state;
    // 任何一首有按曲校正都算「有偏移可清」：只看当前曲的话，用户在别的歌上
    // 调过、现在播着一首干净的，重置键就会误置灰 —— 点下去明明能清掉东西。
    if (s.hasPerSongLyricOffsets) return true;
    final rid = s.episode(s.bookId, s.epIndex)?.rid ?? '';
    return rid.isNotEmpty && s.lyricOffsetForRid(rid) != 0;
  }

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
      // 没有状态可报时只留一枚披露箭头：以前这里固定塞一个空 Text +
      // 2dp 间隔，行尾就空出一小段「什么都没写」的缝，看着像内容没加载完。
      // 智能换源那一行正是这种「点进去改，回来不用报值」的入口。
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value.isNotEmpty) ...[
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
          ],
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
        subtitle: '本平台最高 ${MusicQuality.highestOf(platform).label}，取不到自动降级',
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
        return infoTile(icon: AppIcons.receipts, title: '播放日志', value: '暂无记录');
      }
      return actionTile(
        icon: AppIcons.receipts,
        title: '播放日志',
        value: '共 ${log.length} 条',
        onTap: () {
          HapticFeedback.selectionClick();
          _openPlayerLogSheet(
            context,
            log,
            onClear: widget.state.clearEventLog,
          );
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
      onTap: () => _openDeep(_DeepPage.subsonic),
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
      onTap: () => _openDeep(_DeepPage.sourceRules),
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
        onTap: () => _openDeep(_DeepPage.lxScripts),
      );
    }

    /// 音源优先级入口：紧挨着脚本那一行 —— 「收进来了」之后第一件想问的就是
    /// 「它和内置链路谁先跑」。行尾直接报当前答案，不用点进去才知道。
    Widget sourcePriorityRow() => actionTile(
      icon: AppIcons.swapVert,
      title: '音源优先级',
      value: widget.state.scriptsFirst ? '脚本优先' : '脚本兜底',
      valueColor: widget.state.scriptsFirst ? accent : null,
      onTap: () => _openDeep(_DeepPage.sourcePriority),
    );

    /// 智能换源入口：音源页第一行。
    ///
    /// 行尾**不再**报配置摘要（`母带失败自动降级 · 跨脚本 / 跨平台` 这类
    /// 绿色文字）。理由：那是一句「怎么走」的规则说明，不是当前状态 ——
    /// 它几乎永远不变，却把行尾挤满、还用强调色假装有东西正在生效。真正要
    /// 改的人在副标题里已经读到一句同样的概述，点进去就是完整面板；
    /// 行尾留一枚披露箭头反而更像 iOS 的设置项。
    Widget smartFailoverRow() {
      return actionTile(
        icon: AppIcons.swapVert,
        title: '智能换源',
        subtitle: '母带失败自动降级 · 跨脚本 / 跨平台',
        value: '',
        onTap: () => showSmartFailoverSheet(
          context: context,
          state: widget.state,
          dark: MeiloSkin.sheetDark(context),
        ),
      );
    }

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
        onTap: () => _openDeep(_DeepPage.sourceAudit),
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
          // 藏在二十多行里要点两层才够得着。行尾直接报当前预设，副标同时交代
          // 「均衡器 + 音量平衡」两件事 —— 这一页管的是全部音效，不只是 EQ。
          KeyedSubtree(
            key: const ValueKey<String>('settings-root-eq-entry'),
            child: actionTile(
              icon: AppIcons.equalizer,
              title: '均衡器与音效',
              subtitle: '5 段频响 · 音量平衡${widget.state.soundCheck ? '开' : '关'}',
              value: EqPreset.fromId(widget.state.eqPreset).label,
              valueColor: widget.state.eqEnabled ? accent : null,
              onTap: () => _openDeep(_DeepPage.eq),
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
      // 不拉伸的话三个分组小标题会按 Column 的默认（居中）对齐，缩进跟下面的
      // 列表对不上；`list()` 自己撑满宽度，所以标题看着像贴在了中间。
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        subSection('在线音源与脚本'),
        list(<Widget>[
          smartFailoverRow(),
          sourcesRow(),
          lxScriptsRow(),
          sourcePriorityRow(),
        ]),
        const SizedBox(height: MeiloSkin.gapCard),
        subSection('自建媒体库'),
        list(<Widget>[subsonicRow()]),
        const SizedBox(height: MeiloSkin.gapCard),
        subSection('健康诊断'),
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
              subtitle: 'Apple Music 风格 5 段数轴与预设',
              value: EqPreset.fromId(widget.state.eqPreset).label,
              valueColor: widget.state.eqPreset == 'off' ? null : accent,
              onTap: () => _openDeep(_DeepPage.eq),
            ),
          ),
          // 音频输出：蓝牙 / 耳机 / 本机扬声器就地换，不必回播放页翻那一层弹层。
          // 行尾报当前设备名 —— 「现在到底从哪儿出声」是这一行唯一的信息。
          KeyedSubtree(
            key: const ValueKey<String>('settings-audio-output'),
            child: ListenableBuilder(
              listenable: _audioOutput,
              builder: (context, _) => actionTile(
                icon: AppIcons.airplay,
                title: '音频输出',
                subtitle: _audioOutput.hasExternalActive
                    ? '正在用外接设备播放'
                    : '蓝牙 / 耳机 / 本机扬声器',
                value: _audioOutput.activeDevice.name,
                onTap: () {
                  HapticFeedback.selectionClick();
                  showAudioOutputSheet(
                    context: context,
                    controller: _audioOutput,
                    dark: isDark,
                  );
                },
              ),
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
            // 起播淡入用「播放」字形：不要再和均衡器 / 交叉淡化共用同一枚
            // `equalizer` —— 三个开关顶着同一颗图标，等于告诉用户它们是一件事。
            icon: AppIcons.play,
            title: '起播淡入',
            // 「起播淡入」与下面的「交叉淡化」是两件事：这里只管这一首起播那
            // 一下，交叉淡化才是两首交叠。副标写清楚，免得用户以为重复了。
            subtitle: '单曲起播时平滑淡入，不改变两首之间的交叠',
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
                leading: IosGlyph(AppIcons.swapVert),
                title: '交叉淡化',
                trailing: Text(
                  widget.state.crossFadeSeconds == 0
                      ? '关'
                      : '${widget.state.crossFadeSeconds} 秒',
                  style: MeiloType.body(letterSpacing).copyWith(
                    // 「关」是「没有这一档」，不该亮成强调色 —— 亮着会让人以为
                    // 当前生效的是某个值（0 秒其实就是没开）。
                    color: widget.state.crossFadeSeconds == 0
                        ? MeiloSkin.sub(isDark)
                        : accent,
                  ),
                ),
                footer: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    IosSlider(
                      value: widget.state.crossFadeSeconds.toDouble(),
                      min: 0,
                      max: CrossfadeController.maxSeconds.toDouble(),
                      step: 1,
                      onChanged: (value) =>
                          widget.state.markCrossFadeSeconds(value.round()),
                    ),
                    // 两端刻度：IosSlider 没有 divisions，光看滑块位置说不出
                    // 「最多能拖多长」。
                    Row(
                      children: [
                        Text(
                          '0 秒',
                          style: MeiloType.caption1(letterSpacing)
                              .copyWith(color: MeiloSkin.sub(isDark)),
                        ),
                        const Spacer(),
                        Text(
                          '${CrossfadeController.maxSeconds} 秒',
                          style: MeiloType.caption1(letterSpacing)
                              .copyWith(color: MeiloSkin.sub(isDark)),
                        ),
                      ],
                    ),
                  ],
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
          //
          // 四段控件下沉到 footer：塞在 `width: 190` 的 trailing 里时，「播完停」
          // 会被挤成「播完…」，用户看不出第四档到底是什么。
          IosListRow(
            leading: IosGlyph(AppIcons.repeat),
            title: '播放模式',
            subtitle: switch (_kPlayModes.indexOf(widget.player.mode)) {
              1 => '反复播放当前这一首',
              2 => '下一首随机挑，队列顺序不变',
              3 => '播完队列最后一首就停',
              _ => '按顺序播完整个队列',
            },
            footer: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2),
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
          // 快捷微调入口：这一根滑杆改的是**全局**偏移，口径与歌词页那张
          // 「歌词显示」表里的「时间轴校正」完全一致（同一个 state 字段）。
          // 摆在这里是因为「重置」那一行紧挨着它 —— 先能微调，再谈清零。
          LyricOffsetRow(
            state: widget.state,
            leading: IosGlyph(AppIcons.timer),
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
          // 繁简：只影响歌词正文，是「同一句词怎么写」的最后一档。
          // 与播放页「更多操作」表里那一格是同一份状态（AppState.lyricSimplified），
          // 关掉后播放条与播放页同时按源站原文显示。
          KeyedSubtree(
            key: const ValueKey<String>('settings-lyric-simplified'),
            child: switchTile(
              icon: AppIcons.textSize,
              title: '歌词自动转简体',
              subtitle: '繁体歌词按简体显示，关闭后保留原文',
              value: widget.state.lyricSimplified,
              onChanged: (v) {
                unawaited(widget.state.setLyricSimplified(v));
                setState(() {});
              },
            ),
          ),
          KeyedSubtree(
            key: const ValueKey<String>('settings-lyric-offset-reset'),
            child: IosListRow(
              leading: IosGlyph(AppIcons.restore),
              title: '重置歌词时间偏移',
              subtitle: _lyricOffsetDirty
                  ? '全局偏移 ${lyricOffsetLabel(widget.state.lyricOffsetMs)}，'
                        '按曲校正一并清零'
                  : '现在没有任何偏移，不必重置',
              // 全局与按曲都是 0 时置灰且点不动：一颗能点却什么都不改变的按钮
              // 会让人以为「点了没生效」。
              trailing: IosRowAction(
                label: '重置',
                color: _lyricOffsetDirty ? accent : MeiloSkin.faint(isDark),
                onTap: _lyricOffsetDirty
                    ? () {
                        HapticFeedback.selectionClick();
                        widget.state.resetAllLyricOffsets();
                        setState(() {});
                        showToast('歌词时间偏移已全部重置');
                      }
                    : null,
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
        // 片头片尾只对有声内容生效（音乐单曲不剪），所以从「定时与隐私」里
        // 搬出来单独成段：把它们摆在「暂停记录听歌历史」下面，等于说这两件事
        // 是一类隐私开关。
        subSection('有声内容'),
        list(<Widget>[
          switchTile(
            icon: AppIcons.skipNext,
            title: '跳过片头',
            subtitle: '每集开头 15 秒 · 仅有声内容生效',
            value: widget.state.skipIntro,
            onChanged: widget.state.markSkipIntro,
          ),
          switchTile(
            icon: AppIcons.skipPrevious,
            title: '跳过片尾',
            subtitle: '每集结尾 20 秒 · 仅有声内容生效',
            value: widget.state.skipOutro,
            onChanged: widget.state.markSkipOutro,
          ),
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
        ]),
      ],
    );

    /// 外观二级页：只留四行 —— 整页入口、主题模式、液态玻璃摘要、封面环境光。
    ///
    /// 整页入口那一行原先也叫「外观与界面」，和这一层（以及目录页那一行）
    /// 三处同名：点进去之前没人分得清「哪一层是哪个外观」。现在它叫
    /// 「高级外观与主题定制」，副标写明里面有什么。
    Widget appearancePage() {
      final double refraction = skin?.glassRefraction ?? kGlassRefraction;
      final double transparency = skin?.glassTransparency ?? kGlassTransparency;
      // 材质档已取消：这里只报当前连续参数，改值一律进外观页（那里有
      // 实时预览，调起来才有参照）。点击整行与上面的入口是同一个去处。
      final String summary =
          '折射 ${(refraction * 100).round()}% · '
          '透明 ${(transparency * 100).round()}%';
      // 窄屏（< 380dp）把读数挪进副标题、行尾只留一颗箭头：
      // 「折射 83% · 透明 12%」这串字塞在 trailing 里会把 IosListRow 的
      // Row 顶出去（320dp 实测溢出 80px、390dp 也还有 9.5px，chevron 直接
      // 被挤出屏幕边缘）。副标题那一栏有整行宽度可用，读数放得下，
      // 标题也不会被挤成两行。
      final double screenWidth = MediaQuery.sizeOf(context).width;
      final bool compact = screenWidth < 380;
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
        // 连续参数只读摘要：这里不再放磨砂/纯色三段控件，改值与实时预览
        // 都在外观页那两块滑块上。
        KeyedSubtree(
          key: const ValueKey<String>('settings-appearance-glass-summary'),
          child: IosListRow(
            leading: IosGlyph(AppIcons.glass),
            title: '液态玻璃',
            subtitle: compact ? summary : '折射强度与透明度在外观页实时调节',
            onTap: _openAppearance,
            trailing: compact
                ? Icon(
                    AppIcons.chevronRight,
                    size: 16,
                    color: MeiloSkin.faint(isDark),
                  )
                : ConstrainedBox(
                    // 宽屏也留一道上限：极端字号（2x）下同样不许顶穿整行。
                    constraints: const BoxConstraints(maxWidth: 176),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeiloType.body(MeiloType.defaultTracking)
                                .copyWith(color: MeiloSkin.sub(isDark)),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          AppIcons.chevronRight,
                          size: 16,
                          color: MeiloSkin.faint(isDark),
                        ),
                      ],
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

    /// 信息板块：版本与曲库这些「它是什么」的事实，外加一份能直接粘给开发者的
    /// 诊断摘要。
    ///
    /// 这里不再重复「音源 N 条链路」：那一行已经在「音源」板块入口上写着，同一个
    /// 数字在同一页出现两次，用户会以为其中一个是别的什么东西。播放日志留在
    /// 目录页的「诊断与信息」一段里（它是「出事了才看」的实时内容，不是版本号
    /// 这类静态事实）。
    Widget supportPage() => list([
      infoTile(icon: AppIcons.version, title: '版本', value: kAppVersionLabel),
      // 检查更新：一次 GitHub Releases 请求同时服务「有没有新版」与下面的
      // 「更新日志」。检查到新版时行尾亮「发现新版」——不是弹窗消失后就
      // 没了下文的那种「检查更新」。
      actionTile(
        icon: AppIcons.refresh,
        title: '检查更新',
        subtitle: '从 GitHub 获取最新正式版',
        value: _checkingUpdate
            ? '检查中…'
            : (_updateCheck?.hasUpdate == true ? '发现新版' : ''),
        valueColor: _updateCheck?.hasUpdate == true ? accent : null,
        onTap: _checkForUpdate,
      ),
      // 更新日志：与「检查更新」共用同一份缓存（点完检查再点日志不会多打
      // 一次接口），副标只交代它是什么。
      actionTile(
        icon: AppIcons.listArticle,
        title: '更新日志',
        subtitle: '查看 GitHub 历史版本记录',
        value: '',
        onTap: _openChangelog,
      ),
      infoTile(
        icon: AppIcons.books,
        title: '曲库',
        value: '${widget.state.db.length} 项 · ${widget.state.totalEpisodes} 首',
      ),
      // 诊断摘要：把界面上散落的机器事实拼成一段纯文本。用户报「它就是
      // 不响」时，来回问三轮才凑齐的也就是这些。
      IosListRow(
        leading: IosGlyph(AppIcons.copyAll),
        title: '复制诊断信息',
        subtitle: '版本、机型、音源条数与最近日志。',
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
        subSection('预加载策略'),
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
        subSection('缓存管理'),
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
            showToast(mb <= 0 ? '音频缓存已设为不限' : '音频缓存上限：${cacheBudgetLabel(mb)}');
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
        const IosFooterText(
          '三块缓存都是「删了还能再下载」的临时文件：清空不影响账号、收藏与歌单，'
          '只会在下次播放时重新取一遍。音频缓存受上面那条上限约束，'
          '封面与歌词各自独立、不受上限管。',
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
        subSection('数据概览'),
        DataSummaryCard(
          historyCount: widget.state.history.length,
          favCount: widget.state.favs.length,
          libraryCount: widget.state.db.length,
          episodeCount: widget.state.totalEpisodes,
          // 自建歌单条数：原来这一项没传，`data_page.dart` 里写好的「自建歌单」
          // 统计行从来没有露过面（null = 不渲染）。
          playlistCount: _playlistCount,
          // 已下载的曲目数：磁盘索引（DownloadedLibraryStore）+ 本会话队列。
          downloadCount: _downloadTotal,
          // 本机扫描 / 导入的曲目数：这一行老调用点没有数据源，只有这里给。
          localCount: LocalMusicStore.shared.tracks.length,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        subSection('备份与恢复'),
        BackupCard(
          exporting: _exporting,
          importing: _restoring,
          onExport: _exportSettings,
          onImport: _importSettings,
          onExportFile: _exportSettingsToFile,
          onImportFile: _importSettingsFromFile,
        ),
        const SizedBox(height: MeiloSkin.gapCard),
        subSection('隐私与清理'),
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

    final SettingsGroup? open = _open;
    final _DeepPage? deepPage = _deep;
    final double bottomInset =
        calculateBottomInset(
          context,
          hasActiveTrack: widget.state.hasActiveTrack,
          measured: widget.state.bottomClusterHeight,
        ) +
        24;

    // ── 三层推入栈 ────────────────────────────────────────────────────
    //
    // `root → group → deep` 交给 [IosSubpageStack] 演 iOS 推入动画。三层
    // **同时挂载**：非顶层页只是 Offstage / 视差槽位，父级 CustomScrollView
    // 不销毁 —— 返回时滚动位置、顶栏毛玻璃状态原样还在，零透明闪烁。
    //
    // 每一页都是独立的 [_SettingsLayerPage]，各自持有一份滚动状态：
    // 早先三层共用一个 `_scrollOffset` 并在切页时强行归零，返回时顶栏会
    // 先退回全透明再补回来，看着像闪了一下。
    final List<IosSubpageEntry> pages = <IosSubpageEntry>[
      IosSubpageEntry(
        id: 'settings-root',
        builder: (context) => _SettingsLayerPage(
          key: const ValueKey<String>('settings-layer-home'),
          pageKey: 'home',
          bottomInset: bottomInset,
          body: (_) => catalogue(),
        ),
      ),
      if (open != null)
        IosSubpageEntry(
          id: 'settings-group-${open.name}',
          builder: (context) => _SettingsLayerPage(
            key: ValueKey<String>('settings-layer-${open.name}'),
            pageKey: open.name,
            title: open.title,
            bottomInset: bottomInset,
            onBack: _backOneLevel,
            body: (_) => switch (open) {
              SettingsGroup.account => accountPage(),
              SettingsGroup.playback => playbackPage(),
              SettingsGroup.appearance => appearancePage(),
              SettingsGroup.download => downloadPage(),
              SettingsGroup.data => dataPage(),
              SettingsGroup.sources => sourcesPage(),
              SettingsGroup.support => supportPage(),
            },
          ),
        ),
      if (deepPage != null)
        IosSubpageEntry(
          id: 'settings-deep-${deepPage.key}',
          builder: (context) => _SettingsLayerPage(
            key: ValueKey<String>('settings-layer-deep-${deepPage.key}'),
            pageKey: deepPage.key,
            title: deepPage.title,
            bottomInset: bottomInset,
            onBack: _backOneLevel,
            body: (_) => switch (deepPage) {
              _DeepPage.subsonic => subsonicPage(),
              _DeepPage.eq => EqPage(state: widget.state),
              _DeepPage.sourceRules => sourceRulesPage(),
              _DeepPage.lxScripts => lxScriptsPage(),
              _DeepPage.sourcePriority => sourcePriorityPage(),
              _DeepPage.sourceAudit => sourceAuditPage(),
            },
          ),
        ),
    ];

    return SafeArea(
      bottom: false,
      child: IosSubpageStack(
        pages: pages,
        onPop: closeDeepPage,
        // 与主壳四个 Tab 的那块纸面**同一个来源**（main.dart 的 tabDeco）：
        // 二级 / 三级页滑入时垫一层完全同色的不透明画布，落位后看不出接缝，
        // 也不会再透出底层目录的文字（叠影 + 双倍过绘）。
        pageDecoration: MeiloSkin.pageDecoration(isDark),
      ),
    );
  }

  /// 顶栏返回键：退一层（深层页 → 板块页 → 目录页）。
  void _backOneLevel() {
    HapticFeedback.selectionClick();
    closeDeepPage();
  }
}

/// 推入栈里的一页：吸顶顶栏 + 一长条通栏列表。
///
/// 单独成 StatefulWidget 是为了**每一层各有一份滚动状态**（[_offset]）：
/// 父页被新页盖住时它仍在树上，偏移与吸顶栏的毛玻璃进度都不会被重置。
class _SettingsLayerPage extends StatefulWidget {
  const _SettingsLayerPage({
    super.key,
    required this.pageKey,
    required this.body,
    required this.bottomInset,
    this.title,
    this.onBack,
  });

  /// 页面标识（拼进 ValueKey，保证换页时滚动视图重建而不是串位）。
  final String pageKey;

  /// 页面内容的**按需**构造函数。
  ///
  /// 收 builder 而不是 Widget：[_SettingsViewState._content] 每次 build 都要
  /// 拼出「目录页 + 当前板块页 +（可能的）深层页」三份子树，若在那里就
  /// `catalogue()` / `playbackPage()` / `subsonicPage()` 一把算完，推页那一帧
  /// 等于把 7 个分组、6 个深层页要用到的辅助数据（音质档、缓存占用、账号数、
  /// 下载数、听歌统计…）全部重新求值一遍。交给真正渲染它的这一层自己调用，
  /// 只有走到对应 [IosSubpageEntry.builder] 的页面才付这笔构建钱。
  final WidgetBuilder body;

  /// 列表底部留白：底栏 / 迷你条的实际高度 + 24。
  final double bottomInset;

  /// 子页顶栏标题；null = 目录页（34dp 大标题 + 滚起来才浮现的「设置」栏）。
  final String? title;

  final VoidCallback? onBack;

  @override
  State<_SettingsLayerPage> createState() => _SettingsLayerPageState();
}

class _SettingsLayerPageState extends State<_SettingsLayerPage> {
  /// 本页的滚动位移：只驱动本页顶栏与大标题的局部重建。
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  bool _accept(ScrollNotification notification) {
    // 只认 depth 0 的竖直滚动：子页里的多行输入框、横向色板也会冒泡同类
    // 通知，不能让它们劫持顶栏。
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      _setOffset(notification.metrics.pixels);
    }
    return false;
  }

  /// 顶栏只用得到 0–36dp 这一段：大标题在 36dp 处已经完全淡出，吸顶栏在
  /// 36dp 处已经完全显形。
  ///
  /// 早先这里原样写入 `pixels`，滚过 36dp 之后每滚一个像素都会写一次
  /// ValueNotifier —— 大标题的 _Opacity_ 与吸顶栏的 _BackdropFilter_ 跟着
  /// 每帧重建（毛玻璃要重新取景、重新模糊），设置页往下翻两屏就开始掉帧。
  /// 限幅之后 36dp 以下不再产生任何通知；同时用 0.5dp 的阈值把亚像素抖动
  /// 也挡掉（Bouncing 回弹时 pixels 会连续微动）。
  void _setOffset(double pixels) {
    final next = pixels.clamp(0.0, 36.0);
    final previous = _offset.value;
    if (next == previous) return;
    // 到达两端必须写：0 是「完全透明」、36 是「完全显形」，差一点点就会
    // 停在 0.3% 的余量上，顶栏看着像没关干净。
    final atEdge = next <= 0.0 || next >= 36.0;
    if (atEdge || (next - previous).abs() >= 0.5) {
      _offset.value = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final double tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final bool root = widget.title == null;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 目录页大标题与首页 / 发现 / 书库同一条基线（74dp 盒顶）。子页有
        // 自己的返回顶栏，仍用窄内距；矮屏（<600dp）再压到 4dp。
        final double top = root
            ? 74.0
            : (constraints.maxHeight < 600 ? 4.0 : 10.0);

        final Widget scroll = NotificationListener<ScrollMetricsNotification>(
          // 内容尺寸 / 偏移稳定后补发一次，用来把「刚挂载时 offset = 0」
          // 同步回真实偏移（从 Offstage 回到前台、或窗口尺寸变化时）。
          onNotification: (notification) {
            if (notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              _setOffset(notification.metrics.pixels);
            }
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: _accept,
            child: CustomScrollView(
              key: ValueKey<String>('settings-scroll-${widget.pageKey}'),
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                if (root)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(16, top, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
                        child: ValueListenableBuilder<double>(
                          valueListenable: _offset,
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
                  )
                else
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _SettingsHeaderDelegate(
                      topPad: top,
                      notifier: _offset,
                      title: widget.title!,
                      onBack: widget.onBack ?? () {},
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    widget.bottomInset,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: KeyedSubtree(
                      key: ValueKey<String>(widget.pageKey),
                      // 到这里才真正构建这一页的内容（见 [body] 的注释）。
                      child: widget.body(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        if (!root) return scroll;
        // 目录页的吸顶「设置」栏：滚起来之后才渐入，静止时完全透明以透出
        // 主题纸面 / 封面渐变。
        return Stack(
          children: [
            scroll,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<double>(
                valueListenable: _offset,
                builder: (context, offset, _) {
                  final progress = (offset / 36).clamp(0.0, 1.0);
                  if (progress <= 0.01) return const SizedBox.shrink();
                  return ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          // 用渐变的第一站而不是中性的 page 色：顶栏浮在页面
                          // 渐变之上，取 page 会在两者之间留一条比上边更深的
                          // 接缝（主题越彩越明显）。
                          color: MeiloSkin.pageTop(
                            isDark,
                          ).withValues(alpha: 0.82 * progress),
                          border: Border(
                            bottom: BorderSide(
                              color: MeiloSkin.hairline(
                                isDark,
                              ).withValues(alpha: progress),
                              width: IosKit.hairline,
                            ),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '设置',
                          style: MeiloType.headline(tracking).copyWith(
                            color: MeiloSkin.text(
                              isDark,
                            ).withValues(alpha: progress),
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
                  color:
                      (dark ? MeiloSkin.elevated(true) : MeiloSkin.card(false))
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
            // 同目录页顶栏：吸顶栏取页面渐变的第一站，接缝才消失。
            color: MeiloSkin.pageTop(dark).withValues(alpha: 0.82 * progress),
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
///
/// 走全 App 统一的 [showIosModalSheet] + [IosSheetPlate]：早先这里直接调
/// `showModalBottomSheet` 并自带一块 `MeiloSkin.elevated` 实底，拉起时是一
/// 块不透明方块从底部升起（没有毛玻璃、圆角与描边也和别的抽屉对不上）。
///
/// 内容一律先过 [PlayerLogFormatter]：
/// - 最新一条排在最上面（出问题的人先看最后发生了什么）；
/// - 每条前面一枚分类胶囊（播放 / 换源 / 音质 / 自愈 / 控制 / 异常）；
/// - 通俗说明之外还能展开「原文」看技术细节 —— 两种读者各取所需。
Future<void> _openPlayerLogSheet(
  BuildContext context,
  List<String> log, {
  Future<void> Function()? onClear,
}) async {
  final dark = Theme.of(context).brightness == Brightness.dark;
  await showIosModalSheet<void>(
    context: context,
    builder: (context) => _PlayerLogSheet(
      log: log,
      dark: dark,
      onClear: onClear,
    ),
  );
}

class _PlayerLogSheet extends StatefulWidget {
  const _PlayerLogSheet({
    required this.log,
    required this.dark,
    this.onClear,
  });

  final List<String> log;
  final bool dark;
  final Future<void> Function()? onClear;

  @override
  State<_PlayerLogSheet> createState() => _PlayerLogSheetState();
}

class _PlayerLogSheetState extends State<_PlayerLogSheet> {
  /// 本地副本：清空之后列表要当场变空，而不是等设置页那一层重建。
  late List<FormattedPlayerLog> _entries = _format(widget.log);

  static List<FormattedPlayerLog> _format(List<String> log) => log
      .map(FormattedPlayerLog.parse)
      .toList(growable: false)
      .reversed
      .toList(growable: false);

  Future<void> _clear() async {
    final onClear = widget.onClear;
    if (onClear == null) return;
    HapticFeedback.selectionClick();
    await onClear();
    if (!mounted) return;
    setState(() => _entries = const <FormattedPlayerLog>[]);
    showToast('播放日志已清空');
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final tracking =
        SkinScope.maybeOf(context)?.letterSpacing ?? MeiloType.defaultTracking;
    final accent = iosAccent(context);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.68,
      ),
      child: IosSheetPlate(
        dark: dark,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IosSheetGrip(dark: dark),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '播放日志',
                            style: MeiloType.headline(tracking)
                                .copyWith(color: MeiloSkin.text(dark)),
                          ),
                          Text(
                            _entries.isEmpty
                                ? '暂无记录'
                                : '共 ${_entries.length} 条 · 最新在上',
                            style: MeiloType.caption1(tracking)
                                .copyWith(color: MeiloSkin.sub(dark)),
                          ),
                        ],
                      ),
                    ),
                    if (_entries.isNotEmpty)
                      IosRowAction(
                        label: '清空',
                        color: MeiloSkin.destructive(dark),
                        onTap: _clear,
                      ),
                    IosRowAction(
                      label: '复制',
                      color: accent,
                      onTap: () {
                        final text = _entries
                            .map((e) => e.raw)
                            .toList(growable: false)
                            .reversed
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: text));
                        showToast('播放日志已复制');
                      },
                    ),
                  ],
                ),
              ),
              Flexible(
                child: _entries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                        child: Text(
                          '播放、换源、音质与自愈事件会记在这里，出问题时可以整段复制给开发者。',
                          style: MeiloType.footnote(tracking).copyWith(
                            height: 1.5,
                            color: MeiloSkin.sub(dark),
                          ),
                        ),
                      )
                    : ListView.builder(
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                        itemCount: _entries.length,
                        itemBuilder: (context, i) => _PlayerLogRow(
                          key: ValueKey<String>(
                            '${_entries[i].time}-${_entries[i].raw.hashCode}-$i',
                          ),
                          entry: _entries[i],
                          dark: dark,
                          tracking: tracking,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一条日志：分类胶囊 + 等宽时间 + 通俗说明 + 可折叠「原文」。
class _PlayerLogRow extends StatefulWidget {
  const _PlayerLogRow({
    super.key,
    required this.entry,
    required this.dark,
    required this.tracking,
  });

  final FormattedPlayerLog entry;
  final bool dark;
  final double tracking;

  @override
  State<_PlayerLogRow> createState() => _PlayerLogRowState();
}

class _PlayerLogRowState extends State<_PlayerLogRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final dark = widget.dark;
    final tracking = widget.tracking;
    final category = entry.category;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 分类胶囊：图标 + 两个字，颜色来自 PlayerLogCategory（语义色，
          // 明暗两套主题共用一份）。
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: category.color.withValues(alpha: dark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(MeiloSkin.radiusPill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(category.icon, size: 11, color: category.color),
                const SizedBox(width: 3),
                Text(
                  category.label,
                  style: MeiloType.caption2(tracking).copyWith(
                    color: category.color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (entry.time.isNotEmpty) ...<Widget>[
                      Text(
                        entry.time,
                        style: MeiloType.withTabular(
                          MeiloType.caption1(tracking),
                        ).copyWith(
                          color: MeiloSkin.faint(dark),
                          fontFamily: 'monospace',
                          fontFamilyFallback: const <String>[
                            'Roboto Mono',
                            'Menlo',
                            'Courier New',
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        entry.summary,
                        style: MeiloType.footnote(tracking).copyWith(
                          height: 1.45,
                          color: MeiloSkin.text(dark),
                        ),
                      ),
                    ),
                  ],
                ),
                if (entry.hasDetail)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _open = !_open);
                    },
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        _open ? '收起原文' : '原文',
                        style: MeiloType.caption1(tracking).copyWith(
                          color: iosAccent(context),
                        ),
                      ),
                    ),
                  ),
                if (_open && entry.hasDetail)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                      decoration: BoxDecoration(
                        color: MeiloSkin.fill(dark),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        entry.rawDetail!,
                        style: MeiloType.caption1(tracking).copyWith(
                          height: 1.45,
                          fontFamily: 'monospace',
                          fontFamilyFallback: const <String>[
                            'Roboto Mono',
                            'Menlo',
                            'Courier New',
                          ],
                          color: MeiloSkin.sub(dark),
                        ),
                      ),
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
