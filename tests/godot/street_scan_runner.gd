extends SceneTree
# Headless tests for street_scan/main.gd with a fake `hood` API. Time is
# advanced by calling the mod's tick(), so the tests never wait. The settings
# file is real. Run by tests/test_street_scan.py, which copies this file and
# main.gd into a temporary Godot project. Prints one "PASS <name>" or
# "FAIL <name>: <why>" line per case, then "DONE <failures>", and exits 1 if
# any case failed.

const SETTINGS := "user://mod_settings/street_scan.cfg"
const MARK := "street_scan"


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


func make_camera() -> Camera3D:
	var cam := Camera3D.new()
	cam.name = "GameCamera"
	root.add_child(cam)
	cam.global_position = Vector3(10, 2, -4)
	cam.make_current()
	return cam


func make_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_scan"})
	mod.set_process(false)
	mod.gameplay_only = false
	return mod


func drop(node: Node) -> void:
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


func pulses() -> Array:
	return root.find_children("*", "MeshInstance3D", true, false).filter(
		func(n): return n.has_meta(MARK) and not n.is_queued_for_deletion())


func key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	return e


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	camera = make_camera()
	await _case_default_key()
	await _case_pulse()
	await _case_camera_goes_away()
	await _case_input_and_sound()
	await _case_settings_card()
	await _case_exit_tree()
	print("DONE ", failures)
	quit(1 if failures else 0)


func _case_default_key() -> void:
	InputMap.add_action("test_game_action")
	var e := InputEventKey.new()
	e.physical_keycode = KEY_X
	InputMap.action_add_event("test_game_action", e)
	check("default key skips keys the game uses", mod_script.default_key() == "z", mod_script.default_key())
	var mod := make_mod()
	check("the mod uses that default", mod.current_key() == "z")
	drop(mod)
	InputMap.erase_action("test_game_action")
	check("x when the game leaves it free", mod_script.default_key() == "x")


func _case_pulse() -> void:
	var mod := make_mod()
	check("fires with a camera", mod.fire())
	var found := pulses()
	check("one pulse quad under the camera", found.size() == 1 and found[0].get_parent() == camera)
	var mat: ShaderMaterial = found[0].material_override
	check("pulse starts where the camera is", mat.get_shader_parameter("origin").is_equal_approx(camera.global_position))
	check("cooldown blocks a second pulse", not mod.fire())
	mod.tick(0.5)
	var r: float = mat.get_shader_parameter("radius")
	check("ring grows at its speed", is_equal_approx(r, mod_script.SPEED * 0.5), str(r))
	check("echo ring trails it", is_equal_approx(float(mat.get_shader_parameter("echo_radius")),
		mod_script.SPEED * (0.5 - mod_script.ECHO_LAG)))
	check("fade is full near the start", is_equal_approx(float(mat.get_shader_parameter("fade")), 1.0))
	check("fade reaches 0 past the range", mod_script.fade_at(400.0, 300.0) == 0.0 and mod_script.fade_at(100.0, 300.0) == 1.0)
	mod.tick(1.0)
	check("a new pulse after the cooldown replaces the old one", mod.fire() and pulses().size() == 1)
	for i in 60:
		mod.tick(0.1)
	await process_frame
	check("the pulse ends by itself", pulses().is_empty() and mod.pulse == null)
	drop(mod)


func _case_camera_goes_away() -> void:
	var mod := make_mod()
	mod.fire()
	drop(camera)
	await process_frame
	mod.tick(0.1)
	check("pulse forgotten when its camera goes", mod.pulse == null)
	check("no camera, no pulse", not mod.fire())
	camera = make_camera()
	drop(mod)


func _case_input_and_sound() -> void:
	var samples: PackedFloat32Array = mod_script.ping_samples()
	var peak := 0.0
	for v in samples:
		peak = maxf(peak, absf(v))
	check("ping is made in code", samples.size() > 20000 and peak > 0.2 and peak <= 1.0)
	var mod := make_mod()
	mod.key_id = "g"
	mod._input(key(KEY_H))
	check("other keys do nothing", pulses().is_empty())
	mod._input(key(KEY_G))
	check("the key fires a pulse", pulses().size() == 1)
	var pings := mod.find_children("*", "AudioStreamPlayer", true, false)
	check("a ping plays", pings.size() == 1 and pings[0].stream is AudioStreamWAV)
	drop(mod)
	await process_frame
	check("pulse removed with the mod", pulses().is_empty())


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var mod := make_mod()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var checks := box.find_children("*", "CheckBox", true, false)
	check("card controls", picks.size() == 3 and checks.size() == 2)
	picks[0].item_selected.emit(3)
	picks[1].item_selected.emit(1)
	picks[2].item_selected.emit(2)
	checks[0].toggled.emit(false)
	checks[1].toggled.emit(false)
	var other := make_mod()
	check("settings saved and read back", other.key_id == "n" and other.color_id == "magenta"
		and other.range_id == "huge" and not other.grid and not other.sound)
	other.fire()
	var mat: ShaderMaterial = pulses()[0].material_override
	check("pulse uses the settings", is_equal_approx(float(mat.get_shader_parameter("reach")), 600.0)
		and float(mat.get_shader_parameter("grid")) == 0.0)
	check("no ping with sound off", other.find_children("*", "AudioStreamPlayer", true, false).is_empty())
	drop(other)
	drop(mod)
	box.queue_free()
	DirAccess.remove_absolute(SETTINGS)


func _case_exit_tree() -> void:
	var mod := make_mod()
	mod.fire()
	root.remove_child(mod)
	await process_frame
	check("leaving the tree removes the pulse", pulses().is_empty())
	mod.free()
