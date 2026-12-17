extends Node

## Bullet Time: slow the world down on a key, in single player.
##
## Hold the key (or press it once, in Toggle mode) and Engine.time_scale eases
## down to the chosen speed: cars, people, bullets and physics all slow down.
## Optionally the game's sound slows with it (AudioServer's playback speed),
## so everything drops in pitch. A screen effect of our own (a CanvasLayer
## under the HUD, marked with MARK) drains the colour, darkens the edges,
## splits the colours a little towards the edges and sends one ripple out on
## the way in. A whoosh plays going in and out, and a slow heartbeat while it
## lasts. All sounds are made in code.
##
## A meter (in the HUD, via hood.ui.add_hud) drains while it is on and fills
## again after: DRAIN_SECONDS of slow motion from full, RECHARGE_SECONDS to
## fill. It ends by itself when the meter is empty. The meter is timed on the
## real clock, never the slowed one.
##
## Single player only: with other players in the session, time can't be
## slowed for one of them, so the key just shows a note; if someone joins
## while it is on, it ends at once. It also ends when the game pauses, and only
## starts while you play (the mouse is captured, not in a menu or the phone).
##
## The game never sets the time scale or the playback speed itself; this mod
## puts both back to what they were when it ends, when the mod is turned off
## and when it is freed.
## Gameplay mod: it changes how the game plays (on your PC only).

const SETTINGS_PATH := "user://mod_settings/bullet_time.cfg"
const MARK := "bullet_time"
const EFFECT_NAME := "BulletTime"

const KEYS := {
	"capslock": {"name": "Caps Lock", "key": KEY_CAPSLOCK},
	"b": {"name": "B", "key": KEY_B},
	"v": {"name": "V", "key": KEY_V},
	"mouse4": {"name": "Mouse side button (back)", "mouse": MOUSE_BUTTON_XBUTTON1},
	"mouse5": {"name": "Mouse side button (forward)", "mouse": MOUSE_BUTTON_XBUTTON2},
}
const KEY_ORDER := ["capslock", "b", "v", "mouse4", "mouse5"]
const MODES := {"hold": "Hold the key", "toggle": "Press to start and stop"}
const MODE_ORDER := ["hold", "toggle"]

const MIN_SPEED := 10        # % of normal speed
const MAX_SPEED := 60
const DEFAULT_SPEED := 25
const ENTER_SECONDS := 0.25  # real seconds to ease in
const EXIT_SECONDS := 0.35
const DRAIN_SECONDS := 6.0
const RECHARGE_SECONDS := 12.0
const RECHARGE_DELAY := 0.8
const MIN_START := 0.15      # share of the meter needed to start
const RIPPLE_SECONDS := 0.6
const NOTE_GAP_MS := 4000

const MIX_RATE := 22050
const SOUND_DB := -3.0
const HEART_DB := -6.0

const SHADER := """
shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap;
uniform float strength = 0.0;
uniform float ripple = -1.0;
void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 from_mid = uv - vec2(0.5);
	float dist = length(from_mid);
	vec2 dir = dist > 0.0001 ? from_mid / dist : vec2(0.0);
	if (ripple >= 0.0) {
		float ring = ripple * 0.9;
		float band = exp(-pow((dist - ring) * 22.0, 2.0));
		uv -= dir * band * 0.018 * (1.0 - ripple);
	}
	float split = 0.006 * strength * smoothstep(0.1, 0.7, dist);
	vec3 col;
	col.r = texture(screen, uv + dir * split).r;
	col.g = texture(screen, uv).g;
	col.b = texture(screen, uv - dir * split).b;
	float luma = dot(col, vec3(0.299, 0.587, 0.114));
	vec3 cool = vec3(luma * 0.9, luma * 0.97, luma * 1.08);
	col = mix(col, cool, 0.7 * strength);
	col *= 1.0 - 0.55 * strength * smoothstep(0.35, 0.85, dist);
	COLOR = vec4(col, 1.0);
}
"""

var hood
var mod_id := "bullet_time"
var key_id := "capslock"
var mode := "hold"
var speed := DEFAULT_SPEED     # % of normal speed while slowed
var slow_sound := true
var effects := true
## Only start while the mouse is captured (playing). Tests turn this off.
var gameplay_only := true
## Tests: pretend this many other players are in the session (-1: ask the game).
var fake_peers := -1

var active := false           # slowed (or easing in)
var level := 0.0              # 0 normal .. 1 fully slowed, eased on the real clock
var meter := 1.0
var _since_active := 99.0
var _ripple := -1.0
var _saved_scale := 1.0
var _saved_playback := 1.0
var _applied := false         # time scale / playback speed are ours right now
var _last_usec := 0
var _last_note := -NOTE_GAP_MS
var _effect: WeakRef
var _meters: Array = []       # WeakRefs to meter widgets
var _heart: AudioStreamPlayer
var _bake_task := -1
var _baked := {}
var _streams := {}


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	process_mode = Node.PROCESS_MODE_ALWAYS   # keep timing (and ending) while the game pauses
	_load_settings()
	start_bake()
	if hood != null and hood.get("ui") != null and hood.ui.has_method("add_hud"):
		hood.ui.add_hud(make_meter, mod_id)
	_last_usec = Time.get_ticks_usec()
	set_process(true)
	if hood != null:
		hood.log_info("Bullet Time ready (%s, %d%%)" % [KEYS[key_id]["name"], speed], mod_id)


func _exit_tree() -> void:
	stop(true)
	if _bake_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


# --- Input --------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	var pressed = null   # true pressed, false released, null not our key
	var k: Dictionary = KEYS.get(key_id, KEYS["capslock"])
	if k.has("key") and event is InputEventKey and not event.echo \
			and (event.keycode == k["key"] or event.physical_keycode == k["key"]):
		pressed = event.pressed
	elif k.has("mouse") and event is InputEventMouseButton and event.button_index == k["mouse"]:
		pressed = event.pressed
	if pressed == null:
		return
	if mode == "toggle":
		if pressed:
			if active:
				stop()
			else:
				start()
		return
	if pressed:
		start()
	else:
		stop()


## Can bullet time start now? Returns "" if so, else why not.
func blocked_reason() -> String:
	if in_coop():
		return "Bullet Time works in single player only."
	if get_tree() != null and get_tree().paused:
		return "paused"
	if gameplay_only and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return "not playing"
	if meter < MIN_START:
		return "Bullet Time is recharging."
	return ""


func in_coop() -> bool:
	if fake_peers >= 0:
		return fake_peers > 0
	var tree := get_tree()
	if tree == null:
		return false
	var mp := tree.get_multiplayer()
	if mp == null or not mp.has_multiplayer_peer() or mp.multiplayer_peer is OfflineMultiplayerPeer:
		return false
	return not mp.get_peers().is_empty()


func start() -> void:
	if active:
		return
	var why := blocked_reason()
	if why != "":
		if why.ends_with(".") and Time.get_ticks_msec() - _last_note > NOTE_GAP_MS:
			_last_note = Time.get_ticks_msec()
			if hood != null and hood.get("ui") != null and hood.ui.has_method("toast"):
				hood.ui.toast(why, 2)
		return
	if not _applied:
		_saved_scale = Engine.time_scale
		_saved_playback = AudioServer.playback_speed_scale
	active = true
	_since_active = 0.0
	_ripple = 0.0
	_finish_bake()
	_make_effect()
	_play("in")
	_start_heart()


## Ease back to normal ([param now]: at once, putting everything back).
func stop(now := false) -> void:
	if active:
		active = false
		_since_active = 0.0
		_play("out")
	_stop_heart()
	if now:
		level = 0.0
		_restore()
		_remove_effect()


# --- Every frame, on the real clock ------------------------------------------------------

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var real := clampf((now - _last_usec) / 1000000.0, 0.0, 0.25)
	_last_usec = now
	tick(real)


## Advances bullet time by [param real] seconds of real time.
func tick(real: float) -> void:
	if active and (in_coop() or (get_tree() != null and get_tree().paused)):
		stop(true)
		return
	_since_active += real
	if active:
		meter = maxf(meter - real / DRAIN_SECONDS, 0.0)
		level = minf(level + real / ENTER_SECONDS, 1.0)
		if meter <= 0.0:
			stop()
	else:
		level = maxf(level - real / EXIT_SECONDS, 0.0)
		if _since_active >= RECHARGE_DELAY:
			meter = minf(meter + real / RECHARGE_SECONDS, 1.0)
	if level > 0.0:
		_apply(level)
	elif _applied:
		_restore()
		_remove_effect()
	if _ripple >= 0.0:
		_ripple += real / RIPPLE_SECONDS
		if _ripple > 1.0:
			_ripple = -1.0
	_update_effect()
	_update_meters()


## The time scale for a slowing [param k] (0..1) at [param percent] speed.
static func scale_at(k: float, percent: int) -> float:
	var target := clampf(percent / 100.0, MIN_SPEED / 100.0, MAX_SPEED / 100.0)
	var e := k * k * (3.0 - 2.0 * k)
	return lerpf(1.0, target, e)


func _apply(k: float) -> void:
	_applied = true
	var s := scale_at(k, speed)
	Engine.time_scale = _saved_scale * s
	AudioServer.playback_speed_scale = _saved_playback * (s if slow_sound else 1.0)


func _restore() -> void:
	if not _applied:
		return
	Engine.time_scale = _saved_scale
	AudioServer.playback_speed_scale = _saved_playback
	_applied = false


# --- Screen effect --------------------------------------------------------------------------

func effect() -> CanvasLayer:
	var n = _effect.get_ref() if _effect != null else null
	return n if n != null and is_instance_valid(n) and not n.is_queued_for_deletion() else null


func _make_effect() -> void:
	if not effects or effect() != null or get_tree() == null:
		return
	var layer := CanvasLayer.new()
	layer.name = EFFECT_NAME
	layer.layer = -1   # over the 3D picture, under the HUD and menus
	layer.set_meta(MARK, true)
	var rect := ColorRect.new()
	rect.name = "Screen"
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var mat := ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = SHADER
	mat.shader = shader
	rect.material = mat
	layer.add_child(rect)
	get_tree().root.add_child(layer)
	_effect = weakref(layer)


func _update_effect() -> void:
	var layer := effect()
	if layer == null:
		return
	var mat := (layer.get_node(^"Screen") as ColorRect).material as ShaderMaterial
	mat.set_shader_parameter("strength", level)
	mat.set_shader_parameter("ripple", _ripple)


func _remove_effect() -> void:
	var layer := effect()
	if layer != null:
		layer.visible = false
		layer.queue_free()
	_effect = null


# --- Meter ---------------------------------------------------------------------------------

## A thin bar at the bottom of the screen, shown while the meter isn't full.
class Meter extends Control:
	var fill := 1.0
	var on := false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		custom_minimum_size = Vector2(220, 10)
		size = custom_minimum_size
		position = Vector2(-110, -64)

	func _draw() -> void:
		if fill >= 1.0 and not on:
			return
		var w := size.x
		draw_rect(Rect2(Vector2.ZERO, Vector2(w, 6)), Color(0, 0, 0, 0.5))
		var color := Color(0.55, 0.85, 1.0) if on else Color(1, 1, 1, 0.75)
		if fill < MIN_START and not on:
			color = Color(1.0, 0.4, 0.3, 0.85)
		draw_rect(Rect2(Vector2(1, 1), Vector2((w - 2) * fill, 4)), color)


func make_meter() -> Control:
	var m := Meter.new()
	m.name = "BulletTimeMeter"
	m.set_meta(MARK, true)
	_meters = _meters.filter(func(w): return w.get_ref() != null)
	_meters.append(weakref(m))
	m.fill = meter
	return m


func _update_meters() -> void:
	for w in _meters:
		var m = w.get_ref()
		if m != null and is_instance_valid(m) and (m.fill != meter or m.on != active):
			m.fill = meter
			m.on = active
			m.queue_redraw()


# --- Sound, made in code ----------------------------------------------------------------------

func start_bake() -> void:
	if _bake_task >= 0 or not _streams.is_empty():
		return
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		_baked = {"in": pcm16(sweep_samples(1.2, 900.0, 60.0, 5)),
			"out": pcm16(sweep_samples(0.9, 70.0, 700.0, 6)),
			"heart": pcm16(heart_samples())})


func _finish_bake() -> void:
	if _bake_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_bake_task)
	_bake_task = -1
	for k in _baked:
		_streams[k] = wav(_baked[k], k == "heart")
	_baked = {}


func _player(stream: AudioStream, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.set_meta(MARK, true)
	p.stream = stream
	p.volume_db = db
	p.bus = &"Sfx" if AudioServer.get_bus_index(&"Sfx") >= 0 else &"Master"
	add_child(p)
	return p


func _play(id: String) -> void:
	if not _streams.has(id):
		return
	var p := _player(_streams[id], SOUND_DB)
	p.name = "BulletTimeSound"
	p.finished.connect(p.queue_free)
	p.play()


func _start_heart() -> void:
	if _heart != null or not _streams.has("heart"):
		return
	_heart = _player(_streams["heart"], HEART_DB)
	_heart.name = "BulletTimeHeart"
	_heart.play()


func _stop_heart() -> void:
	if _heart != null and is_instance_valid(_heart):
		_heart.stop()
		_heart.queue_free()
	_heart = null


static func wav(data: PackedByteArray, loop: bool) -> AudioStreamWAV:
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = MIX_RATE
	s.stereo = false
	s.data = data
	if loop:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = data.size() / 2
	return s


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in samples.size():
		out.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return out


## A whoosh that sweeps from [param from_hz] to [param to_hz]: a sine and
## filtered noise following it, swelling in and out.
static func sweep_samples(seconds: float, from_hz: float, to_hz: float, seed_value: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := int(seconds * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var low := 0.0
	for i in n:
		var k := float(i) / n
		var hz := from_hz * pow(to_hz / from_hz, k)
		phase += TAU * hz / MIX_RATE
		low += (rng.randf_range(-1.0, 1.0) - low) * clampf(hz / 4000.0, 0.01, 0.5)
		var env := sin(PI * k)
		out[i] = clampf((sin(phase) * 0.45 + low * 1.2) * env, -1.0, 1.0)
	return out


## One beat of a slow heart (two low thumps), as a loop.
static func heart_samples() -> PackedFloat32Array:
	var n := int(1.1 * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / MIX_RATE
		var v := 0.0
		for beat in [[0.0, 1.0], [0.28, 0.7]]:
			var d: float = t - float(beat[0])
			if d >= 0.0:
				v += sin(TAU * 48.0 * d) * exp(-d / 0.07) * float(beat[1])
		out[i] = clampf(v * 0.9, -1.0, 1.0)
	return out


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Key"
	var pick := OptionButton.new()
	for i in KEY_ORDER.size():
		pick.add_item(KEYS[KEY_ORDER[i]]["name"], i)
	pick.select(KEY_ORDER.find(key_id))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	var row2 := HBoxContainer.new()
	var label2 := Label.new()
	label2.text = "Mode"
	var pick2 := OptionButton.new()
	for i in MODE_ORDER.size():
		pick2.add_item(MODES[MODE_ORDER[i]], i)
	pick2.select(MODE_ORDER.find(mode))
	row2.add_child(label2)
	row2.add_child(pick2)
	box.add_child(row2)
	var row3 := HBoxContainer.new()
	var label3 := Label.new()
	label3.text = "Slowed speed"
	var slider := HSlider.new()
	slider.min_value = MIN_SPEED
	slider.max_value = MAX_SPEED
	slider.step = 5
	slider.value = speed
	slider.custom_minimum_size = Vector2(180, 0)
	var shown := Label.new()
	shown.text = "%d%%" % speed
	row3.add_child(label3)
	row3.add_child(slider)
	row3.add_child(shown)
	box.add_child(row3)
	var sound_box := CheckBox.new()
	sound_box.text = "Slow the sound too (deeper)"
	sound_box.button_pressed = slow_sound
	box.add_child(sound_box)
	var fx_box := CheckBox.new()
	fx_box.text = "Screen effect"
	fx_box.button_pressed = effects
	box.add_child(fx_box)
	var note := Label.new()
	note.text = "Single player only. %d seconds from a full meter; it refills by itself." % int(DRAIN_SECONDS)
	box.add_child(note)
	pick.item_selected.connect(func(index: int) -> void:
		key_id = KEY_ORDER[clampi(index, 0, KEY_ORDER.size() - 1)]
		_changed())
	pick2.item_selected.connect(func(index: int) -> void:
		mode = MODE_ORDER[clampi(index, 0, MODE_ORDER.size() - 1)]
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		speed = clampi(int(value), MIN_SPEED, MAX_SPEED)
		shown.text = "%d%%" % speed
		_changed())
	sound_box.toggled.connect(func(v: bool) -> void:
		slow_sound = v
		_changed())
	fx_box.toggled.connect(func(v: bool) -> void:
		effects = v
		_changed())


func _changed() -> void:
	_save_settings()
	if not effects:
		_remove_effect()
	elif active:
		_make_effect()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	key_id = String(cfg.get_value("bullet_time", "key", "capslock"))
	if not KEYS.has(key_id):
		key_id = "capslock"
	mode = String(cfg.get_value("bullet_time", "mode", "hold"))
	if not MODES.has(mode):
		mode = "hold"
	speed = clampi(int(cfg.get_value("bullet_time", "speed", DEFAULT_SPEED)), MIN_SPEED, MAX_SPEED)
	slow_sound = bool(cfg.get_value("bullet_time", "slow_sound", true))
	effects = bool(cfg.get_value("bullet_time", "effects", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("bullet_time", "key", key_id)
	cfg.set_value("bullet_time", "mode", mode)
	cfg.set_value("bullet_time", "speed", speed)
	cfg.set_value("bullet_time", "slow_sound", slow_sound)
	cfg.set_value("bullet_time", "effects", effects)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Bullet Time: could not save settings (error %d)" % err, mod_id)
