extends Node
## GPU heightfield water for the Compatibility renderer.
##
## Three tiny offscreen passes, all canvas_item shaders on a ColorRect:
##   * sim A / sim B (128x96): wave-equation ping-pong. Exactly one of them
##     renders per sim step (UPDATE_ONCE) and reads the other's texture.
##     State is packed 16-bit into RGBA8 so no float render targets are needed.
##   * out (128x96): decodes slope, height and a Jacobian caustic focus into one
##     linearly-filterable texture. The sim viewports are children of this one,
##     so Godot renders them first in the same frame.
##   * pattern (256x256): a tileable animated Voronoi caustic web.
## Disturbances are queued with splash() in world space and uploaded as a
## uniform array on the next step.

const SIM_SHADER := preload("res://shaders/sim_step.gdshader")
const OUT_SHADER := preload("res://shaders/sim_out.gdshader")
const PATTERN_SHADER := preload("res://shaders/caustic_pattern.gdshader")

const RES := Vector2i(128, 96)
const PATTERN_RES := 160  # was 256; it tiles, and is magnified smoothly anyway
const STEP_HZ := 60.0
const MAX_IMP := 16
const HEIGHT_SCALE := 0.05  # world units per sim unit

var sim_vp: Array[SubViewport] = []
var sim_mat: Array[ShaderMaterial] = []
var out_vp: SubViewport
var out_mat: ShaderMaterial
var pat_vp: SubViewport
var pat_mat: ShaderMaterial
var cur := 0
var steps := 0
var acc := 0.0
var time := 0.0
var queue: Array[Vector4] = []
## The caustic web drifts slowly: render it every `pattern_every` frames.
var pattern_every := 2
var frame := 0
## World rectangle covered by the sim: x0, z0, width, depth.
var rect := Rect2(-2.0, -1.6, 4.0, 2.8)


func _ready() -> void:
	out_mat = ShaderMaterial.new()
	out_mat.shader = OUT_SHADER
	out_vp = _make_vp(RES, out_mat)
	add_child(out_vp)
	for i in 2:
		var m := ShaderMaterial.new()
		m.shader = SIM_SHADER
		var v := _make_vp(RES, m)
		v.render_target_update_mode = SubViewport.UPDATE_ONCE
		out_vp.add_child(v)
		sim_vp.append(v)
		sim_mat.append(m)
	sim_mat[0].set_shader_parameter("prev", sim_vp[1].get_texture())
	sim_mat[1].set_shader_parameter("prev", sim_vp[0].get_texture())
	for m in sim_mat:
		m.set_shader_parameter("texel", Vector2(1.0 / RES.x, 1.0 / RES.y))
	out_mat.set_shader_parameter("texel", Vector2(1.0 / RES.x, 1.0 / RES.y))
	out_mat.set_shader_parameter("height_scale", HEIGHT_SCALE)
	pat_mat = ShaderMaterial.new()
	pat_mat.shader = PATTERN_SHADER
	pat_vp = _make_vp(Vector2i(PATTERN_RES, PATTERN_RES), pat_mat)
	pat_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
	pat_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(pat_vp)
	set_rect(rect)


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


func set_rect(r: Rect2) -> void:
	rect = r
	out_mat.set_shader_parameter("cell", Vector2(r.size.x / RES.x, r.size.y / RES.y))
	rect_changed.emit()


signal rect_changed


## (x0, z0, 1/width, 1/depth) for water_common.gdshaderinc.
func rect_uniform() -> Vector4:
	return Vector4(rect.position.x, rect.position.y, 1.0 / rect.size.x, 1.0 / rect.size.y)


## The decoded, filterable water texture (slope, height, caustic focus).
func texture() -> Texture2D:
	return out_vp.get_texture()


func pattern() -> Texture2D:
	return pat_vp.get_texture()


## Queue a disturbance at world (x, z). radius in world units; strength in sim
## units per step (negative = push the surface down, like a drop landing).
func splash(x: float, z: float, radius: float, strength: float) -> void:
	if queue.size() >= MAX_IMP * 2:
		return
	var px := (x - rect.position.x) / rect.size.x * RES.x
	var pz := (z - rect.position.y) / rect.size.y * RES.y
	if px < -4.0 or pz < -4.0 or px > RES.x + 4.0 or pz > RES.y + 4.0:
		return
	var rad := maxf(radius / rect.size.x * RES.x, 0.7)
	queue.append(Vector4(px, pz, rad, strength))


func _process(dt: float) -> void:
	time += dt
	frame += 1
	if frame % pattern_every == 0:
		pat_mat.set_shader_parameter("time", time)
		pat_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	acc += dt
	if acc < 1.0 / STEP_HZ * 0.98:
		return
	# One step per frame at most (single-threaded web); slower frame rates use a
	# larger (still stable) time step so ripples keep their real-world speed.
	var k := clampf(acc * STEP_HZ, 1.0, 1.25)
	acc = 0.0
	cur = 1 - cur
	var m := sim_mat[cur]
	m.set_shader_parameter("c2", 0.3 * k * k)
	m.set_shader_parameter("damping", pow(0.991, k))
	var n := mini(queue.size(), MAX_IMP)
	var arr := PackedVector4Array()
	arr.resize(MAX_IMP)
	# Merge overflow into the last slots so nothing is silently lost.
	for i in queue.size():
		var j := mini(i, MAX_IMP - 1)
		if i < MAX_IMP:
			arr[j] = queue[i]
		else:
			arr[j].w += queue[i].w * 0.5
	queue.clear()
	m.set_shader_parameter("imp", arr)
	m.set_shader_parameter("imp_n", n)
	m.set_shader_parameter("reset", steps < 2)
	steps += 1
	sim_vp[cur].render_target_update_mode = SubViewport.UPDATE_ONCE
	out_mat.set_shader_parameter("sim", sim_vp[cur].get_texture())
