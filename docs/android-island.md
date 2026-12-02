# 小米超级岛（HyperOS 媒体通知）

## 目标

播放时让 HyperOS 的「超级岛」（灵动岛形态）把媒体通知上岛。它不上岛时，通知照常在
通知栏里，只是不上岛 —— 这不是崩溃，是**归类没被识别**。

## 上岛的三个条件，缺一不可

1. **通知分类是 `transport`**。上游 `audio_service` 自 0.18 起一直没设
   `setCategory(CATEGORY_TRANSPORT)`，所以补丁版在 Java 侧补上了这一行 ——
   这是 `third_party/audio_service` 唯一的改动。
2. **通知是 mediaStyle 且挂 mediaSession**。`lib/miui_island.dart` 的
   `NotifSnapshot.isMediaShaped` 就是判这个：
   `category == 'transport' && mediaStyle && mediaSession`。
3. **通知通道的 importance 够高**。见下一节 —— 这是最容易被忽略的一条。

## 卡片上显示什么

上岛后卡片的排版由系统的媒体通知模板决定，App 只能填字段。`third_party/audio_service`
的 `AudioService.java:735-748` 把这些字段逐项搬进通知：`title` →
`setContentTitle`（大标题）、`subtitle` → `setContentText`（第二行）、
`description` → `setSubText`（第三行）、`artUri` → `setLargeIcon`。

`lib/player.dart:987-1000` 现在的分工（取值来自 `lib/music_book.dart` 的 `notifyLineOf`）：

| 位置 | 字段 | 填什么 |
| --- | --- | --- |
| 大标题 | `title: ep.notifyTitle` | 本回；纯数字回目名补成「第N回」（`lib/models.dart:116`） |
| 第二行 | `artist:` 第二行 | 音乐写**歌手**（缺歌手退平台名）；有声书写书名 |
| 第三行 | `album:` 第三行 | 只有听书填主播，音乐留空 |

早先只填了 `album`，而回声的回目名本身就是一个数字，卡片于是变成一行大号「1」
加一行被截断的书名 —— 和音乐 App 那种「歌名 + 歌手」的层次差得远。

音乐这边还多一个坑：单集音乐书的 `title` 字段装的就是**歌名**（`musicBook` 把
`song.name` 同时写进书名和回目名），拿它当第二行等于歌名印两遍 —— 大标题歌名、
下面小字还是歌名，歌手位置永远空着（YG 2026-11-23 实测）。所以第二行按 rid 分流：
认得出音乐平台就写 `BookAudio.artist`，歌手缺失退回平台名（「咪咕音乐」）；
`album` 位对音乐留空，别拿歌名去顶第三行又是同一个重复。

封面同理：系统按原图比例给图槽，竖版封面会把文字列挤窄，所以
`lib/cover_cache.dart:120` 的 `_squareify` 在落盘前中心裁成 512×512。

## 卡片上的按钮

四个按钮里那个白色方块不是渲染错误，也不是 `androidNotificationOngoing` 的
cancel 按钮，而是**上游 `just_audio_background` 写死的 `MediaControl.stop`**：

- 它的 `_broadcastState()` 把控件表钉成 `[上一集, 播放/暂停, stop, 下一集]`，
  调用方拿不到（`lib/` 里一处都没设过 `controls`）。
- Android 13+ 上 `ACTION_STOP` 走 `AudioService.java` 的自定义动作路径，于是落到
  卡片的侧边槽 —— 正好是 QQ 音乐放「喜欢」「循环」的位置。
- 它的图标 `third_party/audio_service/android/src/main/res/drawable-xxxhdpi/audio_service_stop.png`
  实测 96×96、全不透明纯白，落到卡上就是一块白方块。

（早前把这个白方块记成 `style.setShowCancelButton(true)` 的 cancel 按钮，那是错的：
`setShowCancelButton` 从 Android N 起就不再生效。）

另一条同类坑：`JustAudioBackground.init` 的 `androidNotificationOngoing: true` 与
`androidStopForegroundOnPause: false` **互斥** —— `audio_service` 的 `AudioServiceConfig`
有断言（`third_party/audio_service/lib/audio_service.dart:3525`），两者同时成立时 debug 包
一启动就抛 `Unhandled Exception`（release 里 assert 被剥掉，等于把崩溃藏起来）。本 App
选的是「暂停也不退前台」，所以 `androidNotificationOngoing` 保持 `false`，通知常驻由
前台服务本身维持（`lib/main.dart:100-111`）。

补丁版 `third_party/just_audio_background` 开了六个口子，App 在
`lib/player.dart` 的 `_installNotifControls()` 里挂上：

| 钩子 | 用途 |
| --- | --- |
| `JustAudioBackground.leadingControls` | 卡片左侧按钮，每次广播状态时回调现算 |
| `JustAudioBackground.trailingControls` | 卡片右侧按钮，同上 |
| `JustAudioBackground.showStopControl` | 默认 `false`：不再显示白方块 stop |
| `JustAudioBackground.onCustomAction` | 自定义按钮点击回调（返回 null 就交还上游） |
| `JustAudioBackground.onPauseCommand` | 收到一条暂停命令（通知 / 线控 / 蓝牙 / 车机，**也包括宿主自己那次**），早于平台层真的停下；宿主靠它把「用户在通知上按的暂停」当场认账，装载中按的那一次则先记账、由 `_loadInternal` 的起播闸门消费 |
| `JustAudioBackground.onPlayCommand` | 收到一条播放命令，早于平台层真的起播。它是**授权书**：宿主给这一次起播盖章，没有章的起播一律按外来处理（微信语音播完被系统拉起来、ROM / 车机自己发的 play），当场按回去；中断刚结束那 3 秒内的命令不盖章（见 `shouldAcceptPlayCommand`） |
| `JustAudioBackground.refreshControls()` | 宿主催一次刷新（收藏态变了要换图标） |

挂着的行为（`lib/notif_controls.dart`）：

| 位置 | 按钮 | 点击 |
| --- | --- | --- |
| 左 | 收藏：未收藏空心 / 已收藏实心 | `AppState.toggleFavOf` 切换后立刻换图标 |
| 右 | 播放模式：顺序连播 / 单回循环 / 随机 | `PlayerService.cycleMode()` 切档，图标跟着换 |

卡片于是从 4 个按钮变成 5 个，和 QQ 音乐那张一致。折叠态的
`androidCompactActionIndices` 由补丁里的 `_compactIndices()` 只取传输键（最多 3 个），
多了侧边按钮也不会把紧凑视图挤乱。

图标是 `tools/gen_notif_icons.py` 画的白色单色 PNG，五档密度写到
`android/app/src/main/res/drawable-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/`。
改图标 ＝ 改脚本 + 重跑；`test/notif_controls_test.dart` 会校验 Dart 里的资源名
和这五个文件对得上，拼错名字不会等到真机才发现。

## 为什么通道 id 要升到 v2

```
旧: com.yg.gt_listen.channel.audio       <- audio_service 用 IMPORTANCE_LOW 建的
新: com.yg.gt_listen.channel.audio.v2    <- MiuiIsland 抢建，IMPORTANCE_DEFAULT
```

Android 的 `NotificationChannel` **只在首次创建时确定 importance**，之后应用再传不同
等级一律无效。（通道名 `gt_music 播放` 同理：`ensureMediaChannel` 见通道已存在就 return，
所以老装机升级上来，系统设置里看到的仍是旧名 `GT Listen 播放` —— 想让它变成新名，
要么清应用数据，要么像 v1→v2 那样再换一个通道 id。）旧通道已经被 audio_service 用 `IMPORTANCE_LOW` 占住了，
在线升级也没法改。所以要换一个新 id 抢在 audio_service 之前建出来。

`android/app/src/main/kotlin/com/yg/gt_listen/MainActivity.kt:18` 是关键：

```kotlin
override fun onCreate(savedInstanceState: Bundle?) {
    // 必须早于 AudioService 第一次建通知通道
    MiuiIsland.ensureMediaChannel(applicationContext)
    super.onCreate(savedInstanceState)
    requestNotificationPermission()
}
```

**先建通道，再 super**。顺序反了就被 audio_service 抢先建掉，之后无法补救。

新通道的配置：`IMPORTANCE_DEFAULT` + 静音 + 无振动 + 无灯 + 无角标 + `VISIBILITY_PUBLIC`。

## 宿主 Activity

`MainActivity : AudioServiceActivity()`（不是 `FlutterActivity`）。`AudioServiceActivity`
把同一个 `FlutterEngine` 共享给 `AudioService`，通知点击、媒体键、耳机线控才能回到
正在跑的播放器，而不是另起一个空引擎。

`configureFlutterEngine` 里挂一条 MethodChannel `ISLAND_CHANNEL`，两个方法：

| 方法 | 作用 |
| --- | --- |
| `diagnose(playing: bool)` | 返回完整诊断快照 |
| `openNotificationSettings` | 跳到系统通知设置页 |

## 诊断链路（`MiuiIsland.kt`，255 行）

设备能力靠反射读系统属性：

| 属性 | 用途 |
| --- | --- |
| `persist.sys.feature.island` | 是否有超级岛特性 |
| `notification_focus_protocol` | 协议版本，**3 = OS3 才有超级岛** |

权限靠 ContentProvider：`content://miui.statusbar.notification.public` 的 `canShowFocus`。

Dart 侧 `lib/miui_island.dart` 收成两个类型：

- `NotifSnapshot` —— 单条通知的形状判定
- `IslandDiagnostics` —— 一屏能看完的诊断面板：
  `supported` / `protocol` / `focusPermission` / `notificationsEnabled` /
  `channelImportanceLabel` / `osVersionName` / `miuiVersionName` / `brand` /
  `model` / `sdkInt` / `notifications` / `audioServiceRunning` /
  `audioServiceForeground` / `dartPlaying` / `notifError`

设置页的「关于 -> 服务状态」把这份快照摊开，排查时不用连 adb。

## 排查顺序

1. `focusPermission` 为 false 时，去系统设置给通知权限，页面里有跳转按钮。
2. `channelImportanceLabel` 显示「低」时，说明 v2 通道没抢建成功，检查
   `ensureMediaChannel` 是否真的早于 `super`。
3. 通道对、权限对、仍不上岛，看 `protocol < 3`，那是系统版本不够，不是代码问题。
4. `isMediaShaped` 为 false，对照上面三个条件，通常是 category 不是 `transport`，
   检查 `third_party/audio_service` 的补丁是否还在（`dependency_overrides` 掉了就会这样）。

## 相关清单项

`AndroidManifest.xml` 需要：

- `POST_NOTIFICATIONS`（Android 13+ 发通知要用户授权）
- `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_MEDIA_PLAYBACK`
- `com.ryanheise.audioservice.AudioService` 带 `foregroundServiceType="mediaPlayback"`
  —— 少了这个，Android 14 起前台服务一启动就被系统砍掉
- `MediaButtonReceiver` 接耳机线控 / 蓝牙按键
