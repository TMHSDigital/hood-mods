extends Node

## Street Gravity: gravity presets for the whole world.
##
## Plain Godot, no hood.world. One multiplier (the preset's, or the Custom
## slider's) scales three things:
## - the default gravity of every 3D physics world the game uses: the space of
##   each Viewport's World3D (the main window's and any SubViewport's), set
##   with PhysicsServer3D.area_set_param on the space's default area;
## - the physics/3d/default_gravity project setting, which character scripts
##   often read for their own falling, and which new worlds start from;
## - the gravity of each Area3D that sets its own (gravity_space_override not
##   Disabled), so a zone that replaces or adds gravity keeps the same feel.
## For each value the mod keeps the game's own value and the value it wrote.
## When it applies again it starts from the game's value, so the multiplier
## never compounds; if the game wrote a new value since, that is taken as the
## game's value. A world created after the project setting was scaled starts
## from the scaled setting, so its game value is the setting's original.
## The game's values come back exactly on Normal and when the mod is turned
## off or removed. Worlds and areas that appear later are scaled as they enter
## the tree and by a once-a-second check.
## Gameplay mod: gravity must match the host's in co-op.

const SETTINGS_PATH := "user://mod_settings/street_gravity.cfg"
const SETTING := "physics/3d/default_gravity"
const AREA_META := "street_gravity_original"  # Area3D meta: [the game's gravity, the gravity we wrote]
const WATCH_SECONDS := 1.0
const DEFAULT_PRESET := "normal"
const DEFAULT_CUSTOM := 50  # percent of the game's gravity
const CUSTOM_MIN := 10
const CUSTOM_MAX := 200
## Presets in card order. Custom uses the slider.
const PRESETS := {
	"normal": {"name": "Normal (the game's gravity)", "factor": 1.0},
	"light": {"name": "Light", "factor": 0.6},
	"moon": {"name": "Moon", "factor": 0.17},
	"heavy": {"name": "Heavy", "factor": 1.6},
	"custom": {"name": "Custom"},
}

var hood
var mod_id := "street_gravity"
var preset := DEFAULT_PRESET
var custom := DEFAULT_CUSTOM  # percent, CUSTOM_MIN-CUSTOM_MAX
var _setting := {}  # once scaled: {"game": the setting's value, "written": the value we wrote}
var _spaces := {}   # space RID id -> {"world": WeakRef, "space": RID, "game": float, "written": float}
var _areas := {}    # instance id -> WeakRef: Area3D nodes we scaled
var _settings_seen := ""  # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	var timer := Timer.new()
	timer.name = "WatchGravity"
	timer.wait_time = WATCH_SECONDS
	timer.timeout.connect(_poll)
	add_child(timer)
	timer.start()
	get_tree().node_added.connect(_on_node_added)
	apply.call_deferred()
	if hood != null:
		hood.log_info("Street Gravity ready (%s, %.2fx)" % [preset, multiplier()], mod_id)


func _enter_tree() -> void:
	# Back in the tree after being taken out: scale again.
	if hood != null and not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)
		apply.call_deferred()


func _exit_tree() -> void:
	restore_all()
	if get_tree() != null and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is Viewport or node is Area3D:
		# Scripts often set a world or an area's gravity in _ready, which runs
		# after this signal.
		_track.call_deferred(node)


func _track(node) -> void:  # untyped: the node may be freed before this deferred call
	if not is_instance_valid(node) or not node.is_inside_tree() or not is_inside_tree() or not is_active():
		return
	var k := multiplier()
	if node is Viewport:
		_scale_setting(k)
		var world: World3D = node.find_world_3d()
		if world != null:
			_scale_space(world, k)
	else:
		_scale_area(node, k)


## A preset's gravity multiplier; Custom uses the slider's percent.
static func factor(preset_id: String, custom_percent: int) -> float:
	if preset_id == "custom":
		return clampi(custom_percent, CUSTOM_MIN, CUSTOM_MAX) / 100.0
	return float(PRESETS.get(preset_id, {}).get("factor", 1.0))


func multiplier() -> float:
	return factor(preset, custom)


func is_active() -> bool:
	return PRESETS.has(preset) and preset != "normal" and multiplier() != 1.0


## Scale everything with the current settings (or restore it all on Normal).
func apply() -> void:
	if not is_inside_tree():
		return
	if not is_active():
		restore_all()
		return
	var k := multiplier()
	_scale_setting(k)  # first: a new world's game value is read from it
	var found := _scan()
	for world in found.worlds:
		_scale_space(world, k)
	for area in found.areas:
		_scale_area(area, k)


## Every World3D (from the viewports) and Area3D in the tree now.
func _scan() -> Dictionary:
	var worlds := {}
	var areas := []
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Viewport:
			var world: World3D = n.find_world_3d()
			if world != null:
				worlds[world.get_instance_id()] = world
		elif n is Area3D:
			areas.append(n)
		stack.append_array(n.get_children())
	return {"worlds": worlds.values(), "areas": areas}


func _scale_setting(k: float) -> void:
	if not ProjectSettings.has_setting(SETTING):
		return
	var now = ProjectSettings.get_setting(SETTING)
	var game = now
	if not _setting.is_empty() and float(now) == float(_setting.written):
		game = _setting.game  # still our value: start from the game's
	ProjectSettings.set_setting(SETTING, float(game) * k)
	_setting = {"game": game, "written": ProjectSettings.get_setting(SETTING)}


func _scale_space(world: World3D, k: float) -> void:
	var space := world.space
	if not space.is_valid():
		return
	var key := space.get_id()
	var now := _space_gravity(space)
	var game := now
	if _spaces.has(key):
		if now == float(_spaces[key].written):
			game = float(_spaces[key].game)  # still our value: start from the game's
	elif not _setting.is_empty() and absf(now - float(_setting.written)) < 0.0001:
		# A world made after we scaled the project setting starts from the
		# scaled setting: its own gravity is the setting's original.
		game = float(_setting.game)
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, game * k)
	# Read back, so the comparison above is exact.
	_spaces[key] = {"world": weakref(world), "space": space, "game": game, "written": _space_gravity(space)}


static func _space_gravity(space: RID) -> float:
	return float(PhysicsServer3D.area_get_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY))


func _scale_area(area: Area3D, k: float) -> void:
	if area.gravity_space_override == Area3D.SPACE_OVERRIDE_DISABLED and not area.has_meta(AREA_META):
		return  # uses the world's gravity, already scaled
	var game := area.gravity
	if area.has_meta(AREA_META):
		var saved: Array = area.get_meta(AREA_META)
		if area.gravity == float(saved[1]):
			game = float(saved[0])
	area.gravity = game * k
	area.set_meta(AREA_META, [game, area.gravity])
	_areas[area.get_instance_id()] = weakref(area)


## Put back the game's gravity everywhere we changed it, unless the game wrote
## a new value since.
func restore_all() -> void:
	for key in _spaces:
		var rec: Dictionary = _spaces[key]
		var world: World3D = rec.world.get_ref()
		if world == null or world.space != rec.space:
			continue  # the world is gone, and its space with it
		if _space_gravity(rec.space) == float(rec.written):
			PhysicsServer3D.area_set_param(rec.space, PhysicsServer3D.AREA_PARAM_GRAVITY, rec.game)
	_spaces.clear()
	if not _setting.is_empty():
		if float(ProjectSettings.get_setting(SETTING)) == float(_setting.written):
			ProjectSettings.set_setting(SETTING, _setting.game)
		_setting = {}
	for id in _areas:
		var area = _areas[id].get_ref()
		if area != null:
			restore_area(area)
	_areas.clear()


static func restore_area(area: Area3D) -> void:
	if not area.has_meta(AREA_META):
		return
	var saved: Array = area.get_meta(AREA_META)
	if area.gravity == float(saved[1]):
		area.gravity = saved[0]
	area.remove_meta(AREA_META)


## Once a second: scale worlds and areas that showed up or changed, follow a
## gravity the game set itself, and pick up settings saved by another copy of
## the card.
func _poll() -> void:
	if not is_inside_tree():
		return
	if not _reload_if_changed():
		apply()


## Reloads and applies the settings if their file changed; true if it did.
func _reload_if_changed() -> bool:
	var text := FileAccess.get_file_as_string(SETTINGS_PATH) if FileAccess.file_exists(SETTINGS_PATH) else ""
	if text == _settings_seen:
		return false
	_load_settings()
	_settings_seen = text
	apply()
	return true


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Gravity"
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
	label2.text = "Custom"
	var slider := HSlider.new()
	slider.min_value = CUSTOM_MIN
	slider.max_value = CUSTOM_MAX
	slider.step = 5
	slider.value = custom
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = "%.2fx" % (custom / 100.0)
	row2.add_child(label2)
	row2.add_child(slider)
	row2.add_child(shown)
	box.add_child(row2)
	var note := Label.new()
	note.text = "In co-op, everyone should pick the same gravity as the host."
	box.add_child(note)
	pick.item_selected.connect(func(index: int) -> void:
		preset = ids[index]
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		custom = int(value)
		shown.text = "%.2fx" % (custom / 100.0)
		if preset != "custom":  # moving the slider means Custom
			preset = "custom"
			pick.select(ids.find(preset))
		_changed())


func _changed() -> void:
	_save_settings()
	apply()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	preset = String(cfg.get_value("gravity", "preset", DEFAULT_PRESET))
	if not PRESETS.has(preset):
		preset = DEFAULT_PRESET
	custom = clampi(int(cfg.get_value("gravity", "custom", DEFAULT_CUSTOM)), CUSTOM_MIN, CUSTOM_MAX)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("gravity", "preset", preset)
	cfg.set_value("gravity", "custom", custom)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Gravity: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
