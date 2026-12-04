// Stable fluids, pressure solve: one Jacobi iteration of lap(p) = div(v).
// The divergence is recomputed from the advected velocity in every pass
// (four extra taps) so no divergence target is needed. Pressure is packed
// 16-bit in RG, scaled by 1 / p_range.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://shaders/fluid_common.gdshaderinc"

uniform sampler2D vel : filter_nearest, repeat_disable;
uniform sampler2D pres : filter_nearest, repeat_disable;
uniform float p_range = 24.0;
uniform float warm = 1.0; // first pass: fraction of last frame's pressure kept
uniform bool reset = false;

float P(vec2 uv) {
	return f_scalar(pres, uv) * p_range * warm;
}

void fragment() {
	vec2 uv = UV;
	vec2 tx = vec2(texel.x, 0.0);
	vec2 ty = vec2(0.0, texel.y);
	float div = 0.5 * (f_vel(vel, uv + tx).x - f_vel(vel, uv - tx).x
		+ f_vel(vel, uv + ty).y - f_vel(vel, uv - ty).y);
	float p = (P(uv - tx) + P(uv + tx) + P(uv - ty) + P(uv + ty) - div) * 0.25;
	if (reset) {
		p = 0.0;
	}
	COLOR = vec4(f_enc(p / p_range), 0.0, 1.0);
}
