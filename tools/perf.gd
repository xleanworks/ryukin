extends SceneTree
## Fixed-workload frame timer (not part of the game).
##   xvfb-run godot --path . --rendering-driver opengl3 --resolution 540x960 \
##       --script res://tools/perf.gd -- [--phase=stir|idle] [--quality=high|low]
## Warms up, then times N frames of either a calm tank (idle) or a continuous
## circular stir with a tap every half second (stir). Prints the mean / p95
## frame time, the mean process time, draw calls and how many offscreen
## passes (SubViewports) rendered per frame.

var main: Node3D
var frames := 0
var phase := "stir"
var quality := ""
var times: Array[float] = []
var proc: Array[float] = []
var last := 0
var vps: Array[SubViewport] = []
var pass_sum := 0
var draw_sum := 0
const WARM := 50
const N := 120


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--phase="):
			phase = a.substr(8)
		elif a.begins_with("--quality="):
			quality = a.substr(10)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://settings.cfg"))
	seed(7)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)


func _collect(n: Node) -> void:
	if n is SubViewport:
		vps.append(n)
	for c in n.get_children():
		_collect(c)


func _active_passes() -> int:
	var c := 0
	for v in vps:
		if not is_instance_valid(v):
			continue
		var m := v.render_target_update_mode
		if m == SubViewport.UPDATE_ALWAYS or m == SubViewport.UPDATE_ONCE:
			c += 1
		elif m == SubViewport.UPDATE_WHEN_VISIBLE or m == SubViewport.UPDATE_WHEN_PARENT_VISIBLE:
			c += 1
	return c


func _process(_delta: float) -> bool:
	frames += 1
	var now := Time.get_ticks_usec()
	if frames == 1 and quality != "" and main.has_method("set_quality"):
		main.set_quality(quality)
	if frames == WARM - 1:
		_collect(root)
	var vs := root.get_visible_rect().size
	if phase == "stir" and frames > 30:
		var k := frames * 0.09
		var sp := vs * 0.5 + Vector2(cos(k), sin(k)) * vs.x * 0.25
		var rel := Vector2(-sin(k), cos(k)) * vs.x * 0.25 * 0.09
		main.is_down = true
		main.drag_at(sp, rel)
		if frames % 30 == 0:
			main.tap(Vector2(vs.x * (0.3 + 0.4 * randf()), vs.y * (0.3 + 0.4 * randf())), 1.0)
	if frames > WARM:
		times.append((now - last) / 1000.0)
		proc.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		pass_sum += _active_passes()
		draw_sum += int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	last = now
	if frames >= WARM + N:
		var s := times.duplicate()
		s.sort()
		var mean := 0.0
		for x in s:
			mean += x
		mean /= s.size()
		var pm := 0.0
		for x in proc:
			pm += x
		pm /= proc.size()
		print("PERF phase=%s quality=%s frame_mean=%.2fms p95=%.2fms process=%.2fms passes/frame=%.1f draws/frame=%.0f" % [
			phase, quality if quality != "" else "default", mean, s[int(s.size() * 0.95)], pm,
			float(pass_sum) / N, float(draw_sum) / N])
		quit()
	return false
