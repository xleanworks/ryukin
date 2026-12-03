// A vertical edge of the glass tank: two thin bright lines, a soft band and a
// subtle chromatic split of what is seen through the glass edge.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform vec3 color : source_color = vec3(1.0, 1.0, 1.0);
uniform float strength = 0.5;
uniform float chroma = 0.006;

vec3 to_linear(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(2.2));
}

void fragment() {
	float x = UV.x;
	float l1 = smoothstep(0.08, 0.0, abs(x - 0.2));
	float l2 = smoothstep(0.05, 0.0, abs(x - 0.72)) * 0.6;
	float band = smoothstep(0.0, 0.5, x) * smoothstep(1.0, 0.5, x);
	float fade = smoothstep(0.0, 0.2, UV.y) * smoothstep(1.0, 0.85, UV.y);
	// Thick glass edge: red and blue are displaced in opposite directions.
	float off = chroma * band * (x - 0.5) * 2.0 + chroma * 0.5 * band;
	vec2 su = SCREEN_UV;
	vec3 seen;
	seen.r = texture(screen_tex, su + vec2(off, 0.0)).r;
	seen.g = texture(screen_tex, su).g;
	seen.b = texture(screen_tex, su - vec2(off, 0.0)).b;
	seen = to_linear(seen);
	float lines = (l1 + l2 + band * 0.25) * strength;
	ALBEDO = mix(seen, color, clamp(lines, 0.0, 1.0));
	ALPHA = clamp(max(band * 0.9, lines) * fade, 0.0, 1.0);
}
