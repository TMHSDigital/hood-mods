extends Node

## Street Hop: lowrider-style hydraulics. Tap a key while you drive and the car
## bounces; hold it a moment longer for a bigger, charged hop.
##
## Plain Godot, no hood.vehicles. A vehicle is any VehicleBody3D, or any node in
## a vehicle/vehicles/car/cars group (the same rule as Street Nitro and Dash
## Speedo). Only a vehicle that is a RigidBody3D (VehicleBody3D is one) can hop.
##
## The hop (see hop_impulse()):
## - The hop fires when you let go of the hop key. A quick tap (up to
##   TAP_SECONDS) is a normal hop. With charging on, holding longer charges the
##   hop: after TAP_SECONDS + CHARGE_SECONDS it is CHARGED_MULT times as strong,
##   and it never grows past that however long you hold.
## - The hop is one upward impulse, straight up in the world (never sideways),
##   on the car you drive: its mass as the physics engine sees it (capped at
##   MAX_MASS, see mass_of()) times a speed change of
##   up to MAX_HOP_SPEED m/s at 100% strength. It never lifts the car faster than
##   MAX_RISE m/s upwards, so hops can't stack into a launch.
## - No hop in mid-air: a VehicleBody3D needs at least one wheel on the ground
##   (a car without VehicleWheel3D children is trusted).
## - After a hop, the key rests for COOLDOWN seconds; letting go during the rest
##   does nothing.
## - The key is ignored while a text box has focus (chat, a name field).
## Nothing stays on the car: the mod changes no node, setting or material of the
## game's, only gives the one impulse. Turning it off stops it at once.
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

const SETTINGS_PATH := "user://mod_settings/street_hop.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]

## Hop keys offered in the card: id -> [name, physical keycode]. Space is left
## out on purpose: the game uses it.
const HOP_KEYS := {
	"h": ["H", KEY_H],
	"j": ["J", KEY_J],
	"k": ["K", KEY_K],
	"g": ["G", KEY_G],
	"caps_lock": ["Caps Lock", KEY_CAPSLOCK],
}
const DEFAULT_KEY := "h"
const DEFAULT_STRENGTH := 50   # percent
const MIN_STRENGTH := 10
const MAX_STRENGTH := 100

const MAX_HOP_SPEED := 4.5     # m/s of upward kick at 100% (about a 1 m hop)
const CHARGED_MULT := 1.6      # a fully charged hop is this many times as strong
const MAX_RISE := 7.5          # m/s: a hop never lifts the car faster than this
const MAX_MASS := 4000.0       # kg: heavier bodies hop as if they weighed this
const TAP_SECONDS := 0.2       # held up to this long: a normal hop
const CHARGE_SECONDS := 0.8    # ...then this long more to charge fully
const COOLDOWN := 0.8          # seconds the key rests after a hop

const TICK_SECONDS := 0.1      # which car is yours: checked 10 times a second
const SETTINGS_EVERY := 10     # settings file: re-checked once a second
const FOLLOW_DISTANCE := 15.0
const FOLLOW_SLACK := 0.75
const SEAT_RADIUS := 4.0
const MIN_SPEED := 1.5         # m/s (about 5 km/h)
const ACQUIRE_TICKS := 2

var hood
var mod_id := "street_hop"
var enabled := true
var hop_key := DEFAULT_KEY
var strength := DEFAULT_STRENGTH
var charging := true           # hold the key for a bigger hop

var hops := 0                  # hops given so far
var last_impulse := Vector3.ZERO  # the last hop's impulse
var cooldown := 0.0            # seconds until the key works again
var _held := false             # the hop key is down
var _held_for := 0.0           # seconds it has been down
var _release := false          # let go: hop on the next physics frame
var _release_held := 0.0       # how long it was held before that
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
	_timer.name = "HopTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Hop ready (%s, %d%%)" % [key_name(hop_key), strength], mod_id)


func _enter_tree() -> void:
	if hood != null:  # back in the tree after being taken out
		_watch_tree()


func _exit_tree() -> void:
	# Turned off or removed: let go of the key and forget the car.
	_let_go()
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
	# A key let go while the window was in the background never sends a release,
	# and a hop nobody saw coming would be a surprise: drop it.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_let_go()


func _let_go() -> void:
	_held = false
	_held_for = 0.0
	_release = false


# ---------------------------------------------------------------- the key

static func key_name(id: String) -> String:
	return String(HOP_KEYS.get(id, HOP_KEYS[DEFAULT_KEY])[0])


## Does this key event belong to the chosen hop key?
func is_hop_key(event: InputEvent) -> bool:
	if not event is InputEventKey:
		return false
	var spec: Array = HOP_KEYS.get(hop_key, HOP_KEYS[DEFAULT_KEY])
	var code: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return code == int(spec[1])


func _input(event: InputEvent) -> void:
	if not is_hop_key(event) or event.is_echo():
		return
	if event.is_pressed():
		if _typing() or not enabled:
			return
		_held = true
		_held_for = 0.0
	elif _held:
		_release = true
		_release_held = _held_for
		_held = false
		_held_for = 0.0


## A text box has the keyboard (chat, a name field): don't hop.
func _typing() -> bool:
	var vp := get_viewport()
	var focus: Control = vp.gui_get_focus_owner() if vp != null else null
	return focus is LineEdit or focus is TextEdit


# ---------------------------------------------------------------- the hop

## How charged a hop held this long is: 0 (a tap) to 1 (fully charged). Always 0
## with charging turned off.
func charge_for(held: float) -> float:
	if not charging:
		return 0.0
	return clampf((held - TAP_SECONDS) / CHARGE_SECONDS, 0.0, 1.0)


## Can this car hop now? A physics body in the tree, not in mid-air.
func can_hop(vehicle: Node) -> bool:
	if not vehicle is RigidBody3D or not vehicle.is_inside_tree():
		return false
	var wheels := 0
	for c in vehicle.get_children():
		if c is VehicleWheel3D:
			wheels += 1
			if c.is_in_contact():
				return true
	return wheels == 0  # no wheels to ask: trust it


## The impulse for a hop with this charge (0 to 1), or zero when the car can't
## hop: straight up, mass times the speed change, never lifting it faster than
## MAX_RISE.
func hop_impulse(vehicle: Node, charge := 0.0) -> Vector3:
	if not can_hop(vehicle):
		return Vector3.ZERO
	var kick := MAX_HOP_SPEED * clampi(strength, 0, MAX_STRENGTH) / 100.0
	kick *= lerpf(1.0, CHARGED_MULT, clampf(charge, 0.0, 1.0))
	var rising := maxf(float(vehicle.linear_velocity.y), 0.0)
	kick = clampf(kick, 0.0, maxf(MAX_RISE - rising, 0.0))
	return Vector3.UP * (mass_of(vehicle) * kick)


## The mass the physics engine really uses for this body, capped at MAX_MASS.
## Read from the engine, not the mass property: the two can differ (a
## VehicleBody3D given its mass before it enters the tree moves as if it
## weighed 1 kg), and an impulse sized from the wrong one would fling the car.
func mass_of(vehicle: Node) -> float:
	var mass := float(vehicle.mass)
	var state := PhysicsServer3D.body_get_direct_state(vehicle.get_rid())
	if state != null and state.inverse_mass > 0.0:
		mass = 1.0 / state.inverse_mass
	return clampf(mass, 0.0, MAX_MASS)


## Hop the car you drive now, if it can. true when it hopped.
func hop(charge := 0.0) -> bool:
	if not enabled or cooldown > 0.0 or not is_instance_valid(_current) or not _current.is_inside_tree():
		return false
	var impulse := hop_impulse(_current, charge)
	if impulse == Vector3.ZERO:
		return false
	_current.apply_central_impulse(impulse)
	last_impulse = impulse
	cooldown = COOLDOWN
	hops += 1
	return true


func _physics_process(delta: float) -> void:
	cooldown = maxf(cooldown - delta, 0.0)
	if _held:
		_held_for += delta
	if _release:
		_release = false
		hop(charge_for(_release_held))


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
		return true  # keep it while stopped at a light, or bouncing in place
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
		_let_go()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Hydraulics on"
	on.button_pressed = enabled
	box.add_child(on)
	var key_row := HBoxContainer.new()
	var key_label := Label.new()
	key_label.text = "Hop key (tap while driving)"
	var pick := OptionButton.new()
	var ids: Array = HOP_KEYS.keys()
	for i in ids.size():
		pick.add_item(key_name(ids[i]), i)
	pick.select(maxi(ids.find(hop_key), 0))
	key_row.add_child(key_label)
	key_row.add_child(pick)
	box.add_child(key_row)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Hop strength"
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
	var charge := CheckBox.new()
	charge.text = "Hold the key for a bigger hop"
	charge.button_pressed = charging
	box.add_child(charge)
	var note := Label.new()
	note.text = "In co-op, everyone needs this mod, like the host."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	pick.item_selected.connect(func(i: int) -> void:
		hop_key = ids[clampi(i, 0, ids.size() - 1)]
		_let_go()
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		strength = clampi(int(value), MIN_STRENGTH, MAX_STRENGTH)
		shown.text = "%d%%" % strength
		_changed())
	charge.toggled.connect(func(v: bool) -> void:
		charging = v
		_changed())


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("hop", "enabled", true))
	var k := String(cfg.get_value("hop", "key", DEFAULT_KEY))
	hop_key = k if HOP_KEYS.has(k) else DEFAULT_KEY
	strength = clampi(int(cfg.get_value("hop", "strength", DEFAULT_STRENGTH)), MIN_STRENGTH, MAX_STRENGTH)
	charging = bool(cfg.get_value("hop", "charging", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("hop", "enabled", enabled)
	cfg.set_value("hop", "key", hop_key)
	cfg.set_value("hop", "strength", strength)
	cfg.set_value("hop", "charging", charging)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Hop: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
