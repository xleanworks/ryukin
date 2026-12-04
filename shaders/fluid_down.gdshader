// 4x box downsample of the decoded fluid for the CPU readback (coupling).
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D src : filter_linear, repeat_disable;
uniform vec2 src_texel = vec2(0.0104167, 0.00625);

void fragment() {
	vec2 o = src_texel;
	COLOR = (texture(src, UV + vec2(-o.x, -o.y)) + texture(src, UV + vec2(o.x, -o.y))
		+ texture(src, UV + vec2(-o.x, o.y)) + texture(src, UV + vec2(o.x, o.y))) * 0.25;
}
