extends Node3D
## A procedural ryukin goldfish.
##
## The whole fish is one ArrayMesh built in code: a lofted body (surface 0),
## every fin in one translucent surface (surface 1) and the eyes (surface 2).
## Local frame: head toward +X, back toward +Y, flanks along +/-Z.
## Swimming waves and fin flutter run in the vertex shaders, driven by the
## per-fish uniforms set in _process().

const BODY_SHADER := preload("res://shaders/fish_body.gdshader")
const FIN_SHADER := preload("res://shaders/fish_fin.gdshader")

enum Variant { WHITE, BLACK, CALICO, ORANGE, GOLD }
const VARIANT_NAMES := ["White", "Black telescope", "Calico", "Orange", "Gold"]

## Look of each variant. Colours are sRGB.
const LOOKS := {
	Variant.WHITE: {
		"body": {"h": 0.33, "hb": 0.25, "w": 0.2, "hump": 0.09},
		"base": Color(0.93, 0.92, 0.95), "scale_dark": Color(0.74, 0.72, 0.82),
		"sheen": Color(0.86, 0.88, 1.0), "irid": 0.9, "rough": 0.32,
		"fin": Color(0.98, 0.97, 1.0), "fin_op": 0.74, "fin_tint": Color(0.86, 0.84, 0.98),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 0.0, "tele": false,
	},
	Variant.BLACK: {
		"body": {"h": 0.31, "hb": 0.26, "w": 0.21, "hump": 0.05},
		"base": Color(0.07, 0.07, 0.09), "scale_dark": Color(0.015, 0.015, 0.02),
		"sheen": Color(0.42, 0.46, 0.66), "irid": 0.45, "rough": 0.38,
		"fin": Color(0.08, 0.08, 0.1), "fin_op": 0.9, "fin_tint": Color(0.28, 0.26, 0.4),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 1.0, "tele": true,
	},
	Variant.CALICO: {
		"body": {"h": 0.33, "hb": 0.25, "w": 0.2, "hump": 0.09},
		"base": Color(0.97, 0.95, 0.94), "scale_dark": Color(0.82, 0.78, 0.8),
		"sheen": Color(1.0, 0.9, 0.88), "irid": 0.6, "rough": 0.34,
		"fin": Color(1.0, 0.95, 0.93), "fin_op": 0.72, "fin_tint": Color(1.0, 0.66, 0.5),
		"spot": Color(1.0, 0.36, 0.12), "spot_amt": 0.55, "black_amt": 0.3, "dark": 0.0, "tele": false,
	},
	Variant.ORANGE: {
		"body": {"h": 0.33, "hb": 0.25, "w": 0.2, "hump": 0.09},
		"base": Color(1.0, 0.43, 0.12), "scale_dark": Color(0.8, 0.24, 0.05),
		"sheen": Color(1.0, 0.82, 0.62), "irid": 0.45, "rough": 0.33,
		"fin": Color(1.0, 0.55, 0.3), "fin_op": 0.68, "fin_tint": Color(1.0, 0.8, 0.65),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 0.0, "tele": false,
	},
	Variant.GOLD: {
		"body": {"h": 0.33, "hb": 0.25, "w": 0.2, "hump": 0.09},
		"base": Color(1.0, 0.76, 0.3), "scale_dark": Color(0.82, 0.52, 0.12),
		"sheen": Color(1.0, 0.95, 0.72), "irid": 0.6, "rough": 0.3,
		"fin": Color(1.0, 0.86, 0.55), "fin_op": 0.66, "fin_tint": Color(1.0, 0.95, 0.8),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 0.0, "tele": false,
	},
}

static var _mesh_cache := {}

var variant: int = Variant.WHITE
var size := 1.0
var body_mat: ShaderMaterial
var fin_mat: ShaderMaterial
var mesh_instance: MeshInstance3D

# --- motion state ---
var yaw := 0.0
var pitch := 0.0
var roll := 0.0
var speed := 0.0
var turn_rate := 0.0
var phase := 0.0
var wander_target := Vector3.ZERO
var wander_t := 0.0
var finger_t := 0.0
var finger_pos := Vector3.ZERO
var chew := 0.0
var push := Vector3.ZERO
var seed_f := 0.0
var bend := 0.0


func setup(p_variant: int, p_size: float, start: Vector3) -> void:
	variant = p_variant
	size = p_size
	seed_f = randf() * 10.0
	phase = randf() * 10.0
	position = start
	yaw = PI if randf() < 0.5 else 0.0
	yaw += randf_range(-0.4, 0.4)
	wander_target = start
	scale = Vector3.ONE * size

	var look: Dictionary = LOOKS[variant]
	mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = get_mesh(variant)
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_instance)

	body_mat = ShaderMaterial.new()
	body_mat.shader = BODY_SHADER
	body_mat.set_shader_parameter("base_color", look.base)
	body_mat.set_shader_parameter("scale_dark", look.scale_dark)
	body_mat.set_shader_parameter("sheen_color", look.sheen)
	body_mat.set_shader_parameter("iridescence", look.irid)
	body_mat.set_shader_parameter("roughness_v", look.rough)
	body_mat.set_shader_parameter("spot_color", look.spot)
	body_mat.set_shader_parameter("spot_amount", look.spot_amt)
	body_mat.set_shader_parameter("black_amount", look.black_amt)
	body_mat.set_shader_parameter("is_dark", look.dark)
	body_mat.set_shader_parameter("pattern_seed", Vector3(randf() * 9.0, randf() * 9.0, randf() * 9.0))

	fin_mat = ShaderMaterial.new()
	fin_mat.shader = FIN_SHADER
	fin_mat.set_shader_parameter("fin_color", look.fin)
	fin_mat.set_shader_parameter("tint_color", look.fin_tint)
	fin_mat.set_shader_parameter("opacity", look.fin_op)
	fin_mat.set_shader_parameter("is_dark", look.dark)
	fin_mat.set_shader_parameter("tint_amount", 0.55 if variant == Variant.CALICO else 0.25)

	var eye_mat := StandardMaterial3D.new()
	eye_mat.vertex_color_use_as_albedo = true
	eye_mat.vertex_color_is_srgb = true
	eye_mat.roughness = 0.08
	eye_mat.metallic_specular = 0.9
	eye_mat.rim_enabled = true
	eye_mat.rim = 0.4

	mesh_instance.set_surface_override_material(0, body_mat)
	mesh_instance.set_surface_override_material(1, fin_mat)
	mesh_instance.set_surface_override_material(2, eye_mat)
	_apply_transform()


func heading() -> Vector3:
	return Vector3(cos(yaw) * cos(pitch), sin(pitch), -sin(yaw) * cos(pitch))


func mouth_position() -> Vector3:
	return to_global(Vector3(0.44, -0.03, 0.0))


## Called every frame by main.gd.
func step(dt: float, world) -> void:
	var tgt: Vector3
	var spd: float
	var turn_speed := 1.9
	var food = world.nearest_food(mouth_position())
	var mouth := mouth_position()
	if chew > 0.0:
		chew -= dt
	if food != null:
		tgt = food.node.position
		spd = 0.95 * size
		turn_speed = 2.8
		if mouth.distance_to(tgt) < 0.13 * size + 0.03:
			world.eat_food(food, self)
			chew = 1.2
	elif finger_t > 0.0:
		finger_t -= dt
		tgt = finger_pos
		var d := position.distance_to(tgt)
		spd = 0.12 if d < 0.45 * size else 0.85 * size
		turn_speed = 2.6
	else:
		wander_t -= dt
		if wander_t <= 0.0 or position.distance_to(wander_target) < 0.45 * size:
			_pick_wander(world)
		tgt = wander_target
		spd = (0.26 + 0.1 * sin(phase * 0.11 + seed_f)) * size

	# Separation from the other fish.
	for o in world.fish:
		if o == self:
			continue
		var dv: Vector3 = position - o.position
		var dist := dv.length()
		var r: float = (size + o.size) * 0.62
		if dist < r and dist > 0.001:
			var k := (r - dist) / r
			push += dv / dist * k * 1.6 * dt
	push *= pow(0.25, dt)

	var to := tgt - position
	# Look ahead; if the nose would leave the tank, steer back toward the middle.
	var ahead := position + heading() * 0.75 * size
	if not world.inside(ahead, 0.0):
		var c: Vector3 = world.tank_center()
		to = c - position
		to.y *= 0.35
		turn_speed = 3.0

	var want_yaw := atan2(-to.z, to.x)
	var flat := Vector2(to.x, to.z).length()
	var want_pitch := clampf(atan2(to.y, max(flat, 0.001)), -0.5, 0.5)
	if flat < 0.05 and abs(to.y) < 0.05:
		want_yaw = yaw
		want_pitch = 0.0
	var dy := wrapf(want_yaw - yaw, -PI, PI)
	var stepv := clampf(dy, -turn_speed * dt, turn_speed * dt)
	yaw += stepv
	turn_rate = lerpf(turn_rate, stepv / max(dt, 0.0001), minf(1.0, dt * 4.0))
	pitch = lerpf(pitch, want_pitch, minf(1.0, dt * 1.4))

	var dist_t := to.length()
	var target_speed := minf(spd, dist_t * 1.6 + 0.04)
	speed = lerpf(speed, target_speed, minf(1.0, dt * 1.8))
	position += heading() * speed * dt + push

	position = world.clamp_inside(position, 0.0)

	roll = lerpf(roll, clampf(-turn_rate * 0.32, -0.6, 0.6), minf(1.0, dt * 3.0))
	bend = lerpf(bend, clampf(turn_rate * 0.32, -0.55, 0.55), minf(1.0, dt * 4.0))
	phase += dt * (3.2 + speed * 7.0 + absf(turn_rate) * 1.2)
	_apply_transform()

	var amp := 0.07 + speed * 0.12 + absf(turn_rate) * 0.02
	if chew > 0.0:
		amp += 0.02
	for m in [body_mat, fin_mat]:
		m.set_shader_parameter("swim_phase", phase)
		m.set_shader_parameter("swim_amp", amp)
		m.set_shader_parameter("turn", bend)
	fin_mat.set_shader_parameter("flutter", 0.8 + speed * 1.2)


func _pick_wander(world) -> void:
	var best: Vector3 = world.random_point(0.0)
	for i in 8:
		var p: Vector3 = world.random_point(0.0)
		var d := p - position
		# Prefer mostly lateral swims so the fish show their profile, but allow depth.
		if absf(d.y) < 0.6 * absf(d.x) and absf(d.z) < 0.5 * absf(d.x) and absf(d.x) > 0.5:
			best = p
			break
	wander_target = best
	wander_t = randf_range(4.0, 9.0)


func go_to_finger(p: Vector3) -> void:
	finger_pos = p
	finger_t = 4.0


func _apply_transform() -> void:
	var fwd := heading().normalized()
	var up := (Vector3.UP - fwd * fwd.dot(Vector3.UP)).normalized()
	var side := fwd.cross(up)
	var b := Basis(fwd, up, side)
	b = b * Basis(Vector3.RIGHT, roll)
	basis = b.scaled(Vector3.ONE * size)


# ---------------------------------------------------------------- mesh build

static func get_mesh(v: int) -> ArrayMesh:
	if not _mesh_cache.has(v):
		_mesh_cache[v] = _build_mesh(v)
	return _mesh_cache[v]


class Surf:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var seams := []  # pairs of vertex indices to weld normals

	## Grid of (ni+1) x (nj+1) vertices from f(i/ni, j/nj) -> Vector3.
	## i runs head->tail (or base->tip), j runs around (or along the base).
	func grid(ni: int, nj: int, f: Callable, uvf: Callable, uv2f: Callable, colf: Callable, wrap_j := false) -> int:
		var start := verts.size()
		for i in ni + 1:
			for j in nj + 1:
				var s := float(i) / ni
				var t := float(j) / nj
				verts.append(f.call(s, t))
				uvs.append(uvf.call(s, t))
				uv2s.append(uv2f.call(s, t))
				cols.append(colf.call(s, t))
		for i in ni:
			for j in nj:
				var a := start + i * (nj + 1) + j
				var b := a + nj + 1
				idx.append_array([a, b, a + 1, b, b + 1, a + 1])
		if wrap_j:
			for i in ni + 1:
				seams.append([start + i * (nj + 1), start + i * (nj + 1) + nj])
		return start

	func to_arrays() -> Array:
		var normals := PackedVector3Array()
		normals.resize(verts.size())
		for k in range(0, idx.size(), 3):
			var a := verts[idx[k]]
			var b := verts[idx[k + 1]]
			var c := verts[idx[k + 2]]
			# This winding is clockwise seen from outside, which is Godot's front face;
			# the outward normal is therefore -cross.
			var n := -(b - a).cross(c - a)
			normals[idx[k]] += n
			normals[idx[k + 1]] += n
			normals[idx[k + 2]] += n
		for pr in seams:
			var s: Vector3 = normals[pr[0]] + normals[pr[1]]
			normals[pr[0]] = s
			normals[pr[1]] = s
		for k in normals.size():
			normals[k] = normals[k].normalized() if normals[k].length() > 0.0 else Vector3.UP
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_NORMAL] = normals
		arr[Mesh.ARRAY_TEX_UV] = uvs
		arr[Mesh.ARRAY_TEX_UV2] = uv2s
		arr[Mesh.ARRAY_COLOR] = cols
		arr[Mesh.ARRAY_INDEX] = idx
		return arr


static func _shp(u: float, pk: float, ex: float) -> float:
	if u < pk:
		return pow(sin(PI * 0.5 * u / pk), ex)
	return pow(maxf(0.0, cos(PI * 0.5 * (u - pk) / (1.0 - pk))), 1.15)


## Cross-section of the body at u (0 = nose, 1 = tail root).
static func _prof(o: Dictionary, u: float) -> Dictionary:
	var k := pow(u / 0.1, 0.42) if u < 0.1 else 1.0
	var top: float = k * (o.h * _shp(u, 0.42, 0.5) * (1.0 - 0.1 * u) + 0.075 * u + o.hump * exp(-pow((u - 0.45) / 0.2, 2.0)))
	var bot: float = k * (o.hb * _shp(u, 0.47, 0.5) + 0.06 * u)
	var wid: float = k * (o.w * _shp(u, 0.38, 0.5) + 0.045 * u)
	return {"x": 0.40 - u * 1.08, "top": top - 0.02, "bot": -bot - 0.02, "wid": wid}


static func _bell(s: float, pk: float) -> float:
	return pow(s / pk if s < pk else (1.0 - s) / (1.0 - pk), 0.7)


static func _build_mesh(v: int) -> ArrayMesh:
	var look: Dictionary = LOOKS[v]
	var o: Dictionary = look.body
	var white := func(_s, _t): return Color.WHITE
	var zero2 := func(_s, _t): return Vector2.ZERO
	var uvst := func(s: float, t: float): return Vector2(s, t)

	# ---------------- body
	var body := Surf.new()
	var body_f := func(u: float, a: float):
		var q := _prof(o, u)
		var ang: float = a * TAU
		var sa := sin(ang)
		var ca := cos(ang)
		var hgt: float = (q.top + 0.02) if sa >= 0.0 else (-(q.bot + 0.02))
		var y := hgt * sa - 0.02
		# Slightly flat-sided, keel-shaped belly.
		var z: float = q.wid * ca * (1.0 - 0.08 * pow(absf(sa), 3.0))
		return Vector3(q.x, y, z)
	body.grid(56, 40, body_f, uvst, zero2, white, true)
	# Cap the tail root.
	var last := _prof(o, 1.0)
	var cap_c := body.verts.size()
	body.verts.append(Vector3(last.x - 0.005, -0.02, 0.0))
	body.uvs.append(Vector2(1.0, 0.5))
	body.uv2s.append(Vector2.ZERO)
	body.cols.append(Color.WHITE)
	var ring0 := 56 * 41
	for j in 40:
		body.idx.append_array([ring0 + j, cap_c, ring0 + j + 1])

	if look.tele:
		var ep := _prof(o, 0.17)
		for side in [-1.0, 1.0]:
			var eg := Vector3(ep.x, 0.05, side * ep.wid * 0.62)
			_sphere(body, eg + Vector3(0.0, 0.0, side * 0.075), Vector3(0.095, 0.095, 0.09), Vector3.ZERO, 16, 20)

	# ---------------- fins (all in one translucent surface)
	var fins := Surf.new()
	var tb := _prof(o, 0.97)
	for side in [-1.0, 1.0]:
		var ph: float = side * 1.3
		var tail_f := func(s: float, t: float):
			var ang: float = lerpf(1.1, -1.2, s)
			var notch := 1.0 - 0.36 * exp(-pow((s - 0.47) / 0.12, 2.0))
			var lobe := 0.95 + 0.18 * sin(PI * s)
			var L := 1.08 * notch * lobe
			var r: float = t * L
			var px := -cos(ang) * r * 0.95
			var py := sin(ang) * r * 0.9 - 0.16 * t * t
			var by := lerpf(0.06, -0.06, s)
			var spl: float = side * (0.14 + 0.36 * t) * r
			var pz: float = spl * 0.9 + 0.05 * t * t * sin(s * PI * 7.0 + side)
			return Vector3(px + tb.x + 0.03, py + by - 0.01, pz)
		var tail_uv2 := func(s: float, t: float): return Vector2(t, ph + s * 2.0)
		fins.grid(30, 18, tail_f, uvst, tail_uv2, white)
	# Dorsal: tall swept sail.
	var dorsal_f := func(s: float, t: float):
		var b := _prof(o, lerpf(0.28, 0.7, s))
		var L := 0.7 * _bell(s, 0.2) + 0.02
		var r: float = t * L
		return Vector3(b.x - r * 0.62 - 0.04 * t, b.top - 0.015 + r * 0.82, 0.015 * sin(t * 3.0))
	var dorsal_uv2 := func(s: float, t: float): return Vector2(t * 0.7, 0.5 + s)
	fins.grid(24, 14, dorsal_f, uvst, dorsal_uv2, white)
	for side in [-1.0, 1.0]:
		# Anal pair.
		var anal_f := func(s: float, t: float):
			var b := _prof(o, lerpf(0.7, 0.86, s))
			var L := 0.44 * _bell(s, 0.3) + 0.02
			var r: float = t * L
			return Vector3(b.x - r * 0.62, b.bot + 0.012 - r * 0.78, side * (0.02 + r * 0.28))
		var anal_uv2 := func(s: float, t: float): return Vector2(t, 1.7 + side + s)
		fins.grid(12, 12, anal_f, uvst, anal_uv2, white)
		# Pelvic pair.
		var pelvic_f := func(s: float, t: float):
			var b := _prof(o, lerpf(0.44, 0.53, s))
			var L := 0.36 * _bell(s, 0.25) + 0.02
			var r: float = t * L
			return Vector3(b.x - r * 0.55, b.bot + 0.04 - r * 0.8, side * (b.wid * 0.42 + r * 0.38))
		var pelvic_uv2 := func(s: float, t: float): return Vector2(t, 2.4 + side + s)
		fins.grid(10, 12, pelvic_f, uvst, pelvic_uv2, white)
		# Pectoral pair.
		var pect_f := func(s: float, t: float):
			var b := _prof(o, lerpf(0.22, 0.29, s))
			var L := 0.26 * _bell(s, 0.3) + 0.02
			var r: float = t * L
			return Vector3(b.x - r * 0.68, b.bot * 0.45 - r * 0.42, side * (b.wid * 0.86 + r * 0.6))
		var pect_uv2 := func(s: float, t: float): return Vector2(t * 1.2, 3.1 + side + s)
		fins.grid(10, 10, pect_f, uvst, pect_uv2, white)

	# ---------------- eyes
	var eyes := Surf.new()
	var ep2 := _prof(o, 0.17)
	for side in [-1.0, 1.0]:
		if look.tele:
			var eg := Vector3(ep2.x, 0.05, side * ep2.wid * 0.62)
			_sphere(eyes, eg + Vector3(0.015, 0.004, side * 0.15), Vector3(0.072, 0.072, 0.055),
				Vector3(0.15, 0.05, side).normalized(), 18, 24, Color(0.08, 0.08, 0.1), 0.72)
		else:
			_sphere(eyes, Vector3(ep2.x + 0.01, 0.04, side * (ep2.wid * 0.93)), Vector3(0.05, 0.05, 0.034),
				Vector3(0.3, 0.1, side).normalized(), 18, 24)

	# Mouth: a small soft lip at the tip of the snout.
	var nose := _prof(o, 0.0)
	var lip: Color = Color(0.1, 0.09, 0.11) if look.dark > 0.5 else (look.base as Color).lerp(Color(0.95, 0.62, 0.6), 0.45)
	_sphere(eyes, Vector3(nose.x - 0.012, -0.04, 0.0), Vector3(0.024, 0.018, 0.03), Vector3.ZERO, 8, 12, lip)

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, body.to_arrays())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, fins.to_arrays())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, eyes.to_arrays())
	mesh.custom_aabb = AABB(Vector3(-1.8, -1.2, -1.0), Vector3(2.4, 2.4, 2.0))
	return mesh


## Adds an ellipsoid using the same parameterisation (and so winding) as the body.
## When pupil_axis is non-zero the vertex colours paint a fish eye looking along it.
static func _sphere(sf: Surf, c: Vector3, r: Vector3, pupil_axis: Vector3, ni: int, nj: int, sclera := Color(0.8, 0.78, 0.82), pupil_t := 0.8) -> void:
	var pos_f := func(s: float, t: float):
		var th: float = s * PI
		var a: float = t * TAU
		var p := Vector3(cos(th), sin(th) * sin(a), sin(th) * cos(a))
		return c + p * r
	var uv_f := func(s: float, t: float): return Vector2(0.06 + s * 0.12, t)
	var uv2_f := func(_s, _t): return Vector2.ZERO
	var col_f := func(s: float, t: float):
		if pupil_axis == Vector3.ZERO:
			return sclera
		var th: float = s * PI
		var a: float = t * TAU
		var p := Vector3(cos(th), sin(th) * sin(a), sin(th) * cos(a))
		var d := p.dot(pupil_axis)
		if d > pupil_t:
			return Color(0.01, 0.01, 0.015)
		if d > pupil_t - 0.14:
			var k := (d - (pupil_t - 0.14)) / 0.14
			return Color(0.8, 0.58, 0.22).lerp(Color(0.3, 0.17, 0.05), k)
		if d > pupil_t - 0.22:
			return Color(0.25, 0.2, 0.16).lerp(sclera, 0.3)
		return sclera
	sf.grid(ni, nj, pos_f, uv_f, uv2_f, col_f, true)
