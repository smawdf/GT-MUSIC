# Sollin 源码横评：哪些能搬进 GT Listen

对象是 [Ryderwe/Sollin-Music-Desktop](https://github.com/Ryderwe/Sollin-Music-Desktop) 1.3.8
（MIT，Electron 28 + React 18 + TypeScript，约 59.4k 行），一份 Windows/macOS/Linux 的桌面
音乐播放器。它和 GT Listen 不是同一类产品（桌面端、无自家音源、曲库靠用户导入 LX 脚本），
但**设置面板的密度**和**音频处理链**是 GT 明显薄的一块，值得逐条对。

这篇和 [player-survey.md](player-survey.md) 是同一套口径：先摆事实（都能指到文件行），
再给取舍。区别是那篇靠装包实拍，这篇**全部来自源码静态阅读** —— 仓库没有 node_modules
也没有 release 产物，起不来，所以下文没有一张截图，凡是"看起来会怎样"的说法都不写。

## 一览

| 维度 | Sollin 的做法 | GT Listen 现在 | 结论 |
| --- | --- | --- | --- |
| 音效 | 十段均衡器 + 响度均衡 + 卷积混响 + 空间音频 + 可视化 | 只有音量渐变 | **抄前两样**，后三样 Android 无等价物 |
| 备份 | JSON 导出 + WebDAV + 四种合并策略 + 可勾选项目 | 只走剪贴板，白名单 23 键 | **抄 WebDAV 与合并策略** |
| 跨端同步 | 局域网 HTTP + WebSocket + 连接码 + 已认证设备 | 无 | 不抄（见第三节） |
| 歌词 | 五源各解其格式（KRC/QRC/TTML），无跨源兜底 | 网易 yrc 逐字 + LRC，三源兜底 | **抄 KRC 解码**，不抄它的单源策略 |
| 歌词交互 | 单击行 seek，无时间偏移 | 整页 onTap，无逐行 seek、无偏移 | **抄两处** |
| 音源 | 执行用户导入的 LX JS（隐藏窗口、sandbox:false） | 声明式 JSON 规则 + 三道闸 | 不抄，方向相反；只抄"逐个自检"的交互 |
| 下载 | 命名规则按字段拼接 + 外挂 lrc/封面 + 音质降级 | 落缓存目录，文件名 md5 | **抄命名模板** |
| 缓存 | 数据/音频分开，各自开关与上限 | 音频 512MB 固定，超预算删最旧 | 抄"上限可调"，其余已有 |
| 系统集成 | 桌面歌词窗、托盘、全局快捷键、输出设备切换 | 超级岛诊断、媒体通知 | 只抄"岛上一句歌词" |
| 统计 | 本地使用统计（启动/时长/功能使用） | 计数卡 | 排期靠后 |
| 更新 | GitHub Release + 语义化比较 | 无自动更新 | 不抄（Android 走自己的打包线） |

## 一、音效：最值得抄的一整块

Sollin 的音效全部在 Web Audio 上搭（`src/utils/audioEffects.ts`，33KB）：

- **十段均衡器**：频点 31/62/125/250/500/1k/2k/4k/8k/16k，逐段 peaking biquad，Q=1.4，
  增益 ±12dB（`audioEffects.ts:55-63,404-414`）。七组预设，逐段增益是写死的对象字面量，
  比如 rock = `{31:7,62:6,125:2,250:1,500:-3,1000:-4,2000:2,4000:1,8000:4,16000:5}`。
- **响度均衡**：优先读 ReplayGain 标签，没有标签就实时测 —— 50ms 采样、约 2.5 秒非静音
  积分出 RMS，**再除以播放器音量**抵消滑杆影响，锁在 ±15dB，静音阈值 0.0015
  （`audioEffects.ts:90-92,182-217,653-696`）。
- 卷积混响、HRTF 空间音频、频谱可视化（`audioEffects.ts:234-290`，可视化靠
  `captureStream()` 旁路）这三样是 Web Audio 专属。

GT 这边的好消息是**前两样不用任何插件**。`just_audio-0.10.6` 自带两个 Android 效果器：

- `AudioPipeline`（`just_audio.dart:4317`）在构造 `AudioPlayer` 时挂效果；
- `AndroidEqualizer` / `AndroidLoudnessEnhancer`（`:4523` / `:4396`），效果**默认是关的**，
  必须 `setEnabled(true)`（`:4345-4347`）；
- 单位换算插件已经做了：Dart 侧收 dB，Android 侧 ×100 转 milliBel
  （`android/.../AudioPlayer.java:827,853`）；响度均衡要 API 19+
  （`AudioPlayer.java:708`），GT 的 `minSdk = flutter.minSdkVersion`
  （`android/app/build.gradle.kts:33`）一定高过它。

**不能直接搬的是十段这个形状**：Android 内置 Equalizer 的频段数是设备定的
（`AudioPlayer.java:834-840` 逐个读 `getNumberOfBands()`、`getBandFreqRange()`、
`getCenterFreq()`），多数机器是 5 段，中心频率也不由我们选。所以落地姿势是：

1. 读 `equalizer.parametersStream` 拿到这台机器真实的频段与 min/max dB；
2. 预设不存"十段数组"，存**中心频率→增益**的稀疏表，再按设备频段做线性插值；
3. 场景预设按听书改：`人声`（300–3kHz 抬 4dB、低频钝化）、`夜间`（配合响度均衡压动态）、
   `车机`（低频 +6dB 补胎噪）—— Sollin 那七组是给音乐的，照抄词不照抄数。

接线位置要小心：`lib/player.dart:29` 是 `player ?? AudioPlayer()`，而 `:452-457` 在
实例僵死时会 `dispose` 后重建 `_player`。**AudioPipeline 只能构造期传**，所以重建那条
路径必须带着效果器一起重建，否则播放一切正常、音效静默消失。

## 二、备份：从剪贴板到 WebDAV

GT 现有的 `lib/core/settings_backup.dart` 其实比 Sollin 严谨：版本号（:22）、认领标记
（:25）、23 个键的白名单（:28-52）、只放行 prefs 五种类型的 `_sanitize`（:138）、
恢复时把 applied/skipped/unknown 三档分开报（:155-188），而且**永不抛异常**（:72-74 的
注释说得很清楚：剪贴板里什么都可能有）。

它缺的只有两件：**盘外**和**冲突策略**。

Sollin 的 WebDAV（`src/services/webdavBackup.ts`，45KB）是真实现，不是调库：手写 XML
PROPFIND（Depth 0 探文件、Depth 1 列目录，取 `d:displayname/getcontentlength/getlastmodified/getetag/resourcetype`）、
Basic 认证 `encodeBase64Utf8(user:pass)`、序列 PROPFIND → MKCOL → PUT → GET → DELETE，
路径逐段 `encodeURIComponent`，日志里 Authorization 打码成 `Basic ***`，产物名
`sollin_backup_YYYYMMDD_HHmmss.json`、`schemaVersion=1`。远端目录常量叫
`sollin_music_backups`，**同时兼容旧名 `cyrene_music_backups`** —— 这个兼容位是产品
改名的真实代价，抄的时候照抄这个习惯。

粒度上它只有四项可勾：在线收藏、在线歌单、网易 Cookie、LX 音源脚本
（`constants/backup.ts:3-8`）。本地收藏/歌单/设置是**故意恒写空**的
（`backupStrategy.ts:743-752`）—— 和 GT 白名单的思路一致：设置可以搬，进度不能搬。

GT 做这件事的成本比想象低：项目里 HTTP 全是 `dart:io HttpClient`
（`lib/bili.dart:105`、`lib/cover_cache.dart:77`、`lib/downloads.dart:362` 等 85 处），
没有 `package:http`/`dio`，而 `HttpClient` 本来就支持 PROPFIND/MKCOL 这类方法，
**不需要新依赖**。

两个真实代价先说清：**它只做 Basic 认证**，而群晖/威联通默认是 Digest —— 直接照搬会在
最常见的两台 NAS 上 401；**自签证书也没处理**，Android 上要靠 `badCertificateCallback`
对用户手动确认过的那一个 host 放行，不能图省事写 `(_, __, ___) => true`。

合并策略抄它的矩阵（Settings.tsx 的四选：本地合并远端 / 本地覆盖远端 / 远端合并本地 /
远端覆盖本地），但要先想明白 GT 的语义：既然是白名单，冲突只在"同一个设置键两边都有值"，
所以合并不需要按条目合并，只需要**按 savedAt 定谁新** + 用户选覆盖方向。

抄的时候别抄它那半截：那四个方向真正生效的只有 LX 兼容层，原生数据其实是"后到覆盖 +
收藏变更日志重放"（`dataSyncState.ts:254-290`）。GT 如果做，就让四个方向对每个键都真的
生效 —— 这比它那套嵌套规则简单，也可测。断点 `pb.*`、
收藏 `fav.books`、历史 `listen.history` 继续不参与 —— 这条 GT 已经在注释里立过理由
（:13-16：换设备等于换网络，别把别人的进度搬过来）。

## 三、同步：局域网那套不抄，但连接码的交互要记

Sollin 有一套完整的局域网同步：`electron/dataSync.ts:720` 起 WebSocketServer（noServer
模式挂在 `:814` 的 httpServer 上，监听 `0.0.0.0`，默认端口 23332），连接码是
`randomBytes(3)` 的 6 位大写 hex（:660），为空直接报错（:1020），对不上 code 就 4001
（:729）；快照按 `revision++` 全量下发（:534），客户端 3 秒重连（:829），每台设备留
10 份快照。**明文传输**（设置页 :2738 自己写明了）。另有 2204 行的 LX 兼容层
（`Hello~::-^-^::~v4~` 握手、`cg_`+gzip+base64、AES-128-ECB+RSA-OAEP-2048）。
冲突处理里只有 LX 那一层有四种模式，原生层是"后到覆盖 + 收藏变更日志重放"
（`dataSyncState.ts:254-290`），属于半成品。

**Android 上不建议抄**：常驻 HTTP 服务要前台服务与电池白名单，手机换网就换 IP，用户
心智成本远高于"备份到网盘"。连接码这个交互可以留一手：将来若做"手机 ↔ 平板"的
一次性配对，六位码 + 已认证设备列表比二维码更适合中国用户的直觉。

## 四、歌词：可抄的是协议解码与偏移，不是渲染

先记一条反面教材：Sollin 的歌词是**单源**的 —— `officialLyricApi.ts:493-531` 按
`song.platform` 直接 switch，异常就返回 null，**没有跨源兜底**。GT 是"先网易云
（有 id 才问），再按链兜底"（`lib/lyric_fallback.dart:291-311`），而且默认链按语种分流：
中文歌先酷狗、拉丁歌先 lrclib（`:276`），两边各自只收带时间轴的那一版
（`:143` 只取 `syncedLyrics`）。这一点 GT 明显更强。

值得抄的是解码，因为 GT 现在只有网易 yrc 一套逐字：

- **酷狗 KRC**：算法只有三步 —— base64 解出 → 摘掉前 4 字节 → 逐字节异或 16 字节密钥
  （`[0x40,0x47,0x61,0x77,0x5e,0x32,0x74,0x47,0x51,0x36,0x31,0x2d,0xce,0xd2,0x6e,0x69]`，
  索引 `i % 16`）→ zlib 解压（`electron/main.ts:3535,3671-3678`）。这是纯算法，
  Dart 里 `ZLibDecoder` 现成，不需要 native。
- **QQ QRC**：手写 3DES-EDE（双密钥 ECB，8 字节一块无填充，`qmCrypto.ts` 291 行），
  解压还要防"尾部多几个字节"（`:255-291` 裁 0..7 字节重试）。**不建议抄**：它对应的
  是 QQ 私有链路，GT 的音源里没有 QQ 歌词的正规入口，抄过来也没有来源。
- **TTML**：支持 `p/span/agent`、`role="x-bg"` 背景人声、按 agent 分对唱左右
  （`src/components/player/ttmlLyrics.ts`）。GT 的曲库没有 TTML 来源，记档即可。

第二件该抄的是**交互**：Sollin 三套歌词渲染器都支持"单击某一行跳到那句"
（`LxLyricPlayer.tsx:393`、`TtmlLyricPlayer.tsx:169`、`AmllFullPlayer.tsx:207`），
而 GT 的歌词页只有整页 `onTap`（`lib/ui/lyrics_view.dart:435-437`），没有逐行 seek。
听书场景这条其实更有用：评书跳回上一句复听，比拖进度条准。

第三件是它**没有**的东西，正好是 GT 的缺口：歌词时间偏移。Sollin 全仓没有 lyricsOffset
之类的时间轴微调（只有 Mineradio 那套 `lyricOffsetX/Y/Z`，那是 3D 位置不是时间）。
GT 现在只能靠 LRC 自带的 `[offset:-500]` 标签（`lib/music_lyrics.dart:14`），用户调不了。
加一个 ±500ms 的滑杆是几十行的事，落盘到新的 `pref.lyricOffset`。

## 五、音源：它把能力交给脚本，我们把能力关进规则

Sollin 的 LX 音源跑在一个**隐藏的 BrowserWindow**里：`electron/lxSourceRuntime.ts:517-547`
建窗（`show:false`、`skipTaskbar:true`、`contextIsolation:true`、`nodeIntegration:false`、
`sandbox:false`），禁掉 `will-navigate` 和 `window.open`。也就是说：脚本是任意 JS，
能力上限由 preload 桥决定，用户得自己信任脚本作者。

它的桥很窄：动作只允许 `musicUrl` 一个（`lxSourceShared.ts:31`），请求体是
`{sourceId, source:'wy|tx|kw|kg|mg', action, info}`，其它动作直接抛错；脚本元信息
分两处 —— 首块注释里的 `@name/@author/@version` 用一行正则抠（`lxSourceRuntime.ts:124-155`），
而 `sources/actions/qualitys` 必须等脚本自己 `lx.send('inited')` 回报（`:682-694`）；
四道超时：就绪 10s / 初始化 15s / 请求 20s / 导入 30s。运行环境是 `data:text/html` +
CSP `default-src 'none'`（`:548-560`）。回退是三段可关的流水线
（origin → findMusic → scripts，`api.ts:137-323`），每平台只取 1 条、按
`kuwo,kugou,migu,netease,qq` 顺序，429 则 cooldown 2–6 秒随机；音质是七档闭集
（128k/320k/flac/flac24bit/hires/atmos/master），降级就是降序数组往后切
（`constants/audio.ts:39-43`）。

GT 走的是相反取向：`lib/source_rules.dart` 的声明式 JSON 规则（`assets/sources/rules.json`
+ `--dart-define SRC_RULES_URL` 远程下发，三道闸），加上 `lib/source.dart` 的权重打分
（成功 +1、失败 +2，冷却 60s 起、上限 15min）和 `lib/failover.dart` 的换源打分。
**这条不能退**，理由和"解析失败绝不返回假地址"是同一条：让远程脚本在我们进程里跑，
等于把三道闸全拆了。

能从它那抄的只有设置页交互：Sollin 给每个音源做了**可用性测试**与**测试歌曲关键词**
（Settings.tsx 的音源卡片），并显示脚本声明的平台/支持音质/支持动作/作者/导入时间/
最近一次加载错误。GT 的音源链路页已有统计，缺一个"一键自检"：用固定的测试书按顺序打
一遍，把成功/失败/延迟并排显示。这个用现有 `SourceRouter` 的统计就能拼出来。

## 六、下载与缓存：命名模板是硬需求，上限滑块是软需求

Sollin 的下载命名是"有序字段拼接"：设置页（`Settings.tsx:2894-2952`）给一个开关，
打开后第 1/2/3…段各选一个字段（同一字段不能重复），带"恢复默认"；实际拼在
`electron/main.ts:463-468` —— 字段只有 artist/album/title，默认 artist + title，
分隔符 `-`，基名上限 180 字符、单段 120，空值兜底成"未知歌手"/"未命名歌曲"，
非法字符 `<>:"/|?*` 与控制字符一律剥掉；扩展名不信 MIME，靠文件头嗅探
（ID3/fLaC/OggS/RIFF/ftyp/0xFFFx，`:748-819`），写标签用 node-taglib-sharp。
旁挂 `.lrc` + 封面（`:1764-1801`，只在 `saveExternalMetadataFiles` 打开时）。

GT 的下载是"能听就行"：`lib/downloads.dart:287` 直接 `AudioCache.fileFor(bookId, rid)`，
文件名是 `md5(bookId|rid).audio`（`lib/audio_cache.dart:50-51`）。对回听是够的，但
"把下好的书拷到车机 U 盘"这条路走不通 —— 拷出去是一堆 md5。

所以命名模板对 GT 是硬需求，字段也该按听书改：`书名 / 主播 / 回目序号 / 回目标题`。
不用给段数自由（那是音乐播放器的偏好），给三档命名风格即可，配一个"导出到下载目录"，
落盘时再 lrc 旁挂（GT 已有 LRC 解析，等于白送）。

缓存上限则是软需求：`lib/audio_cache.dart:18` 的 512MB 是常量，`:162` 的
`trim({int budget = budgetBytes})` **已经收参数了**，只要把设置项接到这个参数上，
再加一档"256 / 512 / 1024 / 不限制"。Sollin 把"数据缓存（歌词/搜索/榜单）"和"音频缓存"
分开管，GT 没有前者，不用拆。

## 七、系统集成：桌面歌词在 Android 上的等价物是通知栏那一行

Sollin 的桌面歌词窗做得很实（`electron/main.ts:3405-3430` 建窗、`src/desktopLyrics.tsx`
渲染）：无边框透明、不抢焦点、置顶、锁定后鼠标穿透（`setIgnoreMouseEvents(true, forward:true)`
+ `showInactive`）。它推进歌词的方式值得单独记一条：

- **两条通道**：静态内容（整首词 + 样式）走 `desktop-lyrics:state`，只有进度走
  `desktop-lyrics:timing`，且进度变化小于 0.25s 就不发（`main.ts:3962-3980`）；
- 渲染侧 rAF 插值、节流到 1/30s，窗口隐藏就停钟（`desktopLyrics.tsx:59,281-294`）。

Android 上与之等价的位置是**超级岛/媒体通知的第二行**。GT 现在的
`lib/miui_island.dart`（258 行）只是能力探测与诊断：`NotifSnapshot` 看 category 是不是
transport、有没有 MediaStyle、有没有 MediaSession（`:56-57`），`IslandDiagnostics` 把
协议版本、焦点权限、通道重要级、服务在不在跑全搬上来。**它一个字歌词都不显示**
（grep `lyric` 在这个文件里 0 命中）。

要加"岛上一句"，正路是在 fork 的 audio_service 通知里把当前行塞进 sub-text，而不是
自己再发一条通知。频率就按 Sollin 那条教训办：**歌词行变了才推，进度不要推**——
HyperOS 对媒体通知的刷新是有代价的，每秒一次会把岛刷成幻灯片。

不抄的：托盘、全局快捷键、单实例、迷你窗、透明穿透窗。后两者在 Android 上要
`SYSTEM_ALERT_WINDOW`，而 GT 的 AndroidManifest 现在连这个权限都没申请（只有
INTERNET/WAKE_LOCK/前台服务/POST_NOTIFICATIONS），为了一行歌词去开悬浮窗权限不划算。

## 八、可以抄的工程习惯（抄习惯，不抄代码）

1. **倒计时不要放持久化 store**：Sollin 把睡眠定时单独放一个 14 行的
   `sleepTimerStore.ts`，注释写得很直白 —— 每秒 tick 不该触发持久化 store 的
   serialize/debounce。GT 的 `lib/player.dart:249-256` 只挂一个 `Timer`，本来就没这毛病，
   记下来免得将来"顺手让倒计时可持久化"。
2. **进度落盘节流**：`playbackProgressStore.ts:35` 的 250ms。
3. **冲突检测要两道**：全局快捷键既查"和别的动作重复"，也查"系统已占用"
   （`main.ts:605-655`），两道的失败文案不一样。
4. **旧名字留兼容位**：`sollin_music_backups` / `cyrene_music_backups` 那一对。
5. **失败重试要带起点**：`playerStore.ts:683-694` 重试两次都带 `startTime` 续播，
   然后才跳下一首，全列表都失败才暂停。GT 有 `_gen` 递增防陈旧（`lib/player.dart:462`）
   与源冷却，但"带位置重试"这层可以对着补。

## 反向对照：它缺、GT 有的

- **交叉淡入**：Sollin 切歌是 `src + load + play` 硬切（`playerCore.ts:100-107`），
  没有淡入淡出；GT 有 `set.crossFade`（480ms 渐变，`lib/player.dart:822/:860`）。
- **换源决策**：Sollin 只有"智能换源"开关和音质降级顺序；GT 有权重打分 + 用户在环
  （[failover.md](failover.md)）。
- **规则可下发**：Sollin 的音源能力靠用户手动导入脚本；GT 有 `source_rules.dart` 的
  远程规则与三道闸。
- **歌词兜底**：见第四节，它单源，GT 三源。
- **下载队列**：Sollin 是每首直接 IPC 发出去，没有队列、没有并发上限、没有重试，
  任务史只留 100 条（`downloadManager.ts:56-300`、`downloadStore.ts:52`）；
  GT 有排队、`.part` 契约和 `claimWriting` 抢写权（`lib/downloads.dart:283-299`）。

## 优先级

| 档 | 事项 | 落点 | 量级 |
| --- | --- | --- | --- |
| P0 | 歌词时间偏移 ±500ms | `lib/music_lyrics.dart` + `pref.lyricOffset` | 小 |
| P0 | 歌词逐行点击 seek | `lib/ui/lyrics_view.dart:435` 拆成行级命中 | 小 |
| P0 | 缓存上限可选 | `lib/audio_cache.dart:162` 的 budget 接设置项 | 小 |
| P1 | 音效分区（EQ + 响度均衡） | 新 `lib/audio_fx.dart` + `SettingsGroup.audio` | 中 |
| P1 | 下载命名模板 + lrc 旁挂 | `lib/downloads.dart:287` + 新增导出页 | 中 |
| P1 | 音源自检按钮 | `lib/ui/settings.dart` 音源链路页 | 小 |
| P2 | WebDAV 备份 + 覆盖方向 | 新 `lib/core/webdav.dart` + `settings_backup.dart` | 大 |
| P2 | 酷狗 KRC 逐字 | `lib/lyric_fallback.dart` 加解码 | 中 |
| P2 | 岛上一句歌词 | fork 的 audio_service + `lib/miui_island.dart` | 中 |
| P2 | 换源记忆（同一首记住用户手动选过的源） | `lib/failover.dart` 旁挂一张表 | 中 |
| P2 | 音乐模式音质档位（先核三家接口给不给多档） | 音乐源解析层 | 中 |
| 不做 | 混响/空间音频/可视化/桌面歌词窗/局域网同步/LX 脚本执行 | — | — |

新增"音效"分区的接线点固定：`lib/ui/settings.dart:52` 的 `SettingsGroup` 加一项、
`:759-764` 的副标题 switch 加一个 case、`:823-842` 挂进第二张卡、
`:1112-1133` 的 dispatch 加一个 page。

## 踩过的坑（本轮调研）

- **不需要 node_modules 也能读结论**：Electron 主进程、React 页面、`src/utils` 全是
  明文 TS，靠 `rg` 定位符号比跑起来点按钮快一个数量级。代价是"看起来会怎样"不能写。
- **别把 `@applemusic-like-lyrics` 的常数当成它的**：AMLL 的动效参数在
  `@applemusic-like-lyrics/core` 包里，仓库只传了 4 个滑块（fontSize 40 / lineHeight 1.2 /
  lineGap 0.5 / alignPosition 0.45），包没装就取不到证。
- **三套歌词配对阈值语义不同**：QRC 用 `[start, next.start)` 窗口 + 容差 -500ms、
  KRC 靠 base64 JSON 的 language tag、AMLL 走"最近值 < 500ms"。抄之前先定 GT 用哪一种 ——
  GT 现在是 80ms 容差（`lib/music_lyrics.dart:163`），别再引入第二套。
- **`AudioEffect` 默认关**：只挂 `AudioPipeline` 不 `setEnabled(true)`，音量、频谱一切正常，
  就是没效果，很容易误判成"插件不支持"。
- **均衡器频段不可指定**：写死十个频点的设计在 Android 上会退化成"只有五个能调"。

## 证据索引

- Sollin：`src/utils/audioEffects.ts`、`src/pages/Settings.tsx`（4907 行）、
  `src/stores/playerStore.ts`（92KB）、`electron/main.ts`（143KB）、
  `electron/lxSourceRuntime.ts`、`electron/dataSync.ts`、`src/services/webdavBackup.ts`、
  `src/services/lyricSource/`、`src/services/dislikeRules.ts`、`src/services/analytics.ts`
- GT：`lib/player.dart`、`lib/audio_cache.dart`、`lib/core/settings_backup.dart`、
  `lib/music_lyrics.dart`、`lib/lyric_fallback.dart`、`lib/miui_island.dart`、
  `lib/ui/settings.dart`、`lib/ui/lyrics_view.dart`、`lib/source_rules.dart`、
  `lib/downloads.dart`
