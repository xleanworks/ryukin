extends SceneTree
var sim
var f := 0
func _initialize():
	sim = load("res://scripts/water_sim.gd").new()
	root.add_child(sim)
	RenderingServer.frame_post_draw.connect(_post)
func _post():
	f += 1
	if f == 5:
		sim.splash(-1.0, -0.6, 0.08, -0.3)
	if f in [7, 10, 30, 60, 120, 200]:
		var img: Image = sim.texture().get_image()
		var mn := 1.0; var mx := 0.0
		for y in img.get_height():
			for x in img.get_width():
				var v := img.get_pixel(x, y)
				mn = min(mn, v.b); mx = max(mx, v.b)
		print(f, " c=", img.get_pixel(32,32), " minB=", mn, " maxB=", mx, " L=", img.get_pixel(22,32).b, " R=", img.get_pixel(42,32).b, " U=", img.get_pixel(32,22).b, " D=", img.get_pixel(32,42).b, " Amax=", img.get_pixel(40,32).a)
		img.save_png("/tmp/sim_%d.png" % f)
		sim.pattern().get_image().save_png("/tmp/pat.png")
	if f > 210:
		quit()
