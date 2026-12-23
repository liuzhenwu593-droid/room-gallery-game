# CI — Android release APK 构建

## 文件

| 文件 | 作用 |
|---|---|
| `build.yml` | GitHub Actions workflow 草案，coordinator 拷到仓库根 `.github/workflows/build.yml` |
| `generate_export_presets.py` | CI 里生成 `project/export_presets.cfg`（仓库不存 preset、不存密码） |
| `install_plugin.sh` | 把 RoomVideo AAR + export 脚本装入 `project/addons/RoomVideo` 并启用插件 |
| `verify_apk.sh` | 导出后验签名/包名/版本/arm64/插件注册/横屏，任一不过 CI 失败 |

假定仓库布局：`project/`（Godot 工程）、`android_plugin/`、`ci/` 都在仓库根。
布局不同改 `build.yml` 顶部 `PROJECT_DIR` / `PLUGIN_DIR` 即可。

## 流水线

ubuntu-24.04 → 查 Secrets（缺一失败，不出 debug 包）→ JDK17 →
Gradle 8.9 → Android SDK（platform 35 / build-tools 35.0.1 /
NDK 28.1.13356709）→ 下载 Godot 4.5.2 editor + export templates →
写 editor settings（java/android sdk 路径）→ Secrets 还原 keystore
到 runner 临时目录并验证别名 → 构建插件 AAR → 装插件 →
生成 preset → `--install-android-build-template` →
`--export-release`（签名三件套走 `GODOT_ANDROID_KEYSTORE_RELEASE_*`
环境变量注入）→ `verify_apk.sh` → upload-artifact →
main 分支发布滚动 `ci-latest` release。

Secrets：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、
`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。仓库里只有占位，
真实 keystore/密码绝不进仓库（本地备份在仓库外）。

**Godot 单密码坑**：Godot gradle 模板签名 store 密码与 key 密码
共用一个（`GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD`）。若生成
keystore 时两个密码设得不同，workflow 会在 CI 副本上用
`keytool -keypasswd` 把 key 密码改成 store 密码再导出；
原 keystore 不受影响。最省事是生成时两密码就设一样。

## Godot 4.5 Android 导出关键字段（已核对）

preset 字段名已用本地 Godot 4.5.2 二进制 strings 核对存在；
语义按官方文档/模板：

- `gradle_build/use_gradle_build=true` — v2 插件**必须** gradle build；
  同时需要工程里装好 Android build template（`project/android/build`，
  `--install-android-build-template` 生成，含版本标记，不要手动解
  `android_source.zip` 代替）。
- `gradle_build/export_format=0` — 0=APK（1=AAB，本项目发 APK）。
- `gradle_build/min_sdk=""` / `target_sdk=""` — 空=用模板默认
  （4.5.x：min 24 / target 35 / compileSdk 35）。
- `architectures/arm64-v8a=true`，其余 false — 只打 arm64。
- `package/unique_name="com.liu.roomgallery"`、`package/signed=true`、
  `version/code=1`、`version/name="1.0.0"`。
- `keystore/release*` 全部留空，靠环境变量
  `GODOT_ANDROID_KEYSTORE_RELEASE_PATH/_USER/_PASSWORD` 注入
  （4.5.2 二进制里确认有这三个变量名）。
- **横屏不在 preset 里**：由 `project.godot` 的
  `display/window/handheld/orientation` 派生 manifest 的
  `screenOrientation`：`0`=landscape 锁定，`4`=sensorLandscape
  （两边横屏都能转，体验更好；规格说横屏锁定，主逻辑定 0 或 4，
  CI 只警告不拦截）。preset 里没有 orientation 字段，别加。
- **插件启用不在 preset 里**：v2 插件靠 `addons/RoomVideo/` +
  `project.godot` 的 `[editor_plugins] enabled=...`，
  导出时 Godot 把 `_get_android_libraries()` 返回的 AAR 传给
  gradle build。`android/build/plugins/` 是 v1 时代路径，4.5 不靠它。
- 权限：`permissions/internet=false` 等全关。相册选图/选视频走系统
  文件选择器（SAF 逐文件授权）、存相册走 MediaStore，都不需要
  存储/媒体权限；离线游戏也不需要 INTERNET（注意 Godot 只在
  debug 远程调试时自动加 INTERNET，release 不加——本项目正好不用）。
- 图标：preset 的 `launcher_icons/*` 留空时用 project.godot 的
  应用图标；工程没设图标导出会报错，主逻辑需保证有 icon。

## DisplayServer.file_dialog_show 在 Android 的注意事项

- Godot 4.5 支持：`FEATURE_NATIVE_DIALOG_FILE` 在 Android 上可用，
  要求 **API 29+（Android 10+）**；minSdk 24 的设备上低版本系统
  无原生选择器，主逻辑要降级处理（如提示或用内置 FileDialog
  浏览 app 可达目录，效果有限）。
- 回调 `selected_filter_index` 在 Android **恒为 0**；`show_hidden`
  被忽略；原生对话框**没有标题**（title 参数无效）；
  `current_directory` 可能被忽略。
- filters 要带 MIME：格式
  `"*.png,*.jpg;Image Files;image/png,image/jpeg"`，Android 靠
  MIME 过滤，只写扩展名可能选不到文件。视频用 `video/*` 类 MIME，
  音乐用 `audio/*`。
- 返回路径：系统选择器给的是 SAF 授权文件。**不要假设返回路径
  长期可读**：主逻辑拿到后应立刻复制到 `user://` 持久化
  （规格已定），插件 `play_video` 优先吃 `user://` 的真实路径；
  若回调给 `content://`，插件也支持直读，但重启后授权可能失效。
- FileDialog 节点 `use_native_dialog=true` 同理：仅 API 29+ 且
  `access=ACCESS_FILESYSTEM` 时走原生，`res://`/`user://` 模式
  自动回退内置对话框。

## APK 签名/内容验证命令（verify_apk.sh 已自动化）

```bash
# 签名验证 + 证书指纹（与 keystore 对照确认是正式签名）
$ANDROID_HOME/build-tools/35.0.1/apksigner verify --verbose --print-certs app.apk

# 包名/版本/sdk/arm64
$ANDROID_HOME/build-tools/35.0.1/aapt dump badging app.apk | \
  grep -E "^package:|^sdkVersion:|^targetSdkVersion:|^native-code:"

# manifest：插件注册 + 横屏（screenOrientation 0=landscape, 11=sensorLandscape）
$ANDROID_HOME/build-tools/35.0.1/aapt dump xmltree app.apk AndroidManifest.xml | \
  grep -E "RoomVideo|screenOrientation" -A2

# 插件类确实合入 dex
unzip -p app.apk classes.dex | strings | grep RoomVideoPlugin
```

本地拿到 APK 后也可以手动跑：`ANDROID_HOME=... ci/verify_apk.sh app.apk`。

## 已知风险（首次 CI 大概率要迭代）

- 本机无 JDK/Android SDK，workflow 与插件**均未实际编译验证**。
  首跑重点看：插件 Kotlin 编译、Godot headless 导出、
  `--install-android-build-template` 单独调用行为（已用 timeout
  兜底 + 导出时带 flag 重试）、editor settings 文件格式被接受。
- Godot 4.5.2 模板的 build-tools/NDK 精确版本若与 workflow 安装的
  不一致，AGP 会凭已接受的 license 自动下载缺失组件，一般能过；
  若下载被禁需按报错补 `sdkmanager --install` 项。
- `gradle/actions/setup-gradle`、`android-actions/setup-android`
  版本为常用大版本，未锁 commit。
- `ci-latest` 每次删旧建新（滚动 tag），release 链接不变、
  内容永远最新；需要保留历史包时另打版本 tag。
