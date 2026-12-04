// Straight copy (the dye ping-pong partner: a target cannot read itself).
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D src : filter_nearest, repeat_disable;

void fragment() {
	COLOR = texture(src, UV);
}
