# 构建与发布

## 一条命令

```bash
bash tools/build_apk.sh
```

它做四件事：

1. `flutter build apk --release --split-per-abi`（一次编出三个 ABI 的单包）
2. 按 `ABI` 取对应那份，复制成正式包 `dist/GTMusic-<版本>-<abi>-release.apk`（默认 arm64-v8a → `GTMusic-1.0.0-arm64-release.apk`，并另存一份 `gt_music-latest.apk` 别名给装机/体检脚本用）
3. 打印大小与 sha1
4. 自动调 `tools/ld14.sh` 装进雷电模拟器 14 并启动 —— **光有包不算交付，装上去不崩才算**

### 一次只交一个 ABI（默认）

| 命令 | 产物 | 实测大小 |
| --- | --- | --- |
| `bash tools/build_apk.sh` | `dist/GTMusic-1.0.0-arm64-release.apk`（arm64-v8a，真机；另有 `gt_music-latest.apk` 别名） | **26.9 MB** |
| `ABI=x86_64 bash tools/build_apk.sh` | `dist/GTMusic-1.0.0-x86_64-release.apk`（雷电模拟器） | 28.6 MB |
| `ABI=armeabi-v7a bash tools/build_apk.sh` | `dist/GTMusic-1.0.0-armv7-release.apk`（32 位老机） | 24.9 MB |
| `ABI=universal bash tools/build_apk.sh` | `dist/GTMusic-1.0.0-universal-release.apk`（三合一，分享给别人） | 69.5 MB |

正式包名 = `GTMusic-<版本号>-<abi>-release.apk`：版本取 `pubspec.yaml` 的 `version` 去掉 `+build`（1.0.0+46 → 1.0.0），abiTag 是 `arm64 / armv7 / x86_64 / universal`。build 号只进 `versionCode`，不进文件名。

三合一为什么胖 2.7 倍：每个 ABI 都带一份 `libflutter.so`（11~12MB）与 `libapp.so`（9~10MB），
而任何一台设备只会装自己那一份。所以默认只交单 ABI —— 从 69.5MB 降到 26.6MB。

两个坑：

- 必须走 `--split-per-abi`，别用 `--target-platform`：后者只裁 Flutter 自己的 so，
  插件 jniLibs 里预编译的 `.so`（quickjs / dartjni 等）仍会三份全进包，实测胖 3.4MB。
- 分 ABI 包的 `versionCode` 是 `ABI 基数 + 原值`（arm64 2002 / x86_64 4002）。
  整包与分 ABI 包互相覆盖时可能触发降级安装失败，卸载重装即可。
- 切 ABI 时 `build/app/intermediates/flutter/release` 里的 flutter_assets 是整目录重拷，
  旧目录残留会抛 `PathExistsException`（errno 183），脚本里已经先 `rm -rf` 这一层。

只想打包不装：

```bash
SKIP_INSTALL=1 bash tools/build_apk.sh
```

产物固定落 `dist/`，不要再去 `build/` 里翻文件。

## 环境变量

| 变量 | 脚本 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `FLUTTER` | `build_apk.sh` | `/d/develop/flutter/bin/flutter.bat` | 本机同时存在 `/d/flutter_sdk`，按需覆盖 |
| `SKIP_INSTALL` | `build_apk.sh` | `0` | 置 1 只打包 |
| `ABI` | `build_apk.sh` | `arm64-v8a` | `arm64-v8a` / `armeabi-v7a` / `x86_64` / `universal` |
| `ADB` | `ld14.sh` | `/d/kaifa/定位/work/android-sdk/platform-tools/adb.exe` | |
| `LD_CONSOLE` | `ld14.sh` | `/e/leidian/LDPlayer14/ldconsole.exe` | 模拟器没开时用它 launch |
| `SERIAL` | `ld14.sh` | `127.0.0.1:5555` | |
| `SHOT` | `ld14.sh` | `shots/iterations/last_run.png` | 装完自动截一张 |

## 安装脚本为什么要单独存在

`tools/ld14.sh` 单独成脚本有三个原因（写在其头注释里）：

1. 模拟器没开也要能用 —— 脚本会自己 `ldconsole launch` 再等 `sys.boot_completed`。
2. **签名换过必须卸载重装**。release keystore 与旧调试签名不同，直接 `adb install -r`
   会报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`。脚本捕获这个错，自动卸载再装，
   并明确提示「模拟器上的收藏/历史会清」。
3. 装完要真启动一次并留截图，否则「装上了」等于没验证。脚本最后检查
   `dumpsys activity activities` 的 `topResumedActivity` 是不是 `gt_listen`，
   不是就打警告。

## 签名

`android/app/build.gradle.kts` 从 `rootProject.file("key.properties")` 读签名：

```kotlin
val hasReleaseKeystore = keystorePropertiesFile.exists()

signingConfig = if (hasReleaseKeystore) {
    signingConfigs.getByName("release")
} else {
    signingConfigs.getByName("debug")
}
```

**没有 `key.properties` 就回落 debug 签名**，保证 `flutter run --release` 仍可跑。
`key.properties` 与 `.jks/.keystore` 都在 `.gitignore` 里，不入库 —— 自己备份。

## 版本号有两处，必须同步

```
pubspec.yaml            version: 1.0.0+46       <- 构建真正用的
lib/app_info.dart       kAppVersion / kAppBuild <- 界面显示的
```

`test/app_info_test.dart` 直接读 `pubspec.yaml` 比对。改了版本忘了改 `app_info.dart`
会立刻红 —— 这是故意设计的，不是多余的耦合。

`android/app/build.gradle.kts` 里 `versionCode` / `versionName` 都取自
`flutter.versionCode` / `flutter.versionName`，不用手改。

## Android 编译参数

- `namespace` = `applicationId` = `com.yg.gt_listen`
- Java / Kotlin 都是 **17**（`sourceCompatibility`、`jvmTarget`）
- `minSdk` / `targetSdk` / `compileSdk` 全走 `flutter.*` 默认值，不在本仓库钉死

## 资源收缩会删掉「运行时按名字查」的图标

release 构建开了资源收缩（`build/app/outputs/mapping/release/resources.txt` 就是它的账本）。
而通知的图标全是运行时才查的：

```dart
MediaControl.custom(androidIcon: 'drawable/ic_notif_heart', ...)   // Dart 侧只是字符串
```

收缩器只看静态引用，这类资源一律当无用资源删掉。删掉的后果不是崩，是**静默失效**：
`getResourceId` 返回 0 → 图标空白，HyperOS 见控件显示异常会干脆把按钮藏起来。

所以 `android/app/src/main/res/raw/keep.xml` 是必需的，别删：

```xml
<resources xmlns:tools="http://schemas.android.com/tools"
    tools:keep="@drawable/ic_stat_gt_listen,@drawable/audio_service_*,@drawable/ic_notif_*" />
```

**新增任何「只在 Dart 里拼字符串」的 drawable，都要顺手补进 keep 列表**，
再用 `tools/check_apk_res.py` 确认它真的进了包：

```bash
python tools/check_apk_res.py            # 默认查 dist/gt_music-latest.apk
```

它列出六个运行时按名字查的 drawable，缺哪个就打印 `MISS` 并以退出码 1 结束。
只能查 `resources.arsc` 里的资源名表 —— release 包的 `res/` 路径被缩短过
（`res/-B.png` 这种），`unzip -l` 看不出原始文件名。

## dist/ 的体积

默认产物 **26.9MB**（arm64 单 ABI）。`dist/` 里常驻一份正式包 `GTMusic-1.0.0-arm64-release.apk`
与它的别名 `gt_music-latest.apk`（装机/体检脚本默认读别名）；新同版本包直接覆盖旧包。给模拟器打的
那份 `GTMusic-1.0.0-x86_64-release.apk` 也在 `dist/`，别的时候不用留。
`build/app/outputs/flutter-apk/` 里 `--split-per-abi` 会留下三份 ABI 包，交付完可以全删；
`intermediates/`、`native-debug-symbols/` 也是可再生的构建垃圾，嫌占地方就删
（实测清完 `build/` 从 4.3G 降到 0.5G，下次构建慢几分钟而已）。`dist/` 与 `build/` 都不入库。

## 还能不能再小

`libflutter.so`（11~12MB）与 `libapp.so`（9~10MB）是 Flutter 引擎和 AOT 快照，单 ABI 下已经压不动。
剩下可动的只有：

| 手段 | 实测/预估 | 代价 |
| --- | --- | --- |
| 字体再子集（去掉 hinting 与越南语等 1E00 区段，四枚 3.9MB → 1.1MB 原始） | 包体约 -1MB | 少数字符改走系统字体回退，字形细节略变 |
| `--obfuscate --split-debug-info` | 约 -0.5~1MB | 堆栈要配符号表才能看 |
| 只留 arm64（不再打 v7a） | 无（本来单 ABI 就分开） | 32 位老机装不了 |

真想要更小只能砍内容（去掉没用的 lx 脚本、玻璃 shader），不建议。

## 应用名与启动图标

- 桌面显示名与通知通道名统一叫 **gt_music**：`AndroidManifest.xml` 的 `android:label`、
  `lib/app_info.dart` 的 `kAppName`、`lib/main.dart` 的 `androidNotificationChannelName`、
  `MiuiIsland.MEDIA_CHANNEL_NAME` 四处必须同步（通道 **id** `com.yg.gt_listen.channel.audio.v2`
  和包名 `com.yg.gt_listen` 不动 —— 改了等于换 App，装不上且旧设置全丢）。
- 图标取自 **GT Music 1.0.0** 的 mipmap 图层，按密度原样拷入：
  `res/mipmap-{mdpi..xxxhdpi}/ic_launcher.png`（48/72/96/144/192，完整图标）
  与 `ic_launcher_foreground.png`（108/162/216/324/432，艺术占画布 72%）；
  1024 母版存在 `assets/icon/app_icon_master.png`。
- 自适应图标底板色 `res/values/colors.xml` 的 `ic_launcher_background` = `#F6F8FA`
  （取自图标卡片边缘的实测中位色，和 GT Music 的白卡底一致）。
- 改图标只改母版，然后跑 `python tools/build_launcher_icons.py` 重生成两套位图。