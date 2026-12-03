extends SceneTree
## Screenshot helper (not part of the game).
##   godot --path . --rendering-driver opengl3 --script res://tools/capture.gd -- \
##       --out=/tmp/shot.png --wait=3.0 --scenario=default
## Scenarios: default, feed, closeup_white, closeup_black, settings, many, night

var t := 0.0
var frames := 0
var out_path := "user://shot.png"
var wait := 3.0
var scenario := "default"
var main: Node3D
var did := {}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_path = a.substr(6)
		elif a.begins_with("--wait="):
			wait = float(a.substr(7))
		elif a.begins_with("--scenario="):
			scenario = a.substr(11)
	# Start from default settings so earlier captures do not leak in.
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://settings.cfg"))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)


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
				main.settings_panel.visible = true
		"night":
			if _once("night"):
				main.apply_water(4)
		"ripple":
			if t > 1.0 and t < 2.6:
				main.drag_at(Vector2(vs.x * (0.3 + (t - 1.0) * 0.25), vs.y * 0.55), Vector2(10, 0))
		"closeup_white", "closeup_black", "closeup_calico":
			var idx := 0 if scenario == "closeup_white" else (1 if scenario == "closeup_black" else 2)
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
	if t >= wait and frames > 30:
		if _once("save"):
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			img.save_png(out_path)
			print("saved ", out_path, " ", img.get_size())
			quit()
	return false
