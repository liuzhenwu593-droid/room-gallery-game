class_name RoomCharacter
extends Node3D
## 原创成年女生角色：JK 制服，程序化平滑建模（球/胶囊/车削曲面，无方块小人，无外部素材）。
## 身高约 1.62m，原点在脚底中心，面朝 -Z。坐姿时根节点应放在座面高度（hips 约在根上 0.13m）。
## 主逻辑每帧写入 move_speed / grounded；动作、换装、发型、视线见下方接口。

var move_speed: float = 0.0
var grounded: bool = true

const HIP_Y := 0.84

var _model: Node3D
var _hips: Node3D
var _spine: Node3D
var _chest: Node3D
var _head: Node3D
var _skirt: Node3D
var _skirt_mesh: MeshInstance3D
var _joints: Dictionary = {}

var _mat_skin: StandardMaterial3D
var _mat_hair: StandardMaterial3D
var _mat_hair_light: StandardMaterial3D
var _mat_blazer: StandardMaterial3D
var _mat_blazer_dark: StandardMaterial3D
var _mat_shirt: StandardMaterial3D
var _mat_bow: StandardMaterial3D
var _mat_skirt: StandardMaterial3D
var _mat_sock: StandardMaterial3D
var _mat_stripe: StandardMaterial3D
var _mat_shoe: StandardMaterial3D

var _hair_groups: Array = []          # 0 披发 / 1 双马尾 / 2 单马尾 的专属部件组
var _spring_chains: Array = []        # {node, rest:Vector3, vel:Vector3, stiff, phase}
var _eyes: Array = []
var _mouth: MeshInstance3D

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
var _skirt_rot: Vector3 = Vector3.ZERO
var _skirt_vel: Vector3 = Vector3.ZERO
var _happy: float = 0.0
var _built: bool = false

const ACTION_DUR := {
	"wave": 2.4, "heart": 2.6, "dance": 4.2, "spin": 1.7, "crouch": 2.2,
	"clap": 2.2, "bow": 2.4, "stretch": 2.8, "point": 2.0, "jump": 1.05,
}

# ---------------------------------------------------------------- 材质/网格工具
func _mat(c: Color, rough: float = 0.75, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metallic
	return m

func _sphere(parent: Node3D, pos: Vector3, scl: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 22
	sm.rings = 15
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	mi.scale = scl
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _capsule(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material, rot: Vector3 = Vector3.ZERO, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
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
	mi.scale = scl
	parent.add_child(mi)
	return mi

func _cylinder(parent: Node3D, pos: Vector3, r_top: float, r_bot: float, height: float, mat: Material, rot: Vector3 = Vector3.ZERO, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r_top
	cm.bottom_radius = r_bot
	cm.height = height
	cm.radial_segments = 28
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	parent.add_child(mi)
	return mi

func _torus(parent: Node3D, pos: Vector3, inner: float, outer: float, mat: Material, rot: Vector3 = Vector3.ZERO, scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = inner
	tm.outer_radius = outer
	tm.rings = 28
	tm.ring_segments = 12
	mi.mesh = tm
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	parent.add_child(mi)
	return mi

## 车削曲面：profile = [[半径, y], ...] 自下而上；pleats>0 时半径随角度起伏做百褶。
func _lathe(parent: Node3D, profile: Array, mat: Material, z_scale: float = 1.0, pleats: int = 0, pleat_amp: float = 0.0, uv_repeat: float = 1.0) -> MeshInstance3D:
	var seg := 52
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(profile.size() - 1):
		var r0: float = profile[i][0]
		var y0: float = profile[i][1]
		var r1: float = profile[i + 1][0]
		var y1: float = profile[i + 1][1]
		for j in range(seg):
			var a0 := TAU * float(j) / float(seg)
			var a1 := TAU * float(j + 1) / float(seg)
			var p := func(a: float, r: float, y: float) -> Vector3:
				var rr := r
				if pleats > 0:
					rr *= 1.0 + pleat_amp * cos(a * float(pleats))
				return Vector3(cos(a) * rr, y, sin(a) * rr * z_scale)
			var v00: Vector3 = p.call(a0, r0, y0)
			var v10: Vector3 = p.call(a1, r0, y0)
			var v01: Vector3 = p.call(a0, r1, y1)
			var v11: Vector3 = p.call(a1, r1, y1)
			var u0 := float(j) / float(seg) * uv_repeat
			var u1 := float(j + 1) / float(seg) * uv_repeat
			var w0 := float(i) / float(profile.size() - 1)
			var w1 := float(i + 1) / float(profile.size() - 1)
			st.set_uv(Vector2(u0, w0)); st.add_vertex(v00)
			st.set_uv(Vector2(u1, w0)); st.add_vertex(v10)
			st.set_uv(Vector2(u0, w1)); st.add_vertex(v01)
			st.set_uv(Vector2(u1, w0)); st.add_vertex(v10)
			st.set_uv(Vector2(u1, w1)); st.add_vertex(v11)
			st.set_uv(Vector2(u0, w1)); st.add_vertex(v01)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	parent.add_child(mi)
	return mi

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
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _node(parent: Node3D, pos: Vector3, node_name: String = "") -> Node3D:
	var n := Node3D.new()
	n.position = pos
	if node_name != "":
		n.name = node_name
	parent.add_child(n)
	return n

# ---------------------------------------------------------------- 建模
func _init() -> void:
	_build()

func _build() -> void:
	if _built:
		return
	_built = true
	_mat_skin = _mat(Color(1.0, 0.85, 0.74), 0.55)
	_mat_hair = _mat(Color(0.16, 0.09, 0.06), 0.45)
	_mat_hair_light = _mat(Color(0.24, 0.14, 0.09), 0.4)
	_mat_blazer = _mat(Color(0.10, 0.14, 0.32), 0.8)
	_mat_blazer_dark = _mat(Color(0.07, 0.10, 0.24), 0.8)
	_mat_shirt = _mat(Color(0.97, 0.97, 0.99), 0.7)
	_mat_bow = _mat(Color(0.78, 0.10, 0.16), 0.55)
	_mat_skirt = StandardMaterial3D.new()
	_mat_skirt.roughness = 0.85
	_mat_skirt.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_sock = _mat(Color(0.96, 0.96, 0.98), 0.8)
	_mat_stripe = _mat(Color(0.10, 0.14, 0.32), 0.7)
	_mat_shoe = _mat(Color(0.16, 0.09, 0.06), 0.35)

	_model = _node(self, Vector3.ZERO, "Model")
	_hips = _node(_model, Vector3(0, HIP_Y, 0), "Hips")
	_joints["hips"] = _hips
	# 骨盆（裙下打底，避免空隙）
	_sphere(_hips, Vector3(0, 0.01, 0), Vector3(0.145, 0.105, 0.105), _mat_blazer_dark)

	_spine = _node(_hips, Vector3(0, 0.08, 0), "Spine")
	_joints["spine"] = _spine
	_chest = _node(_spine, Vector3(0, 0.20, 0), "Chest")
	_joints["chest"] = _chest

	# 西装躯干（车削，椭圆截面）
	_lathe(_chest, [
		[0.148, -0.31], [0.138, -0.24], [0.118, -0.14], [0.122, -0.04],
		[0.138, 0.05], [0.140, 0.12], [0.122, 0.19], [0.075, 0.235], [0.045, 0.25],
	], _mat_blazer, 0.76)
	# 肩部圆润过渡
	_sphere(_chest, Vector3(0, 0.175, 0), Vector3(0.165, 0.075, 0.105), _mat_blazer)
	# 胸部柔和轮廓（西装面料下）
	_sphere(_chest, Vector3(-0.056, 0.005, -0.070), Vector3(0.054, 0.048, 0.032), _mat_blazer)
	_sphere(_chest, Vector3(0.056, 0.005, -0.070), Vector3(0.054, 0.048, 0.032), _mat_blazer)
	# 白衬衫前襟 + V 领
	_sphere(_chest, Vector3(0, 0.10, -0.088), Vector3(0.068, 0.135, 0.038), _mat_shirt, Vector3(deg_to_rad(-6), 0, 0))
	# 翻领
	_sphere(_chest, Vector3(-0.072, 0.105, -0.098), Vector3(0.034, 0.125, 0.016), _mat_blazer_dark, Vector3(deg_to_rad(-8), deg_to_rad(14), deg_to_rad(-24)))
	_sphere(_chest, Vector3(0.072, 0.105, -0.098), Vector3(0.034, 0.125, 0.016), _mat_blazer_dark, Vector3(deg_to_rad(-8), deg_to_rad(-14), deg_to_rad(24)))
	# 衬衫领
	_torus(_chest, Vector3(0, 0.235, -0.008), 0.038, 0.062, _mat_shirt, Vector3(deg_to_rad(90), 0, 0), Vector3(1, 1, 0.8))
	# 红领结
	var bow := _node(_chest, Vector3(0, 0.205, -0.112), "Bow")
	_sphere(bow, Vector3(-0.038, 0, 0), Vector3(0.042, 0.026, 0.014), _mat_bow, Vector3(0, 0, deg_to_rad(18)))
	_sphere(bow, Vector3(0.038, 0, 0), Vector3(0.042, 0.026, 0.014), _mat_bow, Vector3(0, 0, deg_to_rad(-18)))
	_sphere(bow, Vector3(-0.020, -0.045, -0.002), Vector3(0.016, 0.034, 0.010), _mat_bow, Vector3(0, 0, deg_to_rad(14)))
	_sphere(bow, Vector3(0.020, -0.045, -0.002), Vector3(0.016, 0.034, 0.010), _mat_bow, Vector3(0, 0, deg_to_rad(-14)))
	_sphere(bow, Vector3.ZERO, Vector3(0.018, 0.018, 0.016), _mat_bow)
	# 金纽扣 + 口袋盖 + 胸袋手帕
	var mat_gold := _mat(Color(0.85, 0.65, 0.25), 0.3, 0.8)
	_sphere(_chest, Vector3(0, -0.075, -0.104), Vector3.ONE * 0.013, mat_gold)
	_sphere(_chest, Vector3(0, -0.165, -0.098), Vector3.ONE * 0.013, mat_gold)
	_sphere(_chest, Vector3(-0.098, -0.20, -0.078), Vector3(0.046, 0.017, 0.013), _mat_blazer_dark, Vector3(0, deg_to_rad(28), 0))
	_sphere(_chest, Vector3(0.098, -0.20, -0.078), Vector3(0.046, 0.017, 0.013), _mat_blazer_dark, Vector3(0, deg_to_rad(-28), 0))
	_sphere(_chest, Vector3(0.088, 0.085, -0.088), Vector3(0.026, 0.010, 0.010), _mat_shirt, Vector3(0, deg_to_rad(-24), deg_to_rad(-8)))

	_build_arm(1.0)   # 左 +X
	_build_arm(-1.0)  # 右 -X
	_build_leg(1.0)
	_build_leg(-1.0)
	_build_skirt()
	_build_head()
	_apply_outfit(0)
	_pose = _idle_pose()
	_apply_pose(_pose)
	_prev_pos = Vector3.ZERO

func _build_arm(side: float) -> void:
	var tag := "L" if side > 0.0 else "R"
	var sh := _node(_chest, Vector3(side * 0.172, 0.155, 0), "Shoulder" + tag)
	_joints["sh" + tag] = sh
	_sphere(sh, Vector3.ZERO, Vector3.ONE * 0.060, _mat_blazer)
	_capsule(sh, Vector3(0, -0.125, 0), 0.047, 0.30, _mat_blazer, Vector3.ZERO, Vector3(1, 1, 0.92))
	var el := _node(sh, Vector3(0, -0.26, 0), "Elbow" + tag)
	_joints["el" + tag] = el
	_sphere(el, Vector3.ZERO, Vector3.ONE * 0.042, _mat_blazer)
	_capsule(el, Vector3(0, -0.105, 0), 0.040, 0.26, _mat_blazer, Vector3.ZERO, Vector3(1, 1, 0.92))
	_cylinder(el, Vector3(0, -0.215, 0), 0.044, 0.047, 0.045, _mat_shirt)  # 袖口
	var hand := _node(el, Vector3(0, -0.245, 0), "Hand" + tag)
	_sphere(hand, Vector3(0, -0.030, 0), Vector3(0.033, 0.046, 0.017), _mat_skin)
	for i in range(4):
		var fx := -0.021 + float(i) * 0.014
		_capsule(hand, Vector3(fx, -0.082, -0.002), 0.0072, 0.042, _mat_skin, Vector3(deg_to_rad(-6), 0, deg_to_rad(fx * 260.0)))
	_capsule(hand, Vector3(side * 0.034, -0.045, -0.010), 0.008, 0.038, _mat_skin, Vector3(deg_to_rad(-18), 0, deg_to_rad(side * 42.0)))

func _build_leg(side: float) -> void:
	var tag := "L" if side > 0.0 else "R"
	var hip := _node(_hips, Vector3(side * 0.086, -0.02, 0), "Hip" + tag)
	_joints["hip" + tag] = hip
	_capsule(hip, Vector3(0, -0.175, 0), 0.064, 0.42, _mat_skin, Vector3.ZERO, Vector3(1, 1, 0.92))
	_sphere(hip, Vector3(0, -0.02, 0), Vector3(0.068, 0.075, 0.064), _mat_skin)
	var knee := _node(hip, Vector3(0, -0.37, 0), "Knee" + tag)
	_joints["knee" + tag] = knee
	_sphere(knee, Vector3(0, 0, -0.008), Vector3(0.050, 0.052, 0.048), _mat_skin)
	_capsule(knee, Vector3(0, -0.085, 0.004), 0.052, 0.22, _mat_skin, Vector3.ZERO, Vector3(0.95, 1, 0.9))  # 小腿肚
	# 中筒袜
	_capsule(knee, Vector3(0, -0.245, 0), 0.047, 0.26, _mat_sock, Vector3.ZERO, Vector3(0.95, 1, 0.9))
	_torus(knee, Vector3(0, -0.145, 0), 0.040, 0.052, _mat_stripe, Vector3(deg_to_rad(90), 0, 0), Vector3(0.95, 0.9, 1))
	_torus(knee, Vector3(0, -0.168, 0), 0.040, 0.051, _mat_stripe, Vector3(deg_to_rad(90), 0, 0), Vector3(0.95, 0.9, 1))
	var ank := _node(knee, Vector3(0, -0.36, 0), "Ankle" + tag)
	_joints["ank" + tag] = ank
	# 小皮鞋：鞋身+鞋头+低跟+搭扣带
	_sphere(ank, Vector3(0, -0.052, -0.030), Vector3(0.046, 0.034, 0.098), _mat_shoe)
	_sphere(ank, Vector3(0, -0.062, -0.105), Vector3(0.042, 0.026, 0.045), _mat_shoe)
	_sphere(ank, Vector3(0, -0.082, -0.028), Vector3(0.048, 0.012, 0.108), _mat(Color(0.08, 0.05, 0.04), 0.6))
	_cylinder(ank, Vector3(0, -0.072, 0.048), 0.020, 0.024, 0.036, _mat_shoe)
	_torus(ank, Vector3(0, -0.028, -0.018), 0.038, 0.048, _mat_shoe, Vector3(deg_to_rad(78), 0, 0), Vector3(1, 1, 0.75))

func _build_skirt() -> void:
	_skirt = _node(_hips, Vector3(0, 0.095, 0), "Skirt")
	_cylinder(_skirt, Vector3(0, 0.005, 0), 0.128, 0.134, 0.05, _mat_blazer_dark, Vector3.ZERO, Vector3(1, 1, 0.80))
	_skirt_mesh = _lathe(_skirt, [
		[0.218, -0.345], [0.205, -0.30], [0.185, -0.22], [0.162, -0.14],
		[0.144, -0.07], [0.133, -0.015], [0.130, 0.01],
	], _mat_skirt, 0.84, 14, 0.045, 3.0)
	# 裙摆内衬（深色，防止透空）
	_lathe(_skirt, [[0.205, -0.335], [0.150, -0.10], [0.128, 0.0]], _mat_blazer_dark, 0.84, 14, 0.04)

func _build_head() -> void:
	_head = _node(_chest, Vector3(0, 0.245, 0), "Head")
	_joints["head"] = _head
	_capsule(_head, Vector3(0, -0.035, 0.004), 0.034, 0.11, _mat_skin)  # 脖子
	var hc := Vector3(0, 0.115, 0)  # 头心，头顶约 1.60
	_sphere(_head, hc, Vector3(0.104, 0.121, 0.107), _mat_skin)
	_sphere(_head, hc + Vector3(0, -0.072, -0.028), Vector3(0.068, 0.058, 0.068), _mat_skin)  # 下颌/下巴
	_sphere(_head, hc + Vector3(-0.102, -0.01, 0.004), Vector3(0.016, 0.028, 0.024), _mat_skin)  # 耳
	_sphere(_head, hc + Vector3(0.102, -0.01, 0.004), Vector3(0.016, 0.028, 0.024), _mat_skin)
	# 五官
	var mat_eye := _mat(Color(0.13, 0.07, 0.05), 0.25)
	var mat_iris := _mat(Color(0.36, 0.18, 0.09), 0.2)
	var mat_white := _mat(Color.WHITE, 0.3)
	for side in [1.0, -1.0]:
		var eye := _sphere(_head, hc + Vector3(side * 0.043, -0.002, -0.100), Vector3(0.019, 0.028, 0.009), mat_eye)
		_eyes.append(eye)
		_sphere(_head, hc + Vector3(side * 0.043, -0.005, -0.107), Vector3(0.011, 0.018, 0.005), mat_iris)
		_sphere(_head, hc + Vector3(side * 0.037, 0.006, -0.110), Vector3.ONE * 0.005, mat_white)
		# 上眼睑线
		_sphere(_head, hc + Vector3(side * 0.044, 0.026, -0.099), Vector3(0.022, 0.006, 0.007), mat_eye, Vector3(0, 0, deg_to_rad(side * -9.0)))
		# 眉毛
		_capsule(_head, hc + Vector3(side * 0.045, 0.056, -0.096), 0.0045, 0.042, _mat_hair, Vector3(0, deg_to_rad(side * -18.0), deg_to_rad(90.0 + side * 10.0)))
		# 腮红
		var blush_mat := _mat(Color(1.0, 0.55, 0.55, 0.38), 0.9)
		blush_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_sphere(_head, hc + Vector3(side * 0.066, -0.036, -0.082), Vector3(0.024, 0.013, 0.008), blush_mat, Vector3(0, deg_to_rad(side * 34.0), 0))
	_sphere(_head, hc + Vector3(0, -0.026, -0.106), Vector3(0.008, 0.012, 0.008), _mat(Color(0.96, 0.76, 0.64), 0.6))  # 鼻
	_mouth = _sphere(_head, hc + Vector3(0, -0.060, -0.098), Vector3(0.016, 0.007, 0.006), _mat(Color(0.82, 0.36, 0.38), 0.45))

	# ---- 头发：发帽 + 刘海（所有发型共用）
	_sphere(_head, hc + Vector3(0, 0.028, 0.026), Vector3(0.118, 0.130, 0.119), _mat_hair)
	_sphere(_head, hc + Vector3(0, 0.088, -0.048), Vector3(0.112, 0.068, 0.078), _mat_hair)  # 刘海主体
	for i in range(5):  # 刘海发梢
		var fx := -0.072 + float(i) * 0.036
		var dip := 0.010 * (1.0 - absf(float(i) - 2.0) / 2.5)
		_sphere(_head, hc + Vector3(fx, 0.070 - dip, -0.094), Vector3(0.021, 0.034, 0.018), _mat_hair, Vector3(deg_to_rad(10), 0, deg_to_rad(fx * 90.0)))
	# 头顶高光发束
	_sphere(_head, hc + Vector3(-0.035, 0.128, -0.010), Vector3(0.055, 0.030, 0.075), _mat_hair_light, Vector3(deg_to_rad(-12), 0, deg_to_rad(18)))

	for g in range(3):
		_hair_groups.append(_node(_head, Vector3.ZERO, "HairStyle%d" % g))
	# 0 披发：两侧鬓发 + 背后长发链（弹簧）
	for side in [1.0, -1.0]:
		_sphere(_hair_groups[0], hc + Vector3(side * 0.108, -0.10, -0.018), Vector3(0.034, 0.17, 0.046), _mat_hair, Vector3(deg_to_rad(4), 0, deg_to_rad(side * 5.0)))
		_sphere(_hair_groups[0], hc + Vector3(side * 0.112, -0.28, 0.0), Vector3(0.028, 0.13, 0.038), _mat_hair, Vector3(0, 0, deg_to_rad(side * 3.0)))
	_make_chain(_hair_groups[0], hc + Vector3(0, 0.10, 0.085), Vector3(deg_to_rad(-7), 0, 0), 4, 0.155,
		[Vector3(0.125, 0.13, 0.052), Vector3(0.120, 0.13, 0.048), Vector3(0.108, 0.12, 0.042), Vector3(0.082, 0.11, 0.034)], 0.0)
	# 1 双马尾
	for side in [1.0, -1.0]:
		_sphere(_hair_groups[1], hc + Vector3(side * 0.112, 0.085, 0.018), Vector3.ONE * 0.030, _mat_bow)  # 发圈
		_sphere(_hair_groups[1], hc + Vector3(side * 0.104, -0.06, -0.020), Vector3(0.028, 0.11, 0.038), _mat_hair)
		_make_chain(_hair_groups[1], hc + Vector3(side * 0.118, 0.085, 0.022), Vector3(deg_to_rad(-4), 0, deg_to_rad(side * 16.0)), 4, 0.14,
			[Vector3(0.052, 0.105, 0.052), Vector3(0.048, 0.10, 0.048), Vector3(0.040, 0.095, 0.040), Vector3(0.028, 0.085, 0.028)], side)
	# 2 单马尾
	_sphere(_hair_groups[2], hc + Vector3(0, 0.135, 0.082), Vector3.ONE * 0.032, _mat_bow)
	for side in [1.0, -1.0]:
		_sphere(_hair_groups[2], hc + Vector3(side * 0.106, -0.07, -0.016), Vector3(0.028, 0.12, 0.038), _mat_hair)
	_make_chain(_hair_groups[2], hc + Vector3(0, 0.135, 0.088), Vector3(deg_to_rad(-20), 0, 0), 4, 0.145,
		[Vector3(0.058, 0.11, 0.058), Vector3(0.052, 0.105, 0.052), Vector3(0.044, 0.10, 0.044), Vector3(0.030, 0.09, 0.030)], 0.0)
	_apply_hairstyle(0)

## 头发弹簧链：每节一个关节 + 拉长球发束，rest 为静止姿态。
func _make_chain(parent: Node3D, root_pos: Vector3, rest_rot: Vector3, count: int, seg_len: float, radii: Array, side: float) -> void:
	var cur := _node(parent, root_pos)
	cur.rotation = rest_rot
	for i in range(count):
		var r: Vector3 = radii[i]
		_capsule(cur, Vector3(0, -seg_len * 0.5, 0), r.x * 0.90, seg_len + r.x * 1.1, _mat_hair, Vector3.ZERO, Vector3(1, 1, r.z / r.x))
		_sphere(cur, Vector3(0, -seg_len * 0.52, 0), Vector3(r.x, minf(r.y, seg_len * 0.60), r.z), _mat_hair)
		_spring_chains.append({
			"node": cur, "rest": cur.rotation, "vel": Vector3.ZERO,
			"stiff": 42.0 - float(i) * 7.0, "phase": float(i) * 0.9 + side * 1.7,
			"group": parent,
		})
		if i < count - 1:
			var nxt := _node(cur, Vector3(0, -seg_len, 0))
			nxt.rotation = Vector3(deg_to_rad(-2.5), 0, deg_to_rad(side * 2.0))
			cur = nxt

# ---------------------------------------------------------------- 外观接口
func set_outfit(index: int) -> void:
	_outfit = clampi(index, 0, 2)
	_apply_outfit(_outfit)

func _apply_outfit(index: int) -> void:
	match index:
		0:  # 深蓝经典
			_mat_blazer.albedo_color = Color(0.10, 0.14, 0.32)
			_mat_blazer_dark.albedo_color = Color(0.07, 0.10, 0.24)
			_mat_bow.albedo_color = Color(0.78, 0.10, 0.16)
			_mat_stripe.albedo_color = Color(0.10, 0.14, 0.32)
			_mat_skirt.albedo_texture = _plaid_texture(Color(0.13, 0.17, 0.38), Color(0.30, 0.36, 0.62), Color(0.08, 0.11, 0.28), Color(0.80, 0.14, 0.20))
		1:  # 灰西装 + 红格裙
			_mat_blazer.albedo_color = Color(0.42, 0.43, 0.47)
			_mat_blazer_dark.albedo_color = Color(0.32, 0.33, 0.37)
			_mat_bow.albedo_color = Color(0.78, 0.10, 0.16)
			_mat_stripe.albedo_color = Color(0.62, 0.12, 0.16)
			_mat_skirt.albedo_texture = _plaid_texture(Color(0.55, 0.12, 0.16), Color(0.75, 0.30, 0.30), Color(0.38, 0.08, 0.12), Color(0.16, 0.16, 0.20))
		2:  # 黑西装 + 蓝格裙
			_mat_blazer.albedo_color = Color(0.09, 0.09, 0.11)
			_mat_blazer_dark.albedo_color = Color(0.05, 0.05, 0.07)
			_mat_bow.albedo_color = Color(0.16, 0.30, 0.72)
			_mat_stripe.albedo_color = Color(0.16, 0.30, 0.72)
			_mat_skirt.albedo_texture = _plaid_texture(Color(0.14, 0.26, 0.58), Color(0.34, 0.50, 0.82), Color(0.09, 0.17, 0.42), Color(0.92, 0.94, 0.98))

func set_hairstyle(index: int) -> void:
	_hairstyle = clampi(index, 0, 2)
	_apply_hairstyle(_hairstyle)

func _apply_hairstyle(index: int) -> void:
	for i in range(_hair_groups.size()):
		(_hair_groups[i] as Node3D).visible = i == index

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

func _apply_pose(p: Dictionary) -> void:
	_hips.position = p["hips_pos"]
	_model.rotation.y = deg_to_rad(float(p["yaw"]))
	for key in ["hips", "spine", "chest", "head", "shL", "shR", "elL", "elR", "hipL", "hipR", "kneeL", "kneeR", "ankL", "ankR"]:
		var n: Node3D = _joints[key]
		var e: Vector3 = p[key]
		n.rotation = Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z))
	var flare := float(p["skirt_flare"])
	_skirt_mesh.scale = Vector3(flare, 1.0, flare)
	_happy = float(p["happy"])
	for eye in _eyes:
		var e := eye as MeshInstance3D
		e.scale = Vector3(0.019, 0.028 * (1.0 - _happy * 0.55), 0.009)
	if _mouth:
		_mouth.scale = Vector3(0.016 + _happy * 0.007, 0.007 + _happy * 0.006, 0.006)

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

func _update_springs_step(dt: float) -> void:
	var local_vel := global_transform.basis.inverse() * _vel
	var sway := sin(_walk_phase) * clampf(move_speed, 0.0, 3.0) * 0.02
	# 裙摆弹簧
	var skirt_target := Vector3(
		clampf(local_vel.z * 0.055, -0.30, 0.30) + sway * 0.4 + _sit_blend * 0.68,
		0.0,
		clampf(-local_vel.x * 0.055, -0.30, 0.30) + sway)
	_skirt_vel = (_skirt_vel + ((skirt_target - _skirt_rot) * 55.0 - _skirt_vel * 7.5) * dt).limit_length(14.0)
	_skirt_rot += _skirt_vel * dt
	_skirt.rotation = _skirt_rot
	# 头发链弹簧（仅当前发型）
	var active_group: Node3D = _hair_groups[_hairstyle]
	for c in _spring_chains:
		if c["group"] != active_group:
			continue
		var node: Node3D = c["node"]
		var rest: Vector3 = c["rest"]
		var idle_sway := sin(_time * 1.7 + float(c["phase"])) * 0.018
		var want := rest + Vector3(
			clampf(local_vel.z * 0.045, -0.28, 0.28) + idle_sway,
			0.0,
			clampf(-local_vel.x * 0.045, -0.28, 0.28) + idle_sway * 0.7)
		var vel: Vector3 = c["vel"]
		vel = (vel + ((want - node.rotation) * float(c["stiff"]) - vel * 6.5) * dt).limit_length(14.0)
		c["vel"] = vel
		node.rotation += vel * dt
