// Ryukin body: pearly fresnel + iridescence, procedural scales, rim light,
// projected water caustics and the swimming wave in vertex().
// Written for the Compatibility (GLES3 / WebGL2) renderer.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert_wrap, specular_schlick_ggx;

uniform vec3 base_color : source_color = vec3(0.96, 0.95, 0.97);
uniform vec3 scale_dark : source_color = vec3(0.8, 0.78, 0.86);
uniform vec3 sheen_color : source_color = vec3(0.86, 0.88, 1.0);
uniform vec3 spot_color : source_color = vec3(1.0, 0.36, 0.12);
uniform float spot_amount = 0.0;
uniform float black_amount = 0.0;
uniform float iridescence = 0.8;
uniform float roughness_v = 0.32;
uniform float is_dark = 0.0;
uniform vec3 pattern_seed = vec3(0.0);
uniform float caustic_strength = 0.35;

uniform float swim_phase = 0.0;
uniform float swim_amp = 0.08;
uniform float turn = 0.0;

varying vec3 obj_pos;
varying vec3 world_pos;
varying vec3 world_nrm;

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i + vec3(0, 0, 0)), hash3(i + vec3(1, 0, 0)), f.x),
	               mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
	           mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x),
	               mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	return 0.55 * vnoise(p) + 0.3 * vnoise(p * 2.03) + 0.15 * vnoise(p * 4.1);
}

// Classic tileable water caustic.
float caustic(vec2 uv, float t) {
	vec2 p = mod(uv * 6.2831, 6.2831) - 250.0;
	vec2 i = p;
	float c = 1.0;
	float inten = 0.005;
	for (int n = 0; n < 4; n++) {
		float tt = t * (1.0 - (3.5 / float(n + 1)));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
	}
	c /= 4.0;
	c = 1.17 - pow(c, 1.4);
	return clamp(pow(abs(c), 8.0), 0.0, 1.5);
}

vec3 swim(vec3 p) {
	float bx = 0.08 - p.x;
	float sw = smoothstep(-0.15, 1.9, bx);
	float b = max(bx, 0.0);
	p.z += swim_amp * sw * sw * sin(swim_phase - bx * 3.0) + turn * b * b;
	return p;
}

void vertex() {
	obj_pos = VERTEX;
	vec3 p = swim(VERTEX);
	// Bend the normal with the wave by differencing the deformation along x.
	vec3 px = swim(VERTEX + vec3(0.02, 0.0, 0.0));
	float dz = (px.z - p.z) / 0.02;
	NORMAL = normalize(NORMAL + vec3(-dz * NORMAL.z, 0.0, 0.0));
	VERTEX = p;
	world_pos = (MODEL_MATRIX * vec4(p, 1.0)).xyz;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Overlapping scales: each scale is a disc anchored at its front edge; the
// scale nearer the head lies on top, so only the rounded rear edges show.
// Returns (height rising toward the free edge, seam darkness).
vec2 scales(vec2 uv) {
	vec2 g = vec2(uv.x * 24.0, uv.y * 22.0);
	float r0 = floor(g.x);
	float h = 0.0;
	float seam = 0.0;
	const float R = 0.95;
	for (int k = 0; k < 2; k++) {
		float rr = r0 - float(k); // rear row first, front row overwrites
		float off = mod(rr, 2.0) * 0.5;
		float c0 = floor(g.y - off);
		for (int j = -1; j < 2; j++) {
			vec2 anchor = vec2(rr, c0 + float(j) + off + 0.5);
			vec2 q = (g - anchor) * vec2(1.0, 1.25);
			float d = length(q);
			if (q.x >= -0.05 && d < R) {
				float t = d / R;
				h = 0.35 + 0.65 * t * t;
				seam = smoothstep(0.82, 1.0, t);
			}
		}
	}
	return vec2(h, seam);
}

vec3 bump(vec3 n, vec3 pos, float h, float k) {
	vec3 dpdx = dFdx(pos);
	vec3 dpdy = dFdy(pos);
	float dhdx = dFdx(h);
	float dhdy = dFdy(h);
	vec3 r1 = cross(dpdy, n);
	vec3 r2 = cross(n, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dhdx * r1 + dhdy * r2);
	return normalize(abs(det) * n - k * grad);
}

void fragment() {
	float u = UV.x;
	// No scales on the head or close to the tail root.
	float scale_mask = smoothstep(0.17, 0.27, u) * (1.0 - smoothstep(0.93, 1.0, u));
	vec2 sc = scales(UV);
	// Fade the scale pattern out where it would alias (far away / grazing).
	float px_size = length(fwidth(UV * 24.0));
	float aa = 1.0 - smoothstep(0.35, 0.9, px_size);
	scale_mask *= aa;

	vec3 col = base_color;
	// Calico / patches.
	if (spot_amount > 0.0) {
		float n = fbm(obj_pos * vec3(4.0, 5.0, 5.0) + pattern_seed);
		float s = smoothstep(0.62 - spot_amount * 0.25, 0.68 - spot_amount * 0.25, n);
		col = mix(col, spot_color, s);
		float nb = fbm(obj_pos * vec3(9.0, 11.0, 11.0) + pattern_seed * 1.7);
		float sb = smoothstep(0.74 - black_amount * 0.12, 0.78 - black_amount * 0.12, nb);
		col = mix(col, vec3(0.03, 0.03, 0.04), sb * step(0.001, black_amount));
	}
	// Belly a touch lighter, back a touch deeper.
	float up = clamp(world_nrm.y, -1.0, 1.0);
	col *= mix(1.04, 0.94, smoothstep(-0.6, 0.9, up) * (1.0 - is_dark * 0.5));
	col = mix(col, col * scale_dark / max(base_color, vec3(0.01)), sc.y * mix(0.2, 0.4, is_dark) * scale_mask);
	col += sc.x * 0.05 * scale_mask * (1.0 - is_dark * 0.6);

	vec3 n = bump(NORMAL, VERTEX, sc.x * scale_mask, 0.0016);
	NORMAL = n;

	float ndv = clamp(dot(n, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 2.5);
	vec3 irid = 0.5 + 0.5 * cos(6.2831 * (fres * 1.3 + u * 0.7 + sc.x * 0.15 + vec3(0.0, 0.33, 0.67)));

	float cau = caustic(world_pos.xz * 0.55 + vec2(world_pos.y * 0.1), TIME * 0.35);
	float cau_mask = smoothstep(-0.3, 0.8, world_nrm.y);

	ALBEDO = col;
	ROUGHNESS = roughness_v;
	SPECULAR = 0.6;
	METALLIC = 0.0;
	// Pearly glow: soft self light so white fish read as luminous, plus rim/sheen and iridescence.
	vec3 em = col * mix(0.06, 0.02, is_dark);
	em += sheen_color * fres * mix(0.45, 0.35, is_dark);
	em += irid * fres * iridescence * 0.22;
	em += irid * sc.x * scale_mask * iridescence * 0.04;
	em += vec3(1.0, 0.98, 0.95) * cau * cau_mask * caustic_strength * mix(0.5, 0.25, is_dark);
	EMISSION = em;
	RIM = 0.4;
	RIM_TINT = 0.6;
}
