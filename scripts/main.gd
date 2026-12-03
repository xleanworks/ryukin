extends Node3D
## RYUKIN aquarium: builds the whole scene in code.
##
## Touch / mouse:
##   tap         -> the fish swim toward your finger
##   double tap  -> drop food that sinks; the fish chase and eat it
##   drag        -> ripples (surface ripple + ring at the finger), pushes petals
## Gear (top right) -> add/remove fish, water colour, sakura petals on/off.

const FishScript := preload("res://scripts/fish.gd")
const BG_SHADER := preload("res://shaders/background.gdshader")
const WATER_SHADER := preload("res://shaders/water_surface.gdshader")
const PETAL_SHADER := preload("res://shaders/petal.gdshader")
const BUBBLE_SHADER := preload("res://shaders/bubble.gdshader")
const RING_SHADER := preload("res://shaders/ring.gdshader")
const GLASS_SHADER := preload("res://shaders/glass.gdshader")

const SURF_Y := 2.45
const Z_MIN := -0.75
const Z_MAX := 0.4
const Y_MIN := -2.05
const BACK_Z := -1.6
const FISH_TOP := 0.95  # keep fish centres this far below the surface
const MAX_FISH := 8
const SETTINGS_PATH := "user://settings.cfg"

const VARIANT_ORDER := [0, 1, 2, 3, 4]  # white, black telescope, calico, orange, gold

const WATER_PRESETS := [
	{"name": "Lavender", "top": Color(0.80, 0.80, 0.96), "bottom": Color(0.60, 0.62, 0.88),
		"water": Color(0.86, 0.86, 0.99), "ambient": Color(0.80, 0.80, 0.98), "light": 1.0},
	{"name": "Sky", "top": Color(0.80, 0.90, 0.99), "bottom": Color(0.50, 0.67, 0.88),
		"water": Color(0.87, 0.94, 1.0), "ambient": Color(0.78, 0.88, 1.0), "light": 1.0},
	{"name": "Mint", "top": Color(0.82, 0.95, 0.91), "bottom": Color(0.50, 0.75, 0.71),
		"water": Color(0.88, 0.98, 0.95), "ambient": Color(0.80, 0.95, 0.90), "light": 1.0},
	{"name": "Peach", "top": Color(0.99, 0.89, 0.87), "bottom": Color(0.87, 0.64, 0.69),
		"water": Color(1.0, 0.93, 0.92), "ambient": Color(1.0, 0.90, 0.90), "light": 1.0},
	{"name": "Night", "top": Color(0.20, 0.22, 0.38), "bottom": Color(0.05, 0.06, 0.15),
		"water": Color(0.36, 0.40, 0.62), "ambient": Color(0.36, 0.40, 0.66), "light": 0.55},
]


class Pellet:
	var node: MeshInstance3D
	var vel := 0.0
	var life := 18.0
	var ph := 0.0
	var dead := false


class Bubble:
	var node: MeshInstance3D
	var vel := 0.0
	var ph := 0.0
	var r := 0.03


class Petal:
	var node: MeshInstance3D
	var vel := Vector3.ZERO
	var spin_axis := Vector3.UP
	var spin := 0.0
	var ph := 0.0
	var floating := false
	var kind := 0


class Ring:
	var node: MeshInstance3D
	var mat: ShaderMaterial
	var t := 0.0
	var dur := 0.9


## Draws a gear icon on a flat round button.
class GearButton:
	extends Button

	func _draw() -> void:
		var c := size * 0.5
		var r_out := minf(size.x, size.y) * 0.30
		var r_in := r_out * 0.78
		var pts := PackedVector2Array()
		var teeth := 8
		for i in teeth * 4:
			var a := float(i) / (teeth * 4) * TAU
			var r := r_out if (i % 4 == 1 or i % 4 == 2) else r_in
			pts.append(c + Vector2(cos(a), sin(a)) * r)
		var col := Color(0.32, 0.30, 0.5, 0.9)
		draw_colored_polygon(pts, col)
		draw_circle(c, r_in * 0.42, Color(1, 1, 1, 0.95))


var fish: Array = []
var food: Array = []
var bubbles: Array = []
var petals: Array = []
var rings: Array = []

var camera: Camera3D
var env: Environment
var key_light: DirectionalLight3D
var fill_light: DirectionalLight3D
var rim_light: DirectionalLight3D
var bg_mat: ShaderMaterial
var water_mat: ShaderMaterial
var water_mesh: MeshInstance3D
var glass_l: MeshInstance3D
var glass_r: MeshInstance3D
var motes: CPUParticles3D
var petal_mesh: Mesh
var flower_mesh: Mesh
var petal_mat: ShaderMaterial
var flower_mat: ShaderMaterial
var food_mesh: Mesh
var food_mat: StandardMaterial3D
var bubble_mesh: Mesh
var bubble_mat: ShaderMaterial

var now := 0.0
var half_w := 1.5
var x_lim := 1.0
var ripples := PackedVector4Array()
var ripple_i := 0
var bubble_t := 1.0

# input state
var is_down := false
var dragging := false
var press_pos := Vector2.ZERO
var last_tap_time := -10.0
var last_tap_pos := Vector2.ZERO
var drag_emit_t := 0.0

# settings
var water_idx := 0
var petals_on := true
var start_fish := 3

# UI
var ui_root: Control
var settings_panel: PanelContainer
var fish_count_label: Label
var swatches: Array = []
var petal_toggle: Button
var hint_label: Label


func _ready() -> void:
	randomize()
	_load_settings()
	for i in 8:
		ripples.append(Vector4(0, 0, -100, 0))
	_build_environment()
	_build_tank()
	_build_petals()
	_build_motes()
	food_mesh = make_sphere(0.031, 12, 6)
	food_mat = StandardMaterial3D.new()
	food_mat.albedo_color = Color(1.0, 0.92, 0.75)
	food_mat.emission_enabled = true
	food_mat.emission = Color(1.0, 0.85, 0.6)
	food_mat.emission_energy_multiplier = 0.35
	food_mat.roughness = 0.6
	bubble_mesh = make_sphere(1.0, 16, 8)
	bubble_mat = ShaderMaterial.new()
	bubble_mat.shader = BUBBLE_SHADER

	_update_layout()
	get_viewport().size_changed.connect(_update_layout)

	for i in start_fish:
		add_fish()
	_build_ui()
	apply_water(water_idx)
	set_petals(petals_on)


# ------------------------------------------------------------------ scene

func _build_environment() -> void:
	camera = Camera3D.new()
	camera.fov = 50.0
	camera.position = Vector3(0, 0.15, 6.0)
	camera.near = 0.1
	camera.far = 40.0
	add_child(camera)
	camera.look_at(Vector3(0, 0.05, 0), Vector3.UP)
	camera.current = true

	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.72, 0.72, 0.92)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.8, 0.98)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	key_light = DirectionalLight3D.new()
	key_light.light_color = Color(1.0, 0.98, 0.95)
	key_light.light_energy = 1.1
	key_light.shadow_enabled = false
	add_child(key_light)
	key_light.look_at_from_position(Vector3(0.5, 1.0, 0.7), Vector3.ZERO, Vector3.UP)

	fill_light = DirectionalLight3D.new()
	fill_light.light_color = Color(0.82, 0.8, 1.0)
	fill_light.light_energy = 0.35
	add_child(fill_light)
	fill_light.look_at_from_position(Vector3(-0.6, -0.4, 0.6), Vector3.ZERO, Vector3.UP)

	rim_light = DirectionalLight3D.new()
	rim_light.light_color = Color(0.93, 0.9, 1.0)
	rim_light.light_energy = 0.6
	add_child(rim_light)
	rim_light.look_at_from_position(Vector3(-0.3, 0.4, -1.0), Vector3.ZERO, Vector3.UP)


func _build_tank() -> void:
	# Backdrop: huge quad behind the tank; its shader colours by screen position.
	var bg := MeshInstance3D.new()
	bg.mesh = make_quad(Vector2(80, 80))
	bg_mat = ShaderMaterial.new()
	bg_mat.shader = BG_SHADER
	bg.material_override = bg_mat
	bg.position = Vector3(0, 0, BACK_Z)
	add_child(bg)

	# Water surface, seen from below.
	water_mesh = MeshInstance3D.new()
	water_mat = ShaderMaterial.new()
	water_mat.shader = WATER_SHADER
	water_mesh.material_override = water_mat
	water_mesh.position = Vector3(0, SURF_Y, (BACK_Z + 1.2) * 0.5)
	add_child(water_mesh)

	# Vertical glass edges.
	var gm := ShaderMaterial.new()
	gm.shader = GLASS_SHADER
	for i in 2:
		var g := MeshInstance3D.new()
		g.mesh = make_quad(Vector2(0.28, 9.0))
		g.material_override = gm
		add_child(g)
		if i == 0:
			glass_l = g
		else:
			glass_r = g


func _update_layout() -> void:
	var vs := get_viewport().get_visible_rect().size
	var aspect := vs.x / maxf(vs.y, 1.0)
	var dist := camera.position.z
	var half_h := dist * tan(deg_to_rad(camera.fov) * 0.5)
	if camera.keep_aspect == Camera3D.KEEP_WIDTH:
		half_h /= aspect
	half_w = half_h * aspect
	x_lim = clampf(half_w - 0.7, 0.5, 3.2)
	var back_hw := (dist - BACK_Z + 0.3) * half_w / dist
	glass_l.position = Vector3(-back_hw * 0.93, 0, BACK_Z + 0.3)
	glass_r.position = Vector3(back_hw * 0.93, 0, BACK_Z + 0.3)
	water_mesh.mesh = make_plane(Vector2(back_hw * 2.2, 2.8), 140, 50)
	if motes:
		motes.emission_box_extents = Vector3(x_lim + 0.3, (SURF_Y - Y_MIN) * 0.5, 0.9)


func _build_petals() -> void:
	petal_mesh = make_quad(Vector2(0.13, 0.13))
	flower_mesh = make_quad(Vector2(0.36, 0.36))
	petal_mat = ShaderMaterial.new()
	petal_mat.shader = PETAL_SHADER
	petal_mat.set_shader_parameter("kind", 0.0)
	flower_mat = ShaderMaterial.new()
	flower_mat.shader = PETAL_SHADER
	flower_mat.set_shader_parameter("kind", 1.0)
	for i in 26:
		_spawn_petal(0, false, true)
	for i in 5:
		_spawn_petal(1, false, true)
	for i in 6:
		_spawn_petal(1, true, true)


func _spawn_petal(kind: int, floating: bool, anywhere: bool) -> void:
	var p := Petal.new()
	p.kind = kind
	p.floating = floating
	p.node = MeshInstance3D.new()
	p.node.mesh = flower_mesh if kind == 1 else petal_mesh
	p.node.material_override = flower_mat if kind == 1 else petal_mat
	p.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var s := randf_range(0.8, 1.25)
	p.node.scale = Vector3.ONE * s
	add_child(p.node)
	p.ph = randf() * 10.0
	p.spin_axis = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized()
	p.spin = randf_range(-1.2, 1.2) if kind == 0 else randf_range(-0.3, 0.3)
	_reset_petal(p, anywhere)
	petals.append(p)


func _reset_petal(p: Petal, anywhere: bool) -> void:
	var x := randf_range(-x_lim - 0.4, x_lim + 0.4)
	var z := randf_range(Z_MIN, Z_MAX + 0.3)
	if p.floating:
		p.node.position = Vector3(x, SURF_Y - 0.03, randf_range(-0.6, 0.9))
		p.node.basis = Basis(Vector3.RIGHT, -PI * 0.42) * Basis(Vector3.FORWARD, randf() * TAU)
		p.vel = Vector3(randf_range(-0.04, 0.04), 0, 0)
	else:
		var y := randf_range(Y_MIN - 0.3, SURF_Y - 0.1) if anywhere else SURF_Y - 0.05
		p.node.position = Vector3(x, y, z)
		p.node.basis = Basis(p.spin_axis, randf() * TAU)
		p.vel = Vector3(0, -randf_range(0.05, 0.11) * (0.6 if p.kind == 1 else 1.0), 0)


func _build_motes() -> void:
	motes = CPUParticles3D.new()
	motes.amount = 60
	motes.lifetime = 9.0
	motes.preprocess = 9.0
	motes.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	motes.emission_box_extents = Vector3(1.5, 2.2, 0.9)
	motes.position = Vector3(0, (SURF_Y + Y_MIN) * 0.5, -0.2)
	motes.direction = Vector3(0, 1, 0)
	motes.spread = 40.0
	motes.initial_velocity_min = 0.01
	motes.initial_velocity_max = 0.05
	motes.gravity = Vector3(0, 0.004, 0)
	motes.scale_amount_min = 0.4
	motes.scale_amount_max = 1.2
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0))
	grad.set_color(1, Color(1, 1, 1, 0))
	grad.add_point(0.3, Color(1, 1, 1, 0.8))
	grad.add_point(0.7, Color(1, 1, 1, 0.6))
	motes.color_ramp = grad
	var qm := make_quad(Vector2(0.025, 0.025))
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.vertex_color_use_as_albedo = true
	mm.albedo_texture = _make_dot_texture()
	qm.surface_set_material(0, mm)
	motes.mesh = qm
	add_child(motes)


func _make_dot_texture() -> ImageTexture:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			var d := Vector2(x - 15.5, y - 15.5).length() / 15.5
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * a))
	return ImageTexture.create_from_image(img)


# ------------------------------------------------------------------ fish API

func add_fish() -> void:
	if fish.size() >= MAX_FISH:
		return
	var f := Node3D.new()
	f.set_script(FishScript)
	add_child(f)
	var v: int = VARIANT_ORDER[fish.size() % VARIANT_ORDER.size()]
	var s := randf_range(0.82, 0.95)
	if v == 1:
		s *= 0.95
	f.setup(v, s, random_point(0.2))
	fish.append(f)
	_refresh_ui()


func remove_fish() -> void:
	if fish.size() <= 1:
		return
	var f = fish.pop_back()
	f.queue_free()
	_refresh_ui()


func inside(p: Vector3, margin: float) -> bool:
	return absf(p.x) < x_lim - margin and p.y > Y_MIN + margin and p.y < SURF_Y - FISH_TOP - margin \
		and p.z > Z_MIN + margin and p.z < Z_MAX - margin


func clamp_inside(p: Vector3, margin: float) -> Vector3:
	return Vector3(clampf(p.x, -x_lim + margin, x_lim - margin),
		clampf(p.y, Y_MIN + margin, SURF_Y - FISH_TOP - margin),
		clampf(p.z, Z_MIN + margin, Z_MAX - margin))


func tank_center() -> Vector3:
	return Vector3(0, (Y_MIN + SURF_Y - FISH_TOP) * 0.5, (Z_MIN + Z_MAX) * 0.5)


func random_point(margin: float) -> Vector3:
	return Vector3(randf_range(-x_lim + margin, x_lim - margin),
		randf_range(Y_MIN + margin, SURF_Y - FISH_TOP - margin),
		randf_range(Z_MIN + margin, Z_MAX - margin))


func nearest_food(p: Vector3):
	var best = null
	var bd := 1e9
	for f in food:
		if f.dead:
			continue
		var d: float = f.node.position.distance_to(p)
		if d < bd:
			bd = d
			best = f
	return best


func eat_food(f, by_fish) -> void:
	if f.dead:
		return
	f.dead = true
	f.node.queue_free()
	var m: Vector3 = by_fish.mouth_position()
	for i in 2:
		_spawn_bubble(m + Vector3(randf_range(-0.03, 0.03), 0.02 * i, 0), randf_range(0.012, 0.02))


# ------------------------------------------------------------------ input

func screen_to_world(sp: Vector2, plane_z: float = 0.0) -> Vector3:
	var o := camera.project_ray_origin(sp)
	var d := camera.project_ray_normal(sp)
	if absf(d.z) < 0.0001:
		return Vector3(o.x, o.y, plane_z)
	var t := (plane_z - o.z) / d.z
	return o + d * t


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			is_down = true
			dragging = false
			press_pos = e.position
			if settings_panel.visible:
				settings_panel.visible = false
		else:
			is_down = false
			if not dragging:
				if now - last_tap_time < 0.35 and e.position.distance_to(last_tap_pos) < 90.0:
					drop_food(e.position)
					last_tap_time = -10.0
				else:
					tap(e.position)
					last_tap_time = now
					last_tap_pos = e.position
			dragging = false
	elif e is InputEventMouseMotion and is_down:
		if not dragging and e.position.distance_to(press_pos) > 24.0:
			dragging = true
		if dragging:
			drag_at(e.position, e.relative)


func tap(sp: Vector2) -> void:
	var p := clamp_inside(screen_to_world(sp, 0.0), 0.0)
	for f in fish:
		var off := Vector3(randf_range(-0.25, 0.25), randf_range(-0.15, 0.15), randf_range(-0.2, 0.2))
		f.go_to_finger(clamp_inside(p + off, 0.0))
	_spawn_ring(screen_to_world(sp, 0.6), 0.5)


func drop_food(sp: Vector2) -> void:
	var p := screen_to_world(sp, 0.0)
	var x := clampf(p.x, -x_lim + 0.1, x_lim - 0.1)
	for i in 7:
		var pel := Pellet.new()
		pel.node = MeshInstance3D.new()
		pel.node.mesh = food_mesh
		pel.node.material_override = food_mat
		pel.node.position = Vector3(x + randf_range(-0.2, 0.2), SURF_Y - 0.08 - randf() * 0.1, clampf(p.z + randf_range(-0.25, 0.25), Z_MIN, Z_MAX))
		pel.node.scale = Vector3.ONE * randf_range(0.8, 1.2)
		pel.vel = randf_range(0.12, 0.22)
		pel.ph = randf() * 10.0
		add_child(pel.node)
		food.append(pel)
	add_ripple(x, 0.0, 0.03)
	_spawn_ring(screen_to_world(sp, 0.6), 0.7)


func drag_at(sp: Vector2, rel: Vector2) -> void:
	if drag_emit_t > 0.0:
		return
	drag_emit_t = 0.09
	var w := screen_to_world(sp, 0.0)
	add_ripple(w.x, w.z * 0.5, 0.014)
	_spawn_ring(screen_to_world(sp, 0.6), 0.6)
	var push := Vector3(rel.x, -rel.y, 0).normalized() * 0.25
	for p in petals:
		if p.floating:
			continue
		var d: float = p.node.position.distance_to(w)
		if d < 0.6:
			p.vel += (push + (p.node.position - w).normalized() * 0.15) * (1.0 - d / 0.6)
			p.spin += randf_range(-1.5, 1.5)


func add_ripple(x: float, z: float, strength: float) -> void:
	ripples[ripple_i] = Vector4(x, z, now, strength)
	ripple_i = (ripple_i + 1) % ripples.size()


func _spawn_ring(p: Vector3, size_v: float) -> void:
	var r := Ring.new()
	r.node = MeshInstance3D.new()
	r.node.mesh = make_quad(Vector2(size_v, size_v))
	r.mat = ShaderMaterial.new()
	r.mat.shader = RING_SHADER
	r.node.material_override = r.mat
	r.node.position = p
	add_child(r.node)
	rings.append(r)


func _spawn_bubble(p: Vector3, radius: float) -> void:
	var b := Bubble.new()
	b.node = MeshInstance3D.new()
	b.node.mesh = bubble_mesh
	b.node.material_override = bubble_mat
	b.node.position = p
	b.node.scale = Vector3.ONE * radius
	b.r = radius
	b.vel = randf_range(0.35, 0.6)
	b.ph = randf() * 10.0
	add_child(b.node)
	bubbles.append(b)


# ------------------------------------------------------------------ update

func _process(dt: float) -> void:
	dt = minf(dt, 0.05)
	now += dt
	drag_emit_t -= dt

	for f in fish:
		f.step(dt, self)

	# Food sinks with a lazy wobble, then rests and fades.
	for pel in food:
		if pel.dead:
			continue
		pel.ph += dt
		pel.life -= dt
		var pos: Vector3 = pel.node.position
		if pos.y > Y_MIN - 0.35:
			pos.y -= pel.vel * dt
			pos.x += sin(pel.ph * 2.0) * 0.04 * dt
		pel.node.position = pos
		if pel.life < 2.0:
			pel.node.scale = Vector3.ONE * maxf(pel.life / 2.0, 0.01)
		if pel.life <= 0.0:
			pel.dead = true
			pel.node.queue_free()
	food = food.filter(func(p): return not p.dead)

	# Bubbles rise from the floor in small strings and pop at the surface.
	bubble_t -= dt
	if bubble_t <= 0.0:
		bubble_t = randf_range(0.7, 2.2)
		var base := Vector3(randf_range(-x_lim, x_lim), Y_MIN - 0.4, randf_range(Z_MIN, Z_MAX))
		var n := 3 if randf() < 0.4 else 1
		for i in n:
			_spawn_bubble(base + Vector3(randf_range(-0.03, 0.03), -i * 0.09, 0), randf_range(0.015, 0.04))
	var keep := []
	for b in bubbles:
		b.ph += dt
		var bp: Vector3 = b.node.position
		bp.y += b.vel * dt
		bp.x += sin(b.ph * 5.0) * 0.06 * dt
		b.node.position = bp
		if bp.y > SURF_Y - b.r:
			add_ripple(bp.x, bp.z, 0.006)
			b.node.queue_free()
		else:
			keep.append(b)
	bubbles = keep

	# Petals and flowers.
	if petals_on:
		for p in petals:
			p.ph += dt
			var pp: Vector3 = p.node.position
			if p.floating:
				p.vel.x += sin(p.ph * 0.3) * 0.01 * dt
				p.vel *= pow(0.6, dt)
				pp.x += p.vel.x * dt
				pp.y = SURF_Y - 0.03 + sin(p.ph * 1.3 + pp.x * 2.0) * 0.012
				if absf(pp.x) > x_lim + 0.6:
					pp.x = -signf(pp.x) * (x_lim + 0.5)
				p.node.position = pp
				p.node.rotate_object_local(Vector3.UP, p.spin * 0.2 * dt)
			else:
				var fall := -0.08 if p.kind == 0 else -0.05
				p.vel.y = lerpf(p.vel.y, fall, dt * 0.5)
				p.vel.x = lerpf(p.vel.x, 0.0, dt * 0.8)
				p.vel.z = lerpf(p.vel.z, 0.0, dt * 0.8)
				pp += p.vel * dt
				pp.x += sin(p.ph * 0.9) * 0.05 * dt
				p.node.position = pp
				p.spin = lerpf(p.spin, signf(p.spin) * 0.8, dt * 0.3)
				p.node.rotate(p.spin_axis, p.spin * dt)
				# Fish nudge petals aside.
				for f in fish:
					var d: Vector3 = pp - f.position
					if d.length() < 0.35 * f.size:
						p.vel += d.normalized() * 0.4 * dt
				if pp.y < Y_MIN - 0.7:
					_reset_petal(p, false)

	# Touch rings.
	var rk := []
	for r in rings:
		r.t += dt
		var k: float = r.t / r.dur
		if k >= 1.0:
			r.node.queue_free()
		else:
			r.mat.set_shader_parameter("progress", k)
			rk.append(r)
	rings = rk

	water_mat.set_shader_parameter("now", now)
	water_mat.set_shader_parameter("ripples", ripples)

	if hint_label and now > 7.0 and hint_label.modulate.a > 0.0:
		hint_label.modulate.a = maxf(0.0, hint_label.modulate.a - dt * 0.5)


# ------------------------------------------------------------------ settings

func apply_water(i: int) -> void:
	water_idx = clampi(i, 0, WATER_PRESETS.size() - 1)
	var w: Dictionary = WATER_PRESETS[water_idx]
	bg_mat.set_shader_parameter("top_color", w.top)
	bg_mat.set_shader_parameter("bottom_color", w.bottom)
	var night: bool = w.name == "Night"
	bg_mat.set_shader_parameter("shaft_strength", 0.06 if night else 0.12)
	bg_mat.set_shader_parameter("light_color", Color(0.7, 0.75, 1.0) if night else Color.WHITE)
	water_mat.set_shader_parameter("water_color", w.water)
	water_mat.set_shader_parameter("highlight_color", Color(0.75, 0.8, 1.0) if night else Color.WHITE)
	env.background_color = w.bottom
	env.ambient_light_color = w.ambient
	key_light.light_energy = 1.1 * w.light
	rim_light.light_energy = 0.6 * w.light
	for k in swatches.size():
		_style_swatch(swatches[k], k)
	_save_settings()


func set_petals(on: bool) -> void:
	petals_on = on
	for p in petals:
		p.node.visible = on
	if petal_toggle and petal_toggle.button_pressed != on:
		petal_toggle.set_pressed_no_signal(on)
	_update_petal_toggle()
	_save_settings()


func _load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		water_idx = int(cf.get_value("tank", "water", 0))
		petals_on = bool(cf.get_value("tank", "petals", true))
		start_fish = clampi(int(cf.get_value("tank", "fish", 3)), 1, MAX_FISH)


func _save_settings() -> void:
	if not is_inside_tree():
		return
	var cf := ConfigFile.new()
	cf.set_value("tank", "water", water_idx)
	cf.set_value("tank", "petals", petals_on)
	cf.set_value("tank", "fish", fish.size())
	cf.save(SETTINGS_PATH)


# ------------------------------------------------------------------ UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	ui_root = Control.new()
	ui_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var theme := Theme.new()
	theme.default_font_size = 40
	ui_root.theme = theme
	layer.add_child(ui_root)

	var ink := Color(0.3, 0.28, 0.46)

	var gear := GearButton.new()
	gear.flat = true
	gear.focus_mode = Control.FOCUS_NONE
	gear.custom_minimum_size = Vector2(132, 132)
	gear.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	gear.position = Vector2(-170, 70)
	gear.size = Vector2(132, 132)
	var gsb := StyleBoxFlat.new()
	gsb.bg_color = Color(1, 1, 1, 0.55)
	gsb.set_corner_radius_all(66)
	for st in ["normal", "hover", "pressed", "focus"]:
		gear.add_theme_stylebox_override(st, gsb)
	gear.pressed.connect(func(): settings_panel.visible = not settings_panel.visible)
	ui_root.add_child(gear)

	settings_panel = PanelContainer.new()
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(1, 1, 1, 0.86)
	psb.set_corner_radius_all(40)
	psb.set_content_margin_all(44)
	psb.shadow_color = Color(0.2, 0.2, 0.4, 0.18)
	psb.shadow_size = 24
	settings_panel.add_theme_stylebox_override("panel", psb)
	settings_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	settings_panel.position = Vector2(-700, 230)
	settings_panel.custom_minimum_size = Vector2(640, 0)
	settings_panel.visible = false
	ui_root.add_child(settings_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 28)
	settings_panel.add_child(vb)

	var title := Label.new()
	title.text = "Settings"
	title.add_theme_font_size_override("font_size", 52)
	title.add_theme_color_override("font_color", ink)
	vb.add_child(title)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	vb.add_child(row)
	var minus := _pill_button("-", ink)
	minus.pressed.connect(func():
		remove_fish()
		_save_settings())
	row.add_child(minus)
	fish_count_label = Label.new()
	fish_count_label.add_theme_color_override("font_color", ink)
	fish_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fish_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(fish_count_label)
	var plus := _pill_button("+", ink)
	plus.pressed.connect(func():
		add_fish()
		_save_settings())
	row.add_child(plus)

	var wl := Label.new()
	wl.text = "Water colour"
	wl.add_theme_color_override("font_color", ink)
	vb.add_child(wl)
	var sw_row := HBoxContainer.new()
	sw_row.add_theme_constant_override("separation", 18)
	vb.add_child(sw_row)
	swatches.clear()
	for i in WATER_PRESETS.size():
		var b := Button.new()
		b.custom_minimum_size = Vector2(96, 96)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = WATER_PRESETS[i].name
		var idx := i
		b.pressed.connect(func(): apply_water(idx))
		sw_row.add_child(b)
		swatches.append(b)
		_style_swatch(b, i)

	petal_toggle = _pill_button("", ink)
	petal_toggle.toggle_mode = true
	petal_toggle.button_pressed = petals_on
	petal_toggle.toggled.connect(func(on): set_petals(on))
	_update_petal_toggle()
	vb.add_child(petal_toggle)

	var close := _pill_button("Close", ink)
	close.pressed.connect(func(): settings_panel.visible = false)
	vb.add_child(close)

	hint_label = Label.new()
	hint_label.text = "Tap to call  ·  Double-tap to feed  ·  Drag to ripple"
	hint_label.add_theme_font_size_override("font_size", 34)
	hint_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	hint_label.add_theme_color_override("font_shadow_color", Color(0.3, 0.3, 0.5, 0.35))
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	hint_label.offset_top = -170
	hint_label.offset_bottom = -110
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_root.add_child(hint_label)
	_refresh_ui()


func _pill_button(text: String, ink: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(110, 90)
	var n := StyleBoxFlat.new()
	n.bg_color = Color(0.86, 0.85, 0.97)
	n.set_corner_radius_all(45)
	n.set_content_margin_all(16)
	var h := n.duplicate()
	h.bg_color = Color(0.8, 0.79, 0.95)
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", h)
	b.add_theme_color_override("font_color", ink)
	b.add_theme_color_override("font_hover_color", ink)
	b.add_theme_color_override("font_pressed_color", ink)
	return b


func _style_swatch(b: Button, i: int) -> void:
	var w: Dictionary = WATER_PRESETS[i]
	var sb := StyleBoxFlat.new()
	sb.bg_color = (w.top as Color).lerp(w.bottom, 0.5)
	sb.set_corner_radius_all(48)
	if i == water_idx:
		sb.set_border_width_all(7)
		sb.border_color = Color(0.3, 0.28, 0.46)
	else:
		sb.set_border_width_all(2)
		sb.border_color = Color(1, 1, 1, 0.9)
	for st in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(st, sb)


func _refresh_ui() -> void:
	if fish_count_label:
		fish_count_label.text = "%d fish" % fish.size()


func _update_petal_toggle() -> void:
	if petal_toggle:
		petal_toggle.text = "Sakura petals: On" if petals_on else "Sakura petals: Off"


## Plain ArrayMesh generators. The scene avoids PrimitiveMesh on purpose: in
## Godot 4.3's headless dummy renderer they log "mesh_get_surface_count: m is
## null" each run, and baking our own is just as cheap.
static func _grid_mesh(nx: int, ny: int, f: Callable, flip := false) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in ny + 1:
		for i in nx + 1:
			var r: Array = f.call(float(i) / nx, float(j) / ny)
			v.append(r[0])
			n.append(r[1])
			uv.append(Vector2(float(i) / nx, float(j) / ny))
	for j in ny:
		for i in nx:
			var a := j * (nx + 1) + i
			var b := a + nx + 1
			if flip:
				idx.append_array([a, a + 1, b, b, a + 1, b + 1])
			else:
				idx.append_array([a, b, a + 1, b, b + 1, a + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## Quad in the XY plane facing +Z, UV (0,0) at top-left.
static func make_quad(size_v: Vector2) -> ArrayMesh:
	var qf := func(u: float, w: float) -> Array:
		return [Vector3((u - 0.5) * size_v.x, (0.5 - w) * size_v.y, 0.0), Vector3.BACK]
	return _grid_mesh(1, 1, qf, true)


## Horizontal plane (XZ) with subdivisions, normal +Y.
static func make_plane(size_v: Vector2, nx: int, nz: int) -> ArrayMesh:
	var pf := func(u: float, w: float) -> Array:
		return [Vector3((u - 0.5) * size_v.x, 0.0, (w - 0.5) * size_v.y), Vector3.UP]
	return _grid_mesh(nx, nz, pf, true)


static func make_sphere(radius: float, seg: int, rings: int) -> ArrayMesh:
	var sf := func(u: float, w: float) -> Array:
		var th := w * PI
		var ph := u * TAU
		var d := Vector3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
		return [d * radius, d]
	return _grid_mesh(seg, rings, sf, false)


func _exit_tree() -> void:
	# Detach meshes before teardown so instances never outlive their mesh RIDs
	# (keeps Godot 4.3's headless dummy renderer from logging null-mesh errors on quit).
	for n in find_children("*", "MeshInstance3D", true, false):
		n.mesh = null
