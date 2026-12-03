// A vertical edge of the glass tank: two thin bright lines and a soft refraction band.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled;

uniform vec3 color : source_color = vec3(1.0, 1.0, 1.0);
uniform float strength = 0.5;

void fragment() {
	float x = UV.x;
	float l1 = smoothstep(0.08, 0.0, abs(x - 0.2));
	float l2 = smoothstep(0.05, 0.0, abs(x - 0.72)) * 0.6;
	float band = smoothstep(0.0, 0.5, x) * smoothstep(1.0, 0.5, x) * 0.25;
	float fade = smoothstep(0.0, 0.2, UV.y) * smoothstep(1.0, 0.85, UV.y);
	ALBEDO = color;
	ALPHA = clamp((l1 + l2 + band) * strength * fade, 0.0, 1.0);
}
