extends Node
## Screen-space "stable fluids" for the volume you can touch anywhere.
##
## A coarse 2D velocity + dye field covering the whole viewport as seen through
## the glass. Everything is canvas_item shaders on ColorRects in RGBA8
## SubViewports (16-bit fixed point packed in two bytes, like water_sim.gd), so
## it runs on the Compatibility renderer / WebGL2 with no float targets.
##
## One frame = a chain of passes, each a SubViewport nested inside the next so
## Godot renders the innermost first (children before parents):
##
##   down  <  out  <  dye_b  <  dye_a  <  vel_b  <  p[N-1] < ... < p[0]  <  vel_a
##
##   vel_a   advect last frame's velocity (vel_b), vorticity confinement, splats, damping
##   p[i]    Jacobi pressure iterations (p[0] warm-starts from last frame's p[N-1])
##   vel_b   projection: v - grad p   (the velocity state)
##   dye_a   advect + splat + fade the dye (reads last frame's dye_b)
##   dye_b   copy of dye_a (a target cannot read itself)
##   out     filterable decode: RG velocity, B curl, A dye  -> fluid_post.gdshader
##   down    24x40 box downsample of out, read back to the CPU every few frames
##
## A pass that "reads a later pass" sees that pass's previous frame, which is
## exactly the ping-pong. Splats (touch, tap, fish wakes) are queued in screen
## pixels and uploaded as uniform arrays once per frame.

const ADVECT_SHADER := preload("res://shaders/fluid_advect.gdshader")
const JACOBI_SHADER := preload("res://shaders/fluid_jacobi.gdshader")
const PROJECT_SHADER := preload("res://shaders/fluid_project.gdshader")
const DYE_SHADER := preload("res://shaders/fluid_dye.gdshader")
const COPY_SHADER := preload("res://shaders/fluid_copy.gdshader")
const OUT_SHADER := preload("res://shaders/fluid_out.gdshader")
const DOWN_SHADER := preload("res://shaders/fluid_down.gdshader")

const RES := Vector2i(96, 160)       # portrait grid
const DOWN := Vector2i(24, 40)       # CPU readback grid
const JACOBI := 10
const VMAX := 150.0                  # cells / s represented by a normalised 1.0
const OUT_GAIN := 2.0                # must match fluid_out.gdshader
const CURL_GAIN := 3.0
const P_RANGE := 24.0
const MAX_SPLATS := 16
const READBACK_EVERY := 2            # frames between CPU readbacks
const SETTLE := 1.9                  # velocity damping rate (1/s): calm in ~2.5 s
const DYE_FADE := 1.5                # dye fade rate (1/s)

var vel_a: SubViewport
var vel_b: SubViewport
var pres: Array[SubViewport] = []
var dye_a: SubViewport
var dye_b: SubViewport
var out_vp: SubViewport
var down_vp: SubViewport
var m_adv: ShaderMaterial
var m_jac: Array[ShaderMaterial] = []
var m_proj: ShaderMaterial
var m_dye: ShaderMaterial
var m_out: ShaderMaterial

var queue: Array = []  # [Vector4 a, Vector4 b] in cell units
var steps := 0
var frame := 0
var screen_size := Vector2(1080, 1920)
var readback_ok := true
## Latest CPU copy of the downsampled field (RGBA8, DOWN.x * DOWN.y * 4 bytes).
var cpu := PackedByteArray()
## Largest |velocity| (normalised * OUT_GAIN) and dye in the last readback.
var max_vel := 0.0
var max_dye := 0.0
var last_splat_t := -100.0
var time := 0.0


func _ready() -> void:
	var texel := Vector2(1.0 / RES.x, 1.0 / RES.y)
	# Build from the outermost pass inward, nesting each inside the previous.
	var m_down := _mat(DOWN_SHADER)
	m_down.set_shader_parameter("src_texel", texel)
	down_vp = _make_vp(DOWN, m_down)
	add_child(down_vp)
	m_out = _mat(OUT_SHADER)
	out_vp = _make_vp(RES, m_out)
	down_vp.add_child(out_vp)
	var m_copy := _mat(COPY_SHADER)
	dye_b = _make_vp(RES, m_copy)
	out_vp.add_child(dye_b)
	m_dye = _mat(DYE_SHADER)
	dye_a = _make_vp(RES, m_dye)
	dye_b.add_child(dye_a)
	m_proj = _mat(PROJECT_SHADER)
	vel_b = _make_vp(RES, m_proj)
	dye_a.add_child(vel_b)
	var parent: Node = vel_b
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

	for m in [m_adv, m_proj, m_dye, m_out] + m_jac:
		m.set_shader_parameter("texel", texel)
	m_adv.set_shader_parameter("vel", vel_b.get_texture())
	for i in JACOBI:
		m_jac[i].set_shader_parameter("vel", vel_a.get_texture())
		m_jac[i].set_shader_parameter("pres", pres[(i + JACOBI - 1) % JACOBI].get_texture())
		m_jac[i].set_shader_parameter("p_range", P_RANGE)
		m_jac[i].set_shader_parameter("warm", 0.85 if i == 0 else 1.0)
	m_proj.set_shader_parameter("vel", vel_a.get_texture())
	m_proj.set_shader_parameter("pres", pres[JACOBI - 1].get_texture())
	m_proj.set_shader_parameter("p_range", P_RANGE)
	m_dye.set_shader_parameter("vel", vel_b.get_texture())
	m_dye.set_shader_parameter("dye", dye_b.get_texture())
	m_copy.set_shader_parameter("src", dye_a.get_texture())
	m_out.set_shader_parameter("vel", vel_b.get_texture())
	m_out.set_shader_parameter("dye", dye_b.get_texture())
	m_out.set_shader_parameter("out_gain", OUT_GAIN)
	m_out.set_shader_parameter("curl_gain", CURL_GAIN)
	m_down.set_shader_parameter("src", out_vp.get_texture())
	cpu.resize(DOWN.x * DOWN.y * 4)
	cpu.fill(128)
	for i in DOWN.x * DOWN.y:
		cpu[i * 4 + 3] = 0
	# The dummy renderer used by --headless has no pixels to read back.
	readback_ok = DisplayServer.get_name() != "headless"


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
	if dye > 0.0 or vel_px.length() > 200.0 or absf(radial) > 100.0:
		last_splat_t = time


func _process(dt: float) -> void:
	time += dt
	frame += 1
	var dtc := clampf(dt, 1.0 / 120.0, 1.0 / 20.0)
	m_adv.set_shader_parameter("dt_cells", VMAX * dtc)
	m_dye.set_shader_parameter("dt_cells", VMAX * dtc)
	m_adv.set_shader_parameter("damping", exp(-SETTLE * dtc))
	m_dye.set_shader_parameter("decay", exp(-DYE_FADE * dtc))
	m_adv.set_shader_parameter("vorticity", 0.12 * dtc * 60.0)
	var reset := steps < 3
	m_adv.set_shader_parameter("reset", reset)
	m_dye.set_shader_parameter("reset", reset)
	for m in m_jac:
		m.set_shader_parameter("reset", reset)
	steps += 1
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	a.resize(MAX_SPLATS)
	b.resize(MAX_SPLATS)
	for i in queue.size():
		a[i] = queue[i][0]
		b[i] = queue[i][1]
	for m in [m_adv, m_dye]:
		m.set_shader_parameter("splat_a", a)
		m.set_shader_parameter("splat_b", b)
		m.set_shader_parameter("splat_n", queue.size())
	queue.clear()
	if readback_ok and frame % READBACK_EVERY == 0 and steps > 4:
		_readback()


func _readback() -> void:
	var img := down_vp.get_texture().get_image()
	if img == null or img.is_empty():
		return
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != DOWN.x or img.get_height() != DOWN.y:
		return
	cpu = img.get_data()
	var mv := 0.0
	var md := 0.0
	for i in DOWN.x * DOWN.y:
		var vx := (cpu[i * 4] - 127.5) / 127.5
		var vy := (cpu[i * 4 + 1] - 127.5) / 127.5
		mv = maxf(mv, vx * vx + vy * vy)
		md = maxf(md, cpu[i * 4 + 3] / 255.0)
	max_vel = sqrt(mv)
	max_dye = md


## Is anything visibly moving? (The screen warp is skipped when not.)
func active() -> bool:
	return max_vel > 0.05 or max_dye > 0.01 or time - last_splat_t < 0.4


## Bilinear sample of the CPU copy at screen uv (0..1).
## Returns (vx, vy) in screen pixels / s and z = curl (1/s, screen orientation, y down).
func sample(uv: Vector2) -> Vector3:
	var px := clampf(uv.x * DOWN.x - 0.5, 0.0, DOWN.x - 1.001)
	var py := clampf(uv.y * DOWN.y - 0.5, 0.0, DOWN.y - 1.001)
	var ix := int(px)
	var iy := int(py)
	var fx := px - ix
	var fy := py - iy
	var r := Vector3.ZERO
	for k in 4:
		var ox := k & 1
		var oy := k >> 1
		var w := (fx if ox == 1 else 1.0 - fx) * (fy if oy == 1 else 1.0 - fy)
		var o := ((iy + oy) * DOWN.x + ix + ox) * 4
		r += Vector3(cpu[o] - 127.5, cpu[o + 1] - 127.5, cpu[o + 2] - 127.5) * w
	r /= 127.5
	# Undo the out-pass gains: normalised -> cells / s -> pixels / s.
	var vx := r.x / OUT_GAIN * VMAX * screen_size.x / RES.x
	var vy := r.y / OUT_GAIN * VMAX * screen_size.y / RES.y
	var curl := r.z / CURL_GAIN * VMAX  # 1 / s
	# 8-bit dead zone.
	if absf(r.x) < 0.012:
		vx = 0.0
	if absf(r.y) < 0.012:
		vy = 0.0
	if absf(r.z) < 0.012:
		curl = 0.0
	return Vector3(vx, vy, curl)
