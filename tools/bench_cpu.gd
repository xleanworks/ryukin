extends SceneTree
func _initialize():
	var F = load("res://scripts/cpu_fluid.gd")
	var f = F.new(20, 34); f.iters = 5
	var t0 = Time.get_ticks_usec()
	for k in 300:
		if k % 5 == 0:
			f.splat(10 + 5 * sin(k * 0.1), 17 + 7 * cos(k * 0.1), 2.5, 30, 10, 5, 20)
		f.step(1.0 / 60.0)
	var t1 = Time.get_ticks_usec()
	print("cpu fluid step avg us: ", (t1 - t0) / 300.0, " max_speed ", f.max_speed)
	t0 = Time.get_ticks_usec()
	var s = Vector3()
	for k in 2000:
		s += f.sample(randf() * 24, randf() * 40)
	print("sample avg us: ", (Time.get_ticks_usec() - t0) / 2000.0)
	quit()
