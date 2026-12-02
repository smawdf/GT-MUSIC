# 同类播放器实拍对比

这篇是「装上别人的 App，看它们怎么解决同一批问题」的现场记录。不是为了抄，是为了在
「封面取色怎么铺底」「玻璃怎么用」「本地库怎么建」「在线源怎么接」这几件事上有一个
可以指着截图说话的基准。所有实拍图在 `shots/`（迭代期截图，不入库）。

## 一览

| App | 形态 | 在线源 | 实测结论 |
| --- | --- | --- | --- |
| MusicFree v0.6.2 (`fun.upup.musicfree`) | Android / React Native | 插件订阅（需手动装） | 装插件订阅后**能真正出歌**，搜索/播放全链路通 |
| LX Music v1.9.1 (`cn.toside.music.mobile`) | Android / RN | 自定义源 JS（需手动导入） | 只有壳，没导源时搜索恒空态，设置项极其细 |
| Mei v1.54 (`com.ljyh.mei`) | Android / Compose | 内置网易云 | 免登录出真实数据，播放页是「封面取色纯色渐变」最干净的一版 |
| MeiloX 1.55.1 (`com.neoruaa.meilox`) | Android / Compose | 内置网易云 | Mei 的液态玻璃改造分支：悬浮玻璃胶囊底栏 + 磨砂圆按钮 + 逐字歌词 |
| SPlayer-Next 1.2.0 | Windows / Electron | **无在线源**，本地库 + Subsonic/Jellyfin/Emby | 桌面端参照物：网格取色背景、AMLL 逐字歌词、桌面/任务栏/灵动岛歌词 |

## 封面取色：三种做法

三家都「按封面取色」，但取向完全不同，这是最值得对照的一点。

- **Mei / MeiloX：整屏一个主色**。取封面的主色相当饱和度直接铺满背景，播放页只有封面、
  标题、进度、三个按钮，信息密度极低。优点是永远不会花；缺点是换歌时整屏色块硬切，
  没有过渡纵深。
- **GT Listen：压到极低饱和的深色**（`lib/palette.dart` 的 deep/base 档，见
  [ui-design.md](ui-design.md)）。目的是长时间听书/车机不刺眼，文字对比度可控。
- **SPlayer-Next：网格渐变（mesh）**。取色不止一个主色，而是几个色斑在平面上互相晕开，
  配合 `BackdropFilter` 做纵深。桌面大屏撑得住这种信息量，手机上容易糊。

结论：手机端维持现有深色取向；如果要做「沉浸」皮肤，参考的是 SPlayer 的**多色晕染**，
而不是 Mei 的单色铺满。

## 玻璃怎么用

- MeiloX 把液态玻璃用在**底栏胶囊 + 封面下方的圆形操作按钮**，且给了开关
  （「液态玻璃」关掉回落普通毛玻璃）。这一点值得记：玻璃是可选装饰，不是结构。
- SPlayer-Next 把玻璃用在**播放条与浮层**，主内容区始终纸面 —— 与 GT Listen 现在的
  「玻璃只出现在迷你播放条与底栏」是同一条纪律。
- 反例是某些 App 把整页做成磨砂，滚动内容一多就糊成一片。

## 本地库与流媒体服务器（SPlayer-Next 的关键启发）

SPlayer-Next 没有内置在线音源，它的曲库来自两处：本地文件夹扫描、Subsonic 兼容服务器
（Navidrome / Jellyfin / Emby）。这条路线与 GT Listen 的 `lib/subsonic.dart` 一致，差别在
「谁来建库」：

- SPlayer-Next 把建库做成显式动作（引导第 4 步「添加文件夹」→ 扫描 → 入库 → 统计），
  扫描目录存 `library.scanDirs`。
- GT Listen 的自家曲库是运行时按需拉取，没有「扫描」这个概念。若将来要支持大库，
  SPlayer 这套「配置目录 + 后台扫描 + 计数轮询」的交互是可抄的。

## 歌词

- SPlayer-Next 用 AMLL 逐字歌词，并提供**桌面歌词 / 任务栏歌词 / 灵动岛歌词**三处外挂显示。
  对听书场景，任务栏歌词意义不大，但「外挂歌词窗口」这个形态可以映射到 Android 的
  通知栏与超级岛 —— GT Listen 现在在超级岛上放的是播放控制，不是文本。
- MeiloX 的歌词页是「模糊封面 + 逐字高亮」，切换方式是点封面，不需要额外按钮。
  这个手势比 GT Listen 现在的「上滑进歌词」更省一次操作。

## 踩过的坑（工具链）

- **GitHub release 下载必须校验字节数**：MeiloX 的 apk 第一次只到 28,982,990B（差
  17,842B），`unzip -l` 报 BROKEN。做法见 `tools/_dl_meilox.sh`（`curl -C -` 续传到目标字节数）。
- **Electron 应用被宿主的 `ELECTRON_RUN_AS_NODE=1` 污染**：SPlayer-Next 一启动就以 node
  模式跑、秒退、无窗口无输出。启动前必须 `Remove-Item Env:\ELECTRON_RUN_AS_NODE`。
- **`--remote-debugging-port` 端口被占时 Chromium 静默失败**：先用
  `TcpListener(Loopback, 0)` 取空闲端口再传（本次 8967，见 `tools/.cdp_port`）。
- **Windows 包不要下 `-x64.zip`**：那是 macOS 包（内含 `.app/Contents/MacOS/`）。
  Windows 用 `-portable.exe` 解出 `$PLUGINSDIR/app-64.7z` 再解出真正的 `SPlayer-Next.exe`。
- **OS 级鼠标点击对 Electron 窗口无效**，所有点击走 CDP（`tools/sp_cdp.mjs`）：
  `shot / click / dblclick / type / key / eval / jsfile`。
- **uiautomator 对 Flutter 应用只 dump 空壳**（GT Music、GT Listen 都是），Compose 与 RN
  应用（Mei / MeiloX / MusicFree / LX）则能读到完整文本与 bounds，可以按文本驱动自动化。

## 实拍图

- `shots/compare_mei_meilox.png`：Mei 与 MeiloX 四联（首页 / 歌单 / 播放 / 歌词）
- `shots/compare_splayer.png`：SPlayer-Next 四联（主界面 / 音乐库 / 播放页 / 全屏沉浸）
- `shots/compare_players3.png`：三家播放页横比（Mei / MeiloX / SPlayer-Next）
- `shots/compare_styles.png`：GT Music 八种播放界面样式
- `shots/compare_oss.png`：MusicFree 与 LX Music 首启与空态

注：SPlayer-Next 那四张里的音乐是我用 ffmpeg 造的 40 秒样片（`tools/_mk_music.sh`），
封面来自 `tools/data/_cover_cache/`，所以**封面画面与标题本来就不同源**，属于测试数据，
不是 App 的 bug。
