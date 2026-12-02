# 接力：设置/音乐库/专辑/歌手页 iOS 化 + 封面修复（session-e7a2f59b）

## 会话元数据
- 会话 ID：`session-e7a2f59b-2e06-4763-9742-198e0c9b0574`
- 时间跨度：2026-11-02 → 2026-11-07（133 轮）
- 日志：`~/.dsh/sessions/--D-kaifa-gt_listen--/session-e7a2f59b-.../session.v4.jsonl.zstd`（33MB 压缩 / 5 万事件）
- 项目：`D:\kaifa\gt_listen`（Flutter）

## 为什么停了（日志 turn 131–133 原文）
1. `413 payload too large`：20,288,939 / 32,076,814 bytes > 16,777,216
2. `400 prompt is too long`：5,654,242 tokens > 1,048,576 maximum
3. `compact` 也失败：`prompt is too long: 5,654,242 > 1,048,576`
→ 同 ef45e55c：历史过大 + 内置一次摘要塞不下 → 死锁。

## 目标
设置页 / 音乐库 / 专辑页 / 歌手页 全面对齐 Apple Music（MeiloX）版式；修复封面链路。

## 已完成里程碑
- **歌手页**：三枚圆按钮（随机 46dp 玻璃 / 播放 62dp 纯白 / 收藏 46dp），硬边三条修复（大图下缘 ShaderMask 淡出、收起顶栏渐隐、全部歌曲发丝线 10%），顶栏改磨砂 `BackdropFilter`，色面加深加饱和
- **专辑页 / 歌单页**：新增 `lib/ui/tint_face.dart` 整页取色面；撤白底通栏，改居中大卡 + 三圆 + 透明 IosGroupedCard 曲目；行尾 `⋯` 菜单（下一首/加入队列/下载）；简介 MORE（TextPainter 量两行决定是否显示）
- **封面根因修复**：新增 `secureImageUrl()`（`lib/music_platform.dart`，`*.sycdn.kuwo.cn`/`*.kwcdn.kuwo.cn` → 同路径 `*.kuwo.cn` 再升 https）；专辑封面优先 `hts_img`、`img` 兜底（`lib/album_detail.dart`）；歌曲行封面改 `artistpicserver.kuwo.cn/pic.web?type=rid_pic&rid=…` 按 rid 反查 + 并发 + rid 内存缓存（`lib/music_search.dart`）

## 断点 & 待办（turn 130，未完成）
用户最后指令：**“歌手的封面很糊，而且有的歌没有封面。必须全部都要有封面，不管是专辑歌曲。”**（2026-11-06 22:04，+08）
- turn 130 只跑了 15 次 `run_code` 取证（`tmp_diag/cur_s.png`、`cur2_s.png` 等）就被上下文顶断，**没有文字结论，也未确认改动落盘**。
待办：
1. **歌手封面清晰度**：改用高分辨率图源（换尺寸参数/取大图），别用缩略图放大。
2. **所有歌曲都有封面**：歌曲检索接口（`abslist`）本身无 pic 字段 → 必须走 rid 反查或从所属专辑/歌手补图；覆盖“专辑歌曲”行，做到全列表无灰块。
3. 真机列表逐屏核对（无灰块、无糊图），analyze + 全量 test。

## 关键文件
- `lib/music_platform.dart`（`secureImageUrl` 唯一入口）
- `lib/album_detail.dart`（`hts_img`/img）
- `lib/music_search.dart`（rid 反查 + 缓存）
- `lib/ui/artist_page.dart`、`lib/ui/album_page.dart`、`lib/ui/music_playlist.dart`、`lib/ui/tint_face.dart`

## 续接首条消息（复制到新会话）
```
接着 gt_listen 的封面问题。先读 docs/resume/handoff-e7a2f59b-library-covers.md：用户要求“歌手封面要清晰、所有歌曲（含专辑歌曲）都必须有封面，不能有灰块”。沿 secureImageUrl + artistpicserver rid 反查链路补齐：歌手头像取高清源、歌曲行按 rid 反查封面（并发+缓存），专辑歌曲全部补上；改完 flutter analyze + flutter test + 真机逐屏截图核对无灰块。
```
