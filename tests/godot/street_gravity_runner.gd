extends SceneTree
# Headless tests for street_gravity/main.gd with a fake `hood` API. Uses the
# real physics server (the main window's world, SubViewports with their own
# world, Area3D nodes) and the real project setting and settings file. Run by
# tests/test_street_gravity.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_gravity.cfg"
const SETTING := "physics/3d/default_gravity"
const META := "street_gravity_original"
# The game's gravity: unusual values, and different for the setting and the
# world, so a restore that only resets to Godot's defaults (or mixes the two
# up) would be caught. Both are exact in 32-bit floats.
const GAME_SETTING := 12.5
const GAME_WORLD := 11.25
const AREA_GRAVITY := 20.0
const GRAVITY := PhysicsServer3D.AREA_PARAM_GRAVITY


class Hood:
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


var failures := 0
var mod_script: Script


func _initialize() -> void:
	mod_script = load("res://main.gd")
	_run()


func check(name: String, ok: bool, why := "") -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func settings(preset: String, custom := 50) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var f := FileAccess.open(SETTINGS, FileAccess.WRITE)
	f.store_string("[gravity]\npreset=\"%s\"\ncustom=%d\n" % [preset, custom])
	f.close()


func k(preset: String, custom := 50) -> float:
	return mod_script.factor(preset, custom)


func approx(a: float, b: float) -> bool:
	return absf(a - b) <= 0.0001 * maxf(1.0, absf(b))


func world_gravity(world: World3D = null) -> float:
	if world == null:
		world = root.find_world_3d()
	return PhysicsServer3D.area_get_param(world.space, GRAVITY)


func setting() -> float:
	return ProjectSettings.get_setting(SETTING)


## Put the game's gravity in place, as the game would have it.
func game_gravity() -> void:
	ProjectSettings.set_setting(SETTING, GAME_SETTING)
	PhysicsServer3D.area_set_param(root.find_world_3d().space, GRAVITY, GAME_WORLD)


## The world and the setting are the game's values times m.
func scaled(m: float) -> bool:
	return approx(world_gravity(), GAME_WORLD * m) and approx(setting(), GAME_SETTING * m)


## The game's values exactly.
func normal() -> bool:
	return world_gravity() == GAME_WORLD and setting() == GAME_SETTING


func describe() -> String:
	return "world=%s setting=%s" % [world_gravity(), setting()]


func start_mod(hood := Hood.new()) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "street_gravity"})
	return mod


func add(n: Node) -> void:
	root.add_child(n)
	await process_frame
	await process_frame


func make_area(gravity: float, mode := Area3D.SPACE_OVERRIDE_REPLACE) -> Area3D:
	var a := Area3D.new()
	a.gravity_space_override = mode
	a.gravity = gravity
	return a


func cleanup(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	await process_frame
	await process_frame


func _run() -> void:
	await process_frame
	game_gravity()
	_preset_table()
	_factors()
	await _each_preset_live()
	await _custom_live()
	await _no_compounding()
	await _restore_normal_and_exit()
	await _later_worlds()
	await _areas()
	await _game_sets_gravity()
	await _settings_load_save()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _preset_table() -> void:
	var p: Dictionary = mod_script.PRESETS
	check("the five presets are offered in order", p.keys() == ["normal", "light", "moon", "heavy", "custom"], str(p.keys()))
	check("Normal is the game's gravity", k("normal") == 1.0)
	check("Light is about 0.6x", is_equal_approx(k("light"), 0.6))
	check("Moon is about 0.17x", is_equal_approx(k("moon"), 0.17))
	check("Heavy is about 1.6x", is_equal_approx(k("heavy"), 1.6))
	check("Normal is the default", mod_script.DEFAULT_PRESET == "normal")


func _factors() -> void:
	check("Custom uses the slider", is_equal_approx(k("custom", 35), 0.35) and is_equal_approx(k("custom", 200), 2.0))
	check("Custom is held between 0.1x and 2.0x", is_equal_approx(k("custom", 0), 0.1) and is_equal_approx(k("custom", 900), 2.0))
	check("an unknown preset is the game's gravity", k("rocket") == 1.0)


func _each_preset_live() -> void:
	for id in ["light", "moon", "heavy"]:
		settings(id)
		var mod := start_mod()
		await process_frame
		check("%s: the world and the project setting are scaled" % id, scaled(k(id)), describe())
		await cleanup([mod])
		check("%s: the game's gravity is back exactly afterwards" % id, normal(), describe())
	DirAccess.remove_absolute(SETTINGS)


func _custom_live() -> void:
	settings("custom", 150)
	var mod := start_mod()
	await process_frame
	check("Custom at 1.5x scales the world and the setting", scaled(1.5), describe())
	settings("custom", 100)
	mod._reload_if_changed()
	check("Custom at 1.0x is the game's gravity exactly", normal(), describe())
	await cleanup([mod])
	DirAccess.remove_absolute(SETTINGS)


func _no_compounding() -> void:
	settings("moon")
	var mod := start_mod()
	await process_frame
	for i in 3:
		mod.apply()
		mod._poll()
		await process_frame
	check("applying again never multiplies twice", scaled(k("moon")), describe())
	settings("heavy")
	mod._reload_if_changed()
	check("switching presets scales the game's gravity, not on top", scaled(k("heavy")), describe())
	settings("light")
	mod._reload_if_changed()
	mod.apply()
	check("and again", scaled(k("light")), describe())
	await cleanup([mod])
	check("everything comes back exactly afterwards", normal(), describe())
	DirAccess.remove_absolute(SETTINGS)


func _restore_normal_and_exit() -> void:
	settings("heavy")
	var mod := start_mod()
	await process_frame
	check("Heavy in game", scaled(k("heavy")), describe())
	settings("normal")
	mod._reload_if_changed()
	check("Normal restores the game's gravity exactly", normal(), describe())
	settings("moon")
	mod._reload_if_changed()
	check("switching back on scales again", scaled(k("moon")), describe())
	root.remove_child(mod)  # the mod is turned off or removed
	check("when the mod leaves the tree the game's gravity comes back exactly", normal(), describe())
	var vp := SubViewport.new()
	vp.own_world_3d = true
	await add(vp)
	check("once out of the tree it scales nothing new", world_gravity(vp.find_world_3d()) == GAME_SETTING, str(world_gravity(vp.find_world_3d())))
	root.add_child(mod)
	await process_frame
	check("added back, it scales again", scaled(k("moon"))
		and approx(world_gravity(vp.find_world_3d()), GAME_SETTING * k("moon")), describe())
	mod.queue_free()
	await process_frame
	check("when the mod is freed the game's gravity comes back exactly", normal()
		and world_gravity(vp.find_world_3d()) == GAME_SETTING, describe())
	await cleanup([vp])
	DirAccess.remove_absolute(SETTINGS)


func _later_worlds() -> void:
	settings("moon")
	var mod := start_mod()
	await process_frame
	# A scene with its own world, loaded while the mod is on: its world starts
	# from the (already scaled) project setting.
	var vp := SubViewport.new()
	vp.own_world_3d = true
	await add(vp)
	var own := vp.find_world_3d()
	check("a world loaded later gets the gravity, scaled once from the game's setting",
		approx(world_gravity(own), GAME_SETTING * k("moon")), str(world_gravity(own)))
	# A world the game made earlier, given to a viewport later.
	var made := World3D.new()
	PhysicsServer3D.area_set_param(made.space, GRAVITY, 7.5)
	var vp2 := SubViewport.new()
	await add(vp2)
	vp2.world_3d = made
	check("the watcher runs about once a second", mod.get_node_or_null("WatchGravity") is Timer
		and is_equal_approx(mod.get_node("WatchGravity").wait_time, 1.0) and not mod.get_node("WatchGravity").is_stopped())
	mod._poll()
	check("a world given to a viewport later is scaled within a second",
		approx(world_gravity(made), 7.5 * k("moon")), str(world_gravity(made)))
	await cleanup([mod])
	check("leaving puts every later world back exactly", normal() and world_gravity(own) == GAME_SETTING
		and world_gravity(made) == 7.5, "%s own=%s made=%s" % [describe(), world_gravity(own), world_gravity(made)])
	await cleanup([vp, vp2])
	DirAccess.remove_absolute(SETTINGS)


func _areas() -> void:
	var early := make_area(AREA_GRAVITY)
	await add(early)
	var plain := make_area(9.0, Area3D.SPACE_OVERRIDE_DISABLED)
	await add(plain)
	settings("heavy")
	var mod := start_mod()
	await process_frame
	check("an area with its own gravity is scaled", approx(early.gravity, AREA_GRAVITY * k("heavy")), str(early.gravity))
	check("an area that uses the world's gravity is left alone", plain.gravity == 9.0 and not plain.has_meta(META))
	var late := make_area(AREA_GRAVITY, Area3D.SPACE_OVERRIDE_COMBINE)
	await add(late)
	check("an area loaded later is scaled", approx(late.gravity, AREA_GRAVITY * k("heavy")), str(late.gravity))
	mod._poll()
	mod.apply()
	check("areas are never scaled twice", approx(early.gravity, AREA_GRAVITY * k("heavy"))
		and approx(late.gravity, AREA_GRAVITY * k("heavy")), "%s %s" % [early.gravity, late.gravity])
	settings("light")
	mod._reload_if_changed()
	check("a new preset scales the area's own gravity", approx(early.gravity, AREA_GRAVITY * k("light")), str(early.gravity))
	settings("normal")
	mod._reload_if_changed()
	check("Normal puts areas back exactly", early.gravity == AREA_GRAVITY and late.gravity == AREA_GRAVITY
		and not early.has_meta(META) and not late.has_meta(META), "%s %s" % [early.gravity, late.gravity])
	settings("moon")
	mod._reload_if_changed()
	await cleanup([mod])
	check("leaving puts areas back exactly", early.gravity == AREA_GRAVITY and late.gravity == AREA_GRAVITY
		and normal(), "%s %s" % [early.gravity, late.gravity])
	await cleanup([early, plain, late])
	DirAccess.remove_absolute(SETTINGS)


func _game_sets_gravity() -> void:
	settings("light")
	var mod := start_mod()
	await process_frame
	var area := make_area(AREA_GRAVITY)
	await add(area)
	# The game sets its own gravity while the mod is on.
	PhysicsServer3D.area_set_param(root.find_world_3d().space, GRAVITY, 6.0)
	ProjectSettings.set_setting(SETTING, 8.0)
	area.gravity = 4.0
	mod._poll()
	check("a gravity the game sets is scaled once", approx(world_gravity(), 6.0 * k("light"))
		and approx(setting(), 8.0 * k("light")) and approx(area.gravity, 4.0 * k("light")),
		"%s area=%s" % [describe(), area.gravity])
	mod._poll()
	check("and stays scaled once", approx(world_gravity(), 6.0 * k("light")) and approx(area.gravity, 4.0 * k("light")), describe())
	await cleanup([mod])
	check("leaving puts back the game's latest gravity", world_gravity() == 6.0 and setting() == 8.0 and area.gravity == 4.0,
		"%s area=%s" % [describe(), area.gravity])
	await cleanup([area])
	game_gravity()
	DirAccess.remove_absolute(SETTINGS)


func _settings_load_save() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults without a settings file: Normal, Custom at 0.5x", m0.preset == "normal" and m0.custom == 50)
	settings("moon", 80)
	m0._load_settings()
	check("saved settings are loaded", m0.preset == "moon" and m0.custom == 80)
	settings("rocket", 900)
	m0._load_settings()
	check("an unknown preset falls back to Normal and Custom is held at 2.0x", m0.preset == "normal" and m0.custom == 200)
	settings("custom", 1)
	m0._load_settings()
	check("Custom is held at 0.1x at the low end", m0.custom == 10)
	m0.preset = "custom"
	m0.custom = 135
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("gravity", "preset") == "custom"
		and cfg.get_value("gravity", "custom") == 135)
	m0.free()
	var hood := Hood.new()
	var mod := start_mod(hood)
	await process_frame
	check("the live mod uses the saved settings", scaled(1.35), describe())
	check("the mod logs that it is ready", hood.logs.any(func(m): return "Street Gravity ready" in m), str(hood.logs))
	settings("normal")  # saved by another copy of the card
	mod._poll()
	check("settings saved elsewhere apply within a second", normal(), describe())
	await cleanup([mod])
	DirAccess.remove_absolute(SETTINGS)


func _card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var mod := start_mod()
	await process_frame
	check("Normal by default: nothing changes", normal(), describe())
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card has a gravity list with five presets and a Custom slider", picks.size() == 1 and sliders.size() == 1
		and picks[0].item_count == 5, "picks=%d sliders=%d" % [picks.size(), sliders.size()])
	check("the card says co-op players should match the host",
		box.find_children("*", "Label", true, false).any(func(l): return "host" in l.text))
	if picks.size() == 1 and sliders.size() == 1:
		var pick: OptionButton = picks[0]
		var slider: HSlider = sliders[0]
		check("the card shows Normal, with the slider from 0.1x to 2.0x at 0.5x",
			pick.get_item_text(pick.selected) == "Normal (the game's gravity)"
			and slider.value == 50 and slider.min_value == 10 and slider.max_value == 200)
		pick.select(2)
		pick.item_selected.emit(2)
		check("picking Moon scales gravity at once", scaled(k("moon")), describe())
		slider.value = 150
		check("moving the slider picks Custom and applies at once", scaled(1.5)
			and pick.get_item_text(pick.selected) == "Custom", describe())
		check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "1.50x"))
		var cfg := ConfigFile.new()
		check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("gravity", "preset") == "custom"
			and cfg.get_value("gravity", "custom") == 150)
		pick.select(0)
		pick.item_selected.emit(0)
		check("picking Normal restores the game's gravity at once", normal(), describe())
		var mod2: Node = mod_script.new()
		var box2 := VBoxContainer.new()
		root.add_child(box2)
		mod2._mod_settings(box2, Hood.new())
		var pick2: OptionButton = box2.find_children("*", "OptionButton", true, false)[0]
		var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
		check("a new card shows the saved settings", pick2.selected == 0 and slider2.value == 150)
		mod2.free()
		box2.free()
	box.free()
	await cleanup([mod])
	check("nothing is left changed at the end", normal(), describe())
	DirAccess.remove_absolute(SETTINGS)
