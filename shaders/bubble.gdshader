// Air bubble: clear centre, bright fresnel rim and a small specular glint.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, fog_disabled;

uniform vec3 tint : source_color = vec3(1.0, 1.0, 1.0);
uniform float alpha_scale = 1.0;

void fragment() {
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = pow(1.0 - ndv, 2.2);
	vec3 l = normalize(vec3(-0.5, 0.6, 0.6));
	float glint = smoothstep(0.93, 0.98, dot(NORMAL, l));
	ALBEDO = tint;
	ALPHA = clamp(rim * 0.85 + glint * 0.9 + 0.04, 0.0, 1.0) * alpha_scale;
}
