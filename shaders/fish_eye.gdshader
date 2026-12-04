// Fish eyes: vertex-coloured iris/pupil with a glossy wet cornea.
// Vertex alpha 0 marks the little specular highlight dot, which glows.
// Compatibility (GLES3 / WebGL2) safe.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert_wrap, specular_schlick_ggx;

uniform float is_dark = 0.0;
// 0 closed .. 1 wide open (yawns, gulps, nibbles). Only the mouth vertices move.
uniform float mouth_open = 0.0;

void vertex() {
	if (VERTEX.x > 0.38) {
		float k = mouth_open;
		VERTEX.y = -0.03 + (VERTEX.y + 0.03) * (1.0 + k * 1.6);
		VERTEX.z *= 1.0 + k * 0.35;
		VERTEX.x += k * 0.006;
	}
}

void fragment() {
	float hl = 1.0 - COLOR.a;
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.0);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = mix(0.06, 0.0, hl);
	SPECULAR = 0.9;
	// Wet cornea: a faint cool reflection around the rim, and a bright catch-light.
	EMISSION = vec3(0.75, 0.8, 1.0) * fres * 0.25 + vec3(1.0) * hl * 1.1;
}
