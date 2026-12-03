// One step of the surface wave equation on a small heightfield.
// Ping-pong: this pass reads the other buffer (prev) and writes the next state.
// State is packed into RGBA8 so it works on every GLES3 / WebGL2 device:
//   RG = height  (16-bit fixed point, hi byte + lo byte)
//   BA = previous height (16-bit fixed point)
// Edges are sampled with clamp-to-edge, a zero-gradient (Neumann) boundary,
// so waves reflect off the tank glass.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D prev : filter_nearest, repeat_disable;
uniform vec2 texel = vec2(0.0078125, 0.0104167);
uniform float c2 = 0.3;        // (wave speed * dt / dx)^2, < 0.5 for stability
uniform float damping = 0.992; // velocity damping per step
uniform float smoothing = 0.02;
uniform int imp_n = 0;
uniform bool reset = false; // first steps: buffers start as zero bytes, write the rest state
// Disturbances in texel space: (x, y, radius, strength). Strength > 0 pushes
// the surface up (a splash rebound), < 0 down (a drop or a gulp).
uniform vec4 imp[16];

float dec(vec2 hl) {
	return (hl.x + hl.y / 255.0) * 2.0 - 1.0;
}

vec2 enc(float v) {
	float x = clamp(v * 0.5 + 0.5, 0.0, 0.99998);
	float s = x * 255.0;
	float hi = floor(s);
	return vec2(hi / 255.0, s - hi);
}

float h_at(vec2 uv) {
	return dec(texture(prev, uv).rg);
}

void fragment() {
	vec2 uv = UV;
	vec4 c = texture(prev, uv);
	float h = dec(c.rg);
	float hp = dec(c.ba);
	float l = h_at(uv - vec2(texel.x, 0.0));
	float r = h_at(uv + vec2(texel.x, 0.0));
	float d = h_at(uv - vec2(0.0, texel.y));
	float u = h_at(uv + vec2(0.0, texel.y));
	float lap = l + r + d + u - 4.0 * h;
	float vel = (h - hp) * damping;
	float hn = h + vel + c2 * lap;
	// A touch of diffusion keeps the grid from ringing at the Nyquist rate.
	hn += smoothing * lap;
	vec2 px = uv / texel;
	for (int i = 0; i < 16; i++) {
		if (i >= imp_n) {
			break;
		}
		vec4 k = imp[i];
		vec2 dd = px - k.xy;
		hn += k.w * exp(-dot(dd, dd) / (k.z * k.z));
	}
	// Very slow pull back to rest so drift never accumulates.
	hn *= 0.9995;
	if (reset) {
		hn = 0.0;
		h = 0.0;
	}
	COLOR = vec4(enc(hn), enc(h));
}
