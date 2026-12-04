// Translucent ryukin fins: billowy layered veils with fine soft rays.
// vertex(): the body's swim wave, a travelling wave down the length of each
// fin, a secondary flutter, ripples running across the width (folds) and
// curling edges; pectorals paddle. COLOR encodes (type/4, side, layer).
// Compatibility (GLES3 / WebGL2) safe.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert_wrap, specular_schlick_ggx;

uniform vec3 fin_color : source_color = vec3(0.98, 0.97, 1.0);
uniform vec3 tint_color : source_color = vec3(0.86, 0.84, 0.98);
uniform float tint_amount = 0.25;
uniform float opacity = 0.62;
uniform float is_dark = 0.0;
uniform float seed = 0.0;

uniform float swim_phase = 0.0;
uniform float swim_amp = 0.08;
uniform float turn = 0.0;
uniform float flutter = 1.0;
uniform float fin_time = 0.0;
// Pectoral paddling: its own clock and strength (flutters harder while hovering).
uniform float pect_time = 0.0;
uniform float pect_amp = 1.0;
// Water current at the fish, in the fish's local frame (from main.gd flow_at()).
uniform vec3 flow = vec3(0.0);

#include "res://shaders/water_common.gdshaderinc"

varying vec3 wpos;

varying float fold;
varying float ftype;
varying float flayer;

vec3 swim(vec3 p) {
	float bx = 0.08 - p.x;
	float sw = smoothstep(-0.15, 1.9, bx);
	float b = max(bx, 0.0);
	p.z += swim_amp * sw * sw * sin(swim_phase - bx * 3.0) + turn * b * b;
	return p;
}

void vertex() {
	vec3 p = swim(VERTEX);
	float s = UV.x;
	float t = UV.y;
	float ph = UV2.y + seed;
	float ty = floor(COLOR.r * 4.0 + 0.5);
	float side = COLOR.g * 2.0 - 1.0;
	float ft = fin_time;
	float amp = 0.75 + 0.3 * flutter;
	float fo = 0.0;
	if (ty < 0.5) {
		// Tail: long travelling wave + flutter + width ripples + curling edges.
		float tw = pow(t, 1.3);
		p.z += amp * tw * 0.12 * sin(ft * 2.2 - t * 4.2 + s * 1.3 + ph);
		p.y += amp * tw * 0.04 * sin(ft * 1.6 - t * 3.0 + ph * 0.7);
		p.z += amp * t * t * 0.028 * sin(ft * 5.1 - t * 9.0 + s * 13.0 + ph * 1.3);
		float w = sin(s * 18.85 - ft * 1.4 + t * 2.0 + ph);
		p.z += side * pow(t, 1.5) * 0.045 * w;
		float e = pow(abs(s - 0.5) * 2.0, 4.0);
		p.z += side * e * t * t * 0.09 * (0.75 + 0.25 * sin(ft * 1.2 + ph));
		p.x += t * t * 0.03 * sin(ft * 1.9 - t * 3.0 + ph);
		fo = w * t;
	} else if (ty < 1.5) {
		// Dorsal sail bends and ripples.
		float tw = pow(t, 1.5);
		p.z += amp * tw * (0.08 * sin(ft * 1.8 - t * 3.0 - s * 2.0 + ph) + 0.022 * sin(ft * 4.4 - t * 7.0 + s * 11.0)) - turn * tw * 0.2;
		p.x -= tw * 0.03 * (1.0 + sin(ft * 1.3 + ph));
		float w = sin(s * 15.7 - ft * 1.1 + ph);
		p.z += tw * 0.02 * w;
		fo = w * t;
	} else if (ty < 3.5) {
		// Anal and pelvic fins sway.
		float tw = pow(t, 1.3);
		p.z += amp * tw * (side * 0.05 * sin(ft * 2.6 - t * 3.5 + ph) + 0.02 * sin(ft * 4.8 - t * 6.0 + s * 8.0));
		fo = sin(s * 12.0 - ft * 1.5) * t;
	} else {
		// Pectorals paddle.
		float a = pect_time + ph;
		p.x += t * 0.08 * pect_amp * sin(a);
		p.z += side * t * 0.07 * pect_amp * (0.5 + 0.5 * cos(a));
		p.y += t * 0.025 * pect_amp * sin(a + 1.0);
		fo = sin(a) * t * 0.6;
	}
	// The current pushes the soft outer parts of every fin downstream.
	float give = ty < 0.5 ? 1.0 : (ty > 3.5 ? 0.35 : 0.6);
	p += flow * pow(t, 1.6) * 0.9 * give;
	fold = fo;
	ftype = ty;
	flayer = COLOR.b;
	VERTEX = p;
	wpos = (MODEL_MATRIX * vec4(p, 1.0)).xyz;
}

float hash(float x) { return fract(sin(x * 91.17) * 43758.5453); }

float ray_line(float x, float width) {
	float l = 1.0 - abs(fract(x) - 0.5) * 2.0;
	return smoothstep(1.0 - width, 1.0, l);
}

void fragment() {
	float s = UV.x;
	float t = UV.y;
	float rc = ftype < 0.5 ? 30.0 : (ftype < 1.5 ? 20.0 : 11.0);
	// Fine soft rays fanning out from the base, forking past the middle.
	float wob = sin(t * 7.0 + s * 19.0) * 0.05;
	float r1 = ray_line(s * rc + wob + 0.5, 0.09);
	float r2 = ray_line(s * rc * 2.0 + wob * 2.0, 0.06) * smoothstep(0.45, 0.7, t);
	float rays = max(r1, r2 * 0.6);
	rays *= 1.0 - smoothstep(0.4, 0.9, fwidth(s * rc * 2.0));
	rays *= smoothstep(0.98, 0.5, t);

	// Ragged, feathered tip and soft side edges.
	float cell = floor(s * rc * 2.0);
	float tip = 0.9 + 0.05 * hash(cell + seed) + 0.03 * sin(s * 23.0);
	float edge = 1.0 - smoothstep(tip - 0.22, tip, t);
	edge *= smoothstep(0.0, 0.05, s) * smoothstep(1.0, 0.95, s);
	float root = mix(1.0, 0.5, smoothstep(0.0, 0.8, t));

	float lay = mix(1.0, 0.55, flayer);
	float a = opacity * root * (0.8 + 0.2 * rays) * edge * lay;
	a *= 1.0 + 0.45 * max(fold, 0.0);
	a = mix(a, a * 1.12, is_dark);

	vec3 col = mix(fin_color, tint_color, tint_amount * smoothstep(0.2, 0.9, t));
	col *= 0.9 + 0.22 * rays * (1.0 - is_dark * 0.6);
	col *= 1.0 + 0.28 * fold * (1.0 - is_dark * 0.5);
	float ndv = abs(dot(NORMAL, VIEW));
	float fres = pow(1.0 - ndv, 2.0);
	vec3 pearl = mix(vec3(1.0, 0.86, 0.9), vec3(0.82, 0.9, 1.0), 0.5 + 0.5 * sin(t * 5.0 + s * 3.0 + fold));

	float cau = water_caustic(wpos, 1.6);
	float vdist = max(1.2 - wpos.z, 0.0);
	vec3 tr = water_transmit(wpos, vdist);
	float fogk = water_fog_amount(wpos, vdist);
	ALBEDO = col * tr;
	ALPHA = clamp(a + fres * 0.1 * edge * lay, 0.0, 1.0);
	ROUGHNESS = 0.5;
	SPECULAR = 0.3;
	BACKLIGHT = col * mix(0.6, 0.15, is_dark);
	vec3 em = col * mix(0.2, 0.03, is_dark) + pearl * fres * 0.1 * edge * (1.0 - is_dark * 0.6)
		+ vec3(0.9, 0.92, 1.0) * rays * 0.07 * (1.0 - is_dark);
	// Thin fins glow where the caustic web crosses them.
	em += caustic_tint.rgb * cau * 0.22 * caustic_tint.a * mix(1.0, 0.6, is_dark);
	EMISSION = em * tr + water_fog.rgb * fogk * 0.6;
}
