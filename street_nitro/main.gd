extends Node

## Street Nitro: hold a key while you drive for a nitro boost.
##
## Plain Godot, no hood.vehicles. A vehicle is any VehicleBody3D, or any node in
## a vehicle/vehicles/car/cars group (the same rule as Street Tune and Dash
## Speedo). Only a vehicle that is a RigidBody3D (VehicleBody3D is one) can be
## pushed.
##
## The boost (see boost_force()):
## - While the boost key is held, the tank isn't empty and you drive a car, the
##   mod pushes that car with a central force along its forward axis (+Z, the way
##   VehicleBody3D drives), every physics frame. Never sideways, never up.
## - The push is the car's mass (capped at MAX_MASS) times an acceleration of up
##   to MAX_ACCEL m/s² at 100% strength, so heavy and light cars get the same
##   kick. It fades out between FADE_FROM and MAX_SPEED forward speed and is zero
##   from MAX_SPEED up, so nitro can't fling a car to silly speeds.
## - The tank drains in DRAIN_SECONDS of boosting and refills in REFILL_SECONDS
##   while you don't boost (also on foot). Once it runs dry, let go of the key
##   before it boosts again, so it doesn't sputter on the trickle of refill.
## - The key is ignored while a text box has focus (chat, a name field).
## The tank bar shows in the bottom-left corner only while you drive.
## Turning the mod off (or removing it) stops the push at once: the force is
## applied fresh each physics frame, so nothing is left behind on the car.
##
## Which vehicle is yours (see driven_vehicle()), checked ten times a second.
## The game doesn't tell mods, so this follows the same rules as Dash Speedo:
## 1. A vehicle that says who drives it is believed: a true is_player_driving /
##    player_driving / player_controlled / is_player_controlled, or a driver /
##    player / occupant holding the local player node, means you drive it; any
##    other value of those properties means you don't.
## 2. Otherwise it needs the active Camera3D:
##    a. the camera, or the local player, is inside the vehicle's node tree; or
##    b. the camera follows it: within FOLLOW_DISTANCE, a distance that hardly
##       changes between checks, the local player (if known and visible) within
##       SEAT_RADIUS, and to start counting, ACQUIRE_TICKS checks in a row of the
##       car moving at MIN_SPEED m/s or more with the camera moving along. A
##       parked car beside you, or one driving past, never counts.
##    Several candidates: the one nearest the camera wins.
## Gameplay mod: everyone in co-op needs it, as the lobby checks.

const SETTINGS_PATH := "user://mod_settings/street_nitro.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]

## Boost keys offered in the card: id -> [name, physical keycode, left side only].
const BOOST_KEYS := {
	"left_shift": ["Left Shift", KEY_SHIFT, true],
	"left_ctrl": ["Left Ctrl", KEY_CTRL, true],
	"left_alt": ["Left Alt", KEY_ALT, true],
	"caps_lock": ["Caps Lock", KEY_CAPSLOCK, false],
	"n": ["N", KEY_N, false],
	"b": ["B", KEY_B, false],
}
const DEFAULT_KEY := "left_shift"
const DEFAULT_STRENGTH := 50   # percent
const MIN_STRENGTH := 10
const MAX_STRENGTH := 100

const MAX_ACCEL := 8.0         # m/s² of extra push at 100% strength (about 0.8 g)
const MAX_MASS := 4000.0       # kg: heavier bodies are pushed as if they weighed this
const FADE_FROM := 45.0        # m/s (162 km/h): the push starts to fade here...
const MAX_SPEED := 60.0        # m/s (216 km/h): ...and is gone here
const DRAIN_SECONDS := 4.0     # a full tank lasts this long
const REFILL_SECONDS := 15.0   # an empty tank refills in this long

const TICK_SECONDS := 0.1      # which car is yours: checked 10 times a second
const SETTINGS_EVERY := 10     # settings file: re-checked once a second
const FOLLOW_DISTANCE := 15.0
const FOLLOW_SLACK := 0.75
const SEAT_RADIUS := 4.0
const MIN_SPEED := 1.5         # m/s (about 5 km/h)
const ACQUIRE_TICKS := 2
const MARGIN := 24
const BAR_COLOR := Color(0.25, 0.85, 1.0)
const BAR_EMPTY_COLOR := Color(0.55, 0.55, 0.6)

var hood
var mod_id := "street_nitro"
var enabled := true
var boost_key := DEFAULT_KEY
var strength := DEFAULT_STRENGTH
var show_bar := true

var tank := 1.0                # 0 (empty) to 1 (full)
var boosting := false          # pushed a car on the last physics frame
var _held := false             # the boost key is down
var _dry := false              # ran dry: wait for the key to be let go
var _current: Node3D           # the car you drive, or null
var _player: Node
var _bodies := {}              # instance id -> VehicleBody3D seen entering the tree
var _last := {}                # instance id -> [camera distance, position, camera offset]
var _moving := {}              # instance id -> checks in a row it was followed and moving
var _ticks := 0
var _settings_seen := ""

var _layer: CanvasLayer
var _panel: PanelContainer
var _bar: ProgressBar
var _fill: StyleBoxFlat
var _timer: Timer


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_build_hud()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	_watch_tree()
	_timer = Timer.new()
	_timer.name = "NitroTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Nitro ready (%s, %d%%)" % [key_name(boost_key), strength], mod_id)


func _enter_tree() -> void:
	if hood != null:  # back in the tree after being taken out
		_watch_tree()


func _exit_tree() -> void:
	# Turned off or removed: stop boosting and forget the car.
	_held = false
	boosting = false
	_current = null
	if _layer != null:
		_layer.visible = false
	if get_tree() != null and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _watch_tree() -> void:
	if not is_inside_tree() or get_tree().node_added.is_connected(_on_node_added):
		return
	get_tree().node_added.connect(_on_node_added)
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		_on_node_added(n)
		stack.append_array(n.get_children())


func _on_player_ready(player) -> void:
	if player is Node:
		_player = player


func _on_node_added(node: Node) -> void:
	if node is VehicleBody3D:
		_bodies[node.get_instance_id()] = node


func _notification(what: int) -> void:
	# A key let go while the window was in the background never sends a release.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_held = false
		_dry = false


# ---------------------------------------------------------------- the key

static func key_name(id: String) -> String:
	return String(BOOST_KEYS.get(id, BOOST_KEYS[DEFAULT_KEY])[0])


## Does this key event belong to the chosen boost key?
func is_boost_key(event: InputEvent) -> bool:
	if not event is InputEventKey:
		return false
	var spec: Array = BOOST_KEYS.get(boost_key, BOOST_KEYS[DEFAULT_KEY])
	var code: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	if code != int(spec[1]):
		return false
	# Left Shift/Ctrl/Alt: not the right-hand one. Some systems don't say which.
	return not bool(spec[2]) or event.location != KEY_LOCATION_RIGHT


func _input(event: InputEvent) -> void:
	if not is_boost_key(event) or event.is_echo():
		return
	if event.is_pressed():
		if _typing():
			return
		_held = true
	else:
		_held = false
		_dry = false


## A text box has the keyboard (chat, a name field): don't boost.
func _typing() -> bool:
	var vp := get_viewport()
	var focus: Control = vp.gui_get_focus_owner() if vp != null else null
	return focus is LineEdit or focus is TextEdit


# ---------------------------------------------------------------- the boost

## The push for a car this physics frame (zero when it shouldn't boost): along
## its forward axis, mass times the strength's acceleration, fading to zero
## between FADE_FROM and MAX_SPEED forward speed.
func boost_force(vehicle: Node) -> Vector3:
	if not vehicle is RigidBody3D or not vehicle.is_inside_tree():
		return Vector3.ZERO
	var forward: Vector3 = vehicle.global_transform.basis.z.normalized()
	var speed: float = vehicle.linear_velocity.dot(forward)
	var fade := clampf((MAX_SPEED - speed) / (MAX_SPEED - FADE_FROM), 0.0, 1.0)
	var mass := clampf(float(vehicle.mass), 0.0, MAX_MASS)
	var accel := MAX_ACCEL * clampi(strength, 0, MAX_STRENGTH) / 100.0
	return forward * (mass * accel * fade)


func _physics_process(delta: float) -> void:
	boosting = false
	if enabled and _held and not _dry and tank > 0.0 and is_instance_valid(_current) \
			and _current.is_inside_tree():
		var force := boost_force(_current)
		if force != Vector3.ZERO:
			_current.apply_central_force(force)
			boosting = true
	if boosting:
		tank = maxf(tank - delta / DRAIN_SECONDS, 0.0)
		if tank <= 0.0:
			_dry = true
	else:
		tank = minf(tank + delta / REFILL_SECONDS, 1.0)
	_show_tank()


# ---------------------------------------------------------------- your car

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


func _speed_of(v: Node3D) -> float:
	var vel = v.get("linear_velocity")
	if not vel is Vector3:
		vel = v.get("velocity")
	if vel is Vector3:
		return vel.length()
	var last = _last.get(v.get_instance_id())
	return 0.0 if last == null else v.global_position.distance_to(last[1]) / TICK_SECONDS


## true: the vehicle says you drive it; false: it says someone else (or nobody)
## does; null: it doesn't say.
func _says_driven(v: Node, player: Node):
	var says = null
	for p in DRIVING_FLAGS:
		if p in v:
			if bool(v.get(p)):
				return true
			says = false
	for p in DRIVER_PROPS:
		if p in v:
			var who = v.get(p)
			if player != null and who is Node and is_instance_valid(who) and who == player:
				return true
			says = false
	return says


## The vehicle you drive, or null. See the notes at the top.
func driven_vehicle() -> Node3D:
	if not is_inside_tree():
		return null
	if not is_instance_valid(_current):
		_current = null
	var player := _local_player()
	var vp := get_viewport()
	var camera: Camera3D = vp.get_camera_3d() if vp != null else null
	if camera != null and not camera.is_inside_tree():
		camera = null
	var best: Node3D = null
	var best_dist := INF
	var seen := {}
	for v in _vehicles():
		var id: int = v.get_instance_id()
		seen[id] = true
		var offset := Vector3.ZERO
		var dist := INF
		if camera != null:
			offset = camera.global_position - v.global_position
			dist = offset.length()
		var says = _says_driven(v, player)
		var ok := false
		if says != null:
			ok = says
		elif camera != null:
			ok = _followed(v, id, dist, offset, camera, player)
		if ok and dist <= best_dist:
			best = v
			best_dist = dist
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
		return true  # keep it while stopped at a light or orbiting the camera
	var moved: float = v.global_position.distance_to(last[1])
	var with_it: bool = offset.distance_to(last[2]) <= 0.5 * moved + 0.05
	if with_it and _speed_of(v) >= MIN_SPEED:
		_moving[id] = int(_moving.get(id, 0)) + 1
	else:
		_moving.erase(id)
	return int(_moving.get(id, 0)) >= ACQUIRE_TICKS


func _tick() -> void:
	_ticks += 1
	if _ticks % SETTINGS_EVERY == 0:
		_reload_if_changed()
	_current = driven_vehicle()
	_show_tank()


# ---------------------------------------------------------------- the bar

func _build_hud() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "StreetNitroHUD"
	_layer.layer = 50
	_layer.visible = false
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.55)
	bg.set_corner_radius_all(8)
	bg.content_margin_left = 12
	bg.content_margin_right = 12
	bg.content_margin_top = 6
	bg.content_margin_bottom = 8
	_panel.add_theme_stylebox_override("panel", bg)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := Label.new()
	label.name = "Title"
	label.text = "NITRO"
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", Color.WHITE)
	column.add_child(label)
	_bar = ProgressBar.new()
	_bar.name = "Tank"
	_bar.min_value = 0
	_bar.max_value = 100
	_bar.step = 0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(160, 12)
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var back := StyleBoxFlat.new()
	back.bg_color = Color(1, 1, 1, 0.15)
	back.set_corner_radius_all(4)
	_fill = StyleBoxFlat.new()
	_fill.bg_color = BAR_COLOR
	_fill.set_corner_radius_all(4)
	_bar.add_theme_stylebox_override("background", back)
	_bar.add_theme_stylebox_override("fill", _fill)
	column.add_child(_bar)
	_panel.add_child(column)
	_layer.add_child(_panel)
	add_child(_layer)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, MARGIN)
	_panel.grow_horizontal = Control.GROW_DIRECTION_END
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN


func _show_tank() -> void:
	if _layer == null:
		return
	_layer.visible = enabled and show_bar and is_instance_valid(_current) and is_inside_tree()
	_bar.value = tank * 100.0
	_fill.bg_color = BAR_EMPTY_COLOR if _dry else BAR_COLOR


# ---------------------------------------------------------------- settings

func _reload_if_changed() -> void:
	var text := FileAccess.get_file_as_string(SETTINGS_PATH) if FileAccess.file_exists(SETTINGS_PATH) else ""
	if text != _settings_seen:
		_load_settings()
		_settings_seen = text
		_apply_settings()


## Applies changed settings at once (the card may belong to another instance of
## this script, so the running one also watches the file).
func _apply_settings() -> void:
	if not enabled:
		_held = false
		boosting = false
	_show_tank()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Nitro boost on"
	on.button_pressed = enabled
	box.add_child(on)
	var key_row := HBoxContainer.new()
	var key_label := Label.new()
	key_label.text = "Boost key (hold while driving)"
	var pick := OptionButton.new()
	var ids: Array = BOOST_KEYS.keys()
	for i in ids.size():
		pick.add_item(key_name(ids[i]), i)
	pick.select(maxi(ids.find(boost_key), 0))
	key_row.add_child(key_label)
	key_row.add_child(pick)
	box.add_child(key_row)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Boost strength"
	var slider := HSlider.new()
	slider.min_value = MIN_STRENGTH
	slider.max_value = MAX_STRENGTH
	slider.step = 5
	slider.value = strength
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = "%d%%" % strength
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var bar := CheckBox.new()
	bar.text = "Show the nitro tank while driving"
	bar.button_pressed = show_bar
	box.add_child(bar)
	var note := Label.new()
	note.text = "In co-op, everyone needs this mod, like the host."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	pick.item_selected.connect(func(i: int) -> void:
		boost_key = ids[clampi(i, 0, ids.size() - 1)]
		_held = false
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		strength = clampi(int(value), MIN_STRENGTH, MAX_STRENGTH)
		shown.text = "%d%%" % strength
		_changed())
	bar.toggled.connect(func(v: bool) -> void:
		show_bar = v
		_changed())


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("nitro", "enabled", true))
	var k := String(cfg.get_value("nitro", "key", DEFAULT_KEY))
	boost_key = k if BOOST_KEYS.has(k) else DEFAULT_KEY
	strength = clampi(int(cfg.get_value("nitro", "strength", DEFAULT_STRENGTH)), MIN_STRENGTH, MAX_STRENGTH)
	show_bar = bool(cfg.get_value("nitro", "show_bar", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("nitro", "enabled", enabled)
	cfg.set_value("nitro", "key", boost_key)
	cfg.set_value("nitro", "strength", strength)
	cfg.set_value("nitro", "show_bar", show_bar)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Nitro: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
