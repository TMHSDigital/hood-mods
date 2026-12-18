extends SceneTree
# Headless tests for street_storm/main.gd with a fake `hood` API, a fake game
# clock and buildings made of physics boxes. Time is advanced by calling the
# mod's tick(), so the tests never wait. The settings file is real. Run by
# tests/test_street_storm.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_storm.cfg"
const MARK := "street_storm"


class Hood:
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


class Clock extends Node:
	var hour := 22
	func clock_string() -> String:
		return "%02d:00" % hour
	func clock_hour() -> int:
		return hour


var failures := 0
var mod_script: Script
var camera: Camera3D
var boxes: Array = []


func _initialize() -> void:
	print("USERDIR ", ProjectSettings.globalize_path("user://"))
	mod_script = load("res://main.gd")
	_run()


func check(name: String, ok: bool, why := "") -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func settings(mode := "always", pace := "violent", volume := 80, shadows := true) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("storm", "mode", mode)
	cfg.set_value("storm", "pace", pace)
	cfg.set_value("storm", "volume", volume)
	cfg.set_value("storm", "shadows", shadows)
	cfg.save(SETTINGS)


func make_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_storm"})
	mod.set_physics_process(false)
	mod.gameplay_only = false
	mod.rng.seed = 4321
	return mod


func drop(node: Node) -> void:
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


func building(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)
	body.global_position = pos
	boxes.append(body)


func clear_buildings() -> void:
	for b in boxes:
		drop(b)
	boxes.clear()


func settle() -> void:
	await physics_frame
	await physics_frame


func run_for(mod: Node, seconds: float, dt := 0.05) -> int:
	var most := 0
	var t := 0.0
	while t < seconds - 0.0001:
		mod.tick(dt)
		most = maxi(most, mod.strikes.size())
		t += dt
	return most


func named(mod: Node, prefix: String) -> Array:
	if mod.container == null or not is_instance_valid(mod.container):
		return []
	return mod.container.find_children(prefix + "*", "", true, false).filter(
		func(n): return not n.is_queued_for_deletion())


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.global_position = Vector3(0, 1.7, 0)
	await process_frame
	_case_default_key()
	_case_thunder()
	_case_bolts()
	await _case_landing()
	await _case_strike()
	await _case_aim()
	await _case_when()
	await _case_no_camera()
	await _case_settings_card()
	await _case_exit_tree()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures else 0)


func _case_default_key() -> void:
	InputMap.add_action("test_game_action")
	var e := InputEventKey.new()
	e.keycode = KEY_K
	InputMap.action_add_event("test_game_action", e)
	check("default key skips keys the game uses", mod_script.default_key() == "j", mod_script.default_key())
	InputMap.erase_action("test_game_action")
	check("k when the game leaves it free", mod_script.default_key() == "k")


func _case_thunder() -> void:
	for pair in [["near", mod_script.thunder_samples(1, true)], ["far", mod_script.thunder_samples(2, false)]]:
		var samples: PackedFloat32Array = pair[1]
		var peak := 0.0
		for v in samples:
			peak = maxf(peak, absf(v))
		var tail := 0.0
		for i in range(samples.size() - 400, samples.size()):
			tail = maxf(tail, absf(samples[i]))
		check("%s thunder is made in code" % pair[0], samples.size() == int(6.0 * mod_script.MIX_RATE)
			and peak > 0.3 and peak <= 1.0 and tail < 0.05, "%s %s" % [peak, tail])
	var near: PackedFloat32Array = mod_script.thunder_samples(1, true)
	var far: PackedFloat32Array = mod_script.thunder_samples(2, false)
	var near_start := 0.0
	var far_start := 0.0
	for i in 800:
		near_start = maxf(near_start, absf(near[i]))
		far_start = maxf(far_start, absf(far[i]))
	check("near thunder cracks, far thunder swells", near_start > 0.5 and far_start < near_start * 0.5,
		"%s %s" % [near_start, far_start])


func _case_bolts() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var a := Vector3(0, 300, 0)
	var b := Vector3(20, 0, -10)
	var pts: PackedVector3Array = mod_script.jagged(a, b, rng, 5, 0.3)
	check("a jagged line keeps its ends", pts.size() == 33 and pts[0] == a and pts[32] == b)
	var straight := true
	for p in pts:
		if p.distance_to(a.lerp(b, clampf((a.y - p.y) / a.y, 0, 1))) > 2.0:
			straight = false
	check("and is jagged", not straight)
	var strands: Array = mod_script.make_strands(a, b, rng)
	check("a main channel and 3 to 6 branches", strands.size() >= 4 and strands.size() <= 7
		and strands[0]["points"][0] == a and strands[0]["points"][strands[0]["points"].size() - 1] == b)
	var segments := 0
	for s in strands:
		segments += s["points"].size() - 1
	var mesh: ArrayMesh = mod_script.bolt_mesh(strands, Vector3(0, 2, 400), 2.0)
	check("one ribbon per piece", mesh.surface_get_array_len(0) == segments * 6)
	check("flash: bright, then strokes", is_equal_approx(mod_script.flash_level(mod_script.STROKES, 0.0), 1.0)
		and mod_script.flash_level(mod_script.STROKES, 0.09) < 0.2
		and mod_script.flash_level(mod_script.STROKES, 0.2) > 0.8
		and mod_script.flash_level(mod_script.STROKES, 2.0) < 0.001)


func _case_landing() -> void:
	building(Vector3(0, 10, -300), Vector3(30, 20, 30))
	await settle()
	var space := camera.get_world_3d().direct_space_state
	var roof: Vector3 = mod_script.landing(space, 0, -300, 320, -0.3)
	check("a bolt hits the roof it meets", absf(roof.y - 20.0) < 0.01, str(roof))
	var street: Vector3 = mod_script.landing(space, 200, 200, 320, -0.3)
	check("with nothing below it hits street level", street == Vector3(200, -0.3, 200), str(street))
	clear_buildings()
	await settle()


func _case_strike() -> void:
	settings("key", "stormy")
	var mod := make_mod()
	mod.tick(0.01)
	check("strikes around you", mod.strike_around(camera) and mod.strikes.size() == 1)
	var s: Dictionary = mod.strikes[0]
	var g: Vector3 = s["ground"]
	var d := Vector2(g.x, g.z).length()
	check("between 60 m and a kilometre away", d >= mod_script.NEAR - 0.01 and d <= mod_script.FAR + 0.01, str(d))
	check("from the clouds", (s["top"] as Vector3).y > 300.0)
	mod.tick(0.01)
	check("the city lights up", mod.sky_light.visible and mod.sky_light.light_energy > 0.5
		and (s["glow"] as OmniLight3D).light_energy > 1.0)
	check("shadows from the flash", mod.sky_light.shadow_enabled)
	var down: Vector3 = -mod.sky_light.global_transform.basis.z
	check("the flash shines from the bolt", down.dot((camera.global_position - s["top"]).normalized()) > 0.99)
	check("the sky flashes", mod._tint.color.a > 0.05)
	check("thunder waits as long as the bolt is far", mod.pending_thunder.size() == 1
		and absf(mod.pending_thunder[0]["at"] + 0.01 - minf(d / 343.0, mod_script.MAX_DELAY)) < 0.01)
	run_for(mod, 1.2)
	check("then it's gone", mod.strikes.is_empty() and named(mod, "Bolt").is_empty()
		and not mod.sky_light.visible and mod._tint.color.a == 0.0)
	run_for(mod, 4.0)
	check("and the thunder plays", mod.pending_thunder.is_empty() and named(mod, "Thunder").size() == 1)
	for i in 5:
		mod.strike_around(camera)
	check("never more than the cap", mod.strikes.size() == mod_script.MAX_LIVE)
	run_for(mod, 1.2)
	mod.volume = 0
	mod.strike_around(camera)
	check("no thunder at volume 0", mod.pending_thunder.is_empty())
	drop(mod)
	await process_frame


func _case_aim() -> void:
	settings("key", "stormy")
	var mod := make_mod()
	camera.global_position = Vector3(0, 1.7, 0)
	camera.rotation = Vector3.ZERO
	building(Vector3(0, 10, -60), Vector3(40, 20, 2))
	await settle()
	var e := InputEventKey.new()
	e.keycode = KEY_K
	e.pressed = true
	mod._input(e)
	mod.tick(0.01)
	var g: Vector3 = mod.strikes[0]["ground"] if mod.strikes.size() == 1 else Vector3.ZERO
	check("the key strikes what you look at", absf(g.z + 59.0) < 0.01 and absf(g.y - 1.7) < 0.01, str(g))
	check("a close strike cracks", mod.pending_thunder.size() == 1 and mod.pending_thunder[0]["id"] == "crack")
	check("not again straight away", not mod.strike_at_aim())
	clear_buildings()
	await settle()
	run_for(mod, 1.2)
	var g2: Vector3 = mod.strikes[0]["ground"] if mod.strike_at_aim() else Vector3.ZERO
	check("nothing in sight: 200 m ahead", g2.is_equal_approx(Vector3(0, -0.3, -200)), str(g2))
	drop(mod)
	await process_frame


func _case_when() -> void:
	check("night hours", mod_script.is_night(22) and mod_script.is_night(3) and not mod_script.is_night(12))
	settings("always", "violent")
	var mod := make_mod()
	check("all the time: bolts fall", run_for(mod, 20.0) > 0)
	mod.mode = "key"
	mod._save_settings()
	mod._reload_in = 0.0
	run_for(mod, 2.0)
	check("key only: none by themselves", run_for(mod, 20.0) == 0)
	mod.mode = "night"
	check("night: no clock, any hour", mod.storm_time(camera))
	var clock := Clock.new()
	root.add_child(clock)
	clock.hour = 12
	check("night: not by day", not mod.storm_time(camera))
	clock.hour = 23
	check("night: at night", mod.storm_time(camera))
	drop(clock)
	mod.mode = "rain"
	check("rain: dry", not mod.storm_time(camera))
	var rain := Node3D.new()
	rain.set_meta("street_rain", true)
	camera.add_child(rain)
	check("rain: while Street Rain's rain falls", mod.storm_time(camera))
	rain.visible = false
	check("rain: not while it's hidden", not mod.storm_time(camera))
	drop(rain)
	drop(mod)
	await process_frame


func _case_no_camera() -> void:
	settings("always", "violent")
	var mod := make_mod()
	mod.tick(0.01)
	mod.strike_around(camera)
	var box: Node3D = mod.container
	drop(camera)
	await process_frame
	mod.tick(0.05)
	await process_frame
	check("no camera: the storm is cleared", mod.container == null and not is_instance_valid(box)
		and mod.strikes.is_empty())
	check("no camera: the key does nothing", not mod.strike_at_aim())
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.global_position = Vector3(0, 1.7, 0)
	await process_frame
	drop(mod)
	await process_frame


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var mod := make_mod()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	var checks := box.find_children("*", "CheckBox", true, false)
	check("card controls", picks.size() == 3 and sliders.size() == 1 and checks.size() == 1)
	picks[0].item_selected.emit(2)
	picks[1].item_selected.emit(0)
	picks[2].item_selected.emit(2)
	sliders[0].value = 35
	checks[0].toggled.emit(false)
	var other := make_mod()
	check("settings saved and read back", other.mode == "rain" and other.pace == "rare"
		and other.key_id == "b" and other.volume == 35 and not other.shadows)
	other.tick(0.01)
	check("no shadows when they're off", not other.sky_light.shadow_enabled)
	drop(other)
	drop(mod)
	box.queue_free()
	await process_frame


func _case_exit_tree() -> void:
	settings("always", "violent")
	var mod := make_mod()
	mod.tick(0.01)
	mod.strike_around(camera)
	var box: Node3D = mod.container
	root.remove_child(mod)
	await process_frame
	check("leaving the tree clears the storm", not is_instance_valid(box))
	mod.free()
