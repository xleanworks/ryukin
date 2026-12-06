extends RefCounted
## Coarse CPU stable-fluids mirror of the GPU fluid (scripts/fluid_sim.gd).
##
## The GPU sim draws the water; this 24 x 40 copy, fed by exactly the same
## splats, is what fish, fins, petals, bubbles, food and motes feel. It
## replaces the old GPU -> CPU readback (glReadPixels stalls the whole GPU
## pipeline, worst on mobile / WebGL) and costs well under a millisecond.
##
## Units: velocity in cells / s, positions in cells (x right, y down).

var W := 24
var H := 40
var u := PackedFloat32Array()
var v := PackedFloat32Array()
var u0 := PackedFloat32Array()
var v0 := PackedFloat32Array()
var p := PackedFloat32Array()
var dv := PackedFloat32Array()
var w := PackedFloat32Array()
var iters := 6
var vort := 0.9        # vorticity confinement strength
var settle := 1.9      # damping rate (1/s)
var max_speed := 0.0   # largest |v| after the last step (cells / s)
var energy := 0.0


func _init(w_: int = 24, h_: int = 40) -> void:
	W = w_
	H = h_
	for a in [u, v, u0, v0, p, dv, w]:
		a.resize(W * H)
		a.fill(0.0)


func reset() -> void:
	for a in [u, v, u0, v0, p, dv, w]:
		a.fill(0.0)
	max_speed = 0.0


## Gaussian splat. x, y, r in cells; (vx, vy) cells / s; radial / swirl cells / s at one radius.
func splat(x: float, y: float, r: float, vx: float, vy: float, radial: float, swirl: float) -> void:
	var rr := maxf(r, 0.6)
	var ext := int(ceil(rr * 2.2))
	var x0 := maxi(int(x) - ext, 1)
	var x1 := mini(int(x) + ext, W - 2)
	var y0 := maxi(int(y) - ext, 1)
	var y1 := mini(int(y) + ext, H - 2)
	var inv := 1.0 / (rr * rr)
	for j in range(y0, y1 + 1):
		var dy := j + 0.5 - y
		for i in range(x0, x1 + 1):
			var dx := i + 0.5 - x
			var k := exp(-(dx * dx + dy * dy) * inv)
			if k < 0.01:
				continue
			var nx := dx / rr
			var ny := dy / rr
			var id := j * W + i
			u[id] += (vx + radial * nx - swirl * ny) * k
			v[id] += (vy + radial * ny + swirl * nx) * k


func step(dt: float) -> void:
	var n := W * H
	# Vorticity (curl) and confinement.
	for j in range(1, H - 1):
		var row := j * W
		for i in range(1, W - 1):
			var id := row + i
			w[id] = 0.5 * ((v[id + 1] - v[id - 1]) - (u[id + W] - u[id - W]))
	if vort > 0.0:
		for j in range(2, H - 2):
			var row := j * W
			for i in range(2, W - 2):
				var id := row + i
				var gx := absf(w[id + 1]) - absf(w[id - 1])
				var gy := absf(w[id + W]) - absf(w[id - W])
				var gl := sqrt(gx * gx + gy * gy) + 1e-5
				var c := w[id] * vort * dt / gl
				u[id] += gy * c
				v[id] -= gx * c
	# Semi-Lagrangian advection (bilinear), into u0 / v0.
	var damp := exp(-settle * dt)
	var mx := 0.0
	for j in range(1, H - 1):
		var row := j * W
		for i in range(1, W - 1):
			var id := row + i
			var px := clampf(i - u[id] * dt, 0.5, W - 1.5)
			var py := clampf(j - v[id] * dt, 0.5, H - 1.5)
			var ix := int(px)
			var iy := int(py)
			var fx := px - ix
			var fy := py - iy
			var a := iy * W + ix
			var nu := lerpf(lerpf(u[a], u[a + 1], fx), lerpf(u[a + W], u[a + W + 1], fx), fy) * damp
			var nv := lerpf(lerpf(v[a], v[a + 1], fx), lerpf(v[a + W], v[a + W + 1], fx), fy) * damp
			u0[id] = nu
			v0[id] = nv
	# Glass all round.
	for i in W:
		u0[i] = 0.0; v0[i] = 0.0
		u0[n - W + i] = 0.0; v0[n - W + i] = 0.0
	for j in H:
		u0[j * W] = 0.0; v0[j * W] = 0.0
		u0[j * W + W - 1] = 0.0; v0[j * W + W - 1] = 0.0
	# Divergence, Jacobi pressure (warm-started from last frame), projection.
	for j in range(1, H - 1):
		var row := j * W
		for i in range(1, W - 1):
			var id := row + i
			dv[id] = 0.5 * (u0[id + 1] - u0[id - 1] + v0[id + W] - v0[id - W])
			p[id] *= 0.9
	for _k in iters:
		for j in range(1, H - 1):
			var row := j * W
			for i in range(1, W - 1):
				var id := row + i
				p[id] = (p[id - 1] + p[id + 1] + p[id - W] + p[id + W] - dv[id]) * 0.25
	var e := 0.0
	for j in range(1, H - 1):
		var row := j * W
		for i in range(1, W - 1):
			var id := row + i
			var nu := u0[id] - 0.5 * (p[id + 1] - p[id - 1])
			var nv := v0[id] - 0.5 * (p[id + W] - p[id - W])
			u[id] = nu
			v[id] = nv
			var s := nu * nu + nv * nv
			e += s
			if s > mx:
				mx = s
	max_speed = sqrt(mx)
	energy = e


## Bilinear velocity (cells / s) and curl (1/s) at cell coordinates.
func sample(x: float, y: float) -> Vector3:
	var px := clampf(x - 0.5, 0.0, W - 1.001)
	var py := clampf(y - 0.5, 0.0, H - 1.001)
	var ix := int(px)
	var iy := int(py)
	var fx := px - ix
	var fy := py - iy
	var a := iy * W + ix
	var b := mini(a + 1, W * H - 1)
	var c := mini(a + W, W * H - 1)
	var d := mini(a + W + 1, W * H - 1)
	return Vector3(
		lerpf(lerpf(u[a], u[b], fx), lerpf(u[c], u[d], fx), fy),
		lerpf(lerpf(v[a], v[b], fx), lerpf(v[c], v[d], fx), fy),
		lerpf(lerpf(w[a], w[b], fx), lerpf(w[c], w[d], fx), fy))
