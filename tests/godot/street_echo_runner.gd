extends SceneTree
# Headless tests for street_echo/main.gd with a fake `hood` API, test audio
# buses named like the game's ("Sfx", "Ambience", "Music") and walls made of
# physics boxes. Time is advanced by calling the mod's tick(). The settings
# file is real. Run by tests/test_street_echo.py, which copies this file and
# main.gd into a temporary Godot project. Prints one "PASS <name>" or
# "FAIL <name>: <why>" line per case, then "DONE <failures>", and exits 1 if
# any case failed.

const SETTINGS := "user://mod_settings/street_echo.cfg"
const MARK := "street_echo"


class Hood:
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


var failures := 0
var mod_script: Script
var camera: Camera3D
var walls: Array = []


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


func settings(enabled := true, strength := 70, sounds := "effects", echoes := true) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("echo", "enabled", enabled)
	cfg.set_value("echo", "strength", strength)
	cfg.set_value("echo", "sounds", sounds)
	cfg.set_value("echo", "echoes", echoes)
	cfg.save(SETTINGS)


func make_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_echo"})
	mod.set_physics_process(false)
	return mod


func drop(node: Node) -> void:
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()


## A box wall of [param size] centred at [param pos].
func wall(pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)
	body.global_position = pos
	walls.append(body)
	return body


func clear_walls() -> void:
	for w in walls:
		drop(w)
	walls.clear()


func settle() -> void:
	await physics_frame
	await physics_frame


func measure_here() -> Dictionary:
	return mod_script.measure(camera.get_world_3d().direct_space_state, camera.global_position,
		mod_script.riders(camera))


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	for bus in ["Sfx", "Ambience", "Music"]:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
	camera = Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.global_position = Vector3(0, 1.7, 0)
	await process_frame
	_case_directions()
	await _case_places()
	await _case_riders()
	_case_targets()
	await _case_buses()
	await _case_glide()
	await _case_settings_card()
	await _case_exit_tree()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures else 0)


func _case_directions() -> void:
	var dirs: Array = mod_script.directions()
	var unit := dirs.all(func(d): return absf(d.length() - 1.0) < 0.001)
	check("13 ray directions", dirs.size() == 13 and unit and dirs[12] == Vector3.UP)


func _case_places() -> void:
	clear_walls()
	await settle()
	var open := measure_here()
	check("open ground: no walls", open["around"] == 0.0 and open["roof"] < 0.0, str(open))
	check("open ground is named", mod_script.place_name(open) == "open ground")
	# An alley: tall walls 4 m to each side, running along z.
	wall(Vector3(-4.5, 10, 0), Vector3(1, 20, 200))
	wall(Vector3(4.5, 10, 0), Vector3(1, 20, 200))
	await settle()
	var alley := measure_here()
	check("an alley: walls on most sides", alley["around"] > 0.6 and alley["mean"] < 10.0, str(alley))
	check("an alley is named", mod_script.place_name(alley) == "an alley", mod_script.place_name(alley))
	wall(Vector3(0, 7, 0), Vector3(10, 1, 200))
	await settle()
	var tunnel := measure_here()
	check("a tunnel: a roof overhead", tunnel["roof"] > 0.0 and tunnel["roof"] < 6.0, str(tunnel))
	check("a tunnel is named", mod_script.place_name(tunnel) == "a tunnel or a room")
	check("a tunnel is more closed in than an alley", mod_script.enclosure(tunnel) >= mod_script.enclosure(alley))
	clear_walls()
	# A square: low buildings 35 m off on two sides.
	wall(Vector3(-35, 5, 0), Vector3(2, 10, 200))
	wall(Vector3(35, 5, 0), Vector3(2, 10, 200))
	await settle()
	var square := measure_here()
	check("a square: walls far off", square["far"] > 30.0 and square["around"] > 0.0 and square["around"] < 0.6, str(square))
	clear_walls()
	await settle()


func _case_riders() -> void:
	# The camera rides in a body with a collider all round it: the rays pass through.
	var body := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3, 3, 3)
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)
	body.global_position = Vector3(0, 1.7, 0)
	camera.reparent(body, false)
	camera.position = Vector3.ZERO
	await settle()
	check("riders found", mod_script.riders(camera).size() == 1)
	check("the rays pass through your own body", measure_here()["around"] == 0.0, str(measure_here()))
	camera.reparent(root, true)
	drop(body)
	await settle()


func _case_targets() -> void:
	var open: Dictionary = mod_script.target_for({"around": 0.0, "mean": 0.0, "far": 0.0, "roof": -1.0}, 0.7, true)
	check("open ground stays dry", open["wet"] < 0.01 and open["echo_db"] <= mod_script.SILENT_DB, str(open))
	var alley := {"around": 0.85, "mean": 6.0, "far": 9.0, "roof": -1.0}
	var a: Dictionary = mod_script.target_for(alley, 0.7, true)
	check("an alley rings", a["wet"] > 0.2, str(a))
	var b: Dictionary = mod_script.target_for(alley, 1.0, true)
	check("strength makes it wetter", b["wet"] > a["wet"])
	var hall: Dictionary = mod_script.target_for({"around": 0.9, "mean": 38.0, "far": 45.0, "roof": 20.0}, 0.7, true)
	check("a big space is a bigger room", hall["room"] > a["room"] and hall["predelay"] > a["predelay"])
	var sq := {"around": 0.5, "mean": 36.0, "far": 40.0, "roof": -1.0}
	var s: Dictionary = mod_script.target_for(sq, 0.7, true)
	check("a square echoes back", s["echo_db"] > -20.0, str(s))
	check("the echo comes back as late as the walls are far",
		absf(s["echo_ms"] - 2.0 * 40.0 / 343.0 * 1000.0) < 1.0, str(s["echo_ms"]))
	var off: Dictionary = mod_script.target_for(sq, 0.7, false)
	check("echoes off: no echo", off["echo_db"] <= mod_script.SILENT_DB)


func _case_buses() -> void:
	settings(true, 70, "effects")
	var mod := make_mod()
	mod.tick(0.1)
	check("on the effects buses", mod_script.effects_on("Sfx") == 2 and mod_script.effects_on("Ambience") == 2
		and mod_script.effects_on("Master") == 0 and mod_script.effects_on("Music") == 0,
		"%d %d %d" % [mod_script.effects_on("Sfx"), mod_script.effects_on("Ambience"), mod_script.effects_on("Master")])
	var sfx := AudioServer.get_bus_index("Sfx")
	var last := AudioServer.get_bus_effect(sfx, AudioServer.get_bus_effect_count(sfx) - 1)
	check("the reverb comes last", last is AudioEffectReverb)
	mod.target_id = "all"
	mod._save_settings()
	mod._reload_in = 0.0
	mod.tick(0.1)
	check("everything: on Master only", mod_script.effects_on("Master") == 2 and mod_script.effects_on("Sfx") == 0)
	# The game rebuilds its buses: the effects go back on.
	AudioServer.remove_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1)
	mod.tick(0.1)
	check("put back after the game removes them", mod_script.effects_on("Master") == 2)
	# A stray left by an earlier copy of the mod is taken off.
	var stray := AudioEffectReverb.new()
	stray.set_meta(MARK, true)
	AudioServer.add_bus_effect(AudioServer.get_bus_index("Music"), stray)
	mod.tick(0.1)
	check("strays from an earlier copy are taken off", mod_script.effects_on("Music") == 0)
	mod.enabled = false
	mod._save_settings()
	mod._reload_in = 0.0
	mod.tick(0.1)
	check("off: every effect taken off", mod_script.effects_on("Master") == 0 and mod_script.effects_on("Sfx") == 0)
	settings(true, 70, "effects")
	mod._reload_in = 0.0
	mod.tick(0.1)
	check("back on", mod_script.effects_on("Sfx") == 2)
	drop(mod)
	await process_frame


func _case_glide() -> void:
	settings(true, 100, "effects")
	var mod := make_mod()
	wall(Vector3(-4.5, 10, 0), Vector3(1, 20, 200))
	wall(Vector3(4.5, 10, 0), Vector3(1, 20, 200))
	await settle()
	mod.tick(0.02)
	var goal: float = mod.goal["wet"]
	check("the alley is heard", goal > 0.2 and mod.place == "an alley", "%s %s" % [goal, mod.place])
	var first: float = mod.reverb.wet
	check("it glides in, not jumps", first > 0.0 and first < goal * 0.2, str(first))
	for i in 100:
		mod.tick(0.05)
	check("then gets there", absf(mod.reverb.wet - goal) < 0.01, "%s %s" % [mod.reverb.wet, goal])
	clear_walls()
	await settle()
	mod._measure_in = 0.0
	for i in 100:
		mod.tick(0.05)
	check("and fades out in the open", mod.reverb.wet < 0.01, str(mod.reverb.wet))
	drop(mod)
	await process_frame


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var mod := make_mod()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	check("card controls", checks.size() == 2 and sliders.size() == 1 and picks.size() == 1)
	sliders[0].value = 40
	picks[0].item_selected.emit(1)
	checks[1].toggled.emit(false)
	checks[0].toggled.emit(false)
	var other := make_mod()
	check("settings saved and read back", not other.enabled and other.strength == 40
		and other.target_id == "all" and not other.echoes)
	mod.enabled = true
	mod._reload_in = 10.0
	mod._measure_in = 0.0
	mod.tick(0.1)
	check("the card says where you are", mod._place_label.text == "Right now you're in open ground.", mod._place_label.text)
	drop(other)
	drop(mod)
	box.queue_free()
	await process_frame


func _case_exit_tree() -> void:
	settings(true, 70, "effects")
	var mod := make_mod()
	mod.tick(0.1)
	check("on before leaving", mod_script.effects_on("Sfx") == 2)
	root.remove_child(mod)
	check("leaving the tree takes the effects off", mod_script.effects_on("Sfx") == 0 and mod_script.effects_on("Ambience") == 0)
	mod.free()
