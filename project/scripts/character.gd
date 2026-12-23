class_name RoomCharacter
extends Node3D
## 女生角色：Quaternius Universal Base Characters（CC0）人体/长发骨骼模型，
## 修形后配原创 JK 制服网格（assets/models/girl.glb，来源与许可证见 assets/models/README.md）。
## 身高约 1.63m，原点在脚底中心，面朝 -Z。坐姿时根节点应放在座面高度。
## 主逻辑每帧写入 move_speed / grounded；动作、换装、发型、视线见下方接口。
## 姿态系统沿用角度姿态字典，_apply_pose 把角度换算成骨骼旋转。

var move_speed: float = 0.0
var grounded: bool = true

const HIP_Y := 0.862
const GirlScene: PackedScene = preload("res://assets/models/girl.glb")

var _model: Node3D
var _skel: Skeleton3D
var _bone_idx: Dictionary = {}        # name -> bone index
var _bone_rest_local: Dictionary = {} # name -> Basis
var _bone_parent_global: Dictionary = {} # name -> Basis (parent rest global)
var _pelvis_rest_pos: Vector3
var _pelvis_parent_basis: Basis
var _pelvis_rest_global: Vector3
var _meshes: Dictionary = {}          # node name -> MeshInstance3D
var _mats: Dictionary = {}            # material name -> duplicated StandardMaterial3D

var _time: float = 0.0
var _walk_phase: float = 0.0
var _pose: Dictionary = {}
var _action_name: String = ""
var _action_t: float = 0.0
var _action_dur: float = 0.0
var _sitting: bool = false
var _sit_blend: float = 0.0
var _look_target: Vector3 = Vector3.ZERO
var _has_look: bool = false
var _look_yaw: float = 0.0
var _look_pitch: float = 0.0
var _outfit: int = 0
var _hairstyle: int = 0
var _prev_pos: Vector3 = Vector3.ZERO
var _vel: Vector3 = Vector3.ZERO
var _happy: float = 0.0
var _built: bool = false

# 裙摆/发尾弹簧：{bones:[names], rot:Vector3, vel:Vector3, stiff:float, phase:float}
var _skirt_spring := {"rot": Vector3.ZERO, "vel": Vector3.ZERO}
var _tail_springs: Array = []

const ACTION_DUR := {
	"wave": 2.4, "heart": 2.6, "dance": 4.2, "spin": 1.7, "crouch": 2.2,
	"clap": 2.2, "bow": 2.4, "stretch": 2.8, "point": 2.0, "jump": 1.05,
}

func _init() -> void:
	_build()

func _build() -> void:
	if _built:
		return
	_built = true
	_model = Node3D.new()
	_model.name = "Model"
	_model.rotation.y = PI  # glTF 模型面朝 +Z，转到 -Z 与主逻辑一致
	add_child(_model)
	var girl := GirlScene.instantiate()
	_model.add_child(girl)
	_skel = _find_skeleton(girl)
	_collect_meshes(girl)
	_setup_bones()
	_setup_materials()
	_tail_springs = [
		{"bones": ["twin_l_0", "twin_l_1", "twin_l_2"], "rot": Vector3.ZERO, "vel": Vector3.ZERO, "stiff": 46.0, "phase": 0.0, "style": 1},
		{"bones": ["twin_r_0", "twin_r_1", "twin_r_2"], "rot": Vector3.ZERO, "vel": Vector3.ZERO, "stiff": 46.0, "phase": 1.7, "style": 1},
		{"bones": ["pony_0", "pony_1", "pony_2"], "rot": Vector3.ZERO, "vel": Vector3.ZERO, "stiff": 42.0, "phase": 0.6, "style": 2},
		{"bones": ["hairback_0", "hairback_1", "hairback_2"], "rot": Vector3.ZERO, "vel": Vector3.ZERO, "stiff": 40.0, "phase": 1.1, "style": 0},
	]
	_apply_outfit(0)
	_apply_hairstyle(0)
	_pose = _idle_pose()
	_apply_pose(_pose)
	_prev_pos = Vector3.ZERO

func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_skeleton(c)
		if r:
			return r
	return null

func _collect_meshes(n: Node) -> void:
	if n is MeshInstance3D:
		_meshes[n.name] = n
	for c in n.get_children():
		_collect_meshes(c)

func _setup_bones() -> void:
	for i in range(_skel.get_bone_count()):
		var bname := _skel.get_bone_name(i)
		_bone_idx[bname] = i
		_bone_rest_local[bname] = _skel.get_bone_rest(i).basis.orthonormalized()
		var parent := _skel.get_bone_parent(i)
		if parent >= 0:
			_bone_parent_global[bname] = _skel.get_bone_global_rest(parent).basis.orthonormalized()
		else:
			_bone_parent_global[bname] = Basis.IDENTITY
	var pelvis: int = _bone_idx["pelvis"]
	_pelvis_rest_pos = _skel.get_bone_rest(pelvis).origin
	_pelvis_rest_global = _skel.get_bone_global_rest(pelvis).origin
	_pelvis_parent_basis = _bone_parent_global["pelvis"]

func _setup_materials() -> void:
	# 按材质名复制一份并设为各网格的 surface override，换装只改这几份材质。
	for node_name in _meshes.keys():
		var mi: MeshInstance3D = _meshes[node_name]
		for s in range(mi.mesh.get_surface_count()):
			var mat := mi.mesh.surface_get_material(s) as StandardMaterial3D
			if mat == null:
				continue
			if not _mats.has(mat.resource_name):
				var dup := mat.duplicate() as StandardMaterial3D
				dup.resource_name = mat.resource_name
				_mats[mat.resource_name] = dup
			mi.set_surface_override_material(s, _mats[mat.resource_name])

# ---------------------------------------------------------------- 外观接口
func set_outfit(index: int) -> void:
	_outfit = clampi(index, 0, 2)
	_apply_outfit(_outfit)

func _plaid_texture(base: Color, stripe_a: Color, stripe_b: Color, line: Color) -> ImageTexture:
	var s := 256
	var img := Image.create(s, s, false, Image.FORMAT_RGB8)
	for y in range(s):
		for x in range(s):
			var c := base
			var bx := x % 64
			var by := y % 64
			if bx < 26:
				c = c.lerp(stripe_a, 0.55)
			if by < 26:
				c = c.lerp(stripe_b, 0.45)
			if bx >= 30 and bx <= 33 or by >= 30 and by <= 33:
				c = line
			if bx >= 52 and bx <= 54 or by >= 52 and by <= 54:
				c = c.lerp(Color.WHITE, 0.5)
			# 布纹颗粒
			var grain := 0.96 + 0.04 * float((x * 7 + y * 13) % 5) / 4.0
			img.set_pixel(x, y, Color(c.r * grain, c.g * grain, c.b * grain))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _apply_outfit(index: int) -> void:
	if _mats.is_empty():
		return
	var blazer: StandardMaterial3D = _mats.get("Blazer")
	var dark: StandardMaterial3D = _mats.get("BlazerDark")
	var bow: StandardMaterial3D = _mats.get("Bow")
	var stripe: StandardMaterial3D = _mats.get("Stripe")
	var skirt: StandardMaterial3D = _mats.get("Skirt")
	match index:
		0:  # 深蓝经典
			blazer.albedo_color = Color(0.10, 0.14, 0.32)
			dark.albedo_color = Color(0.07, 0.10, 0.24)
			bow.albedo_color = Color(0.78, 0.10, 0.16)
			stripe.albedo_color = Color(0.10, 0.14, 0.32)
			skirt.albedo_color = Color.WHITE
			skirt.albedo_texture = _plaid_texture(Color(0.13, 0.17, 0.38), Color(0.30, 0.36, 0.62), Color(0.08, 0.11, 0.28), Color(0.80, 0.14, 0.20))
		1:  # 灰西装 + 红格裙
			blazer.albedo_color = Color(0.42, 0.43, 0.47)
			dark.albedo_color = Color(0.32, 0.33, 0.37)
			bow.albedo_color = Color(0.78, 0.10, 0.16)
			stripe.albedo_color = Color(0.62, 0.12, 0.16)
			skirt.albedo_color = Color.WHITE
			skirt.albedo_texture = _plaid_texture(Color(0.55, 0.12, 0.16), Color(0.75, 0.30, 0.30), Color(0.38, 0.08, 0.12), Color(0.16, 0.16, 0.20))
		2:  # 黑西装 + 蓝格裙
			blazer.albedo_color = Color(0.09, 0.09, 0.11)
			dark.albedo_color = Color(0.05, 0.05, 0.07)
			bow.albedo_color = Color(0.16, 0.30, 0.72)
			stripe.albedo_color = Color(0.16, 0.30, 0.72)
			skirt.albedo_color = Color.WHITE
			skirt.albedo_texture = _plaid_texture(Color(0.14, 0.26, 0.58), Color(0.34, 0.50, 0.82), Color(0.09, 0.17, 0.42), Color(0.92, 0.94, 0.98))

func set_hairstyle(index: int) -> void:
	_hairstyle = clampi(index, 0, 2)
	_apply_hairstyle(_hairstyle)

func _apply_hairstyle(index: int) -> void:
	var groups := {
		0: ["HairStyle0", "HairBack"],
		1: ["HairStyle1", "TwinTails", "TwinTies"],
		2: ["HairStyle2", "PonyTail", "PonyTie"],
	}
	for g in groups.keys():
		for node_name in groups[g]:
			if _meshes.has(node_name):
				(_meshes[node_name] as MeshInstance3D).visible = g == index

func set_look_target(world_pos: Vector3) -> void:
	_look_target = world_pos
	_has_look = true

func set_sitting(sitting: bool) -> void:
	_sitting = sitting
	if sitting and _action_name in ["jump", "spin", "dance", "crouch"]:
		_action_name = ""

func is_sitting() -> bool:
	return _sitting

func play_action(action_name: String) -> void:
	if not ACTION_DUR.has(action_name):
		return
	if _sitting and action_name in ["jump", "spin", "dance", "crouch"]:
		return
	_action_name = action_name
	_action_t = 0.0
	_action_dur = float(ACTION_DUR[action_name])

func is_busy() -> bool:
	return _action_name != ""

# ---------------------------------------------------------------- 姿态系统（角度，度）
func _idle_pose() -> Dictionary:
	return {
		"hips_pos": Vector3(0, HIP_Y, 0), "hips": Vector3.ZERO,
		"spine": Vector3(-2, 0, 0), "chest": Vector3(-1, 0, 0), "head": Vector3(1, 0, 0),
		"shL": Vector3(0, 0, 8), "shR": Vector3(0, 0, -8),
		"elL": Vector3(12, 0, 3), "elR": Vector3(12, 0, -3),
		"hipL": Vector3.ZERO, "hipR": Vector3.ZERO,
		"kneeL": Vector3(-3, 0, 0), "kneeR": Vector3(-3, 0, 0),
		"ankL": Vector3(2, 0, 0), "ankR": Vector3(2, 0, 0),
		"yaw": 0.0, "skirt_flare": 1.0, "happy": 0.0,
	}

func _merge(base: Dictionary, over: Dictionary) -> Dictionary:
	var out := base.duplicate()
	for k in over.keys():
		out[k] = over[k]
	return out

func _lerp_pose(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	var out := {}
	for k in a.keys():
		var va = a[k]
		var vb = b.get(k, va)
		if va is Vector3:
			out[k] = (va as Vector3).lerp(vb, w)
		else:
			out[k] = lerpf(float(va), float(vb), w)
	return out

## 关键帧插值：keys = [[时刻秒, 部分姿态], ...]，在 idle 基础上覆盖。
func _keys(t: float, keys: Array) -> Dictionary:
	if t <= float(keys[0][0]):
		return _merge(_idle_pose(), keys[0][1])
	for i in range(keys.size() - 1):
		var t0 := float(keys[i][0])
		var t1 := float(keys[i + 1][0])
		if t <= t1:
			var w := smoothstep(0.0, 1.0, (t - t0) / maxf(t1 - t0, 0.001))
			return _lerp_pose(_merge(_idle_pose(), keys[i][1]), _merge(_idle_pose(), keys[i + 1][1]), w)
	return _merge(_idle_pose(), keys[keys.size() - 1][1])

func _locomotion_pose(dt: float) -> Dictionary:
	var p := _idle_pose()
	var speed := clampf(move_speed, 0.0, 5.0)
	var move_amt := clampf(speed / 1.3, 0.0, 1.0)
	var run_amt := clampf((speed - 1.7) / 1.7, 0.0, 1.0)
	if not grounded:
		move_amt *= 0.35
	_walk_phase += dt * (3.6 + speed * 2.4) * (1.0 if speed > 0.05 else 0.0)
	var ph := _walk_phase
	var breathe := sin(_time * 1.9)
	# 待机：呼吸、重心微移、手臂微晃
	p["chest"] = Vector3(-1.0 - breathe * 1.1, 0, sin(_time * 0.55) * 1.2)
	p["spine"] = Vector3(-2.0 - breathe * 0.6, 0, sin(_time * 0.55) * 0.8)
	p["hips_pos"] = Vector3(sin(_time * 0.55) * 0.008, HIP_Y + breathe * 0.003, 0)
	p["head"] = Vector3(1.0 + sin(_time * 0.8) * 1.4, sin(_time * 0.42) * 5.0, sin(_time * 0.63) * 1.6)
	p["shL"] = Vector3(sin(_time * 1.9) * 1.6, 0, 8)
	p["shR"] = Vector3(-sin(_time * 1.9) * 1.6, 0, -8)
	if move_amt > 0.01:
		var swing := sin(ph) * (17.0 + 21.0 * run_amt) * move_amt
		var bob := absf(cos(ph)) * (0.022 + 0.035 * run_amt) * move_amt
		p["hipL"] = Vector3(swing, 0, 1.5)
		p["hipR"] = Vector3(-swing, 0, -1.5)
		p["kneeL"] = Vector3(-(4.0 + maxf(0.0, sin(ph - 0.7)) * (30.0 + 48.0 * run_amt)) * move_amt, 0, 0)
		p["kneeR"] = Vector3(-(4.0 + maxf(0.0, sin(ph + PI - 0.7)) * (30.0 + 48.0 * run_amt)) * move_amt, 0, 0)
		p["ankL"] = Vector3((sin(ph + 0.9) * 13.0 - 2.0) * move_amt, 0, 0)
		p["ankR"] = Vector3((sin(ph + PI + 0.9) * 13.0 - 2.0) * move_amt, 0, 0)
		var arm := swing * (0.72 + 0.25 * run_amt)
		p["shL"] = Vector3(-arm, 0, 8 + run_amt * 4)
		p["shR"] = Vector3(arm, 0, -8 - run_amt * 4)
		p["elL"] = Vector3(14.0 + run_amt * 42.0 + maxf(0.0, -arm) * 0.35, 0, 3)
		p["elR"] = Vector3(14.0 + run_amt * 42.0 + maxf(0.0, arm) * 0.35, 0, -3)
		p["hips_pos"] = Vector3(0, HIP_Y - 0.012 * move_amt - run_amt * 0.02 + bob, 0)
		p["hips"] = Vector3(0, -swing * 0.22, sin(ph) * 3.2 * move_amt)
		p["spine"] = Vector3(-3.0 - run_amt * 11.0, swing * 0.30, 0)
		p["chest"] = Vector3(-2.0 - run_amt * 5.0, swing * 0.22, 0)
		p["head"] = Vector3(2.0 + run_amt * 6.0 + sin(ph * 2.0) * 1.6 * move_amt, 0, 0)
		p["skirt_flare"] = 1.0 + run_amt * 0.07
	if not grounded and _action_name != "jump":
		# 空中（主逻辑跳跃物理时）：收腿张臂
		p = _merge(p, {
			"hipL": Vector3(24, 0, 4), "hipR": Vector3(-12, 0, -4),
			"kneeL": Vector3(-42, 0, 0), "kneeR": Vector3(-26, 0, 0),
			"shL": Vector3(-14, 0, 42), "shR": Vector3(-14, 0, -42),
			"elL": Vector3(18, 0, 6), "elR": Vector3(18, 0, -6),
			"spine": Vector3(-6, 0, 0),
		})
	return p

func _sitting_pose(base: Dictionary) -> Dictionary:
	var sit := _merge(base, {
		"hips_pos": Vector3(0, 0.135, 0.03), "hips": Vector3(-4, 0, 0),
		"spine": Vector3(-5, 0, 0), "chest": Vector3(-2, 0, 0),
		"hipL": Vector3(84, 0, 5), "hipR": Vector3(84, 0, -5),
		"kneeL": Vector3(-82, 0, 0), "kneeR": Vector3(-82, 0, 0),
		"ankL": Vector3(4, 0, 0), "ankR": Vector3(4, 0, 0),
		"shL": Vector3(34, 0, 9), "shR": Vector3(34, 0, -9),
		"elL": Vector3(30, 0, -6), "elR": Vector3(30, 0, 6),
		"skirt_flare": 1.13,
	})
	# 坐姿小动作：晃脚
	var swing := sin(_time * 2.6) * 7.0 * _sit_blend
	sit["kneeL"] = Vector3(-82.0 + swing, 0, 0)
	sit["kneeR"] = Vector3(-82.0 - swing, 0, 0)
	return _lerp_pose(base, sit, smoothstep(0.0, 1.0, _sit_blend))

func _action_pose(t: float) -> Dictionary:
	match _action_name:
		"wave":
			var p := _keys(t, [
				[0.0, {}],
				[0.35, {"shR": Vector3(-6, 0, -158), "elR": Vector3(6, 0, -14), "shL": Vector3(4, 0, 14), "elL": Vector3(24, 0, 5), "head": Vector3(2, -7, -6), "happy": 0.8}],
				[1.95, {"shR": Vector3(-6, 0, -158), "elR": Vector3(6, 0, -14), "shL": Vector3(4, 0, 14), "elL": Vector3(24, 0, 5), "head": Vector3(2, -7, -6), "happy": 0.8}],
				[2.4, {}],
			])
			if t > 0.3 and t < 2.0:
				var w := sin((t - 0.3) * 11.0) * 26.0
				p["elR"] = Vector3(6, 0, -14.0 + w)
				p["hips_pos"] = Vector3(0, HIP_Y + absf(sin((t - 0.3) * 5.5)) * 0.012, 0)
			return p
		"heart":
			var hold := {
				"shL": Vector3(-8, 0, 128), "shR": Vector3(-8, 0, -128),
				"elL": Vector3(6, 0, 106), "elR": Vector3(6, 0, -106),
				"head": Vector3(4, 0, 7), "happy": 1.0,
				"hipL": Vector3(2, 0, 6), "hipR": Vector3(-4, 0, -3), "kneeR": Vector3(-9, 0, 0),
				"hips": Vector3(0, 0, 3), "spine": Vector3(-3, 0, 2),
			}
			var p := _keys(t, [[0.0, {}], [0.55, hold], [2.05, hold], [2.6, {}]])
			if t > 0.5 and t < 2.1:
				p["hips_pos"] = Vector3(0, HIP_Y + absf(sin((t - 0.5) * 6.0)) * 0.016, 0)
				p["head"] = Vector3(4, 0, 7.0 + sin((t - 0.5) * 6.0) * 3.0)
			return p
		"dance":
			var p := _idle_pose()
			var env := smoothstep(0.0, 0.35, t) * smoothstep(4.2, 3.8, t)
			var beat := t * 6.4
			var bounce := absf(sin(beat)) * 0.035
			p["hips_pos"] = Vector3(sin(beat * 0.5) * 0.045, HIP_Y - 0.02 + bounce, 0)
			p["hips"] = Vector3(0, sin(beat * 0.5) * 16.0, sin(beat) * 6.0)
			p["spine"] = Vector3(-7.0 + sin(beat * 2.0) * 3.0, sin(beat * 0.5) * 12.0, sin(beat) * 5.0)
			p["head"] = Vector3(3.0 + sin(beat * 2.0) * 4.0, sin(beat * 0.5) * 14.0, sin(beat) * 7.0)
			p["shL"] = Vector3(sin(beat) * 55.0 - 10.0, 0, 58.0 + cos(beat) * 42.0)
			p["shR"] = Vector3(-sin(beat) * 55.0 - 10.0, 0, -58.0 - cos(beat) * 42.0)
			p["elL"] = Vector3(38.0 + sin(beat * 2.0) * 26.0, 0, 10)
			p["elR"] = Vector3(38.0 - sin(beat * 2.0) * 26.0, 0, -10)
			p["hipL"] = Vector3(maxf(0.0, sin(beat)) * 26.0, 0, 7)
			p["hipR"] = Vector3(maxf(0.0, -sin(beat)) * 26.0, 0, -7)
			p["kneeL"] = Vector3(-12.0 - maxf(0.0, sin(beat)) * 34.0, 0, 0)
			p["kneeR"] = Vector3(-12.0 - maxf(0.0, -sin(beat)) * 34.0, 0, 0)
			p["ankL"] = Vector3(10, 0, 0)
			p["ankR"] = Vector3(10, 0, 0)
			p["skirt_flare"] = 1.10
			p["happy"] = 1.0
			return _lerp_pose(_idle_pose(), p, env)
		"spin":
			var w := clampf(t / 1.7, 0.0, 1.0)
			var ease := w * w * (3.0 - 2.0 * w)
			var env := sin(w * PI)
			var p := _idle_pose()
			p["yaw"] = ease * 360.0
			p["shL"] = Vector3(-4, 0, 8.0 + env * 76.0)
			p["shR"] = Vector3(-4, 0, -8.0 - env * 76.0)
			p["elL"] = Vector3(10, 0, env * 14.0)
			p["elR"] = Vector3(10, 0, -env * 14.0)
			p["hips_pos"] = Vector3(0, HIP_Y + env * 0.035, 0)
			p["ankL"] = Vector3(env * 26.0, 0, 0)
			p["ankR"] = Vector3(env * 26.0, 0, 0)
			p["hipL"] = Vector3(env * 9.0, 0, env * 5.0)
			p["hipR"] = Vector3(-env * 7.0, 0, -env * 5.0)
			p["kneeL"] = Vector3(-4.0 - env * 12.0, 0, 0)
			p["head"] = Vector3(3, 0, env * 6.0)
			p["skirt_flare"] = 1.0 + env * 0.22
			p["happy"] = env
			return p
		"crouch":
			var hold := {
				"hips_pos": Vector3(0, 0.46, 0.10), "hips": Vector3(-14, 0, 0),
				"spine": Vector3(-24, 0, 0), "chest": Vector3(-8, 0, 0), "head": Vector3(16, 0, 0),
				"hipL": Vector3(98, 0, 9), "hipR": Vector3(98, 0, -9),
				"kneeL": Vector3(-108, 0, 0), "kneeR": Vector3(-108, 0, 0),
				"ankL": Vector3(34, 0, 0), "ankR": Vector3(34, 0, 0),
				"shL": Vector3(52, 0, 16), "shR": Vector3(52, 0, -16),
				"elL": Vector3(16, 0, 6), "elR": Vector3(16, 0, -6),
				"skirt_flare": 1.14, "happy": 0.5,
			}
			return _keys(t, [[0.0, {}], [0.55, hold], [1.65, hold], [2.2, {}]])
		"clap":
			var p := _keys(t, [
				[0.0, {}],
				[0.3, {"shL": Vector3(58, 0, -27), "shR": Vector3(58, 0, 27), "elL": Vector3(46, 0, 12), "elR": Vector3(46, 0, -12), "head": Vector3(3, 0, 4), "happy": 1.0}],
				[1.85, {"shL": Vector3(58, 0, -27), "shR": Vector3(58, 0, 27), "elL": Vector3(46, 0, 12), "elR": Vector3(46, 0, -12), "head": Vector3(3, 0, 4), "happy": 1.0}],
				[2.2, {}],
			])
			if t > 0.25 and t < 1.9:
				var c := (sin((t - 0.25) * 13.0) * 0.5 + 0.5) * 15.0
				p["shL"] = Vector3(58, 0, -27.0 + c * 1.25)
				p["shR"] = Vector3(58, 0, 27.0 - c * 1.25)
				p["hips_pos"] = Vector3(0, HIP_Y + absf(sin((t - 0.25) * 6.5)) * 0.014, 0)
			return p
		"bow":
			var hold := {
				"hips_pos": Vector3(0, HIP_Y - 0.015, 0.03),
				"spine": Vector3(-40, 0, 0), "chest": Vector3(-14, 0, 0), "head": Vector3(-12, 0, 0),
				"shL": Vector3(30, 0, 13), "shR": Vector3(30, 0, -13),
				"elL": Vector3(44, 0, -8), "elR": Vector3(44, 0, 8),
				"hipL": Vector3(-6, 0, 2), "hipR": Vector3(-6, 0, -2),
			}
			return _keys(t, [[0.0, {}], [0.6, hold], [1.75, hold], [2.4, {}]])
		"stretch":
			var p := _keys(t, [
				[0.0, {}],
				[0.6, {"shL": Vector3(-6, 0, 166), "shR": Vector3(-6, 0, -166), "elL": Vector3(4, 0, -6), "elR": Vector3(4, 0, 6),
					"hips_pos": Vector3(0, HIP_Y + 0.028, 0), "ankL": Vector3(24, 0, 0), "ankR": Vector3(24, 0, 0),
					"spine": Vector3(-7, 0, 0), "head": Vector3(14, 0, 0), "happy": 0.6}],
				[2.2, {"shL": Vector3(-6, 0, 166), "shR": Vector3(-6, 0, -166), "elL": Vector3(4, 0, -6), "elR": Vector3(4, 0, 6),
					"hips_pos": Vector3(0, HIP_Y + 0.028, 0), "ankL": Vector3(24, 0, 0), "ankR": Vector3(24, 0, 0),
					"spine": Vector3(-7, 0, 0), "head": Vector3(14, 0, 0), "happy": 0.6}],
				[2.8, {}],
			])
			if t > 0.6 and t < 2.2:
				var sway := sin((t - 0.6) * 3.4) * 9.0
				p["spine"] = Vector3(-7, 0, sway)
				p["chest"] = Vector3(-2, 0, sway * 0.6)
				p["head"] = Vector3(14, 0, sway * 0.5)
			return p
		"point":
			var hold := {
				"shR": Vector3(90, 0, -4), "elR": Vector3(3, 0, 0),
				"shL": Vector3(-2, 0, 24), "elL": Vector3(58, 0, -40),
				"spine": Vector3(-4, -12, 0), "chest": Vector3(-2, -8, 0), "head": Vector3(2, -14, 3),
				"hipL": Vector3(7, 0, 7), "hipR": Vector3(-7, 0, -7),
				"kneeL": Vector3(-8, 0, 0), "hips": Vector3(0, -8, 2), "happy": 0.7,
			}
			return _keys(t, [[0.0, {}], [0.35, hold], [1.6, hold], [2.0, {}]])
		"jump":
			var crouch := {
				"hips_pos": Vector3(0, HIP_Y - 0.17, 0.02), "spine": Vector3(-16, 0, 0),
				"hipL": Vector3(42, 0, 5), "hipR": Vector3(42, 0, -5),
				"kneeL": Vector3(-58, 0, 0), "kneeR": Vector3(-58, 0, 0),
				"ankL": Vector3(20, 0, 0), "ankR": Vector3(20, 0, 0),
				"shL": Vector3(-26, 0, 18), "shR": Vector3(-26, 0, -18),
				"elL": Vector3(10, 0, 4), "elR": Vector3(10, 0, -4),
			}
			var air := {
				"hips_pos": Vector3(0, HIP_Y + 0.30, 0), "spine": Vector3(-5, 0, 0), "head": Vector3(6, 0, 0),
				"hipL": Vector3(30, 0, 7), "hipR": Vector3(14, 0, -7),
				"kneeL": Vector3(-64, 0, 0), "kneeR": Vector3(-40, 0, 0),
				"ankL": Vector3(32, 0, 0), "ankR": Vector3(32, 0, 0),
				"shL": Vector3(-10, 0, 152), "shR": Vector3(-10, 0, -152),
				"elL": Vector3(8, 0, -10), "elR": Vector3(8, 0, 10),
				"skirt_flare": 1.16, "happy": 1.0,
			}
			return _keys(t, [[0.0, {}], [0.22, crouch], [0.52, air], [0.82, crouch], [1.05, {}]])
	return _idle_pose()

func _rot_bone(bone_name: String, r: Basis) -> void:
	if not _bone_idx.has(bone_name):
		return
	# Godot bone pose 是绝对局部变换：local = Bp^-1 * R * Bp * Bl
	var bl: Basis = _bone_rest_local[bone_name]
	var bp: Basis = _bone_parent_global[bone_name]
	var p := bp.inverse() * r * bp * bl
	_skel.set_bone_pose_rotation(_bone_idx[bone_name], p.get_rotation_quaternion())

## 旧姿态角度（面朝 -Z 约定）-> 模型空间（面朝 +Z）镜像旋转
func _mirror_euler(e: Vector3) -> Basis:
	return Basis.from_euler(Vector3(deg_to_rad(-e.x), deg_to_rad(-e.y), deg_to_rad(e.z)))

func _apply_pose(p: Dictionary) -> void:
	_model.rotation.y = PI + deg_to_rad(float(p["yaw"]))
	# 骨盆位置：hips_pos.x/z 为相对静止的偏移（z 正=向后），y 为绝对高度
	var hp: Vector3 = p["hips_pos"]
	var delta := Vector3(hp.x, hp.y - HIP_Y, -hp.z)
	var pelvis: int = _bone_idx["pelvis"]
	_skel.set_bone_pose_position(pelvis, _pelvis_rest_pos + _pelvis_parent_basis.inverse() * delta)
	_rot_bone("pelvis", _mirror_euler(p["hips"]))
	var spine: Vector3 = p["spine"]
	_rot_bone("spine_01", _mirror_euler(spine * 0.55))
	_rot_bone("spine_02", _mirror_euler(spine * 0.45))
	_rot_bone("spine_03", _mirror_euler(p["chest"]))
	var head: Vector3 = p["head"]
	_rot_bone("neck_01", _mirror_euler(head * 0.35))
	_rot_bone("Head", _mirror_euler(head * 0.65))
	for side in ["L", "R"]:
		var sgn := 1.0 if side == "L" else -1.0
		var suf := "_l" if side == "L" else "_r"
		var sh: Vector3 = p["sh" + side]
		var el: Vector3 = p["el" + side]
		# T-pose 手臂水平：肩部 z 角以垂臂为 0，换算到模型空间需 ∓90°
		var sh_r := Basis(Vector3.RIGHT, deg_to_rad(-sh.x)) \
			* Basis(Vector3.UP, deg_to_rad(-sh.y)) \
			* Basis(Vector3.BACK, deg_to_rad(sh.z - sgn * 90.0))
		_rot_bone("upperarm" + suf, sh_r)
		_rot_bone("clavicle" + suf, Basis(Vector3.BACK, deg_to_rad((sh.z - sgn * 8.0) * 0.16)))
		# 肘：x 为前屈（绕 Y），z 为侧弯（绕 Z）
		var el_r := Basis(Vector3.BACK, deg_to_rad(el.z)) \
			* Basis(Vector3.UP, deg_to_rad(-sgn * el.x))
		_rot_bone("lowerarm" + suf, el_r)
		_rot_bone("thigh" + suf, _mirror_euler(p["hip" + side]))
		_rot_bone("calf" + suf, _mirror_euler(p["knee" + side]))
		_rot_bone("foot" + suf, _mirror_euler(p["ank" + side]))
	_happy = float(p["happy"])
	_apply_fingers()
	_apply_skirt_bones(float(p["skirt_flare"]))

func _apply_fingers() -> void:
	var curl := 7.0 + _happy * 26.0
	if _action_name in ["clap", "heart", "point"]:
		curl += 18.0
	for suf in ["_l", "_r"]:
		var sgn := 1.0 if suf == "_l" else -1.0
		for finger in ["index", "middle", "ring", "pinky"]:
			for seg_i in range(1, 4):
				var amt: float = curl * [1.0, 0.85, 0.6][seg_i - 1]
				if _action_name == "point" and finger == "index":
					amt = 2.0
				_rot_bone("%s_0%d%s" % [finger, seg_i, suf],
					Basis(Vector3.BACK, deg_to_rad(-sgn * amt)))

func _apply_skirt_bones(flare: float) -> void:
	var sway: Vector3 = _skirt_spring["rot"]
	var sway_r := _mirror_euler(Vector3(rad_to_deg(sway.x), 0, rad_to_deg(sway.z)))
	for k in range(8):
		var a := float(k) / 8.0 * TAU
		var axis := Vector3(cos(a), 0, -sin(a))
		var flare_r := Basis(axis, -(flare - 1.0) * 0.85)
		_rot_bone("skirt_%d" % k, sway_r * flare_r)

# ---------------------------------------------------------------- 主循环
func _process(dt: float) -> void:
	if dt <= 0.0:
		return
	_time += dt
	# 速度估计（头发/裙摆惯性）
	var gp := global_position
	var inst_vel := (gp - _prev_pos) / dt
	_prev_pos = gp
	if inst_vel.length() < 8.0:
		_vel = _vel.lerp(inst_vel, 1.0 - exp(-dt * 7.0))
	# 坐姿过渡
	_sit_blend = move_toward(_sit_blend, 1.0 if _sitting else 0.0, dt * 2.6)

	var target := _locomotion_pose(dt)
	if _sit_blend > 0.001:
		target = _sitting_pose(target)
	if _action_name != "":
		_action_t += dt
		if _action_t >= _action_dur:
			_action_name = ""
		else:
			var ap := _action_pose(_action_t)
			if _sitting:
				# 坐姿时保留腿/骨盆，只叠上半身动作
				for k in ["hips_pos", "hips", "hipL", "hipR", "kneeL", "kneeR", "ankL", "ankR", "yaw"]:
					ap[k] = target[k]
			var blend := smoothstep(0.0, 0.16, _action_t) * smoothstep(_action_dur, _action_dur - 0.22, _action_t)
			target = _lerp_pose(target, ap, clampf(blend, 0.0, 1.0))
	# 视线
	if _has_look and _action_name == "":
		var local := to_local(_look_target)
		var dir := local - Vector3(0, 1.45, 0)
		var want_yaw := clampf(rad_to_deg(atan2(-dir.x, -dir.z)), -38.0, 38.0)
		var want_pitch := clampf(rad_to_deg(atan2(dir.y, Vector2(dir.x, dir.z).length())), -22.0, 26.0)
		_look_yaw = lerpf(_look_yaw, want_yaw, 1.0 - exp(-dt * 6.0))
		_look_pitch = lerpf(_look_pitch, want_pitch, 1.0 - exp(-dt * 6.0))
		var hd: Vector3 = target["head"]
		target["head"] = Vector3(hd.x + _look_pitch, hd.y + _look_yaw, hd.z)
	# 姿态平滑（动作/走路都走同一条平滑，杜绝跳变）
	var w := 1.0 - exp(-dt * 16.0)
	_pose = _lerp_pose(_pose, target, w)
	# yaw 单独快速跟随，避免 spin 被平滑拖慢
	_pose["yaw"] = lerpf(float(_pose["yaw"]), float(target["yaw"]), 1.0 - exp(-dt * 30.0))
	_apply_pose(_pose)
	_update_springs(dt)

func _update_springs(dt: float) -> void:
	var steps := clampi(int(ceil(dt / (1.0 / 60.0))), 1, 14)
	for _step in range(steps):
		_update_springs_step(dt / float(steps))
	# 把弹簧状态写到骨骼
	_apply_skirt_bones(float(_pose.get("skirt_flare", 1.0)))
	for sp in _tail_springs:
		if int(sp["style"]) != _hairstyle:
			continue
		var rot: Vector3 = sp["rot"]
		var bones: Array = sp["bones"]
		for i in range(bones.size()):
			var amt := 0.45 + 0.38 * float(i)
			_rot_bone(bones[i], _mirror_euler(Vector3(rad_to_deg(rot.x * amt), 0, rad_to_deg(rot.z * amt))))

func _update_springs_step(dt: float) -> void:
	var local_vel := global_transform.basis.inverse() * _vel
	var sway := sin(_walk_phase) * clampf(move_speed, 0.0, 3.0) * 0.02
	# 裙摆弹簧
	var skirt_target := Vector3(
		clampf(local_vel.z * 0.055, -0.30, 0.30) + sway * 0.4 + _sit_blend * 1.0,
		0.0,
		clampf(-local_vel.x * 0.055, -0.30, 0.30) + sway)
	var srot: Vector3 = _skirt_spring["rot"]
	var svel: Vector3 = _skirt_spring["vel"]
	svel = (svel + ((skirt_target - srot) * 55.0 - svel * 7.5) * dt).limit_length(14.0)
	srot += svel * dt
	_skirt_spring["rot"] = srot
	_skirt_spring["vel"] = svel
	# 发尾弹簧（仅当前发型）
	for sp in _tail_springs:
		if int(sp["style"]) != _hairstyle:
			continue
		var idle_sway := sin(_time * 1.7 + float(sp["phase"])) * 0.020
		var want := Vector3(
			clampf(local_vel.z * 0.050, -0.30, 0.30) + idle_sway,
			0.0,
			clampf(-local_vel.x * 0.050, -0.30, 0.30) + idle_sway * 0.7)
		var rot: Vector3 = sp["rot"]
		var vel: Vector3 = sp["vel"]
		vel = (vel + ((want - rot) * float(sp["stiff"]) - vel * 6.5) * dt).limit_length(14.0)
		rot += vel * dt
		sp["rot"] = rot
		sp["vel"] = vel
