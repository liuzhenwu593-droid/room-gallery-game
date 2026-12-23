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
    "quality": 1, "outfit": 0, "hairstyle": 0, "theme": 0, "weather": 0,
    "daytime": true, "lamp": true, "curtains": true, "cat": true,
    "guide_done": false, "music_path": "", "music_volume": 0.8,
    "tv_volume": 0.9, "video_index": 0, "first_person": false,
}

var char_pos := Vector3(-0.95, 0.0, 2.0)
var vel_y := 0.0
var grounded := true
var cam_yaw := -0.32          # 0 = 朝 -Z（图片墙）
var cam_pitch := 0.03
var first_person := false
var sitting := false
var move_input := Vector2.ZERO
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
    "点「动作」可以挥手、比心、跳舞等；走近沙发、台灯、电视、猫会出现互动按钮。",
    "点墙上的画可以放大看原图；点「换图」从相册选照片挂上墙（可多选）。",
    "点电视或走近电视打开遥控器，可以换自己的视频、上下集切换。",
    "点「设置」可以换装、换发型、换房间主题、天气和画质。祝玩得开心！",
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
    music_player = AudioStreamPlayer.new()
    add_child(music_player)
    weather_player = AudioStreamPlayer.new()
    weather_player.volume_db = -16.0
    add_child(weather_player)

# ---------------- 设置持久化 ----------------
func load_settings() -> void:
    if FileAccess.file_exists(SETTINGS_PATH):
        var f := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
        var data = JSON.parse_string(f.get_as_text())
        if data is Dictionary:
            for k in data.keys():
                settings[k] = data[k]
    first_person = bool(settings.first_person)
    music_path = str(settings.music_path)
    video_index = int(settings.video_index)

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
    var vp := get_viewport()
    match q:
        0:
            vp.scaling_3d_scale = 0.65
            vp.msaa_3d = Viewport.MSAA_DISABLED
        1:
            vp.scaling_3d_scale = 0.85
            vp.msaa_3d = Viewport.MSAA_2X
        _:
            vp.scaling_3d_scale = 1.0
            vp.msaa_3d = Viewport.MSAA_4X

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
    update_movement(delta)
    update_camera(delta)
    update_interact_button()
    update_tv(delta)

func update_movement(delta: float) -> void:
    if sitting:
        character.move_speed = 0.0
        character.grounded = true
        return
    var input_vec := move_input
    # 键盘（桌面调试）
    var kb := Vector2(
        Input.get_axis("ui_left", "ui_right"),
        Input.get_axis("ui_up", "ui_down"))
    if kb.length() > 0.1:
        input_vec = kb
    var speed := 0.0
    if input_vec.length() > 0.12 and not character.is_busy():
        var run := input_vec.length() > 0.88
        speed = 3.4 if run else 1.7
        var fwd := Vector3(-sin(cam_yaw), 0, -cos(cam_yaw))
        var right := Vector3(cos(cam_yaw), 0, -sin(cam_yaw))
        var dir := (right * input_vec.x + fwd * -input_vec.y)
        if dir.length() > 0.001:
            dir = dir.normalized()
            char_pos += dir * speed * delta
            var target_yaw := atan2(-dir.x, -dir.z)
            character.rotation.y = lerp_angle(character.rotation.y, target_yaw, min(1.0, delta * 10.0))
    # 重力/跳跃
    if not grounded or char_pos.y > 0.0:
        vel_y -= 9.8 * delta
        char_pos.y += vel_y * delta
        if char_pos.y <= 0.0:
            char_pos.y = 0.0
            vel_y = 0.0
            grounded = true
    # 房间边界
    var b: Rect2 = room.room_bounds
    char_pos.x = clamp(char_pos.x, b.position.x, b.position.x + b.size.x)
    char_pos.z = clamp(char_pos.z, b.position.y, b.position.y + b.size.y)
    # 沙发简单避让（坐下时除外）
    var sofa_xz := Vector2(room.sofa_pos.x, room.sofa_pos.z)
    var d := Vector2(char_pos.x, char_pos.z) - sofa_xz
    if d.length() < 0.85 and d.length() > 0.001:
        var pushed := sofa_xz + d.normalized() * 0.85
        char_pos.x = pushed.x
        char_pos.z = pushed.y
    character.position = char_pos
    character.move_speed = speed if grounded else 0.0
    character.grounded = grounded

func do_jump() -> void:
    if sitting or not grounded:
        return
    grounded = false
    vel_y = 3.6
    character.play_action("jump")

func update_camera(delta: float) -> void:
    var head_h := 1.18 if sitting else 1.52
    if first_person:
        character.visible = false
        var eye := char_pos + Vector3(0, head_h, 0)
        if sitting:
            eye = character.position + Vector3(0, head_h, 0)
        camera.position = eye
        camera.rotation = Vector3(cam_pitch, cam_yaw, 0)
        return
    character.visible = true
    var target: Vector3 = character.position + Vector3(0, 1.42, 0)
    var dist := 2.3 if sitting else 2.65
    var offset := Vector3(
        sin(cam_yaw) * cos(cam_pitch),
        -sin(cam_pitch) + 0.16,
        cos(cam_yaw) * cos(cam_pitch)) * dist
    var desired := target + offset
    desired.x = clamp(desired.x, -3.35, 3.35)
    desired.y = clamp(desired.y, 0.45, 2.62)
    desired.z = clamp(desired.z, -2.65, 2.65)
    if camera.position == Vector3.ZERO:
        camera.position = desired
    else:
        camera.position = camera.position.lerp(desired, min(1.0, delta * 7.0))
    camera.look_at(target + Vector3(0, 0.12, 0), Vector3.UP)

func toggle_first_person() -> void:
    first_person = not first_person
    save_settings()
    toast("第一人称" if first_person else "第三人称")

# ---------------- 触摸输入 ----------------
func _unhandled_input(event: InputEvent) -> void:
    if viewer.visible:
        handle_viewer_input(event)
        return
    if event is InputEventScreenTouch:
        var t := event as InputEventScreenTouch
        var vp_size := get_viewport().get_visible_rect().size
        if t.pressed:
            if t.position.x < vp_size.x * 0.42 and t.position.y > vp_size.y * 0.35 and joy_touch_id == -1:
                joy_touch_id = t.index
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
        if dr.index == joy_touch_id:
            update_joystick(dr.position)
        elif dr.index == look_touch_id:
            cam_yaw -= dr.relative.x * 0.0042
            cam_pitch = clamp(cam_pitch - dr.relative.y * 0.0035, -0.85, 0.75)
    elif event is InputEventKey and event.pressed and not event.echo:
        match event.keycode:
            KEY_V:
                toggle_first_person()
            KEY_SPACE:
                do_jump()
            KEY_F:
                press_interact()

func update_joystick(pos: Vector2) -> void:
    var center: Vector2 = joy_base.global_position + joy_base.size * 0.5
    var offset := pos - center
    var max_r := 62.0
    if offset.length() > max_r:
        offset = offset.normalized() * max_r
    joy_knob.position = joy_base.position + joy_base.size * 0.5 + offset - joy_knob.size * 0.5
    move_input = offset / max_r
    if sitting and move_input.length() > 0.5:
        stand_up()

func reset_joystick() -> void:
    joy_knob.position = joy_base.position + joy_base.size * 0.5 - joy_knob.size * 0.5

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
        for ext in ["jpg", "jpeg", "png", "webp"]:
            var p := "%s/slot_%02d.%s" % [GALLERY_DIR, i, ext]
            if FileAccess.file_exists(p):
                found = p
                break
        gallery_paths.append(found)
        refresh_picture(i)

func refresh_picture(i: int) -> void:
    var path: String = gallery_paths[i]
    if path != "":
        var img := Image.load_from_file(path)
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

func pick_pictures() -> void:
    var filters := PackedStringArray(["*.jpg,*.jpeg,*.png,*.webp;图片;image/jpeg,image/png,image/webp"])
    DisplayServer.file_dialog_show("选择照片（可多选）", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, filters, _on_pictures_picked)

func _on_pictures_picked(status: bool, paths: PackedStringArray, _idx: int) -> void:
    if not status or paths.is_empty():
        return
    var start := 0
    # 单张时换到当前查看/第一幅空位逻辑：从第一幅开始铺，多选依次铺满
    for n in paths.size():
        var slot := (start + n) % PICTURE_COUNT
        var src := paths[n]
        var ext := src.get_extension().to_lower()
        if ext == "":
            ext = "jpg"
        for e in ["jpg", "jpeg", "png", "webp"]:
            var old := "%s/slot_%02d.%s" % [GALLERY_DIR, slot, e]
            if FileAccess.file_exists(old):
                DirAccess.remove_absolute(old)
        var dest := "%s/slot_%02d.%s" % [GALLERY_DIR, slot, ext]
        if copy_file(src, dest):
            gallery_paths[slot] = dest
            refresh_picture(slot)
    toast("已换上 %d 张照片" % paths.size())

func copy_file(src: String, dest: String) -> bool:
    var data := FileAccess.get_file_as_bytes(src)
    if data.is_empty():
        return false
    var f := FileAccess.open(dest, FileAccess.WRITE)
    if f == null:
        return false
    f.store_buffer(data)
    return true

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
        var img := Image.load_from_file(path)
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
    var filters := PackedStringArray(["*.mp4,*.mov,*.mkv,*.webm,*.ogv;视频;video/mp4,video/quicktime,video/x-matroska,video/webm"])
    DisplayServer.file_dialog_show("选择视频（可多选）", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, filters, _on_videos_picked)

func _on_videos_picked(status: bool, paths: PackedStringArray, _idx: int) -> void:
    if not status or paths.is_empty():
        return
    var first_new := video_list.size()
    for src in paths:
        var fname := src.get_file()
        if fname == "":
            fname = "video_%d.mp4" % Time.get_ticks_msec()
        var dest := VIDEO_DIR + "/" + fname
        var n := 1
        while FileAccess.file_exists(dest):
            dest = VIDEO_DIR + "/" + fname.get_basename() + "_%d." % n + fname.get_extension()
            n += 1
        if copy_file(src, dest):
            video_list.append({"path": dest, "name": fname})
    save_video_list()
    if video_list.size() > first_new:
        video_index = first_new
        play_current_video()
        toast("已添加视频，开始播放")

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
        tv_playing = bool(tv_plugin.play_video(path))
        if not tv_playing:
            toast("这个视频播放失败，换一个试试")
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
    var filters := PackedStringArray(["*.mp3,*.ogg,*.wav,*.m4a;音乐;audio/mpeg,audio/ogg,audio/wav,audio/mp4"])
    DisplayServer.file_dialog_show("选择音乐", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, _on_music_picked)

func _on_music_picked(status: bool, paths: PackedStringArray, _idx: int) -> void:
    if not status or paths.is_empty():
        return
    var src := paths[0]
    var dest := MUSIC_DIR + "/" + src.get_file()
    if copy_file(src, dest):
        music_path = dest
        save_settings()
        load_music(dest, true)

func load_music(path: String, autoplay: bool) -> void:
    var ext := path.get_extension().to_lower()
    var stream: AudioStream = null
    match ext:
        "mp3":
            stream = AudioStreamMP3.load_from_file(path)
            if stream:
                stream.loop = true
        "ogg":
            stream = AudioStreamOggVorbis.load_from_file(path)
            if stream:
                stream.loop = true
        "wav":
            stream = AudioStreamWAV.load_from_file(path)
    if stream == null:
        toast("这个音乐格式不支持，选 mp3/ogg 试试")
        return
    music_player.stream = stream
    music_player.volume_db = linear_to_db(max(0.001, float(settings.music_volume)))
    if autoplay:
        music_player.play()
        toast("音乐播放中：" + path.get_file())

# ---------------- UI ----------------
func make_button(text: String, parent: Node, callable: Callable, font_size := 26) -> Button:
    var b := Button.new()
    b.text = text
    b.add_theme_font_size_override("font_size", font_size)
    b.custom_minimum_size = Vector2(96, 56)
    var sb := StyleBoxFlat.new()
    sb.bg_color = Color(0.08, 0.09, 0.14, 0.72)
    sb.corner_radius_top_left = 16
    sb.corner_radius_top_right = 16
    sb.corner_radius_bottom_left = 16
    sb.corner_radius_bottom_right = 16
    sb.content_margin_left = 16
    sb.content_margin_right = 16
    sb.content_margin_top = 8
    sb.content_margin_bottom = 8
    b.add_theme_stylebox_override("normal", sb)
    var sb2 := sb.duplicate() as StyleBoxFlat
    sb2.bg_color = Color(0.25, 0.32, 0.55, 0.9)
    b.add_theme_stylebox_override("pressed", sb2)
    b.add_theme_stylebox_override("hover", sb2)
    b.add_theme_color_override("font_color", Color.WHITE)
    b.pressed.connect(callable)
    parent.add_child(b)
    return b

func build_ui() -> void:
    ui_layer = CanvasLayer.new()
    add_child(ui_layer)
    # 摇杆
    joy_base = Control.new()
    joy_base.position = Vector2(36, 470)
    joy_base.size = Vector2(170, 170)
    joy_base.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var joy_bg := Panel.new()
    joy_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    joy_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var jsb := StyleBoxFlat.new()
    jsb.bg_color = Color(1, 1, 1, 0.13)
    jsb.corner_radius_top_left = 85
    jsb.corner_radius_top_right = 85
    jsb.corner_radius_bottom_left = 85
    jsb.corner_radius_bottom_right = 85
    joy_bg.add_theme_stylebox_override("panel", jsb)
    joy_base.add_child(joy_bg)
    ui_layer.add_child(joy_base)
    joy_knob = Control.new()
    joy_knob.size = Vector2(74, 74)
    joy_knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var knob := Panel.new()
    knob.set_anchors_preset(Control.PRESET_FULL_RECT)
    knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var ksb := StyleBoxFlat.new()
    ksb.bg_color = Color(1, 1, 1, 0.38)
    ksb.corner_radius_top_left = 37
    ksb.corner_radius_top_right = 37
    ksb.corner_radius_bottom_left = 37
    ksb.corner_radius_bottom_right = 37
    knob.add_theme_stylebox_override("panel", ksb)
    joy_knob.add_child(knob)
    ui_layer.add_child(joy_knob)
    reset_joystick()
    hud_controls.append_array([joy_base, joy_knob])
    # 右侧按钮列
    var right := VBoxContainer.new()
    right.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
    right.position = Vector2(-128, -190)
    right.add_theme_constant_override("separation", 12)
    ui_layer.add_child(right)
    hud_controls.append(right)
    make_button("跳", right, do_jump)
    make_button("动作", right, func() -> void: action_panel.visible = not action_panel.visible)
    make_button("视角", right, toggle_first_person)
    interact_btn = make_button("互动", right, press_interact)
    interact_btn.visible = false
    # 顶部按钮行
    var top := HBoxContainer.new()
    top.set_anchors_preset(Control.PRESET_TOP_RIGHT)
    top.position = Vector2(-660, 18)
    top.add_theme_constant_override("separation", 10)
    ui_layer.add_child(top)
    hud_controls.append(top)
    make_button("换图", top, pick_pictures, 24)
    make_button("电视", top, func() -> void: tv_panel.visible = not tv_panel.visible, 24)
    make_button("音乐", top, pick_music, 24)
    make_button("拍照", top, enter_photo_mode, 24)
    make_button("设置", top, func() -> void: settings_panel.visible = not settings_panel.visible, 24)
    # 提示
    toast_label = Label.new()
    toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
    toast_label.position = Vector2(-300, 84)
    toast_label.size = Vector2(600, 40)
    toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    toast_label.add_theme_font_size_override("font_size", 26)
    toast_label.add_theme_color_override("font_color", Color.WHITE)
    toast_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
    toast_label.add_theme_constant_override("shadow_offset_x", 2)
    toast_label.add_theme_constant_override("shadow_offset_y", 2)
    ui_layer.add_child(toast_label)
    build_action_panel()
    build_tv_panel()
    build_settings_panel()
    build_viewer()
    build_guide()
    build_photo_bar()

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
    panel.visible = false
    ui_layer.add_child(panel)
    var vbox := VBoxContainer.new()
    vbox.add_theme_constant_override("separation", 14)
    panel.add_child(vbox)
    var label := Label.new()
    label.text = title
    label.add_theme_font_size_override("font_size", 30)
    label.add_theme_color_override("font_color", Color.WHITE)
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    vbox.add_child(label)
    return [panel, vbox]

func build_action_panel() -> void:
    var parts := panel_box("动作")
    action_panel = parts[0]
    action_panel.position = Vector2(-300, -230)
    var grid := GridContainer.new()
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
    tv_panel.position = Vector2(-320, -210)
    tv_title_label = Label.new()
    tv_title_label.add_theme_font_size_override("font_size", 24)
    tv_title_label.add_theme_color_override("font_color", Color(0.85, 0.9, 1))
    tv_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    parts[1].add_child(tv_title_label)
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 12)
    parts[1].add_child(row)
    make_button("上一集", row, func() -> void: tv_next(-1))
    tv_pause_btn = make_button("暂停", row, toggle_tv_pause)
    make_button("下一集", row, func() -> void: tv_next(1))
    var row2 := HBoxContainer.new()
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
    row.add_theme_constant_override("separation", 14)
    parent.add_child(row)
    var label := Label.new()
    label.text = title
    label.custom_minimum_size = Vector2(150, 50)
    label.add_theme_font_size_override("font_size", 26)
    label.add_theme_color_override("font_color", Color.WHITE)
    row.add_child(label)
    var val := Label.new()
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
    settings_panel.position = Vector2(-330, -320)
    var scroll := ScrollContainer.new()
    scroll.custom_minimum_size = Vector2(600, 470)
    parts[1].add_child(scroll)
    var vbox := VBoxContainer.new()
    vbox.add_theme_constant_override("separation", 10)
    scroll.add_child(vbox)
    setting_row(vbox, "quality", "画质", ["流畅", "均衡", "高清"])
    setting_row(vbox, "outfit", "服装", ["深蓝经典", "灰西装红格", "黑西装蓝格"])
    setting_row(vbox, "hairstyle", "发型", ["披发", "双马尾", "单马尾"])
    setting_row(vbox, "theme", "房间主题", ["温馨复古", "现代简洁", "粉色少女", "夜晚氛围"])
    setting_row(vbox, "weather", "天气", ["晴天", "下雨", "下雪"])
    setting_row(vbox, "daytime", "昼夜", ["夜晚", "白天"])
    setting_row(vbox, "cat", "小猫", ["隐藏", "显示"])
    var row := HBoxContainer.new()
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
    make_button("关闭", parts[1], func() -> void: settings_panel.visible = false)
    refresh_setting_labels()

func build_viewer() -> void:
    viewer = Control.new()
    viewer.set_anchors_preset(Control.PRESET_FULL_RECT)
    viewer.visible = false
    ui_layer.add_child(viewer)
    var bg := ColorRect.new()
    bg.color = Color(0, 0, 0, 0.94)
    bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    viewer.add_child(bg)
    viewer_tex = TextureRect.new()
    viewer_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    viewer_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    viewer.add_child(viewer_tex)
    var close_btn := make_button("关闭", viewer, func() -> void: viewer.visible = false)
    close_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
    close_btn.position = Vector2(-140, 20)
    var change_btn := make_button("换这张", viewer, func() -> void:
        var slot := viewer_index
        var filters := PackedStringArray(["*.jpg,*.jpeg,*.png,*.webp;图片;image/jpeg,image/png,image/webp"])
        DisplayServer.file_dialog_show("选择照片", "", "", false,
            DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters,
            func(status: bool, paths: PackedStringArray, _i: int) -> void:
                if status and not paths.is_empty():
                    var src := paths[0]
                    var ext := src.get_extension().to_lower()
                    if ext == "":
                        ext = "jpg"
                    for e in ["jpg", "jpeg", "png", "webp"]:
                        var old := "%s/slot_%02d.%s" % [GALLERY_DIR, slot, e]
                        if FileAccess.file_exists(old):
                            DirAccess.remove_absolute(old)
                    var dest := "%s/slot_%02d.%s" % [GALLERY_DIR, slot, ext]
                    if copy_file(src, dest):
                        gallery_paths[slot] = dest
                        refresh_picture(slot)
                        update_viewer_image()))
    change_btn.set_anchors_preset(Control.PRESET_TOP_LEFT)
    change_btn.position = Vector2(20, 20)

var guide_label: Label
func build_guide() -> void:
    var parts := panel_box("新手引导")
    guide_panel = parts[0]
    guide_panel.position = Vector2(-360, -200)
    guide_label = Label.new()
    guide_label.custom_minimum_size = Vector2(660, 130)
    guide_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    guide_label.add_theme_font_size_override("font_size", 28)
    guide_label.add_theme_color_override("font_color", Color.WHITE)
    parts[1].add_child(guide_label)
    var row := HBoxContainer.new()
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
    photo_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
    photo_bar.position = Vector2(-260, -92)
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
    photo_bar.visible = true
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
            var d: float = p.distance_to(c[1])
            if d < best_d:
                best_d = d
                best = c[0]
        if cat.visible and p.distance_to(cat.position) < 1.3:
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
    cam_pitch = -0.05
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
