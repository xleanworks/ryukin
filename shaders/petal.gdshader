// Procedural sakura: kind 0 = a single notched petal, kind 1 = a whole flower.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, diffuse_lambert_wrap, specular_disabled;

uniform float kind = 0.0;
uniform vec3 petal_base : source_color = vec3(0.94, 0.55, 0.7);
uniform vec3 petal_tip : source_color = vec3(1.0, 0.95, 0.97);
uniform float opacity = 0.95;
uniform float floating = 0.0;

#include "res://shaders/water_common.gdshaderinc"

varying vec3 wpos;

// Floating petals ride the simulated heightfield: the whole petal follows the
// height under its centre and tilts with the local slope. Every petal also
// catches the caustic light from overhead.
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (floating > 0.5) {
		vec3 o = MODEL_MATRIX[3].xyz;
		vec4 s = water_at_lod(o.xz);
		vec2 rel = w.xz - o.xz;
		w.y = surf_y - 0.012 + s.z + dot(rel, s.xy);
		// Lean a little more on steep slopes so the tilt reads from below.
		w.y += dot(rel, s.xy) * 0.6;
		VERTEX = (inverse(MODEL_MATRIX) * vec4(w, 1.0)).xyz;
	}
	wpos = w;
}

// One petal in a unit frame: base at (0,0), tip toward +y at ~1.
float petal_mask(vec2 p) {
	float w = 0.42 * sin(clamp(p.y, 0.0, 1.0) * 3.1416 * 0.92 + 0.12);
	float body = smoothstep(0.02, -0.02, abs(p.x) - w) * step(0.0, p.y);
	// Notch at the tip.
	float notch = smoothstep(0.1, 0.0, length(vec2(p.x * 1.4, p.y - 1.0)) - 0.08);
	float tip = smoothstep(1.02, 0.95, p.y);
	return clamp(body * tip - notch, 0.0, 1.0);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	uv.y = -uv.y;
	float a = 0.0;
	float grad = 0.0;
	vec3 col;
	if (kind < 0.5) {
		vec2 p = vec2(uv.x * 1.1, (uv.y + 0.95) / 1.9);
		a = petal_mask(p);
		grad = p.y;
		col = mix(petal_base, petal_tip, smoothstep(0.0, 0.7, grad));
		col *= 0.95 + 0.05 * sin(p.x * 60.0);
	} else {
		float r = length(uv);
		float ang = atan(uv.y, uv.x);
		float best = 0.0;
		float g = 0.0;
		for (int i = 0; i < 5; i++) {
			float pa = 1.5708 + float(i) * 6.2831 / 5.0;
			vec2 d = vec2(cos(pa), sin(pa));
			vec2 q = vec2(dot(uv, vec2(d.y, -d.x)), dot(uv, d));
			float m = petal_mask(vec2(q.x * 1.0, q.y / 0.98 + 0.02));
			if (m > best) { best = m; g = q.y; }
		}
		a = best;
		col = mix(petal_base, petal_tip, smoothstep(0.05, 0.6, g));
		// Stamens and centre.
		float st = 0.0;
		for (int k = 0; k < 12; k++) {
			float sa = float(k) * 6.2831 / 12.0;
			vec2 sp = vec2(cos(sa), sin(sa)) * (0.22 + 0.05 * mod(float(k), 2.0));
			st = max(st, smoothstep(0.045, 0.02, length(uv - sp)));
			float lw = abs(dot(uv, vec2(-sin(sa), cos(sa))));
			st = max(st, smoothstep(0.012, 0.0, lw) * step(0.0, dot(uv, vec2(cos(sa), sin(sa)))) * step(r, 0.22) * 0.6);
		}
		col = mix(col, vec3(0.86, 0.3, 0.45), smoothstep(0.12, 0.0, r));
		col = mix(col, vec3(0.98, 0.78, 0.35), st);
		a = max(a, st);
	}
	float cau = floating > 0.5 ? 0.0 : water_caustic(wpos, 1.0);
	vec3 tr = water_transmit(wpos, max(1.2 - wpos.z, 0.0));
	float fogk = water_fog_amount(wpos, max(1.2 - wpos.z, 0.0));
	ALBEDO = col * tr;
	ALPHA = a * opacity;
	EMISSION = (col * 0.3 + caustic_tint.rgb * cau * 0.25 * caustic_tint.a) * tr + water_fog.rgb * fogk * 0.5;
	ROUGHNESS = 0.7;
	BACKLIGHT = col * 0.5;
}
