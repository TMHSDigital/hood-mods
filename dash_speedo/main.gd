extends Node

## Dash Speedo: a small speedometer that shows while you drive and hides on foot.
##
## Plain Godot, no game assets: the HUD is a CanvasLayer with a Label, built in
## code. Ten times a second the mod works out which vehicle (if any) the local
## player is driving and shows its speed in km/h or mph.
## Only your own screen changes (client mod).
##
## Which vehicle is "yours" (see driven_vehicle()), in order:
## 1. A vehicle is any VehicleBody3D, or any node in a vehicle/vehicles/car/cars
##    group (the same rule as Custom Liveries).
## 2. If a vehicle says who drives it, believe it: a true is_player_driving /
##    player_driving / player_controlled / is_player_controlled property, or a
##    driver / player / occupant property holding the local player node, means
##    you drive it. A vehicle that has one of those properties set to anything
##    else (nobody, an NPC, another player) is never yours.
## 3. Otherwise it needs the active Camera3D (no camera: nothing is shown):
##    a. the camera, or the local player node, is inside the vehicle's node
##       tree: you drive it;
##    b. or the camera is following it: the vehicle is within FOLLOW_DISTANCE
##       of the camera and that distance hardly changed since the last update
##       (a chase or orbit camera keeps its distance; on foot, a car driving
##       past gets nearer or farther). If the local player node is known and
##       visible, it must also be within SEAT_RADIUS of the vehicle.
##       To start showing, the vehicle must move at MIN_SPEED_KMH or more for
##       ACQUIRE_TICKS updates in a row with the camera moving along with it
##       (the camera-to-vehicle offset changes by less than half of how far the
##       vehicle moved), so a parked car next to you, or one driving past while
##       you stand still, never counts. Once shown it stays while the camera
##       keeps its distance, even when stopped at a light or orbiting the car.
##    If several vehicles qualify, the one nearest the camera wins.

const SETTINGS_PATH := "user://mod_settings/dash_speedo.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]
const TICK_SECONDS := 0.1          # 10 updates a second, not every frame
const SETTINGS_EVERY := 10         # re-check the settings file once a second
const FOLLOW_DISTANCE := 15.0      # metres from camera to a followed vehicle
const FOLLOW_SLACK := 0.75         # metres the camera distance may change per update
const SEAT_RADIUS := 4.0           # metres from the vehicle's origin to its seats
const MIN_SPEED_KMH := 5.0
const ACQUIRE_TICKS := 2
const KMH := 3.6                   # m/s -> km/h
const MPH := 2.2369363             # m/s -> mph
const MARGIN := 24
const CORNERS := ["top_left", "top_right", "bottom_left", "bottom_right"]
const CORNER_NAMES := ["Top left", "Top right", "Bottom left", "Bottom right"]
const UNITS := ["kmh", "mph"]
const UNIT_NAMES := ["km/h", "mph"]

var hood
var mod_id := "dash_speedo"
var show_hud := true
var units := "kmh"
var corner := "bottom_right"

var _layer: CanvasLayer
var _panel: PanelContainer
var _label: Label
var _timer: Timer
var _player: Node             # the local player, from hood.player_ready
var _bodies := {}             # instance id -> VehicleBody3D seen entering the tree
var _current: Node3D          # the vehicle the HUD shows, or null
var _speed := 0.0             # its speed in m/s at the last update
var _last := {}               # instance id -> [camera distance, position]
var _moving := {}             # instance id -> updates in a row it was followed and moving
var _ticks := 0
var _settings_seen := ""    # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_build_hud()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	get_tree().node_added.connect(_on_node_added)
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		_on_node_added(n)
		stack.append_array(n.get_children())
	_timer = Timer.new()
	_timer.name = "SpeedoTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Dash Speedo ready", mod_id)


func _on_player_ready(player) -> void:
	if player is Node:
		_player = player


# VehicleBody3D is a class, fixed when the node is made, so tracking them as they
# enter the tree is enough. Groups can be added later, so those are asked fresh.
func _on_node_added(node: Node) -> void:
	if node is VehicleBody3D:
		_bodies[node.get_instance_id()] = node


static func is_vehicle(node: Node) -> bool:
	if node is VehicleBody3D:
		return true
	for g in VEHICLE_GROUPS:
		if node.is_in_group(g):
			return true
	return false


func _vehicles() -> Array:
	var found := {}
	for id in _bodies.keys():
		var v = _bodies[id]
		if is_instance_valid(v) and v.is_inside_tree():
			found[id] = v
		else:
			_bodies.erase(id)
	for g in VEHICLE_GROUPS:
		for v in get_tree().get_nodes_in_group(g):
			if v is Node3D:
				found[v.get_instance_id()] = v
	return found.values()


func _local_player() -> Node:
	if is_instance_valid(_player) and _player.is_inside_tree():
		return _player
	for g in PLAYER_GROUPS:
		var nodes := get_tree().get_nodes_in_group(g)
		if nodes.size() == 1:  # several players (co-op): can't tell which is us
			return nodes[0]
	return null


## Speed in metres per second: the body's own velocity if it has one, else how
## far it moved since the last update.
func speed_of(vehicle: Node3D) -> float:
	var v = vehicle.get("linear_velocity")
	if not v is Vector3:
		v = vehicle.get("velocity")
	if v is Vector3:
		return v.length()
	var last = _last.get(vehicle.get_instance_id())
	if last == null:
		return 0.0
	return vehicle.global_position.distance_to(last[1]) / TICK_SECONDS


## true: the vehicle says the local player drives it; false: it says someone
## else (or nobody) does; null: it doesn't say.
func _says_driven(vehicle: Node, player: Node):
	var says = null
	for p in DRIVING_FLAGS:
		if p in vehicle:
			if bool(vehicle.get(p)):
				return true
			says = false
	for p in DRIVER_PROPS:
		if p in vehicle:
			var who = vehicle.get(p)
			if who is Node and is_instance_valid(who) and player != null and who == player:
				return true
			says = false
	return says


## The vehicle the local player is driving, or null. See the notes at the top.
func driven_vehicle() -> Node3D:
	if not is_inside_tree():
		return null
	if not is_instance_valid(_current):
		_current = null
	var player := _local_player()
	var camera: Camera3D = get_viewport().get_camera_3d() if get_viewport() != null else null
	var best: Node3D = null
	var best_dist := INF
	var seen := {}
	for v in _vehicles():
		var id: int = v.get_instance_id()
		seen[id] = true
		var dist := INF
		var offset := Vector3.ZERO
		if camera != null and camera.is_inside_tree():
			offset = camera.global_position - v.global_position
			dist = offset.length()
		var says = _says_driven(v, player)
		var ok := false
		if says != null:
			ok = says
		elif dist < INF:
			ok = _followed(v, id, dist, offset, camera, player)
		if ok and dist <= best_dist:
			best = v
			best_dist = dist
			_speed = speed_of(v)  # before _last moves on: speed_of may need the old position
		_last[id] = [dist, v.global_position, offset]
	for id in _last.keys():
		if not seen.has(id):
			_last.erase(id)
			_moving.erase(id)
	return best


func _followed(v: Node3D, id: int, dist: float, offset: Vector3, camera: Camera3D, player: Node) -> bool:
	if v.is_ancestor_of(camera) or (player != null and v.is_ancestor_of(player)):
		return true
	var last = _last.get(id)
	var steady: bool = dist <= FOLLOW_DISTANCE and last != null and absf(dist - float(last[0])) <= FOLLOW_SLACK
	if steady and player is Node3D and player.is_visible_in_tree() \
			and player.global_position.distance_to(v.global_position) > SEAT_RADIUS:
		steady = false  # you are standing somewhere else
	if not steady:
		_moving.erase(id)
		return false
	if v == _current:
		return true  # keep showing: an orbiting camera or a stop doesn't hide it
	# To start showing, the camera must also move with the vehicle: its offset
	# changes by much less than the vehicle moved. A camera standing still while a
	# car drives past sees the offset change by the whole distance the car moved.
	var moved: float = v.global_position.distance_to(last[1])
	var with_it: bool = offset.distance_to(last[2]) <= 0.5 * moved + 0.05
	if with_it and speed_of(v) * KMH >= MIN_SPEED_KMH:
		_moving[id] = int(_moving.get(id, 0)) + 1
	else:
		_moving.erase(id)
	return int(_moving.get(id, 0)) >= ACQUIRE_TICKS


func _tick() -> void:
	_ticks += 1
	if _ticks % SETTINGS_EVERY == 0:
		_reload_if_changed()
	var v := driven_vehicle()
	_current = v
	if _label == null:
		return
	if v == null or not show_hud:
		_layer.visible = false
		return
	_label.text = speed_text(_speed, units)
	_layer.visible = true


## "36 km/h" or "22 mph" for a speed in metres per second.
static func speed_text(metres_per_second: float, unit: String) -> String:
	if unit == "mph":
		return "%d mph" % roundi(metres_per_second * MPH)
	return "%d km/h" % roundi(metres_per_second * KMH)


func _build_hud() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "DashSpeedoHUD"
	_layer.layer = 50
	_layer.visible = false
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.55)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	_panel.add_theme_stylebox_override("panel", style)
	_label = Label.new()
	_label.name = "Speed"
	_label.text = speed_text(0.0, units)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 30)
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	_panel.add_child(_label)
	_layer.add_child(_panel)
	add_child(_layer)
	_place()


## Puts the panel in the chosen corner, MARGIN pixels from the edges.
func _place() -> void:
	if _panel == null:
		return
	var preset: int = {
		"top_left": Control.PRESET_TOP_LEFT,
		"top_right": Control.PRESET_TOP_RIGHT,
		"bottom_left": Control.PRESET_BOTTOM_LEFT,
	}.get(corner, Control.PRESET_BOTTOM_RIGHT)
	_panel.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, MARGIN)
	_panel.grow_horizontal = Control.GROW_DIRECTION_END if corner.ends_with("left") else Control.GROW_DIRECTION_BEGIN
	_panel.grow_vertical = Control.GROW_DIRECTION_END if corner.begins_with("top") else Control.GROW_DIRECTION_BEGIN


## Applies changed settings to a running HUD (the card may belong to another
## instance of this script, so the running one also watches the file).
func _apply_settings() -> void:
	_place()
	if _layer != null and not show_hud:
		_layer.visible = false
	if _label != null:
		_label.text = speed_text(_speed, units)


func _reload_if_changed() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	if FileAccess.get_file_as_string(SETTINGS_PATH) != _settings_seen:
		_load_settings()
		_apply_settings()


# Settings card in the MODS window.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Show the speedometer while driving"
	on.button_pressed = show_hud
	box.add_child(on)
	var unit_pick := _choice(box, "Units", UNIT_NAMES, UNITS.find(units))
	var corner_pick := _choice(box, "Screen corner", CORNER_NAMES, CORNERS.find(corner))
	on.toggled.connect(func(v: bool) -> void:
		show_hud = v
		_changed())
	unit_pick.item_selected.connect(func(i: int) -> void:
		units = UNITS[clampi(i, 0, UNITS.size() - 1)]
		_changed())
	corner_pick.item_selected.connect(func(i: int) -> void:
		corner = CORNERS[clampi(i, 0, CORNERS.size() - 1)]
		_changed())


func _choice(box, title: String, names: Array, selected: int) -> OptionButton:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	var pick := OptionButton.new()
	for n in names:
		pick.add_item(n)
	pick.select(maxi(selected, 0))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	return pick


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	show_hud = bool(cfg.get_value("speedo", "show", true))
	var u := String(cfg.get_value("speedo", "units", "kmh"))
	units = u if u in UNITS else "kmh"
	var c := String(cfg.get_value("speedo", "corner", "bottom_right"))
	corner = c if c in CORNERS else "bottom_right"


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("speedo", "show", show_hud)
	cfg.set_value("speedo", "units", units)
	cfg.set_value("speedo", "corner", corner)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Dash Speedo: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
