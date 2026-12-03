// Shared water lookups for every shader that is lit by (or is) the water.
// water_tex : decoded sim (RG slope, B height, A caustic focus), see sim_out.gdshader
// caustic_tex: tileable animated Voronoi caustic web, see caustic_pattern.gdshader
// The world rectangle of the sim and the per-preset tints are plain uniforms that
// main.gd pushes to every water-lit material (global uniforms are avoided because
// the headless dummy renderer used by CI rejects them).

uniform sampler2D water_tex : filter_linear, repeat_disable;
uniform sampler2D caustic_tex : filter_linear, repeat_enable;

uniform vec4 water_rect = vec4(-1.93, -1.6, 0.259, 0.357); // x0, z0, 1/width, 1/depth
uniform float surf_y = 2.45;
uniform vec4 caustic_tint = vec4(1.0, 0.98, 0.93, 1.0); // rgb tint, a = overall strength
uniform vec4 water_fog = vec4(0.6, 0.62, 0.88, 1.0); // rgb deep-water colour, a = density

const float WATER_SLOPE_RANGE = 1.0;
const float WATER_HEIGHT_SCALE = 0.05;
// Direction the light travels: down, from above the front of the tank toward
// the back glass, a little to the left (so flanks facing the viewer are lit).
const vec3 SUN_DIR = vec3(-0.12, -1.0, -0.45);

vec2 water_uv(vec2 xz) {
	return (xz - water_rect.xy) * water_rect.zw;
}

// x: slope dh/dx, y: slope dh/dz, z: height in world units, w: caustic focus (1 = flat)
vec4 water_at(vec2 xz) {
	vec4 t = texture(water_tex, clamp(water_uv(xz), vec2(0.0), vec2(1.0)));
	return vec4((t.rg - 0.5) * 2.0 * WATER_SLOPE_RANGE, (t.b - 0.5) * 2.0 * WATER_HEIGHT_SCALE, t.a * 4.0);
}

vec4 water_at_lod(vec2 xz) {
	vec4 t = textureLod(water_tex, clamp(water_uv(xz), vec2(0.0), vec2(1.0)), 0.0);
	return vec4((t.rg - 0.5) * 2.0 * WATER_SLOPE_RANGE, (t.b - 0.5) * 2.0 * WATER_HEIGHT_SCALE, t.a * 4.0);
}

vec3 water_normal(vec4 w) {
	return normalize(vec3(-w.x, 1.0, -w.y));
}

// Caustic light reaching world point p (0 = none, ~1 = a bright line).
// The point is traced back up along the sun direction to the surface; the
// slope there warps the Voronoi web (so ripples sweep through it), and the
// sim's own Jacobian focus adds the bright rings ripples really make.
float water_caustic(vec3 p, float scale) {
	float depth = max(surf_y - p.y, 0.0);
	vec2 s = p.xz + SUN_DIR.xz / SUN_DIR.y * depth;
	vec4 w = water_at(s);
	vec2 warp = w.xy * (0.25 + depth * 0.12);
	// The focal web shifts with depth (a cheap stand-in for the caustic volume),
	// so vertical flanks show a web instead of vertical streaks.
	vec2 q = (s + vec2(0.0, depth * 0.55)) * scale * 0.42 + warp;
	float a = texture(caustic_tex, q).r;
	float b = texture(caustic_tex, q * 1.37 + vec2(0.31, 0.17) - warp * 0.5).g;
	float web = pow(a * 0.55 + b * 0.45, 1.4) * 1.5;
	float focus = clamp(w.w - 1.0, -0.8, 2.5);
	// Rings from the sim brighten and darken the web and add their own light.
	float c = web * clamp(1.0 + focus * 1.1, 0.15, 3.0) + max(focus, 0.0) * 0.45;
	// Caustics blur and fade with depth.
	return c * mix(1.0, 0.35, clamp(depth / 4.5, 0.0, 1.0));
}

// Caustics on a vertical wall facing the viewer (the back glass). The web is
// laid out in the wall's own x-y plane so it does not smear into streaks; the
// slope and focus come from the strip of surface in front of the wall, so a
// ring reaching the glass sweeps down it as a bright band.
float water_caustic_wall(vec3 p, float scale) {
	float depth = max(surf_y - p.y, 0.0);
	vec2 s = vec2(p.x + SUN_DIR.x / SUN_DIR.y * depth, p.z + 0.08 + depth * 0.22);
	vec4 w = water_at(s);
	vec2 warp = w.xy * (0.3 + depth * 0.1);
	vec2 q = vec2(p.x, p.y * 0.85) * scale * 0.42 + warp;
	float a = texture(caustic_tex, q).r;
	float b = texture(caustic_tex, q * 1.37 + vec2(0.31, 0.17) - warp * 0.5).g;
	float web = pow(a * 0.55 + b * 0.45, 1.4) * 1.5;
	float focus = clamp(w.w - 1.0, -0.8, 2.5);
	float c = web * clamp(1.0 + focus * 1.1, 0.15, 3.0) + max(focus, 0.0) * 0.45;
	return c * mix(1.0, 0.3, clamp(depth / 4.5, 0.0, 1.0));
}

// Depth absorption: how much of the surface light survives to this point and
// the in-scattered fog colour. view_dist is the water path toward the camera.
vec3 water_transmit(vec3 p, float view_dist) {
	float depth = max(surf_y - p.y, 0.0);
	float d = depth * 0.5 + view_dist * 0.2;
	return exp(-vec3(0.14, 0.08, 0.04) * d * water_fog.a);
}

float water_fog_amount(vec3 p, float view_dist) {
	float depth = max(surf_y - p.y, 0.0);
	return clamp((depth * 0.045 + view_dist * 0.015) * water_fog.a, 0.0, 0.5);
}
