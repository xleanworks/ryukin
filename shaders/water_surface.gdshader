// The water surface seen from below: gentle procedural swell plus up to 8
// expanding ripples (x, z, start time, strength) pushed from GDScript.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled;

uniform vec3 water_color : source_color = vec3(0.78, 0.78, 0.96);
uniform vec3 highlight_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec4 ripples[8];
uniform float now = 0.0;
uniform float opacity = 0.55;

varying vec3 wpos;

float height(vec2 p) {
	float h = 0.0;
	h += sin(p.x * 2.1 + now * 0.9) * 0.012;
	h += sin(p.y * 2.7 - now * 0.7 + p.x * 0.6) * 0.010;
	h += sin((p.x + p.y) * 5.3 + now * 1.6) * 0.004;
	for (int i = 0; i < 8; i++) {
		vec4 r = ripples[i];
		float age = now - r.z;
		if (r.w > 0.0 && age >= 0.0 && age < 3.0) {
			float d = length(p - r.xy);
			float front = age * 0.75;
			float env = exp(-pow((d - front) * 4.0, 2.0)) * exp(-age * 1.1);
			h += r.w * env * sin(d * 24.0 - age * 10.0);
		}
	}
	return h;
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += height(w.xz);
	wpos = w;
}

void fragment() {
	float e = 0.02;
	float h = height(wpos.xz);
	float hx = height(wpos.xz + vec2(e, 0.0));
	float hz = height(wpos.xz + vec2(0.0, e));
	vec3 nw = normalize(vec3(-(hx - h) / e, 1.0, -(hz - h) / e));
	vec3 n = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float ndv = abs(dot(n, VIEW));
	// Seen from below at a grazing angle the surface mirrors the bright tank.
	float fres = pow(1.0 - ndv, 3.0);
	vec3 l = normalize((VIEW_MATRIX * vec4(0.3, 1.0, 0.4, 0.0)).xyz);
	float spec = pow(max(dot(reflect(-l, -n), VIEW), 0.0), 60.0);
	float slope = length(vec2(hx - h, hz - h)) / e;
	// UV.y: 0 where the surface meets the back glass (the visible waterline), 1 at the front.
	float w = UV.y;
	// Soft meniscus: a thin, slightly wavy bright line with a gentle glow under it.
	float wav = sin(wpos.x * 3.0 + now * 0.8) * 0.004 + h * 0.15;
	float men = exp(-pow((w - 0.012 - wav) / 0.011, 2.0));
	float glow = exp(-(w) / 0.12);
	float side = smoothstep(0.0, 0.06, UV.x) * smoothstep(1.0, 0.94, UV.x);
	vec3 col = mix(water_color, highlight_color, clamp(0.35 + fres * 0.5 + slope * 2.0, 0.0, 1.0));
	col += highlight_color * spec * 0.5;
	ALBEDO = col;
	float body = opacity * 0.22 * smoothstep(0.0, 0.25, w);
	float a = body + glow * 0.12 + men * 0.28 + clamp(slope * 0.9 + spec * 0.25, 0.0, 0.35);
	ALPHA = clamp(a * side * smoothstep(1.0, 0.6, w), 0.0, 0.7);
}
