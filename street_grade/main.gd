extends Node

## Street Grade: colour-grading presets for the whole game picture.
##
## Grades every Environment the game draws with: the one on each
## WorldEnvironment node, the one on any Camera3D that has its own, and the
## world's fallback. Only the Environment's adjustment settings (brightness,
## contrast, saturation and a colour-correction tint) are changed. Each
## Environment's original values are kept in its meta and put back exactly on
## Off, at 0% intensity, and when the mod is turned off or removed.
## Only your own screen changes (client mod).

const SETTINGS_PATH := "user://mod_settings/street_grade.cfg"
const ORIGINAL := "street_grade_original"  # Environment meta: its values before we graded it
const WATCH_SECONDS := 1.0
const DEFAULT_PRESET := "vivid"
const DEFAULT_INTENSITY := 100
## The adjustment values that make up a look, saved as the original and restored exactly.
const KEYS := ["adjustment_enabled", "adjustment_brightness", "adjustment_contrast",
	"adjustment_saturation", "adjustment_color_correction"]
## Presets in card order. tint is the colour pure white becomes (a per-channel
## colour-correction ramp); WHITE means no tint.
const PRESETS := {
	"off": {"name": "Off (the game's look)"},
	"vivid": {"name": "Vivid", "brightness": 1.04, "contrast": 1.15, "saturation": 1.45, "tint": Color.WHITE},
	"noir": {"name": "Noir", "brightness": 0.96, "contrast": 1.4, "saturation": 0.08, "tint": Color.WHITE},
	"sunset": {"name": "Sunset", "brightness": 1.08, "contrast": 0.92, "saturation": 1.12, "tint": Color(1.0, 0.86, 0.7)},
	"night_neon": {"name": "Night Neon", "brightness": 0.88, "contrast": 1.12, "saturation": 1.35, "tint": Color(0.8, 0.88, 1.0)},
}

var hood
var mod_id := "street_grade"
var preset := DEFAULT_PRESET
var intensity := DEFAULT_INTENSITY  # 0-100 %
var _nodes := []      # WorldEnvironment / Camera3D nodes seen, re-checked for a new Environment
var _graded := {}     # Environment instance id -> WeakRef, so a shared one is graded once
var _tint: Texture2D  # the colour-correction ramp for the current look (null: no tint)
var _settings_stamp := ""


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_settings_stamp = _stamp(SETTINGS_PATH)
	_tint = _tint_texture()
	var timer := Timer.new()
	timer.name = "WatchGrade"
	timer.wait_time = WATCH_SECONDS
	timer.timeout.connect(_poll)
	add_child(timer)
	timer.start()
	get_tree().node_added.connect(_on_node_added)
	apply.call_deferred()
	hood.log_info("Street Grade ready (%s, %d%%)" % [preset, intensity], mod_id)


func _enter_tree() -> void:
	# Back in the tree after being taken out: grade again.
	if hood != null and not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)
		apply.call_deferred()


func _exit_tree() -> void:
	restore_all()
	if get_tree() != null and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is WorldEnvironment or node is Camera3D:
		# Scripts often set the environment in _ready, which runs after this signal.
		_track.call_deferred(node)


func _track(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree() or not is_inside_tree():
		return
	if not _nodes.has(node):
		_nodes.append(node)
	_grade(node.environment)


## Every Environment in use now: on WorldEnvironment nodes, cameras, and the world.
func _environments() -> Array:
	var found := []
	_nodes = _nodes.filter(func(n): return is_instance_valid(n) and n.is_inside_tree())
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if (n is WorldEnvironment or n is Camera3D) and not _nodes.has(n):
			_nodes.append(n)
		stack.append_array(n.get_children())
	for n in _nodes:
		if n.environment != null and not found.has(n.environment):
			found.append(n.environment)
	var world := get_viewport().find_world_3d() if get_viewport() != null else null
	if world != null:
		for env in [world.environment, world.fallback_environment]:
			if env != null and not found.has(env):
				found.append(env)
	return found


## Re-grade everything with the current settings (or restore it all when Off).
func apply() -> void:
	if not is_inside_tree():
		return
	_tint = _tint_texture()
	if not is_active():
		restore_all()
		return
	for env in _environments():
		_grade(env, true)


func is_active() -> bool:
	return preset != "off" and PRESETS.has(preset) and intensity > 0


## Grade one Environment from its original values. A shared Environment is
## only graded once (unless force), and never on top of its own grading.
func _grade(env: Environment, force := false) -> void:
	if env == null or not is_active():
		return
	var id := env.get_instance_id()
	if _graded.has(id) and not force:
		return
	if not env.has_meta(ORIGINAL):
		var original := {}
		for k in KEYS:
			original[k] = env.get(k)
		env.set_meta(ORIGINAL, original)
	_graded[id] = weakref(env)
	var values := blend(env.get_meta(ORIGINAL), preset, intensity)
	for k in values:
		env.set(k, values[k])
	# The game's own colour correction always wins over our tint.
	var own_correction = env.get_meta(ORIGINAL)["adjustment_color_correction"]
	env.adjustment_color_correction = own_correction if own_correction != null else _tint


## The adjustment values for a preset at an intensity, blended from the
## original ones. With adjustments off, the game's picture is brightness,
## contrast and saturation 1, so that is where the blend starts.
static func blend(original: Dictionary, preset_id: String, percent: int) -> Dictionary:
	var p: Dictionary = PRESETS.get(preset_id, {})
	var t := clampf(percent / 100.0, 0.0, 1.0)
	var was_on: bool = original["adjustment_enabled"]
	var out := {"adjustment_enabled": true}
	for k in ["brightness", "contrast", "saturation"]:
		var start: float = original["adjustment_" + k] if was_on else 1.0
		out["adjustment_" + k] = lerpf(start, float(p.get(k, start)), t)
	return out


## The tint for the current look: a ramp from black to the blended tint
## colour, applied to each colour channel. Null when there is no tint.
func _tint_texture() -> Texture2D:
	if not is_active():
		return null
	var tint: Color = PRESETS[preset].get("tint", Color.WHITE)
	if tint == Color.WHITE:
		return null
	var top := Color.WHITE.lerp(tint, clampf(intensity / 100.0, 0.0, 1.0))
	var g := Gradient.new()
	g.set_color(0, Color.BLACK)
	g.set_color(1, top)
	var tex := GradientTexture1D.new()
	tex.gradient = g
	tex.width = 256
	return tex


## Put back the original values of every Environment we graded.
func restore_all() -> void:
	for id in _graded:
		var env = _graded[id].get_ref()
		if env != null:
			restore(env)
	_graded.clear()


static func restore(env: Environment) -> void:
	if env == null or not env.has_meta(ORIGINAL):
		return
	var original: Dictionary = env.get_meta(ORIGINAL)
	for k in original:
		env.set(k, original[k])
	env.remove_meta(ORIGINAL)


## Once a second: grade an Environment the game swapped in on a node we know,
## and pick up settings saved by another copy of the card.
func _poll() -> void:
	if not is_inside_tree():
		return
	var stamp := _stamp(SETTINGS_PATH)
	if stamp != _settings_stamp:
		_settings_stamp = stamp
		_load_settings()
		apply()
		return
	if not is_active():
		return
	_nodes = _nodes.filter(func(n): return is_instance_valid(n) and n.is_inside_tree())
	for n in _nodes:
		_grade(n.environment)


static func _stamp(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	var size := f.get_length() if f != null else -1
	return "%d:%d" % [FileAccess.get_modified_time(path), size]


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Look"
	var pick := OptionButton.new()
	var ids: Array = PRESETS.keys()
	for i in ids.size():
		pick.add_item(PRESETS[ids[i]]["name"], i)
	pick.select(ids.find(preset))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	var row2 := HBoxContainer.new()
	var label2 := Label.new()
	label2.text = "Intensity"
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 5
	slider.value = intensity
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = "%d%%" % intensity
	row2.add_child(label2)
	row2.add_child(slider)
	row2.add_child(shown)
	box.add_child(row2)
	pick.item_selected.connect(func(index: int) -> void:
		preset = ids[index]
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		intensity = int(value)
		shown.text = "%d%%" % intensity
		_changed())


func _changed() -> void:
	_save_settings()
	_settings_stamp = _stamp(SETTINGS_PATH)
	apply()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	preset = String(cfg.get_value("grade", "preset", DEFAULT_PRESET))
	if not PRESETS.has(preset):
		preset = DEFAULT_PRESET
	intensity = clampi(int(cfg.get_value("grade", "intensity", DEFAULT_INTENSITY)), 0, 100)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("grade", "preset", preset)
	cfg.set_value("grade", "intensity", intensity)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Street Grade: could not save settings (error %d)" % err, mod_id)
