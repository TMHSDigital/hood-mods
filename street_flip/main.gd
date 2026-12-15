extends Node

## Street Flip: put the car you drive back on its wheels with one key.
##
## Plain Godot, no hood.vehicles. A vehicle is any VehicleBody3D, or any node in
## a vehicle/vehicles/car/cars group (the same rule as Street Nitro and Dash
## Speedo).
##
## The flip (see can_flip() and flip()):
## - Only the car you drive is touched, and only when it is upset: its up axis
##   leans more than TILT_LIMIT degrees from straight up (on its roof, on its
##   side, or stuck nose-down in a ditch), and it is nearly stopped (under
##   MAX_FLIP_SPEED). Otherwise the key refuses with a short toast.
## - The flip lifts the car LIFT metres, stands it upright with the same heading
##   (yaw: the way its nose pointed, seen from above) and zeroes its speed and
##   spin. Its scale is kept.
## - After a flip, the key waits COOLDOWN seconds before it flips again.
## - The key is ignored while a text box has focus (chat, a name field), and on
##   foot it does nothing at all (no toast), so it never gets in the way there.
## - Optional auto flip: once your car has been upset and still (under
##   STILL_SPEED) for the chosen number of seconds, it is flipped by itself.
##
## Which vehicle is yours (see driven_vehicle()), checked ten times a second.
## The game doesn't tell mods, so this follows the same rules as Street Nitro:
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

const SETTINGS_PATH := "user://mod_settings/street_flip.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]

## Flip keys offered in the card: id -> [name, physical keycode].
## Backspace is the default: nothing in the game's driving controls uses it, it
## sits away from the WASD hand so it isn't hit by accident, and it doesn't clash
## with the other mods here (Street Nitro's modifier keys, N and B; Street
## Shots' F6 to F11 and Print Screen).
const FLIP_KEYS := {
	"backspace": ["Backspace", KEY_BACKSPACE],
	"insert": ["Insert", KEY_INSERT],
	"home": ["Home", KEY_HOME],
	"end": ["End", KEY_END],
	"delete": ["Delete", KEY_DELETE],
}
const DEFAULT_KEY := "backspace"
const DEFAULT_AUTO_DELAY := 5    # seconds
const MIN_AUTO_DELAY := 2
const MAX_AUTO_DELAY := 15

const TILT_LIMIT := 60.0        # degrees from upright: past this the car counts as upset
const MAX_FLIP_SPEED := 3.0     # m/s (about 11 km/h): faster than this, the key refuses
const STILL_SPEED := 1.0        # m/s: the auto flip waits for the car to be this still
const LIFT := 1.0               # metres the car is lifted by a flip
const COOLDOWN := 3.0           # seconds between flips

const TOAST_INFO := 0
const TOAST_GOOD := 1
const TOAST_WARN := 2

const TICK_SECONDS := 0.1       # which car is yours: checked 10 times a second
const SETTINGS_EVERY := 10      # settings file: re-checked once a second
const FOLLOW_DISTANCE := 15.0
const FOLLOW_SLACK := 0.75
const SEAT_RADIUS := 4.0
const MIN_SPEED := 1.5          # m/s (about 5 km/h)
const ACQUIRE_TICKS := 2

var hood
var mod_id := "street_flip"
var enabled := true
var flip_key := DEFAULT_KEY
var auto_flip := false
var auto_delay := DEFAULT_AUTO_DELAY

var cooldown := 0.0             # seconds until the next flip is allowed
var upset_time := 0.0           # seconds your car has been upset and still
var flips := 0                  # flips done (for the log and the tests)
var _current: Node3D            # the car you drive, or null
var _player: Node
var _bodies := {}               # instance id -> VehicleBody3D seen entering the tree
var _last := {}                 # instance id -> [camera distance, position, camera offset]
var _moving := {}               # instance id -> checks in a row it was followed and moving
var _ticks := 0
var _settings_seen := ""
var _timer: Timer


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	_watch_tree()
	_timer = Timer.new()
	_timer.name = "FlipTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Flip ready (%s%s)" % [key_name(flip_key),
			", auto flip after %d s" % auto_delay if auto_flip else ""], mod_id)


func _enter_tree() -> void:
	if hood != null:  # back in the tree after being taken out
		_watch_tree()


func _exit_tree() -> void:
	# Turned off or removed: forget the car and any auto flip countdown.
	_current = null
	upset_time = 0.0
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


# ---------------------------------------------------------------- the key

static func key_name(id: String) -> String:
	return String(FLIP_KEYS.get(id, FLIP_KEYS[DEFAULT_KEY])[0])


## Does this key event belong to the chosen flip key?
func is_flip_key(event: InputEvent) -> bool:
	if not event is InputEventKey:
		return false
	var spec: Array = FLIP_KEYS.get(flip_key, FLIP_KEYS[DEFAULT_KEY])
	var code: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return code == int(spec[1])


func _input(event: InputEvent) -> void:
	if not enabled or not is_flip_key(event) or not event.is_pressed() or event.is_echo():
		return
	if _typing():
		return
	try_flip()


## A text box has the keyboard (chat, a name field): don't flip.
func _typing() -> bool:
	var vp := get_viewport()
	var focus: Control = vp.gui_get_focus_owner() if vp != null else null
	return focus is LineEdit or focus is TextEdit


# ---------------------------------------------------------------- the flip

## How far the vehicle's up axis leans from straight up, in degrees (0 upright,
## 90 on its side, 180 on its roof).
static func tilt_degrees(vehicle: Node3D) -> float:
	var up: Vector3 = vehicle.global_transform.basis.y.normalized()
	return rad_to_deg(acos(clampf(up.dot(Vector3.UP), -1.0, 1.0)))


static func is_upset(vehicle: Node3D) -> bool:
	return tilt_degrees(vehicle) > TILT_LIMIT


## The vehicle's heading seen from above, as a yaw angle (0 faces +Z, the way
## VehicleBody3D drives). On its nose or tail the forward axis is nearly
## vertical, so the roof's direction gives the heading instead.
static func heading(vehicle: Node3D) -> float:
	var b: Basis = vehicle.global_transform.basis
	var flat := Vector3(b.z.x, 0.0, b.z.z)
	if flat.length() < 0.1:
		flat = Vector3(b.y.x, 0.0, b.y.z)
	if flat.length() < 0.001:
		return 0.0
	return atan2(flat.x, flat.z)


func speed_of(v: Node3D) -> float:
	var vel = v.get("linear_velocity")
	if not vel is Vector3:
		vel = v.get("velocity")
	if vel is Vector3:
		return vel.length()
	var last = _last.get(v.get_instance_id())
	return 0.0 if last == null else v.global_position.distance_to(last[1]) / TICK_SECONDS


## Why the car you drive can't be flipped now ("" when it can).
func refusal(vehicle: Node3D) -> String:
	if not is_instance_valid(vehicle) or not vehicle.is_inside_tree():
		return "no car"
	if not is_upset(vehicle):
		return "Your car is already on its wheels"
	if speed_of(vehicle) > MAX_FLIP_SPEED:
		return "Slow down to flip the car"
	if cooldown > 0.0:
		return "Flip ready again in %d s" % ceili(cooldown)
	return ""


func can_flip(vehicle: Node3D) -> bool:
	return refusal(vehicle) == ""


## Stands the vehicle back on its wheels: LIFT metres up, upright, same heading
## and scale, no speed, no spin. Starts the cooldown.
func flip(vehicle: Node3D) -> void:
	var t: Transform3D = vehicle.global_transform
	var scale: Vector3 = t.basis.get_scale()
	var upright := Basis(Vector3.UP, heading(vehicle)) * Basis.from_scale(scale)
	vehicle.global_transform = Transform3D(upright, t.origin + Vector3.UP * LIFT)
	if "linear_velocity" in vehicle:
		vehicle.linear_velocity = Vector3.ZERO
	if "angular_velocity" in vehicle:
		vehicle.angular_velocity = Vector3.ZERO
	if "velocity" in vehicle and vehicle.get("velocity") is Vector3:
		vehicle.set("velocity", Vector3.ZERO)
	if vehicle is RigidBody3D:
		vehicle.sleeping = false
	cooldown = COOLDOWN
	upset_time = 0.0
	flips += 1
	# The camera-follow check would see the lift as the camera falling behind.
	var id := vehicle.get_instance_id()
	if _last.has(id):
		_last[id][1] = vehicle.global_position
	if hood != null:
		hood.log_info("Street Flip: flipped %s" % vehicle.name, mod_id)


## The key was pressed: flip the car you drive, or say why not. On foot it does
## nothing (no toast). Returns true when it flipped.
func try_flip() -> bool:
	if not enabled or not is_inside_tree():
		return false
	if not is_instance_valid(_current) or not _current.is_inside_tree():
		return false
	var why := refusal(_current)
	if why != "":
		_toast(why, TOAST_WARN)
		return false
	flip(_current)
	_toast("Car back on its wheels", TOAST_GOOD)
	return true


func _physics_process(delta: float) -> void:
	cooldown = maxf(cooldown - delta, 0.0)
	if not enabled or not auto_flip or not is_instance_valid(_current) or not _current.is_inside_tree() \
			or not is_upset(_current) or speed_of(_current) > STILL_SPEED:
		upset_time = 0.0
		return
	upset_time += delta
	if upset_time >= float(auto_delay) and cooldown <= 0.0:
		flip(_current)
		_toast("Car flipped back onto its wheels", TOAST_GOOD)


func _toast(msg: String, kind: int) -> void:
	if hood != null and "ui" in hood and hood.ui != null and hood.ui.has_method("toast"):
		hood.ui.toast(msg, kind)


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
	var steady: bool = dist <= FOLLOW_DISTANCE and last != null and absf(dist - float(last[0])) <= FOLLOW_SLACK + \
		(LIFT if v == _current else 0.0)
	if steady and player is Node3D and player.is_visible_in_tree() \
			and player.global_position.distance_to(v.global_position) > SEAT_RADIUS:
		steady = false  # you are standing somewhere else
	if not steady:
		_moving.erase(id)
		return false
	if v == _current:
		return true  # keep it while stopped, upside down, or orbiting the camera
	var moved: float = v.global_position.distance_to(last[1])
	var with_it: bool = offset.distance_to(last[2]) <= 0.5 * moved + 0.05
	if with_it and speed_of(v) >= MIN_SPEED:
		_moving[id] = int(_moving.get(id, 0)) + 1
	else:
		_moving.erase(id)
	return int(_moving.get(id, 0)) >= ACQUIRE_TICKS


func _tick() -> void:
	_ticks += 1
	if _ticks % SETTINGS_EVERY == 0:
		_reload_if_changed()
	_current = driven_vehicle()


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
	if not enabled or not auto_flip:
		upset_time = 0.0


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Flip key on"
	on.button_pressed = enabled
	box.add_child(on)
	var key_row := HBoxContainer.new()
	var key_label := Label.new()
	key_label.text = "Flip key (press while your car is upside down)"
	var pick := OptionButton.new()
	var ids: Array = FLIP_KEYS.keys()
	for i in ids.size():
		pick.add_item(key_name(ids[i]), i)
	pick.select(maxi(ids.find(flip_key), 0))
	key_row.add_child(key_label)
	key_row.add_child(pick)
	box.add_child(key_row)
	var auto := CheckBox.new()
	auto.text = "Flip by itself when the car is upside down and still"
	auto.button_pressed = auto_flip
	box.add_child(auto)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Auto flip after"
	var slider := HSlider.new()
	slider.min_value = MIN_AUTO_DELAY
	slider.max_value = MAX_AUTO_DELAY
	slider.step = 1
	slider.value = auto_delay
	slider.custom_minimum_size = Vector2(200, 0)
	slider.editable = auto_flip
	var shown := Label.new()
	shown.text = "%d s" % auto_delay
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var note := Label.new()
	note.text = "In co-op, everyone needs this mod, like the host."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	pick.item_selected.connect(func(i: int) -> void:
		flip_key = ids[clampi(i, 0, ids.size() - 1)]
		_changed())
	auto.toggled.connect(func(v: bool) -> void:
		auto_flip = v
		slider.editable = v
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		auto_delay = clampi(int(value), MIN_AUTO_DELAY, MAX_AUTO_DELAY)
		shown.text = "%d s" % auto_delay
		_changed())


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("flip", "enabled", true))
	var k := String(cfg.get_value("flip", "key", DEFAULT_KEY))
	flip_key = k if FLIP_KEYS.has(k) else DEFAULT_KEY
	auto_flip = bool(cfg.get_value("flip", "auto", false))
	auto_delay = clampi(int(cfg.get_value("flip", "auto_delay", DEFAULT_AUTO_DELAY)), MIN_AUTO_DELAY, MAX_AUTO_DELAY)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("flip", "enabled", enabled)
	cfg.set_value("flip", "key", flip_key)
	cfg.set_value("flip", "auto", auto_flip)
	cfg.set_value("flip", "auto_delay", auto_delay)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Flip: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
