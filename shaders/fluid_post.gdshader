// The volume you can touch: a full-screen pass over the finished 3D frame
// (backdrop, shafts, caustics, fish, fins, petals, motes) that refracts it
// through the fluid sim like a thick, glassy gel being swirled.
//   * dye is treated as the thickness of a lens; its gradient bends the view
//     and lights a soft specular rim on steep edges
//   * velocity smears the view along the flow, curl twists it
//   * wisps: a fine noise texture advected by the flow (two-phase flow map)
//     adds streaks and filaments that slide along the currents, so a stir
//     reads as moving water rather than one lens ring
//   * taps send a clean radial pulse (an expanding refraction ring)
// The pass is only drawn while the water is disturbed (fluid_sim.gd), and
// with a still sim every term is exactly zero anyway.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D fluid : filter_linear, repeat_disable;
uniform sampler2D noise_tex : filter_linear, repeat_enable;
uniform vec2 fluid_texel = vec2(0.0104167, 0.00625);
uniform float strength = 1.0;
uniform float lens = 0.042;     // dye-gradient bend, in screen heights
uniform float smear = 0.016;    // velocity bend, in screen heights
uniform float twist = 0.012;    // curl bend, in screen heights
uniform float chroma = 0.12;    // channel split as a fraction of the bend
uniform float spec = 0.55;
uniform vec3 spec_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 tint : source_color = vec3(0.93, 0.93, 1.0);
uniform float tint_amount = 0.035;
uniform float flow_time = 0.0;
uniform float wisp = 1.0;       // wisp strength (quality / taste)
uniform float wisp_scale = 5.0; // noise tiles per screen height
uniform vec4 pulses[4];         // (x, y) uv, age (s), strength; age < 0 = unused
uniform float pulse_speed = 0.55; // screen heights / s

float A(vec2 uv) {
	return texture(fluid, uv).a;
}

void fragment() {
	vec2 uv = SCREEN_UV;
	float asp = SCREEN_PIXEL_SIZE.x / SCREEN_PIXEL_SIZE.y; // = height / width
	vec4 f = texture(fluid, uv);
	vec2 v = (f.rg - 0.5) * 2.0;
	float w = (f.b - 0.5) * 2.0;
	float dye = f.a;
	// Dead zone: 8-bit noise and the faint fish wakes never wobble the view.
	float vl = length(v);
	v *= smoothstep(0.03, 0.12, vl);
	w *= smoothstep(0.04, 0.14, abs(w));
	float dl = smoothstep(0.004, 0.05, dye);
	// Smooth dye gradient: 8 taps on a 2-cell ring (a Sobel-like stencil).
	vec2 dx = vec2(fluid_texel.x * 2.0, 0.0);
	vec2 dy = vec2(0.0, fluid_texel.y * 2.0);
	float ar = A(uv + dx), al = A(uv - dx), ad = A(uv + dy), au = A(uv - dy);
	float a1 = A(uv + dx + dy), a2 = A(uv - dx + dy), a3 = A(uv + dx - dy), a4 = A(uv - dx - dy);
	vec2 g = vec2(2.0 * (ar - al) + (a1 - a2) + (a3 - a4),
		2.0 * (ad - au) + (a1 - a3) + (a2 - a4)) * 0.125 * dl;
	// Offset in screen heights; the x part is rescaled to UV by the aspect.
	vec2 off = -g * lens * 6.0 + v * smear + vec2(-v.y, v.x) * w * twist;

	// Wisps: two phases of noise, each pushed along the flow for half a cycle,
	// cross-faded so the reset of one is hidden by the other.
	float vs = length(v);
	float wk = wisp * clamp(vs * 1.6 + dye * 0.8, 0.0, 1.0);
	float streak = 0.0;
	if (wk > 0.002) {
		vec2 nuv = vec2(uv.x / asp, uv.y) * wisp_scale;
		vec2 fv = vec2(v.x, v.y) * 0.9; // flow in noise tiles per cycle
		float ph0 = fract(flow_time * 0.6);
		float ph1 = fract(flow_time * 0.6 + 0.5);
		vec2 n0 = texture(noise_tex, nuv - fv * ph0).rg;
		vec2 n1 = texture(noise_tex, nuv - fv * ph1 + vec2(0.37, 0.61)).rg;
		float bl = abs(ph0 * 2.0 - 1.0);
		vec2 n = mix(n0, n1, bl) - 0.5;
		// Fine filaments: the noise gradient, stretched across the flow.
		vec2 across = vs > 1e-4 ? vec2(-v.y, v.x) / vs : vec2(0.0);
		off += (n * 0.006 + across * n.x * 0.01) * wk;
		streak = (n.x + n.y) * wk;
	}

	// Tap pulses: a thin refraction ring racing outward and fading.
	float ring_light = 0.0;
	for (int i = 0; i < 4; i++) {
		vec4 p = pulses[i];
		if (p.z < 0.0 || p.z > 1.4) {
			continue;
		}
		vec2 d = (uv - p.xy) * vec2(1.0 / asp, 1.0);
		float r = length(d);
		float R = p.z * pulse_speed + 0.02;
		float band = (r - R) / (0.035 + p.z * 0.03);
		float prof = band * exp(-band * band); // derivative-of-gaussian ring
		float fade = p.w * (1.0 - smoothstep(0.0, 1.4, p.z)) * smoothstep(0.0, 0.05, p.z);
		vec2 dir = r > 1e-4 ? d / r : vec2(0.0);
		off += dir * prof * fade * 0.018;
		ring_light += exp(-band * band) * fade;
	}

	off *= strength;
	vec2 o = off * vec2(asp, 1.0);
	float c = chroma * clamp(length(off) * 40.0, 0.0, 1.0);
	vec3 col;
	col.r = texture(screen_tex, uv + o * (1.0 + c)).r;
	col.g = texture(screen_tex, uv + o).g;
	col.b = texture(screen_tex, uv + o * (1.0 - c)).b;
	// Glassy body: a whisper of tint inside the disturbed volume, a soft
	// specular rim where the "gel" is steep and faces the light (up-left),
	// and a faint shade on the far side.
	float gm = length(g) * 6.0;
	vec2 gn = gm > 1e-4 ? g * 6.0 / gm : vec2(0.0);
	float facing = dot(gn, normalize(vec2(0.6, 0.8)));
	float rim = smoothstep(0.05, 0.3, gm) * strength;
	col = mix(col, col * tint, clamp(dye * tint_amount * 4.0, 0.0, tint_amount) * strength);
	col += spec_color * spec * rim * pow(max(facing, 0.0), 3.0) * 0.35;
	col *= 1.0 - 0.1 * rim * max(-facing, 0.0);
	// Wisps catch a little light; pulses a faint bright crest.
	col += spec_color * (max(streak, 0.0) * 0.07 + ring_light * 0.05) * strength;
	COLOR = vec4(col, 1.0);
}
