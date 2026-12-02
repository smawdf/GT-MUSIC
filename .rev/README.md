# .rev/ —— 逆向勘察现场

**这个目录故意不挪、不整理、也不重构。**

## 为什么不挪

目录里 25 个以上的脚本都用 `.rev/...` 相对路径读写自己的产物（例如把响应存成
`./out3.txt`、把 APK 解到 `./raw/`）。统一放到别处就得逐个改路径，而这些脚本
本身已经跑完、结论已经落进 `lib/`，改它们的风险远大于收益。

所以处理方式是：**原地不动 + 加进 `.gitignore`**。

## 里面是什么

| 路径 | 内容 |
| --- | --- |
| `.rev/tinfm/tingyou.apk` | 25.8MB，某听书 App 的安装包（原生库是加固 so） |
| `.rev/tinfm/raw/` | 上面 apk 的解包结果（含 `libjiagu` 加固库） |
| `.rev/tinfm/main.js` | 698KB，从页面里抠出来的主逻辑 |
| `.rev/tinfm/capture*.js` / `hook*.js` | 抓包与 hook 脚本 |
| `.rev/tinfm/search_dump.json` | 303KB，搜索结果原始样本 |
| `.rev/mekui_home.html` | 167KB，回声首页原始 HTML（`initialData` 解析的对照样本） |
| `.rev/tingyou_*.py` / `xm_*.py` / `probe*.py` | 各源协议试探脚本（`.py` 与同名 `.txt` 是脚本与输出成对） |
| `.rev/matrix_search.py` / `parse_cap.py` / `fmfm.py` | 接口矩阵、能力枚举、某 FM 站点试探 |

## 对这些结论的用法

想查「某个源当年是怎么逆出来的」，看这里；想改 App 行为，改 `lib/`，**不要改这里**。
`docs/audio-sources.md` 是这些勘察的结论，会随代码一起维护。
