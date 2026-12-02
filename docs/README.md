# gt_music 文档

极听听书（gt_music，原名 GT Listen）是一个 Android 端的无广告听书播放器：Flutter 界面 + 悬浮玻璃胶囊底栏
+ 封面取色 + 五个公开听书音源与三个听歌源（网易云 / QQ 音乐 / 酷狗，外加可选的自家 NAS 曲库）的实时聚合。它不内置任何书目、
不内置任何音频，界面上的每一本书、每一集、每一条直链都是运行时从源站现取的。

## 读哪一篇

| 你想知道 | 看这里 |
| --- | --- |
| 代码怎么分层、一次点击流过哪些模块 | [architecture.md](architecture.md) |
| 五个目录源 + 三个歌源 + 十四条链路分别怎么搜、怎么签名、怎么失败重试；规则源怎么加链路；歌词从哪来（六个 LX 源都没有 lyric 能力） | [audio-sources.md](audio-sources.md) |
| 内容模式（历史）：开关已下线、落盘键为何还保留、听书入口在搜索页哪一格 | [app-modes.md](app-modes.md) |
| 缓存分几层、整本下载怎么排队、两个写入者怎么不互相踩 | [downloads.md](downloads.md) |
| 「换源试试」怎么给候选打分、为什么必须由用户点 | [failover.md](failover.md) |
| 怎么把自己 NAS 上的 Navidrome 接进来 | [subsonic.md](subsonic.md) |
| 为什么玻璃只在底栏、纸面系统怎么定的 | [ui-design.md](ui-design.md) |
| 玻璃 UI 怎么做出苹果那种质感、发现页与播放页怎么改 | [glass-ui-study.md](glass-ui-study.md) |
| 同类播放器（MusicFree / LX / Mei / MeiloX / SPlayer-Next）实拍对比与取舍 | [player-survey.md](player-survey.md) |
| Sollin（桌面 Electron 播放器）源码横评：音效/WebDAV/歌词解码哪些能搬进来 | [sollin-survey.md](sollin-survey.md) |
| 为什么照着 MeiloX 换皮而不是换基座、皮肤 token 与版式规格 | [meilox-skin.md](meilox-skin.md) |
| 逐屏的 Kotlin 源码规格（底栏玻璃 / 播放页 / 首页发现 / 书库 / 主题与设置） | [meilox-src/](meilox-src/) |
| GT Music 设置地图（8 种播放界面样式、主题与背景） | [gtmusic-settings-map.md](gtmusic-settings-map.md) |
| 逐页对齐 MeiloX 的审计与清单（页面家族映射、已确认的 8 处差异、交付顺序、验收口径） | [meilox-page-alignment-plan.md](meilox-page-alignment-plan.md) |
| 播放页换场动效的逐条对照审计（弹簧曲线、录制层、淡入窗口） | [meilox-transition-audit.md](meilox-transition-audit.md) |
| 小米超级岛为什么能上、通知通道为什么要 v2 | [android-island.md](android-island.md) |
| 怎么打包、怎么签名、版本号在哪两处同步 | [build-release.md](build-release.md) |
| 播放页开合为什么卡、帧耗时实测与最终改法 | [perf-sheet-shell.md](perf-sheet-shell.md) · [perf-sheet-play.md](perf-sheet-play.md) · [perf-sheet-res.md](perf-sheet-res.md) · [perf-frames.md](perf-frames.md) |
| 161 个测试文件分别守什么 | [testing.md](testing.md) |
| `assets/audio_db.json` 那套离线书目管线 | [data-pipeline.md](data-pipeline.md) |
| 历史设计讨论与调试记录 | [history/](history/) |

## 项目速览

- 入口：`lib/main.dart`（`PingshuApp` → `Shell`）
- 版本：`pubspec.yaml` 的 `version: 1.0.0+46`，运行时副本在 `lib/app_info.dart`
- 包名：`com.yg.gt_listen`
- 打包：`bash tools/build_apk.sh`（产物固定落 `dist/`）
- 校验：`flutter analyze` + `flutter test`

## 目录约定

```
lib/            产品代码（只有这里会被编译进 APK）
  core/         主题与玻璃配方常量
  ui/           页面与 UI 原语
test/           161 个测试文件
android/        Android 宿主、超级岛通道、签名配置
packages/       本地 path 依赖（lucide_icons）
third_party/    两个本地补丁包：audio_service、just_audio_background
tools/          开发脚本：生产管线 + 归档探针 + 数据快照
docs/           本目录
docs/screenshots/  正式界面截图
docs/history/      已归档的历史分析、调试记录、HTML 预览
shots/iterations/  迭代期截图（不入库）
.rev/           逆向调研草稿（不入库，脚本用 .rev/ 相对路径自读写，故不移动）
dist/           打包产物（不入库）
```

## 三条不能破的约定

1. **液态玻璃只出现在迷你播放条和底部导航栏**，其余容器一律不透明纸面。理由见
   [ui-design.md](ui-design.md) —— 玻璃的对比度取决于用户滚到哪一行，那是锁不住的东西。
2. **解析失败就如实抛 `SourceException`，绝不返回假地址**。假地址换来的是 404 流、
   时长恒 0、进度条不动，比直接报错更难查。
3. **App 不内置书目**。`AppState.metas` 恒为空，书全部经 `adoptRemote` 运行时入库。