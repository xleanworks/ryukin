extends Node3D
## RYUKIN aquarium: builds the whole scene in code.
##
## Touch / mouse:
##   tap         -> a splash: fish right next to it startle and dart away, the
##                  others are curious and swim over
##   double tap  -> drop food: it floats, then sinks with a wobble; fish gulp it
##   drag        -> anywhere on screen: stirs the water volume itself (a
##                  screen-space fluid sim); the view warps like a swirled gel,
##                  fish, fins, petals, food, bubbles and motes are carried by
##                  it. Near the top it also ripples the surface.
##   tap a fish  -> it flinches, flicks its tail, sparkles and turns to look;
##                  repeated gentle touches make it familiar: it comes back
##   press + hold -> fish gather, follow the finger and nibble at it
## Gear (top right) -> add/remove fish, water colour, sakura petals, sound,
##                     music, volume, haptics.
##
## Sound: scripts/sound.gd (ambient water bed, gentle music, event sounds),
## started on the first touch because web audio needs a user gesture.
##
## The water is a GPU heightfield sim (scripts/water_sim.gd). Its decoded
## texture drives the surface mesh and optics, caustics on the fish and the
## back wall, light shafts and floating petals.
## The volume is a second, screen-space GPU sim (scripts/fluid_sim.gd): stable
## fluids (velocity + dye) that touches and fish stir. A full-screen pass
## (shaders/fluid_post.gdshader) refracts the finished frame through it, and a
## coarse CPU mirror of it (scripts/cpu_fluid.gd, plus a slow curl-noise current) moves everything
## that drifts.

const FishScript := preload("res://scripts/fish.gd")
const WaterSim := preload("res://scripts/water_sim.gd")
const FluidSim := preload("res://scripts/fluid_sim.gd")
const SoundScript := preload("res://scripts/sound.gd")
const POST_SHADER := preload("res://shaders/fluid_post.gdshader")
const BG_SHADER := preload("res://shaders/background.gdshader")
const WATER_SHADER := preload("res://shaders/water_surface.gdshader")
const PETAL_SHADER := preload("res://shaders/petal.gdshader")
const BUBBLE_SHADER := preload("res://shaders/bubble.gdshader")
const RING_SHADER := preload("res://shaders/ring.gdshader")
const GLASS_SHADER := preload("res://shaders/glass.gdshader")
const MOTE_SHADER := preload("res://shaders/mote.gdshader")
const RAYS_SHADER := preload("res://shaders/godrays.gdshader")

const SURF_Y := 2.45
const Z_MIN := -0.75
const Z_MAX := 0.4
const Y_MIN := -2.05
const BACK_Z := -1.6
const FRONT_Z := 1.2
const FISH_TOP := 0.95  # keep fish centres this far below the surface
const MAX_FISH := 8
const SETTINGS_PATH := "user://settings.cfg"
const SOUND_SETTINGS_REV := 2
const RIPPLE_SPEED := 0.7  # world units / s, measured from the sim
const N_MOTES := 110
## How strongly things are carried by the touchable fluid (world velocity / fluid velocity).
const FLUID_CARRY := 1.0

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
	var delay := 0.0      # staggered drop
	var air := true       # still falling toward the surface
	var vy := 0.0
	var bounces := 0
	var base_s := 1.0
	var squash := 0.0
	var landed := false   # resting on the floor
	var hop_t := 0.0
	var vel := 0.0
	var life := 18.0
	var ph := 0.0
	var float_t := 1.5
	var drift := Vector3.ZERO
	var dead := false


class Bubble:
	var node: MeshInstance3D
	var vel := 0.0
	var ph := 0.0
	var r := 0.03
	var y0 := 0.0


class Petal:
	var node: MeshInstance3D
	var vel := Vector3.ZERO
	var spin_axis := Vector3.UP
	var spin := 0.0
	var ph := 0.0
	var floating := false
	var float_t := 0.0
	var forever := false
	var kind := 0
	var lite_hidden := false  # skipped on Low quality


class Ring:
	var node: MeshInstance3D
	var mat: ShaderMaterial
	var t := 0.0
	var dur := 0.9


## Touch feedback drawn in screen space: a soft ring under the finger, a glow
## while holding, and rings that spread from taps.
## One finger stirring the water (index 0 = mouse / first touch).
class Stroke:
	const RELEASE := 0.55
	var pos := Vector2.ZERO
	var last := Vector2.ZERO
	var vel := Vector2.ZERO
	var down := true
	var release_t := 0.0
	var emit_t := 0.0


class TouchFx:
	extends Control

	var down := false
	var pos := Vector2.ZERO
	var press_a := 0.0
	var hold := false
	var glow := 0.0
	var t := 0.0
	var rings: Array = []  # [pos, age, dur, radius, alpha]

	func ring(p: Vector2, radius: float, alpha := 0.8, dur := 0.7) -> void:
		rings.append([p, 0.0, dur, radius, alpha])
		if rings.size() > 10:
			rings.pop_front()

	func _process(dt: float) -> void:
		t += dt
		press_a = move_toward(press_a, 1.0 if down else 0.0, dt * (10.0 if down else 4.0))
		glow = move_toward(glow, 1.0 if (hold and down) else 0.0, dt * (2.5 if hold and down else 3.0))
		for r in rings:
			r[1] += dt
		rings = rings.filter(func(r): return r[1] < r[2])
		if press_a > 0.0 or glow > 0.0 or not rings.is_empty() or visible_last:
			queue_redraw()
		visible_last = press_a > 0.0 or glow > 0.0 or not rings.is_empty()

	var visible_last := false

	func _draw() -> void:
		if glow > 0.003:
			# Soft pool of light under the finger (stacked discs = radial falloff).
			var g := glow * (0.85 + 0.15 * sin(t * 3.0))
			for i in 7:
				var k := 1.0 - float(i) / 7.0
				draw_circle(pos, 160.0 * k, Color(1.0, 0.98, 0.92, 0.06 * g))
			draw_arc(pos, 92.0 + 6.0 * sin(t * 2.4), 0.0, TAU, 64, Color(1, 1, 1, 0.45 * g), 3.0, true)
			draw_arc(pos, 128.0 + 8.0 * sin(t * 2.4 + 1.2), 0.0, TAU, 64, Color(1, 1, 1, 0.18 * g), 2.0, true)
		if press_a > 0.003:
			draw_arc(pos, 54.0 - 8.0 * press_a, 0.0, TAU, 48, Color(1, 1, 1, 0.5 * press_a), 3.5, true)
			draw_circle(pos, 30.0 * press_a, Color(1, 1, 1, 0.10 * press_a))
		for r in rings:
			var k: float = r[1] / r[2]
			var e := 1.0 - pow(1.0 - k, 3.0)
			var rad: float = lerpf(24.0, r[3], e)
			var a: float = r[4] * (1.0 - k) * (1.0 - k)
			draw_arc(r[0], rad, 0.0, TAU, 64, Color(1, 1, 1, a), lerpf(6.0, 1.5, k), true)
			draw_arc(r[0], rad * 0.72, 0.0, TAU, 48, Color(1, 1, 1, a * 0.4), 2.0, true)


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
var sim: Node
var bg_mat: ShaderMaterial
var water_mat: ShaderMaterial
var water_mesh: MeshInstance3D
var glass_mat: ShaderMaterial
var glass_l: MeshInstance3D
var glass_r: MeshInstance3D
var rays: MeshInstance3D
var rays_mat: ShaderMaterial
var motes: MultiMeshInstance3D
var mote_mat: ShaderMaterial
var mote_pos := PackedVector3Array()
var mote_ph := PackedFloat32Array()
var petal_mesh: Mesh
var flower_mesh: Mesh
var petal_mat: ShaderMaterial
var flower_mat: ShaderMaterial
var petal_float_mat: ShaderMaterial
var flower_float_mat: ShaderMaterial
var food_mesh: Mesh
var food_mat: StandardMaterial3D
var bubble_mesh: Mesh
var bubble_mat: ShaderMaterial
var snd: Node
var surf_y := SURF_Y
var touch_fx: TouchFx

var now := 0.0
var half_w := 1.5
var x_lim := 1.0
var glass_x := 1.9
var bubble_t := 1.0
var stream_t := 0.0
var streams: Array[Vector3] = []
## Expanding surface rings mirrored on the CPU so things floating on the water
## get pushed outward: (x, z, start time, strength).
var ripple_events: Array[Vector4] = []
var fluid: Node
var post_rect: ColorRect
var post_mat: ShaderMaterial
var post_idle_t := 0.0
var pulses: Array[Vector4] = []
## Drag motion gathered between frames, injected into the fluid once per frame.
var strokes := {}  # finger index -> Stroke
var fish_prev_sp: Dictionary = {}
var water_wired: Array[ShaderMaterial] = []
var water_uniforms := {"surf_y": SURF_Y}

# input state
var is_down := false
var dragging := false
var press_pos := Vector2.ZERO
var last_tap_time := -10.0
var last_tap_pos := Vector2.ZERO
var curious_t := 0.0
var press_t := 0.0        # time of the last press
var finger_sp := Vector2.ZERO
var hold_t := 0.0
var holding := false
var hold_follow_t := 0.0
var nibble_buzz_t := 0.0

# settings
var water_idx := 0
var petals_on := true
var start_fish := 3
var sound_on := true
var music_on := true
var volume := 0.8
var haptics_on := true
var fed_once := false

# UI
var ui_root: Control
var settings_panel: PanelContainer
var fish_count_label: Label
var swatches: Array = []
var petal_toggle: Button
var hint_label: Label
var feed_hint: Label
var settings_open := false
var audio_kicks := 0
var sound_cue: Label
# quality
const QUALITY_NAMES := ["Auto", "High", "Low"]
var quality_mode := 0          # 0 Auto, 1 High, 2 Low (saved)
var tier := 1                  # what runs now: 1 high, 0 low
var is_mobile := OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")
var auto_samples: Array[float] = []
var auto_checks := 0
var n_motes_live := N_MOTES
var mote_frame := 0
var quality_button: Button
var fps_toggle: Button
var fps_on := false
var fps_label: Label
var fps_t := 0.0
var fps_frames := 0
var fps_worst := 0.0
var touch_ids := {}            # screen-touch index -> position (multi-touch)
var last_three_t := -10.0
var settings_tween: Tween
var sound_toggle: Button
var music_toggle: Button
var haptics_toggle: Button
var volume_slider: HSlider


func _ready() -> void:
	randomize()
	_load_settings()
	# Phones get lighter fish meshes (the swim waves run per vertex).
	FishScript.detail = 0.68 if is_mobile else 1.0
	sim = WaterSim.new()
	add_child(sim)
	fluid = FluidSim.new()
	add_child(fluid)
	_build_environment()
	_build_tank()
	_build_petals()
	_build_motes()
	_build_sound()
	food_mesh = make_sphere(0.031, 12, 6)
	food_mat = StandardMaterial3D.new()
	food_mat.albedo_color = Color(1.0, 0.86, 0.62)
	food_mat.emission_enabled = true
	food_mat.emission = Color(1.0, 0.8, 0.55)
	food_mat.emission_energy_multiplier = 0.35
	food_mat.roughness = 0.6
	food_mat.render_priority = 1
	bubble_mesh = make_sphere(1.0, 16, 8)
	bubble_mat = ShaderMaterial.new()
	bubble_mat.shader = BUBBLE_SHADER

	_update_layout()
	get_viewport().size_changed.connect(_update_layout)

	for i in start_fish:
		add_fish()
	_build_post()
	_build_ui()
	apply_water(water_idx)
	set_petals(petals_on)
	_apply_tier(0 if quality_mode == 2 else 1)
	set_fps_overlay(fps_on)


## Hands the sim textures to a material that includes water_common.gdshaderinc.
func wire(m: ShaderMaterial) -> void:
	m.set_shader_parameter("water_tex", sim.texture())
	m.set_shader_parameter("caustic_tex", sim.pattern())
	for k in water_uniforms:
		m.set_shader_parameter(k, water_uniforms[k])
	water_wired.append(m)


## Sets a shared water uniform on every wired material (stands in for a global uniform).
func set_water_uniform(key: String, value) -> void:
	water_uniforms[key] = value
	for m in water_wired:
		m.set_shader_parameter(key, value)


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
	bg_mat.set_shader_parameter("back_z", BACK_Z)
	wire(bg_mat)
	bg.material_override = bg_mat
	bg.position = Vector3(0, 0, BACK_Z)
	add_child(bg)

	# Water surface, seen from below.
	water_mesh = MeshInstance3D.new()
	water_mat = ShaderMaterial.new()
	water_mat.shader = WATER_SHADER
	water_mat.set_shader_parameter("back_z", BACK_Z)
	wire(water_mat)
	water_mesh.material_override = water_mat
	water_mesh.position = Vector3(0, SURF_Y, (BACK_Z + FRONT_Z) * 0.5)
	water_mesh.extra_cull_margin = 0.3
	add_child(water_mesh)

	# Light shafts in front of the fish (very faint, additive).
	rays = MeshInstance3D.new()
	rays.mesh = make_quad(Vector2(8.0, 7.0))
	rays_mat = ShaderMaterial.new()
	rays_mat.shader = RAYS_SHADER
	wire(rays_mat)
	rays.material_override = rays_mat
	rays.position = Vector3(0, -0.6, 0.75)
	rays.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rays)

	# Vertical glass edges.
	glass_mat = ShaderMaterial.new()
	glass_mat.shader = GLASS_SHADER
	glass_mat.render_priority = 2
	for i in 2:
		var g := MeshInstance3D.new()
		g.mesh = make_quad(Vector2(0.28, 9.0))
		g.material_override = glass_mat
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
	glass_x = back_hw * 0.93
	glass_l.position = Vector3(-glass_x, 0, BACK_Z + 0.3)
	glass_r.position = Vector3(glass_x, 0, BACK_Z + 0.3)
	water_mesh.mesh = make_plane(Vector2(back_hw * 2.2, FRONT_Z - BACK_Z), 128, 48)
	water_mat.set_shader_parameter("glass_x", glass_x)
	sim.set_rect(Rect2(-glass_x, BACK_Z, glass_x * 2.0, FRONT_Z - BACK_Z))
	set_water_uniform("water_rect", sim.rect_uniform())
	fluid.screen_size = vs
	var bx := clampf(x_lim * 0.8, 0.4, 2.0)
	streams = [Vector3(-bx, Y_MIN - 0.5, -0.55), Vector3(bx * 0.75, Y_MIN - 0.5, -0.35)]


func _build_petals() -> void:
	petal_mesh = make_quad(Vector2(0.13, 0.13))
	flower_mesh = make_quad(Vector2(0.36, 0.36))
	petal_mat = _petal_material(0.0, false)
	flower_mat = _petal_material(1.0, false)
	petal_float_mat = _petal_material(0.0, true)
	flower_float_mat = _petal_material(1.0, true)
	for i in 26:
		_spawn_petal(0, false, true)
	for i in 5:
		_spawn_petal(1, false, true)
	for i in 6:
		_spawn_petal(1, true, true)
	# A few single petals start out floating too.
	for i in 5:
		_spawn_petal(0, true, true)


func _petal_material(kind: float, floating: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = PETAL_SHADER
	m.set_shader_parameter("kind", kind)
	m.set_shader_parameter("floating", 1.0 if floating else 0.0)
	if floating:
		m.render_priority = 1  # drawn after the water surface they sit in
	wire(m)
	return m


func _spawn_petal(kind: int, floating: bool, anywhere: bool) -> void:
	var p := Petal.new()
	p.kind = kind
	p.floating = floating
	p.forever = floating and kind == 1
	p.node = MeshInstance3D.new()
	p.node.mesh = flower_mesh if kind == 1 else petal_mesh
	p.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.node.extra_cull_margin = 0.2
	var s := randf_range(0.8, 1.25)
	p.node.scale = Vector3.ONE * s
	add_child(p.node)
	p.ph = randf() * 10.0
	p.spin_axis = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized()
	p.spin = randf_range(-1.2, 1.2) if kind == 0 else randf_range(-0.3, 0.3)
	_reset_petal(p, anywhere)
	petals.append(p)


func _set_petal_float(p: Petal, on: bool) -> void:
	p.floating = on
	if on:
		p.node.material_override = flower_float_mat if p.kind == 1 else petal_float_mat
	else:
		p.node.material_override = flower_mat if p.kind == 1 else petal_mat


func _reset_petal(p: Petal, anywhere: bool) -> void:
	var x := randf_range(-x_lim - 0.4, x_lim + 0.4)
	var z := randf_range(Z_MIN, Z_MAX + 0.3)
	if p.forever or (p.floating and anywhere) or not anywhere:
		# Lands on the surface (or starts there) and floats for a while.
		_set_petal_float(p, true)
		var fz := randf_range(-1.3, 0.9)
		p.node.position = Vector3(x, SURF_Y - 0.012, fz)
		p.node.basis = Basis(Vector3.UP, randf() * TAU) * Basis(Vector3.RIGHT, -PI * 0.5)
		p.vel = Vector3(randf_range(-0.04, 0.04), 0, randf_range(-0.02, 0.02))
		p.float_t = randf_range(5.0, 14.0)
		if not anywhere:
			sim.splash(x, fz, 0.05, -0.05 if p.kind == 0 else -0.09)
			add_ripple_event(x, fz, 0.4)
			if snd:
				snd.play("tick", screen_of(p.node.position), 0.0, randf_range(0.85, 1.2))
	else:
		_set_petal_float(p, false)
		var y := randf_range(Y_MIN - 0.3, SURF_Y - 0.1)
		p.node.position = Vector3(x, y, z)
		p.node.basis = Basis(p.spin_axis, randf() * TAU)
		p.vel = Vector3(0, -randf_range(0.05, 0.11) * (0.6 if p.kind == 1 else 1.0), 0)


func _build_motes() -> void:
	# Fine suspended particles: one MultiMesh, moved on the CPU by the flow field,
	# brightened in the shader where caustics and shafts cross them.
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.instance_count = N_MOTES
	mm.mesh = make_quad(Vector2(0.03, 0.03))
	motes = MultiMeshInstance3D.new()
	motes.multimesh = mm
	mote_mat = ShaderMaterial.new()
	mote_mat.shader = MOTE_SHADER
	wire(mote_mat)
	motes.material_override = mote_mat
	motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	motes.extra_cull_margin = 8.0
	add_child(motes)
	mote_pos.resize(N_MOTES)
	mote_ph.resize(N_MOTES)
	for i in N_MOTES:
		mote_pos[i] = Vector3(randf_range(-2.0, 2.0), randf_range(Y_MIN - 0.6, SURF_Y - 0.05), randf_range(-1.3, 0.9))
		mote_ph[i] = randf() * TAU
		mm.set_instance_custom_data(i, Color(randf(), randf_range(0.5, 1.4), 0, 0))


func _build_sound() -> void:
	snd = SoundScript.new()
	add_child(snd)
	snd.sound_on = sound_on
	snd.music_on = music_on
	snd.volume = volume
	snd.apply_settings()


## Old name kept for callers: a tap plip.
func play_plip(pitch: float) -> void:
	snd.play("plip", Vector2(-1, -1), -4.0, pitch)


## Screen position of a world point (for panning sounds and touch effects).
func screen_of(p: Vector3) -> Vector2:
	if camera.is_position_behind(p):
		return get_viewport().get_visible_rect().size * 0.5
	return camera.unproject_position(p)


## 0 near the surface .. 1 deep in the tank (sounds go through the underwater bus).
func depth_of(p: Vector3) -> float:
	return clampf((SURF_Y - 0.7 - p.y) / 2.6, 0.0, 1.0)


func sfx(kind: String, p: Vector3, gain_db := 0.0, pitch := 1.0) -> void:
	snd.play(kind, screen_of(p), gain_db, pitch, depth_of(p))


## A light buzz (taps on a fish, feeding). No-op where unsupported (desktop, most web).
func haptic(ms: int, amp := 0.4) -> void:
	if not haptics_on:
		return
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web"):
		Input.vibrate_handheld(ms, amp)


# ------------------------------------------------------------------ flow field

## Slow curl-noise current (divergence free in the x-y plane, weak z part)
## plus the touchable fluid volume where it is stirred.
func flow_at(p: Vector3) -> Vector3:
	var t := now * 0.12
	# psi = sin(a x + t) cos(b y - t) + 0.6 sin(c x - d y + 1.3 t)
	var a := 0.9
	var b := 0.8
	var c := 1.7
	var d := 1.3
	var s1 := sin(a * p.x + t)
	var c1 := cos(a * p.x + t)
	var s2 := sin(b * p.y - t * 0.8)
	var c2 := cos(b * p.y - t * 0.8)
	var q := c * p.x - d * p.y + 1.3 * t
	var dpsi_dx := a * c1 * c2 + 0.6 * c * cos(q)
	var dpsi_dy := -b * s1 * s2 - 0.6 * d * cos(q)
	var v := Vector3(dpsi_dy, -dpsi_dx, 0.3 * sin(p.x * 0.7 + p.y * 0.5 + t * 1.7)) * 0.035
	return v + fluid_at(p) * FLUID_CARRY


## World units per screen pixel at the depth of p.
func _world_per_px(p: Vector3) -> float:
	var vs := get_viewport().get_visible_rect().size
	var dist := maxf(camera.position.z - p.z, 0.5)
	var half_h := dist * tan(deg_to_rad(camera.fov) * 0.5)
	return 2.0 * half_h / maxf(vs.y, 1.0)


## Fluid at world point p: xyz = world velocity, w = curl (1/s, world, +z = counter-clockwise).
func fluid_sample(p: Vector3) -> Vector4:
	if camera.is_position_behind(p):
		return Vector4.ZERO
	var vs := get_viewport().get_visible_rect().size
	var sp := camera.unproject_position(p)
	var f: Vector3 = fluid.sample(sp / vs)
	var k := _world_per_px(p)
	return Vector4(f.x * k, -f.y * k, 0.0, -f.z)


func fluid_at(p: Vector3) -> Vector3:
	var f := fluid_sample(p)
	return Vector3(f.x, f.y, f.z)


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
	wire(f.body_mat)
	wire(f.fin_mat)
	fish.append(f)
	_refresh_ui()


func remove_fish() -> void:
	if fish.size() <= 1:
		return
	var f = fish.pop_back()
	water_wired.erase(f.body_mat)
	water_wired.erase(f.fin_mat)
	f.queue_free()
	_refresh_ui()


## top_free lets a fish rise right to the surface (to gulp floating food).
func top_limit(top_free: bool, size_v: float = 1.0) -> float:
	return SURF_Y - 0.2 * size_v if top_free else SURF_Y - FISH_TOP


func inside(p: Vector3, margin: float, top_free := false) -> bool:
	return absf(p.x) < x_lim - margin and p.y > Y_MIN + margin and p.y < top_limit(top_free) - margin \
		and p.z > Z_MIN + margin and p.z < Z_MAX - margin


func clamp_inside(p: Vector3, margin: float, top_free := false, size_v := 1.0) -> Vector3:
	return Vector3(clampf(p.x, -x_lim + margin, x_lim - margin),
		clampf(p.y, Y_MIN + margin, top_limit(top_free, size_v) - margin),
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
	sfx("gulp", m, 0.0, 1.15 - 0.25 * (by_fish.size - 0.8) / 0.2)
	if m.y > SURF_Y - 0.4:
		# A gulp at the surface: the mouth sucks the water down, then it rebounds.
		sim.splash(m.x, m.z, 0.06, -0.3)
		add_ripple_event(m.x, m.z, 0.8)
		for i in 3:
			_spawn_bubble(m + Vector3(randf_range(-0.03, 0.03), -0.02 * i, 0), randf_range(0.01, 0.018))
	else:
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


## Web audio needs a user gesture: start the sound on the very first touch
## (including touches that land on the UI).
func _input(e: InputEvent) -> void:
	# Every finger is tracked; finger 0 also arrives as the emulated mouse
	# (taps, holds, double taps, UI). Extra fingers each stir the water.
	if e is InputEventScreenTouch:
		if e.pressed:
			touch_ids[e.index] = e.position
			if touch_ids.size() >= 3 and now - last_three_t > 0.6:
				last_three_t = now
				set_fps_overlay(not fps_on)
			if e.index > 0 and not settings_open:
				finger_down(e.index, e.position)
		else:
			touch_ids.erase(e.index)
			if e.index > 0:
				finger_up(e.index, e.position)
	elif e is InputEventScreenDrag:
		touch_ids[e.index] = e.position
		if e.index > 0 and not settings_open:
			finger_move(e.index, e.position, e.relative)
	if snd == null:
		return
	var is_press: bool = (e is InputEventMouseButton or e is InputEventScreenTouch or e is InputEventKey) and e.pressed
	var is_release: bool = (e is InputEventMouseButton or e is InputEventScreenTouch or e is InputEventKey) and not e.pressed
	if is_press and not snd.started:
		snd.start()
	elif is_release and audio_kicks < 3:
		# The browser unlocks audio on the release; make sure the beds run.
		audio_kicks += 1
		snd.start()
		if audio_kicks == 1:
			_hide_sound_cue()
			print(snd.debug_state())


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			press(e.position)
		else:
			release(e.position)
	elif e is InputEventMouseMotion and is_down:
		move(e.position, e.relative)


func press(sp: Vector2) -> void:
	is_down = true
	dragging = false
	holding = false
	hold_t = 0.0
	press_pos = sp
	finger_sp = sp
	press_t = now
	touch_fx.down = true
	touch_fx.pos = sp
	touch_fx.hold = false
	if settings_open:
		close_settings()


func release(sp: Vector2) -> void:
	is_down = false
	touch_fx.down = false
	touch_fx.hold = false
	if not dragging and not holding:
		if now - last_tap_time < 0.35 and sp.distance_to(last_tap_pos) < 90.0:
			drop_food(sp)
			last_tap_time = -10.0
		else:
			# Quick, sharp taps count as harder than slow presses.
			var strength := clampf(1.15 - (now - press_t) / 0.3, 0.35, 1.0)
			tap(sp, strength)
			last_tap_time = now
			last_tap_pos = sp
	dragging = false
	holding = false


func move(sp: Vector2, rel: Vector2) -> void:
	finger_sp = sp
	touch_fx.pos = sp
	if not dragging and sp.distance_to(press_pos) > 24.0:
		dragging = true
	if dragging:
		drag_at(sp, rel)


## The fish under a screen point, if any (the closest one whose body covers it).
func fish_at(sp: Vector2):
	var best = null
	var bd := 1e9
	for f in fish:
		var c: Vector3 = f.position + f.heading() * 0.05 * f.size
		if camera.is_position_behind(c):
			continue
		var fsp := camera.unproject_position(c)
		var rad: float = 0.36 * f.size / _world_per_px(c) + 26.0
		var d := fsp.distance_to(sp)
		if d < rad and d < bd:
			bd = d
			best = f
	return best


## A sharp tap on the glass: a splash on the surface above the finger.
## Fish right next to it startle and dart away; the rest come to look.
## A tap right on a fish makes that one flinch, sparkle and turn to look.
func tap(sp: Vector2, strength := 1.0) -> void:
	var w := screen_to_world(sp, 0.0)
	var p := clamp_inside(w, 0.0)
	var vs := get_viewport().get_visible_rect().size
	var hit = fish_at(sp)
	# The water volume itself: a radial push, a pair of opposite vortices (a
	# little jet the projection cannot cancel, unlike a pure radial push) and a
	# strong lens bump so every tap clearly dents the view.
	var ang := randf_range(-0.6, 0.6) + PI * 0.5
	var dir := Vector2(cos(ang), sin(ang))
	var perp := Vector2(-dir.y, dir.x)
	var r := 95.0 + 35.0 * strength
	fluid.splat(sp, dir * 700.0 * strength, r, 1400.0 * strength, 0.0, 1.0 * strength)
	fluid.splat(sp + perp * r * 0.55, Vector2.ZERO, r * 0.7, 0.0, 1500.0 * strength, 0.25)
	fluid.splat(sp - perp * r * 0.55, Vector2.ZERO, r * 0.7, 0.0, -1500.0 * strength, 0.25)
	# ...and a clean radial pulse: a refraction ring racing outward.
	add_pulse(sp, lerpf(0.6, 1.0, strength))
	# The surface feels every tap, more the closer it is to the top.
	var top := surface_weight(w)
	splash_surface(w.x, 0.0, 0.07 + 0.03 * strength, -(0.35 + 0.35 * strength) * maxf(top, 0.35))
	var any_startle := false
	for f in fish:
		if f == hit:
			continue
		var d: float = f.position.distance_to(p)
		if d < 0.85 * f.size + 0.35:
			f.startle(p)
			any_startle = true
		else:
			var off := Vector3(randf_range(-0.25, 0.25), randf_range(-0.15, 0.15), randf_range(-0.2, 0.2))
			f.go_to_finger(clamp_inside(p + off, 0.0))
	var deep := clampf((sp.y / maxf(vs.y, 1.0) - 0.4) / 0.45, 0.0, 1.0)
	if hit != null:
		var hp: Vector3 = screen_to_world(sp, hit.position.z)
		hit.poke(hp)
		snd.play("plip", sp, -2.0 + 3.0 * strength, 1.25, deep * 0.5)
		snd.play("swirl", sp, -8.0, 1.35)
		haptic(22, 0.5)
		touch_fx.ring(sp, 150.0, 0.9, 0.6)
	else:
		snd.play("plip", sp, lerpf(-7.0, 2.0, strength), lerpf(1.15, 0.92, strength), deep)
		if any_startle:
			snd.play("swirl", sp, -3.0)
	_spawn_ring(screen_to_world(sp, 0.6), 0.5)
	touch_fx.ring(sp, lerpf(110.0, 220.0, strength), lerpf(0.5, 0.85, strength))


func drop_food(sp: Vector2) -> void:
	var p := screen_to_world(sp, 0.0)
	var x := clampf(p.x, -x_lim + 0.1, x_lim - 0.1)
	for i in 7:
		var pel := Pellet.new()
		pel.node = MeshInstance3D.new()
		pel.node.mesh = food_mesh
		pel.node.material_override = food_mat
		var pz := clampf(p.z + randf_range(-0.25, 0.25), Z_MIN, Z_MAX)
		# Dropped from just above the water, a few at a time: each one plinks,
		# bounces a little on the surface, then floats.
		pel.delay = i * randf_range(0.04, 0.09) + randf_range(0.0, 0.05)
		pel.node.position = Vector3(x + randf_range(-0.2, 0.2), SURF_Y + randf_range(0.25, 0.45), pz)
		pel.base_s = randf_range(0.8, 1.2)
		pel.node.scale = Vector3.ONE * pel.base_s
		pel.node.visible = false
		pel.vy = -randf_range(0.4, 0.8)
		pel.vel = 0.0
		pel.float_t = randf_range(1.0, 2.6)
		pel.ph = randf() * 10.0
		add_child(pel.node)
		food.append(pel)
	add_ripple_event(x, p.z, 1.0)
	_spawn_ring(screen_to_world(sp, 0.6), 0.7)
	touch_fx.ring(sp, 170.0, 0.7, 0.8)
	haptic(30, 0.45)
	if not fed_once:
		fed_once = true
		_save_settings()


## Finger 0 (mouse / first touch) moved: stir along its path.
func drag_at(sp: Vector2, rel: Vector2) -> void:
	var st: Stroke = strokes.get(0)
	if st == null or not st.down:
		st = Stroke.new()
		st.last = sp - rel
		strokes[0] = st
	st.pos = sp
	_drag_effects(sp, rel)


## Extra fingers (multi-touch): each one is its own source.
func finger_down(i: int, sp: Vector2) -> void:
	var st := Stroke.new()
	st.pos = sp
	st.last = sp
	strokes[i] = st
	touch_fx.ring(sp, 70.0, 0.45, 0.4)


func finger_move(i: int, sp: Vector2, rel: Vector2) -> void:
	var st: Stroke = strokes.get(i)
	if st == null or not st.down:
		finger_down(i, sp - rel)
		st = strokes[i]
	st.pos = sp
	_drag_effects(sp, rel, i)


func finger_up(i: int, _sp: Vector2) -> void:
	var st: Stroke = strokes.get(i)
	if st != null and st.down:
		st.down = false
		st.release_t = Stroke.RELEASE


## Side effects of a moving finger: swish sound, surface ripples near the top,
## the odd ring, curious fish.
func _drag_effects(sp: Vector2, rel: Vector2, i := 0) -> void:
	snd.drag(clampf(rel.length() / 55.0, 0.0, 1.0))
	var st: Stroke = strokes.get(i)
	if st == null:
		return
	if st.emit_t > 0.0:
		return
	st.emit_t = 0.033
	var w := screen_to_world(sp, 0.0)
	# Near the top the drag also ripples the surface; faster drags make bigger waves.
	var spd := clampf(rel.length() / 30.0, 0.15, 2.0)
	var top := surface_weight(w)
	if top > 0.02:
		var sz := -0.15
		sim.splash(w.x, sz, 0.05 + 0.02 * spd, -0.07 * spd * top)
		add_ripple_event(w.x, sz, 0.25 * spd * top)
	if rings.size() < 6 and randf() < 0.3:
		_spawn_ring(screen_to_world(sp, 0.6), 0.6)
	# Gentle stirring makes fish curious.
	if curious_t <= 0.0:
		curious_t = 0.8
		var cp := clamp_inside(w, 0.1)
		for f in fish:
			if f.position.distance_to(cp) < 2.6:
				f.curious(cp)


## 1 right under the surface, fading to 0 about 1.6 units below it.
func surface_weight(w: Vector3) -> float:
	return clampf(1.0 - (SURF_Y - 0.35 - w.y) / 1.6, 0.0, 1.0)


## Every frame, each finger's path since the last frame is laid into the fluid
## as a chain of overlapping splats (so a fast swipe leaves a continuous
## ribbon, never dots), with a smoothed velocity so the push follows the finger
## without lag. A lifted finger keeps "coasting" for a moment along its last
## direction, slowing down: the flow carries on after the release, then settles.
func _inject_strokes(dt: float) -> void:
	var st0: Stroke = strokes.get(0)
	if st0 != null and st0.down and not is_down:
		st0.down = false
		st0.release_t = Stroke.RELEASE
	var gone := []
	for id in strokes:
		var st: Stroke = strokes[id]
		st.emit_t -= dt
		if st.down:
			var seg := st.pos - st.last
			var L := seg.length()
			if L > 400.0:
				st.last = st.pos  # a jump (new touch), not a stroke
				continue
			var v_now := seg / maxf(dt, 1.0 / 120.0)
			st.vel = st.vel.lerp(v_now, 1.0 - exp(-dt * 30.0)).limit_length(4500.0)
			if L > 0.75:
				var r := 62.0 + clampf(st.vel.length() / 60.0, 0.0, 26.0)
				var n := clampi(int(ceil(L / (r * 0.4))), 1, 10)
				var k := clampf((L / n) / r, 0.2, 1.0)
				var dye := clampf(st.vel.length() / 2400.0, 0.05, 0.5) * k * 0.85
				for j in n:
					var p := st.last.lerp(st.pos, float(j + 1) / n)
					fluid.splat(p, st.vel * 0.36 * k, r, 0.0, 0.0, dye)
			st.last = st.pos
		else:
			st.release_t -= dt
			if st.release_t <= 0.0 or st.vel.length() < 40.0:
				gone.append(id)
				continue
			var fall := st.release_t / Stroke.RELEASE
			st.vel *= exp(-dt * 4.0)
			var p0 := st.pos
			st.pos += st.vel * dt
			var L2 := p0.distance_to(st.pos)
			var r2 := 70.0
			var k2 := clampf(L2 / r2, 0.15, 1.0)
			fluid.splat(st.pos, st.vel * 0.4 * k2 * fall, r2, 0.0, 0.0, 0.07 * fall)
	for id in gone:
		strokes.erase(id)


## Each fish drags a weak wake of water behind it.
func _inject_fish_wakes(dt: float) -> void:
	var vs := get_viewport().get_visible_rect().size
	for f in fish:
		var tail: Vector3 = f.position - f.heading() * 0.3 * f.size
		var sp := camera.unproject_position(tail)
		var id: int = f.get_instance_id()
		if fish_prev_sp.has(id):
			var v: Vector2 = (sp - fish_prev_sp[id]) / maxf(dt, 0.001)
			var rad: float = 0.25 * f.size / _world_per_px(tail)
			if sp.x > -rad and sp.y > -rad and sp.x < vs.x + rad and sp.y < vs.y + rad:
				fluid.splat(sp, v.limit_length(900.0) * 0.05, rad)
		fish_prev_sp[id] = sp


func splash_surface(x: float, z: float, radius: float, strength: float) -> void:
	sim.splash(x, z, radius, strength)
	add_ripple_event(x, z, absf(strength) * 2.0)


func add_ripple_event(x: float, z: float, strength: float) -> void:
	ripple_events.append(Vector4(x, z, now, strength))
	if ripple_events.size() > 24:
		ripple_events.pop_front()


## Outward push on something floating at (x, z) from the CPU mirror of the rings.
func ripple_push(x: float, z: float) -> Vector2:
	var v := Vector2.ZERO
	for e in ripple_events:
		var age: float = now - e.z
		if age > 3.5:
			continue
		var d := Vector2(x - e.x, z - e.y)
		var dist := d.length()
		var front := age * RIPPLE_SPEED
		var g := exp(-pow((dist - front) / 0.18, 2.0)) * exp(-age * 0.8)
		if dist > 0.001:
			v += d / dist * g * e.w
	return v


## Kept for callers of the old API: a small ripple at (x, z).
func add_ripple(x: float, z: float, strength: float) -> void:
	splash_surface(x, z, 0.04, -strength * 6.0)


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
	b.y0 = p.y
	b.vel = randf_range(0.3, 0.42) + radius * 4.0
	b.ph = randf() * 10.0
	add_child(b.node)
	bubbles.append(b)


# ------------------------------------------------------------------ update

func _process(dt: float) -> void:
	_update_quality(dt)
	_update_fps(dt)
	dt = minf(dt, 0.05)
	now += dt
	curious_t -= dt
	_inject_strokes(dt)
	_inject_fish_wakes(dt)
	_update_hold(dt)
	_update_post(dt)
	ripple_events = ripple_events.filter(func(e): return now - e.z < 3.5)

	for f in fish:
		f.step(dt, self)
		# Wake: a fish cruising just under the surface drags a V of ripples.
		var depth: float = SURF_Y - f.position.y
		var lim: float = 0.85 * f.size
		if depth < lim:
			var k: float = (1.0 - depth / lim)
			var hp: Vector3 = f.mouth_position()
			sim.splash(hp.x, hp.z, 0.06 * f.size, -0.03 * k * (0.3 + f.speed * 2.0))
			if f.speed > 0.2 and randf() < 0.3:
				add_ripple_event(hp.x, hp.z, 0.1 * k)

	# Food floats for a moment, then sinks with a lazy wobble and tumble.
	for pel in food:
		if pel.dead:
			continue
		if pel.delay > 0.0:
			pel.delay -= dt
			if pel.delay <= 0.0:
				pel.node.visible = true
			continue
		pel.ph += dt
		pel.life -= dt
		var pos: Vector3 = pel.node.position
		if pel.air:
			# Falling onto the water: plink, a small bounce, then it floats.
			pel.vy -= 7.0 * dt
			pos.y += pel.vy * dt
			var rest := SURF_Y - 0.025
			if pos.y <= rest and pel.vy < 0.0:
				pos.y = rest
				if pel.bounces == 0:
					sim.splash(pos.x, pos.z, 0.035, -0.16)
					add_ripple_event(pos.x, pos.z, 0.25)
					sfx("plink", pos, randf_range(-2.0, 1.0), randf_range(0.9, 1.2))
				pel.bounces += 1
				pel.squash = 1.0
				if pel.bounces >= 3 or absf(pel.vy) < 0.25:
					pel.air = false
				else:
					pel.vy = -pel.vy * 0.28
			pel.node.position = pos
			pel.squash = maxf(pel.squash - dt * 6.0, 0.0)
			var sq: float = 1.0 - 0.4 * pel.squash
			pel.node.scale = Vector3(1.0 / sqrt(sq), sq, 1.0 / sqrt(sq)) * pel.base_s
			continue
		if pel.float_t > 0.0:
			pel.float_t -= dt
			var push := ripple_push(pos.x, pos.z)
			pel.drift += Vector3(push.x, 0, push.y) * dt * 0.6
			pel.drift.x += fluid_at(pos).x * dt * 2.0
			pel.drift *= pow(0.3, dt)
			pos += pel.drift * dt
			pos.y = SURF_Y - 0.025 + sin(pel.ph * 3.0) * 0.004
			if pel.float_t <= 0.0:
				pel.vel = 0.03
		elif pos.y > Y_MIN - 0.35 and not pel.landed:
			pel.vel = lerpf(pel.vel, 0.2, dt * 0.8)
			var fl := flow_at(pos)
			pos.y -= pel.vel * dt
			pos.x += (sin(pel.ph * 2.3) * 0.07 + fl.x * 0.7) * dt
			pos.y += fl.y * 0.7 * dt
			pos.z += (cos(pel.ph * 1.7) * 0.03 + fl.z * 0.7) * dt
			pel.node.rotate(Vector3(0.3, 1, 0.2).normalized(), dt * 1.5)
		else:
			# On the floor: a couple of soft hops, then it rests.
			if not pel.landed:
				pel.landed = true
				pel.hop_t = 0.0
			pel.hop_t += dt
			pos.y = Y_MIN - 0.35 + absf(sin(pel.hop_t * 9.0)) * 0.05 * exp(-pel.hop_t * 4.0)
		pos.x = clampf(pos.x, -x_lim - 0.2, x_lim + 0.2)
		pos.z = clampf(pos.z, Z_MIN - 0.2, Z_MAX + 0.2)
		pel.node.position = pos
		if pel.life < 2.0:
			pel.node.scale = Vector3.ONE * pel.base_s * maxf(pel.life / 2.0, 0.01)
		if pel.life <= 0.0:
			pel.dead = true
			pel.node.queue_free()
	food = food.filter(func(p): return not p.dead)

	# Bubbles: two steady wobbling streams from the floor plus the odd stray.
	stream_t -= dt
	if stream_t <= 0.0:
		stream_t = randf_range(0.22, 0.45)
		var src: Vector3 = streams[randi() % streams.size()]
		_spawn_bubble(src + Vector3(randf_range(-0.02, 0.02), 0, randf_range(-0.02, 0.02)), randf_range(0.012, 0.026))
	bubble_t -= dt
	if bubble_t <= 0.0:
		bubble_t = randf_range(1.5, 4.0)
		var base := Vector3(randf_range(-x_lim, x_lim), Y_MIN - 0.4, randf_range(Z_MIN, Z_MAX))
		var n := 3 if randf() < 0.4 else 1
		for i in n:
			_spawn_bubble(base + Vector3(randf_range(-0.03, 0.03), -i * 0.09, 0), randf_range(0.015, 0.035))
	var keep := []
	for b in bubbles:
		b.ph += dt
		var bp: Vector3 = b.node.position
		var fl := flow_at(bp)
		bp.y += b.vel * dt
		bp.x += (sin(b.ph * 7.0) * 0.09 + fl.x * 1.1) * dt
		bp.y += fl.y * 1.0 * dt
		bp.z += (cos(b.ph * 5.3) * 0.04 + fl.z) * dt
		b.node.position = bp
		# Bubbles grow a little as the pressure drops on the way up.
		var rise := clampf((bp.y - b.y0) / maxf(SURF_Y - b.y0, 0.1), 0.0, 1.0)
		var r: float = b.r * (1.0 + 0.45 * rise)
		var wob := sin(b.ph * 11.0) * 0.08
		b.node.scale = Vector3(r * (1.0 + wob), r * (1.0 - wob), r * (1.0 + wob))
		if bp.y > SURF_Y - r:
			sim.splash(bp.x, bp.z, maxf(r * 1.6, 0.03), 0.6 * r / 0.03)
			add_ripple_event(bp.x, bp.z, 0.15)
			if randf() < 0.45:
				snd.play("bubble", screen_of(bp), (r - 0.03) * 120.0, 0.03 / maxf(r, 0.012) * randf_range(0.8, 1.0))
			b.node.queue_free()
		else:
			keep.append(b)
	bubbles = keep

	# Petals and flowers.
	if petals_on:
		for p in petals:
			if p.lite_hidden:
				continue
			p.ph += dt
			var pp: Vector3 = p.node.position
			if p.floating:
				var push := ripple_push(pp.x, pp.z)
				p.vel += Vector3(push.x, 0, push.y) * dt * 0.8
				p.vel.x += fluid_at(pp).x * dt * 2.0
				p.vel.x += sin(p.ph * 0.3) * 0.01 * dt
				p.vel *= pow(0.5, dt)
				pp.x += p.vel.x * dt
				pp.z = clampf(pp.z + p.vel.z * dt, BACK_Z + 0.08, FRONT_Z - 0.05)
				pp.y = SURF_Y - 0.012
				if absf(pp.x) > x_lim + 0.6:
					pp.x = -signf(pp.x) * (x_lim + 0.5)
				p.node.position = pp
				p.node.global_rotate(Vector3.UP, (p.spin * 0.2 + p.vel.x * 2.0) * dt)
				if not p.forever:
					p.float_t -= dt
					if p.float_t <= 0.0:
						# Waterlogged: it starts to sink.
						_set_petal_float(p, false)
						p.node.position.y = SURF_Y - 0.06
						p.vel = Vector3(0, -0.02, 0)
			else:
				var fall := -0.08 if p.kind == 0 else -0.05
				var fl := flow_at(pp)
				var fsw := fluid_sample(pp)
				# Petals ride the currents (and so spiral round a vortex) with
				# a little lag; calm water lets them settle back to a lazy fall.
				var stir := clampf(Vector2(fsw.x, fsw.y).length() * 3.0, 0.0, 1.0)
				var target := Vector3(fl.x * 1.6, fall + fl.y * 1.6, fl.z * 1.5)
				p.vel = p.vel.lerp(target, minf(1.0, dt * lerpf(0.7, 2.6, stir)))
				# Swirling water spins the petal faster.
				p.spin += fsw.w * dt * 1.1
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

	# Suspended motes drift with the current.
	# (Low quality: fewer motes, half of them moved each frame.)
	var mm := motes.multimesh
	mote_frame += 1
	var mstep := 1 if tier == 1 else 2
	var mdt := dt * mstep
	for i in range(mote_frame % mstep, n_motes_live, mstep):
		var mp := mote_pos[i]
		var fl := flow_at(mp)
		mote_ph[i] += mdt
		mp += (fl * 1.2 + Vector3(sin(mote_ph[i] * 0.4) * 0.01, 0.006, 0.0)) * mdt
		mp.y = maxf(mp.y, Y_MIN - 0.75)
		if mp.y > SURF_Y - 0.04:
			mp.y = Y_MIN - 0.6
		elif mp.y < Y_MIN - 0.7:
			mp.y = SURF_Y - 0.1
		if absf(mp.x) > 2.2:
			mp.x = -signf(mp.x) * 2.1
		mp.z = clampf(mp.z, -1.4, 1.0)
		mote_pos[i] = mp
		mm.set_instance_transform(i, Transform3D(Basis(), mp))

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

	if hint_label and now > 7.0 and hint_label.modulate.a > 0.0:
		hint_label.modulate.a = maxf(0.0, hint_label.modulate.a - dt * 0.5)
	if feed_hint:
		# A gentle pulsing "double-tap to feed" until the first feed, then it fades.
		if fed_once:
			feed_hint.modulate.a = maxf(0.0, feed_hint.modulate.a - dt * 1.2)
		elif now > 2.0:
			var target := 0.55 + 0.35 * sin(now * 2.2)
			feed_hint.modulate.a = move_toward(feed_hint.modulate.a, target, dt * 1.5)
		feed_hint.visible = feed_hint.modulate.a > 0.01


## Press and hold (finger still): fish gather, follow and nibble; a glow under the finger.
func _update_hold(dt: float) -> void:
	nibble_buzz_t -= dt
	if not is_down:
		holding = false
		return
	if not holding and not dragging:
		hold_t += dt
		if hold_t > 0.35:
			holding = true
			touch_fx.hold = true
			snd.play("plip", finger_sp, -12.0, 0.7, 0.6)
	if holding:
		# A slow drag keeps them following; the fluid still gets stirred by move().
		touch_fx.hold = true
		hold_follow_t -= dt
		if hold_follow_t <= 0.0:
			hold_follow_t = 0.2
			var w := clamp_inside(screen_to_world(finger_sp, 0.0), 0.15)
			for f in fish:
				var off := Vector3(0, randf_range(-0.05, 0.05), randf_range(-0.12, 0.12))
				f.follow_finger(w + off)


## A fish nibbling the held finger: a tiny kiss sound, a ripple ring and a faint buzz.
func fish_nibble(f) -> void:
	var m: Vector3 = f.mouth_position()
	sfx("nibble", m, 0.0, randf_range(0.9, 1.25))
	var sp := screen_of(m)
	touch_fx.ring(sp, 60.0, 0.5, 0.4)
	fluid.splat(sp, f.heading().x * Vector2(160, 0), 30.0, 120.0, 0.0, 0.08)
	if nibble_buzz_t <= 0.0:
		nibble_buzz_t = 0.5
		haptic(8, 0.2)


## A fish sipping air at the surface: a ring of ripples, a slurp, then bubbles.
func fish_sip(f) -> void:
	var m: Vector3 = f.mouth_position()
	sim.splash(m.x, m.z, 0.07, -0.35)
	add_ripple_event(m.x, m.z, 0.9)
	sfx("sip", m, 0.0, randf_range(0.9, 1.15))
	for i in 3:
		_spawn_bubble(m + Vector3(randf_range(-0.03, 0.03), -0.06 - 0.03 * i, 0), randf_range(0.01, 0.017))


# ------------------------------------------------------------------ fluid view

func _build_post() -> void:
	# Full-screen refraction of the finished 3D frame through the fluid. It sits
	# under the UI layer, and is hidden whenever the fluid is still (zero cost).
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	post_mat = ShaderMaterial.new()
	post_mat.shader = POST_SHADER
	post_mat.set_shader_parameter("fluid", fluid.texture())
	post_mat.set_shader_parameter("fluid_texel", Vector2(1.0 / FluidSim.RES.x, 1.0 / FluidSim.RES.y))
	# Fine, tileable noise for the flow-map wisps.
	var nt := NoiseTexture2D.new()
	nt.width = 256
	nt.height = 256
	nt.seamless = true
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.02
	fn.fractal_octaves = 3
	nt.noise = fn
	# As a normal map, RG is the noise gradient: filaments with a direction.
	nt.as_normal_map = true
	nt.bump_strength = 6.0
	post_mat.set_shader_parameter("noise_tex", nt)
	_push_pulses()
	post_rect = ColorRect.new()
	post_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	post_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	post_rect.material = post_mat
	post_rect.visible = false
	layer.add_child(post_rect)
	# Touch rings / hold glow, above the refraction and below the UI.
	var fx_layer := CanvasLayer.new()
	fx_layer.layer = 5
	add_child(fx_layer)
	touch_fx = TouchFx.new()
	touch_fx.set_anchors_preset(Control.PRESET_FULL_RECT)
	touch_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fx_layer.add_child(touch_fx)


func _update_post(dt: float) -> void:
	# Only drawn while the water is visibly disturbed: the calm view is the
	# untouched 3D frame (no warp, no screen copy).
	var on: bool = fluid.visible_now()
	post_idle_t = 0.0 if on else post_idle_t + dt
	if post_rect.visible != on:
		post_rect.visible = on
	if on:
		post_mat.set_shader_parameter("flow_time", now)
		_push_pulses()


## Tap pulses for the post pass: (uv, age, strength), at most four at a time.
func add_pulse(sp: Vector2, strength: float) -> void:
	var vs := get_viewport().get_visible_rect().size
	pulses.append(Vector4(sp.x / vs.x, sp.y / vs.y, now, strength))
	if pulses.size() > 4:
		pulses.pop_front()


func _push_pulses() -> void:
	var arr := PackedVector4Array()
	arr.resize(4)
	for i in 4:
		arr[i] = Vector4(0, 0, -1, 0)
	var keep: Array[Vector4] = []
	for i in pulses.size():
		var p: Vector4 = pulses[i]
		var age := now - p.z
		if age < 1.5:
			keep.append(p)
			arr[keep.size() - 1] = Vector4(p.x, p.y, age, p.w)
	pulses = keep
	post_mat.set_shader_parameter("pulses", arr)


# ------------------------------------------------------------------ quality

## High / Low. Low: lower 3D resolution, no MSAA, fewer motes and petals,
## caustic web redrawn less often, fluid stepped at half rate.
func _apply_tier(t: int) -> void:
	tier = t
	var vp := get_viewport()
	var high := t == 1
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	if is_mobile:
		vp.scaling_3d_scale = 0.8 if high else 0.6
	else:
		vp.scaling_3d_scale = 1.0 if high else 0.7
	vp.msaa_3d = Viewport.MSAA_2X if high else Viewport.MSAA_DISABLED
	n_motes_live = N_MOTES if high else 44
	if motes:
		motes.multimesh.visible_instance_count = n_motes_live
	sim.pattern_every = 2 if high else 4
	fluid.gpu_every = 1 if high else 2
	fluid.cpu_every = 2 if high else 3
	post_mat.set_shader_parameter("wisp", 1.0 if high else 0.6)
	for i in petals.size():
		petals[i].lite_hidden = not high and i % 2 == 1
		petals[i].node.visible = petals_on and not petals[i].lite_hidden
	_refresh_quality_button()


## For tools/perf.gd: "high" / "low" / "auto".
func set_quality(q: String) -> void:
	quality_mode = {"auto": 0, "high": 1, "low": 2}.get(q, 0)
	auto_samples.clear()
	_apply_tier(0 if quality_mode == 2 else 1)


## Auto: watch the median frame time from 2 s to 6 s after start (and then in
## later windows); if the tank cannot hold ~50 fps, drop to Low (once).
func _update_quality(raw_dt: float) -> void:
	if quality_mode != 0 or tier == 0 or now < 2.0:
		return
	auto_samples.append(raw_dt)
	if auto_samples.size() >= 240:
		var s2 := auto_samples.duplicate()
		s2.sort()
		var med: float = s2[s2.size() / 2]
		auto_samples.clear()
		auto_checks += 1
		if med > 1.0 / 48.0:
			print("quality: median frame %.1f ms -> Low" % (med * 1000.0))
			_apply_tier(0)


func _refresh_quality_button() -> void:
	if quality_button:
		var q: String = QUALITY_NAMES[quality_mode]
		if quality_mode == 0:
			q += " (" + ("High" if tier == 1 else "Low") + ")"
		quality_button.text = "Quality: " + q
	if fps_toggle:
		fps_toggle.text = "FPS " + ("on" if fps_on else "off")
		fps_toggle.set_pressed_no_signal(fps_on)
		fps_toggle.modulate.a = 1.0 if fps_on else 0.6


## Small frame-rate readout (top left). Toggle: three-finger tap or Settings.
func set_fps_overlay(on: bool) -> void:
	fps_on = on
	if fps_label:
		fps_label.visible = on
	_refresh_quality_button()
	_save_settings()


func _update_fps(raw_dt: float) -> void:
	if not fps_on or fps_label == null:
		return
	fps_t += raw_dt
	fps_frames += 1
	fps_worst = maxf(fps_worst, raw_dt)
	if fps_t >= 0.5:
		var ms := fps_t / fps_frames * 1000.0
		fps_label.text = "%d fps  %.1f ms  worst %.0f\n%s  3D %.2fx  fluid %s" % [
			roundi(fps_frames / fps_t), ms, fps_worst * 1000.0,
			"High" if tier == 1 else "Low", get_viewport().scaling_3d_scale,
			"on" if fluid.running else "asleep"]
		fps_t = 0.0
		fps_frames = 0
		fps_worst = 0.0


# ------------------------------------------------------------------ settings

func apply_water(i: int) -> void:
	water_idx = clampi(i, 0, WATER_PRESETS.size() - 1)
	var w: Dictionary = WATER_PRESETS[water_idx]
	bg_mat.set_shader_parameter("top_color", w.top)
	bg_mat.set_shader_parameter("bottom_color", w.bottom)
	var night: bool = w.name == "Night"
	bg_mat.set_shader_parameter("shaft_strength", 0.05 if night else 0.12)
	bg_mat.set_shader_parameter("caustic_strength", 0.22 if night else 0.085)
	var light: Color = Color(0.62, 0.72, 1.0) if night else Color.WHITE
	bg_mat.set_shader_parameter("light_color", light)
	water_mat.set_shader_parameter("water_color", w.water)
	water_mat.set_shader_parameter("highlight_color", Color(0.7, 0.78, 1.0) if night else Color.WHITE)
	water_mat.set_shader_parameter("night", 1.0 if night else 0.0)
	if night:
		water_mat.set_shader_parameter("sky_top", Color(0.30, 0.36, 0.6))
		water_mat.set_shader_parameter("sky_horizon", Color(0.16, 0.18, 0.34))
		water_mat.set_shader_parameter("sun_color", Color(0.75, 0.82, 1.0))
	else:
		water_mat.set_shader_parameter("sky_top", Color(0.97, 0.97, 1.0))
		water_mat.set_shader_parameter("sky_horizon", (w.top as Color).lerp(Color.WHITE, 0.25))
		water_mat.set_shader_parameter("sun_color", Color(1.0, 0.97, 0.9))
	rays_mat.set_shader_parameter("light_color", light)
	rays_mat.set_shader_parameter("strength", 0.35 if night else 1.0)
	mote_mat.set_shader_parameter("light_color", light)
	mote_mat.set_shader_parameter("night", 1.0 if night else 0.0)
	# The gel catches moonlight at night: cooler, softer rim.
	post_mat.set_shader_parameter("spec_color", Color(0.62, 0.72, 1.0) if night else Color(1.0, 0.99, 0.96))
	post_mat.set_shader_parameter("spec", 0.35 if night else 0.45)
	post_mat.set_shader_parameter("tint", Color(0.8, 0.86, 1.0) if night else (w.top as Color).lerp(Color.WHITE, 0.4))
	# Caustic light: warm white by day, dim moonlight blue at night.
	set_water_uniform("caustic_tint",
		Vector4(0.55, 0.7, 1.0, 0.6) if night else Vector4(1.0, 0.98, 0.93, 1.0))
	var fog: Color = w.bottom
	set_water_uniform("water_fog",
		Vector4(fog.r, fog.g, fog.b, 1.3 if night else 1.0))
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
		p.node.visible = on and not p.lite_hidden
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
		# Settings saved before the audio fix (no "rev") may have Sound or Music
		# switched off while hunting for the missing sound: start those fresh.
		if int(cf.get_value("sound", "rev", 0)) >= SOUND_SETTINGS_REV:
			sound_on = bool(cf.get_value("sound", "on", true))
			music_on = bool(cf.get_value("sound", "music", true))
			volume = clampf(float(cf.get_value("sound", "volume", 0.8)), 0.0, 1.0)
		haptics_on = bool(cf.get_value("sound", "haptics", true))
		fed_once = bool(cf.get_value("hints", "fed_once", false))
		quality_mode = clampi(int(cf.get_value("perf", "quality", 0)), 0, 2)
		fps_on = bool(cf.get_value("perf", "fps", false))


func _save_settings() -> void:
	if not is_inside_tree():
		return
	var cf := ConfigFile.new()
	cf.set_value("tank", "water", water_idx)
	cf.set_value("tank", "petals", petals_on)
	cf.set_value("tank", "fish", fish.size())
	cf.set_value("sound", "rev", SOUND_SETTINGS_REV)
	cf.set_value("sound", "on", sound_on)
	cf.set_value("sound", "music", music_on)
	cf.set_value("sound", "volume", volume)
	cf.set_value("sound", "haptics", haptics_on)
	cf.set_value("hints", "fed_once", fed_once)
	cf.set_value("perf", "quality", quality_mode)
	cf.set_value("perf", "fps", fps_on)
	cf.save(SETTINGS_PATH)


# ------------------------------------------------------------------ UI

func _hide_sound_cue() -> void:
	if sound_cue == null:
		return
	var c := sound_cue
	sound_cue = null
	var tw := c.create_tween()
	tw.tween_property(c, "modulate:a", 0.0, 0.6)
	tw.tween_callback(c.queue_free)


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
	gear.pressed.connect(func():
		snd.ui_click(not settings_open)
		if settings_open:
			close_settings()
		else:
			open_settings())
	ui_root.add_child(gear)

	# Web only: browsers keep audio locked until the first touch. A small,
	# quiet cue near the top left says so; it fades on the first tap.
	if OS.has_feature("web") and sound_on:
		sound_cue = Label.new()
		sound_cue.text = "♪  tap for sound"
		sound_cue.add_theme_font_size_override("font_size", 34)
		sound_cue.add_theme_color_override("font_color", Color(ink, 0.78))
		var csb := StyleBoxFlat.new()
		csb.bg_color = Color(1, 1, 1, 0.5)
		csb.set_corner_radius_all(36)
		csb.content_margin_left = 30
		csb.content_margin_right = 30
		csb.content_margin_top = 12
		csb.content_margin_bottom = 12
		sound_cue.add_theme_stylebox_override("normal", csb)
		sound_cue.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sound_cue.position = Vector2(48, 98)
		ui_root.add_child(sound_cue)
		var ctw := sound_cue.create_tween().set_loops()
		ctw.tween_property(sound_cue, "modulate:a", 0.55, 1.4).set_trans(Tween.TRANS_SINE)
		ctw.tween_property(sound_cue, "modulate:a", 1.0, 1.4).set_trans(Tween.TRANS_SINE)

	fps_label = Label.new()
	fps_label.add_theme_font_size_override("font_size", 28)
	fps_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	var fsb := StyleBoxFlat.new()
	fsb.bg_color = Color(0.15, 0.14, 0.3, 0.45)
	fsb.set_corner_radius_all(18)
	fsb.set_content_margin_all(12)
	fps_label.add_theme_stylebox_override("normal", fsb)
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fps_label.position = Vector2(36, 24)
	fps_label.text = "-- fps"
	fps_label.visible = fps_on
	ui_root.add_child(fps_label)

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
	vb.add_theme_constant_override("separation", 22)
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
		snd.ui_click(false)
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
		snd.ui_click(true)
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
		b.pressed.connect(func():
			snd.ui_click(true)
			apply_water(idx))
		sw_row.add_child(b)
		swatches.append(b)
		_style_swatch(b, i)

	petal_toggle = _pill_button("", ink)
	petal_toggle.toggle_mode = true
	petal_toggle.button_pressed = petals_on
	petal_toggle.toggled.connect(func(on):
		snd.ui_click(on)
		set_petals(on))
	_update_petal_toggle()
	vb.add_child(petal_toggle)

	var trow := HBoxContainer.new()
	trow.add_theme_constant_override("separation", 16)
	vb.add_child(trow)
	sound_toggle = _toggle_button(ink, sound_on, func(on):
		sound_on = on
		_apply_sound_settings()
		snd.ui_click(on))
	trow.add_child(sound_toggle)
	music_toggle = _toggle_button(ink, music_on, func(on):
		music_on = on
		_apply_sound_settings()
		snd.ui_click(on))
	trow.add_child(music_toggle)
	haptics_toggle = _toggle_button(ink, haptics_on, func(on):
		haptics_on = on
		_apply_sound_settings()
		snd.ui_click(on)
		haptic(20, 0.5))
	trow.add_child(haptics_toggle)

	var qrow := HBoxContainer.new()
	qrow.add_theme_constant_override("separation", 16)
	vb.add_child(qrow)
	quality_button = _pill_button("", ink)
	quality_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quality_button.size_flags_stretch_ratio = 2.0
	quality_button.add_theme_font_size_override("font_size", 34)
	quality_button.pressed.connect(func():
		snd.ui_click(true)
		quality_mode = (quality_mode + 1) % 3
		auto_samples.clear()
		_apply_tier(0 if quality_mode == 2 else 1)
		_save_settings())
	qrow.add_child(quality_button)
	fps_toggle = _pill_button("", ink)
	fps_toggle.toggle_mode = true
	fps_toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fps_toggle.add_theme_font_size_override("font_size", 34)
	fps_toggle.toggled.connect(func(on):
		snd.ui_click(on)
		set_fps_overlay(on))
	qrow.add_child(fps_toggle)
	_refresh_quality_button()

	var vrow := HBoxContainer.new()
	vrow.add_theme_constant_override("separation", 20)
	vb.add_child(vrow)
	var vl := Label.new()
	vl.text = "Volume"
	vl.add_theme_color_override("font_color", ink)
	vrow.add_child(vl)
	volume_slider = HSlider.new()
	volume_slider.min_value = 0.0
	volume_slider.max_value = 1.0
	volume_slider.step = 0.05
	volume_slider.value = volume
	volume_slider.focus_mode = Control.FOCUS_NONE
	volume_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	volume_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	volume_slider.custom_minimum_size = Vector2(0, 64)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.86, 0.85, 0.97)
	track.set_corner_radius_all(12)
	track.content_margin_top = 12
	track.content_margin_bottom = 12
	var fill := track.duplicate()
	fill.bg_color = Color(0.62, 0.6, 0.86)
	volume_slider.add_theme_stylebox_override("slider", track)
	volume_slider.add_theme_stylebox_override("grabber_area", fill)
	volume_slider.add_theme_stylebox_override("grabber_area_highlight", fill)
	volume_slider.add_theme_icon_override("grabber", _knob_texture(ink))
	volume_slider.add_theme_icon_override("grabber_highlight", _knob_texture(ink))
	volume_slider.value_changed.connect(func(v):
		volume = v
		_apply_sound_settings())
	volume_slider.drag_ended.connect(func(_c): snd.ui_click(true))
	vrow.add_child(volume_slider)

	var close := _pill_button("Close", ink)
	close.pressed.connect(func():
		snd.ui_click(false)
		close_settings())
	vb.add_child(close)
	_update_toggles()

	feed_hint = Label.new()
	feed_hint.text = "Double-tap to feed"
	feed_hint.add_theme_font_size_override("font_size", 40)
	feed_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	feed_hint.add_theme_color_override("font_shadow_color", Color(0.3, 0.3, 0.5, 0.4))
	feed_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	feed_hint.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	feed_hint.offset_top = -320
	feed_hint.offset_bottom = -260
	feed_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	feed_hint.modulate.a = 0.0
	feed_hint.visible = not fed_once
	ui_root.add_child(feed_hint)

	hint_label = Label.new()
	hint_label.text = "Tap a fish  ·  Hold to gather  ·  Drag to swirl"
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


func _toggle_button(ink: Color, on: bool, cb: Callable) -> Button:
	var b := _pill_button("", ink)
	b.toggle_mode = true
	b.button_pressed = on
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 34)
	b.toggled.connect(func(v):
		cb.call(v)
		_update_toggles())
	return b


func _update_toggles() -> void:
	if sound_toggle:
		sound_toggle.text = "Sound " + ("on" if sound_on else "off")
		music_toggle.text = "Music " + ("on" if music_on else "off")
		haptics_toggle.text = "Haptics " + ("on" if haptics_on else "off")
		for b in [sound_toggle, music_toggle, haptics_toggle]:
			b.modulate.a = 1.0 if b.button_pressed else 0.6


func _knob_texture(ink: Color) -> Texture2D:
	var n := 44
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c := (n - 1) * 0.5
	for y in n:
		for x in n:
			var d := Vector2(x - c, y - c).length()
			var a := clampf(c - d + 0.5, 0.0, 1.0)
			var col := Color.WHITE if d < c - 5.0 else ink
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	return ImageTexture.create_from_image(img)


func _apply_sound_settings() -> void:
	if snd:
		snd.sound_on = sound_on
		snd.music_on = music_on
		snd.volume = volume
		snd.apply_settings()
	_save_settings()


## Settings panel slides/scales in from the gear and fades.
func open_settings() -> void:
	settings_open = true
	if settings_tween:
		settings_tween.kill()
	settings_panel.visible = true
	settings_panel.pivot_offset = Vector2(settings_panel.size.x - 60.0, -40.0)
	settings_panel.scale = Vector2(0.86, 0.86)
	settings_panel.modulate.a = 0.0
	settings_tween = create_tween().set_parallel(true)
	settings_tween.tween_property(settings_panel, "scale", Vector2.ONE, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	settings_tween.tween_property(settings_panel, "modulate:a", 1.0, 0.2)


func close_settings() -> void:
	settings_open = false
	if settings_tween:
		settings_tween.kill()
	settings_tween = create_tween().set_parallel(true)
	settings_tween.tween_property(settings_panel, "scale", Vector2(0.9, 0.9), 0.18).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	settings_tween.tween_property(settings_panel, "modulate:a", 0.0, 0.18)
	settings_tween.chain().tween_callback(func(): settings_panel.visible = settings_open)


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
