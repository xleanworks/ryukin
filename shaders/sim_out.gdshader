// Decodes the packed wave state into one filterable RGBA8 texture that every
// other water shader samples:
//   R, G = surface slope dh/dx, dh/dz (world units, scaled into 0..1)
//   B    = height (sim units, 0.5 = rest)
//   A    = caustic focus: how much light a refracted grid of rays concentrates
//          at a reference depth. The refracted grid moves by -k * grad(h), so its
//          Jacobian is I - k * Hessian(h); light intensity is 1 / det(J)
//          (the dFdx/dFdy area ratio, done with finite differences).
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D sim : filter_nearest, repeat_disable;
uniform vec2 texel = vec2(0.0078125, 0.0104167);
uniform vec2 cell = vec2(0.03, 0.03);   // world size of one texel (x, z)
uniform float height_scale = 0.05;      // world units per sim unit
uniform float focus_depth = 1.6;        // reference depth for the caustic focus
uniform float slope_range = 1.0;

float dec(vec2 hl) {
	return (hl.x + hl.y / 255.0) * 2.0 - 1.0;
}

float H(vec2 uv) {
	return dec(texture(sim, uv).rg);
}

void fragment() {
	vec2 uv = UV;
	vec2 tx = vec2(texel.x, 0.0);
	vec2 ty = vec2(0.0, texel.y);
	float h = H(uv);
	float l = H(uv - tx);
	float r = H(uv + tx);
	float d = H(uv - ty);
	float u = H(uv + ty);
	float ld = H(uv - tx - ty);
	float rd = H(uv + tx - ty);
	float lu = H(uv - tx + ty);
	float ru = H(uv + tx + ty);
	float hs = height_scale;
	vec2 grad = vec2((r - l) / (2.0 * cell.x), (u - d) / (2.0 * cell.y)) * hs;
	float hxx = (r - 2.0 * h + l) / (cell.x * cell.x) * hs;
	float hzz = (u - 2.0 * h + d) / (cell.y * cell.y) * hs;
	float hxz = (ru - rd - lu + ld) / (4.0 * cell.x * cell.y) * hs;
	// Refraction air -> water bends the ray by about (1 - 1/1.333) of the slope.
	float k = focus_depth * 0.25;
	float det = (1.0 - k * hxx) * (1.0 - k * hzz) - k * k * hxz * hxz;
	float focus = 1.0 / max(abs(det), 0.18);
	COLOR = vec4(clamp(grad / slope_range * 0.5 + 0.5, 0.0, 1.0),
		clamp(h * 0.5 + 0.5, 0.0, 1.0),
		clamp(focus * 0.25, 0.0, 1.0));
}
