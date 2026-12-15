extends Node

## Street Cruise: cruise control. Press a key while you drive and the car holds
## the speed you were going, on flats and hills, until you cancel it.
##
## Plain Godot, no hood.vehicles. A vehicle is any VehicleBody3D, or any node in
## a vehicle/vehicles/car/cars group (the same rule as Street Nitro and Street
## Hop). Only a vehicle that is a RigidBody3D (VehicleBody3D is one) can cruise.
##
## Setting it (see try_set()):
## - The cruise key locks the car's forward speed (along +Z, the way
##   VehicleBody3D drives) as the target. It needs at least MIN_SET_SPEED
##   forward and is never more than MAX_SPEED, or the top speed picked in the
##   card if that is lower (then the car eases down to it).
## - A toast says it is set, with the speed in km/h.
##
## Holding it (see cruise_accel()):
## - Every physics frame the car gets a central force along its forward axis,
##   never sideways or up: its mass as the physics engine sees it (capped at
##   MAX_MASS) times an acceleration that makes up for the slope (the part of
##   gravity along the car's forward axis) plus a correction that grows with
##   the gap to the target (KP), and a slow one for steady drag (KI). The
##   acceleration is at most MAX_ACCEL forward and MAX_DECEL backward.
## - While you hold the gas (W or Up) it never slows the car, so you can pass
##   someone; let go and it eases back to the set speed.
##
## Turning it off (see cancel()), with a toast:
## - pressing the cruise key again;
## - braking: S, Down or Space, or the car's own brake (or reverse) engaged;
## - getting out (the car you drive changes or is gone);
## - being stuck under STALL_FRACTION of the set speed for STALL_SECONDS (you
##   hit a wall: it doesn't keep shoving);
## - turning the mod off in the card, or the game window losing focus.
## The key is ignored while a text box has focus (chat, a name field).
## Nothing stays on the car: the force is applied fresh each physics frame, and
## the mod changes no node, setting or material of the game's.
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

const SETTINGS_PATH := "user://mod_settings/street_cruise.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]

## Cruise keys offered in the card: id -> [name, physical keycode].
const CRUISE_KEYS := {
	"c": ["C", KEY_C],
	"v": ["V", KEY_V],
	"l": ["L", KEY_L],
	"caps_lock": ["Caps Lock", KEY_CAPSLOCK],
}
const DEFAULT_KEY := "c"
## Keys that brake (and so cancel cruise control) and keys that are the gas.
const BRAKE_KEYS := [KEY_S, KEY_DOWN, KEY_SPACE]
const GAS_KEYS := [KEY_W, KEY_UP]
## Top speeds offered in the card, km/h; 0 is no top speed.
const CAPS := [0, 50, 80, 100, 130]

const KMH := 3.6               # m/s to km/h
const MIN_SET_SPEED := 2.8     # m/s (about 10 km/h): slower than this, it won't set
const MAX_SPEED := 60.0        # m/s (216 km/h): never holds more than this
const MAX_ACCEL := 6.0         # m/s²: the most it speeds the car up
const MAX_DECEL := 3.0         # m/s²: the most it slows the car down
const KP := 1.5                # m/s² per m/s of gap to the target
const KI := 1.0                # m/s² per (m/s × s) of gap built up
const MAX_BUILDUP := 3.0       # m/s × s: so the slow correction is at most KI × this
const MAX_MASS := 4000.0       # kg: heavier bodies are pushed as if they weighed this
const BRAKE_EPS := 0.05        # a car's brake above this is braking
const STALL_FRACTION := 0.5    # under half the set speed...
const STALL_SECONDS := 1.0     # ...for this long: stuck, so it turns off

const TICK_SECONDS := 0.1      # which car is yours: checked 10 times a second
const SETTINGS_EVERY := 10     # settings file: re-checked once a second
const FOLLOW_DISTANCE := 15.0
const FOLLOW_SLACK := 0.75
const SEAT_RADIUS := 4.0
const MIN_SPEED := 1.5         # m/s (about 5 km/h)
const ACQUIRE_TICKS := 2

const TOAST_INFO := 0
const TOAST_GOOD := 1
const TOAST_WARN := 2

var hood
var mod_id := "street_cruise"
var enabled := true
var cruise_key := DEFAULT_KEY
var cap_kmh := 0               # top speed for cruise control, km/h; 0 is none

var cruising := false
var target := 0.0              # m/s forward speed being held
var last_force := Vector3.ZERO # the force given on the last physics frame
var last_reason := ""          # why it last turned off
var _buildup := 0.0            # gap to the target over time, for KI
var _stalled := 0.0            # seconds under STALL_FRACTION of the target
var _gas := false              # W or Up is down
var _cruise_car: Node3D        # the car cruise control was set on
var _current: Node3D           # the car you drive, or null
var _player: Node
var _bodies := {}              # instance id -> VehicleBody3D seen entering the tree
var _last := {}                # instance id -> [camera distance, position, camera offset]
var _moving := {}              # instance id -> checks in a row it was followed and moving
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
	_timer.name = "CruiseTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Cruise ready (%s, %s)" % [key_name(cruise_key), cap_name(cap_kmh)], mod_id)


func _enter_tree() -> void:
	if hood != null:  # back in the tree after being taken out
		_watch_tree()


func _exit_tree() -> void:
	# Turned off or removed: stop holding the speed (quietly) and forget the car.
	_stop("")
	_gas = false
	_current = null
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
	# Nobody is watching the road with the game in the background: let go.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_gas = false
		cancel("focus")


func _toast(text: String, kind: int) -> void:
	if hood != null and "ui" in hood and hood.ui != null and hood.ui.has_method("toast"):
		hood.ui.toast(text, kind)


# ---------------------------------------------------------------- the keys

static func key_name(id: String) -> String:
	return String(CRUISE_KEYS.get(id, CRUISE_KEYS[DEFAULT_KEY])[0])


static func cap_name(kmh: int) -> String:
	return "no top speed" if kmh <= 0 else "%d km/h" % kmh


static func _code(event: InputEventKey) -> int:
	return event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode


## Does this key event belong to the chosen cruise key?
func is_cruise_key(event: InputEvent) -> bool:
	if not event is InputEventKey:
		return false
	return _code(event) == int(CRUISE_KEYS.get(cruise_key, CRUISE_KEYS[DEFAULT_KEY])[1])


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or event.is_echo():
		return
	var code := _code(event)
	if code in GAS_KEYS:
		_gas = event.is_pressed() and not _typing()
		return
	if not event.is_pressed() or _typing():
		return
	if code in BRAKE_KEYS:
		cancel("brake")
	elif is_cruise_key(event):
		if cruising:
			cancel("key")
		else:
			try_set()


## A text box has the keyboard (chat, a name field): keys aren't for driving.
func _typing() -> bool:
	var vp := get_viewport()
	var focus: Control = vp.gui_get_focus_owner() if vp != null else null
	return focus is LineEdit or focus is TextEdit


# ---------------------------------------------------------------- cruise control

## The car's speed along its forward axis, m/s (negative when reversing).
static func forward_speed(vehicle: Node) -> float:
	var forward: Vector3 = vehicle.global_transform.basis.z.normalized()
	return float(vehicle.linear_velocity.dot(forward))


## The most it will hold, m/s: MAX_SPEED, or the card's top speed if lower.
func top_speed() -> float:
	return MAX_SPEED if cap_kmh <= 0 else minf(MAX_SPEED, cap_kmh / KMH)


## Lock the speed of the car you drive. true when it was set.
func try_set() -> bool:
	if not enabled or not is_instance_valid(_current) or not _current.is_inside_tree() \
			or not _current is RigidBody3D:
		return false
	var speed := forward_speed(_current)
	if speed < MIN_SET_SPEED:
		_toast("Drive faster than %d km/h to set cruise control" % roundi(MIN_SET_SPEED * KMH), TOAST_WARN)
		return false
	cruising = true
	_cruise_car = _current
	target = minf(speed, top_speed())
	_buildup = 0.0
	_stalled = 0.0
	last_reason = ""
	_toast("Cruise control set: %d km/h" % roundi(target * KMH), TOAST_GOOD)
	return true


## Turn cruise control off, with a toast if it was on. reason: what did it.
func cancel(reason: String) -> void:
	if cruising:
		_stop(reason)
		_toast("Cruise control off", TOAST_INFO)


func _stop(reason: String) -> void:
	if cruising:
		last_reason = reason
	cruising = false
	_cruise_car = null
	_buildup = 0.0
	_stalled = 0.0
	last_force = Vector3.ZERO


## The part of gravity along the car's forward axis, m/s² (positive downhill).
static func slope_accel(vehicle: Node) -> float:
	var forward: Vector3 = vehicle.global_transform.basis.z.normalized()
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var down: Vector3 = ProjectSettings.get_setting("physics/3d/default_gravity_vector", Vector3.DOWN)
	return (down * g * float(vehicle.gravity_scale)).dot(forward)


## The acceleration to give a car going `speed` forward, with `slope` m/s² of
## gravity along its forward axis: makes up for the slope, closes the gap to
## the target, and stays within MAX_ACCEL forward and MAX_DECEL back. Never
## negative while the gas is held.
func cruise_accel(speed: float, slope := 0.0) -> float:
	var gap := target - speed
	var accel := KP * gap + KI * _buildup - slope
	accel = clampf(accel, -MAX_DECEL, MAX_ACCEL)
	if _gas:
		accel = maxf(accel, 0.0)
	return accel


## Is the driver braking or reversing this car, by its own controls?
static func braking(vehicle: Node) -> bool:
	if "brake" in vehicle and float(vehicle.get("brake")) > BRAKE_EPS:
		return true
	return "engine_force" in vehicle and float(vehicle.get("engine_force")) < 0.0


## The mass the physics engine really uses for this body, capped at MAX_MASS
## (see Street Hop: the mass property and the engine can disagree).
func mass_of(vehicle: Node) -> float:
	var mass := float(vehicle.mass)
	var state := PhysicsServer3D.body_get_direct_state(vehicle.get_rid())
	if state != null and state.inverse_mass > 0.0:
		mass = 1.0 / state.inverse_mass
	return clampf(mass, 0.0, MAX_MASS)


func _physics_process(delta: float) -> void:
	last_force = Vector3.ZERO
	if not cruising:
		return
	if not enabled:
		cancel("off")
		return
	var v := _cruise_car
	if not is_instance_valid(v) or not v.is_inside_tree() or v != _current:
		cancel("left")
		return
	if braking(v):
		cancel("brake")
		return
	var speed := forward_speed(v)
	if speed < target * STALL_FRACTION:
		_stalled += delta
		if _stalled >= STALL_SECONDS:
			cancel("stuck")
			return
	else:
		_stalled = 0.0
	var gap := target - speed
	if not (_gas and gap < 0.0):
		_buildup = clampf(_buildup + gap * delta, -MAX_BUILDUP, MAX_BUILDUP)
	var accel := cruise_accel(speed, slope_accel(v))
	var forward: Vector3 = v.global_transform.basis.z.normalized()
	last_force = forward * (mass_of(v) * accel)
	if last_force != Vector3.ZERO:
		v.apply_central_force(last_force)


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
		return true  # keep it while the camera orbits it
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
	if cruising and _cruise_car != _current:
		cancel("left")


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
		cancel("off")
	elif cruising:
		target = minf(target, top_speed())


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Cruise control on"
	on.button_pressed = enabled
	box.add_child(on)
	var key_row := HBoxContainer.new()
	var key_label := Label.new()
	key_label.text = "Cruise key (press while driving)"
	var pick := OptionButton.new()
	var ids: Array = CRUISE_KEYS.keys()
	for i in ids.size():
		pick.add_item(key_name(ids[i]), i)
	pick.select(maxi(ids.find(cruise_key), 0))
	key_row.add_child(key_label)
	key_row.add_child(pick)
	box.add_child(key_row)
	var cap_row := HBoxContainer.new()
	var cap_label := Label.new()
	cap_label.text = "Top cruise speed"
	var caps := OptionButton.new()
	for i in CAPS.size():
		caps.add_item("None" if CAPS[i] == 0 else "%d km/h" % CAPS[i], i)
	caps.select(maxi(CAPS.find(cap_kmh), 0))
	cap_row.add_child(cap_label)
	cap_row.add_child(caps)
	box.add_child(cap_row)
	var help := Label.new()
	help.text = "Brake, press the key again or get out to turn it off."
	box.add_child(help)
	var note := Label.new()
	note.text = "In co-op, everyone needs this mod, like the host."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	pick.item_selected.connect(func(i: int) -> void:
		cruise_key = ids[clampi(i, 0, ids.size() - 1)]
		_changed())
	caps.item_selected.connect(func(i: int) -> void:
		cap_kmh = int(CAPS[clampi(i, 0, CAPS.size() - 1)])
		_changed())


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("cruise", "enabled", true))
	var k := String(cfg.get_value("cruise", "key", DEFAULT_KEY))
	cruise_key = k if CRUISE_KEYS.has(k) else DEFAULT_KEY
	var c := int(cfg.get_value("cruise", "cap_kmh", 0))
	cap_kmh = c if CAPS.has(c) else 0


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("cruise", "enabled", enabled)
	cfg.set_value("cruise", "key", cruise_key)
	cfg.set_value("cruise", "cap_kmh", cap_kmh)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Cruise: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
