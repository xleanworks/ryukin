extends SceneTree
## Headless audio sanity check (not part of the game):
##   godot --headless --script res://tools/audio_check.gd
## Sends a real touch (press + release) through Input, then prints the bus
## layout, volumes and whether the beds are playing.

var main: Node
var frames := 0


func _initialize() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://settings.cfg"))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)


func _process(_d: float) -> bool:
	frames += 1
	if frames == 5:
		print("before input: started=", main.snd.started, " ambience.playing=", main.snd.ambience.playing)
	if frames == 10 or frames == 12:
		var e := InputEventScreenTouch.new()
		e.index = 0
		e.position = Vector2(300, 900)
		e.pressed = frames == 10
		Input.parse_input_event(e)
	if frames == 90:
		print("after first touch:\n", main.snd.debug_state())
		var lay = load("res://default_bus_layout.tres")
		print("bus layout resource: ", lay, "  project audio/buses/default_bus_layout=",
			ProjectSettings.get_setting("audio/buses/default_bus_layout"))
		quit()
	return false
