import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// 角色字形（role icon）：**一个语义一档字形，全站只从这里取**。
///
/// 为什么需要这一层：项目里原先同时存在三套字形源 —— Material `Icons.*`（大头）、
/// 本地裁剪的 `lucide_icons`（只有 `music_playlist.dart` 两处在用，而
/// `lib/ui/home.dart` 的注释记录过那份裁剪字体缺字、`0xf1fc` 画出来带方框）、
/// 以及 `lib/ui/am_transport.dart` 的自绘运输键。三套混用的结果不是「不好看」，
/// 而是**同一语义在不同页面长得不一样**：设置里「收藏」是描边星、播放页快捷面板
/// 「收藏」是实心星，「音源」在设置里是 hub、在面板里是波形。
///
/// 这一层的契约：
/// - UI 里不再出现裸的 `Icons.xxx` / `LucideIcons.xxx`；语义字形走 `AppIcons.xxx`。
/// - 要换整族字形（比如将来接 SF Symbols 的 Material 近似表），只改这个文件。
/// - `catalogue` 是给测试与文档用的枚举表；加角色时必须同步加进去，否则测试红。
/// - 允许别名（不同角色共用一个字形），但 `AppIcons.structural` 里那几个
///   （导航 4 个 + 设置 6 组）必须互不相同，测试锁这一条。
///
/// 运输键（播放/暂停/上一首/下一首那几枚 44dp 大图标）不在这里：它们是自绘
/// 字形（`AmGlyph`），笔画粗细跟 SF 的 play.fill 对齐过，换成 Material 会瘦一圈。
abstract final class AppIcons {
  // ── 底部导航与全局动作 ────────────────────────────────
  static const IconData home = CupertinoIcons.house;
  static const IconData discover = CupertinoIcons.compass;
  static const IconData library = CupertinoIcons.book;
  static const IconData settings = CupertinoIcons.gear_alt;
  static const IconData search = Icons.search_rounded;
  static const IconData searchCupertino = CupertinoIcons.search;
  static const IconData clearCircled = CupertinoIcons.clear_circled_solid;
  static const IconData chevronUp = CupertinoIcons.chevron_up;
  static const IconData arrowUpRight = CupertinoIcons.arrow_up_right;
  static const IconData deleteLeft = CupertinoIcons.delete_left;

  // ── 设置目录六组（结构字形，互不相同） ─────────────────
  static const IconData account = Icons.person_outline_rounded;
  static const IconData playback = Icons.play_circle_outline_rounded;
  static const IconData appearance = Icons.palette_outlined;
  static const IconData download = Icons.sd_storage_outlined;
  static const IconData data = Icons.inventory_2_outlined;
  static const IconData support = Icons.info_outline_rounded;

  // ── 行内语义：播放与歌词 ──────────────────────────────
  static const IconData queue = CupertinoIcons.music_note_list;
  static const IconData equalizer = Icons.graphic_eq_rounded;
  static const IconData source = Icons.graphic_eq_rounded;
  static const IconData songInfo = Icons.info_outline_rounded;
  static const IconData speed = Icons.speed_rounded;
  static const IconData textSize = Icons.text_fields_rounded;
  static const IconData repeat = CupertinoIcons.repeat;
  static const IconData repeatOne = CupertinoIcons.repeat_1;

  /// 无限播放（AutoPlay）：播完队列末尾后自动续播相似歌曲。
  static const IconData infinity = CupertinoIcons.infinite;

  /// 顺序播放（播放模式的三态之一，未开启单曲/随机时的那一档）。
  ///
  /// 早先用的是 Material 的 `Icons.playlist_play_rounded`：它跟随机 / 单曲循环
  /// 挤在同一排、还会同一个键位轮换，而 Material 那一族字形框更大、笔画更粗，
  /// 三态一切换那颗键就像「胖了一圈」。Apple Music 这一格本来就是 `repeat`
  /// （列表循环 / 顺序连播是同一个语义档），换成同一族、同一视觉重量的字形后
  /// 三态切换时大小不再跳。
  static const IconData playOrder = CupertinoIcons.repeat;
  static const IconData shuffle = CupertinoIcons.shuffle;
  static const IconData skipNext = Icons.skip_next_rounded;
  static const IconData skipPrevious = Icons.skip_previous_rounded;
  static const IconData timer = Icons.timer_outlined;

  /// 歌词：气泡里带字（Apple 的 `quote.bubble` 是气泡形，不是两个引号）。
  ///
  /// 2026-11-07 换成 `lyrics_outlined`：要配一颗**实心**的选中态
  /// （`lyricsFilled`），Material 的 `format_quote` 没有实心/描边两档，
  /// 只有气泡这一族有，换过来才有「未选中描边、选中实心」的对照。
  static const IconData lyrics = CupertinoIcons.quote_bubble;

  /// 歌词（选中态）：实心气泡。
  static const IconData lyricsFilled = CupertinoIcons.quote_bubble_fill;
  static const IconData alignLeft = Icons.format_align_left_rounded;
  static const IconData font = Icons.text_format_rounded;

  // ── 行内语义：通用 ────────────────────────────────────
  static const IconData chevronRight = Icons.chevron_right_rounded;
  static const IconData chevronLeft = Icons.chevron_left_rounded;
  static const IconData chevronDown = CupertinoIcons.chevron_down;
  static const IconData chevronForwardIos = Icons.arrow_forward_ios_rounded;
  static const IconData check = Icons.check_rounded;
  static const IconData checkmarkAlt = CupertinoIcons.checkmark_alt;
  static const IconData checkCircle = Icons.check_circle_rounded;
  static const IconData dragIndicator = Icons.drag_indicator_rounded;
  static const IconData more = CupertinoIcons.ellipsis;
  static const IconData dragHandle = Icons.drag_handle_rounded;
  static const IconData swapVert = Icons.swap_vert_rounded;
  static const IconData copy = Icons.copy_rounded;
  static const IconData copyAll = Icons.copy_all_rounded;
  static const IconData favorite = CupertinoIcons.star;
  static const IconData favoriteFilled = CupertinoIcons.star_fill;
  static const IconData history = Icons.history_rounded;
  static const IconData clock = CupertinoIcons.clock;
  static const IconData album = Icons.album_outlined;
  static const IconData receipts = Icons.receipt_long_outlined;
  static const IconData books = Icons.library_books_outlined;
  static const IconData cloud = Icons.cloud_outlined;
  static const IconData cloudOff = Icons.cloud_off_rounded;
  static const IconData server = Icons.dns_outlined;
  static const IconData hub = Icons.hub_outlined;
  static const IconData version = Icons.tag_rounded;
  static const IconData upload = Icons.upload_file_rounded;
  static const IconData restore = Icons.download_rounded;
  static const IconData clear = Icons.cleaning_services_outlined;
  static const IconData sleep = Icons.bedtime_outlined;
  static const IconData tune = Icons.tune_rounded;
  static const IconData blur = Icons.blur_on_rounded;
  static const IconData glass = Icons.water_drop_outlined;
  static const IconData theme = Icons.brightness_6_outlined;
  static const IconData accent = Icons.color_lens_outlined;
  static const IconData dock = Icons.space_dashboard_outlined;
  static const IconData close = Icons.close_rounded;

  // ── 音乐库首页的置顶（Pins） ─────────────────────────
  /// 置顶（描边）：动作语义（「置顶到音乐库」）。
  static const IconData pin = Icons.push_pin_outlined;

  /// 置顶（实心）：卡片右上角那枚图钉角标，表示「这一格已经钉住了」。
  static const IconData pinFilled = Icons.push_pin_rounded;

  // ── 底栏 tab / 播放页 / 队列 / 通用（第二批收敛） ────────
  // navHome/navDiscover/navLibrary/navSettings 与 sHome… 同形不同名：底栏有选中态
  // 变色但字形不变（`lib/main.dart` 两处 tab 表就是这么写的），保留两个名字是为了让
  // 「导航」与「设置六组」各自读得通，字形本身故意共用。
  static const IconData navHome = CupertinoIcons.house;
  static const IconData navHomeFilled = CupertinoIcons.house_fill;
  static const IconData navDiscover = CupertinoIcons.compass;
  static const IconData navDiscoverFilled = CupertinoIcons.compass_fill;
  static const IconData navLibrary = CupertinoIcons.music_albums;
  static const IconData navLibraryFilled = CupertinoIcons.music_albums_fill;
  static const IconData navSettings = CupertinoIcons.gear_alt;
  static const IconData navSettingsFilled = CupertinoIcons.gear_alt_fill;
  static const IconData backIos = Icons.arrow_back_ios_new_rounded;
  static const IconData bookOpen = Icons.menu_book_rounded;
  static const IconData bookStack = Icons.book_outlined;
  static const IconData magnifierOff = Icons.search_off_rounded;
  static const IconData expandVert = Icons.unfold_more_rounded;
  static const IconData arrowForward = Icons.arrow_forward_rounded;
  static const IconData play = Icons.play_arrow_rounded;
  static const IconData pause = Icons.pause_rounded;
  static const IconData fastForward = Icons.fast_forward_rounded;
  static const IconData playlistPlay = Icons.playlist_play_rounded;
  static const IconData delete = Icons.delete_outline_rounded;
  static const IconData flag = Icons.flag_outlined;
  static const IconData volumeOff = CupertinoIcons.speaker_slash_fill;
  static const IconData volumeDown = CupertinoIcons.speaker_1_fill;
  static const IconData volumeMid = CupertinoIcons.speaker_2_fill;
  static const IconData volumeUp = CupertinoIcons.speaker_3_fill;
  static const IconData listBulleted = CupertinoIcons.list_bullet;
  static const IconData listArticle = Icons.article_outlined;
  static const IconData share = CupertinoIcons.share;

  /// 图片 / 海报导出：歌词分享卡「保存图片」那颗键。
  static const IconData image = Icons.image_outlined;
  static const IconData downloading = Icons.downloading_rounded;
  static const IconData refresh = Icons.refresh_rounded;
  static const IconData linkOff = Icons.link_off_rounded;
  static const IconData visible = Icons.visibility_outlined;
  static const IconData hidden = Icons.visibility_off_outlined;
  static const IconData sync = Icons.sync_rounded;
  static const IconData inbox = Icons.inbox_outlined;
  static const IconData checkCircleOutline = Icons.check_circle_outline_rounded;
  static const IconData lock = Icons.lock_outline_rounded;
  static const IconData orientationPortrait = Icons.stay_current_portrait_rounded;
  static const IconData orientationLandscape = Icons.stay_current_landscape_rounded;
  static const IconData add = Icons.add_rounded;
  static const IconData remove = Icons.remove_rounded;
  static const IconData heartFilled = CupertinoIcons.heart_fill;
  static const IconData heartOutline = CupertinoIcons.heart;
  static const IconData starBorder = Icons.star_border_rounded;
  static const IconData checkbox = Icons.check_box_rounded;
  static const IconData checkboxBlank = Icons.check_box_outline_blank_rounded;
  static const IconData sparkle = Icons.auto_awesome_rounded;
  static const IconData headset = Icons.headset;
  static const IconData headphones = CupertinoIcons.headphones;
  static const IconData musicNote = Icons.music_note_rounded;

  // ── 播放页音频输出（Android 版 AirPlay） ─────────────────
  /// 通用输出 / 投射。播放页底部动作条的默认音频输出图标。
  static const IconData airplay = Icons.airplay_rounded;

  /// 蓝牙耳机 / 音箱。当前活跃输出为蓝牙设备时显示。
  static const IconData bluetooth = Icons.bluetooth_audio_rounded;

  /// 本机扬声器 / 外放。当前活跃输出为内置扬声器时显示。
  static const IconData speaker = Icons.speaker_rounded;

  /// 本机曲库入口：文件夹里的音符（本地导入，不是云端下载）。
  static const IconData folderMusic = Icons.folder_open_rounded;

  /// 已下载完成：向下的箭头落进托盘。
  static const IconData downloadDone = Icons.download_done_rounded;

  // ── 平台（账号页） ────────────────────────────────────
  static const IconData platformNetease = Icons.music_note_rounded;
  static const IconData platformQq = Icons.music_video_rounded;
  static const IconData platformKugou = Icons.graphic_eq_rounded;
  static const IconData platformBili = Icons.smart_display_rounded;

  // 多选：未选 / 已选。
  static const IconData selectCircle = Icons.radio_button_unchecked_rounded;
  static const IconData selectCircleFilled = Icons.check_circle_rounded;

  // ── 分类磁贴（听书栏目 + 音乐曲风） ───────────────────
  static const IconData catAudioBook = Icons.auto_stories_rounded;
  static const IconData catRadioDrama = Icons.headphones_rounded;
  static const IconData catStorytelling = Icons.record_voice_over_rounded;
  static const IconData catLecture = Icons.school_rounded;
  static const IconData catWellness = Icons.spa_rounded;
  static const IconData catEntertainment = Icons.celebration_rounded;
  static const IconData catCantonese = Icons.translate_rounded;
  static const IconData catCar = Icons.directions_car_rounded;
  static const IconData catOpera = Icons.theater_comedy_rounded;
  static const IconData catComedy = Icons.mic_external_on_rounded;
  static const IconData catMusic = Icons.library_music_rounded;
  static const IconData catKids = Icons.child_care_rounded;
  static const IconData catMandarin = Icons.language_rounded;
  static const IconData catWestern = Icons.explore_rounded;
  static const IconData catJapanese = Icons.auto_awesome_rounded;
  static const IconData catKorean = Icons.subtitles_rounded;
  static const IconData catPop = Icons.star_rounded;
  static const IconData catRock = Icons.graphic_eq_rounded;
  static const IconData catFolk = Icons.radio_rounded;
  static const IconData catElectronic = Icons.waves_rounded;
  static const IconData catRap = Icons.campaign_rounded;
  static const IconData catClassical = Icons.piano_rounded;
  static const IconData catSoundtrack = Icons.movie_rounded;
  static const IconData catFallback = Icons.category_rounded;

  // ── 歌单页（原先直接用 lucide 的两处） ────────────────
  static const IconData playlistBack = Icons.chevron_left_rounded;

  // ── 自建歌单 ────────────────────────────────────────────
  /// 「添加到歌单」：清单右边一枚加号，一眼看出是把当前曲目收进某个列表。
  static const IconData playlistAdd = Icons.playlist_add_rounded;

  /// 重命名 / 编辑：歌单页右上角那枚铅笔。
  static const IconData edit = Icons.edit_rounded;

  /// 结构字形：导航与设置六组。这几档是「页面骨架」，必须互不相同，
  /// 否则用户扫一眼分不清自己在哪一节。测试锁这一条。
  static const List<IconData> structural = <IconData>[
    home,
    discover,
    library,
    settings,
    account,
    playback,
    appearance,
    download,
    data,
    support,
  ];

  /// 全量角色表：`'account': account`。给测试枚举用（Dart 没有反射，
  /// 只能显式列一遍）；新增角色忘了登记，`app_icons_test` 会红。
  static const Map<String, IconData> catalogue = <String, IconData>{
    'home': home,
    'discover': discover,
    'library': library,
    'settings': settings,
    'search': search,
    'searchCupertino': searchCupertino,
    'clearCircled': clearCircled,
    'chevronUp': chevronUp,
    'arrowUpRight': arrowUpRight,
    'deleteLeft': deleteLeft,
    'account': account,
    'playback': playback,
    'appearance': appearance,
    'download': download,
    'data': data,
    'support': support,
    'queue': queue,
    'equalizer': equalizer,
    'source': source,
    'songInfo': songInfo,
    'speed': speed,
    'textSize': textSize,
    'repeat': repeat,
    'repeatOne': repeatOne,
    'infinity': infinity,
    'playOrder': playOrder,
    'shuffle': shuffle,
    'skipNext': skipNext,
    'skipPrevious': skipPrevious,
    'timer': timer,
    'lyrics': lyrics,
    'lyricsFilled': lyricsFilled,
    'alignLeft': alignLeft,
    'font': font,
    'chevronRight': chevronRight,
    'chevronLeft': chevronLeft,
    'chevronDown': chevronDown,
    'chevronForwardIos': chevronForwardIos,
    'check': check,
    'checkmarkAlt': checkmarkAlt,
    'checkCircle': checkCircle,
    'dragIndicator': dragIndicator,
    'more': more,
    'dragHandle': dragHandle,
    'swapVert': swapVert,
    'copy': copy,
    'copyAll': copyAll,
    'favorite': favorite,
    'favoriteFilled': favoriteFilled,
    'history': history,
    'album': album,
    'receipts': receipts,
    'books': books,
    'cloud': cloud,
    'cloudOff': cloudOff,
    'server': server,
    'hub': hub,
    'version': version,
    'upload': upload,
    'restore': restore,
    'clear': clear,
    'sleep': sleep,
    'tune': tune,
    'blur': blur,
    'glass': glass,
    'theme': theme,
    'accent': accent,
    'dock': dock,
    'close': close,
    'pin': pin,
    'pinFilled': pinFilled,
    'platformNetease': platformNetease,
    'platformQq': platformQq,
    'platformKugou': platformKugou,
    'platformBili': platformBili,
    'catAudioBook': catAudioBook,
    'catRadioDrama': catRadioDrama,
    'catStorytelling': catStorytelling,
    'catLecture': catLecture,
    'catWellness': catWellness,
    'catEntertainment': catEntertainment,
    'catCantonese': catCantonese,
    'catCar': catCar,
    'catOpera': catOpera,
    'catComedy': catComedy,
    'catMusic': catMusic,
    'catKids': catKids,
    'catMandarin': catMandarin,
    'catWestern': catWestern,
    'catJapanese': catJapanese,
    'catKorean': catKorean,
    'catPop': catPop,
    'catRock': catRock,
    'catFolk': catFolk,
    'catElectronic': catElectronic,
    'catRap': catRap,
    'catClassical': catClassical,
    'catSoundtrack': catSoundtrack,
    'catFallback': catFallback,
    'playlistBack': playlistBack,
    'playlistPlay': playlistPlay,
    'playlistAdd': playlistAdd,
    'edit': edit,
    'navHome': navHome,
    'navHomeFilled': navHomeFilled,
    'navDiscover': navDiscover,
    'navDiscoverFilled': navDiscoverFilled,
    'navLibrary': navLibrary,
    'navLibraryFilled': navLibraryFilled,
    'navSettings': navSettings,
    'navSettingsFilled': navSettingsFilled,
    'backIos': backIos,
    'bookOpen': bookOpen,
    'bookStack': bookStack,
    'magnifierOff': magnifierOff,
    'expandVert': expandVert,
    'arrowForward': arrowForward,
    'play': play,
    'pause': pause,
    'fastForward': fastForward,
    'delete': delete,
    'flag': flag,
    'volumeOff': volumeOff,
    'volumeDown': volumeDown,
    'volumeMid': volumeMid,
    'volumeUp': volumeUp,
    'listBulleted': listBulleted,
    'listArticle': listArticle,
    'share': share,
    'image': image,
    'downloading': downloading,
    'refresh': refresh,
    'linkOff': linkOff,
    'visible': visible,
    'hidden': hidden,
    'sync': sync,
    'inbox': inbox,
    'checkCircleOutline': checkCircleOutline,
    'lock': lock,
    'orientationPortrait': orientationPortrait,
    'orientationLandscape': orientationLandscape,
    'add': add,
    'remove': remove,
    'heartFilled': heartFilled,
    'heartOutline': heartOutline,
    'starBorder': starBorder,
    'checkbox': checkbox,
    'checkboxBlank': checkboxBlank,
    'sparkle': sparkle,
    'headset': headset,
    'headphones': headphones,
    'musicNote': musicNote,
    'airplay': airplay,
    'bluetooth': bluetooth,
    'speaker': speaker,
    'folderMusic': folderMusic,
    'downloadDone': downloadDone,
    'clock': clock,
  };
}
