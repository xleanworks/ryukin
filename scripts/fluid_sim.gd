extends Node
## Screen-space "stable fluids" for the volume you can touch anywhere.
##
## Two copies of the same flow, fed by the same splats:
##   * the GPU sim (96 x 160) draws it: canvas_item shaders on ColorRects in
##     RGBA8 SubViewports (16-bit fixed point packed in two bytes), so it runs
##     on the Compatibility renderer / WebGL2 with no float targets;
##   * a coarse CPU sim (scripts/cpu_fluid.gd, 20 x 34) is what fish, fins,
##     petals, bubbles, food and motes feel. There is no GPU -> CPU readback
##     any more (it stalled the GPU every other frame).
##
## One GPU step = a chain of passes, each a SubViewport nested inside the next
## so Godot renders the innermost first (children before parents):
##
##   out  <  dye_a  <  dye_b  <  vel_b  <  p[N-1] < ... < p[0]  <  vel_a
##
##   vel_a   advect last step's velocity (vel_b), vorticity confinement, splats, damping
##   p[i]    Jacobi pressure iterations (p[0] warm-starts from last step's p[N-1])
##   vel_b   projection: v - grad p   (the velocity state)
##   dye_a / dye_b  ping-pong: the one that renders reads the other (no copy pass)
##   out     filterable decode: RG velocity, B curl, A dye  -> fluid_post.gdshader
##
## When the water is calm the whole chain is cleared once and then switched to
## UPDATE_DISABLED: zero passes and zero cost until the next touch.

const CpuFluid := preload("res://scripts/cpu_fluid.gd")
const ADVECT_SHADER := preload("res://shaders/fluid_advect.gdshader")
const JACOBI_SHADER := preload("res://shaders/fluid_jacobi.gdshader")
const PROJECT_SHADER := preload("res://shaders/fluid_project.gdshader")
const DYE_SHADER := preload("res://shaders/fluid_dye.gdshader")
const OUT_SHADER := preload("res://shaders/fluid_out.gdshader")

const RES := Vector2i(96, 160)       # portrait grid
const CPU_RES := Vector2i(20, 34)    # coupling grid
const JACOBI := 6
const VMAX := 150.0                  # cells / s represented by a normalised 1.0
const OUT_GAIN := 2.0                # must match fluid_out.gdshader
const CURL_GAIN := 3.0
const P_RANGE := 24.0
const MAX_SPLATS := 32
const SETTLE := 1.5                  # velocity damping rate (1/s): swirls linger ~3 s
const DYE_FADE := 1.3                # dye fade rate (1/s)
const CALM_HOLD := 0.5               # s of calm before the GPU chain sleeps

var vel_a: SubViewport
var vel_b: SubViewport
var pres: Array[SubViewport] = []
var dye_vp: Array[SubViewport] = []
var out_vp: SubViewport
var m_adv: ShaderMaterial
var m_jac: Array[ShaderMaterial] = []
var m_proj: ShaderMaterial
var m_dye: Array[ShaderMaterial] = []
var m_out: ShaderMaterial
var chain: Array[SubViewport] = []

var cpu: RefCounted
var queue: Array = []  # [Vector4 a, Vector4 b] in GPU cell units
var steps := 0
var frame := 0
var screen_size := Vector2(1080, 1920)
## Kept for older callers / tools: there is no readback, the CPU mirror is always valid.
var readback_ok := true
var max_vel := 0.0
var max_dye := 0.0
var dye_level := 0.0   # CPU estimate of the strongest dye left on the GPU
var last_splat_t := -100.0
var time := 0.0
var running := true
var calm_t := 0.0
var clear_frames := 0
var dye_cur := 0
var sleep_next := false
## Quality: GPU step every `gpu_every` frames, CPU step every `cpu_every` frames.
var gpu_every := 1
var cpu_every := 2
var gpu_acc := 0.0
var cpu_acc := 0.0
var vorticity := 0.2
## Pass counter for the perf tools (GPU passes queued this frame).
var passes_this_frame := 0


func _ready() -> void:
	cpu = CpuFluid.new(CPU_RES.x, CPU_RES.y)
	cpu.iters = 5
	cpu.settle = SETTLE
	var texel := Vector2(1.0 / RES.x, 1.0 / RES.y)
	m_out = _mat(OUT_SHADER)
	out_vp = _make_vp(RES, m_out)
	add_child(out_vp)
	var parent: Node = out_vp
	for i in 2:
		var m := _mat(DYE_SHADER)
		var v := _make_vp(RES, m)
		parent.add_child(v)
		parent = v
		dye_vp.append(v)
		m_dye.append(m)
	m_proj = _mat(PROJECT_SHADER)
	vel_b = _make_vp(RES, m_proj)
	parent.add_child(vel_b)
	parent = vel_b
	pres.resize(JACOBI)
	m_jac.resize(JACOBI)
	for k in JACOBI:
		var i := JACOBI - 1 - k
		var m := _mat(JACOBI_SHADER)
		var v := _make_vp(RES, m)
		parent.add_child(v)
		parent = v
		pres[i] = v
		m_jac[i] = m
	m_adv = _mat(ADVECT_SHADER)
	vel_a = _make_vp(RES, m_adv)
	parent.add_child(vel_a)
	chain = [vel_a]
	chain.append_array(pres)
	chain.append(vel_b)
	chain.append(out_vp)

	for m in [m_adv, m_proj, m_out] + m_jac + m_dye:
		m.set_shader_parameter("texel", texel)
	m_adv.set_shader_parameter("vel", vel_b.get_texture())
	for i in JACOBI:
		m_jac[i].set_shader_parameter("vel", vel_a.get_texture())
		m_jac[i].set_shader_parameter("pres", pres[(i + JACOBI - 1) % JACOBI].get_texture())
		m_jac[i].set_shader_parameter("p_range", P_RANGE)
		m_jac[i].set_shader_parameter("warm", 0.9 if i == 0 else 1.0)
	m_proj.set_shader_parameter("vel", vel_a.get_texture())
	m_proj.set_shader_parameter("pres", pres[JACOBI - 1].get_texture())
	m_proj.set_shader_parameter("p_range", P_RANGE)
	for i in 2:
		m_dye[i].set_shader_parameter("vel", vel_b.get_texture())
		m_dye[i].set_shader_parameter("dye", dye_vp[1 - i].get_texture())
	m_out.set_shader_parameter("vel", vel_b.get_texture())
	m_out.set_shader_parameter("dye", dye_vp[0].get_texture())
	m_out.set_shader_parameter("out_gain", OUT_GAIN)
	m_out.set_shader_parameter("curl_gain", CURL_GAIN)
	# Start with a few clearing steps, then sleep until the first touch.
	clear_frames = 3


func _mat(sh: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


func _make_vp(res: Vector2i, mat: ShaderMaterial) -> SubViewport:
	var v := SubViewport.new()
	v.size = res
	v.transparent_bg = true
	v.disable_3d = true
	v.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	v.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	v.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	var r := ColorRect.new()
	r.size = Vector2(res)
	r.material = mat
	v.add_child(r)
	return v


## Decoded, filterable fluid texture (RG velocity, B curl, A dye).
func texture() -> Texture2D:
	return out_vp.get_texture()


## Queue a splat at screen position sp (pixels of the visible rect).
##   vel_px: velocity to add, screen pixels / s
##   radius_px: gaussian radius in screen pixels
##   radial / swirl: outward push / spin, screen pixels / s at one radius
##   dye: lens "thickness" added at the centre (0..1)
func splat(sp: Vector2, vel_px: Vector2, radius_px: float, radial := 0.0, swirl := 0.0, dye := 0.0) -> void:
	var cx := RES.x / screen_size.x  # cells per pixel
	var cy := RES.y / screen_size.y
	var a := Vector4(sp.x * cx, sp.y * cy, maxf(radius_px * cx, 1.2), dye)
	var b := Vector4(vel_px.x * cx / VMAX, vel_px.y * cy / VMAX, radial * cx / VMAX, swirl * cx / VMAX)
	if a.x < -a.z or a.y < -a.z or a.x > RES.x + a.z or a.y > RES.y + a.z:
		return
	var strong := dye > 0.0 or vel_px.length() > 200.0 or absf(radial) > 100.0 or absf(swirl) > 100.0
	if not strong and not running:
		# Faint pushes (fish wakes) do not wake a sleeping tank.
		return
	# The CPU mirror gets the same push in its own (coarser) cells.
	var qx := CPU_RES.x / screen_size.x
	var qy := CPU_RES.y / screen_size.y
	cpu.splat(sp.x * qx, sp.y * qy, maxf(radius_px * qx, 0.6),
		vel_px.x * qx, vel_px.y * qy, radial * qx, swirl * qx)
	if strong:
		last_splat_t = time
		dye_level = minf(dye_level + dye, 1.0)
		_wake()
	if queue.size() >= MAX_SPLATS:
		# Merge into the nearest queued splat so nothing is lost.
		var best := 0
		var bd := 1e9
		for i in queue.size():
			var d: float = Vector2(queue[i][0].x, queue[i][0].y).distance_squared_to(Vector2(a.x, a.y))
			if d < bd:
				bd = d
				best = i
		queue[best][1] += b
		queue[best][0].w += a.w
		return
	queue.append([a, b])


func _wake() -> void:
	calm_t = 0.0
	clear_frames = 0
	sleep_next = false
	if running:
		return
	running = true
	for v in chain:
		v.render_target_update_mode = SubViewport.UPDATE_ALWAYS


func _sleep() -> void:
	running = false
	for v in chain:
		v.render_target_update_mode = SubViewport.UPDATE_DISABLED
	for v in dye_vp:
		v.render_target_update_mode = SubViewport.UPDATE_DISABLED
	cpu.reset()
	max_vel = 0.0


func _process(dt: float) -> void:
	time += dt
	frame += 1
	passes_this_frame = 0
	dye_level = maxf(dye_level * exp(-DYE_FADE * dt) - 0.0015 * dt * 60.0, 0.0)

	# CPU mirror (cheap, lower rate).
	cpu_acc += dt
	if frame % cpu_every == 0:
		if running or cpu.max_speed > 0.01:
			cpu.vort = vorticity * 4.0
			cpu.step(minf(cpu_acc, 0.1))
		cpu_acc = 0.0
	# Normalised like the old readback (|v| / VMAX * OUT_GAIN in GPU cells).
	max_vel = cpu.max_speed * (RES.x / float(CPU_RES.x)) / VMAX * OUT_GAIN
	max_dye = dye_level

	if sleep_next:
		sleep_next = false
		_sleep()
	if not running:
		return
	if active():
		calm_t = 0.0
	else:
		calm_t += dt
		if calm_t > CALM_HOLD and clear_frames == 0:
			clear_frames = 3  # three reset steps zero every target, then sleep
	gpu_acc += dt
	var step_now := frame % gpu_every == 0 or clear_frames > 0
	for v in chain:
		v.render_target_update_mode = SubViewport.UPDATE_ALWAYS if step_now else SubViewport.UPDATE_DISABLED
	if not step_now:
		dye_vp[0].render_target_update_mode = SubViewport.UPDATE_DISABLED
		dye_vp[1].render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	var sdt := clampf(gpu_acc, 1.0 / 120.0, 1.0 / 15.0)
	gpu_acc = 0.0
	var reset := clear_frames > 0
	if reset:
		clear_frames -= 1
		if clear_frames == 0:
			sleep_next = true  # this frame clears; the next one sleeps
	# Dye ping-pong: dye_vp[dye_cur] renders, reading the other.
	dye_cur = 1 - dye_cur
	dye_vp[dye_cur].render_target_update_mode = SubViewport.UPDATE_ALWAYS
	dye_vp[1 - dye_cur].render_target_update_mode = SubViewport.UPDATE_DISABLED
	var md: ShaderMaterial = m_dye[dye_cur]
	m_out.set_shader_parameter("dye", dye_vp[dye_cur].get_texture())
	m_adv.set_shader_parameter("dt_cells", VMAX * sdt)
	md.set_shader_parameter("dt_cells", VMAX * sdt)
	m_adv.set_shader_parameter("damping", exp(-SETTLE * sdt))
	md.set_shader_parameter("decay", exp(-DYE_FADE * sdt))
	md.set_shader_parameter("fade_lin", 0.0015 * sdt * 60.0)
	m_adv.set_shader_parameter("vorticity", vorticity * sdt * 60.0)
	m_adv.set_shader_parameter("reset", reset)
	md.set_shader_parameter("reset", reset)
	for m in m_jac:
		m.set_shader_parameter("reset", reset)
	steps += 1
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	a.resize(MAX_SPLATS)
	b.resize(MAX_SPLATS)
	var n := 0 if reset else queue.size()
	for i in n:
		a[i] = queue[i][0]
		b[i] = queue[i][1]
	for m in [m_adv, md]:
		m.set_shader_parameter("splat_a", a)
		m.set_shader_parameter("splat_b", b)
		m.set_shader_parameter("splat_n", n)
	queue.clear()
	passes_this_frame = chain.size() + 1


## Is anything visibly moving? (The screen warp is skipped when not.)
func active() -> bool:
	return max_vel > 0.05 or dye_level > 0.006 or time - last_splat_t < 0.4


## Is the warp worth drawing this frame?
func visible_now() -> bool:
	return running and clear_frames == 0 and (active() or calm_t < 0.25)


## Velocity at screen uv (0..1) from the CPU mirror.
## Returns (vx, vy) in screen pixels / s and z = curl (1/s, screen orientation, y down).
func sample(uv: Vector2) -> Vector3:
	if cpu.max_speed < 0.005:
		return Vector3.ZERO
	var r: Vector3 = cpu.sample(uv.x * CPU_RES.x, uv.y * CPU_RES.y)
	return Vector3(r.x * screen_size.x / CPU_RES.x, r.y * screen_size.y / CPU_RES.y, r.z)
