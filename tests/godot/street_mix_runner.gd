extends SceneTree
# Headless tests for street_mix/main.gd with a fake `hood` API. A fresh project
# only has the Master bus, so this builds a small bus layout first (Music, SFX,
# Ambience) and plays "the game" by setting bus volumes and mutes directly.
# The mod's update (_tick) is called directly; its timer is stopped.
# Run by tests/test_street_mix.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_mix.cfg"
const GAME := {"Master": 0.0, "Music": -6.0, "SFX": -3.0, "Ambience": -12.0}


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


var failures := 0
var mod_script: Script
var _nodes := []


func _initialize() -> void:
	mod_script = load("res://main.gd")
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
		f.store_string(text)
		f.close()


func trims_file(trims: Dictionary, mute := false) -> String:
	return "[mix]\nmute_in_background=%s\ntrims=%s\n" % [var_to_str(mute), var_to_str(trims)]


## The game's bus layout: Master plus three buses, at the game's own volumes.
func reset_buses() -> void:
	while AudioServer.bus_count > 1:
		AudioServer.remove_bus(AudioServer.bus_count - 1)
	for bus in ["Music", "SFX", "Ambience"]:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, bus)
		AudioServer.set_bus_send(i, "Master")
	for bus in GAME:
		vol_set(bus, GAME[bus])
	AudioServer.set_bus_mute(0, false)


func vol(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


func vol_set(bus: String, db: float) -> void:
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(bus), db)


func near(a: float, b: float) -> bool:
	return absf(a - b) < 0.01


func start_mod() -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_mix"})
	mod.get_node("MixTick").stop()  # the runner calls _tick itself
	_nodes.append(mod)
	return mod


func add(n: Node) -> Node:
	root.add_child(n)
	_nodes.append(n)
	return n


func ticks(mod: Node, n: int) -> void:
	for i in n:
		mod._tick()


func card(hood_mod: Node = null) -> Dictionary:
	var m: Node = hood_mod if hood_mod != null else mod_script.new()
	var box := VBoxContainer.new()
	add(box)
	m._mod_settings(box, Hood.new())
	var sliders := {}
	for row in box.find_children("*", "HBoxContainer", true, false):
		var s := row.find_children("*", "HSlider", true, false)
		if s.size() == 1:
			sliders[row.get_child(0).text] = s[0]
	return {"mod": m, "box": box,
		"mute": box.find_children("*", "CheckBox", true, false),
		"reset": box.find_children("*", "Button", true, false).filter(func(b): return not b is CheckBox),
		"sliders": sliders}


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	await process_frame


func _run() -> void:
	await process_frame
	await _offsets()
	await _no_settings()
	await _trims_on_start()
	await _game_changes_volume()
	await _back_to_100()
	await _removed()
	await _buses_found_by_name()
	await _background_mute()
	await _card()
	await _other_card()
	write_settings("")
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _offsets() -> void:
	check("offset: 100% is 0 dB", mod_script.offset_db(100) == 0.0, str(mod_script.offset_db(100)))
	check("offset: 50% is about -6 dB", near(mod_script.offset_db(50), -6.0206), str(mod_script.offset_db(50)))
	check("offset: 150% is about +3.5 dB", near(mod_script.offset_db(150), 3.5218), str(mod_script.offset_db(150)))
	check("offset: 0% is silent", mod_script.offset_db(0) <= -80.0, str(mod_script.offset_db(0)))


func _no_settings() -> void:
	write_settings("")
	reset_buses()
	var mod := start_mod()
	ticks(mod, 5)
	var same := true
	for bus in GAME:
		same = same and vol(bus) == GAME[bus]
	check("no settings: every bus keeps the game's volume", same)
	check("no settings: Master is not muted", not AudioServer.is_bus_mute(0))
	await cleanup()


func _trims_on_start() -> void:
	reset_buses()
	write_settings(trims_file({"Music": 50, "SFX": 150, "Ambience": 0}))
	var mod := start_mod()
	check("trims apply on start: Music at 50%", near(vol("Music"), -6.0 - 6.0206), str(vol("Music")))
	check("trims apply on start: SFX at 150%", near(vol("SFX"), -3.0 + 3.5218), str(vol("SFX")))
	check("trims apply on start: Ambience at 0% is silent", vol("Ambience") <= -92.0, str(vol("Ambience")))
	check("trims apply on start: Master untouched", vol("Master") == 0.0, str(vol("Master")))
	ticks(mod, 20)
	check("trims never stack over many updates", near(vol("Music"), -12.0206) and near(vol("SFX"), 0.5218),
		"%s %s" % [vol("Music"), vol("SFX")])
	await cleanup()


func _game_changes_volume() -> void:
	reset_buses()
	write_settings(trims_file({"Music": 50}))
	var mod := start_mod()
	vol_set("Music", -10.0)  # the player moves the game's own music slider
	ticks(mod, 1)
	check("game changes a bus: the trim goes on top of the new volume", near(vol("Music"), -16.0206), str(vol("Music")))
	ticks(mod, 10)
	check("game changes a bus: no drift afterwards", near(vol("Music"), -16.0206), str(vol("Music")))
	vol_set("Music", 0.0)
	ticks(mod, 1)
	check("game changes it again: still on top", near(vol("Music"), -6.0206), str(vol("Music")))
	await cleanup()
	check("removed after a game change: the game's latest volume comes back exactly", vol("Music") == 0.0, str(vol("Music")))


func _back_to_100() -> void:
	reset_buses()
	write_settings(trims_file({"Music": 35}))
	var mod := start_mod()
	mod.trims.erase("Music")
	mod.sync()
	check("back to 100%: the game's volume comes back exactly", vol("Music") == -6.0, str(vol("Music")))
	mod.trims["Music"] = 35
	mod.sync()
	vol_set("Music", -2.5)
	mod.trims.erase("Music")
	mod.sync()
	check("back to 100% after a game change: the game's new volume stays", vol("Music") == -2.5, str(vol("Music")))
	await cleanup()


func _removed() -> void:
	reset_buses()
	write_settings(trims_file({"Music": 50, "SFX": 120, "Master": 80}))
	var mod := start_mod()
	ticks(mod, 3)
	mod.get_parent().remove_child(mod)
	var exact := true
	for bus in GAME:
		exact = exact and vol(bus) == GAME[bus]
	check("mod removed: every bus gets the game's volume back exactly", exact,
		"%s %s %s" % [vol("Master"), vol("Music"), vol("SFX")])
	root.add_child(mod)
	ticks(mod, 1)
	check("mod added back: the trims apply again", near(vol("Music"), -12.0206), str(vol("Music")))
	await cleanup()
	check("mod freed: the game's volume is back", vol("Music") == -6.0, str(vol("Music")))


func _buses_found_by_name() -> void:
	reset_buses()
	write_settings(trims_file({"Ambience": 50, "Radio": 150}))
	var mod := start_mod()
	AudioServer.move_bus(AudioServer.get_bus_index("Ambience"), 1)
	ticks(mod, 1)
	check("buses by name: a moved bus keeps its own trim",
		near(vol("Ambience"), -18.0206) and vol("Music") == -6.0, "%s %s" % [vol("Ambience"), vol("Music")])
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "Radio")
	AudioServer.set_bus_volume_db(i, -4.0)
	ticks(mod, 1)
	check("buses by name: a bus the game adds later gets its trim", near(vol("Radio"), -0.4782), str(vol("Radio")))
	AudioServer.remove_bus(AudioServer.get_bus_index("Radio"))
	ticks(mod, 1)
	check("buses by name: a removed bus is forgotten", not mod._base.has("Radio") and not mod._applied.has("Radio"))
	var c := card()
	check("card lists a slider for every bus the game has",
		c["sliders"].size() == 4 and c["sliders"].has("Ambience") and not c["sliders"].has("Radio"),
		str(c["sliders"].keys()))
	c["mod"].free()
	await cleanup()


func _background_mute() -> void:
	reset_buses()
	write_settings("")
	var mod := start_mod()
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	check("mute option off: going to the background keeps the sound", not AudioServer.is_bus_mute(0))
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	await cleanup()
	write_settings(trims_file({}, true))
	mod = start_mod()
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	check("mute option on: going to the background mutes Master", AudioServer.is_bus_mute(0))
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	check("mute option on: coming back unmutes Master", not AudioServer.is_bus_mute(0))
	AudioServer.set_bus_mute(0, true)  # the game mutes its own sound
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	check("a Master the game muted itself stays muted", AudioServer.is_bus_mute(0))
	AudioServer.set_bus_mute(0, false)
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	await cleanup()
	check("mod removed while in the background: Master is unmuted", not AudioServer.is_bus_mute(0))
	mod = start_mod()
	mod.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	mod.mute_in_background = false
	mod._changed()
	check("turning the option off while in the background unmutes", not AudioServer.is_bus_mute(0))
	await cleanup()
	write_settings("")


func _card() -> void:
	reset_buses()
	write_settings("")
	var mod := start_mod()
	var c := card(mod)
	var sliders: Dictionary = c["sliders"]
	check("card: a mute toggle (off), a reset button and a slider per bus at 100%",
		c["mute"].size() == 1 and not c["mute"][0].button_pressed and c["reset"].size() == 1
		and sliders.size() == 4 and sliders.values().all(func(s): return s.value == 100 and s.max_value == 150),
		"mute=%d reset=%d sliders=%s" % [c["mute"].size(), c["reset"].size(), sliders.keys()])
	if sliders.size() != 4 or c["mute"].size() != 1 or c["reset"].size() != 1:
		await cleanup()
		return
	sliders["Music"].value = 50
	check("moving a slider changes the bus right away", near(vol("Music"), -12.0206), str(vol("Music")))
	var shown: Label = sliders["Music"].get_parent().get_child(2)
	check("the slider shows its percentage", shown.text == "50%", shown.text)
	sliders["SFX"].value = 120
	c["mute"][0].button_pressed = true
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK
		and cfg.get_value("mix", "mute_in_background") == true
		and cfg.get_value("mix", "trims") == {"Music": 50, "SFX": 120})
	c["reset"][0].pressed.emit()
	check("reset puts every bus back exactly", vol("Music") == -6.0 and vol("SFX") == -3.0
		and sliders["Music"].value == 100 and shown.text == "100%")
	cfg = ConfigFile.new()
	check("reset is saved", cfg.load(SETTINGS) == OK and cfg.get_value("mix", "trims") == {})
	await cleanup()
	write_settings("")


func _other_card() -> void:
	reset_buses()
	write_settings("")
	var mod := start_mod()
	var c := card()  # shown by another instance of the script, not the running one
	c["sliders"]["Music"].value = 50
	c["mute"][0].button_pressed = true
	check("another card does not touch the buses itself", vol("Music") == -6.0, str(vol("Music")))
	ticks(mod, 10)
	check("the running mod picks up changes made on another card",
		near(vol("Music"), -12.0206) and mod.mute_in_background, str(vol("Music")))
	var c2 := card()
	check("a new card shows the saved choices",
		c2["sliders"]["Music"].value == 50 and c2["mute"][0].button_pressed)
	c["mod"].free()
	c2["mod"].free()
	await cleanup()
	check("the other card never left its own changes behind", vol("Music") == -6.0, str(vol("Music")))
	write_settings("")
