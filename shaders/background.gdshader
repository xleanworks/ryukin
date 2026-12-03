// The back of the tank: screen-space colour gradient, light shafts that sway
// with the simulated surface, caustics projected from the sim onto the back
// wall, a faint view wobble right under the ripples, and a soft vignette.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, fog_disabled;

#include "res://shaders/water_common.gdshaderinc"

uniform vec3 top_color : source_color = vec3(0.80, 0.80, 0.96);
uniform vec3 bottom_color : source_color = vec3(0.62, 0.64, 0.88);
uniform vec3 light_color : source_color = vec3(1.0, 1.0, 1.0);
uniform float shaft_strength = 0.12;
uniform float caustic_strength = 0.085;
uniform float back_z = -1.6;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 suv = SCREEN_UV;
	float y = suv.y; // 0 top, 1 bottom
	float depth = surf_y - wpos.y;
	// The wall sits right behind the waterline; sample the sim just in front of it.
	vec4 ws = water_at(vec2(wpos.x, back_z + 0.12));
	// Faint wobble of the view right under the ripples.
	float wob = exp(-max(depth, 0.0) * 2.2) * step(0.0, depth);
	vec2 p = wpos.xy + ws.xy * 0.05 * wob;
	vec3 col = mix(top_color, bottom_color, smoothstep(0.0, 1.0, y));

	// Light shafts: slanted along the sun, swaying with the surface slope where
	// they enter, brightest near the top.
	float sx = p.x + SUN_DIR.x / SUN_DIR.y * depth + p.y * 0.18;
	vec4 wsh = water_at(vec2(sx, back_z + 0.6));
	sx += wsh.x * 0.6;
	float sh = 0.0;
	sh += smoothstep(0.5, 1.0, sin(sx * 1.7 + TIME * 0.11) * 0.5 + 0.5) * 0.6;
	sh += smoothstep(0.62, 1.0, sin(sx * 3.3 - TIME * 0.07 + 1.3) * 0.5 + 0.5) * 0.45;
	sh += smoothstep(0.75, 1.0, sin(sx * 6.1 + TIME * 0.19 + 0.4) * 0.5 + 0.5) * 0.25;
	sh *= 1.0 + clamp(wsh.w - 1.0, -0.5, 0.8) * 0.25;
	sh *= smoothstep(1.0, 0.05, y) * step(0.0, depth);
	col += light_color * sh * shaft_strength;

	// Caustics on the back glass: trace up and toward the viewer to the surface.
	vec3 wall = vec3(p.x, p.y, back_z + 0.05);
	float c = water_caustic_wall(wall, 1.0);
	float cfade = smoothstep(5.0, 0.2, depth) * smoothstep(-0.02, 0.15, depth);
	col += caustic_tint.rgb * c * caustic_strength * caustic_tint.a * cfade;

	// Vignette.
	vec2 v = suv - 0.5;
	col *= 1.0 - dot(v, v) * 0.35;
	ALBEDO = col;
}
