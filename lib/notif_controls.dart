import 'package:audio_service/audio_service.dart';

/// 通知卡片侧边按钮的动作名。补丁版 just_audio_background 把它们从
/// [JustAudioBackground.onCustomAction] 原样回传给 App（见
/// third_party/just_audio_background）。
const String kNotifActionLike = 'gt.like';
const String kNotifActionMode = 'gt.mode';

/// 卡片左侧按钮：收藏 / 已收藏。
///
/// 没在放书时返回空表 —— 空着比按下去没反应好。
///
/// [isMusic] 为 `true` 时未收藏文案用「收藏」（音乐/ B 站语境），默认 `false`
/// 保持听书语境的「加入书架」契约；已收藏一律是「取消收藏」。
List<MediaControl> notifLeadingControls({
  required bool hasBook,
  required bool faved,
  bool isMusic = false,
}) {
  if (!hasBook) return const <MediaControl>[];
  return <MediaControl>[
    MediaControl.custom(
      androidIcon: faved
          ? 'drawable/ic_notif_heart_on'
          : 'drawable/ic_notif_heart',
      label: faved ? '取消收藏' : (isMusic ? '收藏' : '加入书架'),
      name: kNotifActionLike,
    ),
  ];
}

/// 卡片右侧按钮：播放模式，图标跟着档位走。
///
/// [label] 由调用方传 [PlayerService.modeLabel] 之类的现成文案，省得卡片上
/// 的字和界面上的字对不上。
List<MediaControl> notifTrailingControls({
  required String mode,
  required String label,
}) {
  return <MediaControl>[
    MediaControl.custom(
      androidIcon: notifModeIcon(mode),
      label: label,
      name: kNotifActionMode,
    ),
  ];
}

/// 播放模式 → 图标资源。
///
/// 六个图标都是 `android/app/src/main/res/drawable/ic_notif_*.xml` 里的
/// 24dp VectorDrawable（同一套 1.9dp 圆角描边），与系统播放/切歌键同风格。
String notifModeIcon(String mode) => switch (mode) {
  'all' => 'drawable/ic_notif_repeat_all',
  'one' => 'drawable/ic_notif_repeat_one',
  'shuffle' => 'drawable/ic_notif_shuffle',
  _ => 'drawable/ic_notif_list_play',
};

/// 中断结束后的「防自动恢复」窗口。
///
/// 为什么不更长：真人可以在语音播完之后立刻点播放，压太久会吃掉他的点击；
/// 为什么不更短：微信语音 / 来电结束后系统的自动恢复就在这几百毫秒里发生。
const Duration kAutoResumeGuard = Duration(seconds: 3);

/// 一条「播放」命令该不该认账。
///
/// 能走到这条命令的有三类来源：用户在卡片/耳机上真按的、系统在别的 App 播完
/// 之后**替**用户按的（微信语音结束、HyperOS 的媒体恢复、车机）、以及系统自己
/// 的一次起播。前一类必须认，后一类必须拒 —— 而 Android 不给调用方信息，唯一
/// 能用的判据是**时间 + 用户上一次的明确意图**：用户自己按过暂停、紧接着发生了
/// 音频中断（语音 / 来电），中断刚结束那几秒里冒出来的播放命令就是系统自动恢复，
/// 不是人手（YG 2026-11-23 报障：暂停后播微信语音，语音一结束歌自己唱起来）。
///
/// 「用户在放的时候被打断」不走这条路：那是 [_resumeAfterInterruption] 的地盘，
/// 中断结束本来就该续播。
bool shouldAcceptPlayCommand({
  required bool pausedBeforeInterruption,
  required Duration sinceInterruptionEnd,
  Duration window = kAutoResumeGuard,
}) => !(pausedBeforeInterruption && sinceInterruptionEnd < window);
