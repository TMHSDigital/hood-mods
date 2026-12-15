extends SceneTree
# Headless tests for street_trails/main.gd with a fake `hood` API. Builds small
# fake cars (a VehicleBody3D with a box body and wheels, grouped RigidBody3Ds,
# a car that flags that the player drives it) and a Camera3D, then calls the
# mod's check (_tick), sync() and step(time) directly, moving the cars by hand
# between steps with made-up times.
# Run by tests/test_street_trails.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.
# Physics is switched off so bodies stay where they are put.

const SETTINGS := "user://mod_settings/street_trails.cfg"
const META := "street_trails"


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


# A vehicle with a "the player is driving" flag.
class FlagCar extends RigidBody3D:
	var is_player_driving := false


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
		f.store_string("[trails]\n" + text)
		f.close()


func start_mod(hood = null) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_trails"})
	mod.get_node("TrailTick").stop()  # the runner calls _tick itself
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


## A VehicleBody3D with a 2 x 1.2 x 4.5 m body (bottom 0.3 m up) and four
## 0.35 m wheels, so its box runs from the ground to 1.5 m and z -2.25..2.25.
func make_car(at := Vector3.ZERO) -> VehicleBody3D:
	var car := VehicleBody3D.new()
	car.name = "Car"
	var mesh := MeshInstance3D.new()
	mesh.name = "Body"
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 1.2, 4.5)
	mesh.mesh = box
	mesh.position = Vector3(0, 0.9, 0)
	mesh.material_override = StandardMaterial3D.new()
	car.add_child(mesh)
	for i in 4:
		var w := VehicleWheel3D.new()
		w.name = "Wheel%d" % i
		w.wheel_radius = 0.35
		w.position = Vector3(-0.8 if i % 2 == 0 else 0.8, 0.35, -1.4 if i < 2 else 1.4)
		car.add_child(w)
	add(car)
	car.global_position = at
	return car


func grouped(group: String, at := Vector3.ZERO) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.name = "Grouped"
	b.add_to_group(group)
	add(b)
	b.global_position = at
	return b


func camera(at := Vector3.ZERO, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.global_position = at
	c.current = true
	return c


## Every node with our mark anywhere in the tree (internal children included).
func all_trails() -> Array:
	var out := []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_meta(META):
			out.append(n)
		stack.append_array(n.get_children(true))
	return out


func trail(mod: Node, car: Node):
	return mod._trails.get(car.get_instance_id())


func has_trail(mod: Node, car: Node) -> bool:
	var t = trail(mod, car)
	return t != null and is_instance_valid(t.mesh.get_ref())


## Drive a car along a direction: n steps of `per_step` metres every `dt`
## seconds, calling step() after each. Returns the time reached.
func drive(mod: Node, car: Node3D, t: float, n: int, per_step: Vector3, dt := 0.1) -> float:
	for i in n:
		car.global_position += per_step
		t += dt
		mod.step(t)
	return t


func near(a: float, b: float, tol := 0.001) -> bool:
	return absf(a - b) <= tol * maxf(1.0, absf(b))


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	DirAccess.remove_absolute(SETTINGS)
	await process_frame


func _run() -> void:
	await process_frame
	_tables()
	_math()
	await _every_car()
	await _later_and_gone()
	await _car_cap()
	await _drawing()
	await _jump_and_reverse()
	await _point_cap()
	await _mine()
	await _live_settings()
	await _cleanup_on_exit()
	await _settings_load_save()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _tables() -> void:
	check("colour presets: Red, Cyan, Magenta, Lime, Gold, Rainbow",
		mod_script.COLOR_NAMES == ["Red", "Cyan", "Magenta", "Lime", "Gold", "Rainbow"]
		and mod_script.COLORS.size() == mod_script.COLOR_NAMES.size(), str(mod_script.COLOR_NAMES))
	check("every fixed preset has a colour", mod_script.COLORS.all(
		func(c): return c == "rainbow" or mod_script.COLOR_VALUES.has(c)))
	check("car choice: only mine, or every car", mod_script.WHICH == ["mine", "all"])
	check("the number of trailed cars and trail points is capped",
		mod_script.MAX_TRAILS > 0 and mod_script.MAX_TRAILS <= 12
		and mod_script.MAX_TRAILS * mod_script.POINTS_PER_CAR <= mod_script.MAX_POINTS
		and mod_script.MAX_POINTS <= 2000)
	check("the speed threshold is small (under 15 km/h)",
		mod_script.MIN_SPEED > 0.0 and mod_script.MIN_SPEED < 15.0 / 3.6)
	check("the full check runs about once a second",
		is_equal_approx(mod_script.TICK_SECONDS * mod_script.FULL_EVERY, 1.0))


func _math() -> void:
	check("a new point is at full strength", near(mod_script.fade(0.0, 2.0), 1.0))
	check("a point as old as the trail has faded out", near(mod_script.fade(2.0, 2.0), 0.0)
		and near(mod_script.fade(5.0, 2.0), 0.0))
	var ok := true
	var prev := 2.0
	for i in 21:
		var f: float = mod_script.fade(i * 0.1, 2.0)
		ok = ok and f <= prev and f >= 0.0 and f <= 1.0
		prev = f
	check("points fade steadily with age", ok)
	check("the presets give their colours", mod_script.trail_color("cyan", 3.0) == mod_script.COLOR_VALUES.cyan
		and mod_script.trail_color("plaid", 0.0) == mod_script.COLOR_VALUES.red)
	var a: Color = mod_script.trail_color("rainbow", 0.0)
	var b: Color = mod_script.trail_color("rainbow", mod_script.RAINBOW_SECONDS / 3.0)
	var c: Color = mod_script.trail_color("rainbow", mod_script.RAINBOW_SECONDS)
	check("rainbow changes colour along the trail and comes round again",
		not a.is_equal_approx(b) and a.is_equal_approx(c), "%s %s %s" % [a, b, c])
	var box := AABB(Vector3(-1, 0, -2.25), Vector3(2, 1.5, 4.5))
	var back: Array = mod_script.rear_corners(box, -1)
	var front: Array = mod_script.rear_corners(box, 1)
	check("rear corners: a little in from the sides, at tail-light height, at the back",
		back[0].is_equal_approx(Vector3(-0.85, 0.675, -2.25)) and back[1].is_equal_approx(Vector3(0.85, 0.675, -2.25)),
		str(back))
	check("the other end when the back is +Z", front[0].z == 2.25 and front[1].z == 2.25)


func _every_car() -> void:
	write_settings("which=\"all\"\n")
	camera(Vector3(0, 5, 0))
	var car := make_car(Vector3(0, 0, 10))
	var truck := grouped("car", Vector3(5, 0, 0))
	var van := grouped("vehicles", Vector3(-5, 0, 0))
	var crate := RigidBody3D.new()
	add(crate)
	var car_children := car.get_children(true).size()
	var body_mat: Material = car.get_node("Body").material_override
	var mod := start_mod()
	await process_frame
	check("every car gets a trail", has_trail(mod, car) and has_trail(mod, truck) and has_trail(mod, van))
	check("something that is not a vehicle doesn't", trail(mod, crate) == null)
	check("one mesh per car, all ours", all_trails().size() == 3
		and all_trails().all(func(n): return n is MeshInstance3D and n.name.begins_with("StreetTrails") and n.mesh is ImmediateMesh),
		str(all_trails().size()))
	var mesh: MeshInstance3D = trail(mod, car).mesh.get_ref()
	check("the trail is drawn in world space on the car's viewport, not under the car",
		mesh.get_parent() == car.get_viewport() and mesh.global_transform == Transform3D.IDENTITY)
	check("the game's nodes are untouched: no new children, same material",
		car.get_children(true).size() == car_children and car.get_node("Body").material_override == body_mat)
	check("it casts no shadow", mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	var m: StandardMaterial3D = mod._trail_material()
	check("the material glows: unshaded, additive, coloured per vertex, seen from both sides",
		m.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and m.blend_mode == BaseMaterial3D.BLEND_MODE_ADD
		and m.vertex_color_use_as_albedo and m.cull_mode == BaseMaterial3D.CULL_DISABLED)
	check("while cars have trails the mod draws every frame", mod.is_processing())
	mod.sync()
	mod.sync()
	check("repeated checks never add a second mesh", all_trails().size() == 3, str(all_trails().size()))
	check("measuring a car ignores our own meshes", mod_script.measure(car).size.z < 5.0)
	await cleanup()


func _later_and_gone() -> void:
	write_settings("which=\"all\"\n")
	var mod := start_mod()
	await process_frame
	var car := make_car(Vector3(3, 0, 3))
	await process_frame
	await process_frame
	check("a car that spawns later gets a trail at once", has_trail(mod, car))
	var late := RigidBody3D.new()
	add(late)
	await process_frame
	check("a body not in a vehicle group gets none", trail(mod, late) == null)
	late.add_to_group("cars")
	for i in mod_script.FULL_EVERY:
		mod._tick()
	check("it gets one within a second of joining a vehicle group", has_trail(mod, late))
	var mesh = trail(mod, car).mesh.get_ref()
	car.free()
	mod.step(mod.now())
	check("a car that is gone loses its trail at the next frame", not is_instance_valid(mesh)
		or mesh.get_parent() == null)
	check("the other trail stays", has_trail(mod, late) and mod._trails.size() == 1)
	await cleanup()


func _car_cap() -> void:
	write_settings("which=\"all\"\n")
	camera(Vector3(0, 2, 0))
	var cars := []
	for i in mod_script.MAX_TRAILS + 4:
		cars.append(grouped("car", Vector3(0, 0, 3.0 * (i + 1))))
	var mod := start_mod()
	mod.sync()
	check("never more trailed cars than the cap", all_trails().size() == mod_script.MAX_TRAILS, str(all_trails().size()))
	var nearest := cars.slice(0, mod_script.MAX_TRAILS)
	check("the cars nearest the camera get them", nearest.all(func(c): return has_trail(mod, c))
		and cars.slice(mod_script.MAX_TRAILS).all(func(c): return trail(mod, c) == null))
	await cleanup()


func _drawing() -> void:
	write_settings("which=\"all\"\ncolor=\"red\"\nlength=2.0\nwidth=12\n")
	var cam := camera(Vector3(0, 5, -10))
	var car := make_car(Vector3.ZERO)
	var mod := start_mod()
	mod.sync()
	var tr: Dictionary = trail(mod, car)
	var mesh: MeshInstance3D = tr.mesh.get_ref()
	var t := 100.0
	mod.step(t)
	t = drive(mod, car, t, 5, Vector3(0, 0, 0.1))  # 1 m/s: walking pace
	check("a car slower than the threshold leaves no trail", tr.points.is_empty() and tr.vertices == 0
		and mesh.mesh.get_surface_count() == 0)
	t = drive(mod, car, t, 10, Vector3(0, 0, 1.0))  # 10 m/s
	check("driving faster adds a point per step", tr.points.size() == 10, str(tr.points.size()))
	var first: Array = tr.points[0]
	check("points come from the rear corners (the end it drives away from), in world space",
		first[1].is_equal_approx(Vector3(-0.85, 0.675, 1.5 - 2.25)) and first[2].is_equal_approx(Vector3(0.85, 0.675, 1.5 - 2.25)),
		"%s %s" % [first[1], first[2]])
	check("two ribbons drawn as one strip: a pair of vertices per point plus the live end",
		tr.vertices == 2 * 2 * 11 + 2 and mesh.mesh.get_surface_count() == 1, str(tr.vertices))
	var arrays: Array = mod.ribbons(tr, car, t, cam)
	var v: PackedVector3Array = arrays[0]
	var col: PackedColorArray = arrays[1]
	check("the ribbon is as wide as the setting", near(v[0].distance_to(v[1]), 0.12), str(v[0].distance_to(v[1])))
	var mid: Vector3 = (v[0] + v[1]) / 2.0
	check("the ribbon turns to face the camera", absf((v[1] - v[0]).normalized().dot((mid - cam.global_position).normalized())) < 0.01)
	var oldest_f: float = mod_script.fade(0.9, 2.0)
	check("old points are dimmer, the newest is full strength",
		near(col[0].a, oldest_f) and near(col[0].r, mod_script.COLOR_VALUES.red.r * oldest_f)
		and near(col[2 * 11 - 1].a, 1.0), "%s %s" % [col[0], col[2 * 11 - 1]])
	mod.width = 30
	mod.color_id = "cyan"
	arrays = mod.ribbons(tr, car, t, cam)
	check("a new width and colour apply at the next redraw", near(arrays[0][0].distance_to(arrays[0][1]), 0.3)
		and near(arrays[1][2 * 11 - 1].b, 1.0) and near(arrays[1][2 * 11 - 1].r, 0.0))
	mod.color_id = "rainbow"
	arrays = mod.ribbons(tr, car, t, cam)
	check("rainbow colours the trail along its length",
		not Color(arrays[1][0], 1).is_equal_approx(Color(arrays[1][2 * 11 - 1], 1)))
	mod.step(t + 0.5)  # stopped: no new points, the old ones fade on
	check("stopping adds no points", tr.points.size() == 10 and not tr.moving)
	mod.step(t + 2.5)
	check("after the trail length every point is gone and nothing is drawn",
		tr.points.is_empty() and tr.vertices == 0 and mesh.mesh.get_surface_count() == 0)
	await cleanup()


func _jump_and_reverse() -> void:
	write_settings("which=\"all\"\n")
	var car := make_car(Vector3.ZERO)
	var mod := start_mod()
	mod.sync()
	var tr: Dictionary = trail(mod, car)
	var t := 50.0
	mod.step(t)
	t = drive(mod, car, t, 5, Vector3(0, 0, 1.0))
	car.global_position += Vector3(500, 0, 0)  # respawned far away
	t += 0.1
	mod.step(t)
	check("a teleport adds no point", tr.points.size() == 5, str(tr.points.size()))
	t = drive(mod, car, t, 5, Vector3(0, 0, 1.0))
	var pieces: Array = mod._pieces(tr, car, t)
	check("after a teleport the trail starts a new piece instead of a long line",
		pieces.size() == 2 and pieces[0].size() == 5, str(pieces.map(func(p): return p.size())))
	var back := make_car(Vector3(40, 0, 0))
	mod.sync()
	var tb: Dictionary = trail(mod, back)
	mod.step(t)
	drive(mod, back, t, 3, Vector3(0, 0, -1.0))
	check("driving towards -Z puts the trail at the +Z end",
		tb.points.size() == 3 and near(tb.points[0][1].z, back.global_position.z + 2.0 + 2.25), str(tb.points[0][1] if tb.points.size() > 0 else null))
	var turned := make_car(Vector3(-40, 0, 0))
	turned.rotation = Vector3(0, PI / 2, 0)  # local +Z is world +X
	mod.sync()
	var tt: Dictionary = trail(mod, turned)
	mod.step(t)
	drive(mod, turned, t, 2, Vector3(1.0, 0, 0))
	check("a turned car's trail follows its own axes", tt.points.size() == 2
		and near(tt.points[0][1].x, -40.0 + 1.0 - 2.25) and near(tt.points[0][1].y, 0.675), str(tt.points[0][1] if tt.points.size() > 0 else null))
	await cleanup()


func _point_cap() -> void:
	write_settings("which=\"all\"\nlength=6.0\n")
	var cars := []
	for i in mod_script.MAX_TRAILS:
		cars.append(make_car(Vector3(10.0 * i, 0, 0)))
	var mod := start_mod()
	mod.sync()
	var t := 10.0
	mod.step(t)
	for s in 400:
		t += 0.025
		for c in cars:
			c.global_position += Vector3(0, 0, 0.625)  # 25 m/s
		mod.step(t)
	var total := 0
	var most := 0
	for c in cars:
		var n: int = trail(mod, c).points.size()
		total += n
		most = maxi(most, n)
	check("each car keeps at most its share of points", most <= mod_script.POINTS_PER_CAR and most >= 100, str(most))
	check("all trails together stay under the cap", total <= mod_script.MAX_POINTS, str(total))
	var tr: Dictionary = trail(mod, cars[0])
	check("the long trail still reaches back about its length",
		t - float(tr.points[0][0]) > 5.5 and t - float(tr.points[0][0]) <= 6.0, str(t - float(tr.points[0][0])))
	await cleanup()


func _mine() -> void:
	write_settings("which=\"mine\"\n")
	var mod := start_mod()
	var other := make_car(Vector3(4, 0, 0))
	var flagged := FlagCar.new()
	flagged.add_to_group("vehicle")
	add(flagged)
	mod._tick()
	check("on foot: no trails", all_trails().is_empty() and not mod.is_processing())
	flagged.is_player_driving = true
	mod._tick()
	check("the car you drive gets a trail, and only it", has_trail(mod, flagged) and trail(mod, other) == null)
	flagged.is_player_driving = false
	mod._tick()
	check("getting out takes it away", all_trails().is_empty() and not mod.is_processing())
	var car := make_car(Vector3(20, 0, 0))
	var cam := camera(Vector3(20, 3, -6))
	for i in 4:
		car.global_position += Vector3(0, 0, 1)
		cam.global_position += Vector3(0, 0, 1)
		mod._tick()
	check("the car the camera follows while it drives gets a trail", has_trail(mod, car) and trail(mod, other) == null)
	await cleanup()


func _live_settings() -> void:
	write_settings("which=\"all\"\n")
	var mod := start_mod()
	var car := make_car()
	mod.sync()
	write_settings("which=\"all\"\ncolor=\"gold\"\nlength=4.5\nwidth=20\n")
	mod._reload_if_changed()
	check("saved colour, length and width are picked up", mod.color_id == "gold" and mod.length == 4.5
		and mod.width == 20 and has_trail(mod, car))
	write_settings("enabled=false\nwhich=\"all\"\n")
	mod._reload_if_changed()
	check("switched off: every trail is taken away", all_trails().is_empty() and not mod.is_processing())
	var later := make_car(Vector3(6, 0, 0))
	await process_frame
	for i in mod_script.FULL_EVERY:
		mod._tick()
	check("while off, new cars get no trail", all_trails().is_empty())
	write_settings("enabled=true\nwhich=\"all\"\n")
	mod._reload_if_changed()
	check("switched back on, every car gets one again", has_trail(mod, car) and has_trail(mod, later))
	var mesh = trail(mod, car).mesh.get_ref()
	write_settings("which=\"mine\"\n")
	mod._reload_if_changed()
	check("only my car (and I'm on foot): the other trails go", all_trails().is_empty())
	await process_frame
	check("removed meshes are freed", not is_instance_valid(mesh))
	await cleanup()


func _cleanup_on_exit() -> void:
	write_settings("which=\"all\"\n")
	var mod := start_mod()
	var car := make_car()
	var truck := grouped("car", Vector3(4, 0, 0))
	mod.sync()
	check("trails are on before the mod is turned off", has_trail(mod, car) and has_trail(mod, truck))
	# The mod and the meshes share a parent here (the root), the hard case: the
	# parent is busy while the mod leaves, so the meshes are hidden at once and
	# gone by the end of the frame.
	root.remove_child(mod)  # the mod is turned off or removed
	check("when the mod leaves the tree every trail is hidden at once",
		all_trails().all(func(n): return not n.visible) and mod._trails.is_empty())
	await process_frame
	check("and gone by the next frame", all_trails().is_empty())
	var late := make_car(Vector3(8, 0, 0))
	await process_frame
	await process_frame
	check("once out of the tree it adds nothing", all_trails().is_empty())
	root.add_child(mod)
	await process_frame
	check("added back, the cars get trails again", has_trail(mod, car) and has_trail(mod, truck) and has_trail(mod, late))
	var holder := Node.new()
	add(holder)
	mod.reparent(holder)  # under a loader node, as in the game: removed at once
	await process_frame
	check("under another parent the trails come back", has_trail(mod, car) and all_trails().size() == 3)
	holder.remove_child(mod)
	check("leaving from another parent removes every trail at once", all_trails().is_empty())
	holder.add_child(mod)
	await process_frame
	mod.free()
	await process_frame
	check("when the mod is freed every trail is taken away", all_trails().is_empty())
	var stray := MeshInstance3D.new()
	stray.set_meta(META, true)
	root.add_child(stray, false, Node.INTERNAL_MODE_BACK)
	var mod2 := start_mod()
	mod2.remove_all()
	check("cleanup also catches a marked mesh it lost track of", all_trails().is_empty())
	await cleanup()


func _settings_load_save() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, only my car, Red, 2 seconds, 12 cm", m0.enabled and m0.which == "mine"
		and m0.color_id == "red" and m0.length == 2.0 and m0.width == 12)
	write_settings("enabled=false\nwhich=\"all\"\ncolor=\"rainbow\"\nlength=3.5\nwidth=24\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.which == "all" and m0.color_id == "rainbow"
		and m0.length == 3.5 and m0.width == 24)
	write_settings("which=\"bikes\"\ncolor=\"plaid\"\nlength=99\nwidth=1\n")
	m0._load_settings()
	check("unknown values fall back to the defaults and numbers are kept in range", m0.which == "mine"
		and m0.color_id == "red" and m0.length == mod_script.MAX_LENGTH and m0.width == mod_script.MIN_WIDTH)
	write_settings("length=\"long\"\nwidth=\"wide\"\n")
	m0._load_settings()
	check("numbers that aren't numbers fall back to the defaults", m0.length == 2.0 and m0.width == 12)
	m0.enabled = true
	m0.which = "all"
	m0.color_id = "lime"
	m0.length = 5.5
	m0.width = 30
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("trails", "which") == "all"
		and cfg.get_value("trails", "color") == "lime" and cfg.get_value("trails", "length") == 5.5
		and cfg.get_value("trails", "width") == 30 and cfg.get_value("trails", "enabled") == true)
	var m1: Node = mod_script.new()
	m1._load_settings()
	check("saved settings come back", m1.which == "all" and m1.color_id == "lime" and m1.length == 5.5 and m1.width == 30)
	m0.free()
	m1.free()
	var mod := start_mod()
	var car := make_car()
	mod.sync()
	check("the live mod uses the saved settings", has_trail(mod, car) and mod.color_id == "lime")
	write_settings("enabled=false\n")  # saved by another copy of the card
	for i in mod_script.FULL_EVERY:
		mod._tick()
	check("settings saved elsewhere apply within a second", all_trails().is_empty())
	await cleanup()


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var car := make_car()
	camera(Vector3(0, 3, -6))
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card: an on/off box, a car choice, a colour list, a length and a width slider",
		checks.size() == 1 and picks.size() == 2 and sliders.size() == 2,
		"checks=%d picks=%d sliders=%d" % [checks.size(), picks.size(), sliders.size()])
	if checks.size() != 1 or picks.size() != 2 or sliders.size() != 2:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var which_pick: OptionButton = picks[0]
	var color_pick: OptionButton = picks[1]
	var length_slider: HSlider = sliders[0]
	var width_slider: HSlider = sliders[1]
	var labels := func(): return box.find_children("*", "Label", true, false).map(func(l): return l.text)
	check("the card shows the defaults", on.button_pressed
		and which_pick.get_item_text(which_pick.selected) == "Only the car I'm driving"
		and color_pick.get_item_text(color_pick.selected) == "Red" and color_pick.item_count == 6
		and length_slider.value == 2.0 and length_slider.min_value == 0.5 and length_slider.max_value == 6.0
		and width_slider.value == 12 and width_slider.min_value == 4 and width_slider.max_value == 40
		and "2.0 s" in labels.call() and "12 cm" in labels.call(), str(labels.call()))
	check("the card says only your screen changes", labels.call().any(func(l): return "Only your screen" in l))
	check("on foot with only my car: no trail yet", all_trails().is_empty())
	which_pick.select(1)
	which_pick.item_selected.emit(1)
	check("picking every car gives it a trail at once", has_trail(mod, car))
	color_pick.select(5)
	color_pick.item_selected.emit(5)
	check("picking Rainbow switches the colour at once", mod.color_id == "rainbow")
	length_slider.value = 4.0
	check("moving the length slider changes the length at once and shows it",
		mod.length == 4.0 and "4.0 s" in labels.call(), str(labels.call()))
	width_slider.value = 20
	check("moving the width slider changes the width at once and shows it",
		mod.width == 20 and "20 cm" in labels.call(), str(labels.call()))
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("trails", "which") == "all"
		and cfg.get_value("trails", "color") == "rainbow" and cfg.get_value("trails", "length") == 4.0
		and cfg.get_value("trails", "width") == 20)
	on.button_pressed = false
	check("unticking on/off takes every trail away at once", all_trails().is_empty() and not mod.is_processing())
	on.button_pressed = true
	check("ticking it again brings them back", has_trail(mod, car))
	# A card built by another copy of the script (as the MODS window may do).
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var picks2 := box2.find_children("*", "OptionButton", true, false)
	var sliders2 := box2.find_children("*", "HSlider", true, false)
	check("a new card shows the saved settings", picks2[0].selected == 1
		and picks2[1].get_item_text(picks2[1].selected) == "Rainbow"
		and sliders2[0].value == 4.0 and sliders2[1].value == 20)
	var off: CheckBox = box2.find_children("*", "CheckBox", true, false)[0]
	off.button_pressed = false
	check("a card that isn't the running copy adds no trails of its own", all_trails().size() == 1)
	for i in mod_script.FULL_EVERY:
		mod._tick()
	check("the running copy follows it within a second", all_trails().is_empty())
	mod2.free()
	await cleanup()
