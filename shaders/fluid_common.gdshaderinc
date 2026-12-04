// Shared helpers for the screen-space stable-fluids passes (scripts/fluid_sim.gd).
// Every state target is RGBA8 (works on every GLES3 / WebGL2 device), so each
// scalar is packed as 16-bit fixed point in two bytes: hi byte + lo byte.
// Velocity is stored normalised: 1.0 = VMAX cells per second (set in fluid_sim.gd).

uniform vec2 texel = vec2(0.0104167, 0.00625); // 1 / grid size

float f_dec(vec2 hl) {
	return (hl.x + hl.y / 255.0) * 2.0 - 1.0;
}

vec2 f_enc(float v) {
	float x = clamp(v * 0.5 + 0.5, 0.0, 0.99998);
	float s = x * 255.0;
	float hi = floor(s);
	return vec2(hi / 255.0, s - hi);
}

// Packed 2-vector (velocity) at a texel centre.
vec2 f_vel(sampler2D t, vec2 uv) {
	vec4 c = texture(t, uv);
	return vec2(f_dec(c.rg), f_dec(c.ba));
}

// Manual bilinear of a packed 2-vector (packed data cannot be filtered by the GPU).
vec2 f_vel_lin(sampler2D t, vec2 uv) {
	vec2 p = uv / texel - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 b = (i + 0.5) * texel;
	vec2 a00 = f_vel(t, b);
	vec2 a10 = f_vel(t, b + vec2(texel.x, 0.0));
	vec2 a01 = f_vel(t, b + vec2(0.0, texel.y));
	vec2 a11 = f_vel(t, b + texel);
	return mix(mix(a00, a10, f.x), mix(a01, a11, f.x), f.y);
}

float f_scalar(sampler2D t, vec2 uv) {
	return f_dec(texture(t, uv).rg);
}

float f_scalar_lin(sampler2D t, vec2 uv) {
	vec2 p = uv / texel - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 b = (i + 0.5) * texel;
	float a00 = f_scalar(t, b);
	float a10 = f_scalar(t, b + vec2(texel.x, 0.0));
	float a01 = f_scalar(t, b + vec2(0.0, texel.y));
	float a11 = f_scalar(t, b + texel);
	return mix(mix(a00, a10, f.x), mix(a01, a11, f.x), f.y);
}

// Velocity splats from touches and fish, in cell units:
//   splat_a = (x, y, radius, dye)   splat_b = (vx, vy, radial push, swirl)
// (velocities normalised like the state).
uniform vec4 splat_a[16];
uniform vec4 splat_b[16];
uniform int splat_n = 0;
