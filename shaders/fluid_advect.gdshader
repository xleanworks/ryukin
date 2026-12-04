// Stable fluids, pass 1: semi-Lagrangian self-advection of velocity, vorticity
// confinement (keeps the swirls curling), touch / fish splats and damping.
// Reads last frame's projected velocity (vel), writes the un-projected one.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://shaders/fluid_common.gdshaderinc"

uniform sampler2D vel : filter_nearest, repeat_disable;
uniform float dt_cells = 2.4;   // VMAX * dt: cells travelled per step at |v| = 1
uniform float damping = 0.97;
uniform float vorticity = 0.12;
uniform float viscosity = 0.2; // blend toward the neighbour mean: kills grid (checkerboard) noise
uniform bool reset = false;

float curl_at(vec2 uv) {
	// Two-cell span: smoother, and blind to single-cell grid noise.
	vec2 tx = vec2(texel.x * 2.0, 0.0);
	vec2 ty = vec2(0.0, texel.y * 2.0);
	return 0.5 * ((f_vel(vel, uv + tx).y - f_vel(vel, uv - tx).y)
		- (f_vel(vel, uv + ty).x - f_vel(vel, uv - ty).x));
}

void fragment() {
	vec2 uv = UV;
	vec2 tx = vec2(texel.x, 0.0);
	vec2 ty = vec2(0.0, texel.y);
	vec2 v = f_vel(vel, uv);
	// Back-trace and sample (manual bilinear).
	vec2 nv = f_vel_lin(vel, uv - v * dt_cells * texel);
	vec2 avg = (f_vel(vel, uv + tx) + f_vel(vel, uv - tx) + f_vel(vel, uv + ty) + f_vel(vel, uv - ty)) * 0.25;
	nv += viscosity * (avg - v);
	// Vorticity confinement: push along N x w, N = grad|w| normalised.
	float w = curl_at(uv);
	vec2 g = vec2(abs(curl_at(uv + 2.0 * tx)) - abs(curl_at(uv - 2.0 * tx)),
		abs(curl_at(uv + 2.0 * ty)) - abs(curl_at(uv - 2.0 * ty))) * 0.25;
	float gl = length(g);
	if (gl > 1e-5) {
		vec2 n = g / gl;
		nv += vorticity * vec2(n.y * w, -n.x * w) * 0.5;
	}
	vec2 px = uv / texel;
	for (int i = 0; i < 16; i++) {
		if (i >= splat_n) {
			break;
		}
		vec4 a = splat_a[i];
		vec4 b = splat_b[i];
		vec2 d = px - a.xy;
		float r2 = a.z * a.z;
		float k = exp(-dot(d, d) / r2);
		vec2 dn = d / a.z;
		nv += (b.xy + b.z * dn + b.w * vec2(-dn.y, dn.x)) * k;
	}
	nv *= damping;
	// Tank glass all round: no flow through the border cells.
	if (px.x < 1.0 || px.x > 1.0 / texel.x - 1.0) {
		nv.x = 0.0;
	}
	if (px.y < 1.0 || px.y > 1.0 / texel.y - 1.0) {
		nv.y = 0.0;
	}
	nv = clamp(nv, vec2(-1.0), vec2(1.0));
	if (reset) {
		nv = vec2(0.0);
	}
	COLOR = vec4(f_enc(nv.x), f_enc(nv.y));
}
