// The water surface, seen from below, driven by the GPU heightfield sim.
//  * vertex(): the mesh is displaced by the sim height, plus a soft meniscus
//    that climbs the glass.
//  * fragment(): real underside optics from the sim normal.
//      - Outside Snell's window the ray is totally internally reflected: the
//        surface is a mirror of the tank below. The mirrored point is found by
//        tracing the reflected ray to the back glass and reading it from the
//        screen texture (so fish and petals really appear, upside down,
//        wobbling with the ripples).
//      - Inside the window the ray refracts out into a bright sky gradient,
//        with a Schlick fresnel blend toward the mirror and sharp sun glints.
//      - A bright meniscus line where the water meets the glass.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled;

#include "res://shaders/water_common.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform vec3 water_color : source_color = vec3(0.86, 0.86, 0.99);
uniform vec3 highlight_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 sky_top : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 sky_horizon : source_color = vec3(0.9, 0.9, 1.0);
uniform vec3 sun_color : source_color = vec3(1.0, 0.97, 0.9);
uniform float back_z = -1.6;
uniform float glass_x = 1.9;
uniform float night = 0.0;

varying vec3 wpos;

float meniscus(vec3 w) {
	// Water climbs a few millimetres up each wall it touches.
	float db = max(w.z - back_z, 0.0);
	float ds = max(glass_x - abs(w.x), 0.0);
	return 0.035 * exp(-db / 0.05) + 0.03 * exp(-ds / 0.05);
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 s = water_at_lod(w.xz);
	float y = s.z + meniscus(w);
	VERTEX.y += y;
	wpos = w + vec3(0.0, y, 0.0);
}

vec2 to_screen(vec3 p, mat4 proj, mat4 view) {
	vec4 c = proj * view * vec4(p, 1.0);
	return c.xy / max(c.w, 0.001) * 0.5 + 0.5;
}

void fragment() {
	vec4 s = water_at(wpos.xz);
	vec3 nw = water_normal(s);
	// Meniscus curls the normal toward the glass.
	float db = max(wpos.z - back_z, 0.0);
	nw = normalize(nw + vec3(0.0, 0.0, 0.9 * exp(-db / 0.05)));

	vec3 cam = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 I = normalize(wpos - cam);           // ray from the eye, going up
	vec3 nb = -nw;                            // the normal facing the water
	float cosi = clamp(dot(-I, nb), 0.0, 1.0);
	float eta = 1.333;
	float k = 1.0 - eta * eta * (1.0 - cosi * cosi); // < 0 means total internal reflection
	float window = smoothstep(0.0, 0.14, k);

	// Mirror image of the tank: reflect, run the ray to the back glass, look it up on screen.
	vec3 R = reflect(I, nb);
	float t = (back_z + 0.05 - wpos.z) / min(R.z, -0.05);
	t = clamp(t, 0.0, 6.0);
	vec3 Q = wpos + R * t;
	Q.y = min(Q.y, surf_y - 0.02);
	vec2 suv = to_screen(Q, PROJECTION_MATRIX, VIEW_MATRIX);
	suv += s.xy * 0.012;
	suv = clamp(suv, vec2(0.002), vec2(0.998));
	vec3 mirror = texture(screen_tex, suv).rgb;
	mirror = mix(mirror, water_color, 0.18) * 1.02;

	// Through the window: sky and sun.
	vec3 T = k > 0.0 ? normalize(eta * I + (eta * cosi - sqrt(max(k, 0.0))) * nb) : vec3(0.0, 1.0, 0.0);
	vec3 sun = normalize(-SUN_DIR);
	vec3 sky = mix(sky_horizon, sky_top, smoothstep(0.55, 1.0, T.y));
	// The whole sky hemisphere is squeezed into the window, so its rim is the
	// horizon: darker and a little coloured.
	sky *= mix(0.78, 1.0, smoothstep(0.0, 0.45, k));
	float glint = pow(max(dot(T, sun), 0.0), 900.0) * 6.0 + pow(max(dot(T, sun), 0.0), 60.0) * 0.4;
	// Soft ceiling lights above the tank: refraction through the ripples bends
	// and breaks them up, which is what makes the window read as moving water.
	vec2 tl = T.xz / max(T.y, 0.2);
	float lamp = exp(-dot(tl - vec2(0.35, -0.25), tl - vec2(0.35, -0.25)) / 0.02)
		+ 0.7 * exp(-dot(tl - vec2(-0.45, 0.1), tl - vec2(-0.45, 0.1)) / 0.012);
	sky += sun_color * (glint + lamp * 0.35);
	// Fresnel (Schlick) for the water->air transmission.
	float cost = sqrt(max(k, 0.0));
	float F = 0.02 + 0.98 * pow(1.0 - cost, 5.0);
	vec3 col = mix(mirror, mix(sky, mirror, F), window);

	// Subtle light caught on the crests (seen from below as soft bright streaks).
	float slope = length(s.xy);
	col += highlight_color * clamp(slope * 0.35 + max(s.w - 1.0, 0.0) * 0.08, 0.0, 0.25) * (1.0 - night * 0.5);

	// Meniscus: a thin bright line hugging the back glass, and a soft glow below it.
	float men = exp(-pow((db - 0.012) / 0.018, 2.0));
	col = mix(col, highlight_color, men * 0.55);

	float side = smoothstep(glass_x + 0.02, glass_x - 0.08, abs(wpos.x));
	ALBEDO = col;
	ALPHA = side * 0.94;
}
