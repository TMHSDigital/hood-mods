extends SceneTree
# Headless tests for bullet_time/main.gd with a fake `hood` API (ui.add_hud
# and ui.toast). Time is advanced by calling the mod's tick() with real
# seconds, so the tests never wait. The settings file is real.
# Run by tests/test_bullet_time.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/bullet_time.cfg"
const MARK := "bullet_time"


class UI:
	var huds := []
	var toasts := []
	func add_hud(make: Callable, _mod_id := "") -> void:
		huds.append(make)
	func toast(text, kind, _seconds := 3.0):
		toasts.append([text, kind])


class Hood:
	var ui := UI.new()
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


var failures := 0
var mod_script: Script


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


func settings(key := "capslock", mode := "hold", speed := 25, slow_sound := true, effects := true) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("bullet_time", "key", key)
	cfg.set_value("bullet_time", "mode", mode)
	cfg.set_value("bullet_time", "speed", speed)
	cfg.set_value("bullet_time", "slow_sound", slow_sound)
	cfg.set_value("bullet_time", "effects", effects)
	cfg.save(SETTINGS)


func make_mod(hood: Hood) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "bullet_time"})
	mod.set_process(false)     # the tests drive tick() themselves
	mod.gameplay_only = false  # no captured mouse headless
	mod.fake_peers = 0
	return mod


func drop(mod: Node) -> void:
	if is_instance_valid(mod):
		if mod.get_parent() != null:
			mod.get_parent().remove_child(mod)
		mod.queue_free()
	Engine.time_scale = 1.0
	AudioServer.playback_speed_scale = 1.0


func run_for(mod: Node, seconds: float, dt := 0.05) -> void:
	var t := 0.0
	while t < seconds - 0.0001:
		mod.tick(dt)
		t += dt


func key(code: Key, pressed: bool) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = pressed
	return e


func effect_layer() -> CanvasLayer:
	for c in root.get_children():
		if c is CanvasLayer and c.has_meta(MARK) and not c.is_queued_for_deletion():
			return c
	return null


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	_case_meter_hud_and_sounds()
	_case_slows_and_restores()
	_case_hold_key()
	_case_toggle_and_mouse()
	_case_meter_drains_and_refills()
	_case_sound_and_effect_off()
	_case_single_player_only()
	_case_pause_ends_it()
	_case_mod_removed()
	_case_keeps_other_values()
	_case_scale_curve()
	_case_settings_card()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _case_meter_hud_and_sounds() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var hood := Hood.new()
	var mod := make_mod(hood)
	check("adds a meter to the HUD", hood.ui.huds.size() == 1)
	var m: Control = hood.ui.huds[0].call()
	check("the meter is a marked Control", m is Control and m.has_meta(MARK))
	m.free()
	mod._finish_bake()
	check("makes its sounds", mod._streams.has("in") and mod._streams.has("out") and mod._streams.has("heart")
		and mod._streams["heart"].loop_mode == AudioStreamWAV.LOOP_FORWARD)
	check("defaults", mod.key_id == "capslock" and mod.mode == "hold" and mod.speed == 25
		and mod.slow_sound and mod.effects)
	drop(mod)


func _case_slows_and_restores() -> void:
	settings()
	var mod := make_mod(Hood.new())
	mod.start()
	check("starts", mod.active)
	run_for(mod, 0.3)
	check("time slows to the chosen speed", is_equal_approx(Engine.time_scale, 0.25), str(Engine.time_scale))
	check("sound slows too", is_equal_approx(AudioServer.playback_speed_scale, 0.25))
	var layer := effect_layer()
	check("screen effect under the HUD", layer != null and layer.layer == -1)
	if layer != null:
		var mat: ShaderMaterial = layer.get_node(^"Screen").material
		check("effect at full strength", is_equal_approx(float(mat.get_shader_parameter("strength")), 1.0))
		check("the effect is a canvas shader", mat.shader.get_mode() == Shader.MODE_CANVAS_ITEM)
	check("heartbeat plays", mod.get_node_or_null(^"BulletTimeHeart") != null)
	mod.stop()
	check("heartbeat stops", mod._heart == null)
	run_for(mod, 0.2)
	check("eases back, not snapping", Engine.time_scale > 0.25 and Engine.time_scale < 1.0, str(Engine.time_scale))
	run_for(mod, 0.3)
	check("back to normal", Engine.time_scale == 1.0 and AudioServer.playback_speed_scale == 1.0)
	check("effect gone", effect_layer() == null)
	drop(mod)


func _case_hold_key() -> void:
	settings("capslock", "hold")
	var mod := make_mod(Hood.new())
	mod._input(key(KEY_CAPSLOCK, true))
	check("hold: pressing starts", mod.active)
	mod._input(key(KEY_CAPSLOCK, false))
	check("hold: releasing stops", not mod.active)
	mod._input(key(KEY_W, true))
	check("other keys do nothing", not mod.active)
	run_for(mod, 1.0)
	drop(mod)


func _case_toggle_and_mouse() -> void:
	settings("mouse4", "toggle")
	var mod := make_mod(Hood.new())
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_XBUTTON1
	click.pressed = true
	mod._input(click)
	var release := click.duplicate()
	release.pressed = false
	mod._input(release)
	check("toggle: stays on after release", mod.active)
	mod._input(click)
	check("toggle: second press stops", not mod.active)
	mod._input(key(KEY_CAPSLOCK, true))
	check("only the chosen key", not mod.active)
	run_for(mod, 1.0)
	drop(mod)


func _case_meter_drains_and_refills() -> void:
	settings()
	var hood := Hood.new()
	var mod := make_mod(hood)
	mod.start()
	run_for(mod, 3.0)
	check("meter drains on the real clock", absf(mod.meter - 0.5) < 0.02, str(mod.meter))
	run_for(mod, 3.2)
	check("ends by itself when empty", not mod.active and mod.meter == 0.0)
	run_for(mod, 1.0)
	check("time back once empty", Engine.time_scale == 1.0)
	mod.start()
	check("can't start while recharging", not mod.active)
	check("says it is recharging", hood.ui.toasts.size() == 1 and "recharging" in hood.ui.toasts[0][0], str(hood.ui.toasts))
	var before: float = mod.meter
	run_for(mod, 4.0)
	check("refills", mod.meter > before + 0.2, str(mod.meter))
	run_for(mod, 20.0)
	check("refills to full", mod.meter == 1.0)
	drop(mod)


func _case_sound_and_effect_off() -> void:
	settings("capslock", "hold", 40, false, false)
	var mod := make_mod(Hood.new())
	mod.start()
	run_for(mod, 0.3)
	check("chosen speed 40%", is_equal_approx(Engine.time_scale, 0.4), str(Engine.time_scale))
	check("sound off: sound at normal speed", AudioServer.playback_speed_scale == 1.0)
	check("effect off: no layer", effect_layer() == null)
	mod.stop(true)
	drop(mod)


func _case_single_player_only() -> void:
	settings()
	var hood := Hood.new()
	var mod := make_mod(hood)
	mod.fake_peers = 1
	mod.start()
	check("co-op: won't start", not mod.active and Engine.time_scale == 1.0)
	check("co-op: says why", hood.ui.toasts.size() == 1 and "single player" in hood.ui.toasts[0][0])
	mod.start()
	check("co-op: says it once in a while, not every press", hood.ui.toasts.size() == 1)
	mod.fake_peers = 0
	mod.start()
	run_for(mod, 0.3)
	mod.fake_peers = 1   # someone joins
	mod.tick(0.05)
	check("someone joins: ends at once", not mod.active and Engine.time_scale == 1.0
		and AudioServer.playback_speed_scale == 1.0 and effect_layer() == null)
	drop(mod)


func _case_pause_ends_it() -> void:
	settings()
	var mod := make_mod(Hood.new())
	mod.start()
	run_for(mod, 0.3)
	paused = true
	mod.tick(0.05)
	check("pausing ends it at once", not mod.active and Engine.time_scale == 1.0)
	mod.start()
	check("can't start while paused", not mod.active)
	paused = false
	drop(mod)


func _case_mod_removed() -> void:
	settings()
	var mod := make_mod(Hood.new())
	mod.start()
	run_for(mod, 0.3)
	root.remove_child(mod)
	check("turning the mod off puts time back", Engine.time_scale == 1.0 and AudioServer.playback_speed_scale == 1.0
		and effect_layer() == null)
	mod.free()
	Engine.time_scale = 1.0


func _case_keeps_other_values() -> void:
	settings()
	Engine.time_scale = 0.8   # something else had set it
	var mod := make_mod(Hood.new())
	mod.start()
	run_for(mod, 0.3)
	check("slows relative to the current speed", is_equal_approx(Engine.time_scale, 0.2), str(Engine.time_scale))
	mod.stop()
	run_for(mod, 0.5)
	check("puts the earlier value back", is_equal_approx(Engine.time_scale, 0.8), str(Engine.time_scale))
	drop(mod)


func _case_scale_curve() -> void:
	var mod: Node = mod_script.new()
	check("scale curve ends", mod.scale_at(0.0, 25) == 1.0 and is_equal_approx(mod.scale_at(1.0, 25), 0.25))
	check("speed is clamped", is_equal_approx(mod.scale_at(1.0, 1), 0.1) and is_equal_approx(mod.scale_at(1.0, 99), 0.6))
	var ok := true
	var last := 1.0
	for i in 101:
		var v: float = mod.scale_at(i / 100.0, 25)
		ok = ok and v <= last + 0.000001
		last = v
	check("scale only goes down as it slows", ok)
	mod.free()


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var hood := Hood.new()
	var mod := make_mod(hood)
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, hood)
	var picks := box.find_children("*", "OptionButton", true, false)
	var checks := box.find_children("*", "CheckBox", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card controls", picks.size() == 2 and checks.size() == 2 and sliders.size() == 1)
	picks[0].select(2)
	picks[0].item_selected.emit(2)
	picks[1].select(1)
	picks[1].item_selected.emit(1)
	sliders[0].value = 50
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("bullet_time", "key") == "v"
		and cfg.get_value("bullet_time", "mode") == "toggle" and cfg.get_value("bullet_time", "speed") == 50)
	mod._input(key(KEY_V, true))
	check("the new key works", mod.active)
	mod.stop(true)
	box.queue_free()
	drop(mod)
