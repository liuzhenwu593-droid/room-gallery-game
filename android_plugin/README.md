# RoomVideo — Godot 4.5 Android 插件 v2

把用户相册视频（MP4 等 Godot 原生不支持的格式）解码成 RGBA8 帧，
供主逻辑贴到 3D 电视屏幕上；附带拍照存相册功能。

- 单例名：`RoomVideo`，`Engine.get_singleton("RoomVideo")`
- 入口类：`com.liu.roomvideo.RoomVideoPlugin`（manifest meta-data
  `org.godotengine.plugin.v2.RoomVideo` 注册，v2 规范）
- 管线：`MediaExtractor + MediaCodec` 硬解 → `ImageReader(YUV_420_888)`
  （上限 854×480 等比、不放大、偶数尺寸）→ 整数查表 YUV→RGBA8 →
  双缓冲；声音用 `MediaPlayer` 播同一文件，每秒校正音画漂移。

## 接口（GDScript 侧）

```gdscript
if Engine.has_singleton("RoomVideo"):
    var rv = Engine.get_singleton("RoomVideo")
```

| 方法 | 说明 |
|---|---|
| `play_video(path: String) -> bool` | 开始播放。path 支持绝对文件路径（推荐：复制到 `user://` 后传 `OS.get_user_data_dir() + "/x.mp4"`）、`content://`、`file://`；**不支持 `res://`**。失败返回 false |
| `pause_video()` / `resume_video()` | 暂停/恢复（音画同步暂停，播放时钟冻结） |
| `stop_video()` | 停止并释放解码器；最后一帧保留在缓冲里 |
| `set_volume(v: float)` | 0.0~1.0，未播放时设置对下次播放生效 |
| `is_playing() -> bool` | 有播放会话即 true，**暂停中也为 true**；播完（非循环）/停止后 false |
| `get_frame_counter() -> int` | 每出新帧 +1，主逻辑轮询 |
| `get_latest_frame() -> PackedByteArray` | 最新帧 RGBA8，长度 = 宽×高×4；无帧时为空 |
| `get_frame_size() -> PackedInt32Array` | `[宽, 高]`（见下方类型说明） |
| `save_image_to_gallery(png: PackedByteArray, filename: String) -> bool` | 存 PNG 到相册 `Pictures/RoomGallery/`；Android 10+ 无需权限 |

附加方法：`set_loop(bool)`、`is_paused() -> bool`、
`get_position_ms() -> int`、`get_duration_ms() -> int`、
`get_frame_width()/get_frame_height() -> int`、`get_last_error() -> String`。

### 循环语义（二选一已定：插件内循环）

默认 `set_loop(true)`，插件在结尾把音画一起 seek 回 0 重播，
主逻辑不用管。做**视频列表轮播**时主逻辑应 `set_loop(false)`，
然后轮询 `is_playing()` 变 false 时切下一集（或自己调 `play_video`）。
切歌直接调 `play_video(新路径)` 即可，会先停掉旧会话。

### 为什么 get_frame_size 不是 Vector2i

Godot 插件桥只支持 `void/boolean/int/float/String/Dictionary/int[]/
byte[]/float[]/String[]`（官方文档明说更复杂的类型不支持，会崩），
没有 Vector2i。所以返回 `PackedInt32Array [宽, 高]`，主逻辑转一下：

```gdscript
var s: PackedInt32Array = rv.get_frame_size()
var size := Vector2i(s[0], s[1])
```

### 主逻辑取帧示例

```gdscript
var _last_counter := -1
var _tv_image: Image
var _tv_texture: ImageTexture

func _process(_delta: float) -> void:
    if rv == null or not rv.is_playing():
        return
    var counter: int = rv.get_frame_counter()
    if counter == _last_counter:
        return
    _last_counter = counter
    var s: PackedInt32Array = rv.get_frame_size()
    if s[0] <= 0:
        return
    var bytes: PackedByteArray = rv.get_latest_frame()
    if bytes.size() != s[0] * s[1] * 4:
        return
    if _tv_image == null or _tv_image.get_size() != Vector2i(s[0], s[1]):
        _tv_image = Image.create_from_data(s[0], s[1], false, Image.FORMAT_RGBA8, bytes)
        _tv_texture = ImageTexture.create_from_image(_tv_image)
        # set_tv_texture(_tv_texture)
    else:
        _tv_image.set_data(s[0], s[1], false, Image.FORMAT_RGBA8, bytes)
        _tv_texture.update(_tv_image)
```

带宽提示：854×480 RGBA 一帧约 1.6MB，30fps 取帧 ≈ 49MB/s 拷贝 +
纹理上传。电视画面建议主逻辑把取帧限到 24~30fps（counter 变化也
不必每帧都取，跳帧取最新即可，插件侧自动丢积压帧）。

## 构建 AAR

需要 JDK 17 + Android SDK（platform 35）。Godot 依赖从 MavenCentral 拉
`org.godotengine:godot:4.5.2.stable`（官方发布方式，已确认该版本在
Central 上架），**不需要**从 export templates 里挖 `android_source.zip`
或 `godot-lib.aar`。用 `compileOnly`：运行时主工程 gradle build 自带
Godot 库，插件不重复打包。

```bash
cd android_plugin
gradle wrapper --gradle-version 8.9   # 首次：生成 gradlew（仓库未附二进制 wrapper）
./gradlew :plugin:assembleRelease :plugin:assembleDebug
# 产物：plugin/build/outputs/aar/RoomVideo-release.aar / RoomVideo-debug.aar
```

CI 里用 `gradle/actions/setup-gradle` 装 Gradle 8.9 直接构建，
见 `../ci/build.yml`。

版本对齐：AGP 8.6.1 / compileSdk 35 / minSdk 24 / Kotlin 2.0.21 /
JDK 17，与 Godot 4.5.2 的 Android build template 一致。

## 集成到 Godot 工程（v2 规范，不是 android/build/plugins）

v2 插件走 EditorExportPlugin 打包：AAR 不是丢进 `android/build/plugins`
（那是 v1/gdap 时代的路径，4.5 的 gradle build 不靠它发现插件），
而是放进工程 `addons/` 并启用插件，导出时 Godot 把 AAR 作为本地
依赖传给 gradle build。步骤：

1. 建目录 `project/addons/RoomVideo/bin/debug/` 与 `.../bin/release/`
2. 拷 `export_scripts_template/plugin.cfg`、`export_plugin.gd` 到
   `project/addons/RoomVideo/`
3. 拷 AAR 到对应 `bin/debug/RoomVideo-debug.aar`、
   `bin/release/RoomVideo-release.aar`
4. Project Settings → Plugins 启用 RoomVideo（或 project.godot 里
   `[editor_plugins] enabled=PackedStringArray("res://addons/RoomVideo/plugin.cfg")`）
5. 安装 Android build template（Project → Install Android Build Template，
   或 headless `--install-android-build-template`），导出预设开
   `gradle_build/use_gradle_build=true`（v2 插件必须 gradle build）

CI 里 1~4 由 `../ci/install_plugin.sh` 自动做（只改 CI 工作区，
不回写仓库；addons 里的 AAR 不进 git）。

## 已知限制 / 风险

- **未编译、未真机验证**：本机无 JDK，代码只做了结构与 API 自查。
  首次 CI 构建可能暴露 Kotlin 编译错误；真机需重点验：单例能拿到、
  MP4 出帧、声音同步、竖屏视频（旋转元数据）方向、循环、切后台恢复。
- 解码器 Surface 缩放：靠 MediaCodec 把画面缩到 ImageReader 的
  854×480 以内尺寸。绝大多数机型硬件缩放正常；个别机型/编码器
  若表现为裁剪或花屏，退路是 ImageReader 按原尺寸收帧再软件缩放
  （4K 源会很吃 CPU），或改走 GL 转色。真机发现问题再改。
- YUV→RGBA 是 Kotlin 整数查表（BT.601 limited），854×480 预期
  约 3~8ms/帧；HDR/10bit（P010）视频颜色会发灰甚至转换失败，
  HEVC 能否播取决于机型硬解。RenderScript 已弃用不用；
  不够快时升级 libyuv JNI。
- 音频编码 MediaPlayer 不支持时（如部分 AC3/DTS）会静音播视频，
  `play_video` 仍返回 true。DRM 内容不能播。
- 音画同步是粗同步（MediaPlayer 为参考、>200ms 才校正），
  电视场景够用，不是影音级唇音同步；循环重启有小间隙。
- `get_latest_frame()` 每次全帧拷贝；主逻辑务必先比 counter 再取。
- Android 9 及以下 `save_image_to_gallery` 需要
  WRITE_EXTERNAL_STORAGE 已授权（manifest 已声明 maxSdk 28，
  授权申请由主逻辑决定）；Android 10+ 无需权限。
- 插件不混淆（`isMinifyEnabled=false`）：Godot 靠反射找
  `@UsedByGodot` 方法。主工程若将来开 R8，须给
  `com.liu.roomvideo.**` 加 keep 规则。
