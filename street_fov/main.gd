extends Node

## Street FOV: your own field of view, one for on foot and one for driving.
##
## Plain Godot, no game assets: every frame the mod finds the camera the game
## draws with (get_viewport().get_camera_3d()) and sets its fov (the vertical
## field of view, in degrees) to the one you picked. Only your own screen
## changes (client mod).
##
## The game's own value is kept in the camera's meta (GAME_FOV) the first time
## the mod changes a camera, together with the value the mod set (SET_FOV).
## Every frame:
## - if the camera's fov is no longer what the mod set, the game changed it
##   (a zoom, a cutscene, a new scene), so that becomes the game's value and
##   the mod sets its own again;
## - when the game switches to another camera, the old one gets its own value
##   back;
## - turning the mod off (or the mod leaving the tree) puts the game's value
##   back exactly, unless the game has changed it since, and clears the meta.
##
## Speed kick (optional, while driving): the view widens by up to
## KICK_MAX_DEG degrees (at 100% strength) as the car speeds up from
## KICK_FROM_KMH to KICK_FULL_KMH, eased in and out at KICK_RATE so it never
## jumps. See kick_degrees() and smooth().
##
## Driving is worked out ten times a second, the same way Dash Speedo does it
## (see driven_vehicle()):
## 1. A vehicle is any VehicleBody3D, or any node in a vehicle/vehicles/car/cars
##    group (the same rule as Custom Liveries).
## 2. If a vehicle says who drives it, believe it: a true is_player_driving /
##    player_driving / player_controlled / is_player_controlled property, or a
##    driver / player / occupant property holding the local player node, means
##    you drive it. A vehicle that has one of those properties set to anything
##    else (nobody, an NPC, another player) is never yours.
## 3. Otherwise it needs the active Camera3D:
##    a. the camera, or the local player node, is inside the vehicle's node
##       tree: you drive it;
##    b. or the camera is following it: the vehicle is within FOLLOW_DISTANCE
##       of the camera and that distance hardly changed since the last update.
##       If the local player node is known and visible, it must also be within
##       SEAT_RADIUS of the vehicle. To start counting, the vehicle must move at
##       MIN_SPEED_KMH or more for ACQUIRE_TICKS updates in a row with the
##       camera moving along with it, so a parked car next to you, or one
##       driving past while you stand still, never counts. Once driving, it
##       stays while the camera keeps its distance.
##    If several vehicles qualify, the one nearest the camera wins.

const SETTINGS_PATH := "user://mod_settings/street_fov.cfg"
const GAME_FOV := "street_fov_game"  # Camera3D meta: the game's own fov
const SET_FOV := "street_fov_set"    # Camera3D meta: the fov this mod last set
const MIN_FOV := 50
const MAX_FOV := 110
const DEFAULT_FOOT := 75
const DEFAULT_CAR := 80
const DEFAULT_KICK := true
const DEFAULT_STRENGTH := 50         # percent
const KICK_MAX_DEG := 15.0           # extra degrees at full speed and 100% strength
const KICK_FROM_KMH := 20.0          # no kick below this speed
const KICK_FULL_KMH := 160.0         # the whole kick from this speed on
const KICK_RATE := 3.0               # how fast the kick eases towards its target, per second
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]
const TICK_SECONDS := 0.1          # driving is worked out 10 times a second
const SETTINGS_EVERY := 10         # re-check the settings file once a second
const FOLLOW_DISTANCE := 15.0      # metres from camera to a followed vehicle
const FOLLOW_SLACK := 0.75         # metres the camera distance may change per update
const SEAT_RADIUS := 4.0           # metres from the vehicle's origin to its seats
const MIN_SPEED_KMH := 5.0
const ACQUIRE_TICKS := 2
const KMH := 3.6                   # m/s -> km/h

var hood
var mod_id := "street_fov"
var enabled := true
var foot_fov := DEFAULT_FOOT
var car_fov := DEFAULT_CAR
var speed_kick := DEFAULT_KICK
var kick_strength := DEFAULT_STRENGTH

var _timer: Timer
var _camera: Camera3D         # the camera whose fov the mod set last
var _kick := 0.0              # degrees of speed kick right now (smoothed)
var _player: Node             # the local player, from hood.player_ready
var _bodies := {}             # instance id -> VehicleBody3D seen entering the tree
var _current: Node3D          # the vehicle you drive, or null
var _speed := 0.0             # its speed in m/s at the last update
var _last := {}               # instance id -> [camera distance, position, offset]
var _moving := {}             # instance id -> updates in a row it was followed and moving
var _ticks := 0
var _settings_seen := ""    # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	get_tree().node_added.connect(_on_node_added)
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		_on_node_added(n)
		stack.append_array(n.get_children())
	_timer = Timer.new()
	_timer.name = "FovTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street FOV ready", mod_id)


func _process(delta: float) -> void:
	apply_fov(delta)


func _exit_tree() -> void:
	restore(_camera)
	_camera = null
	_kick = 0.0


# --- Field of view ----------------------------------------------------------------

## The camera the game is drawing with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## Extra degrees of view for a speed in metres per second at a strength in
## percent: nothing below KICK_FROM_KMH, growing evenly to the whole kick at
## KICK_FULL_KMH.
static func kick_degrees(metres_per_second: float, strength: int) -> float:
	var t := clampf((metres_per_second * KMH - KICK_FROM_KMH) / (KICK_FULL_KMH - KICK_FROM_KMH), 0.0, 1.0)
	return KICK_MAX_DEG * clampf(strength / 100.0, 0.0, 1.0) * t


## `current` eased towards `target` over `delta` seconds (frame-rate independent).
static func smooth(current: float, target: float, delta: float) -> float:
	return lerpf(current, target, 1.0 - exp(-KICK_RATE * maxf(delta, 0.0)))


## The fov to use: the on-foot or in-a-car value, plus the speed kick.
static func fov_for(in_car: bool, foot: int, car: int, kick: float) -> float:
	return clampf(float(car if in_car else foot) + kick, 1.0, 179.0)


## Whether you are driving at the moment (as of the last update).
func is_driving() -> bool:
	return is_instance_valid(_current)


## Sets the active camera's fov for this frame. Called every frame, so the
## game resetting it is undone at once.
func apply_fov(delta: float) -> void:
	var camera := active_camera()
	if _camera != camera:
		restore(_camera)  # the game moved on to another camera: give the old one its own value
		_camera = null
	if camera == null or not enabled:
		restore(camera)
		_kick = 0.0
		return
	var driving := is_driving()
	var target := kick_degrees(_speed, kick_strength) if driving and speed_kick else 0.0
	_kick = smooth(_kick, target, delta)
	if absf(_kick - target) < 0.001:
		_kick = target
	_set_fov(camera, fov_for(driving, foot_fov, car_fov, _kick))
	_camera = camera


func _set_fov(camera: Camera3D, fov: float) -> void:
	if not camera.has_meta(GAME_FOV) or camera.fov != float(camera.get_meta(SET_FOV)):
		camera.set_meta(GAME_FOV, camera.fov)  # first time, or the game changed it since
	camera.fov = fov
	camera.set_meta(SET_FOV, camera.fov)  # as stored, so the next compare is exact


## Gives a camera the game's own fov back, unless the game changed it since.
## Untyped on purpose: the game may already have freed the camera.
func restore(camera) -> void:
	if not is_instance_valid(camera) or not camera is Camera3D or not camera.has_meta(GAME_FOV):
		return
	if camera.fov == float(camera.get_meta(SET_FOV)):
		camera.fov = float(camera.get_meta(GAME_FOV))
	camera.remove_meta(GAME_FOV)
	camera.remove_meta(SET_FOV)


# --- Driving (the same rules as Dash Speedo) ---------------------------------------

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
		return true  # keep driving: an orbiting camera or a stop doesn't end it
	# To start counting, the camera must also move with the vehicle: its offset
	# changes by much less than the vehicle moved.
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
	_current = driven_vehicle() if enabled else null
	if _current == null:
		_speed = 0.0


# --- Settings -------------------------------------------------------------------

## Applies changed settings at once (the card may belong to another instance of
## this script, so the running one also watches the file).
func _apply_settings() -> void:
	if not enabled:
		_current = null
		_speed = 0.0
	apply_fov(0.0)


func _reload_if_changed() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	if FileAccess.get_file_as_string(SETTINGS_PATH) != _settings_seen:
		_load_settings()
		_apply_settings()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Use my own field of view"
	on.button_pressed = enabled
	box.add_child(on)
	var foot_slider := _slider(box, "On foot", MIN_FOV, MAX_FOV, foot_fov, "%d°")
	var car_slider := _slider(box, "In a car", MIN_FOV, MAX_FOV, car_fov, "%d°")
	var kick := CheckBox.new()
	kick.text = "Widen the view with speed while driving"
	kick.button_pressed = speed_kick
	box.add_child(kick)
	var strength_slider := _slider(box, "Speed kick", 0, 100, kick_strength, "%d%%")
	var reset := Button.new()
	reset.name = "Reset"
	reset.text = "Reset"
	reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(reset)
	var note := Label.new()
	note.text = "Only your screen changes. Off puts the game's own field of view back."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	foot_slider.value_changed.connect(func(v: float) -> void:
		foot_fov = clampi(int(v), MIN_FOV, MAX_FOV)
		_changed())
	car_slider.value_changed.connect(func(v: float) -> void:
		car_fov = clampi(int(v), MIN_FOV, MAX_FOV)
		_changed())
	kick.toggled.connect(func(v: bool) -> void:
		speed_kick = v
		_changed())
	strength_slider.value_changed.connect(func(v: float) -> void:
		kick_strength = clampi(int(v), 0, 100)
		_changed())
	reset.pressed.connect(func() -> void:
		_reset_settings()
		# Moving the controls runs their handlers, which save the same defaults.
		on.button_pressed = enabled
		foot_slider.value = foot_fov
		car_slider.value = car_fov
		kick.button_pressed = speed_kick
		strength_slider.value = kick_strength
		_changed())


## A labelled slider with its value shown next to it (`fmt` like "%d°").
func _slider(box, title: String, lo: int, hi: int, value: int, fmt: String) -> HSlider:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(90, 0)
	var slider := HSlider.new()
	slider.name = title
	slider.min_value = lo
	slider.max_value = hi
	slider.step = 1
	slider.value = value
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.name = "Value"
	shown.text = fmt % value
	slider.value_changed.connect(func(v: float) -> void:
		shown.text = fmt % int(v))
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	return slider


func _reset_settings() -> void:
	enabled = true
	foot_fov = DEFAULT_FOOT
	car_fov = DEFAULT_CAR
	speed_kick = DEFAULT_KICK
	kick_strength = DEFAULT_STRENGTH


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("fov", "enabled", true))
	foot_fov = clampi(int(cfg.get_value("fov", "foot", DEFAULT_FOOT)), MIN_FOV, MAX_FOV)
	car_fov = clampi(int(cfg.get_value("fov", "car", DEFAULT_CAR)), MIN_FOV, MAX_FOV)
	speed_kick = bool(cfg.get_value("fov", "speed_kick", DEFAULT_KICK))
	kick_strength = clampi(int(cfg.get_value("fov", "strength", DEFAULT_STRENGTH)), 0, 100)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("fov", "enabled", enabled)
	cfg.set_value("fov", "foot", foot_fov)
	cfg.set_value("fov", "car", car_fov)
	cfg.set_value("fov", "speed_kick", speed_kick)
	cfg.set_value("fov", "strength", kick_strength)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street FOV: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
