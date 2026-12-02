# gt_music（极听听书）

无广告听书播放器，也能听歌 —— 整站按音乐 App 走，听书内容收在搜索页的「听书」胶囊里。Flutter / Android，
液态玻璃界面 + 封面取色氛围，多音源竞速换源，还可选接上自家 NAS 上的 Subsonic / Navidrome 曲库。

听音乐面取自网易云公开 web 接口（每日推荐 / 推荐歌单 / 榜单 / 歌单详情，不登录不签名），
听书面仍是五个公开听书源；两套内容共用同一条 `wy:` / rid 播放链路与同一份界面令牌。
想按自己的账号听，可以在设置里登录网易云 / QQ 音乐 / 喜马拉雅（走各家自己的网页登录，
密码不进本 App），登录后首页就换成账号口径的推荐。

当前版本 **1.0.0+46**（设置页显示 1.0.0 (46)），包名 `com.yg.gt_listen`（桌面显示名已改为 **gt_music**，包名与通知通道 id 保持不变，老设置和平滑升级都不受影响）。

## 快速开始

```bash
flutter pub get
flutter test              # 188 个测试文件 / 1736 个用例，全绿
flutter analyze
bash tools/build_apk.sh   # 唯一打包入口，产物固定落 dist/
```

本机 Flutter 有两条可用路径：`/d/develop/flutter/bin/flutter.bat`（`tools/build_apk.sh` 的
默认值）与 `/d/flutter_sdk/bin/flutter.bat`。都不在 PATH 里，脚本内已用 `FLUTTER` 变量兜住。

## 文档

完整文档在 [`docs/`](docs/README.md)，按需要挑一篇：

| 文档 | 什么时候看 |
| --- | --- |
| [架构](docs/architecture.md) | 想弄清模块边界、一次点击的完整链路 |
| [音源](docs/audio-sources.md) | 换源、加源、源站接口变了 |
| [下载与缓存](docs/downloads.md) | 缓存分几层、整本下载怎么排队 |
| [换源](docs/failover.md) | 「换源试试」怎么挑候选、为什么不让它自动换 |
| [自建库](docs/subsonic.md) | 把自家 NAS 的 Navidrome 接进来 |
| [界面设计](docs/ui-design.md) | 改 UI、动配色、碰玻璃 |
| [MeiloX 换皮](docs/meilox-skin.md) | 皮肤 token 从哪来、哪些是照源码抄的 |
| [MeiloX 源码规格](docs/meilox-src/) | 逐屏对照 Kotlin 源码的数值表（底栏 / 播放页 / 首页 / 书库 / 主题设置） |
| [同类播放器横评](docs/player-survey.md) | 五个参照 App 的实拍与取舍 |
| [Android 超级岛](docs/android-island.md) | 通知不上岛、排查上岛条件 |
| [构建发布](docs/build-release.md) | 打包、签名、装机 |
| [内容模式（历史）](docs/app-modes.md) | 模式开关已下线；听书入口在搜索页「听书」胶囊 |
| [账号与推荐](docs/accounts.md) | 四平台网页登录、cookie 判定、各家登录页的 UA 坑 |
| [测试](docs/testing.md) | 188 个测试文件各守什么 |
| [离线书目管线](docs/data-pipeline.md) | 数据勘察脚本（不参与发版） |
| [脚本索引](tools/README.md) | `tools/` 里几十个脚本哪个是主线 |

## 目录

```
lib/            App 源码（163 个 dart）
  ui/           六个页面 + 交互原语
  core/         设计 token（字号 / 颜色 / 主题）+ 玻璃配方与叠色层
android/       Android 壳、超级岛、签名配置
test/          188 个测试文件
tools/         构建、发布、数据脚本
  bench/       性能台
  data/        数据快照
  archive/     历史一次性探针（不再维护）
docs/          文档；screenshots/ 是正式截图，history/ 是归档
third_party/   两个本地补丁包：audio_service（通知分类，见「超级岛」）、
               just_audio_background（通知卡片按钮）
dist/          构建产物，不入库
.rev/          逆向勘察现场，原地不动、仅忽略
```

## 架构地图

| 文件 | 职责 |
| --- | --- |
| `lib/main.dart` | `Shell` 四 Tab（首页 / 发现 / 书库或音乐库 / 设置）、底栏（库的 `GlassTabBar.bottom`，含 60dp 搜索圆钮）、迷你播放条、返回键分发 |
| `lib/app_mode.dart` | 内容模式已收口音乐：`AppMode` / `ModeScope` 保留兼容（默认 music），启动把落盘的 `book` 就地改回；听书内容走搜索页「听书」胶囊 |
| `lib/music_feed.dart` | 音乐内容源：三平台统一口径（`musicClientFor` 取客户端），缓存按「平台 \| 账号」分槽；网易云四接口 + QQ 榜单/歌单 + 酷狗榜单/歌单 |
| `lib/music_platform.dart` | 三平台登记表：`MusicPlatform`（id / rid 前缀 / 文案）+ `MusicSources`（开关与顺序的容错、`chipLabel` 三态） |
| `lib/music_quality.dart` | 音质档位：`MusicQuality` 七档闭集（母带 / Hi-Res / 24Bit / 全景声 / 无损 / 320k / 128k）+ **按平台**的档位表与降级阶梯（`byPlatform` / `ladderFor`：网易云有母带与全景声、酷狗有 24Bit 与 Hi-Res、QQ 只到无损；全景声只在自己被选中时才试，不当退档候选）；`MusicQualityPrefs` 落盘 `set.musicQuality`，只写与默认不同的项 |
| `lib/music_qq.dart` | QQ 音乐：榜单索引 / 榜单歌曲 / 歌单广场 + `qqRid` 身份编解码；匿名没有 vkey，播放桥按「歌名 + 歌手」去酷我搜同一首再走签名链（链路 `qq-kuwo`） |
| `lib/music_kugou.dart` | 酷狗：榜单 / 精选歌单 / 歌单歌曲 + 封面 `{size}` 换 240；`kg:<hash>` 走官方匿名直链（链路 `kugou-direct`），128k 之外的档靠 playInfo 的 `extra` 换 hash 走 `trackercdn`（最高 24Bit/Hi-Res），拿不到就逐档下退 |
| `lib/music_book.dart` | 歌 → 书：`musicBook` / `musicBookOfRemote`（rid 归一化 + 老记录按「歌名+歌手」回搜补 rid）+ `isMusicBook` |
| `lib/queue.dart` | 待播清单：顺序 / 随机 / 三档循环、跨书跳转、与听书页三档模式互相同步 |
| `lib/track_group.dart` | 曲目级聚合：同名的多个平台副本算一首，按链路可用性 + 音质挑一个，全挂才抛 |
| `lib/cross_source.dart` | 跨平台换源：内置链路全撞完之后，按「档位在外层、平台在内层」去别的平台找同一首（同名 + 20 秒容差、预算 8 请求 / 12 秒）；链路只许给被指定的那一档（`SourceSpec.fetchExact`），拿回的直链仍缓存成原 rid |
| `lib/core/am_layout.dart` | Apple Music 版式令牌与纯函数（时间标签、进度比例、队列标题；运输行 84dp、字形 44dp 装 64dp 命中区） |
| `lib/ui/am_transport.dart` | 运输键三件套：自绘 play/pause 形变（300ms，0–60ms 缩到 0.3 再弹回）、上/下一首三连击（13 帧采样、520ms）、按下 40ms 白色 α0.10 洗色 + 置灰 α0.32 |
| `lib/song_queue.dart` | 点一首歌就把整份列表排进队列，让「下一首」由队列接管（单曲队列会让它直接 return） |
| `lib/ui/now_playing.dart` | 音乐模式的播放页：主态 / 歌词 / 队列三态原地切换，顶部一根 58×4 抓手当收起键 |
| `lib/ui/am_chrome.dart` | 播放页零件：抓手、歌名行（星标 + 更多圆钮）、歌词态小封面行、时间行中间的音源胶囊 |
| `lib/ui/now_playing_backdrop.dart` | 播放页背景：封面高斯模糊 45 + 明暗分离 + 三段遮罩 |
| `lib/ui/source_rules_page.dart` | 设置 →「音源链路」：规则源版本 / 白名单 + 每条链路此刻的可用性与冷却 |
| `lib/ui/lx_scripts_page.dart` | 设置 → 音源 →「社区音源脚本」：导入（选文件 / 剪贴板 / 就地粘贴）、开关、删除；导入成功就地试跑，把「它能给到哪一档」和「这条脚本为什么没生效」「这个文件为什么没进来」都写在行上 |
| `lib/ui/source_priority_page.dart` | 设置 → 音源 →「音源优先级」：一个开关决定社区脚本先跑还是沉到兜底，脚本之间按列表顺序（上下箭头直接重排），下面是此刻顺序与依据（只读） |
| `lib/ui/player_sheet.dart` | 播放页展开 / 收起：迷你条胶囊 → 全屏的锚点弹簧（stiffness 300 / ζ=1），容器矩形、圆角、背景接管与内容淡入的纯函数都在这里 |
| `lib/ui/music_playlist.dart` | 歌单详情页：封面 + 播放全部 + 曲目行，点行经 `neteaseBook` 走同一条播放链路 |
| `lib/core/net_image.dart` | 网络图片请求头：网易云图床按 UA 拦人，不带浏览器 UA 一律 403 |
| `lib/core/nav_glass_shell.dart` | 底栏 / 搜索圆钮 / 迷你播放条共用的玻璃壳：非 flat 分支里只有一颗 `GlassContainer`，容器色 / 内阴影 / 边高光 / 投影全在 `LiquidGlassSettings` 字段里；形变 320ms 里降为 flat 单层（`FlatNavSurface`），落回两端再挂回 premium |
| `lib/core/liquid_glass.dart` | 玻璃配方：`navGlass`（照 MeiloX `GlassSurface` 的折射档参数）与 `solidGlass`（实心降级）；`kGlassHiTrans` 是运行期开关（设置 → 外观与界面 →「导航栏玻璃」），不能缓存进 const |
| `lib/core/meilo_skin.dart` | 皮肤的唯一数值来源：颜色 / 圆角 / 间距 / 字号 / 底栏与播放页几何 / 动效时长，页面里不再写字面量、也不自造颜色（`SurfaceTone` / `SurfaceChip` 同样从这里取色，旧暖纸 `#FCFAF7` 已废） |
| `lib/core/skin_controller.dart` | 皮肤开关：动态主题、全局配色主题、强调色、界面字间距、固定底栏、液态玻璃（持久化 `skin.*`） |
| `lib/core/theme_preset.dart` | 全局配色主题候选（墨白 / 海蓝 / 青碧 / 森绿 / 暖沙 / 暮橙 / 樱粉 / 紫罗兰）+ 主题风格（纯色 / 渐变）+ 播放页背景（封面取色 / 封面渐变 / 纯色 / 渐变）；只存种子色，面颜色由 `MeiloSkin.surfacesOf` 按色相低彩度派生 |
| `lib/core/meilo_type.dart` | 字体与字阶：SF Pro 四档字重 + MeiloX 的 12 档字号/行高/字重，字间距按绝对值 sp 传 |
| `lib/core/meilo_accent.dart` | 强调色管线：HCT 校正到 ≥4.5:1、按亮度翻黑字白字、容器色 α0.26/0.16、封面取色两级派生 |
| `lib/ui/appearance.dart` | 「外观与界面」：iOS 分组卡 + 一组自绘控件（IosListRow / IosSwitch / IosSlider / IosSegmented / IosPopUpButton） |
| `lib/ui/home.dart` | 首页：大标题 + 问候 + MeiloX 版式主推卡（240×300 竖卡带倒影）+ 横滑方卡板块；音乐板块按「推荐来源」顺序逐平台出，药丸里勾选与排序 |
| `lib/ui/appearance.dart` | 「外观与界面」设置页：五项开关 + 恢复默认 |
| `lib/ui/ios/kit.dart` | iOS 控件库：分组卡 / 列表行 / 开关 / 滑块 / 分段 / 弹出选择 + 三个取数口，Apple Music 那套版式的唯一来源 |
| `lib/ui/ios/nav.dart` | 折叠顶栏（62dp / 56dp 折叠距离）+ 大标题，搜索页与全部书目共用 |
| `lib/ui/ios/category_grid.dart` | 搜索页「按题材」的两列渐变色块：12 个源站顶级栏目各一组渐变（照 MeiloX `SearchCategoryCard`：ratio 1.55、圆角 14、-8° 白色 α0.22 大图标） |
| `lib/ui/ios/app_icons.dart` | 角色字形层：`AppIcons` 127 个角色常量（全站只从这里取字形）+ `structural` 骨架 10 档 + `catalogue` 枚举表；`test/app_icons_test.dart` 锁「无裸 `Icons.*`」 |
| `lib/core/motion.dart` | 动效 token：五个时长 + 四条曲线 + 减动态判定，改节奏只动这一处 |
| `lib/core/lyric_style.dart` | 歌词排版偏好：`LyricAlign`（居中 / 靠左）+ `LyricFont`（默认 / 衬线 / 等宽），字符串 id 落盘，脏值回落默认档 |
| `lib/core/app_colors.dart` | 只剩三个语义色：`warn` / `warnInk`（链路告警琥珀）/ `danger`；品牌红与纸面墨色一族已并入 `MeiloSkin` + `iosAccent` |
| `lib/models.dart` | `BookAudio` / `Episode` / `CoverPalette` / `HistoryEntry`；含倒传专辑摆正 `_normalizeOrder` |
| `lib/remote_catalog.dart` | 远程目录：回声 ECMS 搜索 + 整本集表、`adoptRemote` |
| `lib/echo_home.dart` | 抓 `m.mekui.com` 首页 flight 里的 `initialData`：栏目树 + 区块书目 |
| `lib/echo_categories.dart` | classid → 栏目名反查 |
| `lib/home_feed.dart` | 发现页数据装配：栏目名当检索词、质量闸门过滤、榜单排序 |
| `lib/kuwo_catalog.dart` | 酷我 `search.kuwo.cn` + 酷我听书 `tingshu.kuwo.cn`（自带宽松单引号 JSON 解码） |
| `lib/qtfm_catalog.dart` | 蜻蜓 FM `webapi.qtfm.cn`（搜索 / 专辑 / 分页集表 / m4a 直链） |
| `lib/bili_catalog.dart` | 哔哩哔哩 `api.bilibili.com`：听书片过滤、合集摊平成回目 |
| `lib/mekui.dart` | 回声直链：`bookId:movieId` → MD5 签名 |
| `lib/bili.dart` | 哔哩哔哩直链：WBI 签名 + 游客 `buvid` 预热，取 DASH 音轨 |
| `lib/kuwo.dart` | 酷我直链：数字 rid → 带时效签名临时链（约 20 分钟） |
| `lib/source.dart` | `SourceRouter`：排序五层 = 明示优先级 → 有实测的在前 → 可用性（Laplace 平滑）→ 延迟 → 种子；18 分钟直链缓存，风控/网络失败不进分母；`setScriptsFirst` 只翻转 `lx-*` 那三条的位置 |
| `lib/source_rules.dart` | 声明式音源规则：`assets/sources/rules.json` 读成链路追加进调度器（支持远程下发，三道闸） |
| `lib/lx_script.dart` | 洛雪（lx-music）脚本的头部解析（`@name` / `@version` / `@author` …）与身份：`id = md5(name + author)`，改注释不换身份 |
| `lib/lx_script_store.dart` | 脚本表落盘 `set.lxScripts`（一条 JSON 数组）：坏数据不炸、同 id 再导算升级且保留开关 |
| `lib/lx_script_file.dart` | 文件导入的判定层（纯逻辑）：后缀白名单、512 KB 上限（挡混淆包，它会弄死 QuickJS 进程）、解析不出 `@name` 的拒收理由，以及并表后新增 / 更新 / 跳过三张名单 |
| `lib/lx_sandbox.dart` | 一条脚本一个 QuickJS 沙箱：preload 2.0.0 契约、字符串消息桥、脚本联网只能经宿主 `LxFetcher`、单次取链 6 秒、封禁 `eval` / `Function` |
| `lib/lx_source.dart` | `LxSourceHub`：脚本能力表 → 三条链路（`lx-wy` / `lx-tx` / `lx-kg`），档位优先退档，初始化失败冷却 2 分钟；`probe()` 起一次沙箱把能力表读出来（导入即试跑用），成功的那只留着复用；id 前缀来自 `kLxSpecPrefix`，调度器靠它认出这三条好翻转优先级 |
| `assets/lx/lx-preload.js` | LX `userApi` 2.0.0 的 Dart 侧实现（993 行）：`lx.request` / `lx.utils`（md5、AES、16 位 limb 手算的 RSA —— 这份 QuickJS 没开 bignum） |
| `lib/subsonic.dart` | 自建库（Subsonic v1.16.1 / Navidrome）：md5 签名、地址归一、专辑 → 书目映射、`stream` 直链 |
| `lib/music_netease.dart` | 听歌链路：网易云搜歌（旧版 web 接口）+ 封面 + ikun 换链（`master` 母带与 `atmos` 全景声都拿得到，回报按回包 `quality` 字段如实写）+ 歌词（`lyric/v1` 带 `yv/ytv`：有 yrc 逐字、否则整行），`wy:` 前缀 rid，一首歌 = 单集专辑 |
| `lib/music_lyrics.dart` | LRC 解析：多时间戳、`[offset:]`、内联标记清洗、二分定位当前行、译文 80ms 配对；`parseYrc` 逐字行 + `glyphsOf` 字级均分 |
| `lib/lyric_fallback.dart` | 歌词兜底：网易云没收录就换链（中文先酷狗后 lrclib，拉丁反之），只收 `syncedLyrics`；候选按时长差筛同曲异版；连不上说「没取到」、都没收录说「暂无歌词」 |
| `lib/ui/lyrics_view.dart` | `LyricsPane`：按 rid 取词（听书 rid 不联网，直接「暂无歌词」）、整屏滚动、当前行 28sp（可乘 0.9/1.0/1.15/1.3 档）、对齐与字体由 `LyricAlign`/`LyricFont` 决定、远处行更淡更虚、每行跟一行译文，逐字行 `Ticker` 外推 320ms 扫光、整行 LRC 的伪逐字按本曲语速铺满 |
| `lib/player.dart` | `just_audio` 引擎：换集代号防串集、假源自动换源并回原进度、边听边缓存、通知三行（本回 / 书名 / 主播）、卡片两侧按钮接线 |
| `lib/failover.dart` | 跨源换源：候选打分（时长 / 回号 / 标题）、同源只留最像、预算 8 请求 / 10 秒 |
| `lib/notif_controls.dart` | 通知卡片两侧按钮：收藏（空心/实心跟着书架走）、播放模式（图标跟档位走） |
| `lib/audio_cache.dart` | 边听边缓存：`bookId+rid` → 本地文件，写满才算命中，超出预算按最旧淘汰；`usage()` 数占用、`clear()` 连孤儿 `.part` 一起清 |
| `lib/preload.dart` | 预加载：播一集就把其后 0–5 回串行下成整集缓存，换集 / 换书 / 关档即作废 |
| `lib/downloads.dart` | 整本下载：串行队列、已缓存回目跳过、与预加载抢写权时让路 |
| `lib/ui/cache_page.dart` | 「我的缓存」界面件：预加载横轴滑块（0–5 档）+ 占用与清空 |
| `lib/state.dart` | `AppState`：收藏 / 历史 / 断点 / 倍速 / 睡眠定时，持久化到 `SharedPreferences` |
| `lib/palette.dart` | 封面取色，生成氛围底色与强调色 |
| `lib/pinyin_search.dart` | 拼音 / 首字母检索 |
| `lib/ui/` | `discover`（推荐流）、`shelf`、`play`、`search`、`settings`（含我的缓存）、`all_books` 与交互原语 |

## 音源调度

15 条公开链路各自计权重，一条挂了不影响其它条（配过自建库则多一条）：

- **回声听书** 2 条：`mekui.signed`（`m.mekui.com`）、`mekui.mirror`（`m.shuyinfm.com`），
  整段母带，跳过字节探测。
- **酷我畅听** 7 条：`kuwo.car` / `.car.320` / `.car.aac` / `.car.flac` / `.anti.mp3` /
  `.anti.aac` / `.mobile`。四档码率实测拿到同一份母带 —— 冗余价值在签名出口而非音质。
- **蜻蜓 FM** 1 条：`qtfm.m4a`，匿名取 `audioUrl`，302 到 `vohwod-sign.qtfm.cn` 的 m4a
  （约 24 kbps，音质不如前两源，胜在接口最稳、评书库可观）。
- **哔哩哔哩** 1 条：`bili.playurl`，WBI 签名打 `x/player/wbi/playurl`，取 DASH 音轨里
  带宽最大的一条（192K / 132K 优于 64K）。`*.bilivideo.com` 的地址绑申请时的身份，
  所以 `Resolved` 多了 `headers` 通道，`Referer` 与桌面 UA 一路透给 `just_audio`。
- **七八听书** 1 条：`t78.play`，`ting78.com/play` 页面直接给 xmcdn 的 m4a（48K AAC）；
  搜索走随包书目索引（站内 `search.php` 有图片验证码）。见 [docs/audio-sources.md](docs/audio-sources.md)。
- **网易云音乐** 1 条：`wy.ikun`，ikun 换链 API 按 flac→320k→128k 降级取直链。它不在
  默认清单里，由 `neteaseSourceSpec()` 作为 `extraSpecs` 注入；只接 `wy:` 前缀的 rid，
  一首歌就是一张单集专辑。见 [docs/audio-sources.md](docs/audio-sources.md)。
- **酷狗** 1 条：`kugou-direct`，`getSongInfo.php?cmd=playInfo` 匿名就给 `sharefs.kugou.com`
  的 mp3，所以 rid 只装 `kg:<hash>`。也是 `kugouSourceSpec()` 注入。
- **QQ 音乐** 1 条：`qq-kuwo`。QQ 匿名拿不到 vkey（`purl` 空），所以按「歌名 + 歌手」去酷我
  搜同一首再走签名链；名字就叫「酷我代播」，不假装是官方直链。见
  [docs/audio-sources.md](docs/audio-sources.md)。
- **自建库** 1 条（可选，`subsonic`）：自家 NAS 上的 Subsonic / Navidrome。直链是
  `stream.view` 加协议签名，不发请求就能拼出来；只在设置里配过之后才进清单，见
  [docs/subsonic.md](docs/subsonic.md)。

排序用 `(成功 + 1) / (成功 + 失败 + 2)`，按 id 持久化实测统计。两条拦截线挡「假源」：
直链字节 < 1.5 MB、或播放时长 < 120 秒，一律判为提示片并自动换下一条链路。

但失败要分性质：`SourceErrorKind` 把失败分五类，只有解析失败、无效直链、版权受限进分母；
风控（412 / 403 / 429）与网络抖动只更新 `lastError`。被限流的链路并不是坏了，
把它排到队尾等于让最脆的源长期霸占尾部，权重就没意义了。被挡回来的链路还会进
冷却（风控 60 秒 / 网络 20 秒，有 `Retry-After` 就听源站的，上限 15 分钟），
冷却只挂在解析链路上 —— 目录搜索走各自 client，不读这套统计。

要加一条「打接口、从 JSON 里抠直链」的源，不必改 Dart：往
`assets/sources/rules.json` 里写一条声明式规则（模板、取值路径、可选的正则拦截与请求头），
`lib/source_rules.dart` 会把它变成 `SourceSpec` 追加到默认 11 条与可选的自建库之后，
一起排队、一起记账。规则文件缺失、条目写坏都不拦启动，只记一条 `debugPrint`。
规则还能远程下发（`--dart-define=SRC_RULES_URL=…`，带版本单调与域名白名单两道闸）。
字段表与下发规则见 [docs/audio-sources.md](docs/audio-sources.md)。

还有一条路留给用户：洛雪（lx-music）格式的**社区脚本**在 QuickJS 沙箱里跑
（`flutter_js`，preload 是 `userApi` 2.0.0 契约），按平台聚成 `lx-wy` / `lx-tx` / `lx-kg`
三条链路。脚本走的是它作者那套签名，GT 硬编码链路里没有的接口和档（比如酷狗的蝰蛇母带）
它可能拿得到 —— 取决于脚本本身。但报的档只能按「请求成功的那一档」说：
契约回显的是请求档，脚本内部偷偷降档识别不出来。
围栏、能力表与三条已知局限见 [docs/audio-sources.md](docs/audio-sources.md) 的「社区脚本：LX 音源」。

## 三条不能破的约定

1. **液态玻璃只出现在迷你播放条和底部导航栏**。其余容器一律不透明纸面 —— 玻璃的对比度
   取决于用户滚到哪一行，测试锁不住；纸面的对比度是常量。
2. **解析失败如实抛 `SourceException`，绝不返回假地址**。假地址会变成 404 流、时长恒 0、
   进度条不动，比直接报错难查得多。
3. **App 不内置书目**。`AppState.metas` 恒空，每本书都是运行时 `adoptRemote` 进的库。

理由与实测数据分别在 [界面设计](docs/ui-design.md) 与 [音源](docs/audio-sources.md)。

## 数据

`assets/audio_db.json` 收录 15 部书 / 2900 回（含离线预计算调色板），但它**不随包**：
`pubspec.yaml` 的 `assets:` 只声明了 `assets/sources/`（音源规则）与 `assets/lx/`（社区脚本的 preload），
没有把它打进去；
`lib/state.dart:593` 的注释写明「不再读内置目录」。
现在它只是 [`tools/`](tools/README.md) 里数据勘察脚本的样本库，改它不影响 App 行为。

发现页的「热门检索」词表也不写死：启动时抓 `m.mekui.com` 首页 flight 数据里的栏目树当
候选词，再用「回声搜该词前 20 条里过半真属于该栏目」过滤，弃掉只是标题撞词的栏目。

## 发布签名

签名配置从 `android/key.properties` 读取，密钥库 `android/app/gt-listen-release.keystore`；
两者都已在 `.gitignore` 中排除，**必须自行备份**，丢了就无法覆盖安装后续版本。

```properties
storePassword=...
keyPassword=...
keyAlias=gt_listen
storeFile=gt-listen-release.keystore
```

文件缺失时构建自动回落到 debug 签名，仍然能出包（只用于本机调试）。

## 已知的坑

- 版本号要改两处：`pubspec.yaml` 与 `lib/app_info.dart`。`test/app_info_test.dart` 会比对，
  改一处就红。
- 媒体通知上不上岛取决于通知通道的 importance，而 Android 只在通道首次创建时认这个值。
  详见 [Android 超级岛](docs/android-island.md)。
- 自建库里短于 2 分钟的音频会被播放侧的「假源」判定换掉（`lib/player.dart` 的 120 秒闸门），
  解析侧虽然为它关掉了 1.5 MB 字节探测，播放侧这道没有关。
- 缓存目录做了测试隔离：`AudioCache.useDirectory()` 是 `@visibleForTesting` 接缝，
  几个测试文件各用独立目录，否则并发跑时一次 `clear()` 会删掉别人的缓存。