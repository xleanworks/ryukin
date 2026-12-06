extends SceneTree
## Screenshot helper (not part of the game).
##   godot --path . --rendering-driver opengl3 --script res://tools/capture.gd -- \
##       --out=/tmp/shot.png --wait=3.0 --scenario=default
## Scenarios: default, calm, feed, ripple, rain, below, night, night_ripple,
##            startle, settings, many, closeup_white, closeup_black, closeup_calico,
##            closeup_ripple, swirl, night_swirl, swirl_tap,
##            poke (gentle touches on a fish, the last one at wait - 0.25 s),
##            hold (finger pressed and held mid-tank from t = 0.8 s),
##            frenzy (three pinches of food near the fish, racing for it),
##            swipe / night_swipe (one fast swipe at t = 2.0-2.18 s),
##            stir (three circular loops t = 1.5-3.5 s), two_finger (t = 1.8-3.2 s)
## The swirl scenarios drag a finger in loops mid-screen from t = 2.0 s to
## 3.1 s, so --wait=1.9 is "before", ~3.0 "during", ~3.8 "after" and ~6.5 calm.
## --fluid=/path.png also saves the decoded fluid texture.

var t := 0.0
var frames := 0
var out_path := "user://shot.png"
var wait := 3.0
var scenario := "default"
var main: Node3D
var did := {}
var fluid_path := ""
var last_sp := Vector2.ZERO


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_path = a.substr(6)
		elif a.begins_with("--wait="):
			wait = float(a.substr(7))
		elif a.begins_with("--fluid="):
			fluid_path = a.substr(8)
		elif a.begins_with("--scenario="):
			scenario = a.substr(11)
	# Start from default settings so earlier captures do not leak in.
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://settings.cfg"))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	if main.snd:
		main.snd.start()


func _once(key: String) -> bool:
	if did.has(key):
		return false
	did[key] = true
	return true


func _process(delta: float) -> bool:
	t += delta
	frames += 1
	var vs := root.get_visible_rect().size
	match scenario:
		"feed":
			if t > 0.3 and _once("food"):
				main.drop_food(Vector2(vs.x * 0.5, vs.y * 0.35))
		"many":
			if _once("add"):
				for i in 3:
					main.add_fish()
		"settings":
			if _once("open"):
				main.open_settings()
				main.set_fps_overlay(true)
		"night":
			if _once("night"):
				main.apply_water(4)
		"ripple", "night_ripple":
			if scenario == "night_ripple" and _once("night"):
				main.apply_water(4)
			# A fast drag across the tank, then a couple of taps.
			if t > wait - 1.8 and t < wait - 0.9:
				var k := (t - (wait - 1.8)) / 0.9
				main.drag_at(Vector2(vs.x * (0.15 + k * 0.7), vs.y * 0.45), Vector2(45, -8))
			if t > wait - 1.2 and _once("tap1"):
				main.tap(Vector2(vs.x * 0.3, vs.y * 0.7))
			if t > wait - 0.7 and _once("tap2"):
				main.tap(Vector2(vs.x * 0.72, vs.y * 0.3))
		"swirl", "night_swirl", "swirl_tap":
			if scenario == "night_swirl" and _once("night"):
				main.apply_water(4)
			var t0 := 2.0
			var dur := 1.1
			if t > t0 and t < t0 + dur:
				# A loop and a half around the middle of the tank, widening.
				var k := (t - t0) / dur
				var ang := -PI * 0.5 + k * TAU * 1.5
				var rad := vs.x * (0.16 + 0.1 * k)
				var sp := Vector2(vs.x * 0.5, vs.y * 0.5) + Vector2(cos(ang), sin(ang)) * rad
				if _once("down"):
					last_sp = sp
				main.is_down = true
				main.drag_at(sp, sp - last_sp)
				last_sp = sp
			elif t >= t0 + dur and _once("up"):
				main.is_down = false
			if scenario == "swirl_tap" and t > t0 + dur + 0.25 and _once("tap"):
				main.tap(Vector2(vs.x * 0.35, vs.y * 0.68))
		"swipe", "night_swipe":
			# One fast swipe across the tank (0.18 s), finger lifted at the end.
			if scenario == "night_swipe" and _once("night"):
				main.apply_water(4)
			var t0 := 2.0
			var dur := 0.18
			if t > t0 and t < t0 + dur:
				var k := (t - t0) / dur
				var sp := Vector2(vs.x * (0.12 + 0.76 * k), vs.y * (0.5 - 0.08 * k))
				if _once("down"):
					last_sp = sp
				main.is_down = true
				main.drag_at(sp, sp - last_sp)
				last_sp = sp
			elif t >= t0 + dur and _once("up"):
				main.is_down = false
		"stir":
			# A steady circular stir for 2 s (three loops), then let go.
			var t0 := 1.5
			var dur := 2.0
			if t > t0 and t < t0 + dur:
				var k := (t - t0) / dur
				var ang := k * TAU * 3.0
				var sp := Vector2(vs.x * 0.5, vs.y * 0.52) + Vector2(cos(ang), sin(ang)) * vs.x * 0.24
				if _once("down"):
					last_sp = sp
				main.is_down = true
				main.drag_at(sp, sp - last_sp)
				last_sp = sp
			elif t >= t0 + dur and _once("up"):
				main.is_down = false
		"two_finger":
			# Two fingers circling in opposite directions (finger 0 + finger 1).
			var t0 := 1.8
			var dur := 1.4
			if t > t0 and t < t0 + dur:
				var k := (t - t0) / dur
				var ang := k * TAU * 1.5
				var c0 := Vector2(vs.x * 0.3, vs.y * 0.42)
				var c1 := Vector2(vs.x * 0.7, vs.y * 0.62)
				var sp0 := c0 + Vector2(cos(ang), sin(ang)) * vs.x * 0.14
				var sp1 := c1 + Vector2(cos(-ang + PI), sin(-ang + PI)) * vs.x * 0.14
				if _once("down"):
					last_sp = sp0
					main.finger_down(1, sp1)
					did["p1"] = sp1
				main.is_down = true
				main.drag_at(sp0, sp0 - last_sp)
				main.finger_move(1, sp1, sp1 - (did["p1"] as Vector2))
				did["p1"] = sp1
				last_sp = sp0
			elif t >= t0 + dur and _once("up"):
				main.is_down = false
				main.finger_up(1, did["p1"])
		"poke":
			for k in [1.7, 1.0, 0.25]:
				if t > wait - k and _once("poke%s" % k) and main.fish.size() > 0:
					var f = main.fish[0]
					var sp: Vector2 = main.camera.unproject_position(f.position)
					main.press(sp)
					main.release(sp)
					main.last_tap_time = -10.0
		"hold":
			if t > 0.8 and _once("press"):
				main.press(Vector2(vs.x * 0.5, vs.y * 0.52))
		"frenzy":
			for k in [0.4, 0.9, 1.4]:
				if t > k and _once("feed%s" % k):
					var c: Vector3 = main.fish[0].position if main.fish.size() > 0 else Vector3.ZERO
					var sp2: Vector2 = main.camera.unproject_position(c)
					main.drop_food(Vector2(clampf(sp2.x + randf_range(-120, 120), 100, vs.x - 100), vs.y * 0.2))
		"rain":
			# Many splashes everywhere: shows caustic rings sweeping the tank.
			if frames % 6 == 0 and t < wait - 0.2:
				main.splash_surface(randf_range(-1.6, 1.6), randf_range(-1.4, 1.0), 0.06, -0.4)
		"below":
			# Camera low in the tank looking up at the underside of the surface.
			# Fish keep out of the way so the underside is visible.
			for f in main.fish:
				f.visible = false
			main.camera.position = Vector3(0.1, 1.25, 0.95)
			main.camera.look_at(Vector3(0.0, 2.6, -1.2), Vector3.UP)
			if t > wait - 1.6 and t < wait - 0.6 and frames % 8 == 0:
				main.splash_surface(randf_range(-1.0, 1.0), randf_range(-0.6, 1.0), 0.05, -0.2)
		"startle":
			if t > wait - 0.5 and _once("tap") and main.fish.size() > 0:
				var f = main.fish[0]
				main.tap(main.camera.unproject_position(f.position))
		"closeup_white", "closeup_black", "closeup_calico", "closeup_ripple":
			var idx := 0 if scenario in ["closeup_white", "closeup_ripple"] else (1 if scenario == "closeup_black" else 2)
			if scenario == "closeup_ripple" and frames % 5 == 0 and idx < main.fish.size():
				var fp0: Vector3 = main.fish[idx].position
				main.splash_surface(fp0.x + randf_range(-0.8, 0.8), randf_range(-0.8, 0.6), 0.06, -0.45)
			if idx < main.fish.size():
				var f = main.fish[idx]
				var fp: Vector3 = f.position
				var side: Vector3 = f.basis.z.normalized()
				var fwd: Vector3 = f.heading()
				var sv := fwd.cross(Vector3.UP).normalized()
				if sv.z < 0.0:
					sv = -sv
				main.camera.position = fp - fwd * 0.5 + sv * 3.8 + Vector3(0, 0.3, 0)
				main.camera.look_at(fp - fwd * 0.5, Vector3.UP)
	if OS.get_environment("CAP_DEBUG") != "" and frames % 10 == 0:
		print("t=%.2f now=%.2f frames=%d fps=%d" % [t, main.now, frames, Engine.get_frames_per_second()])
	if t >= wait and frames > 30:
		if _once("save"):
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			img.save_png(out_path)
			if fluid_path != "":
				var fi: Image = main.fluid.texture().get_image()
				fi.resize(fi.get_width() * 4, fi.get_height() * 4, Image.INTERPOLATE_NEAREST)
				fi.save_png(fluid_path)
			print("saved ", out_path, " ", img.get_size())
			quit()
	return false
