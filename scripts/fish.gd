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
const EYE_SHADER := preload("res://shaders/fish_eye.gdshader")

enum Variant { WHITE, BLACK, CALICO, ORANGE, GOLD }
const VARIANT_NAMES := ["White", "Black telescope", "Calico", "Orange", "Gold"]

## Look of each variant. Colours are sRGB.
const LOOKS := {
	Variant.WHITE: {
		"body": {"h": 0.37, "hb": 0.29, "head": 0.105, "w": 0.185, "ped": 0.07},
		"base": Color(0.93, 0.92, 0.95), "scale_dark": Color(0.74, 0.72, 0.82),
		"sheen": Color(0.86, 0.88, 1.0), "irid": 0.9, "rough": 0.32,
		"fin": Color(0.98, 0.97, 1.0), "fin_op": 0.8, "fin_tint": Color(0.86, 0.84, 0.98),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 0.0, "tele": false,
	},
	Variant.BLACK: {
		"body": {"h": 0.34, "hb": 0.28, "head": 0.115, "w": 0.19, "ped": 0.07},
		"base": Color(0.07, 0.07, 0.09), "scale_dark": Color(0.015, 0.015, 0.02),
		"sheen": Color(0.42, 0.46, 0.66), "irid": 0.45, "rough": 0.38,
		"fin": Color(0.08, 0.08, 0.1), "fin_op": 0.9, "fin_tint": Color(0.28, 0.26, 0.4),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 1.0, "tele": true,
	},
	Variant.CALICO: {
		"body": {"h": 0.37, "hb": 0.29, "head": 0.105, "w": 0.185, "ped": 0.07},
		"base": Color(0.97, 0.95, 0.94), "scale_dark": Color(0.82, 0.78, 0.8),
		"sheen": Color(1.0, 0.9, 0.88), "irid": 0.6, "rough": 0.34,
		"fin": Color(1.0, 0.95, 0.93), "fin_op": 0.72, "fin_tint": Color(1.0, 0.66, 0.5),
		"spot": Color(1.0, 0.36, 0.12), "spot_amt": 0.55, "black_amt": 0.3, "dark": 0.0, "tele": false,
	},
	Variant.ORANGE: {
		"body": {"h": 0.37, "hb": 0.29, "head": 0.105, "w": 0.185, "ped": 0.07},
		"base": Color(1.0, 0.43, 0.12), "scale_dark": Color(0.8, 0.24, 0.05),
		"sheen": Color(1.0, 0.82, 0.62), "irid": 0.45, "rough": 0.33,
		"fin": Color(1.0, 0.55, 0.3), "fin_op": 0.68, "fin_tint": Color(1.0, 0.8, 0.65),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 0.0, "tele": false,
	},
	Variant.GOLD: {
		"body": {"h": 0.37, "hb": 0.29, "head": 0.105, "w": 0.185, "ped": 0.07},
		"base": Color(1.0, 0.76, 0.3), "scale_dark": Color(0.82, 0.52, 0.12),
		"sheen": Color(1.0, 0.95, 0.72), "irid": 0.6, "rough": 0.3,
		"fin": Color(1.0, 0.86, 0.55), "fin_op": 0.66, "fin_tint": Color(1.0, 0.95, 0.8),
		"spot": Color(1, 1, 1), "spot_amt": 0.0, "black_amt": 0.0, "dark": 0.0, "tele": false,
	},
}

static var _mesh_cache := {}
## Mesh density (set once before the first fish is built): 1.0 desktop, lower on phones.
static var detail := 1.0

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
var fin_time := 0.0
# --- reactions to the water ---
var flee_t := 0.0        # darting away from a sharp tap
var flee_dir := Vector3.ZERO
var calm_t := 0.0        # settling down after a fright
var curious_t := 0.0     # drifting over to look at gentle ripples
var curious_pos := Vector3.ZERO
var flow_local := Vector3.ZERO
var fluid_drift := Vector3.ZERO  # carried by the touchable fluid, eases off as it calms
var flee_dur := 0.9
# --- touch, food and idle life ---
var eye_mat: ShaderMaterial
var life_t := 0.0
var trust := 0.0         # grows with gentle touches: smaller flinch, comes to the finger
var poked := false
var look_t := 0.0        # turning to look at what touched it
var look_pos := Vector3.ZERO
var flick_t := 0.0       # quick tail flick
var shimmer := 0.0       # sparkle over the scales
var shimmer_was := 0.0
var follow := false      # following a held finger
var nibble_t := 0.0
var nibble_cd := 0.0
var food_target = null   # the pellet it is racing for
var food_target_d := 9.0
var ate_target := false
var miss_t := 0.0        # missed a pellet: turning round
var miss_pos := Vector3.ZERO
var wiggle_t := 0.0      # happy wiggle after eating
var mouth_open := 0.0
var mouth_pulse := 0.0
var yawn_t := 0.0
var yawn_cd := 0.0
var glide_t := 0.0
var glide_cd := 0.0
var sip_t := 0.0         # rising to sip air at the surface
var sip_cd := 0.0
var pect_time := 0.0
var roll_fx := 0.0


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
	fin_mat.set_shader_parameter("seed", seed_f)
	body_mat.set_shader_parameter("gill_pink", 0.0 if look.dark > 0.5 else (0.5 if variant == Variant.WHITE else 0.25))
	body_mat.set_shader_parameter("nacre", 1.0 if variant == Variant.WHITE else (0.5 if variant == Variant.CALICO else 0.3))

	yawn_cd = randf_range(6.0, 22.0)
	glide_cd = randf_range(4.0, 14.0)
	sip_cd = randf_range(10.0, 40.0)
	eye_mat = ShaderMaterial.new()
	eye_mat.shader = EYE_SHADER
	eye_mat.set_shader_parameter("is_dark", look.dark)

	mesh_instance.set_surface_override_material(0, body_mat)
	mesh_instance.set_surface_override_material(1, fin_mat)
	mesh_instance.set_surface_override_material(2, eye_mat)
	_apply_transform()


func heading() -> Vector3:
	return Vector3(cos(yaw) * cos(pitch), sin(pitch), -sin(yaw) * cos(pitch))


func mouth_position() -> Vector3:
	return to_global(Vector3(0.43, -0.03, 0.0))


## Called every frame by main.gd.
func step(dt: float, world) -> void:
	var tgt: Vector3
	var spd: float
	var turn_speed := 1.9
	var mouth := mouth_position()
	var food = world.nearest_food(mouth)
	var top_free := false
	var idle := false
	var mouth_want := 0.0
	life_t += dt
	if chew > 0.0:
		chew -= dt
		mouth_want = maxf(mouth_want, 0.25 * maxf(sin(chew * 14.0), 0.0))
	if calm_t > 0.0:
		calm_t -= dt
	flick_t = maxf(flick_t - dt, 0.0)
	wiggle_t = maxf(wiggle_t - dt, 0.0)
	nibble_t = maxf(nibble_t - dt, 0.0)
	mouth_pulse = maxf(mouth_pulse - dt * 2.5, 0.0)
	shimmer = maxf(shimmer - dt * 0.55, 0.0)
	trust = maxf(trust - dt * 0.004, 0.0)
	yawn_cd -= dt
	glide_cd -= dt
	sip_cd -= dt

	# Was the pellet we were racing for eaten by someone else right under our nose?
	if food_target != null and food_target.dead:
		if not ate_target and food_target_d < 0.6 * size + 0.2 and miss_t <= 0.0:
			miss_t = 0.7
			var back := -heading()
			back.y = 0.0
			miss_pos = position + back.normalized().rotated(Vector3.UP, randf_range(-0.7, 0.7)) * 0.9
		food_target = null
	ate_target = false

	if flee_t > 0.0:
		# Startled (or just poked): a fast dart away, then glide and calm down.
		flee_t -= dt
		tgt = position + flee_dir * 2.0
		spd = 2.4 * size * (0.4 + 0.6 * flee_t / flee_dur)
		turn_speed = 7.0
		if flee_t <= 0.0:
			if poked:
				# Turn back round and have a look at what touched it.
				calm_t = 0.0
				look_t = 1.3
			else:
				calm_t = 2.5
	elif miss_t > 0.0:
		# Missed the pellet: swing round and look for another.
		miss_t -= dt
		tgt = miss_pos
		spd = 0.55 * size
		turn_speed = 5.0
	elif look_t > 0.0:
		look_t -= dt
		tgt = look_pos
		spd = 0.05
		turn_speed = 4.0
		if look_t <= 0.0:
			poked = false
			if trust > 0.25:
				# Familiar with the finger now: comes back to it.
				finger_pos = look_pos
				finger_t = 2.0 + trust * 2.5
				follow = false
	elif food != null and calm_t <= 0.0:
		tgt = food.node.position
		# Racing: the more fish chasing the same pellet, the harder it swims.
		var rivals := 0
		for o in world.fish:
			if o != self and o.food_target == food:
				rivals += 1
		spd = minf(0.95 + 0.22 * rivals, 1.45) * size
		turn_speed = 2.8 + 0.5 * rivals
		food_target = food
		food_target_d = mouth.distance_to(tgt)
		# Floating food: allowed to come right up and gulp it at the surface.
		top_free = tgt.y > world.top_limit(false) - 0.2
		if food_target_d < 0.13 * size + 0.03:
			world.eat_food(food, self)
			ate_target = true
			chew = 1.2
			wiggle_t = 0.9
			mouth_pulse = 1.0
			shimmer = maxf(shimmer, 0.3)
	elif finger_t > 0.0:
		finger_t -= dt
		tgt = finger_pos
		var d := mouth.distance_to(tgt)
		if follow:
			# Held finger: drift over, curious, nose right up to it and nibble.
			spd = clampf(d * 0.9, 0.05, 0.55) * size
			turn_speed = 2.4
			if d < 0.22 * size + 0.05:
				nibble_cd -= dt
				if nibble_cd <= 0.0:
					nibble_cd = randf_range(0.45, 1.3)
					nibble_t = 0.22
					mouth_pulse = 0.9
					world.fish_nibble(self)
				if nibble_t > 0.0:
					spd = 0.35 * size
					tgt = finger_pos + heading() * 0.08
				else:
					spd = 0.03
		else:
			spd = 0.12 if position.distance_to(tgt) < 0.45 * size else 0.85 * size
			turn_speed = 2.6
		if finger_t <= 0.0:
			follow = false
	elif sip_t > 0.0:
		# Up to the surface for a sip of air.
		sip_t -= dt
		top_free = true
		var h := heading()
		tgt = Vector3(position.x + h.x * 0.5, world.surf_y, position.z + h.z * 0.3)
		spd = 0.32 * size
		turn_speed = 1.6
		mouth_want = maxf(mouth_want, 0.35 * smoothstep(world.surf_y - 0.8, world.surf_y - 0.25, mouth.y))
		if mouth.y > world.surf_y - 0.27:
			sip_t = 0.0
			mouth_pulse = 1.0
			world.fish_sip(self)
			wander_target = position + Vector3(h.x * 1.2, -0.9, 0)
			wander_target = world.clamp_inside(wander_target, 0.2)
			wander_t = randf_range(3.0, 5.0)
	elif curious_t > 0.0 and calm_t <= 0.0:
		# Gentle ripples: amble over, slowly, and hover nearby.
		curious_t -= dt
		tgt = curious_pos
		var dc := position.distance_to(tgt)
		spd = 0.1 if dc < 0.6 * size else 0.5 * size
		turn_speed = 2.0
		idle = true
	else:
		idle = true
		wander_t -= dt
		if wander_t <= 0.0 or position.distance_to(wander_target) < 0.45 * size:
			_pick_wander(world)
		tgt = wander_target
		spd = (0.26 + 0.1 * sin(phase * 0.11 + seed_f)) * size
		if calm_t > 0.0:
			spd *= 0.6
		if sip_cd <= 0.0 and calm_t <= 0.0:
			sip_cd = randf_range(28.0, 55.0)
			sip_t = 9.0
		if glide_cd <= 0.0 and speed > 0.12:
			glide_cd = randf_range(9.0, 20.0)
			glide_t = randf_range(2.5, 4.5)

	# Idle life: lazy glides (tail stops, it coasts and sinks a touch) and yawns.
	var glide_k := 0.0
	if glide_t > 0.0:
		glide_t -= dt
		if idle:
			glide_k = smoothstep(0.0, 0.6, glide_t) * smoothstep(0.0, 0.8, 4.5 - glide_t)
			spd *= lerpf(1.0, 0.55, glide_k)
	if idle and yawn_cd <= 0.0 and yawn_t <= 0.0:
		yawn_t = 1.7
		yawn_cd = randf_range(14.0, 34.0)
	var yawn_k := 0.0
	if yawn_t > 0.0:
		yawn_t -= dt
		var k := 1.0 - yawn_t / 1.7
		yawn_k = pow(maxf(sin(PI * k), 0.0), 0.8)
		mouth_want = maxf(mouth_want, yawn_k)
	mouth_want = maxf(mouth_want, mouth_pulse * mouth_pulse)
	if nibble_t > 0.0:
		mouth_want = maxf(mouth_want, 0.8)
	mouth_open = lerpf(mouth_open, mouth_want, minf(1.0, dt * 14.0))

	# Separation from the other fish, plus a gentle look-ahead swerve.
	var avoid := 0.0
	var h0 := heading()
	var left := Vector3(-sin(yaw), 0.0, -cos(yaw))
	for o in world.fish:
		if o == self:
			continue
		var dv: Vector3 = position - o.position
		var dist := dv.length()
		var r: float = (size + o.size) * 0.62
		if dist < r and dist > 0.001:
			var k := (r - dist) / r
			push += dv / dist * k * 1.6 * dt
		var rel: Vector3 = o.position - position
		var ahead := rel.dot(h0)
		var reach: float = 1.1 * size
		if ahead > 0.0 and ahead < reach:
			var lateral := (rel - h0 * ahead).length()
			var wide: float = 0.42 * (size + o.size)
			if lateral < wide:
				var s := signf(rel.dot(left))
				if s == 0.0:
					s = 1.0
				avoid -= s * (1.0 - ahead / reach) * (1.0 - lateral / wide)
	push *= pow(0.25, dt)

	var to := tgt - position
	# Look ahead; if the nose would leave the tank, steer back toward the middle.
	var ahead_p := position + heading() * 0.75 * size
	if flee_t <= 0.0 and not world.inside(ahead_p, 0.0, top_free):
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
	if yawn_k > 0.0:
		want_pitch += 0.18 * yawn_k
	var dy := wrapf(want_yaw - yaw, -PI, PI)
	var stepv := clampf(dy, -turn_speed * dt, turn_speed * dt)
	stepv += clampf(avoid, -1.0, 1.0) * 1.3 * dt
	yaw += stepv
	turn_rate = lerpf(turn_rate, stepv / max(dt, 0.0001), minf(1.0, dt * 4.0))
	pitch = lerpf(pitch, want_pitch - 0.08 * glide_k, minf(1.0, dt * 1.4))

	var dist_t := to.length()
	var target_speed := minf(spd, dist_t * 1.6 + 0.04)
	if flee_t > 0.0:
		target_speed = spd
	var accel := 6.0 if flee_t > 0.0 else (0.6 if glide_k > 0.3 else 1.8)
	speed = lerpf(speed, target_speed, minf(1.0, dt * accel))
	# The current carries the fish a little too.
	var fl: Vector3 = world.flow_at(position)
	position += heading() * speed * dt + push + fl * dt * 0.35
	# The stirred volume shoves the fish (with a little inertia) and turns it:
	# horizontal flow swings the nose downstream, swirl pitches and rolls it.
	# Its own steering then brings it back.
	var fs: Vector4 = world.fluid_sample(position)
	var ff := Vector3(fs.x, fs.y, fs.z)
	fluid_drift = fluid_drift.lerp(ff * 0.85, minf(1.0, dt * 5.0))
	position += fluid_drift * dt
	var hf := Vector2(ff.x, ff.z)
	var fmag := ff.length()
	if hf.length() > 0.05 and flee_t <= 0.0:
		var fy := atan2(-hf.y, hf.x)
		var dyf := wrapf(fy - yaw, -PI, PI)
		var ts := dyf * clampf(hf.length() * 1.1, 0.0, 1.4) * dt * 2.8
		yaw += ts
		turn_rate += ts / maxf(dt, 0.0001) * 0.5
	if fmag > 0.02:
		# Swirls tumble it: the screen-plane curl pitches the nose round with the
		# vortex and rolls the body; its own steering rights it afterwards.
		pitch = clampf(pitch + fs.w * 0.45 * dt + ff.y * 0.8 * dt, -0.95, 0.95)
		roll = clampf(roll + fs.w * 0.6 * dt, -1.0, 1.0)

	position = world.clamp_inside(position, 0.0, top_free, size)
	# Fins trail in the water moving past them: current minus own motion.
	var rel_f := fl * 6.0 + ff * 2.6 - heading() * speed * 0.25
	var fl_local: Vector3 = basis.inverse() * rel_f
	flow_local = flow_local.lerp(fl_local.limit_length(0.8), minf(1.0, dt * 4.0))
	fin_mat.set_shader_parameter("flow", flow_local)

	roll = lerpf(roll, clampf(-turn_rate * 0.32, -0.6, 0.6), minf(1.0, dt * 3.0))
	var flick := flick_t / 0.35
	bend = lerpf(bend, clampf(turn_rate * 0.32, -0.55, 0.55), minf(1.0, dt * 4.0))
	# Happy wiggle after eating: a quick shimmy and a roll from side to side.
	var wig := wiggle_t / 0.9
	roll_fx = sin(life_t * 21.0) * 0.28 * wig * wig
	var beat := 3.2 + speed * 7.0 + absf(turn_rate) * 1.2 + flick * 22.0 + wig * 10.0
	phase += dt * beat * lerpf(1.0, 0.35, glide_k)
	_apply_transform()

	var amp := 0.07 + speed * 0.12 + absf(turn_rate) * 0.02
	if chew > 0.0:
		amp += 0.02
	amp = amp * lerpf(1.0, 0.25, glide_k) + flick * 0.22 + wig * 0.06
	for m in [body_mat, fin_mat]:
		m.set_shader_parameter("swim_phase", phase)
		m.set_shader_parameter("swim_amp", amp)
		m.set_shader_parameter("turn", bend + flick * 0.35 * sin(life_t * 30.0))
	fin_mat.set_shader_parameter("flutter", 0.8 + speed * 1.2)
	fin_time += dt * (0.85 + speed * 1.6 + absf(turn_rate) * 0.3) * lerpf(1.0, 0.5, glide_k)
	fin_mat.set_shader_parameter("fin_time", fin_time)
	# Pectorals flutter hardest while hovering (slow), relax while gliding.
	var hover := 1.0 - clampf(speed / (0.22 * size), 0.0, 1.0)
	var pect_amp := lerpf(0.9, 2.0, hover) * lerpf(1.0, 0.4, glide_k) + yawn_k * 0.8
	pect_time += dt * (3.3 + hover * 4.5)
	fin_mat.set_shader_parameter("pect_time", pect_time)
	fin_mat.set_shader_parameter("pect_amp", pect_amp)
	if eye_mat:
		eye_mat.set_shader_parameter("mouth_open", mouth_open)
	if shimmer > 0.0 or shimmer_was > 0.0:
		body_mat.set_shader_parameter("shimmer", shimmer)
		body_mat.set_shader_parameter("shimmer_time", life_t)
	shimmer_was = shimmer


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
	if flee_t > 0.0 or look_t > 0.0:
		return
	finger_pos = p
	finger_t = 4.0
	follow = false


## Press and hold: drift over, follow the finger and nibble at it.
## main.gd calls this a few times a second while the finger is held.
func follow_finger(p: Vector3) -> void:
	if flee_t > 0.0:
		return
	finger_pos = p
	finger_t = 0.6
	follow = true
	curious_t = 0.0
	sip_t = 0.0


## A sharp tap right next to the fish: dart away from it.
func startle(from: Vector3) -> void:
	if trust > 0.6:
		# It knows the finger by now: just a flinch.
		poke(from)
		return
	var d := position - from
	d.y *= 0.4
	d.z *= 0.5
	if d.length() < 0.05:
		d = Vector3(randf_range(-1, 1), 0, 0)
	flee_dir = d.normalized()
	flee_dur = 0.9
	flee_t = 0.9
	poked = false
	look_t = 0.0
	finger_t = 0.0
	curious_t = 0.0
	sip_t = 0.0
	follow = false


## A touch right on the fish: flinch with a tail flick and a sparkle, then turn
## to look at the finger. Each gentle touch makes it a little more familiar:
## the flinch gets smaller and it comes back to the finger.
func poke(from: Vector3) -> void:
	var d := position - from
	d.y *= 0.3
	d.z *= 0.4
	if d.length() < 0.05:
		d = -heading()
	flee_dir = d.normalized()
	flee_dur = lerpf(0.5, 0.18, trust)
	flee_t = flee_dur
	poked = true
	look_pos = from
	flick_t = 0.35
	shimmer = 1.0
	trust = minf(trust + 0.2, 1.0)
	finger_t = 0.0
	curious_t = 0.0
	sip_t = 0.0
	follow = false
	glide_t = 0.0


## Gentle ripples: come and have a look.
func curious(p: Vector3) -> void:
	if flee_t > 0.0 or finger_t > 0.0 or look_t > 0.0:
		return
	curious_pos = p + Vector3(randf_range(-0.3, 0.3), randf_range(-0.2, 0.1), randf_range(-0.2, 0.2))
	curious_t = 3.0


func _apply_transform() -> void:
	var fwd := heading().normalized()
	var up := (Vector3.UP - fwd * fwd.dot(Vector3.UP)).normalized()
	var side := fwd.cross(up)
	var b := Basis(fwd, up, side)
	b = b * Basis(Vector3.RIGHT, roll + roll_fx)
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


## Cross-section of the body at u (0 = nose, 1 = tail root).
## A ryukin: short blunt rounded head, a steep hump rising behind it so the
## head sits lower than the shoulder, a deep egg-shaped belly, a laterally
## compressed body and a short thick caudal peduncle.
static func _prof(o: Dictionary, u: float) -> Dictionary:
	# Rounded dome over the front so the snout is short, blunt and round.
	var d := sqrt(maxf(0.0, 1.0 - pow(1.0 - minf(u / 0.15, 1.0), 2.0)))
	var hd: float = o.head
	var top: float
	if u < 0.44:
		# Low head, then the back climbs steeply into the hump.
		top = hd * d + (o.h - hd) * smoothstep(0.07, 0.44, u)
	else:
		top = lerpf(o.ped + 0.015, o.h, pow(cos(PI * 0.5 * (u - 0.44) / 0.56), 0.8))
	var bot: float
	if u < 0.5:
		bot = hd * 1.05 * d + (o.hb - hd * 1.05) * pow(smoothstep(0.02, 0.5, u), 0.8)
	else:
		bot = lerpf(o.ped, o.hb, pow(cos(PI * 0.5 * (u - 0.5) / 0.5), 0.75))
	var wid: float
	if u < 0.42:
		wid = 0.105 * d + (o.w - 0.105) * smoothstep(0.04, 0.42, u)
	else:
		wid = lerpf(0.045, o.w, pow(cos(PI * 0.5 * (u - 0.42) / 0.58), 0.85))
	return {"x": 0.42 - u * 1.0, "top": top - 0.02, "bot": -bot - 0.02, "wid": wid}


## Surface point of the body at (u, height fraction sa in [-1,1]) on one side.
static func _surf(o: Dictionary, u: float, yf: float, side: float) -> Vector3:
	var q := _prof(o, u)
	var y: float = lerpf(-0.02, q.top, yf) if yf >= 0.0 else lerpf(-0.02, q.bot, -yf)
	var ca := sqrt(maxf(0.0, 1.0 - yf * yf))
	return Vector3(q.x, y, side * q.wid * ca)


static func _bell(s: float, pk: float) -> float:
	return pow(s / pk if s < pk else (1.0 - s) / (1.0 - pk), 0.7)


## Fin vertex colour encodes (type/4, side, layer) for the fin shader.
static func _fin_col(type: int, side: float, layer: float) -> Callable:
	var c := Color(type * 0.25, side * 0.5 + 0.5, layer, 1.0)
	return func(_s, _t): return c


static func _build_mesh(v: int) -> ArrayMesh:
	var look: Dictionary = LOOKS[v]
	var o: Dictionary = look.body
	var white := func(_s, _t): return Color.WHITE
	var zero2 := func(_s, _t): return Vector2.ZERO
	var uvst := func(s: float, t: float): return Vector2(s, t)

	# ---------------- body
	var body := Surf.new()
	var NI := maxi(int(64 * detail), 32)
	var NJ := maxi(int(44 * detail), 24)
	var body_f := func(u: float, a: float):
		var q := _prof(o, u)
		var ang: float = a * TAU
		var sa := sin(ang)
		var ca := cos(ang)
		var hgt: float = (q.top + 0.02) if sa >= 0.0 else (-(q.bot + 0.02))
		var y := hgt * sa - 0.02
		# Flat-sided, compressed flanks with a rounded back.
		var z: float = q.wid * ca * (1.0 - 0.1 * pow(absf(sa), 3.0))
		return Vector3(q.x, y, z)
	body.grid(NI, NJ, body_f, uvst, zero2, white, true)
	# Cap the tail root.
	var last := _prof(o, 1.0)
	var cap_c := body.verts.size()
	body.verts.append(Vector3(last.x - 0.005, -0.02, 0.0))
	body.uvs.append(Vector2(1.0, 0.5))
	body.uv2s.append(Vector2.ZERO)
	body.cols.append(Color.WHITE)
	var ring0 := NI * (NJ + 1)
	for j in NJ:
		body.idx.append_array([ring0 + j, cap_c, ring0 + j + 1])

	var eye_u := 0.15
	if look.tele:
		for side in [-1.0, 1.0]:
			var eg := _surf(o, eye_u + 0.02, 0.25, side)
			_sphere(body, eg + Vector3(0.0, 0.0, side * 0.06), Vector3(0.085, 0.085, 0.085), Vector3.ZERO, 16, 20)

	# ---------------- fins (all in one translucent surface)
	var fins := Surf.new()
	var tq := _prof(o, 0.97)
	for layer in [1.0, 0.0]:
		for side in [-1.0, 1.0]:
			var TL: float = 1.22 if layer == 0.0 else 1.0
			var sp: float = 1.0 if layer == 0.0 else 0.55
			var ph: float = side * 1.3 + layer * 2.1
			var tail_f := func(s: float, t: float):
				var ang: float = lerpf(0.98, -1.12, s)
				# Two lobes per side, split by a notch in the middle.
				var notch := 1.0 - 0.4 * exp(-pow((s - 0.5) / 0.11, 2.0))
				var lobe := 0.8 + 0.24 * sin(PI * s)
				var L: float = TL * notch * lobe
				var r: float = t * L
				var px := -cos(ang) * r
				var py := sin(ang) * r * 0.82 - 0.2 * t * t * TL
				var by: float = lerpf(tq.top * 0.85 + 0.01, tq.bot * 0.85 + 0.005, s)
				var pz: float = side * (0.08 + 0.3 * t) * r * sp
				pz += side * 0.03 * pow(t, 1.5) * sin(s * PI * 5.0 + side + layer)
				return Vector3(px + tq.x + 0.02, py + by, pz)
			var tail_uv2 := func(s: float, t: float): return Vector2(t, ph + s * 0.6)
			fins.grid(maxi(int(36 * detail), 18), maxi(int(26 * detail), 14), tail_f, uvst, tail_uv2, _fin_col(0, side, layer))
	# Dorsal: a tall sail.
	var dorsal_f := func(s: float, t: float):
		var b := _prof(o, lerpf(0.27, 0.72, s))
		var L := 0.6 * _bell(s, 0.16) + 0.02
		var r: float = t * L
		return Vector3(b.x - r * 0.5 - 0.06 * t * t, b.top - 0.012 + r * 0.86, 0.012 * sin(t * 3.0))
	var dorsal_uv2 := func(s: float, t: float): return Vector2(t, 0.5 + s)
	fins.grid(maxi(int(28 * detail), 14), maxi(int(18 * detail), 10), dorsal_f, uvst, dorsal_uv2, _fin_col(1, 1.0, 0.0))
	for side in [-1.0, 1.0]:
		# Anal pair.
		var anal_f := func(s: float, t: float):
			var b := _prof(o, lerpf(0.72, 0.88, s))
			var L := 0.38 * _bell(s, 0.3) + 0.02
			var r: float = t * L
			return Vector3(b.x - r * 0.62, b.bot + 0.012 - r * 0.78, side * (0.02 + r * 0.3))
		var anal_uv2 := func(s: float, t: float): return Vector2(t, 1.7 + side + s)
		fins.grid(14, 14, anal_f, uvst, anal_uv2, _fin_col(2, side, 0.0))
		# Pelvic pair.
		var pelvic_f := func(s: float, t: float):
			var b := _prof(o, lerpf(0.44, 0.53, s))
			var L := 0.32 * _bell(s, 0.25) + 0.02
			var r: float = t * L
			return Vector3(b.x - r * 0.55, b.bot + 0.04 - r * 0.8, side * (b.wid * 0.4 + r * 0.38))
		var pelvic_uv2 := func(s: float, t: float): return Vector2(t, 2.4 + side + s)
		fins.grid(12, 14, pelvic_f, uvst, pelvic_uv2, _fin_col(3, side, 0.0))
		# Pectoral pair, low behind the gill.
		var pect_f := func(s: float, t: float):
			var b0 := _surf(o, lerpf(0.21, 0.27, s), -0.55, side)
			var L := 0.25 * _bell(s, 0.3) + 0.02
			var r: float = t * L
			return b0 + Vector3(-r * 0.7, -r * 0.4, side * (-0.005 + r * 0.55))
		var pect_uv2 := func(s: float, t: float): return Vector2(t, 3.1 + side + s)
		fins.grid(12, 12, pect_f, uvst, pect_uv2, _fin_col(4, side, 0.0))

	# ---------------- eyes (vertex alpha 0 marks the wet highlight)
	var eyes := Surf.new()
	for side in [-1.0, 1.0]:
		if look.tele:
			var eg := _surf(o, eye_u + 0.02, 0.25, side)
			var ec := eg + Vector3(0.015, 0.004, side * 0.14)
			var ax := Vector3(0.15, 0.05, side).normalized()
			_sphere(eyes, ec, Vector3(0.066, 0.066, 0.05), ax, 18, 24, Color(0.08, 0.08, 0.1), 0.72, Color(0.36, 0.3, 0.2))
			_sphere(eyes, ec + Vector3(0.022, 0.03, side * 0.04), Vector3(0.011, 0.009, 0.006), Vector3.ZERO, 6, 8, Color(1, 1, 1, 0))
		else:
			var es := _surf(o, eye_u, 0.3, side)
			var ec2 := es + Vector3(0.0, 0.0, -side * 0.012)
			var ax2 := Vector3(0.25, 0.08, side).normalized()
			_sphere(eyes, ec2, Vector3(0.037, 0.037, 0.024), ax2, 18, 24, Color(0.9, 0.86, 0.82), 0.83, Color(0.92, 0.7, 0.28))
			_sphere(eyes, ec2 + Vector3(0.009, 0.012, side * 0.02), Vector3(0.0065, 0.0055, 0.004), Vector3.ZERO, 6, 8, Color(1, 1, 1, 0))

	# Mouth: a small rounded lip on the blunt front.
	var nose := _prof(o, 0.0)
	var lip: Color = Color(0.1, 0.09, 0.11) if look.dark > 0.5 else (look.base as Color).lerp(Color(0.96, 0.66, 0.66), 0.4)
	_sphere(eyes, Vector3(nose.x - 0.006, -0.03, 0.0), Vector3(0.016, 0.014, 0.026), Vector3.ZERO, 8, 12, lip)
	var slit: Color = Color(0.02, 0.02, 0.03) if look.dark > 0.5 else Color(0.45, 0.25, 0.3)
	_sphere(eyes, Vector3(nose.x + 0.006, -0.031, 0.0), Vector3(0.006, 0.003, 0.016), Vector3.ZERO, 6, 8, slit)

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, body.to_arrays())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, fins.to_arrays())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, eyes.to_arrays())
	mesh.custom_aabb = AABB(Vector3(-2.0, -1.3, -1.1), Vector3(2.6, 2.6, 2.2))
	return mesh


## Adds an ellipsoid using the same parameterisation (and so winding) as the body.
## When pupil_axis is non-zero the vertex colours paint a fish eye looking along it:
## black pupil, a gold iris ring, then the sclera colour.
static func _sphere(sf: Surf, c: Vector3, r: Vector3, pupil_axis: Vector3, ni: int, nj: int, sclera := Color(0.8, 0.78, 0.82), pupil_t := 0.8, iris := Color(0.85, 0.62, 0.24)) -> void:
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
		var ring := pupil_t - 0.3
		if d > ring:
			var k := (d - ring) / 0.3
			# Bright gold near the pupil fading to a darker rim.
			return iris.darkened(0.55).lerp(iris.lightened(0.15), pow(k, 0.7))
		if d > ring - 0.12:
			return iris.darkened(0.7).lerp(sclera, (ring - d) / 0.12)
		return sclera
	sf.grid(ni, nj, pos_f, uv_f, uv2_f, col_f, true)
