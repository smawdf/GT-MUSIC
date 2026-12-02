# 测试

## 怎么跑

```bash
D:/develop/flutter/bin/flutter.bat test --reporter=compact
```

当前状态：**189 个 `test/*.dart`（188 个 `*_test.dart` + 1 个共享件 `lx_fake_engine.dart`），1736 个用例，全绿**（2026-11-24 实测，含真 QuickJS 那 4 例）。

跑测试时会刷一片 `历史保存失败: MissingPluginException(... shared_preferences)`。
那是正常的 —— 单测环境没有 platform channel，`AppState` 打日志后按空库继续，
不影响断言。

### 真 QuickJS 用例需要 native 库

`flutter_js` 在 `flutter test` 里会用裸文件名 `DynamicLibrary.open('quickjs_c_bridge.dll')`，
所以要么先拷一份到仓库根，要么就让它跳过：

```bash
cp ~/AppData/Local/Pub/Cache/hosted/pub.dev/flutter_js-0.8.7/windows/shared/quickjs_c_bridge.dll .
```

本地缺少这个 dll 时，`test/lx_sandbox_quickjs_test.dart` 的原生用例会标记 `skip`。
CI 增加了 Windows QuickJS 专项任务：从锁定的 `flutter_js` 包复制 native 库，设置
`GT_REQUIRE_QUICKJS=1` 后运行该测试文件；库缺失或加载失败会让任务失败。当前该文件有
7 个原生用例，包含脚本请求、音质能力表、RSA、AES、JSON、MD5 与定时器回归。
dll 在 `.gitignore` 里，不入库。

## 每个文件守什么

### 纯逻辑契约（无 widget、无网络）

| 文件 | 守的东西 |
| --- | --- |
| `test/back_policy_test.dart` | 系统返回键的退让次序。错一次就是「按返回 App 直接没了」 |
| `test/ui_layer_stack_test.dart` | `LayerStack` 的 push/close/closeTop，同层只置顶不叠层 |
| `test/query_test.dart` | 拆词、拼音扩展、去重键、相关度打分、`rankFuse` 把歌与书并成一张表（两路交替、10 歌 vs 16 书互不埋没、空列表与可重现） |
| `test/pinyin_search_test.dart` | 中文 / 全拼 / 首字母三路匹配 |
| `test/data_integrity_test.dart` | 集序、回次、标题这类「数据对不对」的不变量 |
| `test/app_info_test.dart` | 直接读 `pubspec.yaml` 比对 `kAppVersion` / `kAppBuild` |
| `test/nav_glass_quality_test.dart` | 底栏形变期的材质：0 与 1（含弹簧末值 0.9995、0.0004）必须是 `premium` 且不走 flat，严格中间才降档并换 `FlatNavSurface`；两套边界必须落在同一处，否则形变会半途闪回真玻璃 |
| `test/motion_test.dart` | 动效 token 的次序（press < fast < base < slow < page）、`reduced` 跟随 `MediaQuery.disableAnimations`、`of()` 在减动态时归零 |
| `test/episode_order_test.dart` | 源站倒传专辑要摆正 |
| `test/episode_title_test.dart` | 回目标题不重复回次、不吞原题、通知大标题补「第N回」 |

### 音源与解析

| 文件 | 守的东西 |
| --- | --- |
| `test/source_router_test.dart` | 音源调度的行为契约：母带链路跳过字节探测、其余链路照探；失败如实抛出；排序规则不许悄悄变；**档位一致性**三例（请求母带回 16bit FLAC 判不符并换下一条、全不达标抛「档位不符」不静默降档、请求 128K 却给无损放行） |
| `test/media_probe_test.dart` | 回包容器解析与档位判据：FLAC 头认采样率/位深/声道、mp3 帧头认码率（含跳过 ID3v2）、m4a 认容器、乱码头 format 为 null 且一律放行、母带要 24bit/88.2k+、24Bit/Hi-Res 要 24bit、FLAC 只要求无损容器、320K 拿 128kbps mp3 判不符、请求无损给 mp3 点明「无损」、320K 拿 m4a 放行 |
| `test/track_group_test.dart` | 曲目级聚合：同名不同平台算一首、去重、按可用性 + 音质排序、全挂才抛；与链路级换源不混排 |
| `test/queue_test.dart` | 待播清单：setList / setSingle / syncExternal 的指针一致、随机序可复现、三档循环、removeAt 后索引不越界、与听书页 all/one/shuffle 三档互相同步 |
| `test/source_rules_test.dart` | 规则源契约：模板替换与转义、点分取值与 `pickMaxBy`、错误性质映射（含超时）、坏规则 / 重复 id 只记账不抛、接进 `SourceRouter` 后带统计位能排序；远程下发只认更高版本 + 域名白名单，投毒 / 拉取失败都回落内置 |
| `test/failover_test.dart` | 换源打分：时长 / 回号 / 标题三档权重、时长差超 20 秒直接否决、同源只留最像、并列按固定平台序、书名归一不剥演播者、`episodeCandidates` 回号错位回退、预算 8 请求 |
| `test/cross_source_test.dart` | 跨平台换源：先换平台不先降档（QQ 的无损挂了 → 酷狗的无损顶上，恰好两次请求）、一档问遍全平台才降（→ QQ 320k）、平台没有这一档就跳过（母带只有网易云有，第一轮直接落到无损）、不是同一首不换、时长差超 20 秒不认、预算用完 / 没有别的平台时说法、原平台不参与搜索、`served: k320` 时请求档记无损而实得写 320k、链路没实现 `fetchExact` 时回落 `fetchQuality`、关键词只取第一位歌手 |
| `test/subsonic_test.dart` | 自建库：地址归一四形态、token 固定向量、参数按名排序且 `+/` 空格编码正确、`sub:` rid 正则与往返、专辑 → 书目映射（回次 / 时长 / 封面回退 / 空 id 丢弃）、ping 三态与错误码 40/41、未配置时的异常性质、状态文案与计数口径 |
| `test/source_error_kind_test.dart` | 失败分类：默认 kind、哪些进分母、`classifyResolveError` 透传 / 风控 / 网络、`classifyPlaybackError` 按 HTTP 码与连接中断判类 |
| `test/kuwo_decode_test.dart` | 酷我 r.s 的单引号 JSON 宽松解码 + 按专辑聚合集表 |
| `test/music_netease_test.dart` | 听歌链路：搜歌解析与多歌手清洗、封面接口必须带 `appver=2.0.2&os=pc`（否则真接口回空表）、音质阶梯降级、选母带先要 `master` 参数、选全景声先要 `atmos` 参数、母带取不到退无损而不是去试全景声、服务端降级时回报它真给的档（回包 `quality`）而不是请求档、回包缺该字段才回落到请求档、429 判风控且只打一次、`wy:` rid 前缀与单集专辑拼装、接进调度器后权重中性 |
| `test/music_lyrics_test.dart` | 制作名单（作词/作曲/编曲/`Produced by …`）在 lrc / yrc / krc 三条路径都不进时间轴、歌词里提到这些词不误杀、整首只剩名单落到空态；LRC 解析：多时间戳、小数 1–3 位、三位数分钟、`[offset:]` 平移与负值夹取、`<00:01.00>`/`<0,300>` 内联标记清洗、元信息行不算歌词、同时刻重复句合并、译文 80ms 容差配对（30ms 挂上 / 4s 不串行）、二分定位与 `spanAt`、纯音乐占位句归一；逐字 yrc：词绝对毫秒与「标记之后才是词」、字级均分首尾相接、`litAt` 夹 0/1、英文词尾空格保留、空词块不造幽灵行、`offsetMs` 同时平移行与词、同行起点重复去重、整行 LRC 的 `hasWords` 必须假 |
| `test/lyrics_pane_test.dart` | 歌词面板：当前行 28sp 其它行 20sp、离得越远越淡（0.44→0.34）、译文跟在行下且算进行高、进度推进换高亮行、换 rid 重取词、听书 rid 不联网直接空态、取词失败说「歌词没取到」而不是「暂无歌词」、轻点回调回封面、字号档位（1.3 → 当前行 36.4 / 其它行 26）、对齐（居中 → 靠左改 `TextAlign`）、字体（serif → monospace → 默认 改 `fontFamily`）；逐字上色：同一行已唱到 4 个字的 span 里首个 alpha 落在 (0.42,1)、后面仍是 0.42，唱完后全部 1.0；长句不截断（maxLines / overflow 皆为 null，高度随行数长）、只有整行 LRC 的源也按语速估算逐字扫亮（3 个 span；开着 `playing` 按帧推进，刚进这一行时首字刚开始亮（α>0.42 且 <1）、末字仍 0.42，0.9s 后整行实白）；**给了 `controlsTop` 时滚动位移比不给时大「视口中点 − 可视窗口中点」那么多**（当前行抬到渐隐带之上）；**视口高度从 308 变 240 后会重新居中**（当前句在面板内的中心仍贴着 `lyricFocusY`，不跟首尾垫高一起漂）；**还没到第一句（`indexAt == -1`）时首句也落在 `lyricFocusY`**（不再停在整屏正中 154，实测与落点差 ≤10） |
| `test/lyrics_seek_test.dart` | 点歌词跳转：点一句非当前行 → 回调该行行首（1s / 20s 两向各一例）、点当前正在唱的行不跳只 `onTap`、`onSeek` 为 null（听书/纯展示）时点任何行都只 `onTap` |
| `test/lyric_ttml_test.dart` | TTML（ttml-hub）解析：行/字双层时间（秒为十进制小数）、`x-translation` 按 1000ms 容差挂到最近正文行、`x-bg` 与空段落丢弃、四种时间写法（`17.184` / `0:17.184` / `00:00:17.184` / `17184ms` / `17.184s`）、HTML 实体（含 `&#65;`）解码、没有 span 的段落退成行级歌词、只给 `begin` 时按字数补时长、非 TTML 文本返回空 |
| `test/lyric_lunabeat_test.dart` | Lunabeat 逐字补源：`pickSong` 标题归一化后完全相等优先于前缀/包含、歌手命中再加分（同名翻唱与 Live 版都输给正主）、标点空白括号不影响、标题沾不上返回 null、**标题只是前缀而歌手是别人时返回 null**（GAI《万里长城》不许顶《万里长城永不倒》）、**完全同名不看歌手**（索引里只有原唱、手里是翻唱也得给词）；`fetch` 先拉 `api/v1/songs.json` 索引再拉 `lyrics/...ttml`（两次请求顺序固定）、索引只拉一次（进程内缓存）、索引没这首/网络挂都返回 null 交给下一家 |
| `test/lyric_style_policy_test.dart` | 歌词视觉纯策略：模糊半径表（唱过 0/13/17/22、未到 0/8/13/17/22、同距离未来方向更糊、前奏以首行为锚（没有「整页 22」这一档）、任何输入 ≤32、过渡 300ms）；伪逐字扫光估算（25 字 → 5700ms 而非到下一句的 10s、超出真实间隔按间隔封顶、一字也保底 700ms、间隔短于下限按间隔、空行/零间隔不出扫光、切片首尾相接且不越过下一句） |
| `test/lyric_sweep_pace_test.dart` | 伪逐字按本曲语速铺满：`Lrc.sweepCharMs` 取「间隔÷字数」中位（8 句×10 字/4s → 400ms/字；长间奏剔除→回落 220；快歌 2s/10 字 → 200ms/字）；10 字/4s 间隔整段铺满（末字 4000ms 收住，而非 2.4s 全亮）；界面唱到 1s 只亮前两字、第五字仍暗 |
| `test/lyric_clock_test.dart` | 歌词展示时钟（`LyricsPane.playing` / `speed`）：换行不等下一次 200ms 上报（只报过 0s，时钟走到 1.6s 就换成第二句）；落后一道量化的上报（1.5s）不把时钟拽回去、行号不回退；真 seek 回去（200ms，差 >260ms）硬对齐重排行号；暂停（`playing=false`）时时钟不自走；倍速 2.0x 下 0.9s 墙钟 = 1.8s 媒体时间；**扫光走完就停帧**（`LyricsPane.debugTickCount` 在幕间两次 pump 之间不增长），下一行边界由 `Timer` 醒来并换行 |
| `test/lyric_word_preference_test.dart` | 兜底链「逐字优先」：链上有逐字就用逐字、行级只当兜底但仍会问（它可能更早命中）、先拿到逐字就不再往下问、网易云给了词整条链都不走；**逐字是别人的歌（时长对不上）不许顶掉行级真词**（该由正确的行级词交付，也不能被挤成空态）、唯一候选是别人的歌时宁可空态也不摆错词 |
| `test/app_mode_test.dart` | 双模式：没写过盘的人落在音乐首屏、`parse` 只认 `book`（脏值不把用户丢进听书）、`set` 立刻通知并写 `app.mode`、同值不重复通知也不写盘、`toggle` 往返两次都落盘、`load` 读回听书且不认识的值回落音乐 |
| `test/music_feed_test.dart` | 网易云音乐内容源：每日推荐 / 推荐歌单 / 榜单 / 歌单详情四接口的取值口径（`coverImgUrl` 优先、`copywriter` 兼任简介与标签、最多 8 个榜单）、坏返回一律 `MusicFeedException`、请求必须带 `Referer` + `Cookie: os=pc`、登录后 Cookie 追加在 `os=pc` 之后、缓存按账号分槽（换号拿不到别人的）、三段各自取互不拖累、空结果不顶掉缓存、`toRemote` 把歌换成 `wy:` 单集；分类歌单走 `/api/playlist/list` 且 `cat` 进 query（断言时先 `Uri.splitQueryString` 解百分号）、`cat=全部` 或不传仍走个性化口、`formatPlayCount` 的万/亿文案与边界值 |
| `test/account_test.dart` | 账号底座：cookie 手写解析（`1&_token` 的 `&`、值里带 `=`）、四平台判定口径（酷狗要两个键都在）、`AccountBook` 存取与 `acct.sessions` 落盘、三平台推荐解析与并发（一家抛异常不影响另外两家）、平台登记表（只有酷狗 `webLoginBlocked`、QQ 要桌面 UA、登录地址落在 loginHost 或其子域） |
| `test/account_page_test.dart` | 账号页：未登录四行都在（酷狗那行是「不可用」）、已登录行变「已登录 · 提示语」、点一下退出并落盘、登录态变化通过 `onChanged` 回传、无账号时不摆推荐区 |
| `test/my_music_test.dart` | 「我的音乐」（登录账号里的我喜欢 / 我的歌单）：`/api/nuser/account/get` 取 uid 与昵称（只有 profile 时退回 `profile.userId`、匿名 null 是常态不是错误、脏 body 不抛）、`/api/user/playlist` 里 `specialType==5` 抽成 likedId 不留进歌单、自建按 `creator.userId` 分且收藏那批带「收藏」tag、名字叫「我喜欢的音乐」但 `specialType` 不是 5 就当普通歌单、`/api/v6/playlist/detail` 的歌手用 ` / ` 连、封面 http→https、毫秒折秒；取数契约：没 cookie 零请求、非网易云给一行「还没有同步」、三步顺序 我是谁 → 我的歌单 → 我喜欢（uid / likedId 都走 query）、请求头带 `Cookie: os=pc; …` 与 `Referer`、5 分钟进程内缓存与 `force` 真的重打、接口抛异常落成 error 不拖垮页面、cookie 失效落回未登录 |
| `test/music_platform_test.dart` | 五平台登记表：enum 的 id / rid 前缀 / 文案（含 `migu` 的 `mg:` 与 `feed=false`）、`tryOf` 不认 `'netease'`、`fromRid` 只认前缀、`resolve` 三条容错（认不出的丢掉 / order 补漏 / 全空则全开）、`canTurnOff` 至少留一个、`toggle` 回插原位置、`reorder` 补漏、`chipLabel` 三态 |
| `test/music_search_test.dart` | 跨平台「同一首歌」搜索（12 例）：QQ / 酷狗 / 网易云三家解析逐字段（rid 前缀、`qqRid` 往返、`kugouHashOf` 反解、`albumId`）、limit 截断、缺 mid / hash / 歌名的条目跳过、空关键词不发请求（计数器证明）、`SocketException` 与回 HTML 的响应都退成空列表；咪咕 PC 歌曲也能进 `hits()`（`mg:<contentId>[:<copyrightId>]`，缺 contentId 的行丢掉） |
| `test/tune_sheet_test.dart` | 「音质与换源」表（8 例）：窄屏 360dp（真机逻辑宽度）下七句标题都压成一行不折行、不截字；表头与两半分区、三行候选与「歌手 · 专辑 · 时长」副标、**音质七档全摆**（七枚 `code` 小牌 Master/Atmos/Hi-Res/24Bit/FLAC/320K/128K + 七句 note，`displayOrder` 招牌序）且 **`actual ?? wanted` 打勾**（实际档与所选不同时勾在实得档，如 actual=无损、wanted=320k → 勾「无损音质」）；**七档全部可点**（不压暗、无「这个源最高只到「X」」副标，除打勾那条外六行都是箭头；点母带那档即使当前源拿不到也照样返回 `TuneQualityPick(master)`）；点档位返回 `TuneQualityPick(flac)`、点别的候选返回 `TuneSourcePick`（并校验 `qqTrackOf(rid)?.mid`）、点当前那条返回 `null`；`actual: k128` 时表底不再出现「刚才这首平台只给到」这类解释行；非法响应下搜索半区空态而音质半区照旧 |
| `test/music_qq_test.dart` | QQ 音乐：榜单索引与歌曲（`data.songlist[].data` 与顶层 `songlist[]` 两种形态都要认，前者是惯例、后者是停产榜的实况）、歌单广场 `dissid` 字符串不缺精度、歌单歌曲走 `req_1.data`、封面拼接、`qqRid`/`qqTrackOf` 往返、`parseAlbumSongs`（`data.getSongInfo[]`，`album.mid` 拼 `T002R300x300M000` 封面，缺 mid 的脏条目跳过）、`parseSingerSongs` / `parseSingerSongTotal`（`req.data.totalNum` + `songList[].songInfo`，缺 mid 跳过） |
| `test/source_audit_test.dart` | 音源体检（13 例）：报告行文案（成功给「容器 · 体积 · 耗时」、听书行档位是 `—`、146KB 用 KB、无字节留空、失败无原因写「失败」）、报告结论计数 / 分组 / 分组成员、JSON 往返不丢字段（含 null 与 url）且坏 JSON 读成空报告不抛；服务端到端（注入假 `musicSearch`/`bookSearch` + 自定义 spec + `mediaProbe`）：网易云五档全跑且判可用、搜不到样本的平台进 notes 不进 rows、181521B 提示片被判「试听残片」、连点两次复用同一任务句柄、落盘报告能被新实例 `load()` 读回、**只拿到地址量不到字节的行按不可用报**（`kUnverifiedReason`，死链不能绿灯）；按体检结果排序（调度单元成功率优先、同率比可用档位、LX 在路由器里按平台聚成一条而音源成绩仍一条脚本一行、`lx-` 前缀剥掉且丢掉的脚本沉底、小结一条音源一行并点出最稳那条、路由照成绩排后能还原回自动权重） |
| `test/music_qq_direct_test.dart` | QQ 官方 vkey 直连（`lib/music_qq_direct.dart`）：`qqFileNameFor` 三档前缀（128k→`M500` mp3、320k→`M800` mp3、flac 及以上→`F000` flac）、`parseQqTrackFile` 取 `track_info.file.media_mid`（缺字段抛解析错）、`parseQqVkeyUrl` 拼 `sip[0]` + `purl`、`parseQqVkeyResult` 把 `104003`/空 purl 判成版权受限、`link` 走替身 HTTP：免费歌回 128k 真链、请求 320k 沿 `ladderFor` 退到 128k、`exact` 时直接抛、会员歌抛 `copyright`、非 `qq:` rid 抛解析错、`qqDirectSpec().id == 'qq-direct'` |
| `test/music_kugou_test.dart` | 酷狗：`{size}` 换 240、`timelen` 毫秒与 `duration` 秒都认、`authors` 空则拆 `filename`、`specialname` 缺失兜底、缺 `hash` 的条目丢弃、`kugouRid`/`kugouHashOf` 往返、`kugouSourceSpec` 的 id 与 `kg:` 前缀；分档（`resolveKugouRidLink`）：320k 换 hash 不碰 128k、Hi-Res/24Bit 取 `highhash` 且**按实测回报 24Bit**、无损被拒就退到 320k 且**如实报 320k**、128k 只打一次 playInfo、playInfo 的 kbps 1825+flac 判成 24Bit、版权曲全拒抛 `copyright`、`qq:` rid 抛 `invalidUrl` 且零请求 |
| `test/music_kuwo_test.dart` | 酷我详情取数（4 例）：歌单标准 JSON（`musiclist` 逐首 name/artist/duration/封面/rid）、歌手 `stype=artist2music` 的单引号 JS（`musicrid` 去前缀、`img` 绝对封面、`&nbsp;` 还原）、专辑 `stype=albuminfo`（封面兜底 `albumpic`→`pic`→`img`）、坏结构回空 |
| `test/music_migu_test.dart` | 咪咕详情取数（3 例）：专辑 `queryAlbumSong` 的 `data.songList`（`contentId`/`copyrightId` 拼 `mg:` rid、`albumImgs` 取封面）、歌单 `resource/playlist/song/v2.0`（`duration` 秒、`audioFormats` 取最高档、`singerList` 拼多歌手、`img1` 补域名）、缺字段 / 坏 JSON 回空 |
| `test/netease_weapi_test.dart` | 网易云 weapi 签名（2 例）：`params` 非空、`encSecKey` 为 256 位十六进制；同随机种子输出一致 |
| `test/music_quality_test.dart` | 音质档位表：`displayOrder` 招牌序（Master/Atmos/Hi-Res/24Bit/FLAC/320K/128K 与 `tryOf` 全集一致）与每档 `code` 缩写、平台档位表是七档子集；每个平台一端 128k、另一端是自己的最高档（网易云母带 / 酷狗 Hi-Res / QQ 无损）、`ladderFor` 只含该平台拿得到的档（给网易云选 Hi-Res 仍从无损起手、给它选母带就从母带起手，且**不退到全景声**；自己选了全景声才从它起手）、`tryOf` 七档、默认档（酷狗 320k / 酷我音乐 320k）、`decode` **不再按平台过滤**（表上七档都存得住：`wy:hires`、`kg:hires`、`qq:master`、`qq:atmos` 原样保留，降级交给 `ladderFor`）、`encode` 只写与默认不同项、`summary` 四平台文案（含「酷我音乐 320k」）、`selectable` 四个平台在列而咪咕不在 |
| `test/music_playlist_test.dart` | 歌单详情页（5 例）：三首就三行（时长 + 歌手副标题）、点一行先塞进内存库再把本地 id 交主壳开播、取曲目失败给重试且重试真会再取、空歌单给一句人话、收藏歌单落 `library.v1`（kind=playlist）且「下载全部」把整张曲目交给宿主 |
| `test/lyric_fallback_test.dart` | 抬头（「歌名 - 歌手」，按「含歌名 + 歌手整串或任一位」认；**顿号写法的多人歌手** `香港中乐团、叶振棠` vs 抬头 `香港中乐团/叶振棠`、以及抬头只写其中一位，都算同一个抬头）与译文格里的版权声明都不上屏、只在开头且贴 0 秒才删、副歌里等于歌名的那句不误杀； 歌词兜底链：网易云有词就不去别人家问、链序中文 酷狗→lunabeat→lrclib / 拉丁 lrclib→lunabeat→酷狗、逐字结果优先于行级（拿到逐字就不再往下问）、酷狗 `content` 是 base64 明文 LRC 解得出、候选时长差 > 3/5 秒剔除、`instrumental` 与只有 `plainLyrics` 的条目不收、精确查 404 退到搜索、全挂 → `failed` 为真 / 都没收录 → `failed` 为假、同一首歌第二次不打网络、没歌名整段跳过；**`lyricFitsDuration` 只拦「词比音频长」**：正常收尾（早几十秒 / 目录差几秒 / 恰好 +5s）放行，末句晚于音频结束 5s 以上丢弃，词比音频短（长尾奏、只有几句）照样放行，时长未知不判；`findLyrics` 把对不上的那份当「没收录」（`failed` 仍为假）—— 候选在 `consider` 里就筛（逐字也筛），出口那道只兜不经过链的直取路径 |
| `test/history_prefix_test.dart` | 历史回填：`w` 前缀记成 `wy` 而不是回落回声、其余前缀未被带坏、`RemoteBook.sourceOfLocalId` 优先于落盘字段（旧版本写错的 `sourceId` 也能认回原源），内建 `b1` 无前缀语义时返回 null |
| `test/music_book_restore_test.dart` | 历史/收藏恢复歌时的 rid 归一化（4 例）：酷我音乐老记录裸数字补 `kw:`、已带前缀原样保留、网易云空 rid 现拼 `wy:<id>`、QQ / 酷狗拼不回来时保持空串（交给 `_rescueMusicBook` 回搜，不在拼装层瞎猜） |
| `test/kuwo_catalog_test.dart` | 酷我搜索 / 听书站集表字段映射 |
| `test/kuwo_order_test.dart` | 酷我集序修正 |
| `test/kuwo_trim_test.dart` | 试听片 / 截断流的识别与裁剪 |
| `test/qtfm_catalog_test.dart` | 蜻蜓里能单测的纯逻辑：rid 编解码、热度换算 |
| `test/bili_test.dart` | WBI 的 64 项混排表与签名结构（钉了公开向量 `ea1db124…`）、`w_rid` 与自算 md5 一致、音轨选档与 flac/durl 回退、`rid` 编解码与三源互不抢单、听书四档过滤与噪音否决、合集摊平顺序、`Resolved.headers` 契约 |
| `test/echo_home_test.dart` | 解析 Next.js flight 里的 `initialData`。样本故意做成真实形态：整页数据塞在 JS 字符串里、引号写成 `\\"`、`initialData` 不是第一个参数 |
| `test/echo_categories_test.dart` | 12 个顶级栏目表 + 子栏目 `nameOf` 反查 |
| `test/remote_catalog_test.dart` | `adoptRemote` 之后 `setBook` 才认这本远程书 |

### 社区音源脚本（LX）

| 文件 | 守的东西 |
| --- | --- |
| `test/lx_script_test.dart` | 脚本表的纯逻辑：头部解析（`@name` / `@version` / `@author` / `@repository` 三选一）、没有 `@name` 的段落不算脚本、`id` 只跟「名字 + 作者」走（升版本不换身份、换作者换身份）、`subtitle` 缺字段就少念、编解码往返；`LxScriptStore` 的容错：坏 JSON 归空表、坏条目单丢、同 id 只留一条、`upsert` 覆盖内容但保留开关、删除与启停 |
| `test/lx_sandbox_test.dart` | 沙箱协议（假引擎，不碰 QuickJS）：能力表透传、档位随 `info.type` 下发、脚本要的 HTTP 经宿主 `LxFetcher` 转成 `request` / `response` 两条消息、脚本没声明支持的档位在**发请求之前**就被拦、脚本报错原文透传、永不回话按 `timeout` 抛、`init` 失败即建沙箱失败、`dispose` 之后再问一律 `closed` |
| `test/lx_sandbox_quickjs_test.dart` | **真引擎**（要 `quickjs_c_bridge.dll`）：起沙箱 → 读到能力表 → 经宿主 HTTP 拿回直链（含 `method` / `form` 实况）；RSA/NoPadding 与 OpenSSL 逐字节一致（limb 手算，QuickJS 没 BigInt）；AES-128 的 ECB(NoPadding) / CBC(PKCS7) 与 OpenSSL 一致；md5 算的是**原文 UTF-8** 的摘要，不是百分号编码串的；JSON 回包的 `body` 已反序列化成对象并另带 `raw`（ikun 那类直接读 `body.code` 的脚本就靠这条活着）；能力白名单保留 `flac24bit` —— preload 的 `SUPPORT_QUALITYS` 曾漏了这一档，导致「24Bit」档在任何 LX 脚本上都取不到 |
| `test/lx_source_test.dart` | `LxSourceHub`：五条链路（wy/tx/kg/kw/mg）的 id / `accepts` / 优先级、`kw` 的 rid 翻成数字 songmid、`mg` 的 rid 只取 contentId 丢掉版权号、能力表反过来决定链路是否上场、档位优先退档（母带全不给才问 flac）、第一条脚本不给第二条接住、脚本起不来报 `network` 并进 2 分钟冷却、删掉脚本链路立刻闭嘴且沙箱被释放、内容改了的脚本重开沙箱（只翻开关不重开）；`probe()` 试跑：能力表立刻可读且随后取链复用同一只沙箱（`built == 1`）、失败原因剥掉 `LxScriptError(init):` 前缀并立刻进冷却、脚本只声明 `git` 时直说「本 App 没有对应平台」 |
| `test/lx_test_script_test.dart` | 脚本试跑（假引擎，不碰 QuickJS）：成功回报直链/档位/耗时、脚本自报 320k 时不照抄请求档、失败只回一行原因不写冷却、`tiersFor` 汇总真声明档位、歌名歌手时长一起交给脚本、坏 rid 不起沙箱；**档位一致性两例**（自报 Master 但内容是 16bit FLAC → `ok == false` 且 `mismatch` 含 Master、`healthOf` 同结论；24bit/96k 45MB 才算 Master 通过并带回 `bytes`） |
| `test/lx_scripts_page_test.dart` | 设置 →「社区音源脚本」页：空态一句「还没有脚本」、就地粘贴导入后列表多一条并带 `v1.2.0 · 本地` 副标题、同 id 再导一次算升级（`raw` 换成新版而不是多一条）、关掉开关后副标题补「已关闭」且落盘、删除后回到空态（`IosSwitch` 是自绘件不是 `Switch`，断言按类型找） |
| `test/lx_script_file_test.dart` | 文件导入的判定层（纯逻辑，不碰磁盘）：后缀白名单（`.js` / `.mjs` / `.txt`，大小写不敏感，无后缀拒收）、空文件与读不出来的拒收、超 512 KB 挡掉并念出体积、**刚好 512 KB 仍收**（上限是闭区间）、没有 `@name` 不进表、两个文件各自记一条、同 id 再导算更新且保留开关、同一批里同一条出现两次只算一条、坏字节（`0xFF 0xFE`）不炸只影响注释、零文件时是空结果 |
| `test/source_priority_test.dart` | 排序里的明示层（`SourceRouter`，手工塞的 `customSpecs`）：默认脚本链路排最前；`setScriptsFirst(false)` 后内置链路跑第一、`lx-*` 沉到最后但仍留在候选里（关掉不等于禁用）；来回拨两次回到原样；三条脚本链路彼此顺序不因降级改变（只被整体挪动） |
| `test/source_priority_page_test.dart` | 设置 →「音源优先级」页：开关拨动同时落到 `state.scriptsFirst` 与 `router.scriptsFirst`（`order().first` 立刻变内置那条）、没有脚本时的空态文案、上下箭头重排 `state.lxScripts` 且行标题的序号跟着换 |
| `test/settings_priority_entry_test.dart` | 这一页的入口在设置目录页「音源」区（自建库 / 链路 / 脚本 / 优先级四行归一张卡）：行尾报当前策略（脚本优先 / 脚本兜底）、点进去有页内标题与「返回设置」键（深层页早先没有自己的标题和键）、拨开关后返回，行尾跟着变（`IosSwitch` 是自绘件，断言按类型找） |
| `test/lx_scripts_page_import_test.dart` | 「从文件导入」整条路（假 `FilePickerPlatform` + 内存里的 `PlatformFile`）：选中两个文件 → 能解析的进表、超大的挡下，且「没导入的」一块把文件名和原因留在页面上；用户取消选择时什么都不发生；导入后就地试跑，行上写出「wy 最高 母带」，脚本起不来时行上直接写「跑不起来：脚本写坏了」而不是留给「最近报错」（假引擎来自 `test/lx_fake_engine.dart`，`LxSourceHub(preload:)` 绕开 assets 真 IO） | 设置 →「社区音源脚本」页：空态一句「还没有脚本」、就地粘贴导入后列表多一条并带 `v1.2.0 · 本地` 副标题、同 id 再导一次算升级（`raw` 换成新版而不是多一条）、关掉开关后副标题补「已关闭」且落盘、删除后回到空态（`IosSwitch` 是自绘件不是 `Switch`，断言按类型找） |

### 播放服务

| 文件 | 守的东西 |
| --- | --- |
| `test/player_service_test.dart` | 大件：`load()` 不被 `play()` 挂起、跳片头在出声前 seek、淡入取消、加载中 pause 不被覆盖、失败降级只把成功源记 ok、`retry()`/`toggle()` 可靠重触发、completed 防重复切集、切书期间旧 `positionStream` 不写给新书、11 秒提示片判定为假源、音乐模式队列只剩一首时 `next()` 用 `musicSeed` 补出目标、原平台链路全挂后跨到别的平台拿同一首（假搜索注入 `crossSource.search`，断 `loadedUri` 已指向 `qq:` 那份） |
| `test/player_regressions_test.dart` | 播放回归：整集下完后解析器全离线也能从本地文件起播、90 秒 128k 的歌不被误判成提示片、完整短歌播完不复读、11 秒占位片仍被拒、缓存里那半截占位片会重取当前曲（联网 / 断网两档）、单集队列 repeat 三档、相邻重复条目按各自实例前进且点后面那条落的正是那一条 |
| `test/player_event_log_test.dart` | 播放事件序列 |
| `test/resume_playback_test.dart` | 断点续播的三段链路；书已在内存库、断点直接落运行时的那条路也要把待播队列对齐到整本回目（冷启动退出再进播放只剩一集的回归） |
| `test/cover_cache_test.dart` | 封面缓存命中 / 失败冷却 / 落盘裁成 512 方图 |
| `test/audio_cache_test.dart` | 边听边缓存：文件名稳定且跨书隔离、半截文件不算命中、`drop` 清干净、预算内不误删；`usage()` 只数整集下完的、清空归零、放旧的孤儿 `.part` 被收走而正在写的那个不动；写权 `claimWriting` / `isBusy` 的互斥（测试用 `useDirectory` 各自隔离缓存目录） |
| `test/downloads_test.dart` | 整本下载：已缓存回目跳过、串行单飞、连续 5 回失败判中止、取消后不再续、与预加载抢写权时登记 `busy` 并留第二轮、字节不够不盖完成章、结束后不调 `trim()` |
| `test/preload_test.dart` | 预加载：0 档不发请求、只下当前回之后的 N 回、到列表末尾停、已缓存跳过、`stop()` 后不再继续、字节不够不盖完成章、解析失败不留半截 |
| `test/cache_page_test.dart` | 我的缓存界面：字节文案、档位文案（0 是「关闭」，单位随内容模式 —— 听书 `N 回` / 音乐 `N 首`，无 ModeScope 时按默认音乐走）、滑块上限与整数档位、**听书模式（ModeScope=book）下标题/值/右端上限全说「回」且语义标签跟着换**、模式切换后同一个滑块就地重建、占用行集数与大小、统计中占位、清空回调与清空中禁用 |
| `test/notif_controls_test.dart` | 通知卡片两侧按钮：没在放书时不给收藏键、空心/实心跟着书架走、模式图标跟档位走、五档密度的图标文件都在且名字与 Dart 侧一致 |
| `test/notif_pause_test.dart` | 外部暂停（通知卡片 / 线控走 `just_audio_background` 的 handler `onPauseCommand`，不经过 `PlayerService.pause`）：开着定时关闭按暂停后界面转暂停且看门狗不把「停在原地」判成僵死重建播放器续播、进度与断点留着；通知里再按播放引擎跟着转成在放并继续回写进度；起播那一帧的 `playing=false` 只当噪声不闪暂停；起播 600ms 窗口之后的暂停立即认账；**装载中（解析卡住那 1–3 秒）按暂停，装载完成也不许自己起播；这张账只吃一轮 —— 接着按下一集照常起播；装载途中改点别的回目，新一轮照常起播（记账带 `_gen` 代号，旧账不跟车）** |
| `test/notif_subtitle_test.dart` | 通知 / 锁屏第二行写谁：音乐写**歌手**（不把歌名印两遍 —— 单集音乐书的 `title` 字段装的就是歌名）、歌手缺失退回平台名（网易云 / QQ 音乐）、有声书照旧写书名（回目名做大标题时它才回答「在听哪一部」）、书名为空给 null 不留一行空白、以及「搜索结果 → 单集专辑 → 通知第二行」整条链 |
| `test/foreign_play_test.dart` | 「没人叫过的起播」要有闸（报障：暂停后播微信语音，语音结束歌声自己响）：平台自己起播（没有任何命令）要当场按回去、界面仍是暂停且计入 `foreignPlayCount`；卡片播放（真机顺序：handler 先回调 `onPlayCommand` 盖章，再让平台起播）照常起播；**暂停 → 中断 → 中断刚结束时的播放命令不认**（日志留一条「系统自动恢复」），窗口过后用户真按播放照常起播；**在放时被打断的续播不能被这道闸误伤**。配套 `test/notif_controls_test.dart` 钉住纯判据 `shouldAcceptPlayCommand`（含窗口边界与「中断前在放」那一侧） |
| `test/volume_panel_test.dart` | 默认收起：只有进度条一条滑杆，没有百分比读数 |

### 状态持久化

| 文件 | 守的东西 |
| --- | --- |
| `test/app_state_persistence_test.dart` | 收藏 / 历史 / 断点 / 主题的读写往返；`meshStatic`（动态背景静止模式）默认关、改后落盘 `set.meshStatic`、冷启动读得回、loadSettings 期间的用户改动不被旧盘盖掉 |
| `test/app_state_notifications_test.dart` | 进度 tick 与结构通知分家：`markProgress` 的位置推进只走 `super.notifyListeners()`，播放 / 歌词订阅者照收；只有时长真变了才发 `structuralChanges` —— 浏览页订阅 `structuralChanges` 之后不再被 5Hz 的进度拖着重建（`markProgress` 里的 `savePlayback` 仍按 10 秒节流） |
| `test/settings_backup_validation_test.dart` | 恢复前逐键校验原始类型（字符串 / 布尔 / 整数各归各位，类型不符记 skipped 且不写盘）；音乐库某行 JSON 结构坏掉时整键拒收、现有收藏原样保留；v1 备份省略 `cover` / `trackCount` 这类可选字段仍能完整恢复 |

### UI 结构性回归

| 文件 | 守的东西 |
| --- | --- |
| `test/contrast_test.dart` | 纸面配色对比度 |
| `test/lyric_replay_test.dart` | 重播 / 拖回开头：`indexAt == -1` 时歌词列表回到首句落点（首句在 5s 与 0s 两种谱面各一例），不再停在上一次的末尾，也不再只剩间奏那三个呼吸点 |
| `test/lyric_manual_follow_test.dart` | 手动翻歌词优先：手动滚动后在首句之前 seek 不会把列表抢回去、跟随恢复时从首句重排；浏览期间改视口高度保留当前偏移，直到跟随恢复 |
| `test/player_sheet_collapse_test.dart` | 播放页收起落点：封面矩形跟着 Shell 退回胶囊，普通态与紧凑态各一档（胶囊 50 高、封面 32 落在 top+9 / left+11.4），量的是动画终点的实际 RenderBox |
| `test/shell_progress_focus_test.dart` | Shell 焦点与重建边界：从搜索进艺术家页后输入框仍持 autofocus（不再被上层多抢一次）；首页只订阅 `structuralChanges`，进度 tick 不重建、收藏这类结构变化立刻反映 |
| `test/app_icons_test.dart` | 角色字形层：`catalogue` ≥120 条且 codePoint 有效、`structural` 10 档互不相同、三张磁贴表的字形都在表内，并扫 `lib/**.dart` 断言没有裸 `Icons.*` / `LucideIcons.*` 调用点 |
| `test/episode_sheet_test.dart` | 抽屉底色与可读性：墨底 + 白字 / 纸底 + 深字都过 4.5:1；浅色主题下抽屉也不许黑字压黑底；整本下载面板只在传入 `DownloadManager` 时出现，进度 / 取消 / 已缓存计数文案正确；行尾角标三态（当前回均衡器 / 已下 / 已听，听过又已下只留「已下」） |
| `test/press_feedback_test.dart` | 交互可见性：`FlatListRow` 按下整行出现底色，松手退回透明 |
| `test/dock_component_test.dart` | 底栏换库 `GlassTabBar.minimizable` 后的四条对外契约（动效归库，不重复测弹簧）：组件真在 + 四格标签都在（选中格有双层 Text 交叉淡入，故用 `findsAtLeastNWidgets(1)`）、点第三格提交 `2`、点搜索圆交回宿主一次、`morph` 推到 1 时行高从 `dockHeight` 60 收到 `kDockCompactDiameter` 50（合并态与播放条同高）；紧凑态是两颗自绘圆（`dock-compact-tab` / `dock-compact-search`）50×50，点选中圆回调展开、点搜索圆回调搜索 |
| `test/tap_pop_test.dart` | 「轻点」也必须有肉眼可见的位移（旧实现快速点击像没动）；系统开了减少动态效果时瞬间到位、没有过冲 |
| `test/segmented_motion_test.dart` | 胶囊停在选中的那一档，换档是滑过去 |
| `test/am_layout_test.dart` | Apple Music 版式纯函数：时间标签 `0:07` / `-3:41` / 跨小时 `1:02:33`、越界夹紧、进度比例为 0、队列标题计数、两档墨色；以及**竖向节奏**（控制区总高必须等于各段之和且 == 313、封面到歌名 30 / 歌名块 46 / `infoToProgress` 8 / `progressToTransport` 19 / `timeRowHeight` 22 / `scrubBlockHeight` 52 / `transportToActions` 40 / `artworkTopLimit` 40 / `handleTop` 7、360×640 上 `controlsTop ≈ 327` 与 MeiloX 331 差 ≤4）；以及**歌词落点** `lyricFocusY`（源码口径 = `topFade + 48dp`：没有控制区锚点 → 视口中点；锚点 500/600 高 → **148**，`bandStart` 410；360×640 实拍 532/273 → **148**；八档高度 240…852 都夹在「不落进顶部淡出、不压进底部渐隐带」之间，放得下就是 148；落点只由锚点决定、入参里没有「收起进度」，且不等于上游 travel 的 305）；以及**渐隐带尾量**（`bandTailAlpha = lyricTailAlpha = 0.2` 时 stops 变 5 段 `[0, 100/600, 410/600, 500/600, 1]`、末端 a == 0.2 且 >0、视口底 a == 0） |
| `test/play_page_plan_test.dart` | 手机端分辨率自适应纯函数（16 例）：360×640 / 320×568 / 393×852 / 400×869 四档的 `side` / `controlsTop` / `controlsScale`、屏越大封面单调不减、`controlsTop + controlsHeight*controlsScale == h`、`progressTop` 跟着 `controlsScale` 收 |
| `test/more_actions_test.dart` | 「…」表的行序与编辑态：三档排序（常用降频 / 低风险升档 / 自定义按盘上 id 在前补缺）、同分保持声明序、脏 id 丢弃、`parse` 回落常用优先；`markMoreSort` / `markMoreOrder` 跨实例读回、同值不通知；七行俱全 + 音源副标 + 睡眠值、`canRun` 挡掉没接线的动作、排序菜单与「调整顺序 → 完成」的回调次序（先顺序后排序方式）；`SongInfoSheet` 空值画「—」，与标题重名的回目 / 与资源 ID 同号的专辑 ID 整行不摆 |
| `test/music_library_page_test.dart` | 音乐库六个二级列表：歌单档逐行给名字与「N 个」并回调选中项、最近播放空态文案、收藏档只收 `wy:` 前缀的歌（有声书收藏不进）、我喜欢点一首把整份列表入队且指针落在点的那首；收藏的专辑从 `library.v1` 读出来、点一行换出带 `mid` 的 `kind:'album'` 歌单；收藏的歌手副标报「别名 · N 首歌曲」、点一行交出 `MusicSearchKind.artist` 行；收藏的歌单点一行开歌单、行尾删除键把它从夹子里抹掉 |
| `test/shelf_music_entries_test.dart` | 音乐模式的库页：六行入口（最近播放 / 我喜欢 / 我的歌单 / 我的收藏 / 收藏的专辑 / 收藏的歌手）都在且歌名不铺在外面、历史有歌时「最近播放」报「N 首」并回调 recent、收藏档回调 favorites、未登录时人气两档给引导文案且点不动 |
| `test/now_playing_test.dart` | 音乐播放页三态：主态有抓手/标题/歌手/星标、动作条三键且整行 0.5、音源胶囊说人话（`kwts:` 走「酷我听书」）、酷我的歌胶囊挂 320k 而非只报源名、点封面或点底部歌词键进歌词（那一态没有传输键；歌词层常挂载，封面态 Opacity 0、点歌词不再空白、`controlsTop` 已交给歌词层）、歌词键双向（再点一次回封面，Opacity 1→0，`closed` 仍 false）、抓手在主态关页而非主态先回主态、更多弹层报音源与「收起播放页」、队列态空列表文案与「即将播放 · N 首」、星标写回 AppState；「封面边长吃 playPlan」三条：400×869 / 360×640 / 393×852 下 `CoverArt` 的 RenderBox 边长 == `AmLayout.playPlan(screen).side`（±0.5，量的是接线不是纯函数）；以及 2026-11-06 新增：底部动作条次序照源码 歌词 → 播放模式 → 待播清单（按三颗图标的 x 坐标比大小）、按下进度条只变粗（`_Scrubber` 轨道 7→12）、松手回 7 且不抛异常、时间行左 12 w500 / 右「-剩余」11 w700；以及 2026-11-07 三条「作用」：读屏能当 slider 拨（`bySemanticsLabel('播放进度')` 有 value/increasedValue/decreasedValue 与 increase/decrease 动作，hint 报时间）、键盘 END 到 3:35 / ← 退 5%、`AmColors` 三档 α 精确到 0.30/0.40、0.60/0.80、0.45/0.62（spring 过冲时夹在 1 以内）；还有「音乐模式的歌词空态不许说『有声书』」（rid 未解析出来时也不能误判成有声书，走『还没拿到这首歌的音源信息』）、「歌词键选中态 = 实心字形 + 提亮」（`lyricsFilled` 在、`lyrics` 不在、选中那颗 `Opacity` 1.0 而其余 `actionRowAlpha`、语义 `isSelected`） |
| `test/tune_sheet_test.dart` | 「音质与换源」那张表：换源区点别的候选回 `TuneSourcePick`（rid 是播放链路认得的那份）、点当前正在放的那首等于什么都不做、音质七档全摆且七档全可点（拿不到也点得动）、窄屏 360dp 下七句标题不折行、勾打在实得档（actual=无损、wanted=320k → 勾「无损音质」）、实际档位低于所选时表下不摆解释、某一家没搜到就明说而不摆空卡 |
| `test/lyric_offset_song_test.dart` | 按曲的歌词校正：只对那一首生效、合计 = 全局 + 本曲、落盘后冷启动读得回、归零不留空条目、夹在 ±3s；「本曲校正」那一行的 ±0.1s / 归零，以及没有曲目时整行不出现 |
| `test/lyric_align_tap_test.dart` | 一键对齐（打点）：`alignLyricOffsetMs` 的口径（点晚了往后推、点早了往前拉、夹 ±3s）；`AppState.alignLyricToCursor` 没有锚点不动、只动本曲（全局 0.5s 时合计 2.9s → 本曲 2.4s、别的歌不受影响）、二次对齐幂等、rid 空着不写；歌词页 `onLine` 上报：唱到第二句报 10s、前奏报 null、换行重报、校正量变了重报平移后的时间 |
| `test/mini_lyric_test.dart` | 播放条第二行的取词与跑马灯：取到词显示当前句、还没起唱留在歌手行、听书 rid 不联网、换歌旧词立刻消失；开播那秒取词失败后 3s 自动补一次；集表时长与真实音轨对不上时第二次放开时长才拿到词；同一首歌时长变了不清掉已取到的词；确认没收录只松一次、不再反复问；歌词行一轮就停在尾巴上、不回位 |
| `test/mini_player_music_test.dart` | 迷你条按模式分叉：音乐模式给「下一首」+ 1.5dp 进度线，听书模式给「下一集」且没有进度线；时长为 0 时也不画 |
| `test/source_rules_page_test.dart` | 「音源链路」面板照实报版本 / 来源 / 条数 / 白名单 / 告警，并把规则源多出来的链路列进表里 |
| `test/player_sheet_test.dart` | 播放页展开/收起的那一条弹簧：阻尼必须是 2√300、不回弹；背景接管 / 内容淡入 / 迷你条淡出三段曲线的分界点；容器矩形与圆角插值；拖拽四档与夹紧；背景取色 hue；浅/深两档底色的取值与「浅色档必须比深色档亮 70 以上」（挡住展开中段黑屏复发）；内容淡入走底色遮罩（`playerContentVeil` = 1−content）、页面从 p=0 就建上且遮罩 alpha≈1（首次材质化落在静止帧）、0.6 时没有 `Opacity` 层；`playerHidesUnderlying`：只有别的全屏层才许 offstage 底层，播放页形变期间（p=0…0.99）必须留着，挡住「展开先空白/黑屏」复发 |
| `test/row_semantics_test.dart` | 标题与副标题读成一整句，尾部控件仍能单独聚焦 |
| `test/responsive_layout_test.dart` | 播放页支持常规、小屏、横屏、2x 字号 —— 320×480 与 640×360 横屏都钉着「不许溢出」（内缩由封面比例推出，再用控制排 256dp 反限；横屏右列按 58% 真实宽度传下去） |
| `test/mini_player_test.dart` | 冷启动书还没进库时，播放条用历史里的标题立起来；整条玻璃只有一条（宽 = 父级给的可用宽度、自己 0 水平内边距，默认高 44dp；放进底栏时传 `height: dockMiniHeight` → 50dp（比导航栏的 60 矮一档），另有一条测试钉住 50 < dockHeight；封面 32 的四角到左端圆心距离 ≤ 半径 − 3dp，别画到玻璃外；胶囊高度认父级紧约束（给 60 就长到 60，探针用法）、松约束（裸放进 `Scaffold.body`）回到名义值 50），字与两颗运输键都落在条内；紧凑进度到 1 时「下一首」整颗退场（`findsNothing`）而播放键还在，退场三条曲线（宽度/透明度/缩放）由 `miniNextVisibility`/`miniNextWidth`/`miniNextScale` 同时归零 |
| `test/marquee_text_test.dart` | 跑马灯（含 2026-11-22 两条歌词行回归：系统字号 1.3 时按放大后的字宽算行程、停稳后尾巴距右缘 8dp；`once` 的 27 字长句 2.1s 内停在尾巴上）：速度 = viewport/13.5、溢出判据含右侧渐隐边、未布局视口不判溢出、一轮滚多远、整轮时长 = 前后各 3 秒 + 行程/速度、放得下时不留 `ShaderMask` 也不留 ticker、放不下时挂遮罩并滚动、卸载后 ticker 干净 |
| `test/deferred_rebuild_test.dart` | 形变期间把 `listenable` 的通知攒住（画面停住）、形变结束补一次且补的是最后一个值、形变中没通知就不白重建、换 `listenable` 时监听跟着换（旧的不再触发） |
| `test/am_transport_test.dart` | 运输键原语：play.fill 包围盒 0.635×0.720 且居中右移 0.045、三角切片不出顶点框、切 playing 只换字形不换控件、命中区 64dp 且一次点击只触发一次、置灰时手势被自挡（点下去不换歌）且 α0.32、下一首先换歌再放 520ms 三连击、上一首镜像版也画得出、点一首歌把整份列表排进队列（否则单集专辑「下一首」直接 return） |
| `test/nav_back_test.dart` | 搜索页自己处理返回键：一次返回关掉一页 |
| `test/search_page_test.dart` | 搜索页迁到 iOS 骨架：62dp 顶栏 pin 住、大标题在滚动流里、整页只有一个 `IosSearchField` |
| `test/search_mode_test.dart` | 空态三个入口跟着内容模式换：音乐是歌手种子词 + 按曲风 12 格，听书是演播者 + 按题材 12 格；点曲风把词写进搜索框；两张磁贴表各 12 项、「粤语」两边同色 |
| `test/music_search_test.dart` | 搜索的两套解析（52 例）。①**换源那条链**：QQ 三档音质（`size128` / `size320` / `sizeflac`）与 `T002R300x300M000` 封面、酷狗三档音源哈希与 `{size}` 封面替换、`searchAll` 按平台顺序拼表且**不跨源去重**、一家抛 `SocketException` 只退空表、空关键词零请求；网易云歌单 `parseNeteasePlaylists` 与 `NeteaseClient.parsePlaylist`（http→https、缺 id 或名字回 null）。②**四个类型的行**：QQ `parseQqPlaylists`（`dissid` 字符串、`song_count`、http→https 封面、挂 `playlist`）与 `parseQqAlbumList`（`T002R300x300M000` 封面、`publishDate` 取年）与 `mergeAlbumRows` 按标题去重、咪咕 `parseMiguSquarePlaylists`（广场树里抠卡片、命中词排前）；网易云 `type=10/100` 两份解析、QQ `parseQqSmartbox`（album / singer）、酷狗 special / album / singer 三种形状、酷我的**单引号 JS 字面量**（`kuwoItems` 跳过字符串内的括号与转义引号、`&nbsp;` 被剥、`FORMATS` 推音质、`DC_TARGETID` 当 rid）、咪咕解析（旧三型 + PC 新口四型：`parseMiguPcSongs` / `parseMiguPcAlbums` / `parseMiguPcArtists` / `parseMiguPcPlaylists`，`contentId` 当 id、`publishDate` 进右侧小字）；`rows()` 多源按 `sources` 顺序拼、一家抛异常只空这一家；酷我 / 咪咕的专辑与歌单行现在都挂 `playlist`（nplserver / albuminfo、MIGUM2.0 / MIGUM3.0） |
| `test/music_search_view_test.dart` | 音乐搜索页版式与交互（22 例，靠 `rowSearcher` 注入假结果，不起网络）：骨架与听书页同构（62dp 顶栏 pin 住、`IosLargeTitle` 在滚动流里、整棵树只有一个 `IosSearchField`、`IosKit.rowHeight == 52`）、四个类型卡 + 听书第五格 + 七家平台药丸**一家都不藏**、空态「热门搜索」摆真榜单（注入 `HotWords(loader:)`：全部面是几家轮转交错、点「网易云」后标题变「网易云热搜」且只剩那一家；loader 回空时退到写死的种子词）、两源同名各一行且副标带来源与音质牌、点药丸只问那一家且旧结果当场清掉、换类型换的是取数接口（「歌单（1）」）、**咪咕行标「仅检索」**且点下去弹一句实话、空结果「没有找到「…」」带「重试」、点行把整份结果排进队列（`queue.length` 数出来）；历史搜索（种子 `search.history.v1`）摆在热门下面且点词回填重搜、回车记词（新的在前、重复只留一条、落盘 15 条上限内）、点「清空」连落盘一起抹掉；结果满一屏时表尾摆「加载更多」，点一次把 limits 从 15 涨到 30 并多问一批 |
| `test/artist_page_test.dart` | 艺术家页（5 例，注入假 `ArtistDetailService`）：头像 / 名字 / 档案行 / 专辑条 / 曲目全照数据渲染；点「播放」整张入队再把当前曲交给主壳（`queue.length` 与 `current.bookId` 对得上）；点专辑卡交出去的是 `kind == 'album'` 的歌单；点「收藏歌手」变「已收藏」并落进 `library.v1`（JSON 里 kind='artist' / source='wy' / id='6452'）；点「加载更多」把下一段接到尾巴上、标题从 2 首变 4 首 |
| `test/album_page_test.dart` | 专辑页（5 例，注入假 `AlbumDetailService`）：封面 / 名称 / 档案行 / 简介 / 曲目全照数据渲染；点「播放」整张入队且指针落 0；点「随机播放」整张入队；点「收藏到音乐库」变「已收藏」并落 `library.v1`（首条 kind='album' / source='wy' / id='1901' / name='Partners 拍档'），再点「刷新」会再取一次数（`loads` 增一）；「下载全部」把整张曲目交给宿主、「收藏到网易云」走账号回调（`asked==[1901]`）并把结果写进 `toastMsg` |
| `test/library_store_test.dart` | 收藏的唯一写入口（4 例）：收藏再取消时一条 JSON 落盘且字段齐全（kind/source/id/name/trackCount）；连续收藏两条新的排最前、取消掉又回到只剩一条；老版本只存 `album.favorites.v1` / `artist.favorites.v1` 的 `src:id` 会被迁进来并写回 `library.v1`，二次加载不重复迁移；按 key 删掉一条、其余不动（删不存在的 key 不炸） |
| `test/book_search_test.dart` | 听书榜与历史（8 例）：`BookHotWords.parseHotWords` 取 `data.topData.word` + `searchData[].word` 并去重保序、非 JSON / 结构不对回空；`BookSearchHistory` 新的在前 / 重复只留一条 / 上限 15、`clear` 抹盘且清空 notifier、`remember` 只推一次通知 |
| `test/play_dismiss_test.dart` | 顶部不放收起箭头、底部四枚键是纯字形无玻璃圆底、小幅下拉回弹不退出；下拉用 `DragStartBehavior.down`，一把甩 300dp 也不丢第一段位移 |
| `test/play_time_label_test.dart` | 时间行右端可点：`-05:00` ↔ `完 23:45`，跨零点写「明 HH:mm」，时长未知不显示负数 |
| `test/play_scrim_test.dart` | 播放页压暗层：背景改成封面色相彩色场（L 0.10–0.32）后，暗封 0.06/0.10/0.44、白封 0.20/…/0.64、顶部恒 ≤ 0.25 —— 白字压任何封面都读得出 |
| `test/skin_controller_test.dart` | 皮肤开关的默认值、落盘、同值不通知（滑杆每帧回调）、reset 清键；字间距是绝对值 sp 且夹在 0–1.4、旧倍率落盘（1.0 / 1.25）折算成 0.7 / 0.875；外加几何不变量：`dockHeight == 60`、胶囊高是圆角两倍 |
| `test/glass_consistency_test.dart` | 底栏与迷你条必须是同一种玻璃：壳里只有**一颗** `GlassContainer`，`blur / blurWeight / saturation / frost / frostOpacity / frostClamp / frostWeight / thickness / refractiveIndex / lensModel / chromaticAberration / lightIntensity / fresnelStrength / edgeAbsorption / rimShade / rimLight / glassColor / bodyMode / shadow` 逐项断言（基线＝库 iOS 27 预设 + 四件光学成分全开）；flat 时只剩 `FlatNavSurface`、一颗玻璃都不许有；`FlatNavSurface` 另有一例在纯红底上量像素（中心必须接近白，红的就说明厚底子没被画出来 —— gradient 吃掉 color 的老坑，m03599「回缩时闪一帧白色透明」）；底栏的 `GlassTabBar.settings` 与迷你条的 `GlassContainer.settings` 必须同一档 —— 谁再往一边手写薄 α 立刻红 |
| `test/dock_tint_test.dart` | 底栏选中块恒为中性：浅黑 α0.10 / 深白 α0.10（`0x1A000000` / `0x1AFFFFFF`，8 位量化后 α 允许 ±0.005）、R=G=B 不带色相、`dockIndicatorColor` 按主题取值、`kDockTintFade` = 600ms、`kDockItemInset` = 4、`dockItemWidth` / `dockIndicatorRect` 的边界（小数 index 落在格内、不越出胶囊） |
| `test/dock_compact_test.dart` | 底栏两态的纯函数：药丸 320↔44、高 60↔44、中途 182/52 与越界夹住；`dockIndicatorAlpha` 1→0.25→0 与 `dockTabAlpha` 1→0.325→0 的归零点；`dockTabScale` 缩到 0.82 地板；`dockLateIconScale` 前段恒 1 且 `28×0.82×late(1) == 22`；`dockTabRect` p=0 四等分、p=1 全落在 44 圆内；`dockTabCenter` p=0 = 等分中心 / p=1 = 半宽；`dockPosIntent` 只按位置判：停在顶部（含回弹到负数一侧）展开、离顶部 ≥24 才并成一行、中间 2–24 是不动区保持现状、往上滑但没回顶不展开、`min ≠ 0` 的内嵌列表同样按距顶部算；紧凑圆外径 = 迷你条高（`kDockCompactDiameter == 50`，合并态与播放条同高）；`dockCompactMiniBounds` 58 / 58（左右对称，各留 8dp）还放得下一根正常胶囊 |
| `test/dither_noise_test.dart` | 1/255 dither：`128±1` 灰噪的 RGB 三相相等（只抖亮度不染色）、alpha 满、127 与 129 两侧都出现、同种子逐字节可复现 |
| `test/album_texture_test.dart` | 32×32 色浆：中灰在对比 / 饱和两步是不动点、只剩亮度 0.75（128→96）；红色通道被放大到 >200 且红绿差 >150；纯白落 161；输出边长就是 `size`、alpha 恒 255；`flatGray` 不跑管线直接给 0xFF808080；MIRROR 采样 `sampleArgb(u)` 与 `sampleArgb(-u)` 差 ≤2；非法尺寸抛 `ArgumentError` |
| `test/bhp_mesh_test.dart` | BHP 网格求解：六组预设尺寸与四角贴 (-1,-1)..(1,1)、`subdivision: 4` 出 16×16 顶点 / 1350 索引、细分被钳到 4…`kMeshSubdivision == 50`（源码口径）与 `kMeshFlowSpeed 0.25` / `kMeshBrightness 1.25` 锁死..50、三角形绕向不为负（缝上有零面积三角形，源码同样如此，渲染无害）、`pickPreset` 同 seed 可复现且两成走程序化生成、控制点边界不动而内点 ≤60° |
| `test/meilo_accent_test.dart` | 强调色管线：默认色是主题墨色（浅黑 / 深白，2026-11-03 起不再用上游系统红）、用户没选色时不校正、任意种子（含亮黄 / 深蓝 / 灰阶 / 青色 × 浅深 10 组）都 ≥4.5:1、灰阶压成中性、黑字白字按 0.179 亮度翻、容器色 α0.26 / 0.16 |
| `test/sleep_sheet_test.dart` | 点哪一档定哪一档；自定义敲数字超范围夹到 5–180 |
| `test/shelf_tabs_test.dart` | 书库两个子档；收藏在「运行时库被清空」后仍按收藏快照画出书名与回数（不再靠首页缓存与一天的历史兜） |
| `test/fav_store_test.dart` | 收藏快照（`lib/fav_store.dart`）：点星时把书目拍成快照并还原出源站 id、一位 id 不越界切前缀、坏行跳过好行照收；`AppState` 侧收藏落盘 `fav.books.meta` / 取消即清键、冷启动后库里没这本书也能拿到书名与回数、老收藏只有 id 时不崩也不凭空造书、列表按收藏时间倒序且没快照的垫后、加载期间点过的 ❤️ 不被盘上旧快照盖掉 |
| `test/settings_shell_test.dart` | 主题行展示当前状态，点整行能轮换主题；无障碍；「下载与缓存」入口报「预加载 N 首 · 占用」（默认为音乐模式）、进板块拖到 4 档后摘要跟着变、返回键退一层；另有听书模式一条：目录行与滑块全说「回」，且行下不再出现「提前下到本地」说明 |
| `test/settings_features_test.dart` | 设置里那几项功能真的活着：歌词字号写盘 / 读回 / 越界夹到滑杆两端、盘上脏值回落标准档、歌词对齐与字体写盘读回（默认值、脏值 `justify`/`comic-sans` 回落、重复设同档不通知）、清空历史只清列表且空时不通知、数据与存储三张卡都在且空历史时清空置灰 |
| `test/lyric_settings_test.dart` | 歌词显示表四行齐全；字号滑杆落在 18–40 sp 且写回系数、高亮滑杆步进 0.1（点右端到 2.0）；`lyricFontSizeOf` / `lyricScaleForFontSize` 往返；`LyricFont.device` 的 id/label/family；`lyricGlowPosition` 以行首为锚点 |
| `test/settings_align_test.dart` | 对齐契约：图标方片 34dp / 字形 19 / 12% 底色（弹层用），裸字形行 26dp 盒 + 22dp 字形且色 `== MeiloSkin.text(dark)` 不压透明（旧的 0.30/0.42 让整列像禁用态），行文字从 62 / 54dp 起排，发丝线宽度 = 卡宽 − 两侧内距（Column 居中会把线宽塌成 0 那个坑） |
| `test/ios_list_test.dart` | 容器两态只差一层皮：`IosPlainList` 里一个 `DecoratedBox` 都没有（行直接坐在背景上）、分隔线从列表左缘起且宽度 = 列表宽；`IosGroupedCard` 仍铺 `MeiloSkin.card`、线仍内缩 `IosKit.dividerInset` |
| `test/settings_list_test.dart` | 设置栈是列表不是卡：目录页 / 二级页 / 外观页 / 缓存与数据的五个独立段落里 `IosGroupedCard` 一律 `findsNothing`、`IosPlainList` 在场；行文字左缘仍是 54（换容器不改行内几何）；返回目录后依旧无卡 |
| `test/browse_interaction_test.dart` | 浏览动线 |
| `test/all_books_test.dart` | 「查看全部」的落点是全部书目，不是收藏夹 |
| `test/home_feed_gate_test.dart` | `minRankEpisodes` 门槛：单集专辑不进榜单 |
| `test/home_rank_test.dart` | 首页榜单排序；源站分隔符（`&` / `＆` / `_`）在数据入口清成顿号 |
| `test/widget_test.dart` | App 能起来 |

## 性能台（不属于测试）

`tools/bench/` 下五个计时台跑真网络，用来对比改性能前后的数字，**不进 CI**：

| 文件 | 作用 |
| --- | --- |
| `tools/bench/bench_source.dart` | 冷解析 / 命中缓存 / 逐条链路 / 字节探测的耗时分开打 |
| `tools/bench/bench_kuwo.dart` | 酷我端到端：搜索 -> 集表 -> 直链 |
| `tools/bench/bench_tingshu.dart` | 酷我听书端到端三跳 |
| `tools/bench/bench_tingshu_ids.dart` | 听书站搜索给的 albumId 能否直接被 albuminfo 整本取到 |
| `tools/bench/bench_album_rows.dart` | 打印「第几行 -> 印的集数 / 回目 / rid」，核对错位 |

```bash
/d/flutter_sdk/bin/flutter.bat test tools/bench/bench_source.dart -r expanded
dart run tools/bench/bench_album_rows.dart
```
