extends Node

## Street Ramps: press a key to drop a stunt ramp ahead of you.
##
## Plain Godot, no hood.vehicles and no asset files. A vehicle is any
## VehicleBody3D, or any node in a vehicle/vehicles/car/cars group (the same
## rule as Street Nitro and Street Hop).
##
## Placing a ramp (see place()):
## - The ramp key asks for a ramp; it is placed on the next physics frame (the
##   only time the physics space may be asked about the ground).
## - Where: driving, AHEAD_DRIVE metres in front of the car you drive, facing
##   the way the car points (its +Z, the way VehicleBody3D drives). On foot,
##   AHEAD_FOOT metres in front of you (the local player, or else the camera),
##   facing the way the camera looks. Only the level direction counts: a ramp is
##   never tilted, whatever the slope you look along. Looking straight down, the
##   top of the screen counts as ahead.
## - A ray from RAY_UP above that spot down to RAY_DOWN below it finds the
##   ground (it skips your car, you and your other ramps). The ramp sits there,
##   sunk SINK into the ground so its low edge has no lip. No ground: a warning
##   toast, and no ramp.
## - The ramp (see build_ramp()) is a StaticBody3D with a ConvexPolygonShape3D
##   wedge and a matching mesh with a striped material, both made in code: low
##   edge towards you, rising to its full height at the far end, so you drive up
##   it going forward. Its size (Small/Medium/Large, see SIZES) is read when it
##   is placed; ramps already down keep theirs.
## - You keep at most max_ramps ramps: placing another removes the oldest, and
##   lowering the number in the card removes the oldest at once.
## - The clear key removes all your ramps.
## - The keys are ignored while a text box has focus (chat, a name field).
## Ramps go in the current scene (so a new level takes them away), or beside the
## mod when there is none. Turning the mod off in the card, or removing it,
## removes all of them. The mod changes no node, setting or material of the
## game's.
##
## Which vehicle is yours (see driven_vehicle()), checked ten times a second.
## The game doesn't tell mods, so this follows the same rules as Street Hop:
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
## Gameplay mod: everyone in co-op needs it, as the lobby checks. Ramps exist
## on your game only; other players don't see them.

const SETTINGS_PATH := "user://mod_settings/street_ramps.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]
const RAMP_GROUP := "street_ramps"

## Keys offered in the card: id -> [name, physical keycode]. R is left out on
## purpose (reload), and the two lists share no key.
const PLACE_KEYS := {
	"j": ["J", KEY_J],
	"u": ["U", KEY_U],
	"y": ["Y", KEY_Y],
	"insert": ["Insert", KEY_INSERT],
}
const CLEAR_KEYS := {
	"k": ["K", KEY_K],
	"l": ["L", KEY_L],
	"p": ["P", KEY_P],
	"delete": ["Delete", KEY_DELETE],
}
const DEFAULT_PLACE_KEY := "j"
const DEFAULT_CLEAR_KEY := "k"

## Ramp sizes: id -> [name, width, length, height] in metres.
const SIZES := {
	"small": ["Small", 3.0, 4.0, 1.0],
	"medium": ["Medium", 4.0, 6.0, 1.6],
	"large": ["Large", 5.0, 9.0, 2.6],
}
const DEFAULT_SIZE := "medium"
const DEFAULT_MAX := 3
const MIN_MAX := 1
const MAX_MAX := 10

const AHEAD_FOOT := 3.0        # metres from you to the ramp's low edge, on foot
const AHEAD_DRIVE := 10.0      # ...and from the car you drive
const RAY_UP := 4.0            # the ground ray starts this far above the spot...
const RAY_DOWN := 30.0         # ...and ends this far below it
const SINK := 0.05             # metres the ramp sits into the ground
const STRIPE_COLOR := Color(1.0, 0.78, 0.1)
const BASE_COLOR := Color(0.12, 0.12, 0.13)
const STRIPE_PIXELS := 8       # half a stripe period in the 32 px texture
const UV_PER_METRE := 0.5      # one texture repeat every 2 m

const TICK_SECONDS := 0.1      # which car is yours: checked 10 times a second
const SETTINGS_EVERY := 10     # settings file: re-checked once a second
const FOLLOW_DISTANCE := 15.0
const FOLLOW_SLACK := 0.75
const SEAT_RADIUS := 4.0
const MIN_SPEED := 1.5         # m/s (about 5 km/h)
const ACQUIRE_TICKS := 2

var hood
var mod_id := "street_ramps"
var enabled := true
var place_key := DEFAULT_PLACE_KEY
var clear_key := DEFAULT_CLEAR_KEY
var ramp_size := DEFAULT_SIZE
var max_ramps := DEFAULT_MAX

var ramps: Array = []          # your ramps, oldest first
var placed := 0                # ramps placed so far
var _want_place := false       # the ramp key was pressed: place on the next physics frame
var _material: StandardMaterial3D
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
	_timer.name = "RampTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Ramps ready (%s places, %s clears)" % [place_key_name(place_key), clear_key_name(clear_key)], mod_id)


func _enter_tree() -> void:
	if hood != null:  # back in the tree after being taken out
		_watch_tree()


func _exit_tree() -> void:
	# Turned off or removed: take every ramp away and forget the car.
	_want_place = false
	clear_ramps()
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
	# A press the game never saw through (window in the background): drop it.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_want_place = false


# ---------------------------------------------------------------- the keys

static func place_key_name(id: String) -> String:
	return String(PLACE_KEYS.get(id, PLACE_KEYS[DEFAULT_PLACE_KEY])[0])


static func clear_key_name(id: String) -> String:
	return String(CLEAR_KEYS.get(id, CLEAR_KEYS[DEFAULT_CLEAR_KEY])[0])


static func size_name(id: String) -> String:
	return String(SIZES.get(id, SIZES[DEFAULT_SIZE])[0])


static func _key_matches(event: InputEvent, code: int) -> bool:
	if not event is InputEventKey:
		return false
	var got: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return got == code


## Does this key event belong to the chosen ramp key?
func is_place_key(event: InputEvent) -> bool:
	return _key_matches(event, int(PLACE_KEYS.get(place_key, PLACE_KEYS[DEFAULT_PLACE_KEY])[1]))


## Does this key event belong to the chosen clear key?
func is_clear_key(event: InputEvent) -> bool:
	return _key_matches(event, int(CLEAR_KEYS.get(clear_key, CLEAR_KEYS[DEFAULT_CLEAR_KEY])[1]))


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.is_pressed() or event.is_echo():
		return
	if not enabled or _typing():
		return
	if is_place_key(event):
		_want_place = true
	elif is_clear_key(event):
		_want_place = false
		clear_ramps()


## A text box has the keyboard (chat, a name field): ignore the keys.
func _typing() -> bool:
	var vp := get_viewport()
	var focus: Control = vp.gui_get_focus_owner() if vp != null else null
	return focus is LineEdit or focus is TextEdit


func _physics_process(_delta: float) -> void:
	if _want_place:
		_want_place = false
		place()


# ---------------------------------------------------------------- where

func _camera() -> Camera3D:
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	return cam if cam != null and cam.is_inside_tree() else null


## The level direction a basis looks along (its -Z, or its +Z with `plus_z`).
## Looking straight down, its up axis (the top of the screen) is used; straight
## up, the opposite.
static func level_forward(basis: Basis, plus_z := false) -> Vector3:
	var look: Vector3 = basis.z if plus_z else -basis.z
	var f := Vector3(look.x, 0.0, look.z)
	if f.length() < 0.01:
		f = basis.y if look.y < 0.0 else -basis.y
		f.y = 0.0
	if f.length() < 0.01:
		return Vector3.BACK if plus_z else Vector3.FORWARD
	return f.normalized()


## Where you are and which way is ahead: [anchor node, anchor position, level
## forward, metres to the low edge], or [] when there is nothing to go by.
func placement_origin() -> Array:
	var cam := _camera()
	if is_instance_valid(_current) and _current.is_inside_tree():
		return [_current, _current.global_position, level_forward(_current.global_transform.basis, true), AHEAD_DRIVE]
	var player := _local_player()
	var anchor: Node3D = null
	if player is Node3D:
		anchor = player
	elif cam != null:
		anchor = cam
	if anchor == null:
		return []
	var look: Basis = cam.global_transform.basis if cam != null else anchor.global_transform.basis
	return [anchor, anchor.global_position, level_forward(look), AHEAD_FOOT]


## A level, upright basis whose +Z (the way you drive up the ramp) is `forward`.
static func ramp_basis(forward: Vector3) -> Basis:
	var z := Vector3(forward.x, 0.0, forward.z)
	z = Vector3.BACK if z.length() < 0.001 else z.normalized()
	var x := Vector3.UP.cross(z).normalized()
	return Basis(x, Vector3.UP, z)


## Places a ramp ahead of you now. Returns it, or null when it couldn't.
func place() -> StaticBody3D:
	if not enabled or not is_inside_tree():
		return null
	var origin := placement_origin()
	if origin.is_empty():
		return null
	var anchor: Node3D = origin[0]
	var forward: Vector3 = origin[2]
	var spec: Array = SIZES.get(ramp_size, SIZES[DEFAULT_SIZE])
	var spot: Vector3 = origin[1] + forward * (float(origin[3]) + float(spec[2]) / 2.0)
	var ground = ground_below(anchor, spot)
	if ground == null:
		_toast("No ground there for a ramp.", 2)
		return null
	var ramp := build_ramp(ramp_size)
	_ramp_parent().add_child(ramp)
	ramp.global_transform = Transform3D(ramp_basis(forward), ground - Vector3.UP * SINK)
	ramps.append(ramp)
	placed += 1
	_trim()
	return ramp


## The ground under this spot (a point), or null. Skips your car, you and your
## ramps.
func ground_below(anchor: Node3D, spot: Vector3):
	var world := anchor.get_world_3d()
	if world == null:
		return null
	var space := world.direct_space_state
	if space == null:
		return null
	var query := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * RAY_UP, spot - Vector3.UP * RAY_DOWN)
	var skip: Array[RID] = []
	for n in [_current, _local_player(), anchor]:
		if is_instance_valid(n) and n is CollisionObject3D:
			skip.append(n.get_rid())
	for r in _live_ramps():
		skip.append(r.get_rid())
	query.exclude = skip
	var hit := space.intersect_ray(query)
	return null if hit.is_empty() else hit.position


func _ramp_parent() -> Node:
	var scene := get_tree().current_scene
	if scene != null and scene.is_inside_tree():
		return scene
	return get_parent() if get_parent() != null else self


func _toast(text: String, kind: int) -> void:
	if hood == null:
		return
	var ui = hood.get("ui")
	if ui != null and ui.has_method("toast"):
		ui.toast(text, kind)


# ---------------------------------------------------------------- your ramps

func _live_ramps() -> Array:
	ramps = ramps.filter(func(r): return is_instance_valid(r) and not r.is_queued_for_deletion())
	return ramps


## Keeps only the newest max_ramps ramps.
func _trim() -> void:
	_live_ramps()
	while ramps.size() > clampi(max_ramps, MIN_MAX, MAX_MAX):
		_drop(ramps.pop_front())


## Removes all your ramps.
func clear_ramps() -> void:
	for r in _live_ramps():
		_drop(r)
	ramps.clear()


## Takes one ramp out of the world at once (no collisions, not shown) and frees
## it at the end of the frame, which is safe from any callback.
func _drop(r) -> void:
	if not is_instance_valid(r):
		return
	r.collision_layer = 0
	r.collision_mask = 0
	r.visible = false
	r.queue_free()


# ---------------------------------------------------------------- the ramp

## The six corners of a wedge of this size, centred on its footprint, bottom at
## y = 0: low edge at -Z, rising to `height` at +Z.
static func wedge_points(size_id: String) -> PackedVector3Array:
	var spec: Array = SIZES.get(size_id, SIZES[DEFAULT_SIZE])
	var w := float(spec[1]) / 2.0
	var l := float(spec[2]) / 2.0
	var h := float(spec[3])
	return PackedVector3Array([
		Vector3(-w, 0, -l), Vector3(w, 0, -l),     # 0, 1: low edge
		Vector3(-w, 0, l), Vector3(w, 0, l),       # 2, 3: far bottom
		Vector3(-w, h, l), Vector3(w, h, l),       # 4, 5: top of the far end
	])


## A ramp of this size: a StaticBody3D with a convex wedge shape and a mesh to
## match, not yet in the tree.
func build_ramp(size_id: String) -> StaticBody3D:
	var p := wedge_points(size_id)
	var body := StaticBody3D.new()
	body.name = "StreetRamp"
	body.add_to_group(RAMP_GROUP)
	body.set_meta("street_ramps_size", size_id if SIZES.has(size_id) else DEFAULT_SIZE)
	var shape := ConvexPolygonShape3D.new()
	shape.points = p
	var col := CollisionShape3D.new()
	col.name = "Shape"
	col.shape = shape
	body.add_child(col)
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	mesh.mesh = wedge_mesh(p)
	mesh.material_override = ramp_material()
	body.add_child(mesh)
	return body


## The wedge as triangles with outward normals and UVs in metres.
static func wedge_mesh(p: PackedVector3Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var centre := Vector3.ZERO
	for v in p:
		centre += v
	centre /= p.size()
	var faces := [
		[0, 1, 3, 2],   # bottom
		[0, 1, 5, 4],   # slope
		[2, 3, 5, 4],   # far end
		[0, 2, 4],      # left side
		[1, 3, 5],      # right side
	]
	for f in faces:
		var pts: Array = []
		for i in f:
			pts.append(p[i])
		var n: Vector3 = (pts[1] - pts[0]).cross(pts[2] - pts[0]).normalized()
		if n.dot(pts[0] - centre) < 0.0:
			n = -n
		for t in range(1, pts.size() - 1):
			_tri(st, pts[0], pts[t], pts[t + 1], n)
	return st.commit()


## One triangle, wound clockwise seen from outside (Godot's front face).
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var swap := b
		b = c
		c = swap
	for v in [a, b, c]:
		st.set_normal(n)
		st.set_uv(_uv(v, n))
		st.add_vertex(v)


## Texture coordinates in metres, on the plane the face mostly lies in, so the
## stripes keep their size on every ramp.
static func _uv(v: Vector3, n: Vector3) -> Vector2:
	var a := n.abs()
	if a.x >= a.y and a.x >= a.z:
		return Vector2(v.z, v.y) * UV_PER_METRE
	if a.z >= a.y:
		return Vector2(v.x, v.y) * UV_PER_METRE
	return Vector2(v.x, v.z) * UV_PER_METRE


## Diagonal hazard stripes drawn in code, shared by all your ramps.
func ramp_material() -> StandardMaterial3D:
	if _material != null:
		return _material
	var size := STRIPE_PIXELS * 4
	var img := Image.create(size, size, true, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var band := int(floor(float(x + y) / STRIPE_PIXELS)) % 2
			img.set_pixel(x, y, STRIPE_COLOR if band == 0 else BASE_COLOR)
	img.generate_mipmaps()
	_material = StandardMaterial3D.new()
	_material.albedo_texture = ImageTexture.create_from_image(img)
	_material.roughness = 0.8
	_material.texture_repeat = true
	return _material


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
	if not is_inside_tree():
		return null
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
	var camera := _camera()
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
		return true  # keep it while stopped, so you can line up a jump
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
		_want_place = false
		clear_ramps()
	else:
		_trim()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Stunt ramps on"
	on.button_pressed = enabled
	box.add_child(on)
	var place_ids: Array = PLACE_KEYS.keys()
	var place_pick := _pick_row(box, "Ramp key (places a ramp ahead of you)", place_ids.map(place_key_name), place_ids.find(place_key))
	var clear_ids: Array = CLEAR_KEYS.keys()
	var clear_pick := _pick_row(box, "Clear key (removes all your ramps)", clear_ids.map(clear_key_name), clear_ids.find(clear_key))
	var size_ids: Array = SIZES.keys()
	var size_pick := _pick_row(box, "Ramp size (for the next ramp)", size_ids.map(size_name), size_ids.find(ramp_size))
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Ramps to keep"
	var slider := HSlider.new()
	slider.min_value = MIN_MAX
	slider.max_value = MAX_MAX
	slider.step = 1
	slider.value = max_ramps
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = str(max_ramps)
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var note := Label.new()
	note.text = "In co-op, everyone needs this mod, like the host. Other players don't see your ramps."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	place_pick.item_selected.connect(func(i: int) -> void:
		place_key = place_ids[clampi(i, 0, place_ids.size() - 1)]
		_want_place = false
		_changed())
	clear_pick.item_selected.connect(func(i: int) -> void:
		clear_key = clear_ids[clampi(i, 0, clear_ids.size() - 1)]
		_changed())
	size_pick.item_selected.connect(func(i: int) -> void:
		ramp_size = size_ids[clampi(i, 0, size_ids.size() - 1)]
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		max_ramps = clampi(int(value), MIN_MAX, MAX_MAX)
		shown.text = str(max_ramps)
		_changed())


func _pick_row(box, text: String, names: Array, selected: int) -> OptionButton:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = text
	var pick := OptionButton.new()
	for i in names.size():
		pick.add_item(names[i], i)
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
	enabled = bool(cfg.get_value("ramps", "enabled", true))
	var k := String(cfg.get_value("ramps", "place_key", DEFAULT_PLACE_KEY))
	place_key = k if PLACE_KEYS.has(k) else DEFAULT_PLACE_KEY
	k = String(cfg.get_value("ramps", "clear_key", DEFAULT_CLEAR_KEY))
	clear_key = k if CLEAR_KEYS.has(k) else DEFAULT_CLEAR_KEY
	k = String(cfg.get_value("ramps", "size", DEFAULT_SIZE))
	ramp_size = k if SIZES.has(k) else DEFAULT_SIZE
	max_ramps = clampi(int(cfg.get_value("ramps", "max_ramps", DEFAULT_MAX)), MIN_MAX, MAX_MAX)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("ramps", "enabled", enabled)
	cfg.set_value("ramps", "place_key", place_key)
	cfg.set_value("ramps", "clear_key", clear_key)
	cfg.set_value("ramps", "size", ramp_size)
	cfg.set_value("ramps", "max_ramps", max_ramps)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Ramps: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
