extends Node

## Street Tune: handling presets for every vehicle.
##
## Plain Godot, no hood.vehicles. A vehicle is any VehicleBody3D, or any node in
## a vehicle/vehicles/car/cars group (the same rule as Custom Liveries and Dash
## Speedo). Its wheels are the VehicleWheel3D nodes inside it.
##
## A preset is a set of multipliers, applied to the game's own values:
## - set once (kept in the node's meta, see ORIGINAL): the vehicle's mass, and
##   each wheel's wheel_friction_slip (grip; rear wheels, the ones that don't
##   steer, can get their own multiplier), suspension_stiffness,
##   suspension_max_force, damping_compression, damping_relaxation and
##   wheel_roll_influence;
## - followed every physics frame (see DRIVE): the vehicle's engine_force and
##   brake. Car scripts usually set these every frame from the controls, so
##   after the game's scripts have run (a late process_physics_priority) the
##   mod multiplies whatever the game last wrote. A value the game didn't
##   change since is left alone, so nothing compounds.
## The Intensity slider blends each multiplier from 1 (the game's handling) to
## the preset's. The game's original values come back exactly on Stock, at 0%,
## and when the mod is turned off or removed.
## Vehicles that appear later are tuned as they enter the tree; group members
## and new wheels are also picked up by a once-a-second check.
## Gameplay mod: handling must match the host's in co-op.

const SETTINGS_PATH := "user://mod_settings/street_tune.cfg"
const ORIGINAL := "street_tune_original"  # node meta: its values before we tuned it
const DRIVE := "street_tune_drive"        # vehicle meta: key -> [the game's value, the value we wrote]
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const WATCH_SECONDS := 1.0
const LATE := 1000  # process_physics_priority: run after the game's car scripts
const DEFAULT_PRESET := "street_racer"
const DEFAULT_INTENSITY := 100
## Values set once: property -> the preset multiplier that scales it.
const KEYS := {
	"mass": "mass",
	"wheel_friction_slip": "grip",
	"suspension_stiffness": "stiffness",
	"suspension_max_force": "max_force",
	"damping_compression": "damping",
	"damping_relaxation": "damping",
	"wheel_roll_influence": "roll",
}
## Values the game's car script may set every frame: property -> multiplier.
const DRIVE_KEYS := {"engine_force": "engine", "brake": "brake"}
## Presets in card order. A missing multiplier is 1 (unchanged). grip_rear is
## for wheels that don't steer; without it they use grip.
const PRESETS := {
	"stock": {"name": "Stock (the game's handling)"},
	"grip": {"name": "Grip", "grip": 1.6, "brake": 1.2, "stiffness": 1.25, "damping": 1.2, "roll": 0.6},
	"drift": {"name": "Drift", "grip": 0.8, "grip_rear": 0.5, "engine": 1.25, "brake": 0.9,
		"stiffness": 0.9, "damping": 0.9, "roll": 1.2},
	"heavy": {"name": "Heavy", "mass": 1.6, "engine": 1.35, "brake": 1.4, "grip": 1.15,
		"stiffness": 1.5, "max_force": 1.6, "damping": 1.3, "roll": 0.8},
	"street_racer": {"name": "Street Racer", "mass": 0.9, "engine": 1.5, "brake": 1.35, "grip": 1.3,
		"stiffness": 1.4, "damping": 1.25, "roll": 0.5},
}

var hood
var mod_id := "street_tune"
var preset := DEFAULT_PRESET
var intensity := DEFAULT_INTENSITY  # 0-100 %
var _tuned := {}   # instance id -> WeakRef: every node (vehicle or wheel) we changed
var _driven := {}  # instance id -> WeakRef: vehicles whose engine_force/brake we follow
var _settings_seen := ""  # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	process_physics_priority = LATE
	var timer := Timer.new()
	timer.name = "WatchTune"
	timer.wait_time = WATCH_SECONDS
	timer.timeout.connect(_poll)
	add_child(timer)
	timer.start()
	get_tree().node_added.connect(_on_node_added)
	apply.call_deferred()
	if hood != null:
		hood.log_info("Street Tune ready (%s, %d%%)" % [preset, intensity], mod_id)


func _enter_tree() -> void:
	# Back in the tree after being taken out: tune again.
	if hood != null and not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)
		apply.call_deferred()


func _exit_tree() -> void:
	restore_all()
	if get_tree() != null and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is VehicleBody3D or node is VehicleWheel3D:
		# Scripts often set their values in _ready, which runs after this signal.
		_track.call_deferred(node)


func _track(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree() or not is_inside_tree() or not is_active():
		return
	if node is VehicleWheel3D:
		var v := _vehicle_of(node)
		if v != null:
			_tune(node, _rear(node))
	else:
		_tune_vehicle(node)


static func is_vehicle(node: Node) -> bool:
	if node is VehicleBody3D:
		return true
	for g in VEHICLE_GROUPS:
		if node.is_in_group(g):
			return true
	return false


## The nearest vehicle above a wheel, or null.
static func _vehicle_of(node: Node) -> Node:
	var p := node.get_parent()
	while p != null:
		if is_vehicle(p):
			return p
		p = p.get_parent()
	return null


static func _rear(wheel: Node) -> bool:
	return wheel is VehicleWheel3D and not wheel.use_as_steering


## Every vehicle in the tree now.
func _vehicles() -> Array:
	var found := {}
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is VehicleBody3D:
			found[n.get_instance_id()] = n
		stack.append_array(n.get_children())
	for g in VEHICLE_GROUPS:
		for v in get_tree().get_nodes_in_group(g):
			found[v.get_instance_id()] = v
	return found.values()


func is_active() -> bool:
	return preset != "stock" and PRESETS.has(preset) and intensity > 0


## A preset's multiplier for one setting at an intensity: 1 at 0%, the
## preset's own value at 100%.
static func factor(preset_id: String, what: String, percent: int) -> float:
	var p: Dictionary = PRESETS.get(preset_id, {})
	var full := float(p.get(what, 1.0))
	if what == "grip_rear" and not p.has("grip_rear"):
		full = float(p.get("grip", 1.0))
	return lerpf(1.0, full, clampf(percent / 100.0, 0.0, 1.0))


## Re-tune everything with the current settings (or restore it all on Stock).
func apply() -> void:
	if not is_inside_tree():
		return
	if not is_active():
		restore_all()
		return
	for v in _vehicles():
		_tune_vehicle(v, true)


func _tune_vehicle(v: Node, force := false) -> void:
	_tune(v, false, force)
	for w in v.find_children("*", "VehicleWheel3D", true, false):
		_tune(w, _rear(w), force)


## Tune one node from its original values. A node is only tuned once (unless
## force), and never on top of its own tuning.
func _tune(node: Node, rear: bool, force := false) -> void:
	if node == null or not is_active():
		return
	var id := node.get_instance_id()
	if _tuned.has(id) and not force:
		return
	if not node.has_meta(ORIGINAL):
		var saved := {}
		for k in KEYS:
			if k in node:
				saved[k] = node.get(k)
		node.set_meta(ORIGINAL, saved)
	_tuned[id] = weakref(node)
	var original: Dictionary = node.get_meta(ORIGINAL)
	for k in original:
		var what: String = KEYS[k]
		if what == "grip" and rear:
			what = "grip_rear"
		node.set(k, original[k] * factor(preset, what, intensity))
	if not node is VehicleWheel3D and DRIVE_KEYS.keys().any(func(k): return k in node):
		_driven[id] = weakref(node)
		_drive(node, true)


## Multiply the engine force and brake the game last wrote. retune: the
## multiplier changed, so rewrite even if the game didn't.
func _drive(v: Node, retune := false) -> void:
	var drive: Dictionary = v.get_meta(DRIVE, {})
	for k in DRIVE_KEYS:
		if not k in v:
			continue
		var now: float = v.get(k)
		var game: float = now
		if drive.has(k):
			if now == float(drive[k][1]) and not retune:
				continue  # still our value: the game hasn't touched it
			game = now if now != float(drive[k][1]) else float(drive[k][0])
		v.set(k, game * factor(preset, DRIVE_KEYS[k], intensity))
		drive[k] = [game, v.get(k)]  # read back, so the comparison above is exact
	v.set_meta(DRIVE, drive)


func _physics_process(_delta: float) -> void:
	if not is_active():
		return
	for id in _driven.keys():
		var v = _driven[id].get_ref()
		if v == null:
			_driven.erase(id)
		else:
			_drive(v)


## Put back the original values of everything we tuned.
func restore_all() -> void:
	for id in _tuned:
		var node = _tuned[id].get_ref()
		if node != null:
			restore(node)
	_tuned.clear()
	_driven.clear()


static func restore(node: Node) -> void:
	if node == null:
		return
	if node.has_meta(ORIGINAL):
		var original: Dictionary = node.get_meta(ORIGINAL)
		for k in original:
			node.set(k, original[k])
		node.remove_meta(ORIGINAL)
	if node.has_meta(DRIVE):
		var drive: Dictionary = node.get_meta(DRIVE)
		for k in drive:
			# Put the game's value back unless the game wrote a new one since.
			if float(node.get(k)) == float(drive[k][1]):
				node.set(k, drive[k][0])
		node.remove_meta(DRIVE)


## Once a second: tune vehicles that joined a group and wheels added to a
## vehicle, and pick up settings saved by another copy of the card.
func _poll() -> void:
	if not is_inside_tree():
		return
	_reload_if_changed()
	if not is_active():
		return
	for v in _vehicles():
		_tune_vehicle(v)


func _reload_if_changed() -> void:
	var text := FileAccess.get_file_as_string(SETTINGS_PATH) if FileAccess.file_exists(SETTINGS_PATH) else ""
	if text != _settings_seen:
		_load_settings()
		_settings_seen = text
		apply()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Handling"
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
	var note := Label.new()
	note.text = "In co-op, everyone should pick the same handling as the host."
	box.add_child(note)
	pick.item_selected.connect(func(index: int) -> void:
		preset = ids[index]
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		intensity = int(value)
		shown.text = "%d%%" % intensity
		_changed())


func _changed() -> void:
	_save_settings()
	apply()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	preset = String(cfg.get_value("tune", "preset", DEFAULT_PRESET))
	if not PRESETS.has(preset):
		preset = DEFAULT_PRESET
	intensity = clampi(int(cfg.get_value("tune", "intensity", DEFAULT_INTENSITY)), 0, 100)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("tune", "preset", preset)
	cfg.set_value("tune", "intensity", intensity)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Tune: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
