extends SceneTree
# Headless tests for street_aurora/main.gd with a fake `hood` API and a fake
# game clock. Time is advanced by calling the mod's tick(), so the tests never
# wait. The settings file is real. Run by tests/test_street_aurora.py, which
# copies this file and main.gd into a temporary Godot project. Prints one
# "PASS <name>" or "FAIL <name>: <why>" line per case, then "DONE <failures>",
# and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_aurora.cfg"
const MARK := "street_aurora"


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


func settings(mode := "night", colors := "classic", brightness := 70, stars := true, shooting := true) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("aurora", "mode", mode)
	cfg.set_value("aurora", "colors", colors)
	cfg.set_value("aurora", "brightness", brightness)
	cfg.set_value("aurora", "stars", stars)
	cfg.set_value("aurora", "shooting", shooting)
	cfg.save(SETTINGS)


func make_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_aurora"})
	mod.set_process(false)
	mod.rng.seed = 99
	return mod


func drop(node: Node) -> void:
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


func run_for(mod: Node, seconds: float, dt := 0.1) -> void:
	var t := 0.0
	while t < seconds - 0.0001:
		mod.tick(dt)
		t += dt


func domes() -> Array:
	return root.find_children("*", "MeshInstance3D", true, false).filter(
		func(n): return n.has_meta(MARK) and not n.is_queued_for_deletion())


func param(mod: Node, name: String):
	return (mod.dome.material_override as ShaderMaterial).get_shader_parameter(name)


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.global_position = Vector3(30, 2, -12)
	await process_frame
	_case_dome()
	_case_stars()
	await _case_night()
	await _case_no_camera()
	await _case_settings_card()
	await _case_exit_tree()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures else 0)


func _case_dome() -> void:
	settings("always", "violet", 60)
	var mod := make_mod()
	mod.tick(0.1)
	check("one dome in the camera's world", domes().size() == 1 and mod.dome.get_parent() == camera.get_viewport())
	check("it follows the camera", mod.dome.global_position.is_equal_approx(camera.global_position))
	camera.global_position = Vector3(500, 40, 200)
	mod.tick(0.1)
	check("wherever it goes", mod.dome.global_position.is_equal_approx(camera.global_position))
	var sphere: SphereMesh = mod.dome.mesh
	check("a hemisphere inside the far plane", sphere.is_hemisphere
		and is_equal_approx(sphere.radius, minf(camera.far * 0.8, 1800.0)), str(sphere.radius))
	camera.far = 900.0
	mod.tick(0.1)
	check("and a smaller one for a nearer far plane", is_equal_approx(sphere.radius, 720.0), str(sphere.radius))
	camera.far = 4000.0
	check("joining by day in day-and-night mode: up at once", is_equal_approx(param(mod, "strength"), 1.0))
	check("the chosen colours", param(mod, "color_low") == mod_script.COLORS["violet"]["low"]
		and is_equal_approx(param(mod, "brightness"), 0.6))
	check("the shader is set", (mod.dome.material_override as ShaderMaterial).shader.code.contains("curtain"))
	drop(mod)


func _case_stars() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var ok := true
	for i in 50:
		var s: Dictionary = mod_script.new_star(rng)
		var a: Vector3 = s["from"]
		var b: Vector3 = s["to"]
		var apart := rad_to_deg(a.angle_to(b))
		var up := rad_to_deg(asin(a.y))
		if absf(a.length() - 1.0) > 0.001 or absf(b.length() - 1.0) > 0.001 or apart < 11.9 or apart > 25.1 \
				or up < 24.9 or up > 70.1 or b.y >= a.y:
			ok = false
			print("  star ", a, " ", b, " ", apart, " ", up)
	check("shooting stars streak downwards across the sky", ok)
	settings("always")
	var mod := make_mod()
	mod.next_star = 0.05
	mod.tick(0.1)
	check("a shooting star starts", not mod.shooting_star.is_empty() and param(mod, "star_t") >= 0.0)
	run_for(mod, 1.5)
	check("and ends", mod.shooting_star.is_empty() and param(mod, "star_t") < 0.0)
	mod.shooting = false
	mod._save_settings()
	mod.next_star = 0.05
	mod._reload_in = 0.0
	run_for(mod, 30.0)
	check("none when they're off", mod.shooting_star.is_empty())
	drop(mod)


func _case_night() -> void:
	check("night hours", mod_script.is_night(21) and mod_script.is_night(2) and not mod_script.is_night(10))
	settings("night")
	var clock := Clock.new()
	root.add_child(clock)
	clock.hour = 12
	var mod := make_mod()
	mod.tick(0.1)
	check("not by day", domes().is_empty() and mod.strength == 0.0)
	clock.hour = 21
	mod.tick(1.0)
	check("dusk: it starts to fade in", domes().size() == 1 and mod.strength > 0.0 and mod.strength < 0.1, str(mod.strength))
	run_for(mod, 25.0, 0.5)
	check("then it's fully up", is_equal_approx(mod.strength, 1.0))
	clock.hour = 6
	run_for(mod, 10.0, 0.5)
	check("dawn: it fades", mod.strength > 0.0 and mod.strength < 1.0)
	run_for(mod, 15.0, 0.5)
	await process_frame
	check("and goes", mod.strength == 0.0 and domes().is_empty() and mod.dome == null)
	drop(mod)
	clock.hour = 23
	var late := make_mod()
	late.tick(0.1)
	check("joining at night: up at once", is_equal_approx(late.strength, 1.0))
	drop(late)
	drop(clock)
	await process_frame
	var free := make_mod()
	free.tick(0.1)
	check("no clock: up at any hour", free.strength == 1.0)
	drop(free)
	await process_frame


func _case_no_camera() -> void:
	settings("always")
	var mod := make_mod()
	mod.tick(0.1)
	var dome: Node = mod.dome
	drop(camera)
	await process_frame
	mod.tick(0.1)
	await process_frame
	check("no camera: the sky is cleared", mod.dome == null and not is_instance_valid(dome))
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	await process_frame
	mod.tick(0.1)
	check("a new camera: back", mod.dome != null and mod.dome.get_parent() == camera.get_viewport())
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
	check("card controls", picks.size() == 2 and sliders.size() == 1 and checks.size() == 2)
	picks[0].item_selected.emit(1)
	picks[1].item_selected.emit(3)
	sliders[0].value = 45
	checks[0].toggled.emit(false)
	checks[1].toggled.emit(false)
	var other := make_mod()
	check("settings saved and read back", other.mode == "always" and other.color_id == "ice"
		and other.brightness == 45 and not other.stars and not other.shooting)
	other.tick(0.1)
	check("stars off reaches the shader", is_equal_approx(param(other, "stars"), 0.0))
	drop(other)
	drop(mod)
	box.queue_free()
	await process_frame


func _case_exit_tree() -> void:
	settings("always")
	var mod := make_mod()
	mod.tick(0.1)
	var dome: Node = mod.dome
	root.remove_child(mod)
	await process_frame
	check("leaving the tree clears the sky", not is_instance_valid(dome))
	mod.free()
