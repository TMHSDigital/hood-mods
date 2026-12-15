extends Node

## Street Trails: glowing light trails behind cars, on this PC's screen only.
##
## Plain Godot, no game assets. Each trailed car gets one MeshInstance3D of our
## own (named StreetTrails, marked with the TRAIL meta) holding an ImmediateMesh
## that is rebuilt every frame: two ribbons, one from each rear corner of the
## car, drawn in world space with an unshaded, additive, vertex-coloured
## material. The mesh is an internal child of the car's Viewport, not of the
## car, so it lives in the same 3D world as the car but nothing under the car
## changes (other mods that measure a car, such as Street Glow, never see it).
## Nothing of the game's is changed: no properties, no materials. Our meshes are
## taken away when the trails are switched off, when the mod is turned off (it
## leaves the tree) and when it is freed.
##
## A trail point is added only while the car moves faster than MIN_SPEED, at
## most one every interval() seconds; each point fades out over the trail
## length and is dropped after it. The ribbons come from the corners at the
## trailing end of the car (the end opposite to where it is moving), a little
## in from the sides, at tail-light height. A jump faster than JUMP_SPEED (a
## teleport or respawn) starts a new piece of trail instead of drawing a line.
## The ribbons turn to face the active camera so they never look edge-on.
##
## A vehicle is any VehicleBody3D, or any node in a vehicle/vehicles/car/cars
## group (the same rule as Street Glow). "Only my car" uses the same rules as
## Street Glow to work out which car you drive (see my_vehicle()).
##
## Cheap by design: at most MAX_TRAILS cars (the ones nearest the camera) and
## POINTS_PER_CAR points each (MAX_POINTS in all), no shadows, one draw call
## per car, nothing runs every frame while no car has a trail, and the car
## checks run four times a second (once a second for every car).
## Client mod: only your own screen changes.

const SETTINGS_PATH := "user://mod_settings/street_trails.cfg"
const TRAIL_NAME := "StreetTrails"
const TRAIL_META := "street_trails"  # set on every node this mod adds
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_GROUPS := ["local_player", "player"]
const TICK_SECONDS := 0.25
const FULL_EVERY := 4              # full check (settings file, every car) once a second
const MAX_TRAILS := 8              # cars with a trail at once
const POINTS_PER_CAR := 120
const MAX_POINTS := 960            # MAX_TRAILS * POINTS_PER_CAR
const MIN_SPEED := 2.5             # metres a second (9 km/h): slower adds no points
const JUMP_SPEED := 150.0          # metres a second: faster is a teleport, not driving
const MIN_INTERVAL := 1.0 / 30.0   # seconds between points, at most 30 a second
const RAINBOW_SECONDS := 4.0       # the rainbow goes once round the colours in this time
const CORNER_INSET := 0.15         # metres in from the car's sides
const LIGHT_HEIGHT := 0.45         # share of the car's height where the tail lights are
const FOLLOW_DISTANCE := 15.0      # metres from the camera to a followed vehicle
const FOLLOW_SLACK := 1.0          # metres the camera distance may change per check
const SEAT_RADIUS := 4.0           # metres from the vehicle's origin to its seats
const MIN_STEP := 0.35             # metres moved per check (about 5 km/h)
const ACQUIRE_TICKS := 2
## A car-sized box (local space, metres) for vehicles we can't measure.
const DEFAULT_BOUNDS := AABB(Vector3(-0.9, 0.0, -2.2), Vector3(1.8, 1.4, 4.4))
const WHICH := ["mine", "all"]
const WHICH_NAMES := ["Only the car I'm driving", "Every car"]
const COLORS := ["red", "cyan", "magenta", "lime", "gold", "rainbow"]
const COLOR_NAMES := ["Red", "Cyan", "Magenta", "Lime", "Gold", "Rainbow"]
const COLOR_VALUES := {
	"red": Color(1.0, 0.07, 0.04),
	"cyan": Color(0.0, 0.85, 1.0),
	"magenta": Color(1.0, 0.1, 0.85),
	"lime": Color(0.55, 1.0, 0.1),
	"gold": Color(1.0, 0.72, 0.12),
}
const DEFAULT_WHICH := "mine"
const DEFAULT_COLOR := "red"
const DEFAULT_LENGTH := 2.0        # seconds
const MIN_LENGTH := 0.5
const MAX_LENGTH := 6.0
const LENGTH_STEP := 0.5
const DEFAULT_WIDTH := 12          # centimetres
const MIN_WIDTH := 4
const MAX_WIDTH := 40
const WIDTH_STEP := 2

var hood
var mod_id := "street_trails"
var enabled := true
var which := DEFAULT_WHICH
var color_id := DEFAULT_COLOR
var length := DEFAULT_LENGTH
var width := DEFAULT_WIDTH

## vehicle instance id -> trail: {car, mesh (WeakRefs), box, rear, points,
## last_pos, last_time, moving, gap_next, vertices}. A point is [time, left,
## right, gap]: gap means "don't join this point to the one before".
var _trails := {}
var _bodies := {}           # instance id -> VehicleBody3D seen entering the tree
var _player: Node           # the local player, from hood.player_ready
var _mine: Node3D           # the vehicle you drive, or null
var _last := {}             # vehicle instance id -> [camera distance, position, camera offset]
var _moving := {}           # vehicle instance id -> checks in a row it moved with the camera
var _ticks := 0
var _sync_queued := false
var _settings_seen := ""    # the settings file's text when last read or written
var _material: StandardMaterial3D
var _leaving := false       # inside _exit_tree


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	_connect_tree()
	_scan_bodies()
	var timer := Timer.new()
	timer.name = "TrailTick"
	timer.wait_time = TICK_SECONDS
	timer.timeout.connect(_tick)
	add_child(timer)
	timer.start()
	set_process(false)
	_queue_sync()
	if hood != null:
		hood.log_info("Street Trails ready (%s, %s, %.1f s)" % [which, color_id, length], mod_id)


func _enter_tree() -> void:
	# Back in the tree after being taken out: trail again.
	if hood != null:
		_connect_tree()
		_scan_bodies()
		_queue_sync()


func _exit_tree() -> void:
	_leaving = true
	remove_all()
	_leaving = false
	var tree := get_tree()
	if tree != null and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)


func _connect_tree() -> void:
	if not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)


## Note every VehicleBody3D in the tree now (later ones are noted as they enter).
func _scan_bodies() -> void:
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		_note_body(n)
		stack.append_array(n.get_children())


func _on_player_ready(player) -> void:
	if player is Node:
		_player = player


func _on_node_added(node: Node) -> void:
	if _note_body(node) and which == "all":
		_queue_sync()  # a new car: give it a trail without waiting for the next check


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
	# To become yours the camera must travel with it.
	var moved: float = v.global_position.distance_to(last[1])
	if moved >= MIN_STEP and offset.distance_to(last[2]) <= 0.5 * moved + 0.05:
		_moving[id] = int(_moving.get(id, 0)) + 1
	else:
		_moving.erase(id)
	return int(_moving.get(id, 0)) >= ACQUIRE_TICKS


# --- Which cars have a trail ----------------------------------------------------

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


## The vehicles that should have a trail now.
func wanted() -> Array:
	if not enabled or not is_inside_tree():
		return []
	if which == "mine":
		return [_mine] if is_instance_valid(_mine) and _mine.is_inside_tree() else []
	var cars := _vehicles()
	if cars.size() > MAX_TRAILS:
		var cam := _camera()
		if cam != null:
			var at := cam.global_position
			cars.sort_custom(func(a, b): return a.global_position.distance_squared_to(at) < b.global_position.distance_squared_to(at))
		cars.resize(MAX_TRAILS)
	return cars


## Bring the trails in line with the settings: start the missing ones and take
## away the ones no longer wanted.
func sync() -> void:
	if not is_inside_tree():
		return
	var want := {}
	for v in wanted():
		want[v.get_instance_id()] = v
	for id in _trails.keys():
		var t: Dictionary = _trails[id]
		var mesh = t.mesh.get_ref()
		if mesh == null or not want.has(id) or t.car.get_ref() != want[id]:
			_remove_node(mesh)
			_trails.erase(id)
	for id in want:
		if not _trails.has(id):
			_trails[id] = _new_trail(want[id])
	set_process(not _trails.is_empty())


func _new_trail(v: Node3D) -> Dictionary:
	var mesh := MeshInstance3D.new()
	mesh.name = TRAIL_NAME
	mesh.set_meta(TRAIL_META, true)
	mesh.mesh = ImmediateMesh.new()
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# The trail is drawn in world space: hang it on the car's viewport (same 3D
	# world, identity transform), never under the car itself.
	var host: Node = v.get_viewport()
	host.add_child(mesh, true, Node.INTERNAL_MODE_BACK)  # StreetTrails, StreetTrails2, ...
	return {
		"car": weakref(v), "mesh": weakref(mesh), "box": measure(v), "rear": -1,
		"points": [], "last_pos": v.global_position, "last_time": -1.0,
		"moving": false, "gap_next": false, "vertices": 0,
	}


func _remove_node(n) -> void:
	if n == null or not is_instance_valid(n):
		return
	var parent: Node = n.get_parent()
	# While we leave the tree our own parent is busy and can't remove children:
	# hide the mesh at once and let queue_free take it away at the end of the frame.
	if parent != null and not (_leaving and parent == get_parent()):
		parent.remove_child(n)
	elif n is Node3D:
		n.visible = false
	n.queue_free()


## Take away every trail this mod added.
func remove_all() -> void:
	for id in _trails:
		_remove_node(_trails[id].mesh.get_ref())
	_trails.clear()
	# Belt and braces: anything else with our mark on a viewport we know.
	if is_inside_tree():
		var hosts := {get_tree().root: true}
		for v in _vehicles():
			hosts[v.get_viewport()] = true
		for h in hosts:
			for c in h.get_children(true):
				if c.has_meta(TRAIL_META):
					_remove_node(c)
	set_process(false)


# --- Drawing --------------------------------------------------------------------

func now() -> float:
	return Time.get_ticks_usec() / 1000000.0


func _process(_delta: float) -> void:
	if not enabled or _trails.is_empty():
		set_process(false)
		return
	step(now())


## Seconds between trail points for the current length: as often as 30 a
## second, but never more than POINTS_PER_CAR points over the whole trail.
func interval() -> float:
	return maxf(MIN_INTERVAL, length / POINTS_PER_CAR)


## How bright a point is (0 to 1) at an age in seconds, for a trail length.
static func fade(age: float, seconds: float) -> float:
	if seconds <= 0.0:
		return 0.0
	var f := clampf(1.0 - age / seconds, 0.0, 1.0)
	return f * f


## A preset's colour; for Rainbow it depends on when the point was laid down.
static func trail_color(id: String, born: float) -> Color:
	if id == "rainbow":
		return Color.from_hsv(fposmod(born / RAINBOW_SECONDS, 1.0), 0.85, 1.0)
	return COLOR_VALUES.get(id, COLOR_VALUES[DEFAULT_COLOR])


## The two rear corners (left, right) in the car's own space, from the box
## around the car. rear > 0: the back is the +Z end; otherwise the -Z end.
static func rear_corners(box: AABB, rear: int) -> Array:
	var inset := minf(CORNER_INSET, box.size.x * 0.25)
	var y := box.position.y + clampf(box.size.y * LIGHT_HEIGHT, 0.3, 1.2)
	var z := box.end.z if rear > 0 else box.position.z
	return [Vector3(box.position.x + inset, y, z), Vector3(box.end.x - inset, y, z)]


## Advance every trail to a time in seconds: add a point where a car moves fast
## enough, drop old points, and redraw.
func step(t: float) -> void:
	if not enabled or not is_inside_tree():
		return
	var cam := _camera()
	for id in _trails.keys():
		var trail: Dictionary = _trails[id]
		var car = trail.car.get_ref()
		var mesh = trail.mesh.get_ref()
		if car == null or mesh == null or not car.is_inside_tree():
			_remove_node(mesh)
			_trails.erase(id)
			continue
		_sample(trail, car, t)
		_expire(trail, t)
		_draw(trail, car, mesh, t, cam)


func _corners_now(trail: Dictionary, car: Node3D) -> Array:
	var c := rear_corners(trail.box, trail.rear)
	var xf := car.global_transform
	return [xf * c[0], xf * c[1]]


func _sample(trail: Dictionary, car: Node3D, t: float) -> void:
	var pos := car.global_position
	var last_time: float = trail.last_time
	if last_time < 0.0:
		trail.last_pos = pos
		trail.last_time = t
		return
	var dt := t - last_time
	if dt <= 0.0:
		return
	var delta: Vector3 = pos - trail.last_pos
	var speed := delta.length() / dt
	trail.last_pos = pos
	trail.last_time = t
	var points: Array = trail.points
	if speed > JUMP_SPEED:
		trail.moving = false
		trail.gap_next = true  # a teleport: the next point starts a new piece
		return
	trail.moving = speed >= MIN_SPEED
	if not trail.moving:
		return
	# The back is the end the car moves away from.
	var local_v: Vector3 = car.global_transform.basis.inverse() * delta
	var rear: int = -1 if local_v.z > 0.0 else 1
	if absf(local_v.z) > 0.3 * local_v.length() and rear != trail.rear:
		trail.rear = rear
		trail.gap_next = true  # the trail now comes from the other end
	if trail.gap_next:
		trail.moving = false  # no live end joining the old piece to the new corners
	# (a millisecond of slack so frame timing jitter doesn't skip a point)
	if not points.is_empty() and t - float(points[-1][0]) < interval() - 0.001:
		return
	var c := _corners_now(trail, car)
	points.append([t, c[0], c[1], trail.gap_next])
	trail.gap_next = false
	trail.moving = true
	while points.size() > POINTS_PER_CAR:
		points.pop_front()


func _expire(trail: Dictionary, t: float) -> void:
	var points: Array = trail.points
	while not points.is_empty() and t - float(points[0][0]) > length:
		points.pop_front()


## The trail's pieces: runs of points to be joined, each at least two long.
## While the car moves, its corners right now end the last piece.
func _pieces(trail: Dictionary, car: Node3D, t: float) -> Array:
	var points: Array = trail.points
	var pieces := []
	var run := []
	for p in points:
		if p[3] and not run.is_empty():
			pieces.append(run)
			run = []
		run.append(p)
	if trail.moving and not run.is_empty():
		var c := _corners_now(trail, car)
		run.append([t, c[0], c[1], false])
	if not run.is_empty():
		pieces.append(run)
	return pieces.filter(func(r): return r.size() >= 2)


func _draw(trail: Dictionary, car: Node3D, mesh: MeshInstance3D, t: float, cam: Camera3D) -> void:
	var im: ImmediateMesh = mesh.mesh
	im.clear_surfaces()
	var arrays := ribbons(trail, car, t, cam)
	var verts: PackedVector3Array = arrays[0]
	var colors: PackedColorArray = arrays[1]
	trail.vertices = verts.size()
	if verts.size() < 4:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, _trail_material())
	for i in verts.size():
		im.surface_set_color(colors[i])
		im.surface_add_vertex(verts[i])
	im.surface_end()


## One triangle strip for a trail, in world space: [vertices, colours]. Each
## piece gives two ribbons (left and right corner), a pair of vertices per
## point, turned to face the camera; strips are joined by degenerate triangles.
func ribbons(trail: Dictionary, car: Node3D, t: float, cam: Camera3D) -> Array:
	var half := width / 200.0  # centimetres to metres, halved
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	for piece in _pieces(trail, car, t):
		for side in 2:
			var n: int = piece.size()
			var strip_start := verts.size()
			for i in n:
				var p: Vector3 = piece[i][1 + side]
				var along: Vector3 = piece[mini(i + 1, n - 1)][1 + side] - piece[maxi(i - 1, 0)][1 + side]
				var facing := (p - cam.global_position) if cam != null else Vector3.UP
				var across := along.cross(facing)
				if across.length_squared() < 0.000001:
					across = along.cross(Vector3.UP)
				if across.length_squared() < 0.000001:
					across = Vector3.RIGHT
				across = across.normalized() * half
				var born: float = piece[i][0]
				var f := fade(t - born, length)
				var col := trail_color(color_id, born)
				var vc := Color(col.r * f, col.g * f, col.b * f, f)
				if strip_start > 0 and i == 0:
					# Join to the strip before with two degenerate triangles.
					verts.append(verts[strip_start - 1])
					colors.append(colors[strip_start - 1])
					verts.append(p - across)
					colors.append(vc)
				verts.append(p - across)
				colors.append(vc)
				verts.append(p + across)
				colors.append(vc)
	return [verts, colors]


func _trail_material() -> StandardMaterial3D:
	if _material == null:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		m.vertex_color_use_as_albedo = true
		m.disable_receive_shadows = true
		m.disable_fog = true
		_material = m
	return _material


## The box around a vehicle's meshes and wheels, in its own space.
static func measure(v: Node3D) -> AABB:
	if not v.is_inside_tree():
		return DEFAULT_BOUNDS
	var to_local := v.global_transform.affine_inverse()
	var box := AABB()
	var any := false
	for g in v.find_children("*", "GeometryInstance3D", true, false):
		if g.has_meta(TRAIL_META) or not g.is_visible_in_tree():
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


# --- Settings -------------------------------------------------------------------

func _reload_if_changed() -> void:
	var text := FileAccess.get_file_as_string(SETTINGS_PATH) if FileAccess.file_exists(SETTINGS_PATH) else ""
	if text != _settings_seen:
		_load_settings()
		_settings_seen = text
		_applied()


## Settings changed: switch off, or bring the trails in line. Colour, length
## and width are read at every redraw, so they apply on the next frame.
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
	on.text = "Light trails on"
	on.button_pressed = enabled
	box.add_child(on)
	var which_pick := _choice(box, "Cars", WHICH_NAMES, WHICH.find(which))
	var color_pick := _choice(box, "Colour", COLOR_NAMES, COLORS.find(color_id))
	var length_row := _slider(box, "Length", MIN_LENGTH, MAX_LENGTH, LENGTH_STEP, length, "%.1f s" % length)
	var width_row := _slider(box, "Width", MIN_WIDTH, MAX_WIDTH, WIDTH_STEP, width, "%d cm" % width)
	var note := Label.new()
	note.text = "Only your screen changes: other players don't see your trails."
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
	length_row[0].value_changed.connect(func(value: float) -> void:
		length = clampf(snappedf(value, LENGTH_STEP), MIN_LENGTH, MAX_LENGTH)
		length_row[1].text = "%.1f s" % length
		_changed())
	width_row[0].value_changed.connect(func(value: float) -> void:
		width = clampi(int(value), MIN_WIDTH, MAX_WIDTH)
		width_row[1].text = "%d cm" % width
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


## A labelled slider with its value shown after it: [HSlider, value Label].
func _slider(box, title: String, lo: float, hi: float, step_by: float, value: float, text: String) -> Array:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	var slider := HSlider.new()
	slider.name = title
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step_by
	slider.value = value
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = text
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	return [slider, shown]


func _changed() -> void:
	_save_settings()
	_applied()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("trails", "enabled", true))
	var w := String(cfg.get_value("trails", "which", DEFAULT_WHICH))
	which = w if w in WHICH else DEFAULT_WHICH
	var c := String(cfg.get_value("trails", "color", DEFAULT_COLOR))
	color_id = c if c in COLORS else DEFAULT_COLOR
	var l = cfg.get_value("trails", "length", DEFAULT_LENGTH)
	length = clampf(float(l), MIN_LENGTH, MAX_LENGTH) if (l is float or l is int) else DEFAULT_LENGTH
	var wd = cfg.get_value("trails", "width", DEFAULT_WIDTH)
	width = clampi(int(wd), MIN_WIDTH, MAX_WIDTH) if (wd is float or wd is int) else DEFAULT_WIDTH


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("trails", "enabled", enabled)
	cfg.set_value("trails", "which", which)
	cfg.set_value("trails", "color", color_id)
	cfg.set_value("trails", "length", length)
	cfg.set_value("trails", "width", width)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Trails: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
