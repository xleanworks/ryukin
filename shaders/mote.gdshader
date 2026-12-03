// Fine suspended particles (one MultiMesh). Camera-facing soft dots that light
// up where the caustic web and the light shafts cross them, and fade with depth.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled;

#include "res://shaders/water_common.gdshaderinc"

uniform vec3 light_color : source_color = vec3(1.0);
uniform float night = 0.0;

varying vec3 wp;
varying float seed;
varying float glow;

void vertex() {
	wp = MODEL_MATRIX[3].xyz;
	seed = INSTANCE_CUSTOM.r;
	float sz = INSTANCE_CUSTOM.g;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * sz, INV_VIEW_MATRIX[1] * sz, INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	// Light caught from the caustic web overhead (evaluated per particle).
	float depth = max(surf_y - wp.y, 0.0);
	vec2 s = wp.xz + SUN_DIR.xz / SUN_DIR.y * depth;
	vec4 w = water_at_lod(s);
	vec2 q = s * 0.42 + w.xy * (0.25 + depth * 0.12);
	float a = textureLod(caustic_tex, q, 0.0).r;
	float b = textureLod(caustic_tex, q * 1.37 + vec2(0.31, 0.17), 0.0).g;
	float c = pow(a * 0.55 + b * 0.45, 1.4) * 1.5 + max(w.w - 1.0, 0.0) * 0.6;
	float twinkle = 0.5 + 0.5 * sin(TIME * (1.3 + seed * 2.0) + seed * 40.0);
	glow = (0.16 + c * 1.1 + twinkle * 0.1) * mix(1.0, 0.45, clamp(depth / 4.5, 0.0, 1.0));
}

void fragment() {
	float d = length(UV * 2.0 - 1.0);
	float a = smoothstep(1.0, 0.0, d);
	a *= a;
	ALBEDO = light_color * caustic_tint.rgb * glow * a * mix(0.55, 0.4, night);
	ALPHA = 1.0;
}
