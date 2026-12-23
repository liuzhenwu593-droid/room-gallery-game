class_name RoomCat
extends Node3D
## 程序化小猫（橘猫）：房间内随机游走、避开中心沙发区、尾巴/耳朵/眨眼动画。
## pet() 触发蹭头+翻滚+爱心+合成喵叫；set_active(bool) 开关。
## 原点在地面（脚底），面朝 -Z 为前方。游走范围 Rect2(-2.8,-2.0,5.6,4.0)（x/z）。

const BOUNDS := Rect2(-2.8, -2.0, 5.6, 4.0)
const SOFA_ZONE := Rect2(-0.95, -0.65, 1.9, 1.3)  # 中心沙发区，绕行

var _active: bool = true
var _model: Node3D
var _body: Node3D
var _head: Node3D
var _tail_segs: Array = []
var _legs: Array = []       # {hip, phase}
var _ears: Array = []
var _eyes: Array = []
var _hearts: Array = []     # {node, t}

var _state: String = "idle"  # idle / walk / sit
var _state_t: float = 1.2
var _target: Vector3 = Vector3.ZERO
var _speed: float = 0.0
var _walk_phase: float = 0.0
var _time: float = 0.0
var _sit_amt: float = 0.0
var _pet_t: float = -1.0
var _blink_t: float = 2.0
var _blink: float = 0.0
var _ear_twitch_t: float = 3.0
var _ear_twitch: float = 0.0
var _rng := RandomNumberGenerator.new()
var _player: AudioStreamPlayer
var _built: bool = false

const PET_DUR := 3.0

func _mat(c: Color, rough: float = 0.85) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m

func _sphere(parent: Node3D, pos: Vector3, scl: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 24
	sm.rings = 16
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	mi.scale = scl
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _capsule(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = radius
	cm.height = maxf(height, radius * 2.01)
	cm.radial_segments = 16
	cm.rings = 6
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _cone(parent: Node3D, pos: Vector3, r: float, height: float, mat: Material, rot: Vector3 = Vector3.ZERO, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.001
	cm.bottom_radius = r
	cm.height = height
	cm.radial_segments = 20
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	parent.add_child(mi)
	return mi

func _node(parent: Node3D, pos: Vector3, node_name: String = "") -> Node3D:
	var n := Node3D.new()
	n.position = pos
	if node_name != "":
		n.name = node_name
	parent.add_child(n)
	return n

func _init() -> void:
	_rng.randomize()
	_build()

func _build() -> void:
	if _built:
		return
	_built = true
	var fur := _mat(Color(0.94, 0.58, 0.26))
	var fur_dark := _mat(Color(0.82, 0.42, 0.16))
	var cream := _mat(Color(1.0, 0.92, 0.82))
	var pink := _mat(Color(0.98, 0.55, 0.60), 0.6)

	_model = _node(self, Vector3.ZERO, "Model")
	_body = _node(_model, Vector3(0, 0.235, 0), "Body")
	# 躯干：胸+腹+臀三团圆润毛球，奶油色肚皮
	_sphere(_body, Vector3(0, 0, -0.075), Vector3(0.105, 0.100, 0.115), fur)
	_sphere(_body, Vector3(0, -0.008, 0.045), Vector3(0.108, 0.102, 0.125), fur)
	_sphere(_body, Vector3(0, 0.012, 0.145), Vector3(0.100, 0.098, 0.095), fur)
	_sphere(_body, Vector3(0, -0.055, 0.01), Vector3(0.082, 0.068, 0.150), cream)
	# 背部条纹（压扁的环带贴在背上）
	for i in range(4):
		var z := -0.10 + float(i) * 0.085
		_sphere(_body, Vector3(0, 0.094, z), Vector3(0.074, 0.022, 0.016), fur_dark)

	# 头
	_head = _node(_body, Vector3(0, 0.085, -0.185), "Head")
	_sphere(_head, Vector3.ZERO, Vector3(0.098, 0.090, 0.092), fur)
	_sphere(_head, Vector3(-0.052, -0.032, -0.052), Vector3(0.048, 0.040, 0.048), cream)  # 腮
	_sphere(_head, Vector3(0.052, -0.032, -0.052), Vector3(0.048, 0.040, 0.048), cream)
	_sphere(_head, Vector3(0, -0.040, -0.078), Vector3(0.040, 0.030, 0.034), cream)        # 口鼻
	_sphere(_head, Vector3(0, -0.018, -0.108), Vector3(0.013, 0.009, 0.007), pink)          # 鼻
	_sphere(_head, Vector3(0, -0.052, -0.100), Vector3(0.011, 0.006, 0.005), _mat(Color(0.55, 0.25, 0.25), 0.6))  # 嘴
	# 额头条纹
	for i in range(3):
		_sphere(_head, Vector3(-0.028 + float(i) * 0.028, 0.082, -0.038), Vector3(0.009, 0.028, 0.030), fur_dark, Vector3(deg_to_rad(-18), 0, 0))
	# 眼睛（绿瞳+竖瞳+高光）
	var mat_iris := _mat(Color(0.25, 0.62, 0.32), 0.25)
	var mat_pupil := _mat(Color(0.05, 0.05, 0.05), 0.25)
	for side in [1.0, -1.0]:
		var eye := _sphere(_head, Vector3(side * 0.042, 0.018, -0.082), Vector3(0.017, 0.021, 0.009), mat_iris)
		_eyes.append(eye)
		_sphere(_head, Vector3(side * 0.042, 0.018, -0.090), Vector3(0.005, 0.016, 0.004), mat_pupil)
		_sphere(_head, Vector3(side * 0.037, 0.028, -0.092), Vector3.ONE * 0.004, _mat(Color.WHITE, 0.3))
	# 耳朵（外耳锥+粉内耳），存起来做抖动
	for side in [1.0, -1.0]:
		var ear := _node(_head, Vector3(side * 0.062, 0.078, 0.008), "Ear")
		_cone(ear, Vector3(0, 0.038, 0), 0.040, 0.095, fur, Vector3(deg_to_rad(-6), 0, deg_to_rad(side * -14.0)), Vector3(1, 1, 0.62))
		_cone(ear, Vector3(0, 0.030, -0.014), 0.024, 0.062, pink, Vector3(deg_to_rad(-6), 0, deg_to_rad(side * -14.0)), Vector3(1, 1, 0.5))
		_ears.append({"node": ear, "side": side})
	# 胡须
	var mat_whisker := _mat(Color(1, 1, 1, 0.85), 0.5)
	for side in [1.0, -1.0]:
		for i in range(3):
			_capsule(_head, Vector3(side * 0.085, -0.030 + float(i) * 0.012, -0.082), 0.0016, 0.11, mat_whisker,
				Vector3(deg_to_rad(8.0 - float(i) * 7.0), deg_to_rad(side * 18.0), deg_to_rad(90.0 + side * 6.0)))

	# 腿：前腿直、后腿带大腿团；白爪子
	var leg_defs := [
		[Vector3(0.068, -0.055, -0.125), 0.0, false],
		[Vector3(-0.068, -0.055, -0.125), PI, false],
		[Vector3(0.075, -0.045, 0.135), PI, true],
		[Vector3(-0.075, -0.045, 0.135), 0.0, true],
	]
	for d in leg_defs:
		var hip := _node(_body, d[0], "Leg")
		if d[2]:
			_sphere(hip, Vector3(0, -0.045, 0.012), Vector3(0.052, 0.082, 0.068), fur)
		_capsule(hip, Vector3(0, -0.095, 0), 0.030, 0.20, fur)
		_sphere(hip, Vector3(0, -0.185, -0.018), Vector3(0.034, 0.024, 0.046), cream)  # 爪
		_legs.append({"node": hip, "phase": float(d[1]), "hind": bool(d[2])})

	# 尾巴：4 节链，向上弯，带条纹环，尖端奶油色
	var tail_root := _node(_body, Vector3(0, 0.045, 0.225), "Tail")
	var cur := tail_root
	var rests := [Vector3(deg_to_rad(48), 0, 0), Vector3(deg_to_rad(-18), 0, 0), Vector3(deg_to_rad(-22), 0, 0), Vector3(deg_to_rad(-20), 0, 0)]
	# 尾节沿 +Y 延伸（rest 旋转把它抬起向后弯）
	for i in range(4):
		cur.rotation = rests[i]
		var seg_mat: Material = cream if i == 3 else fur
		_capsule(cur, Vector3(0, 0.055, 0), 0.027 - float(i) * 0.003, 0.135, seg_mat)
		if i < 3:
			_sphere(cur, Vector3(0, 0.085, 0), Vector3(0.0275, 0.012, 0.0275), fur_dark)
		_tail_segs.append({"node": cur, "rest": rests[i], "vel": Vector3.ZERO, "i": i})
		if i < 3:
			cur = _node(cur, Vector3(0, 0.105, 0), "TailSeg")

	# 合成喵叫
	_player = AudioStreamPlayer.new()
	_player.stream = _make_meow()
	_player.volume_db = -16.0
	add_child(_player)

func _make_meow() -> AudioStreamWAV:
	var rate := 22050
	var dur := 0.42
	var frames := int(rate * dur)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in range(frames):
		var t := float(i) / float(rate)
		var u := t / dur
		var freq := lerpf(620.0, 920.0, sin(u * PI * 0.72)) * (1.0 - 0.28 * smoothstep(0.65, 1.0, u))
		var phase := TAU * freq * t
		var env := sin(u * PI)
		env *= env
		var s := (sin(phase) * 0.75 + sin(phase * 2.0) * 0.22 + sin(phase * 3.0) * 0.08) * env * 0.6
		var v := int(clampf(s, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	return wav

# ---------------------------------------------------------------- 接口
func set_active(active: bool) -> void:
	_active = active
	visible = active
	set_process(active)

func pet() -> void:
	if not _active or _pet_t >= 0.0:
		return
	_pet_t = 0.0
	_state = "idle"
	_speed = 0.0
	if _player:
		_player.play()

func is_petting() -> bool:
	return _pet_t >= 0.0

# ---------------------------------------------------------------- 游走
func _pick_target() -> void:
	for attempt in range(12):
		var p := Vector3(
			_rng.randf_range(BOUNDS.position.x + 0.3, BOUNDS.end.x - 0.3),
			0.0,
			_rng.randf_range(BOUNDS.position.y + 0.3, BOUNDS.end.y - 0.3))
		if SOFA_ZONE.grow(0.35).has_point(Vector2(p.x, p.z)):
			continue
		if p.distance_to(global_position) < 0.7:
			continue
		_target = p
		return
	_target = Vector3(BOUNDS.position.x + 0.5, 0, BOUNDS.position.y + 0.5)

func _process(dt: float) -> void:
	if not _active or dt <= 0.0:
		return
	_time += dt
	_update_hearts(dt)

	var walking := false
	if _pet_t >= 0.0:
		_pet_t += dt
		if _pet_t >= PET_DUR:
			_pet_t = -1.0
			_state = "idle"
			_state_t = _rng.randf_range(1.0, 2.5)
		elif _pet_t > 0.25 and _hearts.size() < 6 and _rng.randf() < dt * 5.0:
			_spawn_heart()
	else:
		_state_t -= dt
		match _state:
			"idle":
				_speed = move_toward(_speed, 0.0, dt * 2.0)
				if _state_t <= 0.0:
					if _rng.randf() < 0.30:
						_state = "sit"
						_state_t = _rng.randf_range(2.5, 5.0)
					else:
						_pick_target()
						_state = "walk"
						_state_t = 14.0
			"sit":
				_speed = move_toward(_speed, 0.0, dt * 2.0)
				if _state_t <= 0.0:
					_pick_target()
					_state = "walk"
					_state_t = 14.0
			"walk":
				walking = true
				var to := _target - global_position
				to.y = 0.0
				if to.length() < 0.16 or _state_t <= 0.0:
					_state = "idle"
					_state_t = _rng.randf_range(1.2, 3.6)
					walking = false
				else:
					var desired := to.normalized()
					# 避开沙发区：靠近时加切向/外推力绕行
					var pos2 := Vector2(global_position.x, global_position.z)
					var zone := SOFA_ZONE.grow(0.30)
					if zone.has_point(pos2) or _dist_to_rect(pos2, SOFA_ZONE) < 0.42:
						var closest := Vector2(
							clampf(pos2.x, SOFA_ZONE.position.x, SOFA_ZONE.end.x),
							clampf(pos2.y, SOFA_ZONE.position.y, SOFA_ZONE.end.y))
						var away := pos2 - closest
						if away.length() < 0.001:
							away = Vector2(0, 1) if pos2.y > 0.0 else Vector2(0, -1)
						away = away.normalized()
						var tangent := Vector2(-away.y, away.x)
						if tangent.dot(Vector2(desired.x, desired.z)) < 0.0:
							tangent = -tangent
						var push := away * 1.15 + tangent * 0.85
						desired = (desired + Vector3(push.x, 0, push.y)).normalized()
					var want_yaw := atan2(-desired.x, -desired.z)
					var yaw := rotation.y
					var diff := wrapf(want_yaw - yaw, -PI, PI)
					rotation.y = yaw + clampf(diff, -dt * 3.2, dt * 3.2)
					var align := clampf(1.0 - absf(diff) / 1.2, 0.15, 1.0)
					_speed = move_toward(_speed, 0.62 * align, dt * 1.6)
					var fwd := -global_transform.basis.z
					fwd.y = 0.0
					global_position += fwd.normalized() * _speed * dt
					global_position.x = clampf(global_position.x, BOUNDS.position.x + 0.22, BOUNDS.end.x - 0.22)
					global_position.z = clampf(global_position.z, BOUNDS.position.y + 0.22, BOUNDS.end.y - 0.22)
					global_position.y = 0.0
	_sit_amt = move_toward(_sit_amt, 1.0 if _state == "sit" and _pet_t < 0.0 else 0.0, dt * 2.2)
	_animate(dt, walking and _speed > 0.05)

func _dist_to_rect(p: Vector2, r: Rect2) -> float:
	var dx := maxf(maxf(r.position.x - p.x, 0.0), p.x - r.end.x)
	var dy := maxf(maxf(r.position.y - p.y, 0.0), p.y - r.end.y)
	return Vector2(dx, dy).length()

func _spawn_heart() -> void:
	var heart := _node(self, Vector3(_rng.randf_range(-0.14, 0.14), 0.48, _rng.randf_range(-0.14, 0.14)), "Heart")
	var pink := _mat(Color(0.98, 0.42, 0.55), 0.4)
	pink.emission_enabled = true
	pink.emission = Color(0.98, 0.42, 0.55)
	pink.emission_energy_multiplier = 0.55
	_sphere(heart, Vector3(-0.020, 0.016, 0), Vector3.ONE * 0.023, pink)
	_sphere(heart, Vector3(0.020, 0.016, 0), Vector3.ONE * 0.023, pink)
	_cone(heart, Vector3(0, -0.018, 0), 0.034, 0.055, pink, Vector3(PI, 0, 0), Vector3(1, 1, 0.55))
	heart.scale = Vector3.ONE * 0.01
	_hearts.append({"node": heart, "t": 0.0})

func _update_hearts(dt: float) -> void:
	for i in range(_hearts.size() - 1, -1, -1):
		var h: Dictionary = _hearts[i]
		h["t"] = float(h["t"]) + dt
		var node: Node3D = h["node"]
		var t := float(h["t"])
		node.position.y += dt * 0.34
		node.position.x += sin(_time * 5.0 + float(i)) * dt * 0.05
		node.rotation.y += dt * 2.4
		var s := sin(clampf(t / 1.15, 0.0, 1.0) * PI)
		node.scale = Vector3.ONE * maxf(s, 0.01)
		if t >= 1.15:
			node.queue_free()
			_hearts.remove_at(i)

func _animate(dt: float, walking: bool) -> void:
	# 眨眼 / 耳抖
	_blink_t -= dt
	if _blink_t <= 0.0:
		_blink_t = _rng.randf_range(1.8, 4.2)
		_blink = 0.16
	_blink = maxf(0.0, _blink - dt)
	var eye_open := 1.0
	if _blink > 0.0:
		eye_open = 0.12
	if _pet_t >= 0.0:
		eye_open = 0.18  # 享受地眯眼
	for eye in _eyes:
		(eye as MeshInstance3D).scale = Vector3(0.017, 0.021 * eye_open, 0.009)
	_ear_twitch_t -= dt
	if _ear_twitch_t <= 0.0:
		_ear_twitch_t = _rng.randf_range(2.0, 5.5)
		_ear_twitch = 0.28
	_ear_twitch = maxf(0.0, _ear_twitch - dt)

	if walking:
		_walk_phase += dt * (5.0 + _speed * 7.0)
	var gait := clampf(_speed / 0.55, 0.0, 1.0)
	var breathe := sin(_time * 2.6) * 0.004

	# 身体姿态：走路起伏 / 坐姿臀部下沉前身抬起 / 摸猫翻滚
	var body_y := 0.235 + breathe
	var body_pitch := 0.0
	var body_roll := 0.0
	var head_pitch := sin(_time * 0.9) * 0.05
	var head_yaw := sin(_time * 0.53) * 0.22 * (1.0 - gait)
	var head_tilt := 0.0
	if walking:
		body_y += absf(sin(_walk_phase)) * 0.014 * gait
		body_roll = sin(_walk_phase) * 0.045 * gait
		head_pitch = sin(_walk_phase * 2.0) * 0.05
	if _sit_amt > 0.01:
		body_y = lerpf(body_y, 0.175, _sit_amt)
		body_pitch = lerpf(body_pitch, deg_to_rad(24.0), _sit_amt)
		head_pitch = lerpf(head_pitch, deg_to_rad(-16.0), _sit_amt)
	if _pet_t >= 0.0:
		var u := _pet_t / PET_DUR
		if u < 0.28:
			# 先蹭头：头歪向一侧来回蹭
			var w := smoothstep(0.0, 0.12, u)
			head_tilt = sin(_pet_t * 9.0) * 0.38 * w
			head_yaw = sin(_pet_t * 9.0) * 0.30 * w
			body_roll = sin(_pet_t * 9.0) * 0.06 * w
		else:
			# 翻滚一圈露出肚皮再翻回
			var v := clampf((u - 0.28) / 0.62, 0.0, 1.0)
			var ease := v * v * (3.0 - 2.0 * v)
			body_roll = ease * TAU
			body_y += sin(v * PI) * 0.055
			head_tilt = sin(v * PI) * 0.3
	_model.rotation.z = body_roll
	_model.position = Vector3(body_y * sin(body_roll), body_y * (1.0 - cos(body_roll)), 0)
	_body.position.y = body_y
	_body.rotation.x = body_pitch
	_head.rotation = Vector3(head_pitch, head_yaw, head_tilt)

	# 腿：对角步态；坐姿前腿伸直后腿折叠；翻滚时四爪朝天划动
	for leg in _legs:
		var node: Node3D = leg["node"]
		var ph := _walk_phase + float(leg["phase"])
		var swing := sin(ph) * 0.52 * gait
		var lift := maxf(0.0, cos(ph)) * 0.18 * gait
		node.rotation.x = swing - lift
		if _sit_amt > 0.01:
			var sit_rot := deg_to_rad(-24.0) if not leg["hind"] else deg_to_rad(52.0)
			node.rotation.x = lerpf(node.rotation.x, sit_rot, _sit_amt)
		if _pet_t >= 0.0 and _pet_t / PET_DUR > 0.28:
			node.rotation.x = sin(_time * 11.0 + float(leg["phase"]) * 2.0) * 0.55

	# 耳朵
	for e in _ears:
		var node: Node3D = e["node"]
		var twitch := 0.0
		if _ear_twitch > 0.0 and e["side"] > 0.0:
			twitch = sin(_ear_twitch * 55.0) * 0.22 * (_ear_twitch / 0.28)
		node.rotation.z = twitch
		node.rotation.x = -gait * 0.10 + (0.16 if _pet_t >= 0.0 else 0.0)

	# 尾巴弹簧摆动（走路更欢快，坐姿绕到身侧，摸时竖起抖）；大 dt 分步防爆
	var tail_steps := clampi(int(ceil(dt / (1.0 / 60.0))), 1, 14)
	for _ts in range(tail_steps):
		_tail_step(dt / float(tail_steps), gait)

func _tail_step(dt: float, gait: float) -> void:
	for seg in _tail_segs:
		var node: Node3D = seg["node"]
		var rest: Vector3 = seg["rest"]
		var i := int(seg["i"])
		var wag := sin(_time * (2.2 + gait * 2.6) - float(i) * 0.85) * (0.10 + gait * 0.13)
		var want := rest + Vector3(0.0, wag, wag * 0.55)
		if _sit_amt > 0.01:
			want = rest.lerp(Vector3(deg_to_rad(38.0 - float(i) * 16.0), deg_to_rad(52.0), 0), _sit_amt)
		if _pet_t >= 0.0:
			want += Vector3(deg_to_rad(-9.0), sin(_time * 13.0 - float(i)) * 0.10, 0)
		var vel: Vector3 = seg["vel"]
		vel = (vel + ((want - node.rotation) * 46.0 - vel * 7.0) * dt).limit_length(14.0)
		seg["vel"] = vel
		node.rotation += vel * dt

