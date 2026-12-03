// Translucent ryukin fins: procedural branching rays, feathered edges,
// flutter + the body's swim wave in vertex(), visible from both sides.
// Compatibility (GLES3 / WebGL2) safe.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert_wrap, specular_schlick_ggx;

uniform vec3 fin_color : source_color = vec3(0.98, 0.97, 1.0);
uniform vec3 tint_color : source_color = vec3(0.86, 0.84, 0.98);
uniform float tint_amount = 0.25;
uniform float opacity = 0.62;
uniform float ray_count = 16.0;
uniform float is_dark = 0.0;

uniform float swim_phase = 0.0;
uniform float swim_amp = 0.08;
uniform float turn = 0.0;
uniform float flutter = 1.0;

varying float fw;

vec3 swim(vec3 p) {
	float bx = 0.08 - p.x;
	float sw = smoothstep(-0.15, 1.9, bx);
	float b = max(bx, 0.0);
	p.z += swim_amp * sw * sw * sin(swim_phase - bx * 3.0) + turn * b * b;
	return p;
}

void vertex() {
	vec3 p = swim(VERTEX);
	fw = UV2.x;
	float ph = UV2.y;
	float fl = pow(clamp(fw, 0.0, 1.0), 1.4) * flutter;
	p.z += fl * (sin(TIME * 2.6 + VERTEX.x * 5.0 + ph) * 0.08 + sin(TIME * 4.1 + VERTEX.y * 6.0 + ph) * 0.035);
	p.y += fl * sin(TIME * 1.9 + VERTEX.x * 3.0 + ph) * 0.03;
	VERTEX = p;
}

float hash(float x) { return fract(sin(x * 91.17) * 43758.5453); }

float ray_line(float x, float width) {
	float l = 1.0 - abs(fract(x) - 0.5) * 2.0;
	return smoothstep(1.0 - width, 1.0, l);
}

void fragment() {
	float s = UV.x;
	float t = UV.y;
	// Rays fan out from the base and fork beyond the middle.
	float wob = sin(t * 9.0 + s * 21.0) * 0.06;
	float r1 = ray_line(s * ray_count + wob + 0.5, 0.10);
	float r2 = ray_line(s * ray_count * 2.0 + wob * 2.0, 0.08) * smoothstep(0.5, 0.7, t);
	float rays = max(r1, r2 * 0.7);
	rays *= 1.0 - smoothstep(0.25, 0.6, fwidth(s * ray_count * 2.0));

	// Ragged, feathered tip.
	float cell = floor(s * ray_count * 2.0);
	float tip = 0.88 + 0.05 * hash(cell) + 0.03 * sin(s * 23.0);
	float edge = 1.0 - smoothstep(tip - 0.3, tip, t);
	edge *= smoothstep(0.0, 0.035, s) * smoothstep(1.0, 0.965, s);
	float root = mix(1.0, 0.55, smoothstep(0.0, 0.7, t));

	float a = opacity * root * (0.7 + 0.3 * rays) * edge;
	a = mix(a, a * 1.15, is_dark);

	vec3 col = mix(fin_color, tint_color, tint_amount * smoothstep(0.2, 0.9, t));
	col *= 0.92 + 0.16 * rays * (1.0 - is_dark * 0.7);
	float ndv = abs(dot(NORMAL, VIEW));
	float fres = pow(1.0 - ndv, 2.0);
	vec3 irid = 0.5 + 0.5 * cos(6.2831 * (fres + t * 0.6 + vec3(0.0, 0.33, 0.67)));

	ALBEDO = col;
	ALPHA = clamp(a + fres * 0.12 * edge, 0.0, 1.0);
	ROUGHNESS = 0.45;
	SPECULAR = 0.35;
	BACKLIGHT = col * mix(0.6, 0.15, is_dark);
	EMISSION = col * mix(0.22, 0.03, is_dark) + irid * fres * 0.08 * edge + vec3(0.9, 0.92, 1.0) * rays * 0.04 * (1.0 - is_dark);
}
