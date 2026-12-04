// Stable fluids, projection: subtract the pressure gradient so the flow is
// (nearly) divergence free. Output is the velocity state for the next frame.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://shaders/fluid_common.gdshaderinc"

uniform sampler2D vel : filter_nearest, repeat_disable;
uniform sampler2D pres : filter_nearest, repeat_disable;
uniform float p_range = 24.0;

float P(vec2 uv) {
	return f_scalar(pres, uv) * p_range;
}

void fragment() {
	vec2 uv = UV;
	vec2 tx = vec2(texel.x, 0.0);
	vec2 ty = vec2(0.0, texel.y);
	vec2 v = f_vel(vel, uv) - 0.5 * vec2(P(uv + tx) - P(uv - tx), P(uv + ty) - P(uv - ty));
	vec2 px = uv / texel;
	if (px.x < 1.0 || px.x > 1.0 / texel.x - 1.0) {
		v.x = 0.0;
	}
	if (px.y < 1.0 || px.y > 1.0 / texel.y - 1.0) {
		v.y = 0.0;
	}
	v = clamp(v, vec2(-1.0), vec2(1.0));
	COLOR = vec4(f_enc(v.x), f_enc(v.y));
}
