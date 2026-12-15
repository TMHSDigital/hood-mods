extends SceneTree
# Headless tests for street_grade/main.gd. Fake game Environments sit on
# WorldEnvironment nodes, cameras and the world; the settings file is real.
# Run by tests/test_street_grade.py. Prints PASS/FAIL lines, then "DONE <failures>".

const SETTINGS := "user://mod_settings/street_grade.cfg"
const META := "street_grade_original"

class UI:
	var toasts := []
	func toast(text, kind):
		toasts.append([text, kind])

class Hood:
	var ui := UI.new()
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


func write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func settings(preset: String, intensity: int) -> void:
	write_text(SETTINGS, "[grade]\npreset=\"%s\"\nintensity=%d\n" % [preset, intensity])


## A game Environment with adjustments off and unusual stored values, so a
## restore that only resets to defaults would be caught.
func game_env() -> Environment:
	var e := Environment.new()
	e.adjustment_enabled = false
	e.adjustment_brightness = 1.3
	e.adjustment_contrast = 0.7
	e.adjustment_saturation = 0.55
	return e


## A game Environment that already uses adjustments.
func graded_game_env() -> Environment:
	var e := Environment.new()
	e.adjustment_enabled = true
	e.adjustment_brightness = 0.8
	e.adjustment_contrast = 1.2
	e.adjustment_saturation = 0.9
	return e


func values(e: Environment) -> Array:
	return [e.adjustment_enabled, e.adjustment_brightness, e.adjustment_contrast,
		e.adjustment_saturation, e.adjustment_color_correction]


func near(e: Environment, b: float, c: float, s: float) -> bool:
	return e.adjustment_enabled and is_equal_approx(e.adjustment_brightness, b) \
		and is_equal_approx(e.adjustment_contrast, c) and is_equal_approx(e.adjustment_saturation, s)


func describe(e: Environment) -> String:
	return str(values(e))


func tint_top(e: Environment) -> Color:
	var t = e.adjustment_color_correction
	if t is GradientTexture1D and t.gradient != null:
		return t.gradient.get_color(t.gradient.get_point_count() - 1)
	return Color(0, 0, 0, 0)


func start_mod(hood := Hood.new()) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "street_grade"})
	return mod


func world_env(e: Environment) -> WorldEnvironment:
	var w := WorldEnvironment.new()
	w.environment = e
	return w


func add(n: Node) -> void:
	root.add_child(n)
	await process_frame
	await process_frame


func cleanup(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	await process_frame
	await process_frame


func _run() -> void:
	await process_frame
	_preset_table()
	await _each_preset_live()
	_blending()
	await _intensity_live()
	await _later_environments()
	await _restore_off_and_exit()
	await _shared_environment()
	await _game_correction_kept()
	await _settings_load_save()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _preset_table() -> void:
	var p: Dictionary = mod_script.PRESETS
	check("the five presets are offered in order", p.keys() == ["off", "vivid", "noir", "sunset", "night_neon"], str(p.keys()))
	check("Vivid is punchy: more saturation and contrast", p.vivid.saturation > 1.3 and p.vivid.contrast > 1.0 and p.vivid.tint == Color.WHITE)
	check("Noir is near black and white with high contrast", p.noir.saturation < 0.15 and p.noir.contrast >= 1.3)
	check("Sunset is warm, a little brighter and soft",
		p.sunset.brightness > 1.0 and p.sunset.contrast < 1.0 and p.sunset.tint.r > p.sunset.tint.b)
	check("Night Neon is cool, saturated and slightly darker",
		p.night_neon.brightness < 1.0 and p.night_neon.saturation > 1.0 and p.night_neon.tint.b > p.night_neon.tint.r)


func _each_preset_live() -> void:
	var p: Dictionary = mod_script.PRESETS
	for id in ["vivid", "noir", "sunset", "night_neon"]:
		settings(id, 100)
		var e := game_env()
		var w := world_env(e)
		await add(w)
		var mod := start_mod()
		await process_frame
		check("%s at 100%%: the environment gets the preset's values" % id,
			near(e, p[id].brightness, p[id].contrast, p[id].saturation), describe(e))
		var tinted: bool = p[id].tint != Color.WHITE
		check("%s: %s" % [id, "a colour tint is applied" if tinted else "no colour tint"],
			tint_top(e).is_equal_approx(p[id].tint) if tinted else e.adjustment_color_correction == null, describe(e))
		await cleanup([w, mod])
	DirAccess.remove_absolute(SETTINGS)


func _blending() -> void:
	var p: Dictionary = mod_script.PRESETS
	var off := {"adjustment_enabled": false, "adjustment_brightness": 1.3, "adjustment_contrast": 0.7,
		"adjustment_saturation": 0.55, "adjustment_color_correction": null}
	var on := {"adjustment_enabled": true, "adjustment_brightness": 0.8, "adjustment_contrast": 1.2,
		"adjustment_saturation": 0.9, "adjustment_color_correction": null}
	var half: Dictionary = mod_script.blend(off, "noir", 50)
	check("50% with the game's adjustments off blends from 1.0",
		is_equal_approx(half.adjustment_saturation, lerpf(1.0, p.noir.saturation, 0.5))
		and is_equal_approx(half.adjustment_contrast, lerpf(1.0, p.noir.contrast, 0.5)), str(half))
	var half_on: Dictionary = mod_script.blend(on, "vivid", 50)
	check("50% with the game's adjustments on blends from the game's values",
		is_equal_approx(half_on.adjustment_brightness, lerpf(0.8, p.vivid.brightness, 0.5))
		and is_equal_approx(half_on.adjustment_contrast, lerpf(1.2, p.vivid.contrast, 0.5))
		and is_equal_approx(half_on.adjustment_saturation, lerpf(0.9, p.vivid.saturation, 0.5)), str(half_on))
	var zero: Dictionary = mod_script.blend(on, "vivid", 0)
	check("0% keeps the game's values", is_equal_approx(zero.adjustment_brightness, 0.8)
		and is_equal_approx(zero.adjustment_saturation, 0.9), str(zero))
	var full: Dictionary = mod_script.blend(on, "sunset", 100)
	check("100% is the preset itself", is_equal_approx(full.adjustment_contrast, p.sunset.contrast), str(full))
	var over: Dictionary = mod_script.blend(on, "sunset", 250)
	check("intensity above 100% is capped", is_equal_approx(over.adjustment_contrast, p.sunset.contrast), str(over))


func _intensity_live() -> void:
	var p: Dictionary = mod_script.PRESETS
	settings("sunset", 50)
	var e := graded_game_env()
	var w := world_env(e)
	await add(w)
	var mod := start_mod()
	await process_frame
	check("50% in game: halfway between the game's look and the preset",
		near(e, lerpf(0.8, p.sunset.brightness, 0.5), lerpf(1.2, p.sunset.contrast, 0.5), lerpf(0.9, p.sunset.saturation, 0.5)), describe(e))
	check("50% in game: the tint is halfway too", tint_top(e).is_equal_approx(Color.WHITE.lerp(p.sunset.tint, 0.5)), str(tint_top(e)))
	settings("sunset", 0)
	mod._load_settings()
	mod.apply()
	check("0% in game: the game's values exactly, nothing left behind",
		values(e) == values(graded_game_env()) and not e.has_meta(META), describe(e))
	await cleanup([w, mod])
	DirAccess.remove_absolute(SETTINGS)


func _later_environments() -> void:
	var p: Dictionary = mod_script.PRESETS
	settings("noir", 100)
	var mod := start_mod()
	await process_frame
	var e1 := game_env()
	var w := world_env(e1)
	await add(w)
	check("a WorldEnvironment added later is graded", near(e1, p.noir.brightness, p.noir.contrast, p.noir.saturation), describe(e1))
	var w2 := WorldEnvironment.new()
	var e2 := game_env()
	root.add_child(w2)
	w2.environment = e2  # set in _ready, after the node entered the tree
	await process_frame
	await process_frame
	check("an environment set right after entering the tree is graded", near(e2, p.noir.brightness, p.noir.contrast, p.noir.saturation), describe(e2))
	var cam := Camera3D.new()
	var e3 := game_env()
	cam.environment = e3
	await add(cam)
	check("a camera's own environment is graded", near(e3, p.noir.brightness, p.noir.contrast, p.noir.saturation), describe(e3))
	var e4 := game_env()
	w.environment = e4  # the game swaps in a new environment on a node we know
	check("the watcher runs about once a second", mod.get_node_or_null("WatchGrade") is Timer
		and is_equal_approx(mod.get_node("WatchGrade").wait_time, 1.0) and not mod.get_node("WatchGrade").is_stopped())
	mod._poll()
	check("an environment swapped in later is graded within a second", near(e4, p.noir.brightness, p.noir.contrast, p.noir.saturation), describe(e4))
	var fallback := game_env()
	root.world_3d.fallback_environment = fallback
	mod.apply()
	check("the world's fallback environment is graded", near(fallback, p.noir.brightness, p.noir.contrast, p.noir.saturation), describe(fallback))
	await cleanup([w, w2, cam, mod])
	check("leaving the game puts the fallback back", values(fallback) == values(game_env()), describe(fallback))
	root.world_3d.fallback_environment = null
	DirAccess.remove_absolute(SETTINGS)


func _restore_off_and_exit() -> void:
	settings("sunset", 100)
	var e := game_env()
	var w := world_env(e)
	await add(w)
	var hood := Hood.new()
	var mod := start_mod(hood)
	await process_frame
	check("graded: the original values are kept in the environment's meta", e.has_meta(META)
		and is_equal_approx(e.get_meta(META).adjustment_brightness, 1.3) and e.adjustment_enabled)
	settings("off", 100)
	mod._load_settings()
	mod.apply()
	check("Off restores the game's values exactly", values(e) == values(game_env()) and not e.has_meta(META), describe(e))
	settings("night_neon", 100)
	mod._load_settings()
	mod.apply()
	check("switching back on grades again", e.adjustment_enabled and e.adjustment_color_correction != null, describe(e))
	settings("vivid", 100)
	mod._load_settings()
	mod.apply()
	check("switching to a preset without a tint drops the old tint", e.adjustment_color_correction == null
		and is_equal_approx(e.adjustment_saturation, mod_script.PRESETS.vivid.saturation), describe(e))
	root.remove_child(mod)  # the mod is turned off or removed
	check("when the mod leaves the tree the game's values come back exactly",
		values(e) == values(game_env()) and not e.has_meta(META), describe(e))
	var late := game_env()
	await add(world_env(late))
	check("once out of the tree it grades nothing new", values(late) == values(game_env()), describe(late))
	root.add_child(mod)
	await process_frame
	check("added back, it grades again", e.adjustment_enabled and e.has_meta(META), describe(e))
	mod.queue_free()
	await process_frame
	check("when the mod is freed the game's values come back exactly", values(e) == values(game_env()), describe(e))
	await cleanup([w] + root.get_children().filter(func(n): return n is WorldEnvironment))
	DirAccess.remove_absolute(SETTINGS)


func _shared_environment() -> void:
	var p: Dictionary = mod_script.PRESETS
	settings("vivid", 100)
	var shared := graded_game_env()
	var a := world_env(shared)
	await add(a)
	var mod := start_mod()
	await process_frame
	var b := world_env(shared)
	var cam := Camera3D.new()
	cam.environment = shared
	await add(b)
	await add(cam)
	mod._poll()
	mod.apply()
	mod.apply()
	check("a shared environment is graded once, not on top of itself",
		near(shared, p.vivid.brightness, p.vivid.contrast, p.vivid.saturation), describe(shared))
	check("its original is the game's, not a graded value", is_equal_approx(shared.get_meta(META).adjustment_saturation, 0.9))
	settings("off", 100)
	mod._load_settings()
	mod.apply()
	check("a shared environment is restored exactly", values(shared) == values(graded_game_env()), describe(shared))
	await cleanup([a, b, cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _game_correction_kept() -> void:
	settings("sunset", 100)
	var e := game_env()
	var own := GradientTexture1D.new()
	e.adjustment_color_correction = own
	var w := world_env(e)
	await add(w)
	var mod := start_mod()
	await process_frame
	check("the game's own colour correction is kept over the tint", e.adjustment_color_correction == own
		and is_equal_approx(e.adjustment_contrast, mod_script.PRESETS.sunset.contrast), describe(e))
	await cleanup([w, mod])
	check("and it is still there after restoring", e.adjustment_color_correction == own and not e.adjustment_enabled)
	DirAccess.remove_absolute(SETTINGS)


func _settings_load_save() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults without a settings file: Vivid at 100%", m0.preset == "vivid" and m0.intensity == 100)
	settings("night_neon", 40)
	m0._load_settings()
	check("saved settings are loaded", m0.preset == "night_neon" and m0.intensity == 40)
	settings("rainbow", 400)
	m0._load_settings()
	check("an unknown preset falls back to Vivid and intensity is capped at 100", m0.preset == "vivid" and m0.intensity == 100)
	m0.preset = "noir"
	m0.intensity = 65
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("grade", "preset") == "noir"
		and cfg.get_value("grade", "intensity") == 65)
	m0.free()
	# Settings saved by another copy (a card not on the live mod) are picked up.
	var e := game_env()
	var w := world_env(e)
	await add(w)
	var mod := start_mod()
	await process_frame
	check("the live mod uses the saved settings", is_equal_approx(e.adjustment_saturation,
		lerpf(1.0, mod_script.PRESETS.noir.saturation, 0.65)), describe(e))
	OS.delay_msec(1100)  # file times have one-second resolution
	settings("off", 100)
	mod._poll()
	check("settings saved elsewhere apply within a second", values(e) == values(game_env()), describe(e))
	await cleanup([w, mod])
	DirAccess.remove_absolute(SETTINGS)


func _card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var e := game_env()
	var w := world_env(e)
	await add(w)
	var mod := start_mod()
	await process_frame
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card has a preset list with five looks and an intensity slider", picks.size() == 1 and sliders.size() == 1
		and picks[0].item_count == 5, "picks=%d sliders=%d" % [picks.size(), sliders.size()])
	if picks.size() == 1 and sliders.size() == 1:
		var pick: OptionButton = picks[0]
		var slider: HSlider = sliders[0]
		check("the card shows Vivid at 100%", pick.get_item_text(pick.selected) == "Vivid" and slider.value == 100
			and slider.min_value == 0 and slider.max_value == 100)
		pick.select(2)
		pick.item_selected.emit(2)
		var p: Dictionary = mod_script.PRESETS
		check("picking Noir grades the picture at once", near(e, p.noir.brightness, p.noir.contrast, p.noir.saturation), describe(e))
		slider.value = 50
		check("moving the slider blends at once", is_equal_approx(e.adjustment_saturation, lerpf(1.0, p.noir.saturation, 0.5)), describe(e))
		check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "50%"))
		var cfg := ConfigFile.new()
		check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("grade", "preset") == "noir"
			and cfg.get_value("grade", "intensity") == 50)
		pick.select(0)
		pick.item_selected.emit(0)
		check("picking Off restores the picture at once", values(e) == values(game_env()), describe(e))
		var mod2: Node = mod_script.new()
		var box2 := VBoxContainer.new()
		root.add_child(box2)
		mod2._mod_settings(box2, Hood.new())
		var pick2: OptionButton = box2.find_children("*", "OptionButton", true, false)[0]
		var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
		check("a new card shows the saved settings", pick2.selected == 0 and slider2.value == 50)
		mod2.free()
		box2.free()
	box.free()
	await cleanup([w, mod])
	DirAccess.remove_absolute(SETTINGS)
