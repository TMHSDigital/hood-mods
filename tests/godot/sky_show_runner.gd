extends SceneTree
# Headless tests for sky_show/main.gd with a fake `hood` API and a fake game
# clock. Time is advanced by calling the mod's tick(), so the tests never
# wait. The settings file is real. Run by tests/test_sky_show.py, which copies
# this file and main.gd into a temporary Godot project. Prints one
# "PASS <name>" or "FAIL <name>: <why>" line per case, then "DONE <failures>",
# and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/sky_show.cfg"
const MARK := "sky_show"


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


func settings(mode := "always", size := "festival", volume := 80) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("show", "mode", mode)
	cfg.set_value("show", "size", size)
	cfg.set_value("show", "volume", volume)
	cfg.save(SETTINGS)


func make_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "sky_show"})
	mod.set_process(false)
	mod.gameplay_only = false
	mod.rng.seed = 1234
	return mod


func drop(node: Node) -> void:
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


func run_for(mod: Node, seconds: float, dt := 0.1) -> int:
	var most := 0
	var t := 0.0
	while t < seconds - 0.0001:
		mod.tick(dt)
		most = maxi(most, mod.live())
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
	await process_frame
	_case_default_key()
	_case_sounds()
	await _case_when()
	await _case_show()
	await _case_launch_ahead_and_burst()
	await _case_no_camera()
	await _case_settings_card()
	await _case_exit_tree()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures else 0)


func _case_default_key() -> void:
	InputMap.add_action("test_game_action")
	var e := InputEventKey.new()
	e.keycode = KEY_O
	InputMap.action_add_event("test_game_action", e)
	check("default key skips keys the game uses", mod_script.default_key() == "i", mod_script.default_key())
	InputMap.erase_action("test_game_action")
	check("o when the game leaves it free", mod_script.default_key() == "o")


func _case_sounds() -> void:
	for pair in [["boom", mod_script.boom_samples()], ["whistle", mod_script.whistle_samples()],
			["crackle", mod_script.crackle_samples()]]:
		var peak := 0.0
		for v in pair[1]:
			peak = maxf(peak, absf(v))
		check("%s is made in code" % pair[0], pair[1].size() > 10000 and peak > 0.1 and peak <= 1.0, str(peak))


func _case_when() -> void:
	check("night hours", mod_script.is_night(22) and mod_script.is_night(0) and mod_script.is_night(4)
		and not mod_script.is_night(5) and not mod_script.is_night(13) and mod_script.is_night(20))
	settings("night")
	var mod := make_mod()
	check("no clock found: night shows go up anyway", mod.show_time())
	var clock := Clock.new()
	root.add_child(clock)
	clock.hour = 13
	check("not by day", not mod.show_time())
	clock.hour = 23
	check("at night", mod.show_time())
	mod.mode = "key"
	check("key mode never by itself", not mod.show_time())
	mod.mode = "always"
	clock.hour = 13
	check("always mode by day too", mod.show_time())
	drop(clock)
	drop(mod)


func _case_show() -> void:
	settings("always", "finale")
	var mod := make_mod()
	mod.tick(0.01)
	var launched: bool = mod.launch_around(camera)
	var rocket: Node3D = mod.rockets[0]["node"] if launched else null
	var d := Vector2(rocket.global_position.x, rocket.global_position.z).distance_to(
		Vector2(camera.global_position.x, camera.global_position.z)) if launched else -1.0
	check("rockets go up from the streets around you", d >= mod_script.NEAR - 0.01 and d <= mod_script.FAR + 0.01, str(d))
	var most := run_for(mod, 6.0)
	check("a show goes up", most > 0 and mod.container != null and mod.container.get_parent() == camera.get_viewport())
	check("bursts and flashes", named(mod, "Burst").size() > 0 or named(mod, "Flash").size() > 0)
	check("never more than the cap", run_for(mod, 30.0) <= mod_script.MAX_LIVE)
	check("sounds play in the world", named(mod, "SkyShowSound").size() > 0)
	mod.mode = "key"
	mod._save_settings()
	run_for(mod, 8.0)
	check("the show ends in key mode", mod.live() == 0 and named(mod, "Burst").is_empty()
		and named(mod, "Rocket").is_empty() and named(mod, "Flash").is_empty())
	drop(mod)


func _case_launch_ahead_and_burst() -> void:
	settings("key", "festival")
	var mod := make_mod()
	camera.global_position = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	check("the key launches a rocket", mod.launch_ahead() and mod.rockets.size() == 1)
	var pos: Vector3 = mod.rockets[0]["node"].global_position
	check("120 m ahead of you", pos.is_equal_approx(Vector3(0, -3, -120)), str(pos))
	mod.rockets[0]["kind"] = "crackle"
	var start_y := pos.y
	var top := start_y
	while not mod.rockets.is_empty():
		top = mod.rockets[0]["node"].global_position.y
		mod.tick(0.05)
	check("it bursts high up", top - start_y > 40.0 and top - start_y < mod_script.MAX_HEIGHT + 1.0, str(top - start_y))
	check("burst and flash", named(mod, "Burst").size() == 1 and named(mod, "Flash").size() == 1)
	var booms: Array = mod.pending_sounds.filter(func(s): return s["id"] == "boom")
	check("the boom comes late, as far away as it was", booms.size() == 1
		and absf(booms[0]["at"] - camera.global_position.distance_to(booms[0]["pos"]) / 343.0) < 0.06)
	var crackle: Array = named(mod, "Crackle")
	check("a crackling star waits", crackle.size() == 1 and not crackle[0].emitting)
	run_for(mod, 1.0, 0.05)
	check("then crackles", crackle[0].emitting)
	var flash: OmniLight3D = named(mod, "Flash")[0] if not named(mod, "Flash").is_empty() else null
	check("the flash fades", flash == null or flash.light_energy < mod_script.FLASH_ENERGY * 0.05)
	mod.volume = 0
	var before := named(mod, "SkyShowSound").size()
	mod.launch_ahead()
	check("no sound at volume 0", named(mod, "SkyShowSound").size() == before)
	drop(mod)


func _case_no_camera() -> void:
	settings("always", "finale")
	var mod := make_mod()
	run_for(mod, 5.0)
	var box: Node3D = mod.container
	drop(camera)
	await process_frame
	mod.tick(0.1)
	await process_frame
	check("no camera: the show is cleared", mod.container == null and not is_instance_valid(box))
	check("no camera: the key does nothing", not mod.launch_ahead())
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	await process_frame
	drop(mod)


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var mod := make_mod()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card controls", picks.size() == 3 and sliders.size() == 1)
	picks[0].item_selected.emit(1)
	picks[1].item_selected.emit(2)
	picks[2].item_selected.emit(2)
	sliders[0].value = 40
	var other := make_mod()
	check("settings saved and read back", other.mode == "always" and other.size_id == "finale"
		and other.key_id == "t" and other.volume == 40)
	var e := InputEventKey.new()
	e.keycode = KEY_T
	e.pressed = true
	other._input(e)
	check("the chosen key launches", other.rockets.size() == 1)
	drop(other)
	drop(mod)
	box.queue_free()


func _case_exit_tree() -> void:
	settings("always", "finale")
	var mod := make_mod()
	run_for(mod, 4.0)
	var box: Node3D = mod.container
	root.remove_child(mod)
	await process_frame
	check("leaving the tree clears the show", not is_instance_valid(box))
	mod.free()
