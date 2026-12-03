// Tileable, slowly animated Voronoi caustic network (rendered into a small
// repeating texture once per frame). Bright thin lines sit where two cells
// meet (F2 - F1 small), which is how real caustic webs look.
//   R = coarse web, G = finer web with a different drift.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform float time = 0.0;

vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

float web(vec2 uv, float n, float t, float seed) {
	vec2 g = uv * n;
	vec2 i = floor(g);
	vec2 f = fract(g);
	float f1 = 8.0;
	float f2 = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 o = vec2(float(x), float(y));
			vec2 cid = mod(i + o, n); // wrap so the texture tiles
			vec2 h = hash2(cid + seed);
			vec2 pt = o + 0.5 + 0.38 * sin(t * (0.6 + 0.5 * h.yx) + 6.2831 * h);
			float d = length(pt - f);
			if (d < f1) {
				f2 = f1;
				f1 = d;
			} else if (d < f2) {
				f2 = d;
			}
		}
	}
	float e = f2 - f1;
	return exp(-e * 9.0) * 0.85 + exp(-e * 30.0) * 0.6;
}

void fragment() {
	vec2 uv = UV;
	float a = web(uv, 5.0, time * 0.55, 0.0);
	float b = web(uv + vec2(0.37, 0.11), 8.0, time * 0.8 + 3.0, 17.0);
	COLOR = vec4(clamp(a * 0.75, 0.0, 1.0), clamp(b * 0.75, 0.0, 1.0), 0.0, 1.0);
}
