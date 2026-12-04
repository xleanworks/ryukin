extends Node
## All the tank's sound: an ambient water bed, optional gentle music and the
## event sounds, mixed on a few buses built in code.
##
## Every sound is original and synthesised offline by tools/gen_audio.py
## (numpy, no samples) into res://audio/. The game never plays the same thing
## twice: each event picks a random variant and jitters its pitch and volume.
##
## Buses (created here, nothing in default_bus_layout):
##   Master   <- hard limiter (ceiling -1.5 dB), Sound toggle mutes it, Volume sets it
##   Ambience    water bed
##   Music       slow pentatonic pad + koto / music-box chimes scheduled in code
##   SFX         event sounds near the surface / front
##   Deep -> SFX lowpass + short reverb: events deep in the tank sound underwater
##   Swish -> SFX the drag layer; its lowpass opens with drag speed
##
## Event sounds are played by a small pool of AudioStreamPlayer2D voices placed
## at the event's screen x, so they pan with where things happen. Each kind
## has a voice cap and a minimum gap (voice limiting).
##
## Web audio only starts after a user gesture: nothing plays until start() is
## called from the first touch.

const DIR := "res://audio/"
const N_VOICES := 12

## name: [files, base dB, max voices, min gap (s), pitch jitter, dB jitter]
const KINDS := {
	"plip": [["plip0", "plip1", "plip2"], -0.5, 3, 0.035, 0.10, 2.0],
	"plink": [["plink0", "plink1", "plink2"], -7.0, 3, 0.03, 0.14, 3.0],
	"gulp": [["gulp0", "gulp1"], -3.0, 2, 0.06, 0.10, 2.0],
	"bubble": [["bubble0", "bubble1", "bubble2"], -17.0, 2, 0.12, 0.18, 4.0],
	"tick": [["tick0", "tick1"], -20.0, 1, 0.25, 0.15, 3.0],
	"swirl": [["swirl"], -5.0, 1, 0.25, 0.08, 1.5],
	"sip": [["sip"], -5.0, 1, 0.5, 0.08, 1.5],
	"nibble": [["nibble"], -11.0, 2, 0.09, 0.15, 3.0],
	"click": [["click0"], -3.0, 2, 0.03, 0.05, 1.0],
	"click_off": [["click1"], -3.0, 2, 0.03, 0.05, 1.0],
}
const AMBIENCE_DB := -3.0
const PAD_DB := -11.0
const CHIME_DB := -9.0
const SWISH_DB := -1.0
## D major pentatonic around the chime's A4.
const SCALE := [293.66, 329.63, 369.99, 440.0, 493.88, 587.33, 659.25, 739.99, 880.0]

var streams := {}
var voices: Array[AudioStreamPlayer2D] = []
var voice_kind: Array[String] = []
var voice_start: Array[float] = []
var kind_last := {}
var started := false
var t := 0.0

var ambience: AudioStreamPlayer
var pad: AudioStreamPlayer
var chimes: Array[AudioStreamPlayer] = []
var chime_i := 0
var chime_t := 3.0
var last_note := 4
var swish: AudioStreamPlayer
var swish_target := 0.0
var swish_level := 0.0
var swish_lp: AudioEffectLowPassFilter

var sound_on := true
var music_on := true
var volume := 0.8
var music_gain := 0.0  # fades 0..1
var screen_w := 1080.0


func _ready() -> void:
	_setup_buses()
	for k in KINDS:
		var arr: Array = []
		for f in KINDS[k][0]:
			var s := _load(f + ".wav")
			if s:
				arr.append(s)
		streams[k] = arr
	for i in N_VOICES:
		var v := AudioStreamPlayer2D.new()
		v.bus = "SFX"
		v.max_distance = 100000.0
		v.attenuation = 0.0001
		v.panning_strength = 0.55
		add_child(v)
		voices.append(v)
		voice_kind.append("")
		voice_start.append(-10.0)

	ambience = AudioStreamPlayer.new()
	ambience.bus = "Ambience"
	ambience.stream = _load("ambience_water.ogg", true)
	ambience.volume_db = -60.0
	add_child(ambience)
	pad = AudioStreamPlayer.new()
	pad.bus = "Music"
	pad.stream = _load("music_pad.ogg", true)
	pad.volume_db = PAD_DB
	add_child(pad)
	var chime := _load("chime.wav")
	for i in 3:
		var c := AudioStreamPlayer.new()
		c.bus = "Music"
		c.stream = chime
		add_child(c)
		chimes.append(c)
	swish = AudioStreamPlayer.new()
	swish.bus = "Swish"
	swish.stream = _load("swish_loop.wav", true)
	swish.volume_db = -80.0
	add_child(swish)
	apply_settings()


func _load(file: String, loop := false) -> AudioStream:
	var path := DIR + file
	if not ResourceLoader.exists(path):
		push_warning("missing sound " + path)
		return null
	var s: AudioStream = load(path)
	if loop:
		if s is AudioStreamOggVorbis:
			s.loop = true
		elif s is AudioStreamWAV:
			var w: AudioStreamWAV = s
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w.loop_begin = 0
			w.loop_end = int(round(w.get_length() * w.mix_rate))
	return s


func _bus(bus_name: String, send: String) -> int:
	var i := AudioServer.get_bus_index(bus_name)
	if i == -1:
		AudioServer.add_bus()
		i = AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, bus_name)
	AudioServer.set_bus_send(i, send)
	return i


func _setup_buses() -> void:
	if AudioServer.get_bus_effect_count(0) == 0:
		if ClassDB.class_exists("AudioEffectHardLimiter"):
			var lim = ClassDB.instantiate("AudioEffectHardLimiter")
			lim.set("ceiling_db", -1.5)
			AudioServer.add_bus_effect(0, lim)
		else:
			var lim2 := AudioEffectLimiter.new()
			lim2.ceiling_db = -1.5
			AudioServer.add_bus_effect(0, lim2)
	_bus("Ambience", "Master")
	_bus("Music", "Master")
	_bus("SFX", "Master")
	var deep := _bus("Deep", "SFX")
	if AudioServer.get_bus_effect_count(deep) == 0:
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = 1500.0
		lp.resonance = 0.6
		AudioServer.add_bus_effect(deep, lp)
		var rv := AudioEffectReverb.new()
		rv.room_size = 0.45
		rv.damping = 0.7
		rv.spread = 0.6
		rv.hipass = 0.1
		rv.dry = 0.85
		rv.wet = 0.28
		rv.predelay_msec = 18.0
		AudioServer.add_bus_effect(deep, rv)
	var sw := _bus("Swish", "SFX")
	if AudioServer.get_bus_effect_count(sw) == 0:
		swish_lp = AudioEffectLowPassFilter.new()
		swish_lp.cutoff_hz = 600.0
		AudioServer.add_bus_effect(sw, swish_lp)
	else:
		swish_lp = AudioServer.get_bus_effect(sw, 0)


## Called on the first touch (web audio needs a user gesture).
func start() -> void:
	if started:
		return
	started = true
	if ambience.stream:
		ambience.play(randf() * 10.0)
		var tw := create_tween()
		tw.tween_property(ambience, "volume_db", AMBIENCE_DB, 2.5).from(-40.0)
	if music_on and pad.stream:
		pad.play(randf() * 20.0)
	chime_t = randf_range(2.0, 4.0)


func apply_settings() -> void:
	AudioServer.set_bus_mute(0, not sound_on)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.0001)))
	if started and music_on and pad.stream and not pad.playing:
		pad.play(randf() * 20.0)


## Plays one event sound.
##   sp: screen position (pans by x)
##   gain_db: extra gain (e.g. harder taps are louder)
##   pitch: extra pitch factor
##   deep: 0 near the surface/front .. 1 deep in the tank (underwater bus)
func play(kind: String, sp := Vector2(-1, -1), gain_db := 0.0, pitch := 1.0, deep := 0.0) -> void:
	if not started or not sound_on or not streams.has(kind):
		return
	var arr: Array = streams[kind]
	if arr.is_empty():
		return
	var cfg: Array = KINDS[kind]
	if t - float(kind_last.get(kind, -10.0)) < cfg[3]:
		return
	# Voice limiting: at most cfg[2] of this kind; steal the oldest one of them.
	var same := []
	for i in N_VOICES:
		if voices[i].playing and voice_kind[i] == kind:
			same.append(i)
	var vi := -1
	if same.size() >= cfg[2]:
		vi = same[0]
		for i in same:
			if voice_start[i] < voice_start[vi]:
				vi = i
	else:
		for i in N_VOICES:
			if not voices[i].playing:
				vi = i
				break
		if vi == -1:
			vi = 0
			for i in N_VOICES:
				if voice_start[i] < voice_start[vi]:
					vi = i
	kind_last[kind] = t
	var v := voices[vi]
	v.stop()
	v.stream = arr[randi() % arr.size()]
	v.bus = "Deep" if deep > 0.45 else "SFX"
	if sp.x < 0.0:
		sp = Vector2(screen_w * 0.5, 0)
	v.position = Vector2(sp.x, sp.y)
	v.pitch_scale = clampf(pitch * (1.0 + randf_range(-cfg[4], cfg[4])) * (1.0 - 0.12 * deep), 0.3, 3.0)
	v.volume_db = cfg[1] + gain_db + randf_range(-cfg[5], cfg[5]) * 0.5 - 3.0 * deep
	v.play()
	voice_kind[vi] = kind
	voice_start[vi] = t


## Drag layer: level 0..1 from the finger speed; it eases in and fades out.
func drag(level: float) -> void:
	swish_target = maxf(swish_target, clampf(level, 0.0, 1.0))


func ui_click(on := true) -> void:
	if not started:
		start()
	play("click" if on else "click_off", Vector2(screen_w * 0.75, 0))


func _process(dt: float) -> void:
	t += dt
	# Swish follows the drag: quick attack, smooth release.
	var rate := 14.0 if swish_target > swish_level else 3.0
	swish_level = lerpf(swish_level, swish_target, minf(1.0, dt * rate))
	swish_target = maxf(swish_target - dt * 4.0, 0.0)
	if swish.stream and started and sound_on:
		if swish_level > 0.01:
			if not swish.playing:
				swish.play(randf() * 1.5)
			swish.volume_db = SWISH_DB + linear_to_db(swish_level)
			swish.pitch_scale = 0.85 + 0.35 * swish_level
			if swish_lp:
				swish_lp.cutoff_hz = 450.0 + 3600.0 * swish_level * swish_level
		elif swish.playing:
			swish.stop()

	# Music: the pad fades with the toggle; chimes are sparse, wandering steps.
	var want := 1.0 if (music_on and started) else 0.0
	music_gain = move_toward(music_gain, want, dt * 0.5)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), linear_to_db(maxf(music_gain, 0.0001)))
	if music_gain <= 0.0 and pad.playing:
		pad.stop()
	if music_on and started and sound_on:
		chime_t -= dt
		if chime_t <= 0.0:
			_chime()
			chime_t = randf_range(3.5, 9.0)
			if randf() < 0.3:
				chime_t = randf_range(0.35, 0.7)  # a little two-note figure


func _chime() -> void:
	if chimes.is_empty() or chimes[0].stream == null:
		return
	last_note = clampi(last_note + [-2, -1, -1, 1, 1, 2, 0][randi() % 7], 0, SCALE.size() - 1)
	var c := chimes[chime_i]
	chime_i = (chime_i + 1) % chimes.size()
	c.pitch_scale = SCALE[last_note] / 440.0
	c.volume_db = CHIME_DB + randf_range(-4.0, 0.0) - (last_note - 4) * 0.6
	c.play()
