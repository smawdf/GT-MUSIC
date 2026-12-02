# 会话超长中断 · 接力说明（gt_listen）

两个旧会话在 2026-11-07 因上下文/网关上限失败，**不能就地 resume 或 compact**（历史已 5.4M / 9.0M tokens，任何 1M 窗口模型都塞不下，而 DSH 内置压缩是“整段一次性摘要”，请求体本身就超限 → 死锁）。

处理方式：**新开一个会话（同一项目）→ 首条消息引用对应 handoff 文档 → 接着做**。

| 会话 | 主题 | Handoff |
|---|---|---|
| session-ef45e55c | 播放页对齐 Apple Music（主开发线，150+轮） | [handoff-ef45e55c-player.md](handoff-ef45e55c-player.md) |
| session-e7a2f59b | 设置/音乐库/专辑/歌手页 iOS 化 + 封面修复（133轮） | [handoff-e7a2f59b-library-covers.md](handoff-e7a2f59b-library-covers.md) |

## 失败根因（两个会话一致，日志原文）
- `workbuddy API error (413)`：payload too large，51,258,086 / 32,076,814 bytes > **16,777,216**（网关单请求体上限 16MB，WB_MAX_PAYLOAD_BYTES）
- `400 prompt is too long`：**9,060,322 tokens > 1,048,576 maximum**（ef45e55c）；**5,654,242 > 1,048,576**（e7a2f59b）
- 手动 `compact` 也失败：`prompt is too long: 100,001 > 100,000`（压缩模型窗口只有 100k）→ “Compaction could not produce a useful summary.”

## 正确续接姿势
1. 在 GUI 里对 `D:\kaifa\gt_listen` **新建会话**（不要点旧会话继续）。
2. 首条消息粘贴对应 handoff 里的“续接首条消息”。
3. 工作区改动都还在（`git status` 有大量未提交修改，是这几轮的真实进度）；开工前先 `git status` / `git diff` 确认落盘范围。
4. 旧的超大会话仅作历史留档；需要原始细节时按 handoff 里的“关键文件/证据”回查。

> 备注：单纯把网关上限或换更大上下文模型都救不了旧会话——9M tokens 超出任何单请求窗口。要“保留原会话细节再续”，只能做日志截断重建（保留 header + 最近 N 轮），风险高、非首选；优先用 handoff 新会话。
