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
uniform float caustic_strength = 1.0;
uniform float gill_pink = 0.3;
uniform float nacre = 0.5;

uniform float swim_phase = 0.0;
uniform float swim_amp = 0.08;
uniform float turn = 0.0;
// Touch reaction: a brief sparkle running over the scales (0..1).
uniform float shimmer = 0.0;
uniform float shimmer_time = 0.0;

#include "res://shaders/water_common.gdshaderinc"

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

float h21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// Small overlapping scales, staggered rows following the body (uv runs
// head->tail and around). Each scale is a disc anchored at its front edge with
// a jittered centre and size; the scale nearer the head lies on top, so only
// soft rounded rear edges show. Returns (cup height, rim, scale id).
vec3 scales(vec2 uv) {
	vec2 g = vec2(uv.x * 34.0, uv.y * 52.0);
	float r0 = floor(g.x);
	float h = 0.0;
	float rim = 0.0;
	float id = 0.0;
	for (int k = 0; k < 2; k++) {
		float rr = r0 - float(k); // rear row first, front row overwrites
		float off = mod(rr, 2.0) * 0.5;
		float c0 = floor(g.y - off);
		for (int j = -1; j < 2; j++) {
			float cc = c0 + float(j);
			float hh = h21(vec2(rr, cc));
			vec2 anchor = vec2(rr + (hh - 0.5) * 0.18, cc + off + 0.5 + (fract(hh * 7.1) - 0.5) * 0.2);
			float R = 0.92 + 0.16 * fract(hh * 13.7);
			vec2 q = (g - anchor) * vec2(1.0, 1.2);
			float d = length(q);
			if (q.x >= -0.08 && d < R) {
				float t = d / R;
				h = 0.4 + 0.6 * t * t;
				rim = smoothstep(0.78, 1.0, t);
				id = hh;
			}
		}
	}
	return vec3(h, rim, id);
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
	// No scales on the head or right at the tail root.
	float scale_mask = smoothstep(0.2, 0.3, u) * (1.0 - smoothstep(0.94, 1.0, u));
	vec3 sc = scales(UV);
	// Fade the pattern where it would alias (far away / grazing).
	float px_size = length(fwidth(UV * vec2(34.0, 52.0)));
	float aa = 1.0 - smoothstep(0.3, 0.85, px_size);
	float sm = scale_mask * aa;

	vec3 col = base_color;
	if (spot_amount > 0.0) {
		float n = fbm(obj_pos * vec3(4.0, 5.0, 5.0) + pattern_seed);
		float s = smoothstep(0.62 - spot_amount * 0.25, 0.68 - spot_amount * 0.25, n);
		col = mix(col, spot_color, s);
		float nb = fbm(obj_pos * vec3(9.0, 11.0, 11.0) + pattern_seed * 1.7);
		float sb = smoothstep(0.74 - black_amount * 0.12, 0.78 - black_amount * 0.12, nb);
		col = mix(col, vec3(0.03, 0.03, 0.04), sb * step(0.001, black_amount));
	}
	// Belly lighter, back a touch deeper.
	float up = clamp(world_nrm.y, -1.0, 1.0);
	col *= mix(1.04, 0.95, smoothstep(-0.6, 0.9, up) * (1.0 - is_dark * 0.5));
	// Pink of the gills showing through just behind the gill cover.
	float gx = 0.25 - 1.1 * pow(obj_pos.y + 0.02, 2.0);
	float gd = obj_pos.x - gx;
	float gill = exp(-pow((gd + 0.015) / 0.035, 2.0)) * smoothstep(0.2, 0.05, abs(obj_pos.y + 0.03));
	col = mix(col, col * vec3(1.0, 0.72, 0.76), gill * gill_pink);
	// Very soft scale rims (a hint of tone, not outlines).
	col = mix(col, col * scale_dark / max(base_color, vec3(0.01)), sc.y * mix(0.03, 0.07, is_dark) * sm);

	vec3 n = bump(NORMAL, VERTEX, sc.x * sm, 0.0005);
	// Each scale is tilted a little differently so it catches light on its own.
	vec3 tilt = (vec3(sc.z, fract(sc.z * 17.3), fract(sc.z * 31.7)) - 0.5) * 0.9;
	vec3 nf = normalize(n + (tilt - n * dot(n, tilt)) * sm);
	NORMAL = n;

	float ndv = clamp(dot(n, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 2.5);
	vec3 lv = normalize((VIEW_MATRIX * vec4(0.5, 1.0, 0.7, 0.0)).xyz);
	vec3 hv = normalize(lv + VIEW);
	float glint = pow(clamp(dot(nf, hv), 0.0, 1.0), 220.0) * sm * (0.4 + 0.6 * sc.x);
	float glint2 = pow(clamp(dot(nf, normalize(VIEW + vec3(0.0, 0.3, 0.0))), 0.0, 1.0), 300.0) * sm;

	// Nacre: a warm-cool pearl sheen that shifts with angle.
	float pp = fres * 1.4 + dot(nf, vec3(0.3, 0.6, 0.0)) * 0.6 + u * 0.4;
	vec3 pearl = mix(vec3(1.0, 0.84, 0.88), vec3(0.8, 0.9, 1.0), 0.5 + 0.5 * cos(6.2831 * pp));
	vec3 irid = 0.5 + 0.5 * cos(6.2831 * (fres * 1.3 + u * 0.7 + vec3(0.0, 0.33, 0.67)));

	// Caustics projected from the simulated surface straight down onto the body:
	// they hit the back and upper flanks, not the belly.
	float cau = water_caustic(world_pos, 1.6);
	float cau_mask = smoothstep(-0.65, 0.45, dot(world_nrm, -normalize(SUN_DIR)));
	cau = cau * cau * 1.6 + cau * 0.4;
	// Depth absorption and in-scattering: deeper / farther fish are bluer and dimmer.
	float vdist = max(1.2 - world_pos.z, 0.0);
	vec3 tr = water_transmit(world_pos, vdist);
	float fogk = water_fog_amount(world_pos, vdist);

	ALBEDO = col * tr;
	ROUGHNESS = roughness_v;
	SPECULAR = 0.55;
	METALLIC = 0.0;
	vec3 em = col * mix(0.07, 0.02, is_dark);
	em += sheen_color * fres * mix(0.32, 0.3, is_dark);
	em += pearl * (0.05 + fres * 0.35) * nacre * (1.0 - is_dark);
	em += irid * fres * iridescence * 0.1;
	// Subsurface glow where the body is thin: silhouette edges and the peduncle.
	float thin = pow(1.0 - ndv, 1.6) * 0.6 + smoothstep(0.78, 1.0, u) * 0.4;
	em += col * vec3(1.0, 0.86, 0.82) * thin * 0.22 * (1.0 - is_dark * 0.8);
	em += mix(vec3(1.0, 0.97, 0.94), pearl, 0.5) * (glint * 0.7 + glint2 * 0.3) * mix(1.0, 0.4, is_dark);
	em += caustic_tint.rgb * cau * cau_mask * caustic_strength * caustic_tint.a * mix(0.6, 0.35, is_dark);
	if (shimmer > 0.001) {
		// Twinkling scales plus a soft band of light sweeping head to tail.
		float cellr = fract(sc.z * 53.1);
		float tw = pow(max(sin(shimmer_time * 9.0 + cellr * 40.0), 0.0), 12.0) * sm;
		float sweep = exp(-pow((u - (1.0 - shimmer) * 1.3 + 0.15) / 0.12, 2.0));
		vec3 spark = mix(vec3(1.0, 0.95, 0.85), pearl, 0.4);
		em += spark * shimmer * (tw * 1.2 + sweep * 0.35 + fres * 0.25) * mix(1.0, 0.7, is_dark);
	}
	EMISSION = em * tr + water_fog.rgb * fogk * 0.6;
	RIM = 0.35;
	RIM_TINT = 0.6;
}
