// The volume you can touch: a full-screen pass over the finished 3D frame
// (backdrop, shafts, caustics, fish, fins, petals, motes) that refracts it
// through the fluid sim like a thick, glassy gel being swirled.
//   * dye is treated as the thickness of a lens; its gradient bends the view
//     (magnify / minify) and lights a soft specular rim on steep edges
//   * velocity smears the view along the flow, curl twists it
//   * where the bend is strongest the three colour channels split slightly
// With a still sim every term is exactly zero, so the frame passes through.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D fluid : filter_linear, repeat_disable;
uniform vec2 fluid_texel = vec2(0.0104167, 0.00625);
uniform float strength = 1.0;
uniform float lens = 0.042;     // dye-gradient bend, in screen heights
uniform float smear = 0.018;    // velocity bend, in screen heights
uniform float twist = 0.012;    // curl bend, in screen heights
uniform float chroma = 0.12;    // channel split as a fraction of the bend
uniform float spec = 0.55;
uniform vec3 spec_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 tint : source_color = vec3(0.93, 0.93, 1.0);
uniform float tint_amount = 0.035;

float A(vec2 uv) {
	return texture(fluid, uv).a;
}

void fragment() {
	vec2 uv = SCREEN_UV;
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
	vec2 off = (-g * lens * 6.0 + v * smear + vec2(-v.y, v.x) * w * twist) * strength;
	float asp = SCREEN_PIXEL_SIZE.x / SCREEN_PIXEL_SIZE.y;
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
	// A thin rim: only the steep band of an edge, not the whole gentle slope.
	float rim = smoothstep(0.05, 0.3, gm) * strength;
	col = mix(col, col * tint, clamp(dye * tint_amount * 4.0, 0.0, tint_amount) * strength);
	col += spec_color * spec * rim * pow(max(facing, 0.0), 3.0) * 0.35;
	col *= 1.0 - 0.1 * rim * max(-facing, 0.0);
	COLOR = vec4(col, 1.0);
}
