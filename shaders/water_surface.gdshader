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
	// Seen from below at a grazing angle the surface mirrors the bright tank (total internal reflection).
	float fres = pow(1.0 - ndv, 3.0);
	vec3 l = normalize((VIEW_MATRIX * vec4(0.3, 1.0, 0.4, 0.0)).xyz);
	float spec = pow(max(dot(reflect(-l, -n), VIEW), 0.0), 40.0);
	float slope = length(vec2(hx - h, hz - h)) / e;
	vec3 col = mix(water_color, highlight_color, clamp(fres * 0.9 + slope * 2.2, 0.0, 1.0));
	col += highlight_color * spec * 0.6;
	ALBEDO = col;
	ALPHA = clamp(opacity * (0.55 + 0.45 * fres) + slope * 1.5 + spec * 0.4, 0.0, 0.95);
}
