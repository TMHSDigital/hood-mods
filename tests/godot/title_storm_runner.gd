extends SceneTree
# Headless tests for title_storm/main.gd with a fake `hood` API and a fake
# title-screen office (a Node3D with a camera, a lamp of its own, an
# environment and a monitor that powers on). The settings file is real.
# Run by tests/test_title_storm.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/title_storm.cfg"
const MARK := "title_storm"
const ORIGINAL := "title_storm_original"


class UI:
	var hooks := []
	func on_node(match: String, cb: Callable) -> void:
		hooks.append([match, cb])


class Hood:
	var ui := UI.new()
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


class FakeOffice extends Node3D:
	var lit := false
	var camera: Camera3D
	func is_screen_lit() -> bool:
		return lit
	func fly_in_aim() -> Vector3:
		return Vector3(0, 1.2, -1)
	func fly_in_transform(_k: float) -> Transform3D:
		return Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 2))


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


func settings(lightning := true, volume := 80, rain := true, neon := "magenta", darker := true) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("storm", "lightning", lightning)
	cfg.set_value("storm", "volume", volume)
	cfg.set_value("storm", "rain", rain)
	cfg.set_value("storm", "neon", neon)
	cfg.set_value("storm", "darker", darker)
	cfg.save(SETTINGS)


func make_mod(hood) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "title_storm"})
	return mod


func make_office() -> FakeOffice:
	var o := FakeOffice.new()
	o.name = "MenuOffice"
	var cam := Camera3D.new()
	cam.name = "MenuCamera"
	cam.environment = Environment.new()
	cam.environment.ambient_light_energy = 1.5
	cam.environment.background_energy_multiplier = 0.9
	o.add_child(cam)
	o.camera = cam
	var lamp := OmniLight3D.new()
	lamp.name = "DeskLamp"
	lamp.light_energy = 3.0
	o.add_child(lamp)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.ambient_light_energy = 0.7
	o.add_child(we)
	root.add_child(o)
	return o


func rig_of(o: Node) -> Node:
	for c in o.get_children(true):
		if c.has_meta(MARK) and c.name == "TitleStorm":
			return c
	return null


func step(mod: Node, seconds: float, dt := 0.05) -> float:
	## Runs the mod's frames for [param seconds]; returns the brightest flash seen.
	var peak := 0.0
	var t := 0.0
	while t < seconds:
		mod._process(dt)
		t += dt
		var r := rig_of(mod.office_node()) if mod.office_node() != null else null
		if r != null and r.get_node_or_null(^"Lightning") != null:
			peak = maxf(peak, r.get_node(^"Lightning").light_energy)
	return peak


func cleanup(mod: Node, office: Node) -> void:
	if is_instance_valid(mod):
		mod.queue_free()
		if mod.get_parent() != null:
			mod.get_parent().remove_child(mod)
	if is_instance_valid(office):
		if office.get_parent() != null:
			office.get_parent().remove_child(office)
		office.queue_free()


func _run() -> void:
	await process_frame  # the root is in the tree from the first frame on
	DirAccess.remove_absolute(SETTINGS)
	_case_hook_and_sounds()
	_case_rig_and_dim()
	_case_strikes_after_power_on()
	_case_flash_shapes()
	_case_lightning_off()
	_case_neon_and_volume()
	_case_darker_off()
	_case_office_leaves()
	_case_mod_removed()
	_case_all_off()
	_case_settings_card()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _case_hook_and_sounds() -> void:
	var hood := Hood.new()
	var mod := make_mod(hood)
	check("hooks the title office", hood.ui.hooks.size() == 1 and hood.ui.hooks[0][0] == "MenuOffice",
		str(hood.ui.hooks))
	mod._finish_bake()
	var ok: bool = mod._thunder_streams.size() == mod.THUNDER_KINDS
	for s in mod._thunder_streams:
		ok = ok and s.data.size() == int(mod.THUNDER_SECONDS * mod.MIX_RATE) * 2
	check("makes the thunder sounds", ok, str(mod._thunder_streams.size()))
	var rain: AudioStreamWAV = mod._rain_stream
	check("makes a looping rain sound", rain != null and rain.loop_mode == AudioStreamWAV.LOOP_FORWARD
		and rain.loop_end == int(mod.RAIN_SECONDS * mod.MIX_RATE), str(rain))
	var loud := 0.0
	for v in mod.thunder_samples(7):
		loud = maxf(loud, absf(v))
	check("thunder is audible and never clips", loud > 0.2 and loud <= 1.0, str(loud))
	cleanup(mod, null)


func _case_rig_and_dim() -> void:
	settings()
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var r := rig_of(office)
	check("adds the storm to the office", r != null)
	if r == null:
		cleanup(mod, office)
		return
	var names := []
	for c in r.get_children():
		names.append(String(c.name))
		if not c.has_meta(MARK):
			check("every node is marked", false, c.name)
	names.sort()
	check("storm parts", names == ["Lightning", "Neon", "Rain", "Sky", "Thunder0", "Thunder1"], str(names))
	check("dark until a strike", r.get_node(^"Lightning").light_energy == 0.0 and r.get_node(^"Sky").light_energy == 0.0)
	check("lightning casts shadows", r.get_node(^"Lightning").shadow_enabled)
	check("neon is magenta", r.get_node(^"Neon").light_color.is_equal_approx(Color(1.0, 0.16, 0.6)))
	var lamp: OmniLight3D = office.get_node(^"DeskLamp")
	check("dims the room's own light", is_equal_approx(lamp.light_energy, 3.0 * 0.45), str(lamp.light_energy))
	check("dims the camera's environment", is_equal_approx(office.camera.environment.ambient_light_energy, 1.5 * 0.45)
		and is_equal_approx(office.camera.environment.background_energy_multiplier, 0.9 * 0.45))
	var we: WorldEnvironment = office.find_children("*", "WorldEnvironment", true, false)[0]
	check("dims the room's environment", is_equal_approx(we.environment.ambient_light_energy, 0.7 * 0.45))
	# Rebuilding (a settings change) never dims twice.
	mod.build()
	check("rebuilding never dims twice", is_equal_approx(lamp.light_energy, 3.0 * 0.45), str(lamp.light_energy))
	cleanup(mod, office)


func _case_strikes_after_power_on() -> void:
	settings()
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var dark_peak := step(mod, 3.0)
	check("no strike while the monitor is dark", dark_peak == 0.0 and mod._next_strike < 0.0,
		"%s %s" % [dark_peak, mod._next_strike])
	office.lit = true
	var peak := step(mod, 0.3)
	check("strikes as the monitor powers on", peak > 5.0, str(peak))
	check("plans the next strike", mod._next_strike >= mod.MIN_GAP - 0.5 and mod._next_strike <= mod.MAX_GAP,
		str(mod._next_strike))
	check("thunder follows", mod._thunder_in >= 0.0 or mod._thunder_next > 0, str(mod._thunder_in))
	step(mod, 1.6)
	var r := rig_of(office)
	check("thunder plays", mod._thunder_next == 1 and r.get_node(^"Thunder0").stream != null, str(mod._thunder_next))
	check("the flash dies away", r.get_node(^"Lightning").light_energy == 0.0)
	var more := step(mod, mod.MAX_GAP + 1.0)
	check("strikes again later", more > 0.0, str(more))
	cleanup(mod, office)


func _case_flash_shapes() -> void:
	var mod: Node = mod_script.new()
	var ok := true
	for shape in mod.FLASHES:
		ok = ok and mod.flash_level(shape, 0.0) > 0.5
		ok = ok and mod.flash_level(shape, mod.flash_length(shape) + 0.01) == 0.0
		for i in 60:
			var v: float = mod.flash_level(shape, i * 0.01)
			ok = ok and v >= 0.0 and v <= 1.0
	check("strike shapes start bright, stay in range and end dark", ok)
	mod.free()


func _case_lightning_off() -> void:
	settings(false)
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	office.lit = true
	var peak := step(mod, 2.0)
	check("lightning off: no flashes", peak == 0.0, str(peak))
	check("lightning off: thunder still rolls", mod._thunder_next >= 1, str(mod._thunder_next))
	cleanup(mod, office)


func _case_neon_and_volume() -> void:
	settings(true, 0, true, "off")
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var r := rig_of(office)
	check("neon off: no sign light", r.get_node_or_null(^"Neon") == null)
	check("volume 0: no rain", r.get_node_or_null(^"Rain") == null)
	office.lit = true
	step(mod, 2.0)
	check("volume 0: no thunder", mod._thunder_next == 0, str(mod._thunder_next))
	settings(true, 50, true, "cyan")
	mod._load_settings()
	mod.build()
	r = rig_of(office)
	check("neon cyan", r.get_node(^"Neon").light_color.is_equal_approx(Color(0.08, 0.85, 1.0)))
	check("rain at the chosen volume", r.get_node_or_null(^"Rain") != null
		and is_equal_approx(r.get_node(^"Rain").volume_db, mod.RAIN_DB + linear_to_db(0.5)))
	cleanup(mod, office)


func _case_darker_off() -> void:
	settings(true, 80, true, "magenta", false)
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var lamp: OmniLight3D = office.get_node(^"DeskLamp")
	check("darker off: room untouched", lamp.light_energy == 3.0 and not lamp.has_meta(ORIGINAL))
	settings()
	mod._load_settings()
	mod.build()
	check("darker on: dimmed", is_equal_approx(lamp.light_energy, 3.0 * 0.45))
	settings(true, 80, true, "magenta", false)
	mod._load_settings()
	mod.build()
	check("darker off again: put back exactly", lamp.light_energy == 3.0 and not lamp.has_meta(ORIGINAL)
		and is_equal_approx(office.camera.environment.ambient_light_energy, 1.5)
		and is_equal_approx(office.camera.environment.background_energy_multiplier, 0.9)
		and not office.camera.environment.has_meta(ORIGINAL), str(lamp.light_energy))
	cleanup(mod, office)


func _case_office_leaves() -> void:
	settings()
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var lamp: OmniLight3D = office.get_node(^"DeskLamp")
	root.remove_child(office)   # a session starts: the game takes the room down
	check("room lights back when the office goes", lamp.light_energy == 3.0 and not lamp.has_meta(ORIGINAL),
		str(lamp.light_energy))
	check("forgets the office", mod.office_node() == null and not mod.is_processing())
	# The title screen comes back with a new office.
	var office2 := make_office()
	hood.ui.hooks[0][1].call(office2)
	check("storms the next office too", rig_of(office2) != null)
	office.free()
	cleanup(mod, office2)


func _case_mod_removed() -> void:
	settings()
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var lamp: OmniLight3D = office.get_node(^"DeskLamp")
	root.remove_child(mod)   # the mod is turned off
	var left := 0
	for c in office.get_children(true):
		if c.has_meta(MARK):
			left += 1
	check("turning the mod off takes the storm away", left == 0, str(left))
	check("turning the mod off puts the lights back", lamp.light_energy == 3.0 and not lamp.has_meta(ORIGINAL))
	mod.free()
	cleanup(null, office)


func _case_all_off() -> void:
	settings(false, 0, false, "off", false)
	var hood := Hood.new()
	var mod := make_mod(hood)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	check("everything off: nothing added", rig_of(office) == null)
	cleanup(mod, office)


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var hood := Hood.new()
	var mod := make_mod(hood)
	check("defaults", mod.lightning and mod.volume == 80 and mod.rain_sound and mod.neon == "magenta" and mod.darker)
	var office := make_office()
	hood.ui.hooks[0][1].call(office)
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, hood)
	var picks := box.find_children("*", "OptionButton", true, false)
	var checks := box.find_children("*", "CheckBox", true, false)
	var buttons := box.find_children("*", "Button", true, false).filter(func(b): return b.get_class() == "Button")
	check("card controls", picks.size() == 1 and checks.size() == 3 and buttons.size() == 1,
		"%d %d %d" % [picks.size(), checks.size(), buttons.size()])
	picks[0].select(2)
	picks[0].item_selected.emit(2)
	var r := rig_of(office)
	check("card change applies at once", r != null and r.get_node(^"Neon").light_color.is_equal_approx(Color(1.0, 0.52, 0.1)))
	var cfg := ConfigFile.new()
	check("card change is saved", cfg.load(SETTINGS) == OK and cfg.get_value("storm", "neon", "") == "amber")
	buttons[0].pressed.emit()
	var peak := step(mod, 0.2)
	check("Strike now flashes", peak > 0.0, str(peak))
	checks[0].button_pressed = false
	checks[0].toggled.emit(false)
	cfg.load(SETTINGS)
	check("lightning toggle saved", cfg.get_value("storm", "lightning", true) == false)
	box.queue_free()
	cleanup(mod, office)
