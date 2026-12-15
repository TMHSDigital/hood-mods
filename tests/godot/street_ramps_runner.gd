extends SceneTree
# Headless tests for street_ramps/main.gd with a fake `hood` API. Builds the
# ramp and checks its shape, mesh and material; then turns physics on, lays a
# flat ground box, and places ramps from a camera, a player and a car the
# player drives, checking where they land and that they really collide. Feeds
# key events to the mod and calls its update (_tick) directly. Run by
# tests/test_street_ramps.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_ramps.cfg"
const GROUND_TOP := 2.0


class UI:
	var toasts := []
	func toast(text, kind):
		toasts.append([text, kind])


class Hood:
	signal player_ready(p)
	var ui := UI.new()
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


# A car with a "the player is driving" flag.
class FlagCar extends VehicleBody3D:
	var is_player_driving := true


var failures := 0
var mod_script: Script
var _nodes := []


func _initialize() -> void:
	mod_script = load("res://main.gd")
	PhysicsServer3D.set_active(false)
	_run()


func check(name: String, ok: bool, why := "") -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func write_settings(text: String) -> void:
	DirAccess.remove_absolute(SETTINGS)
	if text != "":
		DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
		var f := FileAccess.open(SETTINGS, FileAccess.WRITE)
		f.store_string(text)
		f.close()


func start_mod(hood = null) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_ramps"})
	mod.get_node("RampTick").stop()  # the runner calls _tick itself
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


func camera(at: Vector3, rot := Vector3.ZERO) -> Camera3D:
	var c := Camera3D.new()
	add(c)
	c.global_position = at
	c.rotation = rot
	c.current = true
	return c


## A flat ground box, 200 m wide, its top at GROUND_TOP.
func ground() -> StaticBody3D:
	var g := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 2, 200)
	col.shape = box
	g.add_child(col)
	add(g)
	g.global_position = Vector3(0, GROUND_TOP - 1.0, 0)
	return g


func key(code: Key, pressed := true, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	e.echo = echo
	return e


## Press the ramp key and let a physics frame place it.
func place_now(mod: Node, code := KEY_J) -> void:
	mod._input(key(code))
	await physics_frame
	await physics_frame


func vapprox(a: Vector3, b: Vector3, eps := 0.02) -> bool:
	return a.distance_to(b) <= eps


## Height of whatever a ray straight down at (x, z) hits, or -INF.
func ray_height(x: float, z: float) -> float:
	var space := root.world_3d.direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 20, z), Vector3(x, -20, z)))
	return -INF if hit.is_empty() else float(hit.position.y)


## Same colour once stored in 8 bits per channel.
func near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.005 and absf(a.g - b.g) < 0.005 and absf(a.b - b.b) < 0.005


func gone(r) -> bool:
	return not is_instance_valid(r) or r.is_queued_for_deletion()


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	for n in root.get_children():
		if n.is_in_group("street_ramps"):
			n.free()
	await process_frame


func _run() -> void:
	await process_frame
	write_settings("")
	await _start()
	await _keys()
	await _shape()
	await _facing()
	await _placing()
	await _driving()
	await _limits()
	await _disabled_and_exit()
	await _settings()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _start() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("start is logged with both keys", hood.logs.has("Street Ramps ready (J places, K clears)"), str(hood.logs))
	var t = mod.get_node_or_null("RampTick")
	check("which car is yours is checked ten times a second", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("no ramps at the start", mod.ramps.is_empty() and mod.placed == 0)
	check("the mod adds no HUD or other nodes besides its timer", mod.get_child_count() == 1)
	await cleanup()


func _keys() -> void:
	var mod := start_mod()
	mod.set_physics_process(false)
	check("J places and K clears by default", mod.is_place_key(key(KEY_J)) and mod.is_clear_key(key(KEY_K))
		and not mod.is_place_key(key(KEY_K)) and not mod.is_clear_key(key(KEY_J)))
	var codes := []
	for s in mod.PLACE_KEYS.values() + mod.CLEAR_KEYS.values():
		codes.append(s[1])
	check("R (reload) is not offered", not codes.has(KEY_R))
	var unique := {}
	for c in codes:
		unique[c] = true
	check("the ramp and clear key lists share no key", unique.size() == codes.size())
	check("other input is not a ramp key", not mod.is_place_key(key(KEY_W))
		and not mod.is_place_key(InputEventMouseButton.new()))
	mod._input(key(KEY_J))
	check("pressing J asks for a ramp", mod._want_place)
	mod._want_place = false
	mod._input(key(KEY_J, false))
	check("letting go asks for nothing", not mod._want_place)
	mod._input(key(KEY_J, true, true))
	check("key repeats are ignored", not mod._want_place)
	var field := LineEdit.new()
	add(field)
	field.grab_focus()
	mod._input(key(KEY_J))
	check("while typing in a text box the key does nothing", not mod._want_place, str(root.gui_get_focus_owner()))
	field.release_focus()
	mod._input(key(KEY_J))
	mod._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check("the game losing focus drops a waiting ramp", not mod._want_place)
	mod.place_key = "insert"
	mod.clear_key = "delete"
	check("other keys from the lists work", mod.is_place_key(key(KEY_INSERT)) and mod.is_clear_key(key(KEY_DELETE))
		and not mod.is_place_key(key(KEY_J)))
	mod.place_key = "u"
	var by_keycode := InputEventKey.new()
	by_keycode.keycode = KEY_U
	by_keycode.pressed = true
	check("an event with only a keycode is matched", mod.is_place_key(by_keycode))
	mod.place_key = "j"
	mod.set_process_input(true)
	Input.parse_input_event(key(KEY_J))
	Input.flush_buffered_events()
	await process_frame
	check("a real key press through Godot's input asks for a ramp", mod._want_place)
	Input.parse_input_event(key(KEY_J, false))
	Input.flush_buffered_events()
	await cleanup()


func _shape() -> void:
	var mod := start_mod()
	for id in mod.SIZES.keys():
		var spec: Array = mod.SIZES[id]
		var w: float = spec[1]
		var l: float = spec[2]
		var h: float = spec[3]
		var r: StaticBody3D = mod.build_ramp(id)
		add(r)
		var cols := r.find_children("*", "CollisionShape3D", false, false)
		var meshes := r.find_children("*", "MeshInstance3D", false, false)
		check("%s: a StaticBody3D with one collision shape and one mesh" % id,
			cols.size() == 1 and meshes.size() == 1 and r.is_in_group("street_ramps"))
		if cols.size() != 1 or meshes.size() != 1:
			continue
		var shape = cols[0].shape
		var pts: PackedVector3Array = shape.points if shape is ConvexPolygonShape3D else PackedVector3Array()
		var want := PackedVector3Array([Vector3(-w / 2, 0, -l / 2), Vector3(w / 2, 0, -l / 2),
			Vector3(-w / 2, 0, l / 2), Vector3(w / 2, 0, l / 2), Vector3(-w / 2, h, l / 2), Vector3(w / 2, h, l / 2)])
		check("%s: the collision shape is a %.0f x %.0f m wedge rising to %.1f m at +Z" % [id, w, l, h],
			shape is ConvexPolygonShape3D and pts == want, str(pts))
		var mesh: ArrayMesh = meshes[0].mesh
		var aabb := mesh.get_aabb()
		check("%s: the mesh matches the shape" % id, vapprox(aabb.position, Vector3(-w / 2, 0, -l / 2), 0.001)
			and vapprox(aabb.size, Vector3(w, h, l), 0.001), str(aabb))
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var centre := Vector3(0, h / 3.0, l / 6.0)
		var outward := true
		var wound := true
		for i in range(0, verts.size(), 3):
			var a := verts[i]
			var mid := (a + verts[i + 1] + verts[i + 2]) / 3.0
			if normals[i].dot(mid - centre) <= 0.0:
				outward = false
			# Godot's front faces are wound clockwise seen from outside.
			if (verts[i + 1] - a).cross(verts[i + 2] - a).dot(normals[i]) >= 0.0:
				wound = false
		check("%s: 8 triangles (bottom, slope, far end, two sides) with UVs" % id,
			verts.size() == 24 and normals.size() == 24 and uvs.size() == 24, str(verts.size()))
		check("%s: every face points outward and is wound as a front face" % id, outward and wound)
	var a: StandardMaterial3D = mod.ramp_material()
	check("the material is shared by all ramps", a == mod.ramp_material())
	var img: Image = a.albedo_texture.get_image() if a.albedo_texture != null else null
	var colours := {}
	var stripe := 0
	var base := 0
	if img != null:
		for y in img.get_height():
			for x in img.get_width():
				var px := img.get_pixel(x, y)
				colours[px.to_html()] = true
				if near(px, mod.STRIPE_COLOR):
					stripe += 1
				elif near(px, mod.BASE_COLOR):
					base += 1
	check("the material has a striped texture drawn in code (two colours, half each)", img != null
		and colours.size() == 2 and stripe == base and stripe > 0, str(colours.keys()))
	var odd: StaticBody3D = mod.build_ramp("huge")
	check("an unknown size builds the default (Medium) ramp",
		mod.wedge_points("huge") == mod.wedge_points("medium") and odd.get_meta("street_ramps_size") == "medium")
	odd.free()
	await cleanup()


func _facing() -> void:
	var mod := start_mod()
	var b: Basis = mod.ramp_basis(Vector3(1, 0, 0))
	check("a ramp facing +X has +Z along +X, stands upright and isn't mirrored",
		vapprox(b.z, Vector3(1, 0, 0), 0.001) and vapprox(b.y, Vector3.UP, 0.001) and is_equal_approx(b.determinant(), 1.0))
	b = mod.ramp_basis(Vector3(0.3, -5, 0.4))
	check("a ramp is never tilted", vapprox(b.y, Vector3.UP, 0.001) and vapprox(b.z, Vector3(0.6, 0, 0.8), 0.001), str(b))
	var cam := Basis.from_euler(Vector3(-0.6, -PI / 2, 0))
	check("looking down and to +X, ahead is +X", vapprox(mod.level_forward(cam), Vector3(1, 0, 0), 0.001))
	cam = Basis.from_euler(Vector3(-PI / 2, 0, 0))
	check("looking straight down, ahead is the top of the screen", vapprox(mod.level_forward(cam), Vector3(0, 0, -1), 0.001),
		str(mod.level_forward(cam)))
	cam = Basis.from_euler(Vector3(PI / 2, 0, 0))
	check("looking straight up, ahead is still the way you face", vapprox(mod.level_forward(cam), Vector3(0, 0, -1), 0.001),
		str(mod.level_forward(cam)))
	var car := Basis.from_euler(Vector3(0.2, PI / 2, 0.1))
	check("a car's ahead is its +Z, levelled", vapprox(mod.level_forward(car, true), Vector3(1, 0, 0), 0.05),
		str(mod.level_forward(car, true)))
	check("with nothing to go by, nothing is placed", mod.placement_origin().is_empty() and mod.place() == null)
	await cleanup()


func _placing() -> void:
	PhysicsServer3D.set_active(true)
	var hood := Hood.new()
	var mod := start_mod(hood)
	ground()
	camera(Vector3(0, GROUND_TOP + 1.7, 0), Vector3(-0.4, -PI / 2, 0))
	await physics_frame
	await place_now(mod)
	var r = mod.ramps[0] if mod.ramps.size() > 0 else null
	check("pressing J places a ramp", r is StaticBody3D and mod.placed == 1 and r.is_inside_tree())
	if not r is StaticBody3D:
		await cleanup()
		PhysicsServer3D.set_active(false)
		return
	# Medium: 6 m long, low edge 3 m ahead of the camera on foot.
	check("on foot it lands ahead of you along the way you look, on the ground",
		vapprox(r.global_position, Vector3(6, GROUND_TOP - mod.SINK, 0)), str(r.global_position))
	check("it faces the way you look (low edge towards you)",
		vapprox(r.global_transform.basis.z, Vector3(1, 0, 0), 0.001) and vapprox(r.global_transform.basis.y, Vector3.UP, 0.001))
	await physics_frame
	var mid := ray_height(6, 0)
	var far := ray_height(8.9, 0)
	var low := ray_height(3.1, 0)
	check("the ramp really collides: half height at its middle",
		absf(mid - (GROUND_TOP - mod.SINK + 0.8)) < 0.05, str(mid))
	check("...rising towards the far end and low at the near edge",
		far > mid + 0.5 and low < GROUND_TOP + 0.1 and absf(ray_height(10, 0) - GROUND_TOP) < 0.01, "%s %s %s" % [low, mid, far])
	await place_now(mod)
	var r2 = mod.ramps[1] if mod.ramps.size() > 1 else null
	check("a second ramp on the same spot sits on the ground, not on the first",
		r2 is StaticBody3D and vapprox(r2.global_position, r.global_position), str(r2.global_position if r2 else null))
	var me := Node3D.new()
	add(me)
	me.global_position = Vector3(0, GROUND_TOP, 40)
	hood.player_ready.emit(me)
	mod.ramp_size = "small"
	await place_now(mod)
	var r3 = mod.ramps.back()
	check("with a known player, it goes ahead of the player (the camera still says which way)",
		r3 != r2 and vapprox(r3.global_position, Vector3(5, GROUND_TOP - mod.SINK, 40)), str(r3.global_position))
	check("the size set when placing is used", r3.get_meta("street_ramps_size") == "small"
		and r2.get_meta("street_ramps_size") == "medium")
	me.global_position = Vector3(500, GROUND_TOP, 500)
	var before: int = mod.placed
	await place_now(mod)
	check("no ground ahead: no ramp, and a warning", mod.placed == before and mod.ramps.size() == 3
		and hood.ui.toasts.size() == 1 and hood.ui.toasts[0][1] == 2, str(hood.ui.toasts))
	await place_now(mod, KEY_K)
	await physics_frame
	check("K removes all your ramps at once", mod.ramps.is_empty() and gone(r) and gone(r2) and gone(r3))
	check("cleared ramps no longer collide", absf(ray_height(6, 0) - GROUND_TOP) < 0.01, str(ray_height(6, 0)))
	await cleanup()
	PhysicsServer3D.set_active(false)


func _driving() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	ground()
	camera(Vector3(0, GROUND_TOP + 3, 20), Vector3(-0.3, 0, 0))  # looking along -Z
	var v := FlagCar.new()
	add(v)
	v.gravity_scale = 0.0
	v.global_position = Vector3(0, GROUND_TOP + 1.0, 30)
	v.rotation = Vector3(0, PI / 2, 0)  # the car points along +X
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2, 1, 40)  # a long car, so the ray would hit it if it didn't skip it
	shape.shape = box
	v.add_child(shape)
	await physics_frame
	mod._tick()
	check("(setup) the flagged car is yours", mod._current == v)
	await place_now(mod)
	var r = mod.ramps.back() if mod.ramps.size() > 0 else null
	check("driving, the ramp goes 10 m ahead of the car along the way it points, on the ground (not on the car)",
		r != null and vapprox(r.global_position, Vector3(13, GROUND_TOP - mod.SINK, 30), 0.05),
		str(r.global_position if r else null))
	check("...facing the way the car points, not the camera",
		r != null and vapprox(r.global_transform.basis.z, Vector3(1, 0, 0), 0.01))
	v.is_player_driving = false
	mod._tick()
	await place_now(mod)
	var r2 = mod.ramps.back()
	check("after you get out, it goes by the camera again", r2 != r
		and vapprox(r2.global_position, Vector3(0, GROUND_TOP - mod.SINK, 14), 0.05), str(r2.global_position))
	await cleanup()
	PhysicsServer3D.set_active(false)


func _limits() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	ground()
	var c := camera(Vector3(0, GROUND_TOP + 1.7, 0), Vector3(0, -PI / 2, 0))
	await physics_frame
	var made := []
	for i in 4:
		c.global_position.z = i * 8.0
		await place_now(mod)
		made.append(mod.ramps.back())
	check("you keep 3 ramps by default: the 4th removes the oldest", mod.ramps.size() == 3
		and gone(made[0]) and mod.ramps == made.slice(1), str(mod.ramps.size()))
	await physics_frame
	check("the removed ramp no longer collides", absf(ray_height(6, 0) - GROUND_TOP) < 0.01)
	mod.max_ramps = 10
	for i in 9:
		c.global_position.z = 40 + i * 6.0
		await place_now(mod)
	check("up to 10 when set to 10", mod.ramps.size() == 10 and mod.placed == 13)
	mod.max_ramps = 2
	mod._apply_settings()
	check("lowering the number removes the oldest at once", mod.ramps.size() == 2
		and mod.ramps.all(func(r): return not gone(r)))
	mod.max_ramps = 0
	mod._apply_settings()
	check("never fewer than 1", mod.ramps.size() == 1)
	var last = mod.ramps[0]
	last.free()
	check("a ramp freed by someone else (a new level) is forgotten", mod._live_ramps().is_empty())
	await cleanup()
	PhysicsServer3D.set_active(false)


func _disabled_and_exit() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	ground()
	camera(Vector3(0, GROUND_TOP + 1.7, 0), Vector3(0, -PI / 2, 0))
	await physics_frame
	await place_now(mod)
	var r = mod.ramps.back()
	mod.enabled = false
	mod._apply_settings()
	check("turned off: your ramps are removed", mod.ramps.is_empty() and gone(r))
	await place_now(mod)
	check("turned off: the key places nothing", mod.ramps.is_empty() and mod.placed == 1)
	check("turned off: place() refuses", mod.place() == null)
	mod.enabled = true
	await place_now(mod)
	await place_now(mod)
	var kept: Array = mod.ramps.duplicate()
	check("(setup) turned back on, it places again", kept.size() == 2)
	var tree := mod.get_tree()
	root.remove_child(mod)  # the mod is turned off or removed
	check("leaving the tree removes every ramp and stops the tree watch",
		mod.ramps.is_empty() and kept.all(func(x): return gone(x))
		and not tree.node_added.is_connected(mod._on_node_added))
	check("out of the tree it places nothing", mod.place() == null and mod.driven_vehicle() == null)
	root.add_child(mod)
	check("added back, it watches again", tree.node_added.is_connected(mod._on_node_added))
	await place_now(mod)
	check("added back, it places ramps again", mod.ramps.size() == 1)
	await cleanup()
	PhysicsServer3D.set_active(false)


func _settings() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, J, K, Medium, 3 ramps", m0.enabled and m0.place_key == "j" and m0.clear_key == "k"
		and m0.ramp_size == "medium" and m0.max_ramps == 3)
	write_settings("[ramps]\nenabled=false\nplace_key=\"y\"\nclear_key=\"delete\"\nsize=\"large\"\nmax_ramps=7\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.place_key == "y" and m0.clear_key == "delete"
		and m0.ramp_size == "large" and m0.max_ramps == 7)
	write_settings("[ramps]\nplace_key=\"r\"\nclear_key=\"j\"\nsize=\"huge\"\nmax_ramps=50\n")
	m0._load_settings()
	check("unknown keys (even R) and sizes fall back, and the count is capped at 10",
		m0.place_key == "j" and m0.clear_key == "k" and m0.ramp_size == "medium" and m0.max_ramps == 10)
	write_settings("[ramps]\nmax_ramps=-2\n")
	m0._load_settings()
	check("the count never goes below 1", m0.max_ramps == 1)
	m0.enabled = true
	m0.place_key = "u"
	m0.clear_key = "l"
	m0.ramp_size = "small"
	m0.max_ramps = 5
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("ramps", "place_key") == "u"
		and cfg.get_value("ramps", "clear_key") == "l" and cfg.get_value("ramps", "size") == "small"
		and cfg.get_value("ramps", "max_ramps") == 5 and cfg.get_value("ramps", "enabled") == true)
	m0.free()
	var mod := start_mod()
	check("the live mod uses the saved settings", mod.place_key == "u" and mod.max_ramps == 5 and mod.ramp_size == "small")
	for i in 3:
		var r: StaticBody3D = mod.build_ramp("small")
		add(r)
		mod.ramps.append(r)
	write_settings("[ramps]\nenabled=true\nplace_key=\"j\"\nclear_key=\"k\"\nsize=\"large\"\nmax_ramps=1\n")
	for i in mod.SETTINGS_EVERY:
		mod._tick()
	check("settings saved elsewhere apply within a second (and trim your ramps)",
		mod.place_key == "j" and mod.ramp_size == "large" and mod.ramps.size() == 1)
	write_settings("[ramps]\nenabled=false\n")
	for i in mod.SETTINGS_EVERY:
		mod._tick()
	check("turned off elsewhere: your ramps go within a second", not mod.enabled and mod.ramps.is_empty())
	await cleanup()
	write_settings("")


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	for i in 3:
		var r: StaticBody3D = mod.build_ramp("medium")
		add(r)
		mod.ramps.append(r)
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card: an on/off box, two key lists, a size list and a count slider",
		checks.size() == 1 and picks.size() == 3 and sliders.size() == 1,
		"checks=%d picks=%d sliders=%d" % [checks.size(), picks.size(), sliders.size()])
	check("the card says everyone in co-op needs it",
		box.find_children("*", "Label", true, false).any(func(l): return "co-op" in l.text))
	if checks.size() != 1 or picks.size() != 3 or sliders.size() != 1:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var place_pick: OptionButton = picks[0]
	var clear_pick: OptionButton = picks[1]
	var size_pick: OptionButton = picks[2]
	var slider: HSlider = sliders[0]
	var names := func(p: OptionButton) -> Array:
		var out := []
		for i in p.item_count:
			out.append(p.get_item_text(i))
		return out
	check("the ramp key list starts with J, selected", names.call(place_pick) == ["J", "U", "Y", "Insert"]
		and place_pick.selected == 0, str(names.call(place_pick)))
	check("the clear key list starts with K, selected", names.call(clear_pick) == ["K", "L", "P", "Delete"]
		and clear_pick.selected == 0, str(names.call(clear_pick)))
	check("the size list is Small, Medium, Large with Medium selected",
		names.call(size_pick) == ["Small", "Medium", "Large"] and size_pick.selected == 1)
	check("the slider shows 3 between 1 and 10", slider.value == 3 and slider.min_value == 1
		and slider.max_value == 10 and slider.step == 1 and on.button_pressed)
	place_pick.select(2)
	place_pick.item_selected.emit(2)
	check("picking Y makes Y the ramp key at once", mod.place_key == "y" and mod.is_place_key(key(KEY_Y))
		and not mod.is_place_key(key(KEY_J)))
	clear_pick.select(3)
	clear_pick.item_selected.emit(3)
	check("picking Delete makes Delete the clear key at once", mod.clear_key == "delete" and mod.is_clear_key(key(KEY_DELETE)))
	size_pick.select(2)
	size_pick.item_selected.emit(2)
	check("picking Large makes the next ramp large", mod.ramp_size == "large")
	slider.value = 2
	check("lowering the slider removes the oldest ramp at once", mod.ramps.size() == 2)
	check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "2"))
	on.button_pressed = false
	check("turning it off removes your ramps at once", not mod.enabled and mod.ramps.is_empty())
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("ramps", "place_key") == "y"
		and cfg.get_value("ramps", "clear_key") == "delete" and cfg.get_value("ramps", "size") == "large"
		and cfg.get_value("ramps", "max_ramps") == 2 and cfg.get_value("ramps", "enabled") == false)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var picks2 := box2.find_children("*", "OptionButton", true, false)
	var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
	var on2: CheckBox = box2.find_children("*", "CheckBox", true, false)[0]
	check("a new card shows the saved settings", picks2[0].selected == 2 and picks2[1].selected == 3
		and picks2[2].selected == 2 and slider2.value == 2 and not on2.button_pressed)
	mod2.free()
	await cleanup()
	write_settings("")
