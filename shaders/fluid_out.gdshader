// Decodes the fluid into one linearly-filterable RGBA8 texture:
//   RG = velocity (normalised * out_gain, 0.5 = still)
//   B  = curl (0.5 = none)
//   A  = dye
// Read by the screen warp (fluid_post.gdshader) and, downsampled, by the CPU.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://shaders/fluid_common.gdshaderinc"

uniform sampler2D vel : filter_nearest, repeat_disable;
uniform sampler2D dye : filter_nearest, repeat_disable;
uniform float out_gain = 2.0;
uniform float curl_gain = 3.0;

void fragment() {
	vec2 uv = UV;
	vec2 tx = vec2(texel.x, 0.0);
	vec2 ty = vec2(0.0, texel.y);
	vec2 v = f_vel(vel, uv);
	// Curl over a two-cell span (smooth enough for the warp and the CPU).
	float w = 0.25 * ((f_vel(vel, uv + 2.0 * tx).y - f_vel(vel, uv - 2.0 * tx).y)
		- (f_vel(vel, uv + 2.0 * ty).x - f_vel(vel, uv - 2.0 * ty).x));
	float d = f_scalar(dye, uv) * 0.5 + 0.5;
	COLOR = vec4(clamp(v * out_gain * 0.5 + 0.5, 0.0, 1.0),
		clamp(w * curl_gain * 0.5 + 0.5, 0.0, 1.0),
		clamp(d, 0.0, 1.0));
}
