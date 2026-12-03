// Faint light shafts in front of the fish: additive streaks that hang from
// the surface along the sun direction. Where they start, the sim slope bends
// them (they sway with the ripples) and the caustic focus brightens them.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled;

#include "res://shaders/water_common.gdshaderinc"

uniform vec3 light_color : source_color = vec3(1.0);
uniform float strength = 1.0;

varying vec3 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float depth = surf_y - wp.y;
	// Where this ray entered the water.
	float sx = wp.x + SUN_DIR.x / SUN_DIR.y * depth + wp.y * 0.12;
	vec4 w = water_at(vec2(sx, wp.z - 0.3));
	sx += w.x * 0.5;
	float r = 0.0;
	r += smoothstep(0.55, 1.0, sin(sx * 2.3 + TIME * 0.13) * 0.5 + 0.5) * 0.55;
	r += smoothstep(0.7, 1.0, sin(sx * 4.7 - TIME * 0.09 + 2.0) * 0.5 + 0.5) * 0.4;
	r += smoothstep(0.8, 1.0, sin(sx * 9.1 + TIME * 0.21 + 0.7) * 0.5 + 0.5) * 0.25;
	r *= 0.85 + clamp(w.w - 1.0, -0.6, 0.8) * 0.3;
	float fade = smoothstep(0.0, 0.25, depth) * exp(-depth * 0.42);
	float a = r * fade * 0.07 * strength * caustic_tint.a;
	ALBEDO = light_color * caustic_tint.rgb * a;
	ALPHA = 1.0;
}
