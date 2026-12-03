// Touch feedback ring that expands and fades (progress 0..1).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled;

uniform float progress = 0.0;
uniform vec3 color : source_color = vec3(1.0);

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float rad = mix(0.25, 0.92, sqrt(progress));
	float w = mix(0.07, 0.02, progress);
	float a = smoothstep(w, 0.0, abs(r - rad)) * (1.0 - progress);
	ALBEDO = color;
	ALPHA = a * 0.9;
}
