extends Node

## Title Storm: a thunderstorm on HOOD's title screen.
##
## The title screen is a 3D room (the game's MenuOffice: the boss office with
## the menu on a CRT monitor). When it shows, this mod adds one node of its
## own to it (TitleStorm, marked with the MARK meta) holding:
## - Lightning: a shadowed OmniLight3D up beside the desk and an unshadowed
##   DirectionalLight3D, both dark until a strike. A strike is a short burst of
##   flickers (FLASHES). The first comes just after the monitor powers on, the
##   rest at random every MIN_GAP to MAX_GAP seconds.
## - Thunder: a rumble after each strike, a moment later the further off it is.
## - Rain: a quiet hiss on a loop.
## - Neon: a coloured light to the side of the desk, breathing slowly and now
##   and then buzzing off for a moment, like a sign outside the window.
## - A darker room (optional): the room's own lights and ambient light are
##   turned down to DARK_FACTOR, so the flashes and the neon carry the scene.
##   Their values are kept in meta and put back exactly when the storm stops.
##
## Every sound is made in code (noise shaped into thunder and rain) on a
## worker thread at start-up; no files, no game assets. When a session starts
## the game frees the room, and our node goes with it. Nothing of the game's
## is changed apart from the light energies above, and those come back.
## Client mod: only your own title screen changes.

const SETTINGS_PATH := "user://mod_settings/title_storm.cfg"
const MARK := "title_storm"                 # meta on every node this mod adds
const ORIGINAL := "title_storm_original"    # meta: a light's or environment's values before we dimmed them
const OFFICE_CLASS := "MenuOffice"
const RIG_NAME := "TitleStorm"

const FLASH_COLOR := Color(0.74, 0.84, 1.0)
const FLASH_ENERGY := 14.0       # the omni light at a strike's peak
const SKY_ENERGY := 2.2          # the directional light at a strike's peak
const FLASH_RANGE := 16.0
## Strike shapes: [start, length, peak] flickers, in seconds and 0..1.
const FLASHES := [
	[[0.0, 0.07, 1.0], [0.12, 0.05, 0.45], [0.22, 0.35, 0.8]],
	[[0.0, 0.05, 0.6], [0.08, 0.06, 1.0], [0.2, 0.05, 0.3], [0.3, 0.45, 0.7]],
	[[0.0, 0.4, 1.0]],
	[[0.0, 0.05, 0.9], [0.1, 0.04, 0.5], [0.17, 0.05, 1.0], [0.26, 0.3, 0.5]],
]
const MIN_GAP := 7.0
const MAX_GAP := 16.0
const FIRST_STRIKE_DELAY := 0.15   # after the monitor lights
const THUNDER_MIN_DELAY := 0.2
const THUNDER_MAX_DELAY := 1.4

const NEON_COLORS := {
	"magenta": Color(1.0, 0.16, 0.6),
	"cyan": Color(0.08, 0.85, 1.0),
	"amber": Color(1.0, 0.52, 0.1),
	"off": Color(0, 0, 0),
}
const NEON_ORDER := ["magenta", "cyan", "amber", "off"]
const NEON_NAMES := {"magenta": "Magenta", "cyan": "Cyan", "amber": "Amber", "off": "Off"}
const NEON_ENERGY := 2.4
const NEON_RANGE := 7.0
const DARK_FACTOR := 0.45

const MIX_RATE := 16000
const THUNDER_SECONDS := 4.5
const THUNDER_KINDS := 3
const RAIN_SECONDS := 3.0
const RAIN_FADE := 0.5           # seconds blended across the loop point
const RAIN_DB := -20.0
const THUNDER_DB := -2.0         # at 100% volume

const DEFAULT_NEON := "magenta"
const DEFAULT_VOLUME := 80

var hood
var mod_id := "title_storm"
var lightning := true
var volume := DEFAULT_VOLUME   # thunder and rain, 0..100
var rain_sound := true
var neon := DEFAULT_NEON
var darker := true

var _office: WeakRef
var _rig: WeakRef
var _rng := RandomNumberGenerator.new()
var _was_lit := false
var _next_strike := -1.0       # seconds until the next strike; < 0: none planned
var _flash_t := -1.0           # seconds into the current strike; < 0: none
var _flash: Array = []
var _thunder_in := -1.0        # seconds until the strike's thunder; < 0: none
var _clock := 0.0
var _neon_cut := 0.0           # seconds the neon stays off
var _bake_task := -1
var _baked := {}               # "thunder": [PackedByteArray], "rain": PackedByteArray (filled by the worker)
var _thunder_streams: Array = []
var _rain_stream: AudioStreamWAV
var _thunder_next := 0


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_rng.randomize()
	_load_settings()
	start_bake()
	if hood != null and hood.get("ui") != null and hood.ui.has_method("on_node"):
		hood.ui.on_node(OFFICE_CLASS, _on_office)
	if hood != null:
		hood.log_info("Title Storm ready", mod_id)


func _exit_tree() -> void:
	remove_storm()
	if _bake_task >= 0:
		# The worker writes into this node: never leave it running behind us.
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


func _on_office(office: Node) -> void:
	if not is_instance_valid(office) or not office is Node3D:
		return
	_office = weakref(office)
	if not office.tree_exiting.is_connected(_on_office_leaving):
		office.tree_exiting.connect(_on_office_leaving.bind(office))
	build()


func _on_office_leaving(office: Node) -> void:
	if office_node() == office:
		_restore_room(office)
		_rig = null
		_office = null
		set_process(false)


func office_node() -> Node3D:
	var n = _office.get_ref() if _office != null else null
	return n if n != null and is_instance_valid(n) else null


func rig() -> Node3D:
	var n = _rig.get_ref() if _rig != null else null
	return n if n != null and is_instance_valid(n) else null


func is_active() -> bool:
	return lightning or volume > 0 or neon != "off" or darker


# --- Building the storm ----------------------------------------------------------

## Make (or make again) the storm in the room to match the settings.
func build() -> void:
	var office := office_node()
	remove_storm()
	if office == null or not is_active() or not office.is_inside_tree():
		return
	_office = weakref(office)
	_finish_bake()
	var r := Node3D.new()
	r.name = RIG_NAME
	r.set_meta(MARK, true)
	office.add_child(r, false, Node.INTERNAL_MODE_BACK)
	_rig = weakref(r)
	var aim := focus(office)
	var rest := rest_shot(office)
	var side := rest.basis.x.normalized()
	var back := rest.basis.z.normalized()

	var flash := OmniLight3D.new()
	flash.name = "Lightning"
	flash.light_color = FLASH_COLOR
	flash.light_energy = 0.0
	flash.omni_range = FLASH_RANGE
	flash.shadow_enabled = true
	flash.position = aim + side * 2.6 + Vector3.UP * 2.0 - back * 1.2
	_mark(flash)
	r.add_child(flash)

	var sky := DirectionalLight3D.new()
	sky.name = "Sky"
	sky.light_color = FLASH_COLOR
	sky.light_energy = 0.0
	sky.shadow_enabled = false
	_mark(sky)
	r.add_child(sky)
	var from := side * 2.0 + Vector3.UP * 3.0 + back
	sky.look_at_from_position(aim + from, aim, Vector3.UP if absf(from.normalized().y) < 0.99 else Vector3.FORWARD)

	if neon != "off":
		var sign_light := OmniLight3D.new()
		sign_light.name = "Neon"
		sign_light.light_color = NEON_COLORS[neon]
		sign_light.light_energy = NEON_ENERGY
		sign_light.omni_range = NEON_RANGE
		sign_light.shadow_enabled = false
		sign_light.position = aim - side * 2.4 + Vector3.UP * 0.8 - back * 0.6
		_mark(sign_light)
		r.add_child(sign_light)

	var bus := sound_bus()
	if volume > 0 and rain_sound and _rain_stream != null:
		var rain := AudioStreamPlayer.new()
		rain.name = "Rain"
		rain.stream = _rain_stream
		rain.bus = bus
		rain.volume_db = RAIN_DB + volume_db(volume)
		_mark(rain)
		r.add_child(rain)
		rain.play()
	for i in 2:
		var thunder := AudioStreamPlayer.new()
		thunder.name = "Thunder%d" % i
		thunder.bus = bus
		_mark(thunder)
		r.add_child(thunder)

	if darker:
		_dim_room(office)
	_was_lit = false
	_next_strike = -1.0
	_flash_t = -1.0
	_thunder_in = -1.0
	set_process(true)


## Take the storm away and give the room its lights back.
func remove_storm() -> void:
	var office := office_node()
	if office != null:
		_restore_room(office)
		for c in office.get_children(true):
			if c.has_meta(MARK):
				office.remove_child(c)
				c.queue_free()
	var r := rig()
	if r != null:
		if r.get_parent() != null:
			r.get_parent().remove_child(r)
		r.queue_free()
	_rig = null
	set_process(false)


static func _mark(n: Node) -> void:
	n.set_meta(MARK, true)


## The point the room's shot is about: the office's own (between the tenant's
## head and the monitor), else a little in front of its camera.
static func focus(office: Node3D) -> Vector3:
	if office.has_method("fly_in_aim"):
		var p = office.fly_in_aim()
		if p is Vector3:
			return p
	var rest := rest_shot(office)
	return rest.origin - rest.basis.z * 2.0


## The camera's resting shot in the office's space (where it ends the push-in).
static func rest_shot(office: Node3D) -> Transform3D:
	if office.has_method("fly_in_transform"):
		var t = office.fly_in_transform(1.0)
		if t is Transform3D:
			return t
	var cam = office.get("camera")
	if cam is Camera3D:
		return cam.transform
	return Transform3D.IDENTITY


static func sound_bus() -> StringName:
	return &"Sfx" if AudioServer.get_bus_index(&"Sfx") >= 0 else &"Master"


static func volume_db(percent: int) -> float:
	return linear_to_db(clampf(percent / 100.0, 0.0001, 1.0))


# --- Darker room -------------------------------------------------------------------

## The room's own lights and environments (never ours).
func _room_parts(office: Node3D) -> Array:
	var parts := []
	for n in office.find_children("*", "Light3D", true, false):
		if not n.has_meta(MARK) and not _is_ours(n):
			parts.append(n)
	var envs := {}
	for n in office.find_children("*", "WorldEnvironment", true, false):
		if n.environment != null:
			envs[n.environment.get_instance_id()] = n.environment
	var cam = office.get("camera")
	if cam is Camera3D and cam.environment != null:
		envs[cam.environment.get_instance_id()] = cam.environment
	parts.append_array(envs.values())
	return parts


func _is_ours(n: Node) -> bool:
	var p := n.get_parent()
	while p != null:
		if p.has_meta(MARK):
			return true
		p = p.get_parent()
	return false


func _dim_room(office: Node3D) -> void:
	for part in _room_parts(office):
		if part.has_meta(ORIGINAL):
			continue
		if part is Light3D:
			part.set_meta(ORIGINAL, {"light_energy": part.light_energy})
			part.light_energy *= DARK_FACTOR
		elif part is Environment:
			part.set_meta(ORIGINAL, {"ambient_light_energy": part.ambient_light_energy,
				"background_energy_multiplier": part.background_energy_multiplier})
			part.ambient_light_energy *= DARK_FACTOR
			part.background_energy_multiplier *= DARK_FACTOR


func _restore_room(office: Node3D) -> void:
	for part in _room_parts(office):
		if part.has_meta(ORIGINAL):
			var original: Dictionary = part.get_meta(ORIGINAL)
			for k in original:
				part.set(k, original[k])
			part.remove_meta(ORIGINAL)


# --- The storm, frame by frame ---------------------------------------------------------

func _process(delta: float) -> void:
	var office := office_node()
	var r := rig()
	if office == null or r == null:
		set_process(false)
		return
	_clock += delta
	if _thunder_streams.is_empty():
		_finish_bake()
	var lit := true
	if office.has_method("is_screen_lit"):
		lit = bool(office.is_screen_lit())
	if lit and not _was_lit:
		_next_strike = FIRST_STRIKE_DELAY  # the tube just powered on: strike now
	_was_lit = lit
	if lit and _next_strike >= 0.0:
		_next_strike -= delta
		if _next_strike < 0.0:
			strike()
	_animate_flash(r, delta)
	if _thunder_in >= 0.0:
		_thunder_in -= delta
		if _thunder_in < 0.0:
			_play_thunder(r)
	_animate_neon(r, delta)


## A lightning strike now: the flash (when lightning is on), its thunder a
## moment later (when the volume is up), and the next one planned.
func strike() -> void:
	_flash = FLASHES[_rng.randi_range(0, FLASHES.size() - 1)]
	_flash_t = 0.0 if lightning else -1.0
	_thunder_in = _rng.randf_range(THUNDER_MIN_DELAY, THUNDER_MAX_DELAY) if volume > 0 else -1.0
	_next_strike = _rng.randf_range(MIN_GAP, MAX_GAP)


## How bright a strike shape is (0..1) at [param t] seconds into it.
static func flash_level(shape: Array, t: float) -> float:
	var level := 0.0
	for f in shape:
		var start: float = f[0]
		var length: float = f[1]
		if t < start or t > start + length:
			continue
		var k := clampf((t - start) / length, 0.0, 1.0)  # rounding must never make pow() NaN
		# Instant on, quick fall: a flicker, not a fade-in.
		level = maxf(level, float(f[2]) * pow(1.0 - k, 1.6))
	return level


static func flash_length(shape: Array) -> float:
	var end := 0.0
	for f in shape:
		end = maxf(end, float(f[0]) + float(f[1]))
	return end


func _animate_flash(r: Node3D, delta: float) -> void:
	var level := 0.0
	if _flash_t >= 0.0:
		level = flash_level(_flash, _flash_t)
		_flash_t += delta
		if _flash_t > flash_length(_flash):
			_flash_t = -1.0
	var flash := r.get_node_or_null(^"Lightning") as Light3D
	if flash != null:
		flash.light_energy = FLASH_ENERGY * level
	var sky := r.get_node_or_null(^"Sky") as Light3D
	if sky != null:
		sky.light_energy = SKY_ENERGY * level


func _play_thunder(r: Node3D) -> void:
	if _thunder_streams.is_empty() or volume <= 0:
		return
	var player := r.get_node_or_null(NodePath("Thunder%d" % (_thunder_next % 2))) as AudioStreamPlayer
	_thunder_next += 1
	if player == null:
		return
	player.stream = _thunder_streams[_rng.randi_range(0, _thunder_streams.size() - 1)]
	player.volume_db = THUNDER_DB + volume_db(volume) - _rng.randf_range(0.0, 6.0)  # some strikes further off
	player.pitch_scale = _rng.randf_range(0.82, 1.08)
	player.play()


func _animate_neon(r: Node3D, delta: float) -> void:
	var sign_light := r.get_node_or_null(^"Neon") as Light3D
	if sign_light == null:
		return
	if _neon_cut > 0.0:
		_neon_cut -= delta
		sign_light.light_energy = NEON_ENERGY * 0.04
		return
	if _rng.randf() < delta * 0.35:   # about once every three seconds
		_neon_cut = _rng.randf_range(0.05, 0.22)
	sign_light.light_energy = NEON_ENERGY * (0.86 + 0.14 * sin(_clock * 2.3))


# --- Sound, made in code ----------------------------------------------------------------

## Starts making the thunder and rain sounds on a worker thread.
func start_bake() -> void:
	if _bake_task >= 0 or not _thunder_streams.is_empty():
		return
	var seed_base := _rng.randi()
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		var thunder := []
		for i in THUNDER_KINDS:
			thunder.append(pcm16(thunder_samples(seed_base + i)))
		_baked = {"thunder": thunder, "rain": pcm16(rain_samples(seed_base + 99))})


## Waits for the sounds (if still being made) and turns them into streams.
func _finish_bake() -> void:
	if _bake_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_bake_task)
	_bake_task = -1
	_thunder_streams.clear()
	for data in _baked.get("thunder", []):
		_thunder_streams.append(wav(data, false))
	if _baked.has("rain"):
		_rain_stream = wav(_baked["rain"], true)
	_baked = {}
	var r := rig()
	if r != null and _rain_stream != null:
		var rain := r.get_node_or_null(^"Rain") as AudioStreamPlayer
		if rain != null and rain.stream == null:
			rain.stream = _rain_stream
			rain.play()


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


## A thunder rumble: a sharp crack, then low noise that swells a few times
## and dies away.
static func thunder_samples(seed_value: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := int(THUNDER_SECONDS * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var swells := []
	for i in 3:
		swells.append([rng.randf_range(0.15, 2.2), rng.randf_range(0.25, 0.7), rng.randf_range(0.5, 1.0)])
	var brown := 0.0
	var low := 0.0
	var crack := 0.0
	for i in n:
		var t := float(i) / MIX_RATE
		var white := rng.randf_range(-1.0, 1.0)
		brown = (brown + 0.02 * white) / 1.02
		low += (brown - low) * 0.08
		var env := exp(-t / 1.5) * minf(t / 0.04, 1.0)
		for s in swells:
			var d: float = (t - float(s[0])) / float(s[1])
			env += float(s[2]) * exp(-d * d) * exp(-t / 2.5)
		crack = white * exp(-t / 0.06)
		out[i] = clampf(low * 9.0 * env + crack * 0.35, -1.0, 1.0)
	# Fade the tail so it ends in silence.
	var tail := int(0.4 * MIX_RATE)
	for i in tail:
		out[n - 1 - i] *= float(i) / tail
	return out


## A rain hiss that loops without a click: noise, softened, with the odd
## louder drop, and its last RAIN_FADE seconds blended into its first.
static func rain_samples(seed_value: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var fade := int(RAIN_FADE * MIX_RATE)
	var n := int(RAIN_SECONDS * MIX_RATE)
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var soft := 0.0
	var drop := 0.0
	for i in raw.size():
		var white := rng.randf_range(-1.0, 1.0)
		soft += (white - soft) * 0.35
		if rng.randf() < 0.0012:
			drop = rng.randf_range(0.3, 0.7)
		drop *= 0.985
		raw[i] = soft * 0.5 + white * drop * 0.4
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = raw[i]
	for i in fade:
		var k := float(i) / fade
		out[i] = raw[i] * k + raw[n + i] * (1.0 - k)
	return out


# --- Settings ------------------------------------------------------------------------------

# Settings card in the MODS window. The MODS window opens over the title
# screen, so every change shows right away behind it.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var flash_box := CheckBox.new()
	flash_box.text = "Lightning flashes"
	flash_box.button_pressed = lightning
	box.add_child(flash_box)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Thunder and rain volume"
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 5
	slider.value = volume
	slider.custom_minimum_size = Vector2(180, 0)
	var shown := Label.new()
	shown.text = "%d%%" % volume
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var rain_box := CheckBox.new()
	rain_box.text = "Rain sound"
	rain_box.button_pressed = rain_sound
	box.add_child(rain_box)
	var row2 := HBoxContainer.new()
	var label2 := Label.new()
	label2.text = "Neon sign"
	var pick := OptionButton.new()
	for i in NEON_ORDER.size():
		pick.add_item(NEON_NAMES[NEON_ORDER[i]], i)
	pick.select(NEON_ORDER.find(neon))
	row2.add_child(label2)
	row2.add_child(pick)
	box.add_child(row2)
	var dark_box := CheckBox.new()
	dark_box.text = "Darker room (the storm and the neon light it)"
	dark_box.button_pressed = darker
	box.add_child(dark_box)
	var test := Button.new()
	test.text = "Strike now"
	box.add_child(test)
	var note := Label.new()
	note.text = "Only the title screen changes, and only on your PC."
	box.add_child(note)
	flash_box.toggled.connect(func(v: bool) -> void:
		lightning = v
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		volume = clampi(int(value), 0, 100)
		shown.text = "%d%%" % volume
		_changed())
	rain_box.toggled.connect(func(v: bool) -> void:
		rain_sound = v
		_changed())
	pick.item_selected.connect(func(index: int) -> void:
		neon = NEON_ORDER[clampi(index, 0, NEON_ORDER.size() - 1)]
		_changed())
	dark_box.toggled.connect(func(v: bool) -> void:
		darker = v
		_changed())
	test.pressed.connect(func() -> void:
		if rig() != null:
			strike())


func _changed() -> void:
	_save_settings()
	build()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	lightning = bool(cfg.get_value("storm", "lightning", true))
	volume = clampi(int(cfg.get_value("storm", "volume", DEFAULT_VOLUME)), 0, 100)
	rain_sound = bool(cfg.get_value("storm", "rain", true))
	neon = String(cfg.get_value("storm", "neon", DEFAULT_NEON))
	if not NEON_COLORS.has(neon):
		neon = DEFAULT_NEON
	darker = bool(cfg.get_value("storm", "darker", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("storm", "lightning", lightning)
	cfg.set_value("storm", "volume", volume)
	cfg.set_value("storm", "rain", rain_sound)
	cfg.set_value("storm", "neon", neon)
	cfg.set_value("storm", "darker", darker)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Title Storm: could not save settings (error %d)" % err, mod_id)
