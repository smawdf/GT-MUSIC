# LX-N Music 源码横评：哪些能搬进 GT Listen

对象是 [qinfei12/lx-x-music](https://github.com/qinfei12/lx-x-music)（README 标题写的是
**LX-N Music 移动版 v1.8.85**，Apache-2.0，React Native + TypeScript，src 约 7.7MB / 719 个
`ts|tsx|js`），Android 端音乐播放器。它不是 fork，但 README 自述“在 lx-music-mobile 和
ikun-music 基础上继续改造”，实际是 [lyswhut/lx-music-mobile](https://github.com/lyswhut/lx-music-mobile)
的二阶衍生版 —— 所以下文凡是“LX 的做法”，血统上多数能追到上游，稳定性有旁人验证过。

样本已浅克隆到 `D:\kaifa\_ref\lx-x-music`（只读）。这篇和
[sollin-survey.md](sollin-survey.md)、[player-survey.md](player-survey.md) 同一套口径：
**先摆能指到文件行的静态事实，再给取舍**。全部来自源码阅读，没有一次装上真机，所以不写
“看起来会怎样”。

和 Sollin 的重要区别：Sollin 是桌面 Electron 播放器，LX 是**同一块屏上的 Android 播放器**，
两边都做多音源、下载、歌词、同步，所以“能搬”的门槛低得多 —— 多数逻辑是纯 Dart 改写，不用
跨端换算。

## 一览

| 维度 | LX-N 的做法 | GT Listen 现在 | 结论 |
| --- | --- | --- | --- |
| 睡眠定时 | 起点时间戳算剩余；到点可“播完当前曲再停” | `lib/player.dart:248-257` 定时器到点直接 pause | **抄“播完这一回再停”** |
| 通知栏 | 标题=当前歌词行（“蓝牙歌词”），随行滚动 | `lib/player.dart:642-654` 一次性 MediaItem | **抄一句字幕上通知** |
| 播放历史 | 曲目级，120s 或 50% 才记，同曲同日去重，31 天 / 5000 条 | `lib/state.dart:301,704-706` 书级 30 条 | **抄判定口径** |
| 下载 | 单并发 + 命名模板 + 写标签/封面/外挂歌词 + MediaStore 扫描 | `lib/downloads.dart:115,160,207` 串行 + 可停 + .part | GT 更成熟，只抄“导出到系统库” |
| 云同步 | WebDAV 三文件 + 内容内嵌 lastModified + 操作日志重放 | `lib/core/settings_backup.dart` 剪贴板白名单 | **抄三文件与 op 日志** |
| 音源 | QuickJS 跑用户 JS（网络只有一个出口，见 8.1） | 声明式 JSON 规则 + `source_rules.dart` 三道闸 | 不换引擎，只抄围栏 |
| 搜索 | 单源搜索；联想/正式两条 debounce；历史 15 条、落盘、可关 | `lib/ui/search.dart:292-308` 五路并行 + 相关度排序，历史只在内存 | **只补历史持久化与上限** |
| 内容缓存 | 零 TTL 常驻 Map，靠“首元素指纹 + 写后失效”换代 | `lib/music_feed.dart:424-436` 进程内缓存，键含账号，无时间戳 | **抄指纹，补 TTL** |
| 局域网 | 自建 sync-server，AES/RSA 握手，六种合并方向 | 无 | 不抄 |
| 桌面歌词 | 原生悬浮窗 686 行，锁定穿透 + 百分比坐标 | 无 | 骨架可搬，第二期 |
| 桌面组件 | AppWidget 197 行 + prefs 缓存 + INTERNAL_ 防回环 | 无（通知 + 超级岛已占同位置） | 骨架可搬，第二期 |
| 歌词 | 行级 LRC + 翻译/罗马音；lxlyric 只存不用，JS/原生双时间轴漂 100~150ms | `lib/ui/lyrics_view.dart` 646 行，三源兜底 | 只抄交互与重对齐 |
| 设置 | 112 个键，分组极细 | 设置页 1293 行，密度不缺 | 当对照表用 |
| 存储 | AsyncStorage 分片 KV（50 万字符切块） | 直写 SharedPreferences | 思路可搬（大 JSON 落文件） |

## 一、睡眠定时：从“到点就 pause”到“播完这一回再停”

GT 现在的实现只有八行（`lib/player.dart:248-257`）：

```dart
void setSleep(int minutes) {
  _sleepTimer?.cancel();
  state.markSleep(minutes);
  if (minutes <= 0) return;
  _sleepTimer = Timer(Duration(minutes: minutes), () { pause(); state.markSleep(0); });
}
```

两个问题，听书场景都会疼：**一是 Timer 会飘**（App 进后台、Doze 之后 `Timer` 不准，长定时误差
能到分钟级）；**二是正在听的一回被拦腰切断**，回来还得手动找位置。

LX 的两个细节正好补这两处：

1. **剩余时间用“起点 + 差值”算，不用递减计数**。`src/core/player/timeoutExit.ts:23-25` 拿的是
   起点时间戳，剩余 = 总量 − `(performance.now() - startTime)` 的四舍五入。界面每秒刷一次
   （`:49-51`），但那是喂 UI 的 `setInterval`，不参与判定，所以进程挂起再回来不会漂。
2. **到点分两种收尾**（`:15-22`）：设了“播完当前曲”且正在播，就只把 `isPlayedStop` 置真并通知
   hook；否则才真退出。消费点在 `src/core/init/player/player.ts:16,21`（曲终/切歌处见到标记就
   pause）和 `src/plugins/player/service.ts:144,153`（后台服务里曲终即退出）。

落到 GT 的姿势：

- `AppState` 加两个字段：`sleepDeadline`（`DateTime?`）和 `sleepStopAfterEpisode`（`bool`）。
  **标记必须在 `AppState` 而不是 `Player`**：`lib/player.dart:265-268` 那段注释说明 `_recoverStall`
  会把 `_player` 整个换掉，字段跟着实例走就会丢。
- `setSleep` 只存 deadline（不再把 `Duration` 当唯一真相），UI 从 deadline 反算剩余分钟；到点那一刻
  判断“是否等这一回播完”。
- 收尾挂在已有的切集路径上：`processingState == completed` 时若 `sleepStopAfterEpisode` 为真就
  `pause()` + 清 deadline，否则立刻 pause。等价于 LX 的 `isPlayedStop`，但不需要退出 App。
- `lib/ui/sleep_sheet.dart:18` 的选项从“分钟数”扩成“分钟数 + 一个开关”，文案写清“到点停在
  当前这一回结尾”。

**不要抄的地方**：LX 到点会 `exitApp("Timeout Exit")`（`:18`）—— Android 后台被杀之后再拉起是
冷启动，用户丢掉整条播放现场。GT 有前台服务和媒体通知，停在暂停态就好。
## 二、通知栏：把当前一句送到锁屏

LX 设置里那个“蓝牙歌词”开关，名字容易误解，实现其实很朴素：**把当前歌词行写进系统媒体通知的
标题**。`src/core/init/player/lyric.ts:73-80` 每行歌词回调里，若开着 `isShowBluetoothLyric` 就调
`updateRemoteLyric(text)`；后者（`:25-42`）用 `updateNowPlayingTitles(duration, title = lrc || 歌名,
artist = lrc ? 歌名-歌手 : 歌手, album)` 重设一次 now-playing 元数据。启动时若开关为真还会
`showRemoteLyric(true)`，失败就回写设置为假（`:57-61`）—— **给用户的开关必须反映真实能力**，
这一点值得照抄。

GT 这边的通道已经打通了：`lib/player.dart:642-654` 的 `MediaItem(title: ep.notifyTitle, artist: 书名,
album: 主播)` 就是通知/锁屏/超级岛读的东西；而 `third_party/just_audio_background` 已经被本地补丁
改过（`pubspec.yaml:56-63`，`lib/notif_controls.dart:3-5`、`lib/player.dart:216-219` 说明侧边按钮被
重写过）。所以要“播放中改标题”，只差一个公开入口：

- 在 handler 上照 `refreshControls()` 的形状（`third_party/just_audio_background/lib/just_audio_background.dart:862-863`
  已经是 `void refreshControls() => _broadcastStateIfActive();`）加一个 `void updateMediaItem(MediaItem item)`：
  `mediaItem.add(item)` 之后若 `index` 命中，同步 `currentQueue[index!] = item` 再 `queue.add(currentQueue)`，
  最后 `_broadcastStateIfActive()`。两处细节仓库里都有先例：`:455` 就是 `mediaItem.add(currentMediaItem!)`，
  `:451-453` 就是 `currentQueue[index!] = ...copyWith(duration: ...)`。
- `JustAudioBackground` 上加静态转发（挨着 `:110` 的 `refreshControls`）。
- GT 侧在每回字幕推进处调用，节流 1s。**只换副标题**（`artist` 位）而不是主标题：LX 用标题放歌词是
  因为它只有歌名要显示，GT 的 `ep.notifyTitle`（“第 N 回”）在主标题上更有用，歌词占副标题、书名退到
  `album`，一行字换一行字，层级不乱。
- 必须做成设置项，并**在失败时把开关改回 false**（抄 LX `:57-61` 的写法）。GT 已有
  `lib/core/settings_backup.dart:28-52` 的键表，新键加进去就自动进备份。
- 写入频率与错位防护：LX 在 `src/plugins/player/playList.ts:220-256` 里 500ms 防抖 + 校验 `musicId` 仍是
  当前曲才写（`:242-250`），避免快速切集时通知还挂着上一集的句子。GT 照这个节流，别每句都 `mediaItem.add`。
  它的按钮也是先显式声明 `Play/Pause/Stop/SeekTo/SkipToPrevious/SkipToNext`，再借 `JumpBackward` 槽位放
  桌面歌词开关（`src/plugins/player/utils.ts:258-300`），`notificationCapabilities` 与 `compactCapabilities`
  分两份；GT 的侧边按钮补丁（`lib/notif_controls.dart:3-5`）是同一思路，只要保证两份清单不混。

## 三、播放历史：先定义“算听过”

GT 的历史是**书级**的：`lib/state.dart:301` 一个 `List<HistoryEntry>`，`:704-706` 按 `bookId` 去重后
插头、超 30 条截断。“听了一半退出去”和“听了三分钟”在历史里长得一样，也没有“这一回真的听过”的口径。

LX 把这件事拆成两层：

- **判定**：同一套 OR 阈值在仓库里出现两次。`src/core/player/scrobble.ts:51-74` 是向网易上报打卡
  （`deltaTime > 0 && deltaTime < 2` 才累加，跳转/拖进度不刷量；`:66-70` 判断
  `playedTime >= 120 || playedTime >= totalTime*0.5` 后调 `wyApi.scrobble`）。本地历史真正用的是
  `src/core/init/player/playHistory.ts:7-8,35-37`，同样的 `120s || 50%`，`isRecorded` 保证每曲一次（`:37`），
  但触发源是 `state_event.on('playProgressChanged')`（`:47`），tick 又来自
  `BackgroundTimer.setInterval(1000/playbackRate)`（`src/core/init/player/playProgress.ts:87-94`）。
  **这里有个坑**：熄屏就 `clearUpdateTimeout` 不再 tick（`:88`、`:186-191`），LX 熄屏期间不记历史；
  GT 的主场景正是熄屏听书，所以别抄轮询，用 `positionStream` 的时间差自己累加（只加连续播放的那段）。
- **落库**（`src/core/player/playHistory.ts`）：`MAX_HISTORY_SIZE = 5000`、`MAX_HISTORY_TIME = 31 天`
  （`:5-6`）；去重维度是“同一首歌 + 同一自然日”（`:17-23` 造 `YYYY-MM-DD`，`:45-47` 找同曲同日项），
  命中就删旧插头（`:60-61`），末尾按时间淘汰过期项；每条还带来源归类 `Search/Rec/Detail/List`
  （`:25-34`）。写入用一条 `addPlayHistoryQueue` Promise 串行化（`:15`），避免并发覆盖。

GT 要的是**回目级**记录，不是书级：`{bookId, rid, startedAt, seconds, ratio}`，阈值同样 120s 或 50%
（听书单回 20-40 分钟，120s 够宽松）；去重键改成“同一本书同一回同一自然日”；上限照抄 31 天 + 条数封顶。
落地注意两点：GT 书上本来有“断点续听”，这套历史是**补充**不是替代；另外 GT 把数据塞 SharedPreferences
（`lib/state.dart:559` 的 `listen.history`），几千条回目历史必须换文件承载 —— 正好对上第七节末尾那套分片思路。

## 四、下载：命名、标签、以及“让文件被系统看见”

GT 的下载器其实比 LX 讲究：串行（`lib/downloads.dart:115`）、有 ahead 集数（`:111`）、可停（`:160`）、
会清点已在盘上的回目（`:207`）、半截文件有 trim 兜底（`:348`）。LX 那边的队列本身就是“数组 + 布尔 +
递归 shift”（`src/core/download.ts:16-47`），没什么可学的。

真正缺的是**产物这一端**。LX 下完一首歌之后做三件事（`download.ts:108-115`）：`handleMetadata(task,
filePath)`（写标签、写封面、按开关外挂 lrc/罗马音，`src/utils/localMediaMetadata.ts`）、
`RNFetchBlob.fs.scanFile([{path}])`（请系统媒体库收录）、失败时把任务标 `status: error` 并保留
`errorMsg`。命名在 `:320-328`：`setting[download.fileName]` 默认 `歌名 - 歌手`，把两个占位替换掉；
歌手多于 6 个截成前 6 加省略号（`:315-319`），再走 `filterFileName` 洗掉非法路径字符
（`src/utils/common.ts:129-130`）。速度靠 500ms 间隔的进度回调自算差值（`:86-106`），不额外计时。
任务 id 是 `md5(musicId + '-' + 档位)`（`:340-343`）—— 同一首换档位就是新任务；GT 若做批量导出要照这个
键语义，否则换档位会被误判成“已下载”。

元数据是**三项独立三态**，这一层最值得抄（`:127-187`）：标签/封面/歌词各自 try，各写 `metadataStatus`
（pending/done/fail），封面先下临时文件再 `writePic` 再 `unlink`（`:224`），单项失败可单独重试
（`:282-284`）。GT 现在只有一个“成功/失败”，用户看到的是整集重下。反过来 LX 的“恢复 = 删残文件从 0 重下”
（`:287-310`，无 Range）**不要抄** —— GT 的 `.part` 抢写 + 体积校验 + `.done` 标记
（`lib/downloads.dart:280-332`）已经更强。另外它下载时 `getMusicUrl` 没传 `allowToggleSource`
（`src/core/music/online.ts:45` 默认 true）→ **静默换源降档**且不把实际档位回写（`download.ts:69`），
文件和记录对不上；GT 若做导出，落盘后必须把 `quality` 记成实际拿到的档。

GT 的问题在目录：`lib/audio_cache.dart:43` 落的是 `Directory(systemTemp + /gt_audio)`，封面同理
（`lib/cover_cache.dart:70`）。临时目录意味着**用户拿不到文件**，系统音乐 App 也看不见。三条可抄：

1. **命名模板**：现在按 md5 存盘，导出时给“书名 - 第 N 回”的模板 + 洗字符规则；
2. **MediaStore 扫描**：Android 侧一个 MethodChannel 调 `MediaScannerConnection.scanFile(context, paths,
   null, null)`，文件才会出现在“文件管理/音乐”里 —— LX 那行 `scanFile` 就是这个东西的 RN 封装；
3. **外挂歌词/元数据**：听书不需要 ID3，但“导出一份 .lrc 或 .txt 文稿到同名目录”对搬运场景有用；
   写标签这一步可以整块跳过（依赖库和收益都不划算）。
## 五、WebDAV：三文件、时间戳内嵌、操作日志重放

GT 的备份是“剪贴板 + 白名单”（`lib/core/settings_backup.dart:22` 版本号、`:25` 认领标记、`:28-52` 键表、
`:138` 类型清洗、`:155-188` applied/skipped/unknown 三档报告），工程纪律比 LX 好。LX 强在**跨设备**
这一层，而且实现得比想象中省：

- **三个文件分开**（`src/core/sync/webdavSync.ts:56-72`）：`playlists.json`、`settings.json`、
  `user_apis.json`，落在 `sync.webdav.path`（默认 `/LX_Music/`）下。
- **版本与时间戳放在内容里**（`:78,91,210`）：`{version: 2, lastModified: <ms>, data: ...}`。不读 ETag、
  不依赖 `getlastmodified` —— 任何 WebDAV 服务端都能跑，这是它最大的好处。
- **目录逐段建**（`src/utils/webdav.ts:43-60`）：`exists` 后 `createDirectory`，因为一批服务器不支持递归 MKCOL。
- **敏感键用黑名单删**（`src/core/sync/syncHelpers.ts:9-14`）：`common.wy_cookie`、`common.wy_serpapi_key`、
  `common.yt_cookie`、`sync.webdav.password` 四个键在出口 `delete`（`:16-22`）。注意它**没有**删
  `sync.webdav.url`/`username`，这两个会随 settings.json 上云 —— GT 要抄的是“表”这个机制，不是这四条内容。
- **操作日志重放**（`src/core/sync/opQueue.ts:8-41` + `webdavSync.ts:442-458`）：改列表时记 op（全是
  `if (!isRemote)` 守卫，见 `src/event/listEvent.ts:92-95` 等 12 处），远端更新时把本地 op 重放到远端
  快照上，重放抛错才算真冲突。这是整套实现里最值钱的部分：**避免“同步回来的数据又被记成待上传”的回声**，
  也避免整包覆盖丢数据。
- **冲突只给两个明确选项**（`:407-436` 首次、`:460-484` 真冲突）：云端覆盖 / 本地覆盖，其余情况（远端新
  本地无改动、本地新远端旧）都自动走。移植时别用 `confirmDialog` 的 cancel 位承载危险动作（LX 就是
  confirm=上传覆盖、cancel=下载覆盖），做成显式单选。

LX 这块的缺陷明确不要抄：客户端单例不重置（`webdavSync.ts:280` 改完地址没 `resetClient`）、手动上传/下载
不更新时间戳（`:241-242` 返回值被丢）、无超时无重试无错误码分类（全是 toast）、自签 https 必失败且只报一句
`error.message`（`src/utils/webdav.ts:20` 没有任何证书选项）。GT 落地时补：每文件一条 lastSync、超时 +
一次重试、401/403/404/网络四类提示、自签证书单独开关（`badCertificateCallback`）。

## 六、设置项：112 个键的密度对照

`src/config/defaultSetting.ts` 157 行装了 112 个键，颗粒度可以当检查表用。GT 设置页已 1293 行、密度不缺，
值得对的是**这几类语义**而不是键名：

- 播放器：`isSavePlayTime`（记忆位置）、`togglePlayMethod`（切换循环方式的行为）、`isAutoCleanPlayedList`、
  `timeoutExitPlayed`（定时“播完再停”）、`isHandleAudioFocus`、`isEnableAudioOffload`、`playbackRate`、`volume`；
- 歌词：`isShowLyricTranslation`、`isShowLyricRoma`、`isS2t`（繁简一键换），播放页三套布局各自字号
  （`playDetail.vertical/horizontal/landscapeImmersion.*`）；
- 列表：`isSaveScrollLocation`、`list.isShowSource/isShowAlbumName/isShowInterval`；
- 菜单：`menu.*` 八个开关（把菜单项做成可关的，长按菜单不至于失控）；
- 下载：`download.enable/path/fileName/writeLyric/writeRomaLyric/writeEmbedLyric/writeMetadata/writePicture/writeAlias`；
- 主题：`theme.blur`、`theme.picOpacity`、`theme.dynamicBg`、`theme.fontShadow`。

其中 GT 真正缺、且听书场景有用的两个是 **`isS2t`（繁简互换，一次开关同时作用于书名/正文/歌词）** 和
**`isSavePlayTime`**。前者在 GT 里只有歌词兜底解析处出现过两次繁简字样（`lib/lyric_fallback.dart`），没有
统一开关；后者要确认 GT 的断点是不是只挂在“最近一本”上。

## 七、歌词引擎与三套播放页

LX 的歌词栈有一处必须点破的真相：它跑了**两套时间轴**。JS 侧用 `lrc-file-parser` 起 `Lyric({ onPlay,
onSetLyric, offset: 100 })`（`src/plugins/lyric.ts:24-28`），`:69-78` 把 `lrc / tlrc / rlrc` 三份喂进去；
Android 侧又手写移植了一份同款正则的 `LyricPlayer.java`（`android/.../lyric/LyricPlayer.java:14-16`，
`offset` 写死 150 且**没有 setter**，`:29`），并且原生自己用 `setTimeout` 链推行进 + `driftTime` 纠偏
（`:288-331`）。两边靠调度器手动对齐：`src/core/lyric.ts:67-77` 在 `setPlaybackRate` 后重取 `getPosition()`
再 `play(p*1000)`，`:79-97` 在切翻译/罗马音后重对齐。**变速、seek、暂停必然漂 100~150ms**——这一层整套不抄。

逐字格式 `lxlyric` 则是“抓了不用”的典型：定义在 `src/types/music.d.ts:111-120`，参与简繁转换
（`src/core/music/utils.ts:103`），一路落进 track 的 `lxlrc`（`src/core/player/player.ts:278,314`），
但渲染层 `src/plugins/lyric.ts:57-62` 只组了 `[translation, roma]` 两层，`LandscapeImmersion/Lyric.tsx:73`
解构出来的 `playedLines` 是**永远 undefined 的幽灵字段**。翻译/罗马音的配对也是零容差：靠时间标签字符串
全等查表，只做去前导零（`LyricPlayer.java:117-145`）。GT 若上逐字，要么真解析，要么别抓——别学这种半截。

真正值得抄的是**交互层的三个阈值**，GT 的 `lib/ui/lyrics_view.dart`（646 行、三源兜底）现在这层是空的：

1. **点整行 seek**：`Vertical/Lyric.tsx:372-392` 直接 `setProgress(line.time/1000)`，粒度=行，没有字级/
   长按/双击；且受 `playDetail.isShowLyricProgressSetting` 总控、**默认关**。听书外挂字幕场景这是刚需，
   GT 做时同样默认关 + 首次开启弹一次说明，避免误触跳走。
2. **跟随防抖**：行差 == 1 时等 600ms 再滚，行差 != 1 立即滚（`:327-342`）。这条是长音频的体验分水岭——
   逐行推进时不抖，seek 大跳时不错过。
3. **拖动后冻结 3s 且仅播放中回滚**（`:274-284`）；横屏沉浸版漏判了 `isPlay`（`LandscapeImmersion/Lyric.tsx:124-130`），
   抄 Vertical 版，别抄沉浸版。另外首尾 `paddingTop` 100% 占位（`:399-435`）保证首行能居中，捏合字号
   `round(init*scale/2)*2` 夹在 `[100,300]` 且只认双指（`:167-199`）。

至于“行偏移”——LX 1.8.85 **根本没有给用户出口**：只有两处硬编码 100/150ms（注释说库默认 150），
`src/event/appEvent.ts:155-156` 的 `lyricOffsetUpdate()` 全仓无 emit 无监听，是死代码。GT 做 ±500ms 滑杆
是把它的空白补上，不是抄它。

## 八、音源、搜索与内容缓存

### 8.1 用户脚本引擎：QuickJS 不搬，搬它的围栏

LX 的“自定义音源”是原生 QuickJS，不是 WebView：`android/.../userApi/QuickJS.java:21` 起一个上下文，
宿主线程是 `JavaScriptThread.java:13` 的 HandlerThread，换源时 `QuickJS.java:133-137` 先 destroy 再 create，
所以多个用户源**不可能并行**。脚本摸不到 socket，网络必须回宿主 —— `user-api-preload.js:188-217` 用 requestKey
配对 JSON 消息，宿主侧 `src/core/init/userApi/index.ts:17-25` 记 resolve/reject/timeout（message2call 与本通路无关，
只在 `src/plugins/sync/client/client.ts:10` 被同步插件用到）。

围栏清单（真要支持“脚本源”时照抄这三条）：

- `user-api-preload.js:624-642`：`eval` 直接抛 `eval is not available`，`Function` 换成抛 `Dynamic code execution is not allowed.` 的 Proxy；
  `:609-622` 冻结 lx 与 globalThis，并把 `Function.prototype.toString` 伪成 `[native code]`。
- `:11-27` 原生 utils 白名单只有 6 个（set_timeout / str2b64 / b642buf / str2md5 / aes_encrypt / rsa_encrypt）；
  `:512-558` 的 `lx.request` 是唯一网络出口，单个请求 timeout 上限 60 秒（`:528-529`）。
- `:7` 默认单条消息 1MB、`:54-58` nativeCall 上限 2MB。

代价也清楚：`userApi/` 7 个 Java 类 + 673 行 preload，**没有任何内存或 CPU 上限**（`android/` 下 grep
MemoryLimit / TimeLimit 均 0 命中），日志默认关（`src/config/globalData.ts:49`），失败只有一句 tipDialog
（`src/core/init/userApi/index.ts:206-214`）。GT 的 `lib/source_rules.dart:452-458` 三道闸（版本严格更高 /
host 白名单 / 失败保持原样）边界清楚得多 —— 引擎不换。真正能搬的是下面这些纯 Dart 逻辑。

### 8.2 换源匹配：5 秒容差 + 三段降级 + 九级排序（本节最值钱的一条）

`src/utils/musicSdk/index.js`：`:85-92` 规范化歌手串（按 `/`、`、`、`|`、`&`、`;`、`；`、`,`、`，` 多分隔符拆开、
排序后重新 join），`:122-125` 去空格与标点，`:130` 时长容差 **< 5 秒**，`:136-167` 三段降级匹配
（同名同歌手 → 同歌手且名包含 → 专辑 + 歌手 + 名），`:168-205` 九级稳定排序：同名同歌手同时长 >
同名同歌手同专辑 > 同名同歌手 > 同名同时长 > 同歌手同时长 > 同时长 > 同名 > 同歌手 > 同专辑 > 剩余。

GT 现在把命中率全押在一个阈值上：`lib/failover.dart:33` 20 秒容差、`:26` 最多 3 候选、`:39-40` 8 次请求 /
10 秒预算、`:44` 固定序 echo → kwts → qtfm → bili。听书场景把“时长”换成“回目名 + 集数”，九级结构照抄即可；
候选只有三条，不需要扩。

### 8.3 搜索：GT 已比 LX 强，只剩两个缺口

LX 搜索页一次只打一个源（`src/screens/Home/Views/Search/index.tsx:27,72-81`），多源 `Promise.all` 只出现在换源与
歌单搜索（`src/utils/musicSdk/index.js:63-78`）。GT 是五路并行（`lib/ui/search.dart:292-308`：网易 10 / 回声 12 /
酷我 8×N / 蜻蜓 8 / B 站 6）+ `:313-318` 按 bookKey 去重 + `:321-329` 相关度优先、同分比 heat —— 不退化。

缺口一（可选）：LX 把联想与正式搜索分成两条 debounce（`TipList.tsx:17-23` 200ms 联想、`:50-66` 带关键词一致性校验），
GT 只有一条 350ms（`lib/ui/search.dart:246-267`，`_remoteSeq` 已是同一套竞态校验）。

缺口二（真缺口）：历史。LX 上限 15 条、重复词提到首位、可关（`src/store/search/action.ts:50-57`、
`src/core/search/search.ts:24-31`）、落盘走 throttle（`src/utils/data.ts:29,62-63`）。GT 的 `_history` 只在内存
（`lib/ui/search.dart:128`、`:241-243` 已去重、`:713` 清空）—— 进程一退就没了，也没有上限。抄上限 + 落盘节流 +
开关，纯本地零网络。

### 8.4 聚合计时：LX 与 GT 同病

LX 的 8 秒 / 15 秒超时都在单请求层（`src/utils/request.js:73,182`），聚合处没有整批上限
（`src/utils/musicSdk/index.js:63-78`）。GT 一样：`lib/ui/search.dart:292-308` 每路 `catchError` 归空后整体 await，
最慢那一路决定用户等多久。补一个整批 `.timeout(Duration(seconds: 8), onTimeout: ...)`（或先 `Future.any` 竞速）
就闭环 —— 这条抄的是它的反面。

### 8.5 推荐：七个功能七个网易接口，零本地算法

日推 `weapi/v3/discovery/recommend/songs`（`wy/dailyRec.js:14`，limit 30，`:41-42` 失败递归重试 ≤2）、风格化
`homepage/daily/song/tag/save` + `homepage/category/daily/song/list`（`:46-113`）、推荐歌单
`v1/discovery/recommend/resource`（`:115-138`）、相似歌曲 `v1/discovery/simiSong`（`:140-177`，limit 10，
3 次重试间隔 1 秒）、相似歌手 `discovery/simiArtist`（`wy/artist.js:77-92`）、心动模式 `playmode/intelligence/list`
（`dailyRec.js:179-215`，要 cookie + playlistId + songId，只回 id 再批量换详情）。GT 侧同源接口已就位：
`lib/music_feed.dart:18-25` 那张表列了 newsong / playlist / toplist / playlist-detail 四个。

能搬的两条：

- **首元素指纹判换代**：`src/screens/Home/Views/DailyRec/RecSongs.tsx:121-144` 拿“列表第一首 id”当指纹，变了才
  `clearDailyRecCache` 重建；`:146-214` 随后分批补相似歌曲（批间 2 秒，`:169-173` 一旦换代立刻中止）。
  GT 的现状正好缺这一层：`lib/music_feed.dart:424-436` 已有进程内缓存、键还带账号（比 LX 多一道串号防护），
  但没有时间戳、也不判内容是否换代，`lib/ui/home.dart:228` 与 `lib/ui/discover.dart:174` 命中就直接渲染，
  失效只能手点（`lib/ui/discover.dart:229,257`、`lib/ui/home.dart:288` 调 `clearCache`）。
- **日更内容自动存档**：`src/components/OnlineList/listAction.ts:29-36` 以早 7 点为逻辑日；`:42-83` 按 `MM_DD_daily`
  命名、同名且首曲相同则跳过、超过 15 份删最旧。GT 有 512MB 音频缓存自动淘汰的先例，同一套思维。

不搬：心动模式（要在线队列上下文，听书没有）、靠 `name.includes` 认“私人雷达”这种特殊项
（`RecPlaylists.tsx:47-62`，上游连过滤代码都注释掉了，`:36`）。

### 8.6 缓存：LX 全仓零 TTL，GT 目前也零 TTL

`src/core/cache.ts:1-78` 只有四个模块级变量和三对 get / set / clear，没有 Date、没有过期；`leaderboard.ts:35-44`、
`songlist.ts:17-39` 命中即返。它唯一做对的是**写后失效**：`songlist.ts:195-262` 的 `sdetail__source__id__page`
分页键 + `isRefresh` 绕过 + `MusicAddModal.tsx:82,94,107` 收藏/移歌后 `clearListDetailCache`。

抄“三级 key + 写后清”，别抄零 TTL。GT 现有缓存（`lib/music_feed.dart:424-436`、`lib/lyric_fallback.dart:288-289`
的 128 条 LRU）已经比 LX 有纪律，再补“写入时刻 + 10~30 分钟软过期，过期先渲染旧值再后台刷新”就闭环。

### 8.7 Cookie：登录产出一条串，必须双向同步原生 Jar

`WyCookie.tsx:13-40`：先 `CookieManager.clearAll(true)`，再按 `;` 拆开逐条 `CookieManager.set`（domain
`.music.163.com`），`:47-53` 同步成功才写设置。理由是 RN 的 fetch 与原生 WebView 共用 Jar，残留旧 MUSIC_U 会
造成“登录了却拿不到”。GT 要接网页登录就得补这一步；反面教材是 LX 把 `common.wy_cookie` 放进了同步白名单
（`src/core/sync/syncHelpers.ts:10`）—— GT 的备份是 JSON 剪贴板，用户会互相发，cookie 写进去等于送账号。

## 九、不抄的三块（外加一个可选项）

1. **QuickJS 音源脚本**（`android/.../userApi/QuickJS.java` 220 行 + `src/plugins/userApi`）。它起一个 QuickJS
   上下文、注入 `__lx_native_call__` 一族原生函数（`QuickJS.java:54-125`）、从 assets 读 `user-api-preload.js`
   （`:44-48`），再 `globalObject.getJSFunction("lx_setup").call(...)`（`:142-143`）。GT 的音源是声明式 JSON
   规则（`lib/source_rules.dart`）+ 权重熔断（`lib/source.dart:26,197,818`）+ 阶梯降级
   （`lib/music_netease.dart:72,268-275`），方向相反：一个把解析权交给用户脚本，一个把解析权收进规则表。
   抄进来等于同时维护两套音源模型，收益为负；围栏与代价的明细见 8.1。
2. **局域网同步**（`src/plugins/sync/**` + `src/core/networkLyric.ts:8-14`）。依赖用户自建
   `lx-music-sync-server`，握手是 AES-128-ECB + RSA-OAEP（`src/plugins/sync/utils.ts:12-31`），业务通道的加密
   被注释掉了、只有 >1024 字节走 gzip（`src/plugins/sync/client/utils.ts:75-91`）；UDP 那套遥控固定端口
   41234/41235、明文、无配对。跨设备用 WebDAV 覆盖 95% 的场景。
3. **桌面歌词整套**。`LyricView.java` 686 行（Activity + WindowManager 悬浮窗、锁定图标是第二个窗口、
   百分比坐标、`OrientationEventListener` 处理旋转、rgba 字符串解析在 `:302`），权限流在
   `LyricModule.java:191-206`（`Settings.canDrawOverlays` 失败 reject → `ACTION_MANAGE_OVERLAY_PERMISSION`），
   JS 侧失败即回滚 `enable=false`（`DesktopLyricEnable.tsx:56-59`）。除非真要做“车机悬浮字幕”，否则这是
   2 人日以上的 Android 原生活，而 GT 的媒体通知 + 超级岛已经占住同一个位置。要做就**只搬骨架三个决定 +
   四个参数**：
   - 窗口：`type = SDK<O ? TYPE_SYSTEM_ALERT : TYPE_APPLICATION_OVERLAY`（`:386-388`），
     `FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCH_MODAL | FLAG_LAYOUT_IN_SCREEN | FLAG_LAYOUT_NO_LIMITS`，
     锁定态再或上 `FLAG_NOT_TOUCHABLE` 穿透（`:174-185`），`gravity TOP|START`（`:413`）；
   - 坐标存百分比不存像素，旋转按屏幕方向重算；
   - “解锁态点一下才弹锁图标”是**独立 32dp 小窗**、水平居中悬主窗上方 10dp、alpha 0.6、1.2s 自动消失
     （`:120-172`、`:555-590`）——比在主窗上画按钮干净，但锁上后只能回 App 解锁，GT 改成**长按弹菜单**更顺手；
   - 单行跑马灯 `SPEED = 0.135*textSize`、起播延迟 1500ms、10ms 一帧（`LyricTextView.java:18-59`），
     多行切换用 `TextSwitcher` 300ms（`LyricSwitchView.java:32-137`）。
   三个坑不要带过来：① 坐标 dp 与百分比混用（`src/core/desktopLyric.ts:41-54` 按像素写、`LyricView.java:282-289`
   当百分比读）导致首开永远吸附边界；② `width` 硬编码 100；③ 设置页 `ViewWidth` 导入未渲染
   （`LyricDesktop/index.tsx:9`）。时间轴别照它那样两套：**Dart 推事件、原生只画**。
4. **AppWidget 是次选，内容要换**：`widget/MusicWidgetProvider.java` 197 行 + `MusicWidgetModule.java`
   96 行 + `res/xml/widget_music_info.xml`，`updatePeriodMillis=0` 完全由 JS 推，`SharedPreferences`
   （`MusicWidgetPrefs`）缓存 4 个键（`:38-42`），广播前把动作名里的 `widget.` 换成 `widget.INTERNAL_`
   防回环（`:60-69`），封面走单线程 `Executor` + 5s 超时 + 缩到 128px 后 `partiallyUpdateAppWidget`
   （`:137-176`）。骨架干净，第二期做桌面入口时用，内容换成书名/回目/进度即可。

## 十、优先级

| 序 | 事项 | 成本 | 理由 |
| --- | --- | --- | --- |
| 1 | 睡眠定时“播完这一回再停” + deadline 计时 | 0.5 人日 | 改动面只在 `player.dart` + 一个开关，听书痛点直接命中 |
| 2 | 通知副标题显示当前字幕句 | 1 人日 | 补丁通道已存在（`third_party/just_audio_background`），失败可回退开关 |
| 3 | 换源匹配九级打分（回目名 + 集数 + 时长） | 0.5 人日 | 现在是单一 20 秒阈值（`lib/failover.dart:33`），命中率全押一条上；纯 Dart 一个函数 |
| 4 | 回目级听书历史（120s/50%、同日去重、31 天） | 1-1.5 人日 | 顺带解决“继续听”之外的“最近听过”入口 |
| 5 | 歌词偏移滑杆 + 变速重对齐 | 0.5 人日 | LX 变速重对齐的逻辑可整段照搬（`src/core/lyric.ts:67-77`） |
| 6 | 逐行点击 seek + 跟随防抖（行差==1 等 600ms、拖动冻结 3s） | 0.5 人日 | 阈值现成（`Vertical/Lyric.tsx:274-284,327-342,372-392`），外挂字幕刚需 |
| 7 | 内容缓存补 TTL + 首元素指纹换代 | 0.5 人日 | `lib/music_feed.dart:424-436` 有缓存但无时效、不判换代；抄 `RecSongs.tsx:121-144` 即可 |
| 8 | 搜索历史持久化 + 15 条上限 + 开关 | 0.3 人日 | 现在只在内存（`lib/ui/search.dart:128`），重启即失；纯本地零网络 |
| 9 | 下载导出：命名模板 + MediaStore 扫描 + 元数据三态/单项重试 | 2 人日 | 现在文件在 `systemTemp`，用户拿不到；平台通道只此一处 |
| 10 | WebDAV 三文件同步 + op 日志 | 3-5 人日 | 真正跨设备；建议先做“三文件 + 内嵌 lastModified”，op 日志第二期 |
| 11 | 大 JSON 落文件（分片 / 原子替换） | 1 人日 | 300KB 级别的数据不该待在 SharedPreferences 里 |
| 12 | 日更内容自动存档（逻辑日命名 + 首项相同跳过 + 上限淘汰） | 1 人日 | 抄 `listAction.ts:29-36,42-83`；与现有音频缓存淘汰同一套思维 |
| 13 | AppWidget 桌面入口 | 2 人日 | 只在明确要做桌面卡片时；骨架可搬，内容换书名/回目/进度 |

## 附录：本文引用的锚点

LX-N：`src/core/player/timeoutExit.ts:15-25,49-51`、`src/core/init/player/lyric.ts:25-42,57-61,73-87`、
`src/core/player/scrobble.ts:51-74`、`src/core/player/playHistory.ts:5-6,17-34,45-65,72-75`、
`src/core/init/player/playHistory.ts:7-8,35-37,47`、`src/core/init/player/playProgress.ts:87-94,186-191`、
`src/core/download.ts:16-47,69,86-115,127-187,287-310,315-343`、`src/plugins/player/playList.ts:220-256`、
`src/core/sync/webdavSync.ts:24-30,56-100,110-129,173-180,241-242,280,376-516`、
`src/core/sync/syncHelpers.ts:9-22`、`src/core/sync/opQueue.ts:8-41`、`src/utils/webdav.ts:7-22,43-60,79`、
`src/plugins/lyric.ts:24-28,69-78`、`src/core/lyric.ts:67-97`、`src/config/defaultSetting.ts:120-138`、
`android/.../userApi/QuickJS.java:44-152`、`android/.../lyric/LyricView.java:33-118,120-185,302,386-413,555-590`、
`android/.../lyric/LyricModule.java:191-206`、`android/.../lyric/LyricPlayer.java:29,117-145,288-331`、
`android/.../lyric/LyricTextView.java:18-59`、`android/.../lyric/LyricSwitchView.java:32-137`、
`android/.../widget/MusicWidgetProvider.java:38-92,137-176`、`src/plugins/lyric.ts:57-62`、
`src/screens/PlayDetail/components/Vertical/Lyric.tsx:167-199,274-284,327-342,372-392`、
`src/core/desktopLyric.ts:41-54`、`src/types/music.d.ts:111-120`、`src/event/appEvent.ts:155-156`。

GT：`lib/player.dart:248-257,265-268,642-654`、`lib/state.dart:301,704-706`、
`lib/downloads.dart:111,115,160,207,348`、`lib/audio_cache.dart:43`、`lib/cover_cache.dart:70`、
`lib/core/settings_backup.dart:16,22,25,28-52`、`lib/ui/sleep_sheet.dart:18`、`lib/notif_controls.dart:3-5`、
`third_party/just_audio_background/lib/just_audio_background.dart:110,451-455,862-863`。

LX-N（音源 / 搜索 / 缓存 / Cookie）：`src/utils/musicSdk/index.js:63-78,85-92,122-130,136-205`、
`src/utils/musicSdk/wy/dailyRec.js:13-42,46-113,115-138,140-177,179-215`、`src/utils/musicSdk/wy/artist.js:77-92`、
`src/core/cache.ts:1-78`、`src/core/leaderboard.ts:35-72`、`src/core/songlist.ts:17-39,195-262`、
`src/screens/Home/Views/DailyRec/RecSongs.tsx:99-144,146-214`、`.../DailyRec/RecPlaylists.tsx:47-62`、
`src/components/OnlineList/listAction.ts:17-36,42-83`、`src/core/init/userApi/index.ts:17-25,206-214`、
`src/utils/data.ts:554-592,598-617`、`src/store/search/action.ts:50-57`、`src/core/search/search.ts:19-39`、
`src/screens/Home/Views/Search/TipList.tsx:17-23,50-66`、`src/utils/request.js:73,182`、
`src/screens/Home/Views/Setting/settings/Basic/WyCookie.tsx:13-53`、`src/components/WebLoginModal.tsx:63-91`、
`src/utils/musicSdk/wy/api-cookie.js:24-125`、`android/.../userApi/JavaScriptThread.java:13-40`、
`android/.../assets/script/user-api-preload.js:7,11-27,54-58,188-217,512-558,609-642,647-670`。

GT（换源 / 搜索 / 内容缓存）：`lib/failover.dart:26,33,39-40,44`、
`lib/ui/search.dart:128,241-243,246-267,292-308,313-329,713`、`lib/music_feed.dart:18-25,424-436,475`、
`lib/ui/home.dart:228,288`、`lib/ui/discover.dart:174,229,257`、`lib/source_rules.dart:135,270-274,415-458`、
`lib/lyric_fallback.dart:288-289`、`lib/home_feed.dart:255-257`。
