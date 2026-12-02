import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 通知栏里本应用的一条通知的真实形态。
///
/// 系统认不认「这是媒体通知」，看的就是这几项：category 是不是 transport、
/// template 是不是 MediaStyle、extras 里有没有 MediaSession token。
/// 三项齐了，HyperOS 的媒体中心与超级岛才有话可谈。
class NotifSnapshot {
  final int id;
  final String channelId;
  final String channelImportance;
  final String category;
  final bool mediaStyle;
  final bool ongoing;
  final bool foreground;
  final bool mediaSession;

  /// 通知里有没有挂超级岛的分享参数（fork 的 audio_service 写入）。
  final bool islandParam;

  /// 通知按钮个数（上一集/播放/下一集…）。媒体通知不该是 0。
  final int actionCount;

  const NotifSnapshot({
    required this.id,
    required this.channelId,
    required this.channelImportance,
    required this.category,
    required this.mediaStyle,
    required this.ongoing,
    required this.foreground,
    required this.mediaSession,
    required this.islandParam,
    required this.actionCount,
  });

  factory NotifSnapshot.fromMap(Map<Object?, Object?> m) {
    String s(String k) => (m[k] as String?) ?? '';
    bool b(String k) => (m[k] as bool?) ?? false;
    return NotifSnapshot(
      id: (m['id'] as int?) ?? 0,
      channelId: s('channelId'),
      channelImportance: s('channelImportance'),
      category: s('category'),
      mediaStyle: b('mediaStyle'),
      ongoing: b('ongoing'),
      foreground: b('foreground'),
      mediaSession: b('mediaSession'),
      islandParam: b('islandParam'),
      actionCount: (m['actionCount'] as int?) ?? 0,
    );
  }

  /// 三项全中才算「系统眼里的媒体通知」。
  bool get isMediaShaped =>
      category == 'transport' && mediaStyle && mediaSession;

  /// 一行摘要，设置页直接展示。
  String get summary {
    final cat = category.isEmpty ? '无 category' : category;
    final style = mediaStyle ? 'MediaStyle' : '非 MediaStyle';
    final sess = mediaSession ? '带会话' : '无会话';
    final fg = foreground ? '前台服务' : '普通';
    final island = islandParam ? '岛参数已挂' : '无岛参数';
    return '$cat · $style · $sess · $actionCount 键 · 通道$channelImportance · $fg · $island';
  }
}

/// 小米超级岛（HyperOS 焦点通知）能力探测。
///
/// HyperOS 对音乐/音频类应用走的是「接入系统媒体通知后自动上岛」这条路，
/// 不要求单独申请运营类焦点通知权限。但自动上岛有前提：系统得是 OS3、
/// 焦点通知协议版本得是 3、通知本身得被系统当成媒体通知。这几项只能在
/// 真机上问系统要，猜不出来 —— 所以这里把原生侧读到的值原样搬上来。
class IslandDiagnostics {
  final bool supported;
  final int protocol;
  final bool focusPermission;
  final bool notificationsEnabled;
  final String channelImportanceLabel;
  final String legacyImportanceLabel;
  final String osVersionName;
  final String miuiVersionName;
  final String brand;
  final String model;
  final int sdkInt;
  final List<NotifSnapshot> notifications;

  /// audio_service 的服务在不在跑（= 系统里有没有媒体会话那一层）。
  ///
  /// 「有声音、通知栏空」最根本的分叉就在这一项：服务没起来时 Dart 侧
  /// 的 just_audio 照样能放，但前台服务通知与 MediaSession 一个都不会有。
  final bool audioServiceRunning;
  final bool audioServiceForeground;

  /// Dart 侧此刻认为自己在播（诊断那一刻的 state.playing）。
  final bool dartPlaying;

  /// 通知构建时抛的异常（audio_service 本地补丁落盘的堆栈）。
  /// 有值就说明这条通知根本没构建出来 —— 那时别的字段再对也没用。
  final String? notifError;

  const IslandDiagnostics({
    required this.supported,
    required this.protocol,
    required this.focusPermission,
    required this.notificationsEnabled,
    required this.channelImportanceLabel,
    required this.legacyImportanceLabel,
    required this.osVersionName,
    required this.miuiVersionName,
    required this.brand,
    required this.model,
    required this.sdkInt,
    required this.notifications,
    required this.audioServiceRunning,
    required this.audioServiceForeground,
    required this.dartPlaying,
    this.notifError,
  });

  factory IslandDiagnostics.fromMap(Map<Object?, Object?> m) {
    String s(String k) => (m[k] as String?) ?? '';
    bool b(String k) => (m[k] as bool?) ?? false;
    int i(String k) => (m[k] as int?) ?? 0;
    final rawNotifs = m['notifications'];
    final notifs = <NotifSnapshot>[];
    if (rawNotifs is List) {
      for (final e in rawNotifs) {
        if (e is Map) notifs.add(NotifSnapshot.fromMap(e));
      }
    }
    return IslandDiagnostics(
      supported: b('supported'),
      protocol: i('protocol'),
      focusPermission: b('focusPermission'),
      notificationsEnabled: b('notificationsEnabled'),
      channelImportanceLabel: s('channelImportanceLabel'),
      legacyImportanceLabel: s('legacyImportanceLabel'),
      osVersionName: s('osVersionName'),
      miuiVersionName: s('miuiVersionName'),
      brand: s('brand'),
      model: s('model'),
      sdkInt: i('sdkInt'),
      notifications: notifs,
      audioServiceRunning: b('audioServiceRunning'),
      audioServiceForeground: b('audioServiceForeground'),
      dartPlaying: b('dartPlaying'),
      notifError: (m['notifError'] as String?)?.trim(),
    );
  }

  /// 系统版本一行：`OS3.0` 或 MIUI 版本号。
  String get systemLabel {
    if (osVersionName.isNotEmpty) return osVersionName;
    if (miuiVersionName.isNotEmpty) return miuiVersionName;
    return 'Android $sdkInt';
  }

  /// 形态不合格的播放通知（当前没在播放时为空）。
  List<NotifSnapshot> get malformed =>
      notifications.where((n) => !n.isMediaShaped).toList();

  /// 把上面那堆值收敛成一句人话 —— 设置页只展示这句，细节收在下面。
  ///
  /// 顺序是「越根本的越先说」：系统没有岛 → 协议不够 → 通知发不出去 →
  /// 通知形态不对 → 通道等级压制 → 焦点开关关着。
  String get verdict {
    // 通知压根没构建出来时，其余判据全部失效，先报这个。
    final err = notifError;
    if (err != null && err.isNotEmpty) {
      final head = err.split('\n').first;
      final brief = head.length > 120 ? '${head.substring(0, 120)}…' : head;
      return '通知构建失败：$brief';
    }
    if (!supported) {
      return '这台系统没有超级岛能力（缺少 island 特性，OS1/OS2 只在通知栏显示焦点通知）';
    }
    if (protocol < 3) {
      return '焦点通知协议是 OS$protocol，超级岛只在 OS3 上出现';
    }
    if (!notificationsEnabled) {
      return '系统通知权限没开，媒体通知发不出去，岛也不会亮';
    }
    // 「在播却没通知」有两种完全不同的成因，先一刀切开：
    // 服务没起来 = 根本没人去发通知；服务在跑还没通知 = 发不出去或被吞了。
    if (dartPlaying && !audioServiceRunning) {
      return '音频在播，但 audio_service 的服务没起来 —— 这时候一个媒体通知都发不出去，岛自然不会亮（声音只是本地播放器出的，just_audio_background 没接管）';
    }
    if (dartPlaying && audioServiceRunning && notifications.isEmpty) {
      return 'audio_service 服务在跑，前台服务通知却不在通知栏 —— startForeground 没走到，或通知被系统吞了';
    }
    final bad = malformed;
    if (bad.isNotEmpty) {
      return '播放通知还没长成媒体通知：${bad.first.summary}';
    }
    if (channelImportanceLabel == 'LOW' || channelImportanceLabel == 'MIN') {
      return '播放通知通道被压成 $channelImportanceLabel，系统不会把它当成活跃媒体';
    }
    if (!focusPermission) {
      return '系统支持超级岛，但本应用的焦点通知开关是关的';
    }
    if (notifications.isEmpty) {
      return '这台机器各项条件都齐了，放一首歌再看岛（当前没有播放通知）';
    }
    if (notifications.every((n) => !n.islandParam)) {
      return '通知形态和通道都对，但播放通知里没有岛分享参数（旧包，或还没起播）';
    }
    return '这台机器已具备上岛条件，通知形态也已正确';
  }

  /// 逐项原文，排查时照着念。
  List<(String, String)> get rows => [
    ('超级岛支持', supported ? '是' : '否'),
    ('焦点通知协议', protocol == 0 ? '读不到' : 'OS$protocol'),
    ('焦点通知开关', focusPermission ? '已开' : '未开'),
    ('系统通知开关', notificationsEnabled ? '已开' : '未开'),
    ('播放通道等级', channelImportanceLabel),
    ('旧通道等级', legacyImportanceLabel),
    (
      'audio_service 服务',
      audioServiceRunning
          ? (audioServiceForeground ? '在跑·前台' : '在跑·非前台')
          : '没起来',
    ),
    ('Dart 侧播放状态', dartPlaying ? '在播' : '没播'),
    ('通知构建异常', (notifError == null || notifError!.isEmpty) ? '无' : notifError!),
    ('系统版本', systemLabel),
    ('机型', [brand, model].where((e) => e.isNotEmpty).join(' ')),
  ];
}

/// 与 MainActivity 里的 MethodChannel 名一致。
const MethodChannel _channel = MethodChannel('com.yg.gt_listen/island');

/// 跳系统里本应用的通知设置页。
///
/// 用户拒绝过通知权限之后系统不再弹窗，只能手动开回去；而媒体通知发不出去，
/// 超级岛就没有任何亮起来的可能，所以这一步要能一键到达。
Future<void> openNotificationSettings() async {
  try {
    await _channel.invokeMethod<bool>('openNotificationSettings');
  } catch (e) {
    debugPrint('[超级岛] 打开通知设置失败: $e');
  }
}

/// 读一次诊断。任何异常都退回 null —— 这一层只服务于设置页展示，
/// 不该因为它把播放链路带崩。
Future<IslandDiagnostics?> readIslandDiagnostics({bool playing = false}) async {
  try {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'diagnose',
      <String, Object?>{'playing': playing},
    );
    if (raw == null) return null;
    return IslandDiagnostics.fromMap(raw);
  } catch (e) {
    debugPrint('[超级岛] 诊断失败: $e');
    return null;
  }
}
