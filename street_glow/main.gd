extends Node

## Street Glow: neon underglow under cars, on this PC's screen only.
##
## Plain Godot, no game assets. Each lit car gets one OmniLight3D of our own,
## added as an internal child of the vehicle (named StreetGlow and marked with
## the GLOW meta), sitting just under the car's floor and sized from the car's
## bounds. Nothing of the game's is changed: no properties, no materials. Our
## lights are taken away when the glow is switched off, when the mod is turned
## off (it leaves the tree) and when it is freed.
##
## A vehicle is any VehicleBody3D, or any node in a vehicle/vehicles/car/cars
## group (the same rule as Custom Liveries and Street Tune). VehicleBody3Ds are
## noted as they enter the tree; groups are asked fresh at every check.
##
## "Only my car" works out which vehicle the local player drives (see
## my_vehicle()), in order:
## 1. If a vehicle says who drives it, believe it: a true is_player_driving /
##    player_driving / player_controlled / is_player_controlled property, or a
##    driver / player / occupant property holding the local player node, means
##    you drive it. A vehicle with one of those set to anything else is not yours.
## 2. Otherwise it needs the active Camera3D:
##    a. the camera or the local player node is inside the vehicle: yours;
##    b. or the camera follows it: within FOLLOW_DISTANCE, that distance hardly
##       changes between checks, and (if the local player node is known and
##       visible) the player is within SEAT_RADIUS of it. To start counting, the
##       vehicle must move at least MIN_STEP per check, with the camera moving
##       along, for ACQUIRE_TICKS checks in a row, so parked cars and cars
##       driving past never count. Once yours it stays yours while the camera
##       keeps its distance (stopped at a light, orbiting the camera).
##    If several qualify, the one nearest the camera wins.
##
## Cheap by design: at most MAX_LIGHTS lights (the cars nearest the camera),
## no shadows, lights fade out with distance, checks four times a second for
## your car and once a second for everything else, plus a quick pass when a
## new VehicleBody3D enters the tree. The pulse only runs while it is on.
## Client mod: only your own screen changes.

const SETTINGS_PATH := "user://mod_settings/street_glow.cfg"
const GLOW_NAME := "StreetGlow"
const GLOW_META := "street_glow"   # set on every node this mod adds
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]
const TICK_SECONDS := 0.25
const FULL_EVERY := 4              # full check (settings file, every car) once a second
const MAX_LIGHTS := 12
const FOLLOW_DISTANCE := 15.0      # metres from the camera to a followed vehicle
const FOLLOW_SLACK := 1.0          # metres the camera distance may change per check
const SEAT_RADIUS := 4.0           # metres from the vehicle's origin to its seats
const MIN_STEP := 0.35             # metres moved per check (about 5 km/h)
const ACQUIRE_TICKS := 2
const MAX_ENERGY := 3.0            # light energy at 100% brightness
const PULSE_SECONDS := 3.0         # one slow breath
const PULSE_LOW := 0.3             # the pulse dims to this share of the brightness
const FADE_BEGIN := 45.0           # metres from the camera where a glow starts to fade
const FADE_LENGTH := 15.0
## A car-sized box (local space, metres) for vehicles we can't measure.
const DEFAULT_BOUNDS := AABB(Vector3(-0.9, 0.0, -2.2), Vector3(1.8, 1.4, 4.4))
const WHICH := ["mine", "all"]
const WHICH_NAMES := ["Only the car I'm driving", "Every car"]
const COLORS := ["cyan", "magenta", "lime", "amber", "red", "custom"]
const COLOR_NAMES := ["Cyan", "Magenta", "Lime", "Amber", "Red", "Custom"]
const COLOR_VALUES := {
	"cyan": Color(0.0, 0.85, 1.0),
	"magenta": Color(1.0, 0.1, 0.85),
	"lime": Color(0.55, 1.0, 0.1),
	"amber": Color(1.0, 0.6, 0.05),
	"red": Color(1.0, 0.08, 0.08),
}
const DEFAULT_WHICH := "mine"
const DEFAULT_COLOR := "cyan"
const DEFAULT_CUSTOM := Color(0.6, 0.2, 1.0)
const DEFAULT_BRIGHTNESS := 60     # %
const MIN_BRIGHTNESS := 10
const MAX_BRIGHTNESS := 100

var hood
var mod_id := "street_glow"
var enabled := true
var which := DEFAULT_WHICH
var color_id := DEFAULT_COLOR
var custom_color := DEFAULT_CUSTOM
var brightness := DEFAULT_BRIGHTNESS
var pulse := false

var _glows := {}            # vehicle instance id -> WeakRef to our light under it
var _bodies := {}           # instance id -> VehicleBody3D seen entering the tree
var _player: Node           # the local player, from hood.player_ready
var _mine: Node3D           # the vehicle you drive, or null
var _last := {}             # vehicle instance id -> [camera distance, position, camera offset]
var _moving := {}           # vehicle instance id -> checks in a row it moved with the camera
var _ticks := 0
var _sync_queued := false
var _settings_seen := ""    # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	_connect_tree()
	_scan_bodies()
	var timer := Timer.new()
	timer.name = "GlowTick"
	timer.wait_time = TICK_SECONDS
	timer.timeout.connect(_tick)
	add_child(timer)
	timer.start()
	_queue_sync()
	if hood != null:
		hood.log_info("Street Glow ready (%s, %s, %d%%)" % [which, color_id, brightness], mod_id)


func _enter_tree() -> void:
	# Back in the tree after being taken out: glow again.
	if hood != null:
		_connect_tree()
		_scan_bodies()  # cars that arrived while we were out
		_queue_sync()


## Note every VehicleBody3D in the tree now (a one-off walk; later ones are
## noted as they enter the tree).
func _scan_bodies() -> void:
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		_note_body(n)
		stack.append_array(n.get_children())


func _exit_tree() -> void:
	remove_all()
	var tree := get_tree()
	if tree != null and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)


func _connect_tree() -> void:
	if not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)


func _on_player_ready(player) -> void:
	if player is Node:
		_player = player


func _on_node_added(node: Node) -> void:
	if _note_body(node) and which == "all":
		_queue_sync()  # a new car: light it without waiting for the next check


func _note_body(node: Node) -> bool:
	if node is VehicleBody3D:
		_bodies[node.get_instance_id()] = node
		return true
	return false


func _queue_sync() -> void:
	if not _sync_queued:
		_sync_queued = true
		_deferred_sync.call_deferred()


func _deferred_sync() -> void:
	_sync_queued = false
	sync()


static func is_vehicle(node: Node) -> bool:
	if node is VehicleBody3D:
		return true
	for g in VEHICLE_GROUPS:
		if node.is_in_group(g):
			return true
	return false


## Every vehicle (a Node3D) in the tree now.
func _vehicles() -> Array:
	var found := {}
	for id in _bodies.keys():
		var v = _bodies[id]
		if is_instance_valid(v) and v.is_inside_tree():
			found[id] = v
		elif not is_instance_valid(v):
			_bodies.erase(id)
	for g in VEHICLE_GROUPS:
		for v in get_tree().get_nodes_in_group(g):
			if v is Node3D:
				found[v.get_instance_id()] = v
	return found.values()


func _camera() -> Camera3D:
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	return cam if cam != null and cam.is_inside_tree() else null


func _local_player() -> Node:
	if is_instance_valid(_player) and _player.is_inside_tree():
		return _player
	for g in PLAYER_GROUPS:
		var nodes := get_tree().get_nodes_in_group(g)
		if nodes.size() == 1:  # several players (co-op): can't tell which is us
			return nodes[0]
	return null


# --- Which car is yours -------------------------------------------------------

## true: the vehicle says the local player drives it; false: it says someone
## else (or nobody) does; null: it doesn't say.
static func driver_says(vehicle: Node, player: Node):
	var answer = null
	for p in DRIVING_FLAGS:
		if p in vehicle:
			if bool(vehicle.get(p)):
				return true
			answer = false
	for p in DRIVER_PROPS:
		if p in vehicle:
			var who = vehicle.get(p)
			if player != null and is_instance_valid(who) and who is Node and who == player:
				return true
			answer = false
	return answer


## The vehicle the local player is driving, or null. Call it once per check:
## the camera-follow rule compares with the previous call.
func my_vehicle() -> Node3D:
	if not is_inside_tree():
		return null
	if not is_instance_valid(_mine):
		_mine = null
	var player := _local_player()
	var cam := _camera()
	var best: Node3D = null
	var best_dist := INF
	var seen := {}
	for v in _vehicles():
		var id: int = v.get_instance_id()
		seen[id] = true
		var offset := Vector3.ZERO
		var dist := INF
		if cam != null:
			offset = cam.global_position - v.global_position
			dist = offset.length()
		var says = driver_says(v, player)
		var ok := false
		if says != null:
			ok = says
		elif cam != null:
			ok = _camera_on(v, id, dist, offset, cam, player)
		if ok and (best == null or dist < best_dist):
			best = v
			best_dist = dist
		_last[id] = [dist, v.global_position, offset]
	for id in _last.keys():
		if not seen.has(id):
			_last.erase(id)
			_moving.erase(id)
	return best


func _camera_on(v: Node3D, id: int, dist: float, offset: Vector3, cam: Camera3D, player: Node) -> bool:
	if v.is_ancestor_of(cam) or (player != null and v.is_ancestor_of(player)):
		return true
	var last = _last.get(id)
	var steady: bool = last != null and dist <= FOLLOW_DISTANCE and absf(dist - float(last[0])) <= FOLLOW_SLACK
	if steady and player is Node3D and player.is_visible_in_tree() \
			and player.global_position.distance_to(v.global_position) > SEAT_RADIUS:
		steady = false  # you're standing somewhere else
	if not steady:
		_moving.erase(id)
		return false
	if v == _mine:
		return true
	# To become yours the camera must travel with it: the offset from the car to
	# the camera changes by much less than the car moved.
	var moved: float = v.global_position.distance_to(last[1])
	if moved >= MIN_STEP and offset.distance_to(last[2]) <= 0.5 * moved + 0.05:
		_moving[id] = int(_moving.get(id, 0)) + 1
	else:
		_moving.erase(id)
	return int(_moving.get(id, 0)) >= ACQUIRE_TICKS


# --- Lights -------------------------------------------------------------------

func _tick() -> void:
	if not is_inside_tree():
		return
	_ticks += 1
	var full := _ticks % FULL_EVERY == 0
	if full:
		_reload_if_changed()
	if not enabled:
		return
	if which == "mine":
		var before := _mine
		_mine = my_vehicle()
		if _mine != before:
			full = true
	if full:
		sync()


## The vehicles that should glow now.
func wanted() -> Array:
	if not enabled or not is_inside_tree():
		return []
	if which == "mine":
		return [_mine] if is_instance_valid(_mine) and _mine.is_inside_tree() else []
	var cars := _vehicles()
	if cars.size() > MAX_LIGHTS:
		var cam := _camera()
		if cam != null:
			var at := cam.global_position
			cars.sort_custom(func(a, b): return a.global_position.distance_squared_to(at) < b.global_position.distance_squared_to(at))
		cars.resize(MAX_LIGHTS)
	return cars


## Bring the lights in line with the settings: add the missing ones, take away
## the ones no longer wanted, and update colour and brightness.
func sync() -> void:
	if not is_inside_tree():
		return
	var want := {}
	for v in wanted():
		want[v.get_instance_id()] = v
	for id in _glows.keys():
		var light = _glows[id].get_ref()
		if light == null or not want.has(id) or not is_instance_valid(want[id]) or light.get_parent() != want[id]:
			_remove_light(light)
			_glows.erase(id)
	for id in want:
		if not _glows.has(id):
			_glows[id] = weakref(_add_light(want[id]))
	_style_all()
	set_process(pulse and not _glows.is_empty())


func _add_light(v: Node3D) -> OmniLight3D:
	var shape := glow_shape(v)
	var light := OmniLight3D.new()
	light.name = GLOW_NAME
	light.set_meta(GLOW_META, true)
	light.position = shape.position
	light.omni_range = shape.range
	light.omni_attenuation = 1.2
	light.shadow_enabled = false
	light.light_bake_mode = Light3D.BAKE_DISABLED
	light.light_specular = 0.25
	light.distance_fade_enabled = true
	light.distance_fade_begin = FADE_BEGIN
	light.distance_fade_length = FADE_LENGTH
	# Internal: the game's own scripts don't see it among the car's children.
	v.add_child(light, false, Node.INTERNAL_MODE_BACK)
	_style(light, 1.0)
	return light


static func _remove_light(light) -> void:
	if light == null or not is_instance_valid(light):
		return
	if light.get_parent() != null:
		light.get_parent().remove_child(light)
	light.queue_free()


## Take away every light this mod added.
func remove_all() -> void:
	for id in _glows:
		_remove_light(_glows[id].get_ref())
	_glows.clear()
	# Belt and braces: anything else with our mark under a vehicle.
	if is_inside_tree():
		for v in _vehicles():
			for c in v.get_children(true):
				if c.has_meta(GLOW_META):
					_remove_light(c)
	set_process(false)


func glow_color() -> Color:
	if color_id == "custom":
		return custom_color
	return COLOR_VALUES.get(color_id, COLOR_VALUES[DEFAULT_COLOR])


func base_energy() -> float:
	return MAX_ENERGY * brightness / 100.0


## The pulse's share of the brightness at a time in seconds: 1 at the top,
## PULSE_LOW at the bottom, one slow breath every PULSE_SECONDS.
static func pulse_factor(seconds: float) -> float:
	var s := 0.5 + 0.5 * cos(seconds * TAU / PULSE_SECONDS)
	return lerpf(PULSE_LOW, 1.0, s)


func _style(light: OmniLight3D, factor: float) -> void:
	light.light_color = glow_color()
	light.light_energy = base_energy() * factor


func _style_all(factor := 1.0) -> void:
	for id in _glows:
		var light = _glows[id].get_ref()
		if light != null:
			_style(light, factor)


func _process(_delta: float) -> void:
	if not pulse or _glows.is_empty():
		set_process(false)
		return
	_style_all(pulse_factor(Time.get_ticks_msec() / 1000.0))


## Where the light goes and how far it reaches, in the vehicle's own space,
## from the box around its meshes and wheels: centred under the car, a little
## above the bottom of the box, reaching a bit past the car's longer side.
static func glow_shape(v: Node3D) -> Dictionary:
	var box := measure(v)
	var floor_y: float = box.position.y + minf(0.3, box.size.y * 0.25)
	var center := box.get_center()
	var reach := clampf(0.5 * maxf(box.size.x, box.size.z) * 1.15 + 0.4, 1.5, 8.0)
	return {"position": Vector3(center.x, floor_y, center.z), "range": reach}


## The box around a vehicle's meshes and wheels, in its own space.
static func measure(v: Node3D) -> AABB:
	if not v.is_inside_tree():
		return DEFAULT_BOUNDS
	var to_local := v.global_transform.affine_inverse()
	var box := AABB()
	var any := false
	for g in v.find_children("*", "GeometryInstance3D", true, false):
		if g.has_meta(GLOW_META) or not g.is_visible_in_tree():
			continue
		var b: AABB = (to_local * g.global_transform) * g.get_aabb()
		box = b if not any else box.merge(b)
		any = true
	for w in v.find_children("*", "VehicleWheel3D", true, false):
		var r: float = w.wheel_radius
		var p: Vector3 = to_local * w.global_position
		var b := AABB(p - Vector3(r * 0.5, r, r), Vector3(r, 2 * r, 2 * r))
		box = b if not any else box.merge(b)
		any = true
	if not any or box.size.x < 0.2 or box.size.z < 0.2:
		return DEFAULT_BOUNDS
	return box


# --- Settings -----------------------------------------------------------------

func _reload_if_changed() -> void:
	var text := FileAccess.get_file_as_string(SETTINGS_PATH) if FileAccess.file_exists(SETTINGS_PATH) else ""
	if text != _settings_seen:
		_load_settings()
		_settings_seen = text
		_applied()


## Settings changed: switch off, or bring the lights in line.
func _applied() -> void:
	if not enabled:
		remove_all()
		_mine = null
		return
	if which == "all":
		_mine = null
	sync()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Underglow on"
	on.button_pressed = enabled
	box.add_child(on)
	var which_pick := _choice(box, "Cars", WHICH_NAMES, WHICH.find(which))
	var color_pick := _choice(box, "Colour", COLOR_NAMES, COLORS.find(color_id))
	var picker := ColorPickerButton.new()
	picker.name = "CustomColour"
	picker.color = custom_color
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(48, 0)
	picker.tooltip_text = "Custom colour"
	color_pick.get_parent().add_child(picker)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Brightness"
	var slider := HSlider.new()
	slider.min_value = MIN_BRIGHTNESS
	slider.max_value = MAX_BRIGHTNESS
	slider.step = 5
	slider.value = brightness
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = "%d%%" % brightness
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var breathe := CheckBox.new()
	breathe.text = "Slow pulse"
	breathe.button_pressed = pulse
	box.add_child(breathe)
	var note := Label.new()
	note.text = "Only your screen changes: other players don't see your glow."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	which_pick.item_selected.connect(func(i: int) -> void:
		which = WHICH[clampi(i, 0, WHICH.size() - 1)]
		_changed())
	color_pick.item_selected.connect(func(i: int) -> void:
		color_id = COLORS[clampi(i, 0, COLORS.size() - 1)]
		_changed())
	picker.color_changed.connect(func(c: Color) -> void:
		custom_color = Color(c.r, c.g, c.b)
		color_id = "custom"
		color_pick.select(COLORS.find("custom"))
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		brightness = clampi(int(value), MIN_BRIGHTNESS, MAX_BRIGHTNESS)
		shown.text = "%d%%" % brightness
		_changed())
	breathe.toggled.connect(func(v: bool) -> void:
		pulse = v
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
	_applied()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("glow", "enabled", true))
	var w := String(cfg.get_value("glow", "which", DEFAULT_WHICH))
	which = w if w in WHICH else DEFAULT_WHICH
	var c := String(cfg.get_value("glow", "color", DEFAULT_COLOR))
	color_id = c if c in COLORS else DEFAULT_COLOR
	var html := String(cfg.get_value("glow", "custom", DEFAULT_CUSTOM.to_html(false)))
	custom_color = Color.from_string(html, DEFAULT_CUSTOM)
	custom_color.a = 1.0
	brightness = clampi(int(cfg.get_value("glow", "brightness", DEFAULT_BRIGHTNESS)), MIN_BRIGHTNESS, MAX_BRIGHTNESS)
	pulse = bool(cfg.get_value("glow", "pulse", false))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("glow", "enabled", enabled)
	cfg.set_value("glow", "which", which)
	cfg.set_value("glow", "color", color_id)
	cfg.set_value("glow", "custom", custom_color.to_html(false))
	cfg.set_value("glow", "brightness", brightness)
	cfg.set_value("glow", "pulse", pulse)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Glow: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
