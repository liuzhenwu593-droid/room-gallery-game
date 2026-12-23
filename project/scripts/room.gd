class_name RoomBuilder
extends Node3D
## 温馨复古图片墙小房间（全部程序化建模 + 自制贴图，见 assets/README.txt）。
##
## 布局约定（与 SPEC 一致，不得改）：
##   内尺寸 7m(x) × 3.1m(高) × 5.6m(z)，原点 = 房间中心地面。
##   北墙 z=-2.8 主图片墙 8 幅（索引 0-7，上排左→右，再下排左→右）；
##   西墙 x=-3.5 侧墙 4 幅（索引 8-11，上排 z=-1.55,0.0，再下排）；
##   东墙 x=+3.5 大电视 + 木质墙板；南墙 z=+2.8 窗户+窗帘；
##   沙发面朝东墙电视（坐下看 +X）。人物可走范围 room_bounds。
##
## 主逻辑接口：build / picture_count / set_picture / get_picture_transform /
## tv_screen / set_tv_texture / get_sofa_seat_transform / get_sofa_stand_transform /
## set_lamp / set_curtains / set_daytime / set_weather / set_theme /
## room_bounds / lamp_pos / curtain_pos / tv_pos / sofa_pos / speaker_pos。
## 天气只管窗外粒子+玻璃效果，环境声由主逻辑播放 assets/audio/*.ogg。

const ROOM_W := 7.0
const ROOM_D := 5.6
const ROOM_H := 3.1
const TEX := "res://assets/textures/"

var picture_count := 12
var tv_screen: MeshInstance3D
var room_bounds := Rect2(-3.1, -2.4, 6.2, 4.8)

# 交互点（房间本地坐标；房间根节点在原点时即世界坐标）
var lamp_pos := Vector3(-0.62, 1.55, -1.88)
var curtain_pos := Vector3(-1.0, 1.65, 2.55)
var tv_pos := Vector3(3.15, 1.55, 0.0)
var sofa_pos := Vector3(0.55, 0.55, 0.0)
var speaker_pos := Vector3(3.12, 1.0, 1.72)

# 当前状态（可读）
var lamp_on := true
var curtains_open := true
var daytime := true
var weather_mode := 0 ## 0=晴 1=雨 2=雪
var theme_index := 0 ## 0=温馨复古 1=现代简洁 2=粉色少女 3=夜晚氛围

var _built := false
var _rng := RandomNumberGenerator.new()
var _tex_cache: Dictionary = {}
var _mats: Dictionary = {} ## role -> StandardMaterial3D（主题换色用）
var _pictures: Array[MeshInstance3D] = []
var _picture_areas: Array[Vector2] = []
var _tv_area := Vector2(2.2, 1.24)
var _tv_fill: MeshInstance3D ## TV cover 模糊填充层（contain 空余）
var _tv_fill_mat: ShaderMaterial
var _pendant_spot: SpotLight3D
var _ao_blob_mat: StandardMaterial3D
var _ao_strip_mat: StandardMaterial3D
var _pic_glass_mat: StandardMaterial3D
var _env: Environment
var _sun: DirectionalLight3D
var _pendant: OmniLight3D
var _lamp_light: OmniLight3D
var _window_fill: OmniLight3D
var _gallery_spot: SpotLight3D
var _tv_glow: OmniLight3D
var _backdrop_mat: StandardMaterial3D
var _shade_mat: StandardMaterial3D
var _pend_shade_mat: StandardMaterial3D
var _bulb_mat: StandardMaterial3D
var _curtain_l: Node3D
var _curtain_r: Node3D
var _rain: GPUParticles3D
var _snow: GPUParticles3D
var _glass_rain: MeshInstance3D
var _glass_frost: MeshInstance3D
var _curtain_tween: Tween

# ------------------------------------------------------------------ 接口

func _ready() -> void:
	if not _built:
		build()

func build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_rng.seed = 20261223
	_mats.clear()
	_pictures.clear()
	_picture_areas.clear()
	_make_materials()
	_build_shell()
	_build_window()
	_build_pictures()
	_build_tv_wall()
	_build_sofa_set()
	_build_furniture()
	_build_lights()
	_build_weather()
	_built = true
	# 默认内容：12 幅画 + 电视海报
	for i in picture_count:
		var t := _tex(TEX + "painting_%02d.png" % i)
		if t:
			set_picture(i, t)
	var poster := _tex(TEX + "tv_poster.png")
	if poster:
		set_tv_texture(poster)
	_apply_theme()
	_apply_lighting()
	_apply_curtains(true)
	_apply_weather()

func set_picture(index: int, texture: Texture2D) -> void:
	_ensure_built()
	if index < 0 or index >= _pictures.size():
		return
	var quad := _pictures[index]
	if texture == null:
		quad.visible = false
		return
	quad.visible = true
	_fit_quad(quad, _picture_areas[index], texture)
	var m := quad.material_override as StandardMaterial3D
	m.albedo_texture = texture
	m.emission_texture = texture

func get_picture_transform(index: int) -> Transform3D:
	_ensure_built()
	if index < 0 or index >= _pictures.size():
		return global_transform if is_inside_tree() else transform
	return _pictures[index].global_transform if is_inside_tree() else _pictures[index].transform

func set_tv_texture(texture: Texture2D) -> void:
	_ensure_built()
	if tv_screen == null:
		return
	if texture == null:
		tv_screen.visible = false
		if _tv_fill:
			_tv_fill.visible = false
		return
	tv_screen.visible = true
	_fit_quad(tv_screen, _tv_area, texture)
	var m := tv_screen.material_override as StandardMaterial3D
	m.albedo_texture = texture
	# cover 模糊填充层：同贴图铺满整屏、压暗+多抽头模糊，空余不再是纯黑
	if _tv_fill and _tv_fill_mat:
		_tv_fill.visible = true
		var tw := float(maxi(texture.get_width(), 1))
		var th := float(maxi(texture.get_height(), 1))
		var tex_aspect := tw / th
		var area_aspect := _tv_area.x / _tv_area.y
		var uv_scale := Vector2.ONE
		if tex_aspect > area_aspect:
			uv_scale.x = area_aspect / tex_aspect
		else:
			uv_scale.y = tex_aspect / area_aspect
		_tv_fill_mat.set_shader_parameter("tex", texture)
		_tv_fill_mat.set_shader_parameter("uv_scale", uv_scale)
		_tv_fill_mat.set_shader_parameter("uv_offset", (Vector2.ONE - uv_scale) * 0.5)
		_tv_fill_mat.set_shader_parameter("texel", Vector2(1.0 / tw, 1.0 / th))

## 坐下时人物根节点位置/朝向：座面高约 0.50m，面朝电视(+X)。
## 人物前方为 -Z，故根节点绕 Y 转 -90°。
func get_sofa_seat_transform() -> Transform3D:
	var local := Transform3D(Basis(Vector3.UP, deg_to_rad(-90.0)), Vector3(0.55, 0.50, 0.0))
	return global_transform * local if is_inside_tree() else local

## 站起后位置：沙发与茶几之间（茶几在 x=1.75），面朝电视。
func get_sofa_stand_transform() -> Transform3D:
	var local := Transform3D(Basis(Vector3.UP, deg_to_rad(-90.0)), Vector3(1.28, 0.0, 0.0))
	return global_transform * local if is_inside_tree() else local

func set_lamp(on: bool) -> void:
	lamp_on = on
	_ensure_built()
	_apply_lighting()

func set_curtains(open: bool) -> void:
	curtains_open = open
	_ensure_built()
	_apply_curtains(false)

func set_daytime(day: bool) -> void:
	daytime = day
	_ensure_built()
	_apply_lighting()

func set_weather(mode: int) -> void:
	weather_mode = clampi(mode, 0, 2)
	_ensure_built()
	_apply_weather()
	_apply_lighting()

func set_theme(index: int) -> void:
	theme_index = clampi(index, 0, 3)
	_ensure_built()
	if theme_index == 3:
		daytime = false # 夜晚氛围一键切夜景灯光（之后 set_daytime 仍可覆盖）
	_apply_theme()
	_apply_lighting()

func _ensure_built() -> void:
	if not _built:
		build()

## contain 适配：按贴图比例缩放 quad，空余露出深色底板，不拉伸。
func _fit_quad(quad: MeshInstance3D, area: Vector2, texture: Texture2D) -> void:
	var mesh := quad.mesh as QuadMesh
	if mesh == null:
		return
	var tw := float(texture.get_width())
	var th := float(texture.get_height())
	if tw <= 0.0 or th <= 0.0:
		mesh.size = area
		return
	var aspect := tw / th
	var area_aspect := area.x / area.y
	if aspect > area_aspect:
		mesh.size = Vector2(area.x, area.x / aspect)
	else:
		mesh.size = Vector2(area.y * aspect, area.y)

# ------------------------------------------------------------------ 材质/贴图

func _tex(path: String) -> Texture2D:
	if _tex_cache.has(path):
		return _tex_cache[path]
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		t = load(path) as Texture2D
	if t == null: # 未导入时兜底直读文件（测试/编辑器外）
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img:
			t = ImageTexture.create_from_image(img)
	_tex_cache[path] = t
	return t

func _mat(color: Color, roughness := 0.9, tex_path := "", uv := Vector2.ONE,
		metallic := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	if tex_path != "":
		m.albedo_texture = _tex(TEX + tex_path)
		m.set("texture_repeat", 1) # TextureRepeat.ENABLED
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		m.uv1_scale = Vector3(uv.x, uv.y, 1.0)
	return m

## CC0 PBR 套装（assets/textures/pbr/<prefix>_{diff,nor,rough}.jpg，见 textures/README.md）。
## roughness 为贴图乘数；color 为染色（布料/墙面/地毯 diffuse 已去色提亮）。
func _pbr(color: Color, prefix: String, uv: Vector2, rough_mult := 1.0,
		normal_scale := 1.0, specular := 0.5) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.albedo_texture = _tex(TEX + "pbr/" + prefix + "_diff.jpg")
	m.normal_enabled = true
	m.normal_texture = _tex(TEX + "pbr/" + prefix + "_nor.jpg")
	m.normal_scale = normal_scale
	m.roughness = rough_mult
	m.roughness_texture = _tex(TEX + "pbr/" + prefix + "_rough.jpg")
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.metallic = 0.0
	m.metallic_specular = specular
	m.set("texture_repeat", 1) # TextureRepeat.ENABLED
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	m.uv1_scale = Vector3(uv.x, uv.y, 1.0)
	return m

func _role_pbr(role: String, color: Color, prefix: String, uv: Vector2,
		rough_mult := 1.0, normal_scale := 1.0, specular := 0.5) -> StandardMaterial3D:
	var m := _pbr(color, prefix, uv, rough_mult, normal_scale, specular)
	_mats[role] = m
	return m

func _role(role: String, color: Color, roughness := 0.9, tex_path := "",
		uv := Vector2.ONE, metallic := 0.0) -> StandardMaterial3D:
	var m := _mat(color, roughness, tex_path, uv, metallic)
	_mats[role] = m
	return m

func _make_materials() -> void:
	# 墙面：white_plaster_02 normal/rough + 主题色（diffuse 已提亮去色，只留微 mottling）
	_role_pbr("wall_main", Color(0.97, 0.91, 0.81), "wall", Vector2(3.5, 1.6), 1.0, 0.35, 0.25)
	_role_pbr("wall_accent", Color(0.13, 0.25, 0.23), "wall", Vector2(3.5, 1.6), 1.0, 0.35, 0.25)
	_role_pbr("ceiling", Color(0.98, 0.96, 0.92), "wall", Vector2(4, 3), 1.0, 0.18, 0.2)
	_role("trim", Color(0.94, 0.90, 0.84), 0.72)
	# 地板：laminate_floor_02 暖橡木 + 清漆薄层反光（Mobile 生效，Compatibility 忽略）
	var floor_mat := _role_pbr("floor", Color(0.94, 0.88, 0.80), "floor",
		Vector2(4.2, 3.4), 1.65, 0.65, 0.35)
	floor_mat.clearcoat_enabled = true
	floor_mat.clearcoat = 0.14
	floor_mat.clearcoat_roughness = 0.5
	# 家具木：wood_table_001 深胡桃；wood_mid 用 >1 染色提亮成中色橡木
	_role_pbr("wood_dark", Color(1.32, 1.30, 1.24), "wood", Vector2(2.2, 2.2), 0.9, 0.45, 0.5)
	_role_pbr("wood_mid", Color(2.15, 1.72, 1.32), "wood", Vector2(2.2, 2.2), 0.9, 0.45, 0.5)
	# 沙发/抱枕：cotton_jersey 去色布纹 + 酒红等主题染色
	_role_pbr("sofa", Color(0.38, 0.09, 0.10), "fabric", Vector2(1.7, 1.7), 1.0, 1.15, 0.22)
	_role_pbr("sofa_dark", Color(0.30, 0.07, 0.08), "fabric", Vector2(1.7, 1.7), 1.0, 1.15, 0.22)
	# 地毯：dirty_carpet 纹理基底染色 + 几何边框图案（见 _build_shell）
	_role_pbr("rug", Color(0.44, 0.15, 0.15), "carpet", Vector2(5, 6), 1.0, 1.6, 0.18)
	_role("rug_border", Color(0.76, 0.62, 0.42), 0.95)
	# 窗帘：rough_linen 亚麻纹
	_role_pbr("curtain", Color(0.60, 0.34, 0.21), "linen", Vector2(3.5, 4.5), 1.0, 1.0, 0.2)
	(_mats["curtain"] as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
	_role_pbr("pillow_a", Color(0.68, 0.48, 0.22), "fabric", Vector2(1.3, 1.3), 1.0, 1.1, 0.22)
	_role_pbr("pillow_b", Color(0.19, 0.40, 0.40), "fabric", Vector2(1.3, 1.3), 1.0, 1.1, 0.22)
	_role_pbr("pillow_c", Color(0.93, 0.88, 0.79), "fabric", Vector2(1.3, 1.3), 1.0, 1.1, 0.22)
	_role("plaid", Color(0.96, 0.94, 0.92), 0.97, "plaid.png", Vector2(0.9, 0.9))
	_role("brass", Color(0.72, 0.53, 0.27), 0.34, "", Vector2.ONE, 0.85)
	_role("black", Color(0.06, 0.06, 0.075), 0.45)
	_role("dark_metal", Color(0.20, 0.20, 0.23), 0.42, "", Vector2.ONE, 0.7)
	_role("ceramic", Color(0.93, 0.90, 0.85), 0.24)
	_role_pbr("pot", Color(0.58, 0.34, 0.25), "wall", Vector2(2, 1), 1.0, 0.5, 0.3)
	_role("leaf_a", Color(0.13, 0.32, 0.19), 0.66)
	_role("leaf_b", Color(0.20, 0.42, 0.24), 0.66)
	_role("leaf_c", Color(0.09, 0.26, 0.16), 0.7)
	_role("paper", Color(0.95, 0.91, 0.83), 0.95)
	for role in ["ceramic", "black"]:
		(_mats[role] as StandardMaterial3D).metallic_specular = 0.65
	# 接触阴影 / 墙角 AO 渐变（自制 alpha 贴图，补 Mobile 无 SSAO）
	_ao_blob_mat = StandardMaterial3D.new()
	_ao_blob_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ao_blob_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ao_blob_mat.albedo_texture = _tex(TEX + "ao_blob.png")
	_ao_blob_mat.albedo_color = Color(1, 1, 1, 0.52)
	_ao_blob_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_ao_blob_mat.render_priority = 2
	_ao_strip_mat = _ao_blob_mat.duplicate() as StandardMaterial3D
	_ao_strip_mat.albedo_texture = _tex(TEX + "ao_strip.png")
	_ao_strip_mat.albedo_color = Color(1, 1, 1, 0.42)
	_ao_strip_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 画框玻璃微反光
	_pic_glass_mat = StandardMaterial3D.new()
	_pic_glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_pic_glass_mat.albedo_color = Color(0.85, 0.92, 1.0, 0.07)
	_pic_glass_mat.roughness = 0.06
	_pic_glass_mat.metallic = 0.85
	_pic_glass_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_pic_glass_mat.render_priority = 3

# ------------------------------------------------------------------ 几何小工具

func _node(parent: Node, node_name: String, pos: Vector3,
		rot_deg := Vector3.ZERO) -> Node3D:
	var n := Node3D.new()
	n.name = node_name
	n.position = pos
	n.rotation_degrees = rot_deg
	parent.add_child(n)
	return n

func _box(parent: Node, node_name: String, pos: Vector3, size: Vector3,
		mat: Material, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

func _cyl(parent: Node, node_name: String, pos: Vector3, r_top: float,
		r_bottom: float, height: float, mat: Material,
		rot_deg := Vector3.ZERO, segments := 24) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = r_top
	mesh.bottom_radius = r_bottom
	mesh.height = height
	mesh.radial_segments = segments
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

## 椭球（size = 三轴直径），做靠垫/叶丛/花头等柔软形体。
func _ball(parent: Node, node_name: String, pos: Vector3, size: Vector3,
		mat: Material, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 24
	mesh.rings = 12
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	mi.scale = size
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

var _rbox_mesh: ArrayMesh

## 圆角盒（超椭球，单位直径缓存网格）：靠垫/抱枕/沙发体块用，避免圆盘感。
func _rbox(parent: Node, node_name: String, pos: Vector3, size: Vector3,
		mat: Material, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	if _rbox_mesh == null:
		_rbox_mesh = _make_rbox_mesh()
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = _rbox_mesh
	mi.material_override = mat
	mi.position = pos
	mi.scale = size
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

func _super_point(lat: float, lon: float) -> Vector3:
	var e := 0.34
	var cl := cos(lat)
	var x := signf(cl) * pow(absf(cl), e) * signf(cos(lon)) * pow(absf(cos(lon)), e)
	var y := signf(sin(lat)) * pow(absf(sin(lat)), e)
	var z := signf(cl) * pow(absf(cl), e) * signf(sin(lon)) * pow(absf(sin(lon)), e)
	return Vector3(x, y, z) * 0.5

func _make_rbox_mesh() -> ArrayMesh:
	var seg_lon := 24
	var seg_lat := 16
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for iy in seg_lat + 1:
		var lat := -PI / 2.0 + PI * float(iy) / seg_lat
		for ix in seg_lon + 1:
			var lon := TAU * float(ix) / seg_lon
			verts.append(_super_point(lat, lon))
			var d := 0.01
			var t_lat := _super_point(lat + d, lon) - _super_point(lat - d, lon)
			var t_lon := _super_point(lat, lon + d) - _super_point(lat, lon - d)
			var n := t_lat.cross(t_lon) # 朝外法线
			normals.append(n.normalized() if n.length() > 0.0001 else Vector3.UP)
			uvs.append(Vector2(float(ix) / seg_lon * 2.0, float(iy) / seg_lat * 2.0))
	for iy in seg_lat:
		for ix in seg_lon:
			var a := iy * (seg_lon + 1) + ix
			var b := a + 1
			var c := a + seg_lon + 1
			var dd := c + 1
			indices.append_array([a, b, c, b, dd, c])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _quad(parent: Node, node_name: String, pos: Vector3, size: Vector2,
		mat: Material, rot_deg := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := QuadMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat # set_picture/set_tv_texture 经此换贴图
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

## 接触阴影贴花（家具底下柔边暗斑，补无 SSAO 的悬浮感）。
func _contact_shadow(parent: Node, pos: Vector3, size: Vector2) -> void:
	var q := _quad(parent, "ContactShadow", pos, size, _ao_blob_mat,
		Vector3(-90, 0, 0))
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## 墙面 AO 渐变条（贴墙 quad，alpha 向下渐强）。
func _ao_strip(parent: Node, pos: Vector3, size: Vector2, rot_deg: Vector3) -> void:
	var q := _quad(parent, "AoStrip", pos, size, _ao_strip_mat, rot_deg)
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# ------------------------------------------------------------------ 房间壳

func _build_shell() -> void:
	var root := _node(self, "Shell", Vector3.ZERO)
	var wall := _mats["wall_main"] as Material
	var accent := _mats["wall_accent"] as Material
	var trim := _mats["trim"] as Material
	# 地板
	var floor_mi := MeshInstance3D.new()
	floor_mi.name = "Floor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(ROOM_W, ROOM_D)
	plane.material = _mats["floor"]
	floor_mi.mesh = plane
	floor_mi.position.y = 0.006 # 高于底板顶面，避免 z-fighting 露出底板木纹
	root.add_child(floor_mi)
	_box(root, "FloorSlab", Vector3(0, -0.065, 0), Vector3(ROOM_W + 0.3, 0.12, ROOM_D + 0.3),
		_mats["wood_mid"])
	# 天花板 + 横梁
	_box(root, "Ceiling", Vector3(0, ROOM_H + 0.06, 0),
		Vector3(ROOM_W + 0.3, 0.12, ROOM_D + 0.3), _mats["ceiling"])
	for bx in [-2.2, 0.0, 2.2]:
		_box(root, "Beam", Vector3(bx, ROOM_H - 0.09, 0), Vector3(0.18, 0.18, ROOM_D),
			_mats["wood_dark"])
	# 北墙（深色主墙）/ 西墙 / 东墙
	_box(root, "WallNorth", Vector3(0, ROOM_H / 2, -ROOM_D / 2 - 0.075),
		Vector3(ROOM_W + 0.3, ROOM_H, 0.15), accent)
	_box(root, "WallWest", Vector3(-ROOM_W / 2 - 0.075, ROOM_H / 2, 0),
		Vector3(0.15, ROOM_H, ROOM_D + 0.3), wall)
	_box(root, "WallEast", Vector3(ROOM_W / 2 + 0.075, ROOM_H / 2, 0),
		Vector3(0.15, ROOM_H, ROOM_D + 0.3), wall)
	# 南墙：留窗洞 x∈[-2.4,0.4], y∈[0.7,2.6]
	var sz := ROOM_D / 2 + 0.075
	_box(root, "WallSouthL", Vector3(-2.95, ROOM_H / 2, sz), Vector3(1.4, ROOM_H, 0.15), wall)
	_box(root, "WallSouthR", Vector3(1.95, ROOM_H / 2, sz), Vector3(3.4, ROOM_H, 0.15), wall)
	_box(root, "WallSouthB", Vector3(-1.0, 0.35, sz), Vector3(2.8, 0.7, 0.15), wall)
	_box(root, "WallSouthT", Vector3(-1.0, 2.85, sz), Vector3(2.8, 0.5, 0.15), wall)
	# 踢脚线 + 顶角线 + 护墙腰线
	_box(root, "SkirtN", Vector3(0, 0.06, -2.79), Vector3(ROOM_W, 0.12, 0.025), trim)
	_box(root, "SkirtW", Vector3(-3.49, 0.06, 0), Vector3(0.025, 0.12, ROOM_D), trim)
	_box(root, "SkirtE", Vector3(3.49, 0.06, 0), Vector3(0.025, 0.12, ROOM_D), trim)
	_box(root, "SkirtS", Vector3(1.95, 0.06, 2.79), Vector3(3.1, 0.12, 0.025), trim)
	_box(root, "CrownN", Vector3(0, 3.04, -2.79), Vector3(ROOM_W, 0.1, 0.03), trim)
	_box(root, "CrownW", Vector3(-3.49, 3.04, 0), Vector3(0.03, 0.1, ROOM_D), trim)
	_box(root, "CrownE", Vector3(3.49, 3.04, 0), Vector3(0.03, 0.1, ROOM_D), trim)
	_box(root, "CrownS", Vector3(0, 3.04, 2.79), Vector3(ROOM_W, 0.1, 0.03), trim)
	_box(root, "RailN", Vector3(0, 0.62, -2.785), Vector3(ROOM_W, 0.045, 0.03), trim)
	_box(root, "RailW", Vector3(-3.485, 0.62, 0), Vector3(0.03, 0.045, ROOM_D), trim)
	# 地毯
	var rug := MeshInstance3D.new()
	rug.name = "Rug"
	var rp := PlaneMesh.new()
	rp.size = Vector2(2.95, 3.55)
	rp.material = _mats["rug"]
	rug.mesh = rp
	rug.position = Vector3(1.5, 0.012, 0)
	root.add_child(rug)
	_box(root, "RugEdge", Vector3(1.5, 0.004, 0), Vector3(3.0, 0.008, 3.6),
		_mat(Color(0.30, 0.13, 0.12), 0.98))
	# 地毯图案：双线边框 + 菱形纹（几何薄片，主题色 rug_border）
	var border := _mats["rug_border"] as Material
	for inset in [0.10, 0.24]:
		var bw: float = 2.95 - inset * 2
		var bd: float = 3.55 - inset * 2
		var lw := 0.035 if inset < 0.2 else 0.02
		_box(root, "RugLine", Vector3(1.5, 0.016, -bd / 2), Vector3(bw, 0.006, lw), border)
		_box(root, "RugLine", Vector3(1.5, 0.016, bd / 2), Vector3(bw, 0.006, lw), border)
		_box(root, "RugLine", Vector3(1.5 - bw / 2, 0.016, 0), Vector3(lw, 0.006, bd), border)
		_box(root, "RugLine", Vector3(1.5 + bw / 2, 0.016, 0), Vector3(lw, 0.006, bd), border)
	for i in 9: # 长边菱形纹
		var dz := -1.44 + i * 0.36
		for dx in [1.5 - 1.305, 1.5 + 1.305]:
			_box(root, "RugDiamond", Vector3(dx, 0.016, dz), Vector3(0.085, 0.006, 0.085),
				border, Vector3(0, 45, 0))
	for i in 7: # 短边菱形纹
		var dx2 := 0.42 + i * 0.36
		for dz2 in [-1.605, 1.605]:
			_box(root, "RugDiamond", Vector3(dx2, 0.016, dz2), Vector3(0.085, 0.006, 0.085),
				border, Vector3(0, 45, 0))
	# 墙脚 AO + 北墙墙角渐变
	_ao_strip(root, Vector3(0, 0.30, -2.79), Vector2(ROOM_W, 0.6), Vector3.ZERO)
	_ao_strip(root, Vector3(-3.49, 0.30, 0), Vector2(ROOM_D, 0.6), Vector3(0, 90, 0))
	_ao_strip(root, Vector3(3.49, 0.30, 0), Vector2(ROOM_D, 0.6), Vector3(0, -90, 0))
	_ao_strip(root, Vector3(1.95, 0.30, 2.79), Vector2(3.1, 0.6), Vector3(0, 180, 0))
	_ao_strip(root, Vector3(-3.22, ROOM_H / 2, -2.79), Vector2(ROOM_H, 0.55),
		Vector3(0, 0, -90))
	_ao_strip(root, Vector3(3.22, ROOM_H / 2, -2.79), Vector2(ROOM_H, 0.55),
		Vector3(0, 0, 90))
	_ao_strip(root, Vector3(0, ROOM_H - 0.28, -2.79), Vector2(ROOM_W, 0.55),
		Vector3(0, 0, 180))

func _build_window() -> void:
	var root := _node(self, "Window", Vector3.ZERO)
	var trim := _mats["trim"] as Material
	var cz := 2.8
	# 窗框 + 窗台 + 中梃
	_box(root, "FrameT", Vector3(-1.0, 2.62, cz), Vector3(2.92, 0.09, 0.14), trim)
	_box(root, "FrameB", Vector3(-1.0, 0.68, cz), Vector3(2.92, 0.09, 0.14), trim)
	_box(root, "FrameL", Vector3(-2.44, 1.65, cz), Vector3(0.09, 2.0, 0.14), trim)
	_box(root, "FrameR", Vector3(0.44, 1.65, cz), Vector3(0.09, 2.0, 0.14), trim)
	_box(root, "Sill", Vector3(-1.0, 0.66, 2.72), Vector3(3.05, 0.045, 0.24), trim)
	for mx in [-1.7, -1.0, -0.3]:
		_box(root, "MullionV", Vector3(mx, 1.65, cz), Vector3(0.045, 1.9, 0.06), trim)
	_box(root, "MullionH", Vector3(-1.0, 1.65, cz), Vector3(2.8, 0.045, 0.06), trim)
	# 玻璃（微蓝透明）
	var glass_mat := StandardMaterial3D.new()
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.albedo_color = Color(0.75, 0.88, 0.98, 0.08)
	glass_mat.roughness = 0.05
	glass_mat.metallic = 0.9
	glass_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_quad(root, "Glass", Vector3(-1.0, 1.65, 2.83), Vector2(2.8, 1.9), glass_mat,
		Vector3(0, 180, 0))
	# 天气玻璃效果层（雨滴/霜花，贴在玻璃内侧）
	_glass_rain = _weather_glass(root, "GlassRain", "glass_rain.png")
	_glass_frost = _weather_glass(root, "GlassFrost", "glass_frost.png")
	# 窗外：天空背景板 + 地面 + 阳台栏杆
	_backdrop_mat = StandardMaterial3D.new()
	_backdrop_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_backdrop_mat.albedo_texture = _tex(TEX + "sky_day.png")
	_quad(root, "Backdrop", Vector3(-1.0, 2.1, 5.2), Vector2(13, 6.5), _backdrop_mat,
		Vector3(0, 180, 0))
	_box(root, "OutsideGround", Vector3(-1.0, -0.05, 4.0), Vector3(13, 0.1, 2.6),
		_mat(Color(0.32, 0.48, 0.30), 1.0))
	var rail_mat := _mats["dark_metal"] as Material
	_box(root, "RailTop", Vector3(-1.0, 1.02, 3.35), Vector3(3.4, 0.05, 0.05), rail_mat)
	_box(root, "RailBottom", Vector3(-1.0, 0.12, 3.35), Vector3(3.4, 0.04, 0.04), rail_mat)
	for i in 17:
		_cyl(root, "Baluster", Vector3(-2.6 + i * 0.2, 0.57, 3.35), 0.016, 0.016, 0.9,
			rail_mat, Vector3.ZERO, 8)
	# 窗台小盆栽
	_plant(root, Vector3(-2.05, 0.69, 2.70), 0.42, true)
	_plant(root, Vector3(0.12, 0.69, 2.70), 0.36, true)
	# 暖气片（窗下）
	var rad_mat := _mat(Color(0.92, 0.91, 0.89), 0.5)
	for i in 9:
		_box(root, "Radiator", Vector3(-1.85 + i * 0.21, 0.34, 2.70),
			Vector3(0.15, 0.52, 0.09), rad_mat)
	_box(root, "RadiatorTop", Vector3(-1.0, 0.62, 2.70), Vector3(1.95, 0.035, 0.13), rad_mat)
	# 窗帘杆 + 两片褶皱窗帘 + 纱帘
	_cyl(root, "CurtainRod", Vector3(-1.0, 2.80, 2.60), 0.021, 0.021, 3.7,
		_mats["brass"], Vector3(0, 0, 90), 12)
	_ball(root, "FinialL", Vector3(-2.88, 2.80, 2.60), Vector3(0.09, 0.09, 0.09), _mats["brass"])
	_ball(root, "FinialR", Vector3(0.88, 2.80, 2.60), Vector3(0.09, 0.09, 0.09), _mats["brass"])
	_curtain_l = _curtain_panel(root, "CurtainL", Vector3(-2.28, 1.70, 2.60))
	_curtain_r = _curtain_panel(root, "CurtainR", Vector3(0.28, 1.70, 2.60))
	var sheer_mat := StandardMaterial3D.new()
	sheer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sheer_mat.albedo_color = Color(1, 0.99, 0.96, 0.20)
	sheer_mat.albedo_texture = _tex(TEX + "pbr/linen_diff.jpg")
	sheer_mat.normal_enabled = true
	sheer_mat.normal_texture = _tex(TEX + "pbr/linen_nor.jpg")
	sheer_mat.set("texture_repeat", 1)
	sheer_mat.uv1_scale = Vector3(7, 5, 1)
	sheer_mat.roughness = 0.95
	sheer_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	sheer_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	var sheer := MeshInstance3D.new()
	sheer.name = "Sheer"
	sheer.mesh = _pleated_mesh(2.85, 2.02, 0.028, 26)
	sheer.material_override = sheer_mat
	sheer.position = Vector3(-1.0, 1.72, 2.70)
	root.add_child(sheer)

func _weather_glass(parent: Node, node_name: String, tex_name: String) -> MeshInstance3D:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = _tex(TEX + tex_name)
	m.roughness = 0.15
	var q := _quad(parent, node_name, Vector3(-1.0, 1.65, 2.79), Vector2(2.8, 1.9), m,
		Vector3(0, 180, 0))
	q.visible = false
	return q

## 褶皱布料网格（正弦波浪面），原点在中心。
func _pleated_mesh(width: float, height: float, amp: float, waves: int) -> ArrayMesh:
	var seg_x := waves * 6
	var seg_y := 6
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for iy in seg_y + 1:
		for ix in seg_x + 1:
			var fx := float(ix) / seg_x
			var fy := float(iy) / seg_y
			var x := (fx - 0.5) * width
			var y := (0.5 - fy) * height
			var taper := 0.55 + 0.45 * fy # 下摆波浪更大
			var phase := fx * waves * TAU
			var z := sin(phase) * amp * taper
			verts.append(Vector3(x, y, z))
			var dz := cos(phase) * amp * taper * waves * TAU / width
			normals.append(Vector3(-dz, 0, 1).normalized())
			uvs.append(Vector2(fx, fy))
	for iy in seg_y:
		for ix in seg_x:
			var a := iy * (seg_x + 1) + ix
			var b := a + 1
			var c := a + seg_x + 1
			var d := c + 1
			indices.append_array([a, c, b, b, c, d])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _curtain_panel(parent: Node, node_name: String, pos: Vector3) -> Node3D:
	var holder := _node(parent, node_name, pos)
	var mi := MeshInstance3D.new()
	mi.name = "Cloth"
	mi.mesh = _pleated_mesh(1.55, 2.16, 0.062, 11)
	mi.material_override = _mats["curtain"]
	holder.add_child(mi)
	# 顶部挂环
	for i in 7:
		_cyl(holder, "Ring", Vector3(-0.66 + i * 0.22, 1.10, 0), 0.032, 0.032, 0.012,
			_mats["brass"], Vector3(90, 0, 0), 12)
	return holder

func _apply_curtains(instant: bool) -> void:
	if _curtain_l == null:
		return
	var targets := []
	if curtains_open:
		targets = [[_curtain_l, Vector3(-2.30, 1.70, 2.60), 0.40],
				[_curtain_r, Vector3(0.30, 1.70, 2.60), 0.40]]
	else:
		targets = [[_curtain_l, Vector3(-1.74, 1.70, 2.60), 1.04],
				[_curtain_r, Vector3(-0.26, 1.70, 2.60), 1.04]]
	if _curtain_tween and _curtain_tween.is_valid():
		_curtain_tween.kill()
	if instant or not is_inside_tree():
		for t in targets:
			(t[0] as Node3D).position = t[1]
			(t[0] as Node3D).scale = Vector3(t[2], 1, 1)
		return
	_curtain_tween = create_tween().set_parallel(true)
	_curtain_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	for t in targets:
		_curtain_tween.tween_property(t[0], "position", t[1], 0.85)
		_curtain_tween.tween_property(t[0], "scale", Vector3(t[2], 1, 1), 0.85)

# ------------------------------------------------------------------ 图片墙

func _build_pictures() -> void:
	var root := _node(self, "Pictures", Vector3.ZERO)
	var positions: Array = []
	for row_y in [2.16, 1.14]: # 北墙 8 幅
		for col_x in [-2.62, -0.88, 0.88, 2.62]:
			positions.append([Vector3(col_x, row_y, -2.8), 0.0])
	for row_y in [2.16, 1.14]: # 西墙 4 幅
		for col_z in [-1.55, 0.0]:
			positions.append([Vector3(-3.5, row_y, col_z), 90.0])
	for i in positions.size():
		_picture_frame(root, i, positions[i][0], positions[i][1])

func _picture_frame(parent: Node, index: int, pos: Vector3, rot_y: float) -> void:
	var g := _node(parent, "Picture%02d" % index, pos, Vector3(0, rot_y, 0))
	var outer := Vector2(1.32, 0.94)
	var inner := Vector2(1.16, 0.78)
	_box(g, "Backing", Vector3(0, 0, 0.022), Vector3(outer.x, outer.y, 0.045),
		_mat(Color(0.13, 0.10, 0.09), 0.8))
	var frame_mat := _mats["wood_dark"] as Material
	var bar := 0.075
	_box(g, "FrameT", Vector3(0, outer.y / 2 - bar / 2, 0.045),
		Vector3(outer.x, bar, 0.055), frame_mat)
	_box(g, "FrameB", Vector3(0, -outer.y / 2 + bar / 2, 0.045),
		Vector3(outer.x, bar, 0.055), frame_mat)
	_box(g, "FrameL", Vector3(-outer.x / 2 + bar / 2, 0, 0.045),
		Vector3(bar, outer.y - bar * 2, 0.055), frame_mat)
	_box(g, "FrameR", Vector3(outer.x / 2 - bar / 2, 0, 0.045),
		Vector3(bar, outer.y - bar * 2, 0.055), frame_mat)
	# 金色内衬线 + 米白卡纸 + 深色底（contain 空余）
	var gold := _mats["brass"] as Material
	_box(g, "TrimT", Vector3(0, inner.y / 2 + 0.012, 0.05),
		Vector3(inner.x + 0.05, 0.018, 0.02), gold)
	_box(g, "TrimB", Vector3(0, -inner.y / 2 - 0.012, 0.05),
		Vector3(inner.x + 0.05, 0.018, 0.02), gold)
	_box(g, "TrimL", Vector3(-inner.x / 2 - 0.012, 0, 0.05),
		Vector3(0.018, inner.y + 0.05, 0.02), gold)
	_box(g, "TrimR", Vector3(inner.x / 2 + 0.012, 0, 0.05),
		Vector3(0.018, inner.y + 0.05, 0.02), gold)
	_quad(g, "Mat", Vector3(0, 0, 0.046), inner + Vector2(0.045, 0.045),
		_mat(Color(0.94, 0.90, 0.82), 0.95))
	_quad(g, "DarkBase", Vector3(0, 0, 0.050), inner,
		_mat(Color(0.08, 0.08, 0.10), 0.9))
	var pic_mat := StandardMaterial3D.new()
	pic_mat.roughness = 0.85
	pic_mat.emission_enabled = true
	pic_mat.emission = Color(1, 1, 1)
	pic_mat.emission_energy_multiplier = 0.16
	var pic := _quad(g, "Image", Vector3(0, 0, 0.054), inner, pic_mat)
	var glass := _quad(g, "Glass", Vector3(0, 0, 0.066), inner + Vector2(0.03, 0.03),
		_pic_glass_mat)
	glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pictures.append(pic)
	_picture_areas.append(inner)
	# 画框上方黄铜射灯杆
	_cyl(g, "LightBar", Vector3(0, outer.y / 2 + 0.10, 0.13), 0.016, 0.016, 0.72,
		gold, Vector3(0, 0, 90), 10)
	_cyl(g, "LightArmL", Vector3(-0.30, outer.y / 2 + 0.05, 0.065), 0.009, 0.009, 0.16,
		gold, Vector3(65, 0, 0), 8)
	_cyl(g, "LightArmR", Vector3(0.30, outer.y / 2 + 0.05, 0.065), 0.009, 0.009, 0.16,
		gold, Vector3(65, 0, 0), 8)

# ------------------------------------------------------------------ 电视墙

func _build_tv_wall() -> void:
	var root := _node(self, "TvWall", Vector3.ZERO)
	# 木质墙板 + 边框 + 顶部灯带槽
	_box(root, "WoodPanel", Vector3(3.46, 1.58, 0), Vector3(0.07, 2.5, 3.7),
		_mats["wood_dark"])
	_box(root, "PanelTrimT", Vector3(3.43, 2.85, 0), Vector3(0.05, 0.05, 3.78), _mats["brass"])
	_box(root, "PanelTrimB", Vector3(3.43, 0.31, 0), Vector3(0.05, 0.05, 3.78), _mats["brass"])
	var strip_mat := StandardMaterial3D.new()
	strip_mat.albedo_color = Color(1, 0.85, 0.6)
	strip_mat.emission_enabled = true
	strip_mat.emission = Color(1, 0.8, 0.55)
	strip_mat.emission_energy_multiplier = 1.6
	_box(root, "LightStrip", Vector3(3.415, 2.79, 0), Vector3(0.02, 0.025, 3.6), strip_mat)
	# 电视机身 + 深色底 + 屏幕（contain）
	_box(root, "TvBody", Vector3(3.38, 1.66, 0), Vector3(0.07, 1.36, 2.36), _mats["black"])
	_quad(root, "TvDarkBase", Vector3(3.342, 1.66, 0), _tv_area + Vector2(0.06, 0.06),
		_mat(Color(0.03, 0.03, 0.045), 0.4), Vector3(0, -90, 0))
	# cover 模糊填充（contain 空余）：同贴图铺满 + 压暗 + 9 抽头模糊
	var fill_shader := Shader.new()
	fill_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform vec2 texel = vec2(0.001);
uniform float dim = 0.40;
void fragment() {
	vec2 uv = UV * uv_scale + uv_offset;
	vec2 r = texel * 14.0;
	vec3 c = texture(tex, uv).rgb * 0.24;
	c += texture(tex, uv + vec2(r.x, 0.0)).rgb * 0.12;
	c += texture(tex, uv - vec2(r.x, 0.0)).rgb * 0.12;
	c += texture(tex, uv + vec2(0.0, r.y)).rgb * 0.12;
	c += texture(tex, uv - vec2(0.0, r.y)).rgb * 0.12;
	c += texture(tex, uv + r).rgb * 0.07;
	c += texture(tex, uv - r).rgb * 0.07;
	c += texture(tex, uv + vec2(r.x, -r.y)).rgb * 0.07;
	c += texture(tex, uv + vec2(-r.x, r.y)).rgb * 0.07;
	ALBEDO = c * dim;
}
"""
	_tv_fill_mat = ShaderMaterial.new()
	_tv_fill_mat.shader = fill_shader
	_tv_fill = _quad(root, "TvFillBlur", Vector3(3.340, 1.66, 0),
		_tv_area + Vector2(0.06, 0.06), _tv_fill_mat, Vector3(0, -90, 0))
	_tv_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var screen_mat := StandardMaterial3D.new()
	screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tv_screen = _quad(root, "TvScreen", Vector3(3.338, 1.66, 0), _tv_area,
		screen_mat, Vector3(0, -90, 0))
	tv_screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 回音壁
	_box(root, "Soundbar", Vector3(3.30, 0.90, 0), Vector3(0.09, 0.07, 1.25), _mats["black"])
	for i in 12:
		_cyl(root, "SoundbarHole", Vector3(3.252, 0.90, -0.52 + i * 0.095), 0.016, 0.016,
			0.012, _mats["dark_metal"], Vector3(0, 0, 90), 10)
	# 电视柜
	var cab := _node(root, "TvCabinet", Vector3(3.20, 0, 0))
	_box(cab, "Body", Vector3(0, 0.36, 0), Vector3(0.48, 0.52, 2.85), _mats["wood_mid"])
	_box(cab, "Top", Vector3(-0.01, 0.645, 0), Vector3(0.52, 0.045, 2.95), _mats["wood_dark"])
	_box(cab, "DoorSeamBack", Vector3(-0.238, 0.36, 0), Vector3(0.012, 0.46, 2.80),
		_mat(Color(0.05, 0.035, 0.03), 0.9))
	for dz in [-0.95, 0.0, 0.95]:
		_box(cab, "Door", Vector3(-0.245, 0.36, dz), Vector3(0.02, 0.42, 0.86),
			_mats["wood_dark"])
		_cyl(cab, "Handle", Vector3(-0.27, 0.52, dz), 0.011, 0.011, 0.30,
			_mats["brass"], Vector3(90, 0, 0), 10)
	for lx in [-0.18, 0.18]:
		for lz in [-1.32, 1.32]:
			_cyl(cab, "Leg", Vector3(lx, 0.05, lz), 0.02, 0.016, 0.10, _mats["dark_metal"])
	# 柜面摆件：小盆栽 / 书叠 / 座钟 / 蜡烛
	_plant(root, Vector3(3.22, 0.67, -1.22), 0.5, true)
	_book_stack(root, Vector3(3.22, 0.67, 1.18), 3)
	_box(root, "ClockBody", Vector3(3.24, 0.79, 0.82), Vector3(0.07, 0.24, 0.24),
		_mats["wood_dark"])
	_cyl(root, "ClockFace", Vector3(3.20, 0.79, 0.82), 0.095, 0.095, 0.02,
		_mats["paper"], Vector3(0, 0, 90), 28)
	_box(root, "ClockHandH", Vector3(3.188, 0.815, 0.82), Vector3(0.006, 0.055, 0.012),
		_mats["black"])
	_box(root, "ClockHandM", Vector3(3.188, 0.79, 0.855), Vector3(0.006, 0.012, 0.075),
		_mats["black"])
	for cz in [-0.78, -0.64]:
		_cyl(root, "Candle", Vector3(3.24, 0.73, cz), 0.028, 0.028, 0.12, _mats["ceramic"])
		_ball(root, "Flame", Vector3(3.24, 0.815, cz), Vector3(0.022, 0.04, 0.022),
			strip_mat)
	_contact_shadow(root, Vector3(3.12, 0.018, 0), Vector2(0.95, 3.35))
	# 落地音响 ×2（电视两侧）
	_speaker(root, Vector3(3.14, 0, -1.78))
	_speaker(root, Vector3(3.14, 0, 1.78))

func _speaker(parent: Node, pos: Vector3) -> void:
	var g := _node(parent, "Speaker", pos)
	_box(g, "Cabinet", Vector3(0, 0.55, 0), Vector3(0.34, 1.06, 0.31), _mats["wood_dark"])
	_box(g, "Front", Vector3(-0.175, 0.55, 0), Vector3(0.015, 0.98, 0.27), _mats["black"])
	_cyl(g, "Woofer", Vector3(-0.19, 0.42, 0), 0.105, 0.105, 0.025,
		_mat(Color(0.20, 0.20, 0.24), 0.6), Vector3(0, 0, 90), 28)
	_ball(g, "WooferDome", Vector3(-0.20, 0.42, 0), Vector3(0.05, 0.11, 0.11),
		_mat(Color(0.32, 0.32, 0.38), 0.45))
	_cyl(g, "Mid", Vector3(-0.19, 0.74, 0), 0.068, 0.068, 0.025,
		_mat(Color(0.20, 0.20, 0.24), 0.6), Vector3(0, 0, 90), 24)
	_cyl(g, "Tweeter", Vector3(-0.19, 0.95, 0), 0.034, 0.034, 0.025, _mats["brass"],
		Vector3(0, 0, 90), 20)
	_box(g, "Plinth", Vector3(0, 0.025, 0), Vector3(0.38, 0.05, 0.35), _mats["black"])

# ------------------------------------------------------------------ 沙发区

## 本地坐标：面朝 +Z，长度沿 X。主沙发 rot_y=90 → 面朝 +X（电视）。
func _build_sofa(parent: Node, node_name: String, pos: Vector3, rot_y: float,
		seats: int) -> Node3D:
	var g := _node(parent, node_name, pos, Vector3(0, rot_y, 0))
	var length := 0.82 * seats + 0.55
	var sofa := _mats["sofa"] as Material
	var sofa_dark := _mats["sofa_dark"] as Material
	_rbox(g, "Base", Vector3(0, 0.27, -0.02), Vector3(length, 0.38, 0.98), sofa_dark)
	for i in seats:
		var cx := (i - (seats - 1) / 2.0) * 0.82
		_rbox(g, "SeatCushion", Vector3(cx, 0.46, 0.10), Vector3(0.78, 0.25, 0.64), sofa)
		_rbox(g, "BackCushion", Vector3(cx, 0.80, -0.30), Vector3(0.78, 0.62, 0.27), sofa,
			Vector3(-9, 0, 0))
		# 滚边：座垫前沿 + 靠背上沿（深色细管）
		_cyl(g, "SeatPiping", Vector3(cx, 0.565, 0.405), 0.015, 0.015, 0.72,
			sofa_dark, Vector3(0, 0, 90), 10)
		_cyl(g, "BackPiping", Vector3(cx, 1.085, -0.375), 0.015, 0.015, 0.72,
			sofa_dark, Vector3(0, 0, 90), 10)
		# 靠背拉扣
		for bx in [-0.19, 0.19]:
			_ball(g, "TuftButton", Vector3(cx + bx, 0.82, -0.155),
				Vector3(0.05, 0.05, 0.022), sofa_dark)
	for i in seats - 1: # 座垫间缝线
		var sx := (i - (seats - 2) / 2.0) * 0.82
		_box(g, "SeatSeam", Vector3(sx, 0.50, 0.10), Vector3(0.018, 0.20, 0.58),
			sofa_dark)
	_rbox(g, "Backrest", Vector3(0, 0.72, -0.42), Vector3(length, 0.74, 0.26), sofa_dark,
		Vector3(-7, 0, 0))
	for i in seats: # 背面分格（从沙发背后看不单调）
		var bx := (i - (seats - 1) / 2.0) * 0.82
		_rbox(g, "BackPanel", Vector3(bx, 0.70, -0.545), Vector3(0.72, 0.58, 0.07),
			sofa, Vector3(-7, 0, 0))
	for side in [-1.0, 1.0]:
		var ax: float = side * (length / 2 - 0.13)
		_rbox(g, "Armrest", Vector3(ax, 0.55, 0), Vector3(0.28, 0.54, 1.0), sofa)
		_cyl(g, "ArmRoll", Vector3(ax, 0.83, 0), 0.145, 0.145, 0.96, sofa,
			Vector3(90, 0, 0), 20)
		# 扶手前端圆饰面 + 中心扣
		_cyl(g, "ArmCap", Vector3(ax, 0.60, 0.505), 0.125, 0.125, 0.03,
			sofa_dark, Vector3(90, 0, 0), 24)
		_ball(g, "ArmCapButton", Vector3(ax, 0.60, 0.525), Vector3(0.05, 0.05, 0.03),
			sofa)
	for lx in [-length / 2 + 0.14, length / 2 - 0.14]:
		for lz in [-0.38, 0.38]:
			_cyl(g, "Leg", Vector3(lx, 0.05, lz), 0.028, 0.020, 0.10, _mats["wood_dark"])
	return g

func _build_sofa_set() -> void:
	var root := _node(self, "SofaSet", Vector3.ZERO)
	_contact_shadow(root, Vector3(0.45, 0.020, 0), Vector2(1.55, 3.35))
	_contact_shadow(root, Vector3(1.78, 0.022, 0), Vector2(1.05, 1.75))
	_contact_shadow(root, Vector3(2.42, 0.018, 2.02), Vector2(1.55, 1.55))
	_contact_shadow(root, Vector3(0.45, 0.018, 1.68), Vector2(0.85, 0.85))
	_contact_shadow(root, Vector3(-0.28, 0.016, 1.05), Vector2(0.75, 0.75))
	var sofa := _build_sofa(root, "Sofa", Vector3(0.45, 0, 0), 90.0, 3)
	# 抱枕（本地坐标：x 沿沙发长度，z 朝电视）
	_rbox(sofa, "PillowA", Vector3(-0.88, 0.72, -0.08), Vector3(0.50, 0.50, 0.20),
		_mats["pillow_a"], Vector3(-12, 0, 14))
	_rbox(sofa, "PillowB", Vector3(0.88, 0.72, -0.08), Vector3(0.50, 0.50, 0.20),
		_mats["pillow_b"], Vector3(-12, 0, -14))
	_rbox(sofa, "PillowC", Vector3(0.42, 0.68, 0.02), Vector3(0.44, 0.44, 0.18),
		_mats["pillow_c"], Vector3(-10, 0, 8))
	# 格纹毯搭在南侧扶手（本地 +X 端）
	_box(sofa, "ThrowTop", Vector3(1.20, 0.985, 0.05), Vector3(0.36, 0.022, 0.60),
		_mats["plaid"])
	_box(sofa, "ThrowSide", Vector3(1.39, 0.72, 0.05), Vector3(0.02, 0.52, 0.60),
		_mats["plaid"])
	_box(sofa, "ThrowSeat", Vector3(1.01, 0.75, 0.05), Vector3(0.02, 0.46, 0.60),
		_mats["plaid"])
	# 茶几
	var table := _node(root, "CoffeeTable", Vector3(1.78, 0, 0))
	_box(table, "Top", Vector3(0, 0.42, 0), Vector3(0.64, 0.05, 1.28), _mats["wood_dark"])
	_box(table, "Shelf", Vector3(0, 0.14, 0), Vector3(0.56, 0.03, 1.16), _mats["wood_mid"])
	for lx in [-0.26, 0.26]:
		for lz in [-0.56, 0.56]:
			_cyl(table, "Leg", Vector3(lx, 0.20, lz), 0.024, 0.018, 0.40, _mats["wood_dark"])
	_box(table, "DrawerSeam", Vector3(-0.285, 0.345, 0), Vector3(0.012, 0.13, 1.08),
		_mat(Color(0.05, 0.035, 0.03), 0.9))
	_box(table, "Drawer", Vector3(-0.292, 0.345, 0), Vector3(0.018, 0.115, 1.02),
		_mats["wood_mid"])
	_ball(table, "DrawerKnob", Vector3(-0.315, 0.345, 0), Vector3(0.04, 0.04, 0.04),
		_mats["brass"])
	_book_stack(table, Vector3(0, 0.445, -0.38), 2)
	_box(table, "Remote", Vector3(0.12, 0.46, 0.30), Vector3(0.055, 0.018, 0.17),
		_mats["black"], Vector3(0, 18, 0))
	_mug(table, Vector3(-0.14, 0.445, 0.18), Color(0.75, 0.30, 0.28))
	_vase_flowers(table, Vector3(0.05, 0.445, 0.48), 0.9)
	_book_stack(table, Vector3(0, 0.155, 0.25), 3)
	# 沙发南侧圆边几 + 书 + 杯
	var side := _node(root, "SideTable", Vector3(0.45, 0, 1.68))
	_cyl(side, "Top", Vector3(0, 0.58, 0), 0.33, 0.33, 0.04, _mats["wood_dark"], Vector3.ZERO, 32)
	_cyl(side, "Stem", Vector3(0, 0.30, 0), 0.035, 0.035, 0.54, _mats["dark_metal"])
	_cyl(side, "Foot", Vector3(0, 0.025, 0), 0.22, 0.24, 0.05, _mats["dark_metal"], Vector3.ZERO, 28)
	_book_stack(side, Vector3(-0.08, 0.60, -0.05), 2)
	_mug(side, Vector3(0.15, 0.60, 0.12), Color(0.25, 0.45, 0.55))
	# 东南角单人扶手椅（斜对电视）+ 脚凳
	var chair := _build_sofa(root, "Armchair", Vector3(2.42, 0, 2.02), -138.0, 1)
	_rbox(chair, "ChairPillow", Vector3(0, 0.70, -0.10), Vector3(0.46, 0.46, 0.19),
		_mats["pillow_a"], Vector3(-12, 0, 10))
	# 沙发北侧收纳篮 + 卷毯
	var basket := _node(root, "Basket", Vector3(-0.28, 0, 1.05))
	_cyl(basket, "Body", Vector3(0, 0.20, 0), 0.27, 0.22, 0.40,
		_mat(Color(0.72, 0.56, 0.38), 0.95), Vector3.ZERO, 20)
	_cyl(basket, "RollA", Vector3(-0.09, 0.48, 0.03), 0.085, 0.085, 0.42,
		_mats["pillow_b"], Vector3(9, 0, 6), 16)
	_cyl(basket, "RollB", Vector3(0.10, 0.46, -0.05), 0.080, 0.080, 0.38,
		_mats["plaid"], Vector3(-7, 0, -8), 16)

# ------------------------------------------------------------------ 家具摆件

func _build_furniture() -> void:
	var root := _node(self, "Furniture", Vector3.ZERO)
	_bookshelf(root, Vector3(-3.27, 0, 1.74), 90.0)
	_floor_lamp(root, Vector3(-0.62, 0, -1.88))
	for pp in [Vector3(-3.02, 0.016, -2.28), Vector3(3.02, 0.016, -2.30),
			Vector3(1.02, 0.016, 2.38), Vector3(-3.05, 0.016, -0.95)]:
		_contact_shadow(root, pp, Vector2(0.85, 0.85))
	_plant(root, Vector3(-3.02, 0, -2.28), 1.55, false) # 西北角大绿植
	_plant(root, Vector3(3.02, 0, -2.30), 1.35, false) # 东北角
	_plant(root, Vector3(1.02, 0, 2.38), 1.15, false) # 窗边
	_plant(root, Vector3(-3.05, 0, -0.95), 0.95, false) # 西墙下
	# 南墙挂钟
	var clock := _node(root, "WallClock", Vector3(2.35, 2.32, 2.78), Vector3(0, 180, 0))
	_cyl(clock, "Rim", Vector3(0, 0, 0.02), 0.27, 0.27, 0.045, _mats["wood_dark"],
		Vector3(90, 0, 0), 36)
	_cyl(clock, "Face", Vector3(0, 0, 0.045), 0.235, 0.235, 0.012, _mats["paper"],
		Vector3(90, 0, 0), 36)
	for i in 12:
		var a := i * TAU / 12.0
		_box(clock, "Tick", Vector3(sin(a) * 0.20, cos(a) * 0.20, 0.055),
			Vector3(0.014, 0.04, 0.006), _mats["black"], Vector3(0, 0, -rad_to_deg(a)))
	_box(clock, "HandH", Vector3(0.045, 0.05, 0.06), Vector3(0.02, 0.13, 0.008),
		_mats["black"], Vector3(0, 0, -55))
	_box(clock, "HandM", Vector3(-0.07, 0.045, 0.06), Vector3(0.014, 0.19, 0.008),
		_mats["black"], Vector3(0, 0, 62))
	# 吊灯（茶几上方）
	var pend := _node(root, "Pendant", Vector3(1.78, 0, 0))
	_cyl(pend, "Cord", Vector3(0, 2.80, 0), 0.008, 0.008, 0.60, _mats["black"], Vector3.ZERO, 8)
	_pend_shade_mat = _pbr(Color(0.94, 0.87, 0.76), "linen", Vector2(6, 2),
		0.9, 0.7, 0.25)
	_pend_shade_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_pend_shade_mat.emission_enabled = true
	_pend_shade_mat.emission = Color(1, 0.84, 0.60)
	_pend_shade_mat.emission_texture = _tex(TEX + "pbr/linen_diff.jpg")
	_pend_shade_mat.emission_energy_multiplier = 0.18
	_cyl(pend, "Shade", Vector3(0, 2.44, 0), 0.085, 0.27, 0.24,
		_pend_shade_mat, Vector3.ZERO, 32)
	_cyl(pend, "ShadeRim", Vector3(0, 2.325, 0), 0.272, 0.272, 0.02, _mats["brass"],
		Vector3.ZERO, 32)
	_bulb_mat = StandardMaterial3D.new()
	_bulb_mat.albedo_color = Color(1, 0.92, 0.78)
	_bulb_mat.emission_enabled = true
	_bulb_mat.emission = Color(1, 0.86, 0.62)
	_bulb_mat.emission_energy_multiplier = 1.4
	_ball(pend, "Bulb", Vector3(0, 2.33, 0), Vector3(0.11, 0.13, 0.11), _bulb_mat)
	# 北墙画廊轨道灯
	_box(root, "TrackBar", Vector3(0, 3.0, -2.30), Vector3(4.6, 0.035, 0.06),
		_mats["dark_metal"])
	for tx in [-1.8, 0.0, 1.8]:
		_cyl(root, "TrackHead", Vector3(tx, 2.90, -2.34), 0.045, 0.06, 0.16,
			_mats["dark_metal"], Vector3(-38, 0, 0), 16)

func _bookshelf(parent: Node, pos: Vector3, rot_y: float) -> void:
	_contact_shadow(parent, pos + Vector3(0.10, 0.016, 0), Vector2(0.95, 1.85))
	var g := _node(parent, "Bookshelf", pos, Vector3(0, rot_y, 0))
	var w := 1.38
	var h := 2.06
	var depth := 0.34
	var wood := _mats["wood_dark"] as Material
	_box(g, "Back", Vector3(0, h / 2, -depth / 2 + 0.02), Vector3(w, h, 0.035), _mats["wood_mid"])
	_box(g, "SideL", Vector3(-w / 2 + 0.025, h / 2, 0), Vector3(0.05, h, depth), wood)
	_box(g, "SideR", Vector3(w / 2 - 0.025, h / 2, 0), Vector3(0.05, h, depth), wood)
	_box(g, "Top", Vector3(0, h - 0.025, 0), Vector3(w, 0.05, depth), wood)
	_box(g, "Bottom", Vector3(0, 0.10, 0), Vector3(w, 0.05, depth), wood)
	_box(g, "Plinth", Vector3(0, 0.04, 0), Vector3(w - 0.06, 0.08, depth - 0.06), wood)
	var book_cols := [Color(0.52, 0.20, 0.18), Color(0.18, 0.31, 0.45), Color(0.21, 0.42, 0.32),
		Color(0.74, 0.55, 0.24), Color(0.42, 0.27, 0.48), Color(0.72, 0.64, 0.51),
		Color(0.27, 0.27, 0.31), Color(0.63, 0.38, 0.26)]
	var shelf_ys := [0.125, 0.60, 1.07, 1.54]
	for si in shelf_ys.size():
		var sy: float = shelf_ys[si]
		if si > 0:
			_box(g, "Shelf", Vector3(0, sy - 0.02, 0), Vector3(w - 0.08, 0.04, depth - 0.03), wood)
		var x := -w / 2 + 0.09
		while x < w / 2 - 0.16:
			var r := _rng.randf()
			if r < 0.08: # 留空放摆件
				if si == 1 and x < 0.0:
					_vase_flowers(g, Vector3(x + 0.11, sy, 0.0), 0.75)
				elif si == 2:
					_box(g, "StorageBox", Vector3(x + 0.12, sy + 0.11, 0),
						Vector3(0.24, 0.22, 0.26), _mats["pillow_b"])
					_box(g, "StorageLid", Vector3(x + 0.12, sy + 0.235, 0),
						Vector3(0.26, 0.03, 0.28), _mats["wood_mid"])
				elif si == 3:
					_plant(g, Vector3(x + 0.11, sy, 0.0), 0.55, true)
				x += 0.27
			elif r < 0.17: # 横放书叠
				_book_stack(g, Vector3(x + 0.11, sy, 0.0), _rng.randi_range(2, 3))
				x += 0.27
			else:
				var bw := _rng.randf_range(0.028, 0.052)
				var bh := _rng.randf_range(0.24, 0.36)
				var lean := 7.0 if _rng.randf() < 0.06 else 0.0
				var bz := _rng.randf_range(-0.02, 0.02)
				_box(g, "Book", Vector3(x + bw / 2, sy + bh / 2, bz),
					Vector3(bw, bh, 0.22),
					_mat(book_cols[_rng.randi_range(0, book_cols.size() - 1)], 0.82),
					Vector3(0, 0, lean))
				# 书脊色带 + 书名牌（正面 z=bz+0.11）
				var band_mat: Material = _mats["brass"] if _rng.randf() < 0.5 else _mats["paper"]
				for band_y in [0.16, 0.82]:
					_box(g, "SpineBand",
						Vector3(x + bw / 2, sy + bh * band_y, bz + 0.111),
						Vector3(bw * 0.92, 0.014, 0.004), band_mat, Vector3(0, 0, lean))
				_box(g, "SpinePlate", Vector3(x + bw / 2, sy + bh * 0.58, bz + 0.111),
					Vector3(bw * 0.7, bh * 0.22, 0.004), _mats["paper"],
					Vector3(0, 0, lean))
				x += bw + 0.004
	# 顶上藤篮
	_cyl(g, "TopBasket", Vector3(-0.35, h + 0.11, 0), 0.24, 0.19, 0.22,
		_mat(Color(0.72, 0.56, 0.38), 0.95), Vector3.ZERO, 20)
	_plant(g, Vector3(0.38, h, 0), 0.6, true)

func _floor_lamp(parent: Node, pos: Vector3) -> void:
	_contact_shadow(parent, pos + Vector3(0, 0.016, 0), Vector2(0.62, 0.62))
	var g := _node(parent, "FloorLamp", pos)
	_cyl(g, "Base", Vector3(0, 0.02, 0), 0.17, 0.19, 0.04, _mats["dark_metal"], Vector3.ZERO, 28)
	_cyl(g, "Pole", Vector3(0, 0.82, 0), 0.017, 0.017, 1.58, _mats["brass"], Vector3.ZERO, 12)
	_shade_mat = _pbr(Color(0.97, 0.88, 0.72), "linen", Vector2(5, 2), 1.0, 0.8, 0.2)
	_shade_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shade_mat.emission_enabled = true
	_shade_mat.emission = Color(1, 0.82, 0.55)
	_shade_mat.emission_texture = _tex(TEX + "pbr/linen_diff.jpg")
	_shade_mat.emission_energy_multiplier = 0.9
	_cyl(g, "Shade", Vector3(0, 1.66, 0), 0.17, 0.23, 0.34, _shade_mat, Vector3.ZERO, 32)
	_cyl(g, "ShadeTrim", Vector3(0, 1.50, 0), 0.232, 0.232, 0.018, _mats["brass"],
		Vector3.ZERO, 32)
	_ball(g, "LampBulb", Vector3(0, 1.60, 0), Vector3(0.09, 0.11, 0.09),
		_mat(Color(1, 0.94, 0.82), 0.4))

func _plant(parent: Node, pos: Vector3, scale_f: float, small: bool) -> void:
	var g := _node(parent, "Plant", pos)
	g.scale = Vector3.ONE * scale_f
	var pot_h := 0.34 if not small else 0.30
	_cyl(g, "Pot", Vector3(0, pot_h / 2, 0), 0.21, 0.16, pot_h, _mats["pot"], Vector3.ZERO, 24)
	_cyl(g, "PotRim", Vector3(0, pot_h - 0.02, 0), 0.225, 0.225, 0.06, _mats["pot"],
		Vector3.ZERO, 24)
	_cyl(g, "Soil", Vector3(0, pot_h - 0.015, 0), 0.19, 0.19, 0.03,
		_mat(Color(0.24, 0.17, 0.12), 1.0), Vector3.ZERO, 24)
	var top := pot_h + (0.55 if not small else 0.34)
	_cyl(g, "Trunk", Vector3(0, (pot_h + top) / 2, 0), 0.022, 0.032, top - pot_h,
		_mat(Color(0.38, 0.27, 0.18), 0.95), Vector3(0, 0, 3), 10)
	var leaf_mats: Array = [_mats["leaf_a"], _mats["leaf_b"], _mats["leaf_c"]]
	var leaf_n := 46 if not small else 24
	var vein_mat := _mat(Color(0.30, 0.48, 0.28), 0.7)
	for i in leaf_n:
		var a := _rng.randf() * TAU
		var rr := _rng.randf_range(0.04, 0.40)
		var ly := top + _rng.randf_range(-0.10, 0.42) - rr * 0.55
		var leaf_pos := Vector3(cos(a) * rr, ly, sin(a) * rr)
		var leaf_len := _rng.randf_range(0.22, 0.38)
		var holder := _node(g, "LeafHolder", leaf_pos,
			Vector3(_rng.randf_range(-38, 38), rad_to_deg(-a), _rng.randf_range(-30, 30)))
		_ball(holder, "Leaf", Vector3.ZERO,
			Vector3(leaf_len, 0.045, _rng.randf_range(0.11, 0.18)),
			leaf_mats[i % 3])
		# 中央叶脉
		_cyl(holder, "LeafVein", Vector3(0, 0.024, 0), 0.006, 0.006, leaf_len * 0.9,
			vein_mat, Vector3(0, 0, 90), 6)
	_ball(g, "CanopyCore", Vector3(0, top + 0.12, 0), Vector3(0.33, 0.29, 0.33),
		_mats["leaf_c"])
	for i in 5: # 分枝
		var ba := i * TAU / 5.0 + 0.4
		_cyl(g, "Branch", Vector3(cos(ba) * 0.13, top + 0.02, sin(ba) * 0.13),
			0.010, 0.016, 0.42, _mat(Color(0.38, 0.27, 0.18), 0.95),
			Vector3(sin(ba) * 42, 0, -cos(ba) * 42), 8)

func _book_stack(parent: Node, pos: Vector3, count: int) -> void:
	var cols := [Color(0.62, 0.24, 0.22), Color(0.22, 0.38, 0.54), Color(0.85, 0.64, 0.28),
		Color(0.30, 0.50, 0.38)]
	var y := pos.y
	for i in count:
		var th := _rng.randf_range(0.032, 0.045)
		var g := _node(parent, "BookStack", Vector3(pos.x, y + th / 2, pos.z),
			Vector3(0, _rng.randf_range(-14, 14), 0))
		_box(g, "Cover", Vector3.ZERO, Vector3(0.24, th, 0.17),
			_mat(cols[_rng.randi_range(0, cols.size() - 1)], 0.85))
		_box(g, "Pages", Vector3(0.008, 0, 0), Vector3(0.225, th * 0.72, 0.16),
			_mats["paper"])
		_box(g, "SpineBand", Vector3(-0.121, 0, 0), Vector3(0.004, th * 0.8, 0.03),
			_mats["brass"])
		y += th + 0.002

func _mug(parent: Node, pos: Vector3, color: Color) -> void:
	var g := _node(parent, "Mug", pos)
	_cyl(g, "Cup", Vector3(0, 0.05, 0), 0.042, 0.036, 0.10, _mat(color, 0.35),
		Vector3.ZERO, 20)
	_cyl(g, "Coffee", Vector3(0, 0.095, 0), 0.037, 0.037, 0.008,
		_mat(Color(0.30, 0.18, 0.10), 0.25), Vector3.ZERO, 20)
	var handle := MeshInstance3D.new()
	handle.name = "Handle"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.020
	torus.outer_radius = 0.034
	torus.rings = 16
	torus.ring_segments = 8
	torus.material = _mat(color, 0.35)
	handle.mesh = torus
	handle.position = Vector3(0.05, 0.05, 0)
	g.add_child(handle)

func _vase_flowers(parent: Node, pos: Vector3, scale_f: float) -> void:
	var g := _node(parent, "Vase", pos)
	g.scale = Vector3.ONE * scale_f
	_cyl(g, "VaseBody", Vector3(0, 0.11, 0), 0.045, 0.075, 0.22,
		_mat(Color(0.55, 0.68, 0.72), 0.3), Vector3.ZERO, 20)
	var cols := [Color(0.92, 0.45, 0.52), Color(0.96, 0.75, 0.35), Color(0.95, 0.92, 0.88),
		Color(0.78, 0.55, 0.85)]
	for i in 7:
		var a := i * TAU / 7.0
		var tip := Vector3(cos(a) * 0.10, 0.42 + _rng.randf_range(-0.03, 0.06), sin(a) * 0.10)
		_cyl(g, "Stem", tip * 0.5 + Vector3(0, 0.10, 0), 0.006, 0.006, 0.30,
			_mats["leaf_a"], Vector3(sin(a) * 20, 0, -cos(a) * 20), 6)
		_ball(g, "Flower", tip, Vector3(0.085, 0.075, 0.085),
			_mat(cols[i % cols.size()], 0.9))
		_ball(g, "FlowerCore", tip + Vector3(0, 0.028, 0), Vector3(0.035, 0.03, 0.035),
			_mat(Color(0.98, 0.82, 0.35), 0.9))

# ------------------------------------------------------------------ 灯光/环境

func _build_lights() -> void:
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.62, 0.76, 0.92)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(1.0, 0.94, 0.86)
	_env.ambient_light_energy = 0.34 # 压低平光，靠太阳/灯具拉层次（Mobile 无 SSAO/SSIL）
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_exposure = 1.05
	_env.tonemap_white = 1.0
	# Glow（Mobile 有限版可用；Compatibility 桌面预览近似）
	_env.glow_enabled = true
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	_env.glow_intensity = 0.55
	_env.glow_strength = 0.85
	_env.glow_bloom = 0.08
	_env.glow_hdr_threshold = 0.85
	_env.adjustment_enabled = true
	_env.adjustment_saturation = 0.96
	_env.adjustment_contrast = 1.04
	_env.adjustment_brightness = 1.0
	we.environment = _env
	add_child(we)
	# 阳光：从南窗斜射入室（朝西北下方）
	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 14.0 # 只覆盖房间，阴影分辨率集中
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_blend_splits = true
	_sun.shadow_bias = 0.04
	_sun.shadow_blur = 1.4
	_sun.shadow_opacity = 0.74
	_sun.transform = Transform3D(
		Basis.looking_at(Vector3(0.28, -0.78, -0.56).normalized(), Vector3.UP),
		Vector3(-1.0, 5.0, 6.0))
	add_child(_sun)
	_pendant = _omni("PendantLight", Vector3(1.78, 2.28, 0), Color(1, 0.87, 0.68), 0.35, 6.5)
	_lamp_light = _omni("LampLight", lamp_pos + Vector3(0, 0.05, 0),
		Color(1, 0.82, 0.58), 1.05, 4.6)
	_window_fill = _omni("WindowFill", Vector3(-1.0, 1.85, 2.15),
		Color(0.85, 0.92, 1.0), 0.5, 5.5)
	_tv_glow = _omni("TvGlow", Vector3(2.85, 1.66, 0), Color(0.75, 0.85, 1.0), 0.35, 3.6)
	_gallery_spot = SpotLight3D.new()
	_gallery_spot.name = "GallerySpot"
	_gallery_spot.position = Vector3(0, 2.92, -2.05)
	_gallery_spot.transform = Transform3D(
		Basis.looking_at(Vector3(0, -0.42, -0.91).normalized(), Vector3.UP),
		_gallery_spot.position)
	_gallery_spot.light_color = Color(1, 0.90, 0.76)
	_gallery_spot.light_energy = 0.7
	_gallery_spot.spot_range = 4.5
	_gallery_spot.spot_angle = 58.0
	_gallery_spot.spot_attenuation = 0.7
	_gallery_spot.shadow_enabled = true
	_gallery_spot.shadow_blur = 1.2
	_gallery_spot.shadow_opacity = 0.55
	add_child(_gallery_spot)
	# 落地灯阴影（单盏 cube shadow，池内可控）
	_lamp_light.shadow_enabled = true
	_lamp_light.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
	_lamp_light.shadow_blur = 1.3
	_lamp_light.shadow_opacity = 0.6
	# 吊灯向下 Spot 阴影池（茶几/沙发区落地感）
	_pendant_spot = SpotLight3D.new()
	_pendant_spot.name = "PendantSpot"
	_pendant_spot.position = Vector3(1.78, 2.30, 0)
	_pendant_spot.rotation_degrees = Vector3(-90, 0, 0)
	_pendant_spot.light_color = Color(1, 0.87, 0.68)
	_pendant_spot.light_energy = 0.35
	_pendant_spot.spot_range = 5.0
	_pendant_spot.spot_angle = 64.0
	_pendant_spot.spot_attenuation = 0.9
	_pendant_spot.shadow_enabled = true
	_pendant_spot.shadow_blur = 1.3
	_pendant_spot.shadow_opacity = 0.6
	add_child(_pendant_spot)
	# 房间反射探针（box projection + interior，玻璃/黄铜/地板反光有内容）
	var probe := ReflectionProbe.new()
	probe.name = "RoomProbe"
	probe.position = Vector3(0, 1.55, 0)
	probe.extents = Vector3(3.45, 1.5, 2.75)
	probe.origin_offset = Vector3.ZERO
	probe.interior = true
	probe.box_projection = true
	probe.intensity = 0.55
	probe.max_distance = 8.0
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	add_child(probe)

func _omni(node_name: String, pos: Vector3, color: Color, energy: float,
		range_m: float) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.name = node_name
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = range_m
	l.omni_attenuation = 1.1
	add_child(l)
	return l

func _apply_lighting() -> void:
	if _env == null:
		return
	var rain := weather_mode == 1
	var snow := weather_mode == 2
	if daytime:
		_env.background_color = Color(0.55, 0.68, 0.85) if rain else Color(0.62, 0.78, 0.94)
		_env.ambient_light_energy = 0.30 if rain else (0.42 if snow else 0.34)
		_env.tonemap_exposure = 0.96 if rain else 1.0
		_env.glow_bloom = 0.05
		_env.ambient_light_color = Color(0.88, 0.92, 1.0) if (rain or snow) \
			else Color(1.0, 0.94, 0.86)
		_sun.light_energy = 0.45 if rain else (0.85 if snow else 1.32)
		_sun.light_color = Color(0.82, 0.88, 1.0) if (rain or snow) else Color(1.0, 0.93, 0.82)
		_pendant.light_energy = 0.22
		_pendant_spot.light_energy = 0.15
		_window_fill.light_energy = 0.30 if rain else (0.60 if snow else 0.48)
		_gallery_spot.light_energy = 0.50
		_tv_glow.light_energy = 0.30
		_backdrop_mat.albedo_texture = _tex(TEX + "sky_day.png")
		_backdrop_mat.albedo_color = Color(0.42, 0.50, 0.62) if rain else Color(1, 1, 1)
	else:
		_env.background_color = Color(0.05, 0.07, 0.16)
		_env.ambient_light_energy = 0.085 if theme_index == 3 else 0.105
		_env.tonemap_exposure = 0.98
		_env.glow_bloom = 0.10
		_env.ambient_light_color = Color(0.55, 0.62, 0.92)
		_sun.light_energy = 0.12 # 月光
		_sun.light_color = Color(0.62, 0.72, 1.0)
		_pendant.light_energy = 0.85 if theme_index == 3 else 0.72
		_pendant_spot.light_energy = 1.70 if theme_index == 3 else 1.45
		_window_fill.light_energy = 0.10 if snow else 0.06
		_gallery_spot.light_energy = 0.90
		_tv_glow.light_energy = 0.55
		_backdrop_mat.albedo_texture = _tex(TEX + "sky_night.png")
		_backdrop_mat.albedo_color = Color(0.55, 0.60, 0.72) if rain else Color(1, 1, 1)
	_lamp_light.visible = lamp_on
	_lamp_light.light_energy = 1.15 if not daytime else 0.45
	if _shade_mat:
		_shade_mat.emission_energy_multiplier = (0.45 if daytime else 1.15) if lamp_on else 0.04
	if _pend_shade_mat:
		_pend_shade_mat.emission_energy_multiplier = 0.55 if not daytime else 0.12
	if _bulb_mat:
		_bulb_mat.emission_energy_multiplier = 1.7 if not daytime else 0.5

# ------------------------------------------------------------------ 天气

func _build_weather() -> void:
	_rain = _make_particles("Rain", 1100, 0.55, Vector3(0.06, -1, 0), 4.0,
		Vector3(0, -2.2, 0), 6.5, 8.5, _rain_mesh())
	_snow = _make_particles("Snow", 650, 3.4, Vector3(0.12, -1, 0), 26.0,
		Vector3(0, -0.45, 0), 0.25, 0.6, _snow_mesh())
	_apply_weather()

func _make_particles(node_name: String, amount: int, lifetime: float,
		direction: Vector3, spread: float, gravity: Vector3,
		vel_min: float, vel_max: float, mesh: Mesh) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = lifetime # 切换天气即满屏，不用等粒子落下
	p.position = Vector3(-1.0, 2.95, 3.30) # 窗外
	p.visibility_aabb = AABB(Vector3(-2.2, -3.4, -0.8), Vector3(4.4, 3.8, 1.6))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(1.75, 0.06, 0.30)
	pm.direction = direction
	pm.spread = spread
	pm.gravity = gravity
	pm.initial_velocity_min = vel_min
	pm.initial_velocity_max = vel_max
	pm.scale_min = 0.75
	pm.scale_max = 1.3
	p.process_material = pm
	p.draw_pass_1 = mesh
	add_child(p)
	return p

func _rain_mesh() -> Mesh:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.80, 0.90, 1.0, 0.65)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.009, 0.20, 0.009)
	mesh.material = m
	return mesh

func _snow_mesh() -> Mesh:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1, 1, 1, 0.92)
	var mesh := SphereMesh.new()
	mesh.radius = 0.019
	mesh.height = 0.038
	mesh.radial_segments = 8
	mesh.rings = 4
	mesh.material = m
	return mesh

func _apply_weather() -> void:
	if _rain == null:
		return
	_rain.emitting = weather_mode == 1
	_rain.visible = weather_mode == 1
	_snow.emitting = weather_mode == 2
	_snow.visible = weather_mode == 2
	if _glass_rain:
		_glass_rain.visible = weather_mode == 1
	if _glass_frost:
		_glass_frost.visible = weather_mode == 2

# ------------------------------------------------------------------ 主题

func _apply_theme() -> void:
	if _mats.is_empty():
		return
	# role -> Color（PBR diffuse 染色；默认主题降饱和：酒红沙发/深绿墙/暖橡木）
	var palettes: Array[Dictionary] = [
		{ # 0 温馨复古
			"wall_main": Color(0.97, 0.91, 0.81), "wall_accent": Color(0.13, 0.25, 0.23),
			"ceiling": Color(0.98, 0.96, 0.92), "trim": Color(0.94, 0.90, 0.84),
			"floor": Color(0.94, 0.88, 0.80), "wood_dark": Color(1.32, 1.30, 1.24),
			"wood_mid": Color(2.15, 1.72, 1.32), "sofa": Color(0.38, 0.09, 0.10),
			"sofa_dark": Color(0.30, 0.07, 0.08), "rug": Color(0.44, 0.15, 0.15),
			"rug_border": Color(0.76, 0.62, 0.42),
			"curtain": Color(0.60, 0.34, 0.21), "pillow_a": Color(0.68, 0.48, 0.22),
			"pillow_b": Color(0.19, 0.40, 0.40), "pillow_c": Color(0.93, 0.88, 0.79),
			"pot": Color(0.58, 0.34, 0.25),
		},
		{ # 1 现代简洁
			"wall_main": Color(0.95, 0.96, 0.97), "wall_accent": Color(0.36, 0.42, 0.49),
			"ceiling": Color(0.98, 0.98, 0.99), "trim": Color(0.96, 0.96, 0.96),
			"floor": Color(0.90, 0.93, 0.98), "wood_dark": Color(0.72, 0.74, 0.80),
			"wood_mid": Color(1.25, 1.22, 1.25), "sofa": Color(0.38, 0.45, 0.55),
			"sofa_dark": Color(0.31, 0.37, 0.46), "rug": Color(0.42, 0.47, 0.54),
			"rug_border": Color(0.82, 0.84, 0.86),
			"curtain": Color(0.84, 0.87, 0.91), "pillow_a": Color(0.85, 0.66, 0.30),
			"pillow_b": Color(0.28, 0.50, 0.57), "pillow_c": Color(0.94, 0.94, 0.93),
			"pot": Color(0.44, 0.46, 0.49),
		},
		{ # 2 粉色少女
			"wall_main": Color(0.98, 0.90, 0.92), "wall_accent": Color(0.82, 0.53, 0.62),
			"ceiling": Color(1.0, 0.96, 0.96), "trim": Color(1.0, 0.97, 0.97),
			"floor": Color(1.0, 0.93, 0.94), "wood_dark": Color(1.02, 0.88, 0.88),
			"wood_mid": Color(1.85, 1.35, 1.25), "sofa": Color(0.88, 0.52, 0.64),
			"sofa_dark": Color(0.80, 0.43, 0.56), "rug": Color(0.78, 0.52, 0.60),
			"rug_border": Color(0.97, 0.88, 0.90),
			"curtain": Color(0.92, 0.62, 0.74), "pillow_a": Color(0.98, 0.95, 0.92),
			"pillow_b": Color(0.66, 0.57, 0.86), "pillow_c": Color(0.96, 0.78, 0.84),
			"pot": Color(0.88, 0.64, 0.68),
		},
		{ # 3 夜晚氛围
			"wall_main": Color(0.36, 0.38, 0.52), "wall_accent": Color(0.15, 0.19, 0.36),
			"ceiling": Color(0.44, 0.46, 0.60), "trim": Color(0.55, 0.56, 0.66),
			"floor": Color(0.60, 0.55, 0.68), "wood_dark": Color(0.68, 0.60, 0.70),
			"wood_mid": Color(0.95, 0.75, 0.85), "sofa": Color(0.42, 0.11, 0.19),
			"sofa_dark": Color(0.33, 0.08, 0.15), "rug": Color(0.34, 0.20, 0.34),
			"rug_border": Color(0.62, 0.56, 0.72),
			"curtain": Color(0.28, 0.32, 0.56), "pillow_a": Color(0.74, 0.54, 0.24),
			"pillow_b": Color(0.21, 0.33, 0.50), "pillow_c": Color(0.70, 0.68, 0.78),
			"pot": Color(0.40, 0.32, 0.42),
		},
	]
	var pal: Dictionary = palettes[theme_index]
	for role in pal:
		if _mats.has(role):
			(_mats[role] as StandardMaterial3D).albedo_color = pal[role]
	if _pendant:
		_pendant.light_color = [Color(1, 0.87, 0.68), Color(1, 0.95, 0.88),
			Color(1, 0.86, 0.82), Color(1, 0.78, 0.52)][theme_index]
	if _pendant_spot:
		_pendant_spot.light_color = _pendant.light_color
	if _lamp_light:
		_lamp_light.light_color = [Color(1, 0.82, 0.58), Color(1, 0.92, 0.80),
			Color(1, 0.84, 0.76), Color(1, 0.74, 0.46)][theme_index]
