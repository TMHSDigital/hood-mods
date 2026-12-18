extends Node

## Street Scan: press a key and a sonar pulse sweeps out across the city.
##
## A ring of light races outward from where you stand, over every street,
## wall, car and roof it reaches, with a fainter echo ring behind it and a
## glowing grid left in its wake that fades out. A sonar ping and its echoes
## play as it goes. Everything is made in code: the pulse is a shader on a
## screen-filling quad (a child of the camera the game draws with) that works
## out where each pixel is in the world from the depth buffer, and the sounds
## are generated when the mod loads.
##
## The quad and its sounds are this mod's own nodes, marked with MARK; nothing
## of the game's is changed. A client mod: only your own screen and speakers
## change, so it works in co-op without the others having it.
##
## The default key is the first in KEY_ORDER that the game itself doesn't use
## (read from the game's input map when the mod loads); the settings card can
## pick another.

const SETTINGS_PATH := "user://mod_settings/street_scan.cfg"
const SECTION := "scan"
const MARK := "street_scan"

const KEYS := {
	"x": {"name": "X", "key": KEY_X},
	"z": {"name": "Z", "key": KEY_Z},
	"g": {"name": "G", "key": KEY_G},
	"n": {"name": "N", "key": KEY_N},
	"mouse4": {"name": "Mouse button 4", "mouse": MOUSE_BUTTON_XBUTTON1},
	"mouse5": {"name": "Mouse button 5", "mouse": MOUSE_BUTTON_XBUTTON2},
}
const KEY_ORDER := ["x", "z", "g", "n", "mouse4", "mouse5"]
const COLORS := {
	"cyan": {"name": "Cyan", "color": Color(0.25, 0.9, 1.0)},
	"magenta": {"name": "Magenta", "color": Color(1.0, 0.3, 0.85)},
	"amber": {"name": "Amber", "color": Color(1.0, 0.7, 0.2)},
	"green": {"name": "Green", "color": Color(0.35, 1.0, 0.45)},
}
const COLOR_ORDER := ["cyan", "magenta", "amber", "green"]
const RANGES := {"near": 150.0, "far": 300.0, "huge": 600.0}
const RANGE_ORDER := ["near", "far", "huge"]
const RANGE_NAMES := {"near": "Near (150 m)", "far": "Far (300 m)", "huge": "Huge (600 m)"}

const SPEED := 140.0          # metres per second the ring travels
const ECHO_LAG := 0.35        # seconds the echo ring trails the first
const BAND := 6.0             # metres: how thick the ring is
const COOLDOWN := 1.2         # seconds between pulses
const MIX_RATE := 22050
const PING_DB := -4.0

const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 origin = vec3(0.0);
uniform float radius = 0.0;
uniform float echo_radius = -1000.0;
uniform float band = 6.0;
uniform float reach = 300.0;
uniform float fade = 1.0;
uniform float grid = 1.0;
uniform vec4 tint : source_color = vec4(0.25, 0.9, 1.0, 1.0);

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

// x: the bright leading edge, y: the afterglow left behind it.
vec2 ring(float d, float r, float b) {
	float edge = exp(-abs(d - r) / (b * 0.3));
	float behind = r - d;
	float trail = behind > 0.0 ? exp(-behind / (b * 4.0)) : 0.0;
	return vec2(edge, trail);
}

void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	if (abs(view.w) < 0.000001) {
		discard;
	}
	view.xyz /= view.w;
	vec3 world = (INV_VIEW_MATRIX * vec4(view.xyz, 1.0)).xyz;
	float d = distance(world, origin);
	// Grid lines every 4 m, drawn only along the surface (a wall that lies on
	// a grid plane would otherwise light up whole).
	vec3 n = abs(normalize(cross(dFdx(world), dFdy(world))));
	vec3 cell = fract(world * 0.25);
	vec3 lines = (1.0 - smoothstep(vec3(0.0), vec3(0.035), min(cell, 1.0 - cell))) * (1.0 - smoothstep(vec3(0.5), vec3(0.9), n));
	float line = max(max(lines.x, lines.y), lines.z);
	vec2 w = ring(d, radius, band) + 0.45 * ring(d, echo_radius, band * 0.7);
	float lit = w.x * (0.8 + 0.6 * line * grid) + w.y * mix(0.18, 0.08 + 1.3 * line, grid);
	lit *= 1.0 - smoothstep(reach * 0.7, reach, d);
	vec3 glow = tint.rgb * lit * 1.4;
	glow += vec3(0.6) * smoothstep(0.8, 1.6, lit);   // a white-hot leading edge
	ALBEDO = glow;
	ALPHA = clamp(fade, 0.0, 1.0);
}
"""

var hood
var mod_id := "street_scan"
var key_id := ""              # "" until chosen: default_key() then
var color_id := "cyan"
var range_id := "far"
var grid := true
var sound := true
## Only start while you play (the mouse is captured); the tests turn this off.
var gameplay_only := true

var pulse: MeshInstance3D      # the running pulse, or null
var pulse_time := 0.0          # seconds since it started
var cooldown := 0.0
var _reload_in := 0.0          # seconds until the settings file is read again
var _bake_task := -1
var _baked := {}
var _streams := {}


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	start_bake()
	set_process(true)
	if hood != null and hood.has_method("log_info"):
		hood.log_info("Street Scan ready (%s)" % KEYS[current_key()]["name"], mod_id)


func _exit_tree() -> void:
	end_pulse()
	if _bake_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


func _process(delta: float) -> void:
	tick(delta)


# --- Keys ----------------------------------------------------------------------------

## True if one of the game's own input actions uses this key or button.
static func key_taken(k: Dictionary) -> bool:
	for action in InputMap.get_actions():
		if String(action).begins_with("ui_"):
			continue
		for e in InputMap.action_get_events(action):
			if k.has("key") and e is InputEventKey \
					and (e.keycode == k["key"] or e.physical_keycode == k["key"]):
				return true
			if k.has("mouse") and e is InputEventMouseButton and e.button_index == k["mouse"]:
				return true
	return false


## The first key in KEY_ORDER the game doesn't use.
static func default_key() -> String:
	for id in KEY_ORDER:
		if not key_taken(KEYS[id]):
			return id
	return KEY_ORDER[0]


func current_key() -> String:
	return key_id if KEYS.has(key_id) else default_key()


func _input(event: InputEvent) -> void:
	var k: Dictionary = KEYS[current_key()]
	var hit := false
	if k.has("key") and event is InputEventKey and event.pressed and not event.echo:
		hit = event.keycode == k["key"] or event.physical_keycode == k["key"]
	elif k.has("mouse") and event is InputEventMouseButton and event.pressed:
		hit = event.button_index == k["mouse"]
	if hit and (not gameplay_only or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED):
		fire()


# --- The pulse -------------------------------------------------------------------------

## The camera the game draws with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## Starts a pulse from the camera. Returns false if it can't now.
func fire() -> bool:
	if cooldown > 0.0:
		return false
	var camera := active_camera()
	if camera == null:
		return false
	end_pulse()
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SHADER
	mat.set_shader_parameter("origin", camera.global_position)
	mat.set_shader_parameter("band", BAND)
	mat.set_shader_parameter("reach", reach())
	mat.set_shader_parameter("grid", 1.0 if grid else 0.0)
	mat.set_shader_parameter("tint", COLORS[color_id]["color"])
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	quad.flip_faces = true
	pulse = MeshInstance3D.new()
	pulse.name = "StreetScanPulse"
	pulse.set_meta(MARK, true)
	pulse.mesh = quad
	pulse.material_override = mat
	pulse.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pulse.extra_cull_margin = 16384.0
	pulse.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	camera.add_child(pulse)
	pulse_time = 0.0
	cooldown = COOLDOWN
	update_pulse()
	if sound:
		_play_ping()
	return true


func reach() -> float:
	return float(RANGES.get(range_id, RANGES["far"]))


## Radius of the main ring and the echo ring at [param t] seconds.
static func radii(t: float) -> Vector2:
	return Vector2(SPEED * t, SPEED * (t - ECHO_LAG))


## How bright the pulse is at radius [param r] for a reach of [param far].
static func fade_at(r: float, far: float) -> float:
	return 1.0 - smoothstep(far * 0.75, far + BAND, r)


func tick(delta: float) -> void:
	cooldown = maxf(0.0, cooldown - delta)
	_reload_in -= delta
	if _reload_in <= 0.0:
		_reload_in = 2.0
		_load_settings()   # the settings card may belong to another copy of this script
	if pulse == null:
		return
	if not is_instance_valid(pulse) or not pulse.is_inside_tree():
		pulse = null   # its camera went away
		return
	pulse_time += delta
	if radii(pulse_time).y > reach() + BAND * 2.0:
		end_pulse()
		return
	update_pulse()


func update_pulse() -> void:
	var r := radii(pulse_time)
	var mat := pulse.material_override as ShaderMaterial
	mat.set_shader_parameter("radius", r.x)
	mat.set_shader_parameter("echo_radius", r.y if r.y > 0.0 else -1000.0)
	mat.set_shader_parameter("fade", fade_at(r.y if r.y > 0.0 else 0.0, reach()))


func end_pulse() -> void:
	if pulse != null and is_instance_valid(pulse):
		if pulse.get_parent() != null:
			pulse.get_parent().remove_child(pulse)
		pulse.queue_free()
	pulse = null


# --- Sound, made in code --------------------------------------------------------------

func start_bake() -> void:
	if _bake_task >= 0 or not _streams.is_empty():
		return
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		_baked = {"ping": pcm16(ping_samples())})


func _finish_bake() -> void:
	if _bake_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_bake_task)
	_bake_task = -1
	for k in _baked:
		var s := AudioStreamWAV.new()
		s.format = AudioStreamWAV.FORMAT_16_BITS
		s.mix_rate = MIX_RATE
		s.data = _baked[k]
		_streams[k] = s
	_baked = {}


func _play_ping() -> void:
	_finish_bake()
	if not _streams.has("ping"):
		return
	var p := AudioStreamPlayer.new()
	p.name = "StreetScanPing"
	p.set_meta(MARK, true)
	p.stream = _streams["ping"]
	p.volume_db = PING_DB
	p.bus = &"Sfx" if AudioServer.get_bus_index(&"Sfx") >= 0 else &"Master"
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in samples.size():
		out.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return out


## A sonar ping: a low thump, a bright tone that rings out, and three echoes,
## each quieter and duller than the last.
static func ping_samples() -> PackedFloat32Array:
	var n := int(3.2 * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var echoes := [[0.0, 1.0], [0.55, 0.42], [1.15, 0.2], [1.8, 0.09]]
	for i in n:
		var t := float(i) / MIX_RATE
		var v := sin(TAU * 55.0 * t) * exp(-t / 0.09) * 0.8
		for e in echoes:
			var d: float = t - float(e[0])
			if d < 0.0:
				continue
			var tone := sin(TAU * 1180.0 * d) * 0.6 + sin(TAU * 2360.0 * d) * 0.15 * exp(-d / 0.15)
			v += tone * minf(1.0, d / 0.004) * exp(-d / 0.45) * float(e[1])
		out[i] = clampf(v * 0.7, -1.0, 1.0)
	return out


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var keys := _pick(box, "Key", KEY_ORDER.map(func(id): return KEYS[id]["name"]), KEY_ORDER.find(current_key()))
	var colors := _pick(box, "Colour", COLOR_ORDER.map(func(id): return COLORS[id]["name"]), COLOR_ORDER.find(color_id))
	var ranges := _pick(box, "Range", RANGE_ORDER.map(func(id): return RANGE_NAMES[id]), RANGE_ORDER.find(range_id))
	var grid_box := CheckBox.new()
	grid_box.text = "Grid lines in the wave"
	grid_box.button_pressed = grid
	box.add_child(grid_box)
	var sound_box := CheckBox.new()
	sound_box.text = "Sonar sound"
	sound_box.button_pressed = sound
	box.add_child(sound_box)
	var note := Label.new()
	note.text = "Only your own screen changes. Works in co-op."
	box.add_child(note)
	keys.item_selected.connect(func(i: int) -> void:
		key_id = KEY_ORDER[clampi(i, 0, KEY_ORDER.size() - 1)]
		_save_settings())
	colors.item_selected.connect(func(i: int) -> void:
		color_id = COLOR_ORDER[clampi(i, 0, COLOR_ORDER.size() - 1)]
		_save_settings())
	ranges.item_selected.connect(func(i: int) -> void:
		range_id = RANGE_ORDER[clampi(i, 0, RANGE_ORDER.size() - 1)]
		_save_settings())
	grid_box.toggled.connect(func(v: bool) -> void:
		grid = v
		_save_settings())
	sound_box.toggled.connect(func(v: bool) -> void:
		sound = v
		_save_settings())


func _pick(box, title: String, names: Array, selected: int) -> OptionButton:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	var pick := OptionButton.new()
	for i in names.size():
		pick.add_item(String(names[i]), i)
	pick.select(maxi(selected, 0))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	return pick


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	key_id = String(cfg.get_value(SECTION, "key", ""))
	if not KEYS.has(key_id):
		key_id = ""
	color_id = String(cfg.get_value(SECTION, "color", "cyan"))
	if not COLORS.has(color_id):
		color_id = "cyan"
	range_id = String(cfg.get_value(SECTION, "range", "far"))
	if not RANGES.has(range_id):
		range_id = "far"
	grid = bool(cfg.get_value(SECTION, "grid", true))
	sound = bool(cfg.get_value(SECTION, "sound", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "key", key_id)
	cfg.set_value(SECTION, "color", color_id)
	cfg.set_value(SECTION, "range", range_id)
	cfg.set_value(SECTION, "grid", grid)
	cfg.set_value(SECTION, "sound", sound)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null and hood.has_method("log_info"):
		hood.log_info("Street Scan: could not save settings (error %d)" % err, mod_id)
