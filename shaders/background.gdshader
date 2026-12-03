// Soft lavender backdrop behind the tank: screen-space gradient, slanted light
// shafts from the surface, drifting caustics and a gentle vignette.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, fog_disabled;

uniform vec3 top_color : source_color = vec3(0.80, 0.80, 0.96);
uniform vec3 bottom_color : source_color = vec3(0.62, 0.64, 0.88);
uniform vec3 light_color : source_color = vec3(1.0, 1.0, 1.0);
uniform float shaft_strength = 0.12;
uniform float caustic_strength = 0.06;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float caustic(vec2 uv, float t) {
	vec2 p = mod(uv * 6.2831, 6.2831) - 250.0;
	vec2 i = p;
	float c = 1.0;
	float inten = 0.005;
	for (int n = 0; n < 3; n++) {
		float tt = t * (1.0 - (3.5 / float(n + 1)));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
	}
	c /= 3.0;
	c = 1.17 - pow(c, 1.4);
	return clamp(pow(abs(c), 8.0), 0.0, 1.0);
}

void fragment() {
	vec2 suv = SCREEN_UV;
	float y = suv.y; // 0 top, 1 bottom
	vec3 col = mix(top_color, bottom_color, smoothstep(0.0, 1.0, y));
	// Light shafts falling from the surface, slanted, slowly swaying.
	float x = wpos.x + wpos.y * 0.22;
	float sh = 0.0;
	sh += smoothstep(0.55, 1.0, sin(x * 1.7 + TIME * 0.11) * 0.5 + 0.5) * 0.6;
	sh += smoothstep(0.6, 1.0, sin(x * 3.1 - TIME * 0.07 + 1.3) * 0.5 + 0.5) * 0.4;
	sh *= smoothstep(1.0, 0.05, y);
	col += light_color * sh * shaft_strength;
	// Caustics on the back glass, strongest near the top.
	float c = caustic(wpos.xy * 0.18 + vec2(0.0, TIME * 0.01), TIME * 0.25);
	col += light_color * c * caustic_strength * smoothstep(1.0, 0.2, y);
	// Vignette.
	vec2 v = suv - 0.5;
	col *= 1.0 - dot(v, v) * 0.35;
	ALBEDO = col;
}
