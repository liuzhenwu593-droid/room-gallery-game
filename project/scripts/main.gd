extends Node3D
## 图片墙小房间 主逻辑：横屏、摇杆、第一/第三人称、画廊、电视、动作、设置等

const SETTINGS_PATH := "user://settings.json"
const GALLERY_DIR := "user://gallery"
const VIDEO_DIR := "user://videos"
const MUSIC_DIR := "user://music"
const PICTURE_COUNT := 12

var room: RoomBuilder
var character: RoomCharacter
var cat: RoomCat
var camera: Camera3D

var settings := {
    "settings_version": 1,
    "quality": 2, "outfit": 0, "hairstyle": 0, "theme": 0, "weather": 0,
    "daytime": true, "lamp": true, "curtains": true, "cat": true,
    "guide_done": false, "music_path": "", "music_volume": 0.8,
    "tv_volume": 0.9, "video_index": 0, "first_person": false,
    "joy_sens": 1, "cam_sens": 1,
    "hud_layout": {},  # 自定义布局：控件名 -> {cx, cy, scale, alpha}（中心点相对坐标）
}

var char_pos := Vector3(-0.95, 0.0, 2.0)
var vel_y := 0.0
var grounded := true
var cam_yaw := -0.32          # 0 = 朝 -Z（图片墙）；实际值（阻尼后）
var cam_pitch := 0.03
var cam_yaw_target := -0.32   # 拖动直接改目标角，实际角快速阻尼跟随（跟手不飘）
var cam_pitch_target := 0.03
var first_person := false
var sitting := false
var move_input := Vector2.ZERO   # 摇杆原始输入（-1..1，y 向下为正）
var move_vel := Vector3.ZERO     # 水平速度（加减速平滑后）
var joy_touch_id := -1
var look_touch_id := -1
var look_last := Vector2.ZERO
var tap_start := Vector2.ZERO
var tap_time := 0.0

var gallery_paths: Array = []       # 每槽 user:// 路径或 ""（默认画）
var video_list: Array = []          # [{path, name}]
var video_index := 0
var tv_playing := false
var tv_paused := false
var tv_plugin = null
var last_import_error := ""
var pending_pick_slot := -1
var tv_frame_tex: ImageTexture = null
var tv_frame_size := Vector2i.ZERO
var tv_last_counter := -1
var tv_viewport: SubViewport
var tv_player: VideoStreamPlayer
var tv_bg_rect: TextureRect
var using_plugin_video := false

var music_player: AudioStreamPlayer
var weather_player: AudioStreamPlayer
var music_path := ""

var ui_layer: CanvasLayer
var joy_base: Control
var joy_knob: Control
var joy_home_pos := Vector2(54, 476)
var menu_panel: PanelContainer
var hud_buttons := {}   # 名称 -> Button（布局/测试用）
var safe_insets := Vector4.ZERO  # 左/上/右/下 安全区内边距（视口坐标）
var hud_base_sizes := {}   # 控件名 -> 默认尺寸（自定义缩放基准）
var layout_editing := false
var layout_backup := {}
var layout_selected := ""
var layout_drag_offset := Vector2.ZERO
var layout_dragging := false
var layout_bar: PanelContainer
var layout_selected_label: Label
var layout_size_slider: HSlider
var layout_alpha_slider: HSlider
var layout_highlight: Panel
var interact_btn: Button
var toast_label: Label
var action_panel: PanelContainer
var settings_panel: PanelContainer
var tv_panel: PanelContainer
var viewer: Control
var viewer_tex: TextureRect
var viewer_index := 0
var viewer_scale := 1.0
var viewer_offset := Vector2.ZERO
var viewer_touches := {}
var guide_panel: PanelContainer
var guide_step := 0
var photo_bar: HBoxContainer
var photo_mode := false
var hud_controls: Array = []

const GUIDE_STEPS := [
    "欢迎来到图片墙小房间！\n左手摇杆走动，右手拖动转视角。",
    "右下大按钮跳跃，旁边蹲下；点「动作」可以挥手、比心、跳舞等；走近沙发、台灯、电视、猫会出现互动按钮。",
    "点墙上的画可以放大看原图；点右上角「菜单」→「换图」从相册选照片挂上墙（可多选）。",
    "点电视或走近电视打开遥控器，可以换自己的视频、上下集切换。",
    "「菜单」→「设置」可以换装、换发型、换房间主题、天气、画质、灵敏度，还能拖动调整按钮布局。祝玩得开心！",
]
const ACTIONS := [
    ["wave", "挥手"], ["heart", "比心"], ["dance", "跳舞"], ["spin", "转圈"],
    ["crouch", "蹲下"], ["clap", "鼓掌"], ["bow", "鞠躬"], ["stretch", "伸懒腰"],
    ["point", "指画"], ["jump", "跳跃"],
]

func _ready() -> void:
    load_settings()
    for d in [GALLERY_DIR, VIDEO_DIR, MUSIC_DIR]:
        DirAccess.make_dir_recursive_absolute(d)
    build_world()
    build_ui()
    load_gallery()
    load_video_list()
    apply_all_settings()
    play_current_video()
    if music_path != "" and FileAccess.file_exists(music_path):
        load_music(music_path, false)
    if not settings.guide_done:
        show_guide()

func build_world() -> void:
    room = RoomBuilder.new()
    add_child(room)
    character = RoomCharacter.new()
    character.position = char_pos
    character.rotation.y = cam_yaw
    add_child(character)
    cat = RoomCat.new()
    cat.position = Vector3(-1.6, 0, 0.6)
    add_child(cat)
    camera = Camera3D.new()
    camera.fov = 62.0
    camera.near = 0.05
    camera.far = 60.0
    add_child(camera)
    camera.current = true
    # 电视 SubViewport（OGV 播放）
    tv_viewport = SubViewport.new()
    tv_viewport.size = Vector2i(960, 540)
    tv_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    add_child(tv_viewport)
    var bg := ColorRect.new()
    bg.color = Color(0.03, 0.03, 0.05)
    bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    tv_viewport.add_child(bg)
    tv_bg_rect = TextureRect.new()
    tv_bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
    tv_bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    tv_bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
    tv_bg_rect.modulate = Color(1, 1, 1, 0.45)
    tv_viewport.add_child(tv_bg_rect)
    tv_player = VideoStreamPlayer.new()
    tv_player.expand = true
    tv_player.loop = true
    tv_player.finished.connect(_on_tv_finished)
    tv_viewport.add_child(tv_player)
    if Engine.has_singleton("RoomVideo"):
        tv_plugin = Engine.get_singleton("RoomVideo")
        if tv_plugin.has_signal("files_picked"):
            tv_plugin.files_picked.connect(_on_plugin_files_picked)
    music_player = AudioStreamPlayer.new()
    add_child(music_player)
    weather_player = AudioStreamPlayer.new()
    weather_player.volume_db = -16.0
    add_child(weather_player)

# ---------------- 设置持久化 ----------------
func load_settings() -> void:
    var migrated := false
    if FileAccess.file_exists(SETTINGS_PATH):
        var f := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
        var data = JSON.parse_string(f.get_as_text())
        if data is Dictionary:
            for k in data.keys():
                settings[k] = data[k]
            # 一次性迁移：旧版默认 quality=1（0.85 渲染比例）导致画面糊，
            # 无 settings_version 的旧存档把 quality=1 提升到 2（高清全分辨率）。
            # 用户之后手动改回均衡不会再被迁移（version 已写入）。
            if not data.has("settings_version"):
                if int(settings.quality) == 1:
                    settings.quality = 2
                settings.settings_version = 1
                migrated = true
    # 数值钳制，防止旧存档/手改 JSON 让设置行越界
    settings.quality = clampi(int(settings.quality), 0, 2)
    settings.joy_sens = clampi(int(settings.get("joy_sens", 1)), 0, 2)
    settings.cam_sens = clampi(int(settings.get("cam_sens", 1)), 0, 2)
    if not (settings.get("hud_layout") is Dictionary):
        settings.hud_layout = {}
    first_person = bool(settings.first_person)
    music_path = str(settings.music_path)
    video_index = int(settings.video_index)
    if migrated:
        save_settings()

func save_settings() -> void:
    settings.first_person = first_person
    settings.music_path = music_path
    settings.video_index = video_index
    var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
    f.store_string(JSON.stringify(settings))

func apply_all_settings() -> void:
    character.set_outfit(int(settings.outfit))
    character.set_hairstyle(int(settings.hairstyle))
    room.set_theme(int(settings.theme))
    room.set_daytime(bool(settings.daytime))
    room.set_lamp(bool(settings.lamp))
    room.set_curtains(bool(settings.curtains))
    room.set_weather(int(settings.weather))
    cat.visible = bool(settings.cat)
    cat.set_active(bool(settings.cat))
    apply_quality(int(settings.quality))
    apply_weather_audio()

func apply_quality(q: int) -> void:
    # 兼容 GL Compatibility 与 Mobile 渲染器：只用 Viewport 级 MSAA/渲染比例
    # 和 RenderingServer 阴影图集尺寸（两种渲染器都支持；Mobile 下 MSAA 为
    # 硬件 MSAA，阴影图集同理生效）。不用 TAA/SSR 等 Forward+ 专属项。
    var vp := get_viewport()
    match q:
        0:  # 流畅
            vp.scaling_3d_scale = 0.65
            vp.msaa_3d = Viewport.MSAA_DISABLED
            RenderingServer.directional_shadow_atlas_set_size(1024, false)
        1:  # 均衡
            vp.scaling_3d_scale = 0.85
            vp.msaa_3d = Viewport.MSAA_2X
            RenderingServer.directional_shadow_atlas_set_size(2048, false)
        _:  # 高清（默认）：全分辨率 + MSAA 4x + 大阴影图集
            vp.scaling_3d_scale = 1.0
            vp.msaa_3d = Viewport.MSAA_4X
            RenderingServer.directional_shadow_atlas_set_size(4096, false)

func apply_weather_audio() -> void:
    var w := int(settings.weather)
    var path := ""
    if w == 1:
        path = "res://assets/audio/rain.ogg"
    elif w == 2:
        path = "res://assets/audio/snow_wind.ogg"
    if path == "" or not ResourceLoader.exists(path):
        weather_player.stop()
        return
    var stream = AudioStreamOggVorbis.load_from_file(path)
    if stream:
        stream.loop = true
        weather_player.stream = stream
        weather_player.play()

# ---------------- 移动与相机 ----------------
func _process(delta: float) -> void:
    if layout_editing:
        update_layout_highlight()
    update_movement(delta)
    update_camera(delta)
    update_interact_button()
    update_tv(delta)

# 摇杆灵敏度档位：[死区, 非线性曲线指数]。满推永远能跑满，
# 低档只是小/中推更细腻（指数大），高档更跟手（指数小、死区小）。
const JOY_SENS := [[0.16, 2.0], [0.12, 1.6], [0.08, 1.25]]
const CAM_SENS := [0.65, 1.0, 1.45]
const WALK_SPEED := 1.4
const RUN_SPEED := 2.8

## 摇杆原始输入 -> 整形后输入：死区重映射 + 非线性曲线，方向不变。
## 整形后模长 s：速度 = RUN_SPEED * s（小推慢走、约七成推=走、满推=跑）。
func shaped_joy_input(raw: Vector2) -> Vector2:
    var mag := raw.length()
    if mag < 0.001:
        return Vector2.ZERO
    var cfg: Array = JOY_SENS[clampi(int(settings.joy_sens), 0, 2)]
    var dead: float = cfg[0]
    if mag <= dead:
        return Vector2.ZERO
    var t := clampf((mag - dead) / (1.0 - dead), 0.0, 1.0)
    var shaped := pow(t, float(cfg[1]))
    return raw / mag * shaped

func update_movement(delta: float) -> void:
    if sitting:
        move_vel = Vector3.ZERO
        character.move_speed = 0.0
        character.grounded = true
        return
    var shaped := shaped_joy_input(move_input)
    # 键盘（桌面调试）：模长 1 = 跑，与摇杆同一套速度/转身手感
    var kb := Vector2(
        Input.get_axis("ui_left", "ui_right"),
        Input.get_axis("ui_up", "ui_down"))
    if kb.length() > 0.1:
        shaped = kb.limit_length(1.0)
    # 方向以镜头朝向为基准：推上=朝镜头前方走，推右=朝镜头右方走。
    # 用阻尼后的实际镜头角（屏幕上看到的方向），转镜头后方向不乱。
    var fwd := Vector3(-sin(cam_yaw), 0, -cos(cam_yaw))
    var right := Vector3(cos(cam_yaw), 0, -sin(cam_yaw))
    var target_vel := (right * shaped.x + fwd * -shaped.y) * RUN_SPEED
    # 起步/转向/停步加减速：向量 move_toward，响应快但不瞬移/不滑冰。
    # 有输入加速 14（约 0.2s 到满速），松手减速 18（滑停约 0.22m，短而稳）。
    var rate := 14.0 if shaped.length() > 0.01 else 18.0
    move_vel = move_vel.move_toward(target_vel, rate * delta)
    if move_vel.length() < 0.02 and shaped.length() <= 0.01:
        move_vel = Vector3.ZERO
    char_pos += move_vel * delta
    # 转身：朝实际速度方向平滑转，限速 10 rad/s 防瞬转抽搐，
    # 小角度直接贴合防抖，低速不转（停步保持朝向）。
    var speed := move_vel.length()
    if speed > 0.15:
        var target_yaw := atan2(-move_vel.x, -move_vel.z)
        var diff := wrapf(target_yaw - character.rotation.y, -PI, PI)
        if absf(diff) < 0.01:
            character.rotation.y = target_yaw
        else:
            var w := 1.0 - exp(-12.0 * delta)
            var step := clampf(diff * w, -10.0 * delta, 10.0 * delta)
            character.rotation.y += step
    # 重力/跳跃
    if not grounded or char_pos.y > 0.0:
        vel_y -= 9.8 * delta
        char_pos.y += vel_y * delta
        if char_pos.y <= 0.0:
            char_pos.y = 0.0
            vel_y = 0.0
            grounded = true
    resolve_collisions()
    character.position = char_pos
    character.move_speed = speed if grounded else 0.0
    character.grounded = grounded

# 家具碰撞体（XZ 平面，坐标与 room.gd 摆位一致）：
# AABB: [min_x, min_z, max_x, max_z]；圆: [cx, cz, r]。人物半径 0.22。
const CHAR_RADIUS := 0.22
const OBSTACLE_BOXES := [
    [-0.05, -1.42, 0.95, 1.42],    # 三人沙发（中心 x0.45，长轴沿 z）
    [1.46, -0.64, 2.10, 0.64],     # 茶几
    [2.94, -1.48, 3.50, 1.48],     # 电视柜
    [-3.50, 1.02, -3.08, 2.46],    # 书架（西墙）
    [-1.95, 2.58, -0.05, 2.80],    # 窗下暖气片
    [-3.50, -2.80, -2.72, -1.98],  # 西北大绿植
    [2.72, -2.80, 3.50, -2.00],    # 东北大绿植
    [0.72, 2.08, 1.32, 2.68],      # 窗边绿植
    [-3.50, -1.25, -2.75, -0.65],  # 西墙绿植
    [2.75, 1.55, 3.50, 2.50],      # 东南扶手椅/音响区
]
const OBSTACLE_CIRCLES := [
    [0.45, 1.68, 0.34],            # 圆边几
    [2.42, 2.02, 0.62],            # 单人扶手椅（斜放，圆近似）
    [-0.62, -1.88, 0.20],          # 落地灯
    [-0.28, 1.05, 0.30],           # 收纳篮
    [3.14, -1.78, 0.24],           # 音响（北）
    [3.14, 1.78, 0.24],            # 音响（南）
    [-3.02, -2.28, 0.34],          # 西北绿植
    [3.02, -2.30, 0.30],           # 东北绿植
    [1.02, 2.38, 0.26],            # 窗边绿植
    [-3.05, -0.95, 0.22],          # 西墙绿植
]

## 碰撞解算：逐轴/最近点推出，沿墙/沿家具滑动而非卡死；
## 多个障碍迭代两遍解墙角夹角，最后钳房间边界兜底脱困。
func resolve_collisions() -> void:
    var p := Vector2(char_pos.x, char_pos.z)
    for _pass in 2:
        for b in OBSTACLE_BOXES:
            var closest := Vector2(clampf(p.x, b[0], b[2]), clampf(p.y, b[1], b[3]))
            var d := p - closest
            var dist := d.length()
            if dist >= CHAR_RADIUS:
                continue
            if dist > 0.0001:
                p = closest + d / dist * CHAR_RADIUS
            else:
                # 中心已进盒内：从穿透最浅的一边推出
                var pushes := [
                    [p.x - b[0], Vector2(b[0] - CHAR_RADIUS, p.y)],
                    [b[2] - p.x, Vector2(b[2] + CHAR_RADIUS, p.y)],
                    [p.y - b[1], Vector2(p.x, b[1] - CHAR_RADIUS)],
                    [b[3] - p.y, Vector2(p.x, b[3] + CHAR_RADIUS)],
                ]
                pushes.sort_custom(func(a, c): return a[0] < c[0])
                p = pushes[0][1]
        for c in OBSTACLE_CIRCLES:
            var center := Vector2(c[0], c[1])
            var d := p - center
            var min_dist: float = c[2] + CHAR_RADIUS
            var dist := d.length()
            if dist >= min_dist:
                continue
            if dist > 0.0001:
                p = center + d / dist * min_dist
            else:
                p = center + Vector2(min_dist, 0)
    var bnd: Rect2 = room.room_bounds
    p.x = clampf(p.x, bnd.position.x, bnd.position.x + bnd.size.x)
    p.y = clampf(p.y, bnd.position.y, bnd.position.y + bnd.size.y)
    char_pos.x = p.x
    char_pos.z = p.y

func do_jump() -> void:
    if sitting or not grounded:
        return
    grounded = false
    vel_y = 3.6
    character.play_action("jump")


# 镜头避障盒（3D AABB: min, max）：墙/窗帘/家具/绿植/吊灯。
# 第三人称镜头沿 target->desired 线段求最近交点并提前停住，
# 贴墙贴家具转镜头不再穿进模型内部。
const CAMERA_BOXES := [
    [Vector3(-3.60, 0.0, -2.90), Vector3(-3.42, 3.10, 2.90)],   # 西墙
    [Vector3(3.42, 0.0, -2.90), Vector3(3.60, 3.10, 2.90)],     # 东墙/电视墙
    [Vector3(-3.60, 0.0, -2.90), Vector3(3.60, 3.10, -2.72)],   # 北墙图片墙
    [Vector3(-3.60, 0.0, 2.52), Vector3(3.60, 3.10, 2.90)],     # 南墙+窗帘
    [Vector3(-0.10, 0.0, -1.48), Vector3(1.00, 1.18, 1.48)],    # 三人沙发
    [Vector3(1.40, 0.0, -0.70), Vector3(2.16, 0.62, 0.70)],     # 茶几
    [Vector3(2.88, 0.0, -1.54), Vector3(3.56, 1.05, 1.54)],     # 电视柜
    [Vector3(-3.56, 0.0, 0.96), Vector3(-3.02, 2.05, 2.52)],    # 书架
    [Vector3(1.82, 0.0, 1.42), Vector3(3.02, 1.18, 2.62)],      # 扶手椅
    [Vector3(-3.40, 0.0, -2.66), Vector3(-2.64, 1.75, -1.90)],  # 西北绿植
    [Vector3(2.64, 0.0, -2.68), Vector3(3.40, 1.55, -1.92)],    # 东北绿植
    [Vector3(0.64, 0.0, 2.00), Vector3(1.40, 1.35, 2.76)],      # 窗边绿植
    [Vector3(-3.44, 0.0, -1.33), Vector3(-2.66, 1.15, -0.57)],  # 西墙绿植
    [Vector3(-0.86, 0.0, -2.12), Vector3(-0.38, 1.75, -1.64)],  # 落地灯
    [Vector3(2.92, 0.0, -2.00), Vector3(3.36, 1.25, -1.56)],    # 音响北
    [Vector3(2.92, 0.0, 1.56), Vector3(3.36, 1.25, 2.00)],      # 音响南
    [Vector3(0.10, 0.0, 1.34), Vector3(0.80, 0.72, 2.02)],      # 圆边几
    [Vector3(-0.62, 0.0, 0.72), Vector3(0.06, 0.55, 1.38)],     # 收纳篮
    [Vector3(-3.60, 2.78, -2.90), Vector3(3.60, 3.20, 2.90)],   # 天花/房梁
    [Vector3(-3.60, -0.20, -2.90), Vector3(3.60, 0.06, 2.90)],  # 地面
]

## 线段 from->to 与避障盒（膨胀 radius）求最近进入点，返回钳制后终点。
## 起点已在盒内时沿线段退回最小距离外（贴家具时镜头拉到人物头顶附近）。
func clamp_camera_segment(from_pos: Vector3, to_pos: Vector3, radius := 0.16) -> Vector3:
    var dir := to_pos - from_pos
    var length := dir.length()
    if length < 0.001:
        return to_pos
    var best_t := 1.0
    for box in CAMERA_BOXES:
        var bmin: Vector3 = box[0] - Vector3.ONE * radius
        var bmax: Vector3 = box[1] + Vector3.ONE * radius
        var tmin := 0.0
        var tmax := 1.0
        var hit := true
        for axis in 3:
            var o := from_pos[axis]
            var d := dir[axis]
            if absf(d) < 0.00001:
                if o < bmin[axis] or o > bmax[axis]:
                    hit = false
                    break
            else:
                var inv := 1.0 / d
                var t1 := (bmin[axis] - o) * inv
                var t2 := (bmax[axis] - o) * inv
                if t1 > t2:
                    var tmp := t1; t1 = t2; t2 = tmp
                tmin = maxf(tmin, t1)
                tmax = minf(tmax, t2)
                if tmin > tmax:
                    hit = false
                    break
        if hit and tmax >= 0.0 and tmin < best_t:
            # tmin<=0 表示起点在盒内/贴盒：只允许退到很近处
            best_t = maxf(tmin, 0.0)
    if best_t >= 1.0:
        return to_pos
    # 在交点前留 6cm，并保证距注视点至少 0.32m（再近就藏人物）
    var allowed := maxf(best_t * length - 0.06, minf(0.32, length))
    return from_pos + dir / length * allowed

func update_camera(delta: float) -> void:
    # 镜头角阻尼：拖动改目标角，实际角以约 20/s 指数跟随，
    # 跟手（延迟 <50ms）但滤掉手指抖动，不飘。
    var w := 1.0 - exp(-20.0 * delta)
    cam_yaw = lerp_angle(cam_yaw, cam_yaw_target, w)
    cam_pitch = lerpf(cam_pitch, cam_pitch_target, w)
    var head_h := 1.18 if sitting else 1.52
    if first_person:
        character.visible = false
        var eye := char_pos + Vector3(0, head_h, 0)
        if sitting:
            eye = character.position + Vector3(0, head_h, 0)
        eye.x = clampf(eye.x, -3.28, 3.28)
        eye.y = clampf(eye.y, 0.35, 2.72)
        eye.z = clampf(eye.z, -2.50, 2.50)
        camera.position = eye
        camera.rotation = Vector3(cam_pitch, cam_yaw, 0)
        return
    # 第三人称（参照对局手感）：距离约 2.4m、镜头略高于人物、
    # 注视点抬高使人物落在画面偏下，不挡前方视野。
    var target: Vector3 = character.position + Vector3(0, 1.38, 0)
    var dist := 2.1 if sitting else 2.45
    var offset := Vector3(
        sin(cam_yaw) * cos(cam_pitch),
        -sin(cam_pitch) + 0.22,
        cos(cam_yaw) * cos(cam_pitch)) * dist
    var desired := target + offset
    # 镜头不穿墙：钳在房间内（贴墙时沿墙滑、距离自动缩短）
    desired.x = clampf(desired.x, -3.26, 3.26)
    desired.y = clampf(desired.y, 0.38, 2.66)
    desired.z = clampf(desired.z, -2.44, 2.44)
    desired = clamp_camera_segment(target, desired)
    if camera.position == Vector3.ZERO:
        camera.position = desired
    else:
        # 跟随阻尼后再次避障：过渡路径也不许穿墙/家具/绿植
        var smoothed := camera.position.lerp(desired, 1.0 - exp(-10.0 * delta))
        camera.position = clamp_camera_segment(target, smoothed)
    camera.look_at(character.position + Vector3(0, 1.60, 0), Vector3.UP)
    # 贴墙镜头被压到人物身上时隐藏人物防穿模闪烁（带迟滞）
    var cam_dist := camera.position.distance_to(target)
    if character.visible and cam_dist < 0.55:
        character.visible = false
    elif not character.visible and cam_dist > 0.70:
        character.visible = true

func toggle_first_person() -> void:
    # 切换不跳方向：镜头角/目标角/速度/人物朝向全部保留，
    # 一三人称共用同一套移动与转身手感。
    first_person = not first_person
    if not first_person:
        character.visible = true
        camera.position = Vector3.ZERO  # 下一帧直接落到第三人称机位，不飞掠
    save_settings()
    toast("第一人称" if first_person else "第三人称")

# ---------------- 触摸输入 ----------------
## 输入分工（多点触控互不干扰）：
## - emulate_mouse_from_touch=true：触摸同时生成鼠标事件给 Button。
##   触摸处理放在 _input（GUI 之前）：按下时先查是否落在可见按钮/面板上，
##   落上就不启动摇杆/镜头/点按（按钮触摸不抢摇杆/镜头，GUI 正常收到按下）；
##   已跟踪的拖动按 ID 全程处理，手指滑过按钮/面板也不会被 GUI 吞掉卡住。
## - 鼠标事件一律忽略（桌面靠 emulate_touch_from_mouse 转成触摸事件走同一路径）。
## - 左下区域触点 = 摇杆（浮动摇杆，落点即中心），其余空白 = 镜头拖动，
##   两者按触摸 ID 分开跟踪，可同时边跑边转镜头；第三指点按钮不影响前两者。

func _input(event: InputEvent) -> void:
    if layout_editing:
        handle_layout_edit_input(event)
        return
    if viewer.visible:
        handle_viewer_input(event)
        return
    if event is InputEventScreenTouch:
        var t := event as InputEventScreenTouch
        var vp_size := get_viewport().get_visible_rect().size
        if t.pressed:
            if is_position_over_gui(t.position):
                return
            if t.position.x < vp_size.x * 0.42 and t.position.y > vp_size.y * 0.38 and joy_touch_id == -1:
                joy_touch_id = t.index
                # 浮动摇杆：底座移到落点（钳在左下区内），推哪走哪不跳变
                var half := joy_base.size * 0.5
                var center := Vector2(
                    clampf(t.position.x, half.x + 8.0, vp_size.x * 0.42),
                    clampf(t.position.y, vp_size.y * 0.38, vp_size.y - half.y - 8.0))
                joy_base.position = center - half
                update_joystick(t.position)
            elif look_touch_id == -1:
                look_touch_id = t.index
                look_last = t.position
                tap_start = t.position
                tap_time = Time.get_ticks_msec() / 1000.0
        else:
            if t.index == joy_touch_id:
                joy_touch_id = -1
                move_input = Vector2.ZERO
                reset_joystick()
            if t.index == look_touch_id:
                look_touch_id = -1
                var dt := Time.get_ticks_msec() / 1000.0 - tap_time
                if dt < 0.35 and t.position.distance_to(tap_start) < 24.0:
                    handle_tap(t.position)
    elif event is InputEventScreenDrag:
        var dr := event as InputEventScreenDrag
        if dr.index == joy_touch_id or dr.index == look_touch_id:
            get_viewport().set_input_as_handled()
        if dr.index == joy_touch_id:
            update_joystick(dr.position)
        elif dr.index == look_touch_id:
            # 镜头拖动：横滑转视角、竖滑俯仰；灵敏度单独可调，
            # 单事件位移钳制防手指跳点甩镜头，目标角由 update_camera 阻尼。
            var rel := dr.relative.limit_length(64.0)
            var sens: float = CAM_SENS[clampi(int(settings.cam_sens), 0, 2)]
            cam_yaw_target -= rel.x * 0.0034 * sens
            cam_pitch_target = clampf(cam_pitch_target - rel.y * 0.0028 * sens, -0.85, 0.75)
            look_last = dr.position
    elif event is InputEventKey and event.pressed and not event.echo:
        match event.keycode:
            KEY_V:
                toggle_first_person()
            KEY_SPACE:
                do_jump()
            KEY_F:
                press_interact()
            KEY_C:
                do_crouch()

## 触点是否落在可见的按钮/面板/滚动区上（这些区域的触摸归 GUI，
## 不启动摇杆/镜头/点按，避免与 Button 的 pressed 双触发）。
func is_position_over_gui(pos: Vector2) -> bool:
    return _gui_hit(ui_layer, pos)

func _gui_hit(node: Node, pos: Vector2) -> bool:
    for child in node.get_children():
        if child is Control:
            var c := child as Control
            if not c.visible:
                continue
            if c.mouse_filter != Control.MOUSE_FILTER_IGNORE \
                    and c.get_global_rect().has_point(pos) \
                    and (c is Button or c is PanelContainer or c is ScrollContainer):
                return true
            if _gui_hit(c, pos):
                return true
    return false

func update_joystick(pos: Vector2) -> void:
    var center: Vector2 = joy_base.global_position + joy_base.size * 0.5
    var offset := pos - center
    var max_r := joy_base.size.x * 0.36
    if offset.length() > max_r:
        offset = offset.normalized() * max_r
    joy_knob.position = joy_base.position + joy_base.size * 0.5 + offset - joy_knob.size * 0.5
    move_input = offset / max_r
    # 坐沙发时推杆站起：用整形后模长判断，死区内小推不误站起，
    # 灵敏度档位下阈值一致（整形模长 > 0.18 约等于中推）。
    if sitting and shaped_joy_input(move_input).length() > 0.18:
        stand_up()

func reset_joystick() -> void:
    joy_base.position = joy_home_pos
    joy_knob.position = joy_base.position + joy_base.size * 0.5 - joy_knob.size * 0.5

func do_crouch() -> void:
    if sitting:
        return
    character.play_action("crouch")

func handle_tap(pos: Vector2) -> void:
    if photo_mode:
        return
    # 点画 -> 看原图（按屏幕投影距离）
    var best := -1
    var best_d := 110.0
    for i in PICTURE_COUNT:
        var wp: Vector3 = room.get_picture_transform(i).origin
        if camera.is_position_behind(wp):
            continue
        var sp := camera.unproject_position(wp)
        var d := sp.distance_to(pos)
        if d < best_d:
            best_d = d
            best = i
    if best >= 0:
        open_viewer(best)
        return
    # 点电视 -> 遥控器
    if not camera.is_position_behind(room.tv_pos):
        if camera.unproject_position(room.tv_pos).distance_to(pos) < 150.0:
            tv_panel.visible = not tv_panel.visible
            return
    # 点猫 -> 摸猫
    if cat.visible and not camera.is_position_behind(cat.position + Vector3(0, 0.3, 0)):
        if camera.unproject_position(cat.position + Vector3(0, 0.3, 0)).distance_to(pos) < 90.0:
            pet_cat()

# ---------------- 图片墙 ----------------
func load_gallery() -> void:
    gallery_paths.clear()
    for i in PICTURE_COUNT:
        var found := ""
        for ext in ["jpg", "jpeg", "png", "webp", "heic", "heif"]:
            var p := "%s/slot_%02d.%s" % [GALLERY_DIR, i, ext]
            if FileAccess.file_exists(p):
                found = p
                break
        gallery_paths.append(found)
        refresh_picture(i)

func refresh_picture(i: int) -> void:
    var path: String = gallery_paths[i]
    if path != "":
        var img := Image.load_from_file(to_abs_path(path))
        if img:
            var wall := img.duplicate() as Image
            var max_side := 1024
            if max(wall.get_width(), wall.get_height()) > max_side:
                var s: float = float(max_side) / max(wall.get_width(), wall.get_height())
                wall.resize(int(wall.get_width() * s), int(wall.get_height() * s), Image.INTERPOLATE_LANCZOS)
            room.set_picture(i, ImageTexture.create_from_image(wall))
            return
    var def_path := "res://assets/textures/painting_%02d.png" % i
    if ResourceLoader.exists(def_path):
        room.set_picture(i, load(def_path))


## 统一选文件入口：安卓走插件自带选择器（复制到 user://imports 后回调
## 绝对路径），桌面/无插件走 DisplayServer。kind: picture/video/music，
## picture_single 表示查看器换单张（pending_pick_slot 记槽位）。
func start_pick(kind: String, multiple: bool) -> void:
    if tv_plugin != null and tv_plugin.has_method("pick_files"):
        var dest_dir := to_abs_path("user://imports")
        DirAccess.make_dir_recursive_absolute(dest_dir)
        toast("正在打开相册…")
        if bool(tv_plugin.pick_files(kind, dest_dir, multiple)):
            return
        var err := plugin_copy_error()
        toast("打开相册失败" + (("：" + err) if err != "" else "，请重试"))
        return
    match kind:
        "picture", "picture_single":
            if multiple:
                pick_pictures_dialog()
            else:
                pick_single_picture_dialog()
        "video":
            pick_videos_dialog()
        "music":
            pick_music_dialog()

func plugin_copy_error() -> String:
    if tv_plugin != null and tv_plugin.has_method("get_last_copy_error"):
        return str(tv_plugin.get_last_copy_error())
    return ""

func _on_plugin_files_picked(kind: String, joined_paths: String, error: String) -> void:
    var paths := PackedStringArray()
    for line in joined_paths.split("\n"):
        if line.strip_edges() != "":
            paths.append(line.strip_edges())
    if paths.is_empty():
        if error != "":
            toast("导入失败：" + error)
        return
    match kind:
        "picture":
            _on_pictures_picked(true, paths, 0)
        "picture_single":
            var slot := pending_pick_slot
            pending_pick_slot = -1
            if slot >= 0 and import_picture_slot(slot, paths[0]):
                viewer_index = slot
                update_viewer_image()
                toast("已换上新照片")
            else:
                toast("照片导入失败，旧图保留：" + last_import_error)
        "video":
            _on_videos_picked(true, paths, 0)
        "music":
            _on_music_picked(true, paths, 0)
    if error != "":
        toast("有文件导入失败：" + error)

func pick_pictures() -> void:
    start_pick("picture", true)

func pick_pictures_dialog() -> void:
    var filters := PackedStringArray(["*.jpg,*.jpeg,*.png,*.webp;图片;image/jpeg,image/png,image/webp"])
    DisplayServer.file_dialog_show("选择照片（可多选）", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, filters, _on_pictures_picked)

func _on_pictures_picked(status: bool, paths: PackedStringArray, _idx: int) -> void:
    if not status or paths.is_empty():
        return
    var ok_count := 0
    for n in paths.size():
        var slot := n % PICTURE_COUNT
        if import_picture_slot(slot, paths[n]):
            ok_count += 1
    if ok_count == 0:
        toast("照片导入失败：" + last_import_error)
    elif ok_count < paths.size():
        toast("已换上 %d 张，%d 张导入失败" % [ok_count, paths.size() - ok_count])
    else:
        toast("已换上 %d 张照片" % ok_count)

## 把一张照片导入画廊槽位。复制成功后才删旧槽位文件；
## 失败时旧图原样保留，返回 false（调用方 toast 报错，不假成功）。
func import_picture_slot(slot: int, src: String) -> bool:
    var ext := infer_extension(src, ["jpg", "jpeg", "png", "webp", "heic", "heif"], "jpg")
    var dest := "%s/slot_%02d.%s" % [GALLERY_DIR, slot, ext]
    var staging := "%s/.staging_%02d.%s" % [GALLERY_DIR, slot, ext]
    if not copy_file(src, staging):
        return false
    var probe := Image.load_from_file(to_abs_path(staging))
    if probe == null or probe.get_width() <= 0:
        DirAccess.remove_absolute(to_abs_path(staging))
        last_import_error = "E_DECODE: 这张图读不出来（%s 格式可能不支持）" % ext
        return false
    if FileAccess.file_exists(dest):
        DirAccess.remove_absolute(to_abs_path(dest))
    if DirAccess.rename_absolute(to_abs_path(staging), to_abs_path(dest)) != OK:
        last_import_error = "E_SAVE: 保存到画廊失败"
        return false
    for e in ["jpg", "jpeg", "png", "webp", "heic", "heif"]:
        var old := "%s/slot_%02d.%s" % [GALLERY_DIR, slot, e]
        if old != dest and FileAccess.file_exists(old):
            DirAccess.remove_absolute(old)
    gallery_paths[slot] = dest
    refresh_picture(slot)
    return true

## 扩展名推断：路径扩展名 -> 插件查到的显示名扩展名 -> MIME 类型 -> 兜底。
## content:// URI 本身通常没有扩展名，必须靠显示名/MIME。
func infer_extension(src: String, allowed: Array, fallback: String) -> String:
    var ext := src.get_extension().to_lower()
    if ext in allowed:
        return ext
    if tv_plugin != null and tv_plugin.has_method("get_display_name"):
        var display_name := str(tv_plugin.get_display_name(src))
        ext = display_name.get_extension().to_lower()
        if ext in allowed:
            return ext
    if tv_plugin != null and tv_plugin.has_method("get_mime_type"):
        var mime := str(tv_plugin.get_mime_type(src)).to_lower()
        var mime_ext := {
            "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp",
            "video/mp4": "mp4", "video/quicktime": "mov",
            "video/x-matroska": "mkv", "video/webm": "webm",
            "video/ogg": "ogv", "audio/mpeg": "mp3", "audio/ogg": "ogg",
            "audio/wav": "wav", "audio/x-wav": "wav", "audio/mp4": "m4a",
        }
        if mime_ext.has(mime) and str(mime_ext[mime]) in allowed:
            return str(mime_ext[mime])
    return fallback

## 源文件的显示名（content:// 走插件查 OpenableColumns，其余取文件名）。
func source_display_name(src: String) -> String:
    if src.begins_with("content://") and tv_plugin != null \
            and tv_plugin.has_method("get_display_name"):
        var n := str(tv_plugin.get_display_name(src))
        if n != "":
            return n
    return src.get_file()

## user:// 相对路径 -> 绝对文件系统路径（插件/MediaCodec 只认绝对路径）。
func to_abs_path(path: String) -> String:
    if path.begins_with("user://"):
        return OS.get_user_data_dir() + "/" + path.trim_prefix("user://")
    return ProjectSettings.globalize_path(path)

## 复制文件到 dest（user:// 路径）。content:// 走插件 ContentResolver
## 流式复制，普通路径走 FileAccess 分块复制（大视频不整读进内存）。
## 先写 dest + ".part" 临时文件，成功且非空才替换 dest；
## 失败删除残片并返回 false，dest 原文件不受影响。
func copy_file(src: String, dest: String) -> bool:
    last_import_error = ""
    var dest_abs := to_abs_path(dest)
    DirAccess.make_dir_recursive_absolute(dest_abs.get_base_dir())
    var part_abs := dest_abs + ".part"
    if FileAccess.file_exists(part_abs):
        DirAccess.remove_absolute(part_abs)
    var ok := false
    if src.begins_with("content://"):
        if tv_plugin != null and tv_plugin.has_method("copy_uri_to_file"):
            ok = bool(tv_plugin.copy_uri_to_file(src, part_abs))
            if not ok:
                last_import_error = plugin_copy_error()
                if last_import_error == "":
                    last_import_error = "E_COPY: 相册文件复制失败"
        else:
            last_import_error = "E_NO_PLUGIN: 媒体插件未加载"
    else:
        var fin := FileAccess.open(src, FileAccess.READ)
        if fin == null:
            last_import_error = "E_OPEN: 打不开选中文件（%s）" % src.get_file()
        if fin != null:
            var fout := FileAccess.open(part_abs, FileAccess.WRITE)
            if fout != null:
                ok = true
                while not fin.eof_reached():
                    var chunk := fin.get_buffer(1024 * 1024)
                    if chunk.is_empty():
                        break
                    fout.store_buffer(chunk)
                fout.close()
            fin.close()
    if ok:
        var check := FileAccess.open(part_abs, FileAccess.READ)
        ok = check != null and check.get_length() > 0
        if check != null:
            check.close()
    if not ok:
        if last_import_error == "":
            last_import_error = "E_EMPTY: 选中的文件是空的或复制中断"
        if FileAccess.file_exists(part_abs):
            DirAccess.remove_absolute(part_abs)
        return false
    if FileAccess.file_exists(dest_abs):
        DirAccess.remove_absolute(dest_abs)
    var renamed := DirAccess.rename_absolute(part_abs, dest_abs) == OK
    if not renamed:
        last_import_error = "E_SAVE: 保存文件失败"
    return renamed

func pick_single_picture_dialog() -> void:
    var slot := pending_pick_slot
    var filters := PackedStringArray(["*.jpg,*.jpeg,*.png,*.webp;图片;image/jpeg,image/png,image/webp"])
    DisplayServer.file_dialog_show("选择照片", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters,
        func(status: bool, paths: PackedStringArray, _i: int) -> void:
            if status and not paths.is_empty():
                if import_picture_slot(slot, paths[0]):
                    update_viewer_image()
                    toast("已换上新照片")
                else:
                    toast("照片导入失败，旧图保留：" + last_import_error)
            elif status:
                toast("没有选中照片"))


# 原图查看器
func open_viewer(i: int) -> void:
    viewer_index = i
    viewer_scale = 1.0
    viewer_offset = Vector2.ZERO
    update_viewer_image()
    viewer.visible = true

func update_viewer_image() -> void:
    var path: String = gallery_paths[viewer_index]
    if path == "":
        path = "res://assets/textures/painting_%02d.png" % viewer_index
    if path.begins_with("res://"):
        viewer_tex.texture = load(path)
    else:
        var img := Image.load_from_file(to_abs_path(path))
        if img:
            viewer_tex.texture = ImageTexture.create_from_image(img)
    apply_viewer_transform()

func apply_viewer_transform() -> void:
    var vp := get_viewport().get_visible_rect().size
    viewer_tex.size = vp
    viewer_tex.position = viewer_offset
    viewer_tex.scale = Vector2.ONE * viewer_scale
    viewer_tex.pivot_offset = vp * 0.5

func handle_viewer_input(event: InputEvent) -> void:
    if event is InputEventScreenTouch:
        var t := event as InputEventScreenTouch
        if t.pressed:
            viewer_touches[t.index] = t.position
        else:
            var was_single := viewer_touches.size() == 1
            var start_pos: Vector2 = viewer_touches.get(t.index, t.position)
            viewer_touches.erase(t.index)
            if was_single and viewer_scale <= 1.01:
                var dx := t.position.x - start_pos.x
                if dx < -70:
                    viewer_index = (viewer_index + 1) % PICTURE_COUNT
                    update_viewer_image()
                elif dx > 70:
                    viewer_index = (viewer_index - 1 + PICTURE_COUNT) % PICTURE_COUNT
                    update_viewer_image()
    elif event is InputEventScreenDrag:
        var dr := event as InputEventScreenDrag
        var prev: Vector2 = viewer_touches.get(dr.index, dr.position)
        viewer_touches[dr.index] = dr.position
        if viewer_touches.size() == 2:
            var pts := viewer_touches.values()
            var prev_pts := [prev, pts[1] if pts[0] == dr.position else pts[0]]
            var d_now: float = pts[0].distance_to(pts[1])
            var d_prev: float = prev_pts[0].distance_to(prev_pts[1])
            if d_prev > 1.0:
                viewer_scale = clamp(viewer_scale * d_now / d_prev, 1.0, 5.0)
        elif viewer_scale > 1.01:
            viewer_offset += dr.relative
        apply_viewer_transform()

# ---------------- 电视视频 ----------------
func load_video_list() -> void:
    video_list.clear()
    var list_path := VIDEO_DIR + "/list.json"
    if FileAccess.file_exists(list_path):
        var data = JSON.parse_string(FileAccess.open(list_path, FileAccess.READ).get_as_text())
        if data is Array:
            for item in data:
                if item is Dictionary and FileAccess.file_exists(str(item.path)):
                    video_list.append(item)
    if video_list.is_empty():
        video_list.append({"path": "res://assets/video/default_tv.ogv", "name": "默认 · 海边日落"})
    video_index = clamp(video_index, 0, video_list.size() - 1)

func save_video_list() -> void:
    var f := FileAccess.open(VIDEO_DIR + "/list.json", FileAccess.WRITE)
    f.store_string(JSON.stringify(video_list))

func pick_videos() -> void:
    start_pick("video", true)

func pick_videos_dialog() -> void:
    var filters := PackedStringArray(["*.mp4,*.mov,*.mkv,*.webm,*.ogv;视频;video/mp4,video/quicktime,video/x-matroska,video/webm"])
    DisplayServer.file_dialog_show("选择视频（可多选）", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, filters, _on_videos_picked)

func _on_videos_picked(status: bool, paths: PackedStringArray, _idx: int) -> void:
    if not status or paths.is_empty():
        return
    var first_new := video_list.size()
    var fail_count := 0
    for src in paths:
        var fname := source_display_name(src)
        var ext := infer_extension(src, ["mp4", "mov", "mkv", "webm", "ogv"], "mp4")
        if fname == "" or fname.get_extension().to_lower() != ext:
            var base := fname.get_basename() if fname != "" else "video_%d" % Time.get_ticks_msec()
            fname = base + "." + ext
        fname = fname.replace("/", "_").replace("\\", "_")
        var dest := VIDEO_DIR + "/" + fname
        var n := 1
        while FileAccess.file_exists(dest):
            dest = VIDEO_DIR + "/" + fname.get_basename() + "_%d." % n + ext
            n += 1
        if copy_file(src, dest):
            video_list.append({"path": dest, "name": fname})
        else:
            fail_count += 1
    save_video_list()
    if video_list.size() > first_new:
        video_index = first_new
        play_current_video()
        toast("已添加视频，开始播放" if fail_count == 0
            else "已添加视频，%d 个导入失败" % fail_count)
    else:
        toast("视频导入失败：" + last_import_error)

func play_current_video() -> void:
    if video_list.is_empty():
        return
    video_index = clamp(video_index, 0, video_list.size() - 1)
    var path: String = video_list[video_index].path
    tv_paused = false
    stop_tv_players()
    if path.get_extension().to_lower() == "ogv":
        using_plugin_video = false
        var stream := VideoStreamTheora.new()
        stream.file = path
        tv_player.loop = video_list.size() <= 1  # 多集时靠 finished 轮播
        tv_player.stream = stream
        tv_player.volume_db = linear_to_db(max(0.001, float(settings.tv_volume)))
        tv_player.play()
        tv_playing = true
        room.set_tv_texture(tv_viewport.get_texture())
    elif tv_plugin != null:
        using_plugin_video = true
        tv_frame_size = Vector2i.ZERO
        tv_last_counter = -1
        tv_plugin.set_volume(float(settings.tv_volume))
        if tv_plugin.has_method("set_loop"):
            tv_plugin.set_loop(video_list.size() <= 1)
        # 插件/MediaCodec 只认绝对路径，user:// 相对路径会打不开
        var abs_path := to_abs_path(path)
        if not FileAccess.file_exists(abs_path):
            tv_playing = false
            toast("视频文件不存在，重新添加试试")
            save_settings()
            update_tv_panel()
            return
        tv_playing = bool(tv_plugin.play_video(abs_path))
        if not tv_playing:
            var perr := ""
            if tv_plugin.has_method("get_last_error"):
                perr = str(tv_plugin.get_last_error())
            toast("这个视频播放失败" + (("：" + perr) if perr != "" else "，换一个试试"))
    else:
        tv_playing = false
        toast("当前设备不支持播放这个格式的视频")
    save_settings()
    update_tv_panel()

func stop_tv_players() -> void:
    tv_player.stop()
    if tv_plugin != null:
        tv_plugin.stop_video()

func toggle_tv_pause() -> void:
    if using_plugin_video and tv_plugin != null and tv_playing and not tv_paused \
            and not bool(tv_plugin.is_playing()):
        play_current_video()  # 已播完，点播放=重播
        return
    if not tv_playing and not tv_paused:
        play_current_video()
        return
    tv_paused = not tv_paused
    if using_plugin_video and tv_plugin != null:
        if tv_paused:
            tv_plugin.pause_video()
        else:
            tv_plugin.resume_video()
    else:
        tv_player.paused = tv_paused
    update_tv_panel()

func tv_next(step: int) -> void:
    if video_list.is_empty():
        return
    video_index = (video_index + step + video_list.size()) % video_list.size()
    play_current_video()

func _on_tv_finished() -> void:
    if video_list.size() > 1:
        tv_next(1)

func update_tv(_delta: float) -> void:
    if using_plugin_video and tv_plugin != null and tv_playing and not tv_paused:
        var counter := int(tv_plugin.get_frame_counter())
        if counter != tv_last_counter:
            tv_last_counter = counter
            var size_arr: PackedInt32Array = tv_plugin.get_frame_size()
            var size := Vector2i(size_arr[0], size_arr[1]) if size_arr.size() >= 2 else Vector2i.ZERO
            var bytes: PackedByteArray = tv_plugin.get_latest_frame()
            if size.x > 0 and bytes.size() >= size.x * size.y * 4:
                var img := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, bytes)
                if tv_frame_tex == null or tv_frame_size != size:
                    tv_frame_tex = ImageTexture.create_from_image(img)
                    tv_frame_size = size
                    room.set_tv_texture(tv_frame_tex)
                else:
                    tv_frame_tex.update(img)
        if not bool(tv_plugin.is_playing()):
            # 播完：轮播下一集或重播
            if video_list.size() > 1:
                tv_next(1)
            else:
                play_current_video()
    elif not using_plugin_video and tv_playing:
        # OGV：按视频实际尺寸 contain 摆放，模糊背景填充
        var tex := tv_player.get_video_texture()
        if tex and tex.get_size().x > 0:
            var vs := tex.get_size()
            var box := Vector2(960, 540)
            var s: float = min(box.x / vs.x, box.y / vs.y)
            var disp := vs * s
            tv_player.size = disp
            tv_player.position = (box - disp) * 0.5
            if tv_bg_rect.texture != tex:
                tv_bg_rect.texture = tex

# ---------------- 音乐 ----------------
func pick_music() -> void:
    start_pick("music", false)

func pick_music_dialog() -> void:
    var filters := PackedStringArray(["*.mp3,*.ogg,*.wav,*.m4a;音乐;audio/mpeg,audio/ogg,audio/wav,audio/mp4"])
    DisplayServer.file_dialog_show("选择音乐", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, _on_music_picked)

func _on_music_picked(status: bool, paths: PackedStringArray, _idx: int) -> void:
    if not status or paths.is_empty():
        return
    var src := paths[0]
    var fname := source_display_name(src)
    var ext := infer_extension(src, ["mp3", "ogg", "wav", "m4a"], "mp3")
    if fname == "" or fname.get_extension().to_lower() != ext:
        var base := fname.get_basename() if fname != "" else "music_%d" % Time.get_ticks_msec()
        fname = base + "." + ext
    fname = fname.replace("/", "_").replace("\\", "_")
    var dest := MUSIC_DIR + "/" + fname
    if copy_file(src, dest):
        music_path = dest
        save_settings()
        load_music(dest, true)
    else:
        toast("音乐导入失败：" + last_import_error)

func load_music(path: String, autoplay: bool) -> void:
    var ext := path.get_extension().to_lower()
    var stream: AudioStream = null
    match ext:
        "mp3":
            stream = AudioStreamMP3.load_from_file(to_abs_path(path))
            if stream:
                stream.loop = true
        "ogg":
            stream = AudioStreamOggVorbis.load_from_file(to_abs_path(path))
            if stream:
                stream.loop = true
        "wav":
            stream = AudioStreamWAV.load_from_file(to_abs_path(path))
    if stream == null:
        toast("这个音乐格式不支持，选 mp3/ogg 试试")
        return
    music_player.stream = stream
    music_player.volume_db = linear_to_db(max(0.001, float(settings.music_volume)))
    if autoplay:
        music_player.play()
        toast("音乐播放中：" + path.get_file())

# ---------------- UI ----------------
## 布局（参照对局第三人称拇指热区，只借布局逻辑）：
## - 左下浮动摇杆；右下大跳跃键 + 蹲下/互动/动作/视角簇，间距防误触；
## - 次要功能（换图/电视/音乐/拍照/设置）收进右上角「菜单」，不堆满屏；
## - 全部按钮锚定四角 + 安全区内边距，16:9~21:9 不重叠不溢出，
##   不遮画面中心与人物（人物偏下、按钮贴边）。
## 触摸：emulate_mouse_from_touch=true 后 Button 能收到触摸；
## 每个按钮显式 mouse_filter=STOP、focus_mode=NONE（防焦点抢空格/回车）；
## 容器/标签一律 IGNORE 不挡按钮与镜头拖动。

func _button_style(bg: Color, radius: int) -> StyleBoxFlat:
    var sb := StyleBoxFlat.new()
    sb.bg_color = bg
    sb.corner_radius_top_left = radius
    sb.corner_radius_top_right = radius
    sb.corner_radius_bottom_left = radius
    sb.corner_radius_bottom_right = radius
    sb.border_width_left = 2
    sb.border_width_right = 2
    sb.border_width_top = 2
    sb.border_width_bottom = 2
    sb.border_color = Color(1, 1, 1, 0.35)
    sb.content_margin_left = 14
    sb.content_margin_right = 14
    sb.content_margin_top = 8
    sb.content_margin_bottom = 8
    return sb

func make_button(text: String, parent: Node, callable: Callable, font_size := 26) -> Button:
    var b := Button.new()
    b.text = text
    b.mouse_filter = Control.MOUSE_FILTER_STOP
    b.focus_mode = Control.FOCUS_NONE
    b.add_theme_font_size_override("font_size", font_size)
    b.custom_minimum_size = Vector2(96, 56)
    b.add_theme_stylebox_override("normal", _button_style(Color(0.08, 0.09, 0.14, 0.72), 16))
    b.add_theme_stylebox_override("pressed", _button_style(Color(0.30, 0.42, 0.75, 0.95), 16))
    b.add_theme_stylebox_override("hover", _button_style(Color(0.16, 0.20, 0.34, 0.85), 16))
    b.add_theme_color_override("font_color", Color.WHITE)
    b.add_theme_color_override("font_pressed_color", Color.WHITE)
    b.pressed.connect(callable)
    # 按下视觉反馈：轻微缩小（pivot 在中心，布局时更新）
    b.button_down.connect(func() -> void: b.scale = Vector2.ONE * 0.93)
    b.button_up.connect(func() -> void: b.scale = Vector2.ONE)
    b.resized.connect(func() -> void: b.pivot_offset = b.size * 0.5)
    parent.add_child(b)
    return b

func make_round_button(text: String, parent: Node, callable: Callable,
        diameter: float, font_size := 28) -> Button:
    var b := make_button(text, parent, callable, font_size)
    var r := int(diameter * 0.5)
    b.custom_minimum_size = Vector2(diameter, diameter)
    b.size = Vector2(diameter, diameter)
    b.add_theme_stylebox_override("normal", _button_style(Color(0.08, 0.09, 0.14, 0.55), r))
    b.add_theme_stylebox_override("pressed", _button_style(Color(0.30, 0.42, 0.75, 0.92), r))
    b.add_theme_stylebox_override("hover", _button_style(Color(0.16, 0.20, 0.34, 0.75), r))
    return b

func build_ui() -> void:
    ui_layer = CanvasLayer.new()
    add_child(ui_layer)
    # 摇杆（左下，浮动；底座/摇杆头不吃触摸，触摸走 _input）
    joy_base = Control.new()
    joy_base.size = Vector2(190, 190)
    joy_base.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var joy_bg := Panel.new()
    joy_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    joy_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var jsb := StyleBoxFlat.new()
    jsb.bg_color = Color(0.05, 0.06, 0.10, 0.28)
    jsb.corner_radius_top_left = 95
    jsb.corner_radius_top_right = 95
    jsb.corner_radius_bottom_left = 95
    jsb.corner_radius_bottom_right = 95
    jsb.border_width_left = 2
    jsb.border_width_right = 2
    jsb.border_width_top = 2
    jsb.border_width_bottom = 2
    jsb.border_color = Color(1, 1, 1, 0.45)
    joy_bg.add_theme_stylebox_override("panel", jsb)
    joy_base.add_child(joy_bg)
    ui_layer.add_child(joy_base)
    joy_knob = Control.new()
    joy_knob.size = Vector2(80, 80)
    joy_knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var knob := Panel.new()
    knob.set_anchors_preset(Control.PRESET_FULL_RECT)
    knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var ksb := StyleBoxFlat.new()
    ksb.bg_color = Color(1, 1, 1, 0.50)
    ksb.corner_radius_top_left = 40
    ksb.corner_radius_top_right = 40
    ksb.corner_radius_bottom_left = 40
    ksb.corner_radius_bottom_right = 40
    knob.add_theme_stylebox_override("panel", ksb)
    joy_knob.add_child(knob)
    ui_layer.add_child(joy_knob)
    hud_controls.append_array([joy_base, joy_knob])
    # 右下拇指簇：跳跃最大最靠角，蹲下在其左，互动/动作在其上，视角再左
    var jump_btn := make_round_button("跳", ui_layer, do_jump, 122, 36)
    var crouch_btn := make_round_button("蹲", ui_layer, do_crouch, 94, 30)
    interact_btn = make_round_button("互动", ui_layer, press_interact, 106, 28)
    interact_btn.visible = false
    var action_btn := make_round_button("动作", ui_layer,
        func() -> void: action_panel.visible = not action_panel.visible, 86, 26)
    var view_btn := make_round_button("视角", ui_layer, toggle_first_person, 82, 26)
    # 右上角菜单（次要功能收纳）
    var menu_btn := make_button("菜单", ui_layer,
        func() -> void: menu_panel.visible = not menu_panel.visible, 26)
    menu_btn.custom_minimum_size = Vector2(104, 58)
    hud_buttons = {
        "jump": jump_btn, "crouch": crouch_btn, "interact": interact_btn,
        "action": action_btn, "view": view_btn, "menu": menu_btn,
    }
    hud_controls.append_array([jump_btn, crouch_btn, interact_btn, action_btn, view_btn, menu_btn])
    hud_base_sizes = {
        "joystick": Vector2(190, 190), "jump": Vector2(122, 122),
        "crouch": Vector2(94, 94), "interact": Vector2(106, 106),
        "action": Vector2(86, 86), "view": Vector2(82, 82),
        "menu": Vector2(104, 58),
    }
    # 提示（不挡触摸）
    toast_label = Label.new()
    toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
    # 注意：锚点控件必须直接设 offset，设 position 会按当前锚点换算偏移，
    # 导致元素跑到屏幕外（旧版面板/按钮点不了的根源之一）。
    toast_label.offset_left = -300
    toast_label.offset_right = 300
    toast_label.offset_top = 84
    toast_label.offset_bottom = 124
    toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    toast_label.add_theme_font_size_override("font_size", 26)
    toast_label.add_theme_color_override("font_color", Color.WHITE)
    toast_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
    toast_label.add_theme_constant_override("shadow_offset_x", 2)
    toast_label.add_theme_constant_override("shadow_offset_y", 2)
    ui_layer.add_child(toast_label)
    build_menu_panel()
    build_action_panel()
    build_tv_panel()
    build_settings_panel()
    build_viewer()
    build_guide()
    build_photo_bar()
    build_layout_editor()
    layout_hud()
    get_viewport().size_changed.connect(layout_hud)

## 安全区内边距（刘海/挖孔）：DisplayServer 安全区是屏幕像素，
## 换算到视口坐标；桌面/无安全区时为 0，再叠加基础边距。
func compute_safe_insets() -> Vector4:
    var win := DisplayServer.window_get_size()
    if win.x <= 0 or win.y <= 0:
        return Vector4.ZERO
    var safe := DisplayServer.get_display_safe_area()
    if safe.size.x <= 0 or safe.size.y <= 0:
        return Vector4.ZERO
    var vp := get_viewport().get_visible_rect().size
    var sx := vp.x / float(win.x)
    var sy := vp.y / float(win.y)
    return Vector4(
        maxf(0.0, safe.position.x * sx),
        maxf(0.0, safe.position.y * sy),
        maxf(0.0, (win.x - safe.position.x - safe.size.x) * sx),
        maxf(0.0, (win.y - safe.position.y - safe.size.y) * sy))

## 按当前视口尺寸 + 安全区摆放 HUD（锚点等效的手工布局，
## 16:9~21:9 都贴角、不重叠）。按钮 pivot 同步到中心供按下缩放。
func layout_hud() -> void:
    if ui_layer == null or joy_base == null:
        return
    safe_insets = compute_safe_insets()
    var vp := get_viewport().get_visible_rect().size
    # 先复位默认尺寸/透明度，再叠加自定义布局
    joy_base.size = hud_base_sizes["joystick"]
    joy_knob.size = Vector2(80, 80)
    joy_base.modulate.a = 1.0
    joy_knob.modulate.a = 1.0
    for key in hud_buttons.keys():
        var btn: Button = hud_buttons[key]
        btn.size = hud_base_sizes[key]
        btn.custom_minimum_size = hud_base_sizes[key]
        btn.modulate.a = 1.0
        btn.scale = Vector2.ONE
    var l := safe_insets.x
    var t := safe_insets.y
    var r := safe_insets.z
    var b := safe_insets.w
    # 摇杆左下
    joy_home_pos = Vector2(l + 52.0, vp.y - b - 52.0 - joy_base.size.y)
    if joy_touch_id == -1:
        reset_joystick()
    # 右下簇（x/y 为距右/下边缘的偏移，含安全区）
    _place_hud_button("jump", vp, r + 46.0, b + 46.0)
    _place_hud_button("crouch", vp, r + 46.0 + 122.0 + 30.0, b + 46.0)
    _place_hud_button("action", vp, r + 64.0, b + 46.0 + 122.0 + 28.0)
    _place_hud_button("interact", vp, r + 46.0 + 122.0 + 34.0, b + 46.0 + 94.0 + 30.0)
    _place_hud_button("view", vp, r + 46.0 + 122.0 + 30.0 + 94.0 + 26.0, b + 52.0)
    # 菜单右上
    var menu_btn: Button = hud_buttons["menu"]
    menu_btn.size = Vector2(104, 58)
    menu_btn.position = Vector2(vp.x - r - 24.0 - menu_btn.size.x, t + 20.0)
    menu_btn.pivot_offset = menu_btn.size * 0.5
    apply_custom_layout()
    for panel in [menu_panel, action_panel, tv_panel, settings_panel, guide_panel, layout_bar]:
        if panel != null and panel.visible:
            center_panel(panel)
    if photo_bar != null and photo_bar.visible:
        center_photo_bar()

func _place_hud_button(key: String, vp: Vector2, right_off: float, bottom_off: float) -> void:
    var btn: Button = hud_buttons[key]
    btn.position = Vector2(vp.x - right_off - btn.size.x, vp.y - bottom_off - btn.size.y)
    btn.pivot_offset = btn.size * 0.5

# ---------------- 自定义布局编辑 ----------------
## 入口：菜单 -> 设置 -> 布局调整。编辑模式下摇杆与各 HUD 按钮
## 可拖动到任意位置，选中后用滑杆调大小/透明度；保存写入 settings
## （中心点相对坐标 + scale + alpha），重启/不同比例屏幕自动恢复；
## 取消还原进入前布局，恢复默认清空自定义。编辑中拖动不触发原功能。

const LAYOUT_KEYS := ["joystick", "jump", "crouch", "interact", "action", "view", "menu"]
const LAYOUT_NAMES := {
    "joystick": "摇杆", "jump": "跳跃", "crouch": "蹲下", "interact": "互动",
    "action": "动作", "view": "视角", "menu": "菜单",
}

func layout_control(key: String) -> Control:
    return joy_base if key == "joystick" else hud_buttons[key]

func apply_custom_layout() -> void:
    var layout: Dictionary = settings.get("hud_layout", {})
    var vp := get_viewport().get_visible_rect().size
    for key in layout.keys():
        if key not in LAYOUT_KEYS or not (layout[key] is Dictionary):
            continue
        var entry: Dictionary = layout[key]
        var ctrl := layout_control(key)
        var scale := clampf(float(entry.get("scale", 1.0)), 0.6, 1.6)
        var base: Vector2 = hud_base_sizes[key]
        ctrl.size = base * scale
        if ctrl is Button:
            (ctrl as Button).custom_minimum_size = ctrl.size
        var center := Vector2(float(entry.get("cx", 0.5)) * vp.x,
            float(entry.get("cy", 0.5)) * vp.y)
        center.x = clampf(center.x, ctrl.size.x * 0.5, vp.x - ctrl.size.x * 0.5)
        center.y = clampf(center.y, ctrl.size.y * 0.5, vp.y - ctrl.size.y * 0.5)
        ctrl.position = center - ctrl.size * 0.5
        ctrl.pivot_offset = ctrl.size * 0.5
        ctrl.modulate.a = clampf(float(entry.get("alpha", 1.0)), 0.25, 1.0)
        if key == "joystick":
            joy_knob.size = Vector2(80, 80) * scale
            joy_knob.modulate.a = ctrl.modulate.a
            joy_home_pos = ctrl.position
            if joy_touch_id == -1:
                reset_joystick()

func ensure_layout_entry(key: String) -> Dictionary:
    var layout: Dictionary = settings.hud_layout
    if not (layout.get(key) is Dictionary):
        var ctrl := layout_control(key)
        var vp := get_viewport().get_visible_rect().size
        var center := ctrl.position + ctrl.size * 0.5
        layout[key] = {
            "cx": center.x / vp.x, "cy": center.y / vp.y,
            "scale": ctrl.size.x / hud_base_sizes[key].x,
            "alpha": ctrl.modulate.a,
        }
        settings.hud_layout = layout
    return layout[key]

func build_layout_editor() -> void:
    layout_highlight = Panel.new()
    layout_highlight.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var hsb := StyleBoxFlat.new()
    hsb.bg_color = Color(1, 0.85, 0.3, 0.16)
    hsb.border_width_left = 3
    hsb.border_width_right = 3
    hsb.border_width_top = 3
    hsb.border_width_bottom = 3
    hsb.border_color = Color(1, 0.85, 0.3, 0.95)
    hsb.corner_radius_top_left = 18
    hsb.corner_radius_top_right = 18
    hsb.corner_radius_bottom_left = 18
    hsb.corner_radius_bottom_right = 18
    layout_highlight.add_theme_stylebox_override("panel", hsb)
    layout_highlight.visible = false
    ui_layer.add_child(layout_highlight)
    var parts := panel_box("布局调整")
    layout_bar = parts[0]
    layout_bar.set_meta("center_top", true)
    layout_selected_label = Label.new()
    layout_selected_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    layout_selected_label.text = "拖动摇杆/按钮到想要的位置，点选后可调大小和透明度"
    layout_selected_label.add_theme_font_size_override("font_size", 24)
    layout_selected_label.add_theme_color_override("font_color", Color(0.9, 0.93, 1))
    layout_selected_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    parts[1].add_child(layout_selected_label)
    var size_row := HBoxContainer.new()
    size_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    size_row.add_theme_constant_override("separation", 12)
    parts[1].add_child(size_row)
    var size_label := Label.new()
    size_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    size_label.text = "大小"
    size_label.add_theme_font_size_override("font_size", 24)
    size_label.add_theme_color_override("font_color", Color.WHITE)
    size_row.add_child(size_label)
    layout_size_slider = HSlider.new()
    layout_size_slider.custom_minimum_size = Vector2(560, 44)
    layout_size_slider.min_value = 0.6
    layout_size_slider.max_value = 1.6
    layout_size_slider.step = 0.05
    layout_size_slider.value = 1.0
    layout_size_slider.focus_mode = Control.FOCUS_NONE
    layout_size_slider.value_changed.connect(func(v: float) -> void:
        if layout_selected != "":
            ensure_layout_entry(layout_selected)["scale"] = v
            layout_hud())
    size_row.add_child(layout_size_slider)
    var alpha_row := HBoxContainer.new()
    alpha_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    alpha_row.add_theme_constant_override("separation", 12)
    parts[1].add_child(alpha_row)
    var alpha_label := Label.new()
    alpha_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    alpha_label.text = "透明度"
    alpha_label.add_theme_font_size_override("font_size", 24)
    alpha_label.add_theme_color_override("font_color", Color.WHITE)
    alpha_row.add_child(alpha_label)
    layout_alpha_slider = HSlider.new()
    layout_alpha_slider.custom_minimum_size = Vector2(560, 44)
    layout_alpha_slider.min_value = 0.25
    layout_alpha_slider.max_value = 1.0
    layout_alpha_slider.step = 0.05
    layout_alpha_slider.value = 1.0
    layout_alpha_slider.focus_mode = Control.FOCUS_NONE
    layout_alpha_slider.value_changed.connect(func(v: float) -> void:
        if layout_selected != "":
            ensure_layout_entry(layout_selected)["alpha"] = v
            layout_hud())
    alpha_row.add_child(layout_alpha_slider)
    var btn_row := HBoxContainer.new()
    btn_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    btn_row.add_theme_constant_override("separation", 14)
    btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
    parts[1].add_child(btn_row)
    make_button("保存", btn_row, func() -> void: exit_layout_edit(true), 26)
    make_button("取消", btn_row, func() -> void: exit_layout_edit(false), 26)
    make_button("恢复默认", btn_row, func() -> void:
        settings.hud_layout = {}
        layout_hud()
        toast("已恢复默认布局，点保存生效"), 26)

func enter_layout_edit() -> void:
    layout_editing = true
    layout_backup = (settings.hud_layout as Dictionary).duplicate(true)
    layout_selected = ""
    layout_dragging = false
    move_input = Vector2.ZERO
    joy_touch_id = -1
    look_touch_id = -1
    # 编辑中按钮不触发原功能：关掉鼠标过滤，触摸统一走编辑拖动
    for key in hud_buttons.keys():
        (hud_buttons[key] as Button).mouse_filter = Control.MOUSE_FILTER_IGNORE
    interact_btn.visible = true
    layout_bar.visible = true
    layout_highlight.visible = false
    layout_selected_label.text = "拖动摇杆/按钮到想要的位置，点选后可调大小和透明度"
    toast("布局调整：拖动控件，保存后生效")

func exit_layout_edit(save: bool) -> void:
    if save:
        save_settings()
        toast("布局已保存")
    else:
        settings.hud_layout = layout_backup.duplicate(true)
        toast("已取消布局调整")
    layout_editing = false
    layout_dragging = false
    layout_selected = ""
    for key in hud_buttons.keys():
        (hud_buttons[key] as Button).mouse_filter = Control.MOUSE_FILTER_STOP
    layout_bar.visible = false
    layout_highlight.visible = false
    interact_btn.visible = false
    layout_hud()

func handle_layout_edit_input(event: InputEvent) -> void:
    if event is InputEventScreenTouch:
        var t := event as InputEventScreenTouch
        if t.pressed:
            if is_position_over_gui(t.position):
                return  # 编辑栏按钮/滑杆的触摸归 GUI
            # 逆序命中（后画的在上层）
            for i in range(LAYOUT_KEYS.size() - 1, -1, -1):
                var key: String = LAYOUT_KEYS[i]
                var ctrl := layout_control(key)
                if ctrl.visible and ctrl.get_global_rect().has_point(t.position):
                    layout_selected = key
                    layout_dragging = true
                    layout_drag_offset = t.position - (ctrl.position + ctrl.size * 0.5)
                    var entry := ensure_layout_entry(key)
                    layout_size_slider.set_value_no_signal(float(entry.get("scale", 1.0)))
                    layout_alpha_slider.set_value_no_signal(float(entry.get("alpha", 1.0)))
                    layout_selected_label.text = "已选中「%s」，拖动移动，滑杆调大小/透明度" % LAYOUT_NAMES[key]
                    update_layout_highlight()
                    return
        else:
            layout_dragging = false
    elif event is InputEventScreenDrag and layout_dragging and layout_selected != "":
        get_viewport().set_input_as_handled()
        var dr := event as InputEventScreenDrag
        var vp := get_viewport().get_visible_rect().size
        var ctrl := layout_control(layout_selected)
        var center := dr.position - layout_drag_offset
        center.x = clampf(center.x, ctrl.size.x * 0.5, vp.x - ctrl.size.x * 0.5)
        center.y = clampf(center.y, ctrl.size.y * 0.5, vp.y - ctrl.size.y * 0.5)
        var entry := ensure_layout_entry(layout_selected)
        entry["cx"] = center.x / vp.x
        entry["cy"] = center.y / vp.y
        layout_hud()
        update_layout_highlight()

func update_layout_highlight() -> void:
    if layout_selected == "" or not layout_editing:
        layout_highlight.visible = false
        return
    var ctrl := layout_control(layout_selected)
    layout_highlight.visible = true
    layout_highlight.position = ctrl.position - Vector2(6, 6)
    layout_highlight.size = ctrl.size + Vector2(12, 12)

## 面板居中（layout_bar 为顶部居中）：按内容最小尺寸定大小，
## 直接写 offset（锚点在屏幕中心），不同比例/尺寸变化都居中不溢出。
func center_panel(panel: PanelContainer) -> void:
    if not panel.visible:
        return
    panel.reset_size()
    var sz := panel.size
    var vp := get_viewport().get_visible_rect().size
    sz.x = minf(sz.x, vp.x - 24.0)
    sz.y = minf(sz.y, vp.y - 24.0)
    panel.offset_left = -sz.x * 0.5
    panel.offset_right = sz.x * 0.5
    if bool(panel.get_meta("center_top", false)):
        panel.offset_top = 14.0 + safe_insets.y - vp.y * 0.5
    else:
        panel.offset_top = -sz.y * 0.5
    panel.offset_bottom = panel.offset_top + sz.y

func center_photo_bar() -> void:
    if not photo_bar.visible:
        return
    photo_bar.reset_size()
    var vp := get_viewport().get_visible_rect().size
    photo_bar.position = Vector2((vp.x - photo_bar.size.x) * 0.5,
        vp.y - safe_insets.w - 28.0 - photo_bar.size.y)

func build_menu_panel() -> void:
    var parts := panel_box("菜单")
    menu_panel = parts[0]
    var grid := GridContainer.new()
    grid.columns = 2
    grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
    grid.add_theme_constant_override("h_separation", 14)
    grid.add_theme_constant_override("v_separation", 14)
    parts[1].add_child(grid)
    make_button("换图", grid, func() -> void:
        menu_panel.visible = false
        pick_pictures(), 26).custom_minimum_size = Vector2(210, 64)
    make_button("电视", grid, func() -> void:
        menu_panel.visible = false
        tv_panel.visible = true, 26).custom_minimum_size = Vector2(210, 64)
    make_button("音乐", grid, func() -> void:
        menu_panel.visible = false
        pick_music(), 26).custom_minimum_size = Vector2(210, 64)
    make_button("拍照", grid, func() -> void:
        menu_panel.visible = false
        enter_photo_mode(), 26).custom_minimum_size = Vector2(210, 64)
    make_button("设置", grid, func() -> void:
        menu_panel.visible = false
        settings_panel.visible = true, 26).custom_minimum_size = Vector2(210, 64)
    make_button("重看引导", grid, func() -> void:
        menu_panel.visible = false
        show_guide(), 26).custom_minimum_size = Vector2(210, 64)
    make_button("关闭", parts[1], func() -> void: menu_panel.visible = false)

func panel_box(title: String) -> Array:
    var panel := PanelContainer.new()
    panel.set_anchors_preset(Control.PRESET_CENTER)
    var sb := StyleBoxFlat.new()
    sb.bg_color = Color(0.07, 0.08, 0.13, 0.92)
    sb.corner_radius_top_left = 22
    sb.corner_radius_top_right = 22
    sb.corner_radius_bottom_left = 22
    sb.corner_radius_bottom_right = 22
    sb.content_margin_left = 26
    sb.content_margin_right = 26
    sb.content_margin_top = 20
    sb.content_margin_bottom = 20
    panel.add_theme_stylebox_override("panel", sb)
    panel.mouse_filter = Control.MOUSE_FILTER_STOP
    panel.visible = false
    ui_layer.add_child(panel)
    panel.visibility_changed.connect(func() -> void:
        if panel.visible:
            center_panel.call_deferred(panel))
    var vbox := VBoxContainer.new()
    vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
    vbox.add_theme_constant_override("separation", 14)
    panel.add_child(vbox)
    var label := Label.new()
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.text = title
    label.add_theme_font_size_override("font_size", 30)
    label.add_theme_color_override("font_color", Color.WHITE)
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vbox.add_child(label)
    return [panel, vbox]

func build_action_panel() -> void:
    var parts := panel_box("动作")
    action_panel = parts[0]
    var grid := GridContainer.new()
    grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
    grid.columns = 5
    grid.add_theme_constant_override("h_separation", 12)
    grid.add_theme_constant_override("v_separation", 12)
    parts[1].add_child(grid)
    for a in ACTIONS:
        var action_name: String = a[0]
        make_button(a[1], grid, func() -> void:
            action_panel.visible = false
            if action_name == "jump":
                do_jump()
            else:
                character.play_action(action_name))
    make_button("关闭", parts[1], func() -> void: action_panel.visible = false)

var tv_title_label: Label
var tv_pause_btn: Button
func build_tv_panel() -> void:
    var parts := panel_box("电视遥控器")
    tv_panel = parts[0]
    tv_title_label = Label.new()
    tv_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    tv_title_label.add_theme_font_size_override("font_size", 24)
    tv_title_label.add_theme_color_override("font_color", Color(0.85, 0.9, 1))
    tv_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    parts[1].add_child(tv_title_label)
    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_theme_constant_override("separation", 12)
    parts[1].add_child(row)
    make_button("上一集", row, func() -> void: tv_next(-1))
    tv_pause_btn = make_button("暂停", row, toggle_tv_pause)
    make_button("下一集", row, func() -> void: tv_next(1))
    var row2 := HBoxContainer.new()
    row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row2.add_theme_constant_override("separation", 12)
    parts[1].add_child(row2)
    make_button("添加视频", row2, pick_videos)
    make_button("音量-", row2, func() -> void: change_tv_volume(-0.15))
    make_button("音量+", row2, func() -> void: change_tv_volume(0.15))
    make_button("关闭", parts[1], func() -> void: tv_panel.visible = false)
    update_tv_panel()

func change_tv_volume(d: float) -> void:
    settings.tv_volume = clamp(float(settings.tv_volume) + d, 0.0, 1.0)
    tv_player.volume_db = linear_to_db(max(0.001, float(settings.tv_volume)))
    if tv_plugin != null:
        tv_plugin.set_volume(float(settings.tv_volume))
    save_settings()
    toast("电视音量 %d%%" % int(float(settings.tv_volume) * 100))

func update_tv_panel() -> void:
    if tv_title_label == null or video_list.is_empty():
        return
    tv_title_label.text = "%d/%d  %s" % [video_index + 1, video_list.size(), str(video_list[video_index].name)]
    tv_pause_btn.text = "播放" if tv_paused else "暂停"

var setting_value_labels := {}
func setting_row(parent: Node, key: String, title: String, options: Array) -> void:
    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_theme_constant_override("separation", 14)
    parent.add_child(row)
    var label := Label.new()
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.text = title
    label.custom_minimum_size = Vector2(190, 50)
    label.add_theme_font_size_override("font_size", 26)
    label.add_theme_color_override("font_color", Color.WHITE)
    row.add_child(label)
    var val := Label.new()
    val.mouse_filter = Control.MOUSE_FILTER_IGNORE
    val.custom_minimum_size = Vector2(170, 50)
    val.add_theme_font_size_override("font_size", 26)
    val.add_theme_color_override("font_color", Color(1, 0.9, 0.6))
    val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    row.add_child(val)
    setting_value_labels[key] = [val, options]
    make_button("切换", row, func() -> void:
        var cur := int(settings[key])
        settings[key] = (cur + 1) % options.size()
        refresh_setting_labels()
        apply_all_settings()
        save_settings(), 24)

func refresh_setting_labels() -> void:
    for key in setting_value_labels.keys():
        var pair: Array = setting_value_labels[key]
        var options: Array = pair[1]
        pair[0].text = str(options[int(settings[key]) % options.size()])

func build_settings_panel() -> void:
    var parts := panel_box("设置")
    settings_panel = parts[0]
    var scroll := ScrollContainer.new()
    scroll.custom_minimum_size = Vector2(600, 470)
    parts[1].add_child(scroll)
    var vbox := VBoxContainer.new()
    vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
    vbox.add_theme_constant_override("separation", 10)
    scroll.add_child(vbox)
    setting_row(vbox, "quality", "画质", ["流畅", "均衡", "高清"])
    setting_row(vbox, "joy_sens", "摇杆灵敏度", ["低", "中", "高"])
    setting_row(vbox, "cam_sens", "镜头灵敏度", ["低", "中", "高"])
    setting_row(vbox, "outfit", "服装", ["深蓝经典", "灰西装红格", "黑西装蓝格"])
    setting_row(vbox, "hairstyle", "发型", ["披发", "双马尾", "单马尾"])
    setting_row(vbox, "theme", "房间主题", ["温馨复古", "现代简洁", "粉色少女", "夜晚氛围"])
    setting_row(vbox, "weather", "天气", ["晴天", "下雨", "下雪"])
    setting_row(vbox, "daytime", "昼夜", ["夜晚", "白天"])
    setting_row(vbox, "cat", "小猫", ["隐藏", "显示"])
    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_theme_constant_override("separation", 12)
    vbox.add_child(row)
    make_button("音乐暂停/播放", row, func() -> void:
        if music_player.playing:
            music_player.stream_paused = not music_player.stream_paused
        elif music_path != "":
            load_music(music_path, true), 24)
    make_button("重看引导", row, func() -> void:
        settings_panel.visible = false
        show_guide(), 24)
    make_button("布局调整", row, func() -> void:
        settings_panel.visible = false
        enter_layout_edit(), 24)
    make_button("关闭", parts[1], func() -> void: settings_panel.visible = false)
    refresh_setting_labels()

func build_viewer() -> void:
    viewer = Control.new()
    viewer.set_anchors_preset(Control.PRESET_FULL_RECT)
    viewer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    viewer.visible = false
    ui_layer.add_child(viewer)
    var bg := ColorRect.new()
    bg.color = Color(0, 0, 0, 0.94)
    bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    # bg 吃掉鼠标事件，挡住查看器下方的 HUD 按钮；触摸拖动/捏合走
    # _input 的 ScreenTouch/Drag，不受影响。
    bg.mouse_filter = Control.MOUSE_FILTER_STOP
    viewer.add_child(bg)
    viewer_tex = TextureRect.new()
    viewer_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
    viewer_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    viewer_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    viewer.add_child(viewer_tex)
    var close_btn := make_button("关闭", viewer, func() -> void: viewer.visible = false)
    close_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
    close_btn.offset_left = -140
    close_btn.offset_right = -20
    close_btn.offset_top = 20
    close_btn.offset_bottom = 76
    close_btn.pivot_offset = Vector2(60, 28)
    var change_btn := make_button("换这张", viewer, func() -> void:
        pending_pick_slot = viewer_index
        start_pick("picture_single", false))
    change_btn.set_anchors_preset(Control.PRESET_TOP_LEFT)
    change_btn.offset_left = 20
    change_btn.offset_right = 150
    change_btn.offset_top = 20
    change_btn.offset_bottom = 76
    change_btn.pivot_offset = Vector2(65, 28)

var guide_label: Label
func build_guide() -> void:
    var parts := panel_box("新手引导")
    guide_panel = parts[0]
    guide_label = Label.new()
    guide_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    guide_label.custom_minimum_size = Vector2(660, 130)
    guide_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    guide_label.add_theme_font_size_override("font_size", 28)
    guide_label.add_theme_color_override("font_color", Color.WHITE)
    parts[1].add_child(guide_label)
    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_theme_constant_override("separation", 14)
    parts[1].add_child(row)
    make_button("跳过", row, finish_guide)
    make_button("下一步", row, func() -> void:
        guide_step += 1
        if guide_step >= GUIDE_STEPS.size():
            finish_guide()
        else:
            guide_label.text = GUIDE_STEPS[guide_step])

func show_guide() -> void:
    guide_step = 0
    guide_label.text = GUIDE_STEPS[0]
    guide_panel.visible = true

func finish_guide() -> void:
    guide_panel.visible = false
    settings.guide_done = true
    save_settings()

func build_photo_bar() -> void:
    photo_bar = HBoxContainer.new()
    photo_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
    photo_bar.set_anchors_preset(Control.PRESET_TOP_LEFT)
    photo_bar.add_theme_constant_override("separation", 14)
    photo_bar.visible = false
    ui_layer.add_child(photo_bar)
    make_button("摆姿势", photo_bar, func() -> void:
        var poses := ["wave", "heart", "dance", "spin", "bow", "point"]
        character.play_action(poses[randi() % poses.size()]))
    make_button("拍照", photo_bar, take_photo)
    make_button("退出", photo_bar, exit_photo_mode)

func enter_photo_mode() -> void:
    photo_mode = true
    for c in hud_controls:
        c.visible = false
    action_panel.visible = false
    settings_panel.visible = false
    tv_panel.visible = false
    menu_panel.visible = false
    photo_bar.visible = true
    center_photo_bar.call_deferred()
    toast("拍照模式：拖动找角度，点摆姿势")

func exit_photo_mode() -> void:
    photo_mode = false
    photo_bar.visible = false
    for c in hud_controls:
        c.visible = true
    interact_btn.visible = false

func take_photo() -> void:
    photo_bar.visible = false
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var img := get_viewport().get_texture().get_image()
    photo_bar.visible = true
    var bytes := img.save_png_to_buffer()
    var fname := "room_%d.png" % int(Time.get_unix_time_from_system())
    var ok := false
    if tv_plugin != null and tv_plugin.has_method("save_image_to_gallery"):
        ok = bool(tv_plugin.save_image_to_gallery(bytes, fname))
    if not ok:
        var dir := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
        if dir != "":
            DirAccess.make_dir_recursive_absolute(dir + "/RoomGallery")
            ok = img.save_png(dir + "/RoomGallery/" + fname) == OK
    toast("照片已保存到相册" if ok else "保存失败，已尝试存到图片目录")

func toast(text: String) -> void:
    toast_label.text = text
    toast_label.modulate = Color(1, 1, 1, 1)
    var tw := create_tween()
    tw.tween_interval(1.6)
    tw.tween_property(toast_label, "modulate:a", 0.0, 0.6)

# ---------------- 互动 ----------------
var current_interact := ""
func update_interact_button() -> void:
    if photo_mode:
        return
    var p := character.position
    var best := ""
    var best_d := 1.6
    var candidates := [
        ["sofa", room.sofa_pos, "站起来" if sitting else "坐沙发"],
        ["lamp", room.lamp_pos, "开关灯"],
        ["curtain", room.curtain_pos, "拉窗帘"],
        ["tv", room.tv_pos, "遥控电视"],
        ["speaker", room.speaker_pos, "音响"],
    ]
    if sitting:
        best = "sofa"
    else:
        for c in candidates:
            # XZ 平面距离：台灯/电视的标记点在 1.55m 高，3D 距离会让
            # 互动半径实际只剩一小圈，站到跟前也不出按钮。
            var d: float = Vector2(p.x, p.z).distance_to(Vector2(c[1].x, c[1].z))
            if d < best_d:
                best_d = d
                best = c[0]
        if cat.visible and Vector2(p.x, p.z).distance_to(Vector2(cat.position.x, cat.position.z)) < 1.3:
            best = "cat"
    current_interact = best
    interact_btn.visible = best != ""
    if best != "":
        var labels := {"sofa": "站起来" if sitting else "坐沙发", "lamp": "开关灯",
            "curtain": "拉窗帘", "tv": "遥控电视", "speaker": "音响", "cat": "摸摸猫"}
        interact_btn.text = labels[best]

func press_interact() -> void:
    match current_interact:
        "sofa":
            if sitting:
                stand_up()
            else:
                sit_down()
        "lamp":
            settings.lamp = not bool(settings.lamp)
            room.set_lamp(bool(settings.lamp))
            save_settings()
        "curtain":
            settings.curtains = not bool(settings.curtains)
            room.set_curtains(bool(settings.curtains))
            save_settings()
        "tv":
            tv_panel.visible = not tv_panel.visible
        "speaker":
            if music_player.playing:
                music_player.stream_paused = not music_player.stream_paused
                toast("音乐已暂停" if music_player.stream_paused else "音乐继续")
            elif music_path != "":
                load_music(music_path, true)
            else:
                pick_music()
        "cat":
            pet_cat()

func sit_down() -> void:
    var t: Transform3D = room.get_sofa_seat_transform()
    sitting = true
    character.position = t.origin
    character.rotation.y = t.basis.get_euler().y
    character.set_sitting(true)
    cam_yaw = character.rotation.y
    cam_yaw_target = cam_yaw
    cam_pitch = -0.05
    cam_pitch_target = cam_pitch
    move_vel = Vector3.ZERO
    toast("坐下看电视")

func stand_up() -> void:
    if not sitting:
        return
    sitting = false
    character.set_sitting(false)
    var t: Transform3D = room.get_sofa_stand_transform()
    char_pos = t.origin
    char_pos.y = 0.0
    character.position = char_pos

func pet_cat() -> void:
    if not cat.visible:
        return
    cat.pet()
    character.play_action("crouch")
    toast("小猫很开心")
