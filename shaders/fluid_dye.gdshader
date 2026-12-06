// Stable fluids, dye ("density"): the disturbed, gel-like volume that the
// screen warp is built from. Advected by the projected velocity, fed by the
// splats, fades out in a couple of seconds. Packed 16-bit in RG (dye 0..1 is
// stored as -1..1 of the codec, so all-zero bytes read as no dye).
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://shaders/fluid_common.gdshaderinc"

uniform sampler2D vel : filter_nearest, repeat_disable;
uniform sampler2D dye : filter_nearest, repeat_disable;
uniform float dt_cells = 2.4;
uniform float decay = 0.97;
uniform float fade_lin = 0.0015;
uniform bool reset = false;

void fragment() {
	vec2 uv = UV;
	vec2 v = f_vel(vel, uv);
	float d = f_scalar_lin(dye, uv - v * dt_cells * texel) * 0.5 + 0.5;
	vec2 px = uv / texel;
	for (int i = 0; i < 32; i++) {
		if (i >= splat_n) {
			break;
		}
		vec4 a = splat_a[i];
		vec2 dd = px - a.xy;
		d += a.w * exp(-dot(dd, dd) / (a.z * a.z));
	}
	// Exponential fade plus a small linear one so it really reaches zero.
	d = max(d * decay - fade_lin, 0.0);
	if (reset) {
		d = 0.0;
	}
	d = min(d, 1.0);
	COLOR = vec4(f_enc(d * 2.0 - 1.0), 0.0, 1.0);
}
