extends SceneTree
# Headless tests for street_rush/main.gd with a fake `hood` API. The camera is
# moved by hand and time advanced by calling the mod's tick(), so the tests
# never wait. The settings file is real. Run by tests/test_street_rush.py,
# which copies this file and main.gd into a temporary Godot project. Prints
# one "PASS <name>" or "FAIL <name>: <why>" line per case, then
# "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_rush.cfg"
const MARK := "street_rush"


class Hood:
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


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


func make_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_rush"})
	mod.set_process(false)
	return mod


func drop(node: Node) -> void:
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


## Moves the camera at [param mps] metres per second for [param seconds].
func drive(mod: Node, mps: float, seconds: float, dt := 0.05) -> void:
	var t := 0.0
	while t < seconds - 0.0001:
		camera.global_position += Vector3(0, 0, -mps * dt)
		mod.tick(dt)
		t += dt


func offsets_are(h: float, v: float) -> bool:
	return is_equal_approx(camera.h_offset, h) and is_equal_approx(camera.v_offset, v)


func effect(mod: Node) -> CanvasLayer:
	for c in mod.get_children():
		if c is CanvasLayer and c.has_meta(MARK) and not c.is_queued_for_deletion():
			return c
	return null


func wind(mod: Node) -> AudioStreamPlayer:
	for c in mod.get_children():
		if c is AudioStreamPlayer and c.has_meta(MARK) and not c.is_queued_for_deletion():
			return c
	return null


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.h_offset = 0.2
	camera.v_offset = -0.1
	await process_frame
	_case_amount_curve()
	_case_wind_sound()
	await _case_rush_and_restore()
	await _case_teleport()
	await _case_game_moves_offsets()
	await _case_off()
	await _case_settings_card()
	await _case_exit_tree()
	print("DONE ", failures)
	quit(1 if failures else 0)


func _case_amount_curve() -> void:
	check("nothing below the start", mod_script.amount_for(60.0 / 3.6, 70, 100) == 0.0)
	check("all of it well above", is_equal_approx(mod_script.amount_for(300.0 / 3.6, 70, 100), 1.0))
	check("strength scales it", is_equal_approx(mod_script.amount_for(300.0 / 3.6, 70, 50), 0.5))
	var a := 0.0
	var ok := true
	for kmh in range(70, 200, 5):
		var v: float = mod_script.amount_for(kmh / 3.6, 70, 100)
		ok = ok and v >= a
		a = v
	check("it only grows with speed", ok)


func _case_wind_sound() -> void:
	var s: PackedFloat32Array = mod_script.wind_samples()
	var peak := 0.0
	for v in s:
		peak = maxf(peak, absf(v))
	check("wind is made in code", s.size() == 4 * mod_script.MIX_RATE and peak > 0.1 and peak <= 1.0)
	check("wind loops without a jump", absf(s[s.size() - 1] - s[0]) < 0.1, str(s[s.size() - 1] - s[0]))


func _case_rush_and_restore() -> void:
	var mod := make_mod()
	drive(mod, 10.0, 2.0)
	check("calm at 36 km/h", mod.amount == 0.0 and effect(mod) == null and wind(mod) == null)
	drive(mod, 55.0, 4.0)
	check("speed measured from the camera", absf(mod.speed - 55.0) < 2.0, str(mod.speed))
	check("rushing at 200 km/h", mod.amount > 0.6, str(mod.amount))
	var fx := effect(mod)
	check("screen effect shows", fx != null and fx.visible and fx.layer == -1)
	check("wind plays", wind(mod) != null and wind(mod).playing)
	check("camera trembles", not Vector2(camera.h_offset, camera.v_offset).is_equal_approx(Vector2(0.2, -0.1)))
	check("tremble is small", Vector2(camera.h_offset - 0.2, camera.v_offset + 0.1).length() < 0.05)
	drive(mod, 0.0, 4.0)
	check("calm again after stopping", mod.amount == 0.0 and not effect(mod).visible and wind(mod) == null)
	check("camera offsets put back exactly", offsets_are(0.2, -0.1)
		and not camera.has_meta(mod_script.OFFSETS_META))
	drop(mod)


func _case_teleport() -> void:
	var mod := make_mod()
	mod.tick(0.05)
	camera.global_position += Vector3(500, 0, 0)
	mod.tick(0.05)
	check("a respawn jump is not speed", mod.speed < 1.0 and mod.amount == 0.0)
	drop(mod)


func _case_game_moves_offsets() -> void:
	var mod := make_mod()
	drive(mod, 55.0, 3.0)
	camera.h_offset = 0.5   # the game sets its own offset meanwhile
	drive(mod, 55.0, 0.5)
	drive(mod, 0.0, 4.0)
	check("the game's new offset is kept", offsets_are(0.5, -0.1))
	camera.h_offset = 0.2
	drop(mod)


func _case_off() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("rush", "enabled", false)
	cfg.save(SETTINGS)
	var mod := make_mod()
	drive(mod, 60.0, 3.0)
	check("turned off: nothing happens", mod.amount == 0.0 and effect(mod) == null and offsets_are(0.2, -0.1))
	drop(mod)
	DirAccess.remove_absolute(SETTINGS)


func _case_settings_card() -> void:
	var mod := make_mod()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card controls", checks.size() == 5 and sliders.size() == 2)
	checks[2].toggled.emit(false)
	checks[3].toggled.emit(false)
	sliders[0].value = 100
	sliders[1].value = 50
	var other := make_mod()
	check("settings saved and read back", not other.lines and not other.shake and other.wind
		and other.start_kmh == 100 and other.strength == 50)
	drive(other, 80.0, 3.0)
	check("no tremble when it's off", offsets_are(0.2, -0.1))
	check("effect still shows", effect(other) != null and effect(other).visible)
	drop(other)
	drop(mod)
	box.queue_free()
	DirAccess.remove_absolute(SETTINGS)


func _case_exit_tree() -> void:
	var mod := make_mod()
	drive(mod, 60.0, 3.0)
	root.remove_child(mod)
	await process_frame
	check("leaving the tree puts the camera back", offsets_are(0.2, -0.1))
	check("and removes its nodes", effect(mod) == null and wind(mod) == null)
	mod.free()
