extends Node

## Street Rush: the feeling of speed when you go fast.
##
## Past a starting speed (70 km/h by default) the picture starts to rush: a
## zoom blur pulls the edges of the screen toward the middle, the colours
## split a little at the edges, white speed lines streak outward, the
## corners darken, the camera trembles and a wind roar rises. All of it grows
## with your speed and fades away as you slow down.
##
## The speed is the speed of the camera the game draws with, measured every
## frame (a jump of more than TELEPORT metres in one frame, like a respawn,
## counts as standing still), so it works in any car and needs nothing from
## the game. The screen effect is a CanvasLayer of this mod's own under the
## HUD, marked with MARK; the tremble moves the camera's h_offset/v_offset
## and puts them back exactly when it stops, and the wind is made in code.
## A client mod: only your own screen and speakers change.

const SETTINGS_PATH := "user://mod_settings/street_rush.cfg"
const SECTION := "rush"
const MARK := "street_rush"
const OFFSETS_META := "street_rush_offsets"

const MIN_START := 40         # km/h
const MAX_START := 120
const DEFAULT_START := 70
const RAMP_KMH := 110.0       # the whole effect this far above the start
const KMH := 3.6
const TELEPORT := 60.0        # metres in one frame
const SPEED_RATE := 3.0       # how fast the measured speed follows (per second)
const AMOUNT_RATE := 4.0
const SHAKE_METRES := 0.035   # camera tremble at full effect
const MIX_RATE := 22050
const WIND_LOW_DB := -40.0
const WIND_HIGH_DB := -7.0

const SHADER := """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float amount = 0.0;
uniform float t = 0.0;
uniform float lines = 1.0;

float hash(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = uv - vec2(0.5);
	vec2 da = vec2(d.x * SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x, d.y);
	float r = length(da);
	float pull = amount * 0.05 * smoothstep(0.08, 0.75, r);
	vec3 col = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		col += texture(screen_tex, uv - d * pull * float(i) / 7.0).rgb;
	}
	col /= 8.0;
	col.r = mix(col.r, texture(screen_tex, uv + d * pull * 0.6).r, 0.5);
	col.b = mix(col.b, texture(screen_tex, uv - d * pull * 1.2).b, 0.5);
	float a = (atan(da.y, da.x) + PI) / TAU * 180.0;
	float h = hash(floor(a));
	float across = abs(fract(a) - 0.5);
	float head = mix(0.15, 1.0, fract(h * 7.31 + t * (0.6 + 1.4 * h)));
	float len = 0.12 + 0.2 * h;
	float along = clamp((r - (head - len)) / len, 0.0, 1.0) * step(r, head);
	float streak = along * (1.0 - smoothstep(0.05, 0.22, across)) * step(0.72, h) * smoothstep(0.18, 0.45, r);
	col += vec3(0.85, 0.92, 1.0) * streak * amount * 0.55 * lines;
	col *= 1.0 - amount * 0.4 * smoothstep(0.35, 0.95, r);
	COLOR = vec4(col, 1.0);
}
"""

var hood
var mod_id := "street_rush"
var enabled := true
var effect_on := true
var lines := true
var shake := true
var wind := true
var start_kmh := DEFAULT_START
var strength := 100           # %

var speed := 0.0              # metres per second, smoothed
var amount := 0.0             # 0 .. 1, eased
var _clock := 0.0
var _camera: Camera3D         # the camera measured (and maybe trembled) last
var _last_pos := Vector3.ZERO
var _set_offsets := Vector2.ZERO
var _effect: CanvasLayer
var _rect: ColorRect
var _wind: AudioStreamPlayer
var _reload_in := 0.0
var _bake_task := -1
var _baked := PackedByteArray()
var _wind_stream: AudioStreamWAV
var _noise := FastNoiseLite.new()


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_noise.frequency = 2.5
	start_bake()
	set_process(true)
	if hood != null and hood.has_method("log_info"):
		hood.log_info("Street Rush ready (from %d km/h)" % start_kmh, mod_id)


func _exit_tree() -> void:
	_release_camera()
	_remove_effect()
	_stop_wind()
	if _bake_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


func _process(delta: float) -> void:
	tick(delta)


## The camera the game draws with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## How much of the effect a speed in metres per second gives (0 .. 1).
static func amount_for(metres_per_second: float, from_kmh: int, percent: int) -> float:
	var k := clampf((metres_per_second * KMH - from_kmh) / RAMP_KMH, 0.0, 1.0)
	return k * k * (3.0 - 2.0 * k) * clampf(percent / 100.0, 0.0, 1.0)


func tick(delta: float) -> void:
	_reload_in -= delta
	if _reload_in <= 0.0:
		_reload_in = 2.0
		_load_settings()   # the settings card may belong to another copy of this script
	_clock += delta
	var camera := active_camera()
	if camera != _camera:
		_release_camera()
		_camera = camera
		speed = 0.0
		if camera != null:
			_last_pos = camera.global_position
	if camera != null and delta > 0.0:
		var pos := camera.global_position
		var moved := pos.distance_to(_last_pos)
		var raw := moved / delta if moved < TELEPORT else 0.0
		speed += (raw - speed) * minf(1.0, delta * SPEED_RATE)
		_last_pos = pos
	var target := amount_for(speed, start_kmh, strength) if enabled and camera != null else 0.0
	amount += (target - amount) * minf(1.0, delta * AMOUNT_RATE)
	if amount < 0.002 and target == 0.0:
		amount = 0.0
	_apply(camera)


func _apply(camera: Camera3D) -> void:
	if amount > 0.01 and effect_on:
		_make_effect()
		_rect.material.set_shader_parameter("amount", amount)
		_rect.material.set_shader_parameter("t", _clock)
		_rect.material.set_shader_parameter("lines", 1.0 if lines else 0.0)
		_effect.visible = true
	elif _effect != null:
		_effect.visible = false
		if not effect_on:
			_remove_effect()
	if camera != null and shake and amount > 0.01:
		_tremble(camera)
	else:
		_release_camera()
	if wind and amount > 0.02:
		_start_wind()
		_wind.volume_db = lerpf(WIND_LOW_DB, WIND_HIGH_DB, sqrt(amount))
		_wind.pitch_scale = 0.8 + 0.5 * amount
	else:
		_stop_wind()


# --- Camera tremble ----------------------------------------------------------------------

func _tremble(camera: Camera3D) -> void:
	var now := Vector2(camera.h_offset, camera.v_offset)
	var base: Vector2 = camera.get_meta(OFFSETS_META, now)   # the first time: as they are
	if camera.has_meta(OFFSETS_META):
		# An offset that is no longer what we set was moved by the game: that is its new base.
		if not is_equal_approx(now.x, _set_offsets.x):
			base.x = now.x
		if not is_equal_approx(now.y, _set_offsets.y):
			base.y = now.y
	camera.set_meta(OFFSETS_META, base)
	var a := SHAKE_METRES * amount
	_set_offsets = base + Vector2(_noise.get_noise_1d(_clock * 60.0), _noise.get_noise_1d(_clock * 60.0 + 500.0)) * a
	camera.h_offset = _set_offsets.x
	camera.v_offset = _set_offsets.y


## Puts the camera's offsets back to what they were before the tremble.
func _release_camera() -> void:
	if _camera != null and is_instance_valid(_camera) and _camera.has_meta(OFFSETS_META):
		var base: Vector2 = _camera.get_meta(OFFSETS_META)
		if is_equal_approx(_camera.h_offset, _set_offsets.x):
			_camera.h_offset = base.x
		if is_equal_approx(_camera.v_offset, _set_offsets.y):
			_camera.v_offset = base.y
		_camera.remove_meta(OFFSETS_META)
	_set_offsets = Vector2.ZERO


# --- Screen effect -----------------------------------------------------------------------

func _make_effect() -> void:
	if _effect != null and is_instance_valid(_effect):
		return
	_effect = CanvasLayer.new()
	_effect.name = "StreetRush"
	_effect.layer = -1   # over the 3D picture, under the game's HUD
	_effect.set_meta(MARK, true)
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SHADER
	_rect.material = mat
	_effect.add_child(_rect)
	add_child(_effect)


func _remove_effect() -> void:
	if _effect != null and is_instance_valid(_effect):
		remove_child(_effect)
		_effect.queue_free()
	_effect = null
	_rect = null


# --- Wind, made in code -----------------------------------------------------------------

func start_bake() -> void:
	if _bake_task >= 0 or _wind_stream != null:
		return
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		_baked = pcm16(wind_samples()))


func _finish_bake() -> void:
	if _bake_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_bake_task)
	_bake_task = -1
	_wind_stream = AudioStreamWAV.new()
	_wind_stream.format = AudioStreamWAV.FORMAT_16_BITS
	_wind_stream.mix_rate = MIX_RATE
	_wind_stream.data = _baked
	_wind_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_wind_stream.loop_begin = 0
	_wind_stream.loop_end = _baked.size() / 2
	_baked = PackedByteArray()


func _start_wind() -> void:
	if _wind != null:
		return
	_finish_bake()
	if _wind_stream == null:
		return
	_wind = AudioStreamPlayer.new()
	_wind.name = "StreetRushWind"
	_wind.set_meta(MARK, true)
	_wind.stream = _wind_stream
	_wind.volume_db = WIND_LOW_DB
	_wind.bus = &"Sfx" if AudioServer.get_bus_index(&"Sfx") >= 0 else &"Master"
	add_child(_wind)
	_wind.play()


func _stop_wind() -> void:
	if _wind != null and is_instance_valid(_wind):
		_wind.stop()
		remove_child(_wind)
		_wind.queue_free()
	_wind = null


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in samples.size():
		out.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return out


## Four seconds of rushing wind that loops cleanly: filtered noise with slow
## gusts, its two ends cross-faded.
static func wind_samples() -> PackedFloat32Array:
	var n := 4 * MIX_RATE
	var fade := MIX_RATE / 2
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var low := 0.0
	var band := 0.0
	for i in raw.size():
		var t := float(i) / MIX_RATE
		var gust := 0.65 + 0.2 * sin(TAU * 0.25 * t) + 0.15 * sin(TAU * 0.75 * t + 1.3)
		low += (rng.randf_range(-1.0, 1.0) - low) * 0.08
		band += (low - band) * 0.3
		raw[i] = (low * 2.4 - band * 0.9) * gust
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var v := raw[i]
		if i < fade:   # blend the tail in, so the loop has no seam
			var k := float(i) / fade
			v = raw[i] * k + raw[n + i] * (1.0 - k)
		out[i] = clampf(v * 0.8, -1.0, 1.0)
	return out


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := _check(box, "Rush when I go fast", enabled)
	var fx := _check(box, "Screen effect (zoom blur, colour split, dark corners)", effect_on)
	var line_box := _check(box, "Speed lines", lines)
	var shake_box := _check(box, "Camera tremble", shake)
	var wind_box := _check(box, "Wind sound", wind)
	var from := _slider(box, "Starts at", MIN_START, MAX_START, 10, start_kmh, "%d km/h")
	var power := _slider(box, "Strength", 25, 100, 5, strength, "%d%%")
	var note := Label.new()
	note.text = "Only your own screen changes. Works in co-op."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_save_settings())
	fx.toggled.connect(func(v: bool) -> void:
		effect_on = v
		_save_settings())
	line_box.toggled.connect(func(v: bool) -> void:
		lines = v
		_save_settings())
	shake_box.toggled.connect(func(v: bool) -> void:
		shake = v
		_save_settings())
	wind_box.toggled.connect(func(v: bool) -> void:
		wind = v
		_save_settings())
	from.value_changed.connect(func(v: float) -> void:
		start_kmh = clampi(int(v), MIN_START, MAX_START)
		_save_settings())
	power.value_changed.connect(func(v: float) -> void:
		strength = clampi(int(v), 25, 100)
		_save_settings())


func _check(box, text: String, value: bool) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = value
	box.add_child(c)
	return c


func _slider(box, title: String, lo: int, hi: int, step: int, value: int, fmt: String) -> HSlider:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(180, 0)
	var shown := Label.new()
	shown.text = fmt % value
	slider.value_changed.connect(func(v: float) -> void: shown.text = fmt % int(v))
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	return slider


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	enabled = bool(cfg.get_value(SECTION, "enabled", true))
	effect_on = bool(cfg.get_value(SECTION, "effect", true))
	lines = bool(cfg.get_value(SECTION, "lines", true))
	shake = bool(cfg.get_value(SECTION, "shake", true))
	wind = bool(cfg.get_value(SECTION, "wind", true))
	start_kmh = clampi(int(cfg.get_value(SECTION, "start_kmh", DEFAULT_START)), MIN_START, MAX_START)
	strength = clampi(int(cfg.get_value(SECTION, "strength", 100)), 25, 100)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "enabled", enabled)
	cfg.set_value(SECTION, "effect", effect_on)
	cfg.set_value(SECTION, "lines", lines)
	cfg.set_value(SECTION, "shake", shake)
	cfg.set_value(SECTION, "wind", wind)
	cfg.set_value(SECTION, "start_kmh", start_kmh)
	cfg.set_value(SECTION, "strength", strength)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null and hood.has_method("log_info"):
		hood.log_info("Street Rush: could not save settings (error %d)" % err, mod_id)
