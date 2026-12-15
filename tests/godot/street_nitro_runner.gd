extends SceneTree
# Headless tests for street_nitro/main.gd with a fake `hood` API. Builds small
# fake cars (VehicleBody3D, a grouped RigidBody3D, cars that name their driver)
# and a Camera3D, feeds key events to the mod, and calls its update (_tick) and
# physics step (_physics_process) directly. One case turns physics on to see a
# real car speed up. Run by tests/test_street_nitro.py, which copies this file
# and main.gd into a temporary Godot project. Prints one "PASS <name>" or
# "FAIL <name>: <why>" line per case, then "DONE <failures>", and exits 1 if
# any case failed.

const SETTINGS := "user://mod_settings/street_nitro.cfg"
const STEP := 1.5  # metres a 15 m/s car moves per 0.1 s update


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


# A car with a "the player is driving" flag.
class FlagCar extends VehicleBody3D:
	var is_player_driving := true


# A car that names its driver.
class DriverCar extends VehicleBody3D:
	var driver = null


var failures := 0
var mod_script: Script
var _nodes := []


func _initialize() -> void:
	mod_script = load("res://main.gd")
	PhysicsServer3D.set_active(false)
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


func start_mod(hood = null) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_nitro"})
	mod.get_node("NitroTick").stop()  # the runner calls _tick itself
	mod.set_physics_process(false)    # ...and _physics_process
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


func car(at := Vector3.ZERO, velocity := Vector3.ZERO, group := "") -> RigidBody3D:
	var v: RigidBody3D
	if group != "":
		v = RigidBody3D.new()
		v.add_to_group(group)
	else:
		v = VehicleBody3D.new()
	v.name = "Car"
	v.mass = 1200.0
	add(v)
	v.global_position = at
	v.linear_velocity = velocity
	return v


func flag_car(driving := true) -> FlagCar:
	var v := FlagCar.new()
	v.is_player_driving = driving
	v.mass = 1000.0
	add(v)
	return v


func camera(at := Vector3.ZERO, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.global_position = at
	c.current = true
	return c


func key(code: Key, pressed: bool, location := KEY_LOCATION_UNSPECIFIED, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	e.location = location
	e.echo = echo
	return e


func press(mod: Node, code := KEY_SHIFT, location := KEY_LOCATION_LEFT) -> void:
	mod._input(key(code, true, location))


func release(mod: Node, code := KEY_SHIFT, location := KEY_LOCATION_LEFT) -> void:
	mod._input(key(code, false, location))


func shown(mod: Node) -> bool:
	return mod.get_node("StreetNitroHUD").visible


func bar(mod: Node) -> ProgressBar:
	return mod.get_node("StreetNitroHUD/Panel").find_children("Tank", "ProgressBar", true, false)[0]


func approx(a: float, b: float, eps := 0.01) -> bool:
	return absf(a - b) <= eps * maxf(1.0, absf(b))


func vapprox(a: Vector3, b: Vector3) -> bool:
	return a.distance_to(b) <= 0.01 * maxf(1.0, b.length())


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	await process_frame


func _run() -> void:
	await process_frame
	write_settings("")
	await _start()
	await _keys()
	await _force()
	await _tank()
	await _real_physics()
	await _driver()
	await _follow_camera()
	await _hud()
	await _disabled_and_exit()
	await _settings()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _start() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("start is logged with the key and strength", hood.logs.has("Street Nitro ready (Left Shift, 50%)"), str(hood.logs))
	var t = mod.get_node_or_null("NitroTick")
	check("which car is yours is checked ten times a second", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("the bar is a CanvasLayer with a ProgressBar, built in code, hidden on foot",
		mod.get_node_or_null("StreetNitroHUD") is CanvasLayer and bar(mod) != null and not shown(mod))
	check("the tank starts full", mod.tank == 1.0)
	await cleanup()


func _keys() -> void:
	var mod := start_mod()
	check("Left Shift is the default boost key", mod.boost_key == "left_shift"
		and mod.is_boost_key(key(KEY_SHIFT, true, KEY_LOCATION_LEFT)))
	check("Right Shift is not Left Shift", not mod.is_boost_key(key(KEY_SHIFT, true, KEY_LOCATION_RIGHT)))
	check("Shift without a side counts (some systems don't say)", mod.is_boost_key(key(KEY_SHIFT, true)))
	check("other keys are not the boost key", not mod.is_boost_key(key(KEY_W, true))
		and not mod.is_boost_key(InputEventMouseButton.new()))
	press(mod)
	check("pressing the key holds the boost", mod._held)
	mod._input(key(KEY_SHIFT, false, KEY_LOCATION_RIGHT))
	check("letting go of the other Shift doesn't", mod._held)
	release(mod)
	check("letting go of the key stops it", not mod._held)
	mod._input(key(KEY_SHIFT, true, KEY_LOCATION_LEFT, true))
	check("key repeats are ignored", not mod._held)
	var field := LineEdit.new()
	add(field)
	field.grab_focus()
	press(mod)
	check("while typing in a text box the key doesn't boost", not mod._held, str(root.gui_get_focus_owner()))
	field.release_focus()
	press(mod)
	check("(setup) the key boosts again once the text box lets go", mod._held)
	mod._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check("the game losing focus lets go of the key", not mod._held)
	mod.boost_key = "n"
	check("another key from the list works, on either side", mod.is_boost_key(key(KEY_N, true))
		and not mod.is_boost_key(key(KEY_SHIFT, true, KEY_LOCATION_LEFT)))
	mod.boost_key = "left_ctrl"
	var by_keycode := InputEventKey.new()
	by_keycode.keycode = KEY_CTRL
	by_keycode.pressed = true
	check("an event with only a keycode is matched", mod.is_boost_key(by_keycode))
	mod.boost_key = "left_shift"
	# A real key press through Godot's input reaches the mod.
	mod.set_process_input(true)
	Input.parse_input_event(key(KEY_SHIFT, true, KEY_LOCATION_LEFT))
	Input.flush_buffered_events()
	await process_frame
	check("a real key press through Godot's input holds the boost", mod._held)
	Input.parse_input_event(key(KEY_SHIFT, false, KEY_LOCATION_LEFT))
	Input.flush_buffered_events()
	await process_frame
	check("and the real release lets go", not mod._held)
	await cleanup()


func _force() -> void:
	var mod := start_mod()
	var v := car()
	var f: Vector3 = mod.boost_force(v)
	var full: float = 1200.0 * mod.MAX_ACCEL * 0.5  # 50% strength
	check("the push is mass x acceleration x strength, along forward (+Z)", vapprox(f, Vector3(0, 0, full)), str(f))
	v.rotation = Vector3(0, PI / 2, 0)
	f = mod.boost_force(v)
	check("a turned car is pushed the way it faces", vapprox(f, v.global_transform.basis.z * full) and absf(f.y) < 0.001, str(f))
	v.rotation = Vector3(-0.3, 0.4, 0.1)  # nose up on a ramp, a little rolled
	f = mod.boost_force(v)
	check("the push is only ever along the car's forward axis",
		approx(f.normalized().dot(v.global_transform.basis.z.normalized()), 1.0, 0.0001), str(f))
	v.rotation = Vector3.ZERO
	mod.strength = 100
	check("100% strength is the full acceleration", approx(mod.boost_force(v).length(), 1200.0 * mod.MAX_ACCEL))
	v.mass = 50000.0
	check("a very heavy body is pushed as if it weighed MAX_MASS",
		approx(mod.boost_force(v).length(), mod.MAX_MASS * mod.MAX_ACCEL), str(mod.boost_force(v)))
	v.mass = 1200.0
	v.linear_velocity = Vector3(0, 0, (mod.FADE_FROM + mod.MAX_SPEED) / 2.0)
	check("the push fades out at high speed (half way: half the push)",
		approx(mod.boost_force(v).length(), 1200.0 * mod.MAX_ACCEL * 0.5), str(mod.boost_force(v)))
	v.linear_velocity = Vector3(0, 0, mod.MAX_SPEED)
	check("at the top speed there is no push", mod.boost_force(v) == Vector3.ZERO)
	v.linear_velocity = Vector3(0, 0, mod.MAX_SPEED + 20.0)
	check("above it there is no push either", mod.boost_force(v) == Vector3.ZERO)
	v.linear_velocity = Vector3(mod.MAX_SPEED + 20.0, 0, 0)
	check("sliding sideways fast doesn't stop a forward push", mod.boost_force(v).length() > 0.0)
	check("the top speed is sane (about 216 km/h)", mod.MAX_SPEED * 3.6 <= 220.0 and mod.FADE_FROM < mod.MAX_SPEED)
	var plain := Node3D.new()
	plain.add_to_group("vehicles")
	add(plain)
	check("a vehicle that isn't a physics body is never pushed", mod.boost_force(plain) == Vector3.ZERO)
	await cleanup()


func _tank() -> void:
	var mod := start_mod()
	var v := flag_car()
	mod._tick()
	check("(setup) the flagged car is yours", mod._current == v)
	mod._physics_process(1.0)
	check("without the key: no boost, the tank stays full", not mod.boosting and mod.tank == 1.0)
	press(mod)
	mod._physics_process(1.0)
	check("holding the key boosts and drains the tank", mod.boosting
		and approx(mod.tank, 1.0 - 1.0 / mod.DRAIN_SECONDS), str(mod.tank))
	for i in 6:
		mod._physics_process(0.5)
	check("the tank runs dry after DRAIN_SECONDS in all", mod.tank == 0.0 and mod._dry, str(mod.tank))
	mod._physics_process(0.0)
	check("a dry tank stops the boost", not mod.boosting)
	mod._physics_process(1.5)
	check("a dry tank refills slowly", approx(mod.tank, 1.5 / mod.REFILL_SECONDS), str(mod.tank))
	mod._physics_process(0.1)
	check("still holding the key after it ran dry: no sputtering boost", not mod.boosting)
	release(mod)
	press(mod)
	mod._physics_process(0.1)
	check("let go and press again: it boosts on what refilled", mod.boosting and not mod._dry)
	release(mod)
	mod.tank = 0.2
	for i in 30:
		mod._physics_process(1.0)
	check("the tank refills to full and no further", mod.tank == 1.0)
	check("REFILL takes longer than DRAIN", mod.REFILL_SECONDS > mod.DRAIN_SECONDS)
	v.is_player_driving = false
	mod._tick()
	press(mod)
	mod.tank = 0.5
	mod._physics_process(0.5)
	check("on foot the key does nothing and the tank refills", not mod.boosting and mod.tank > 0.5)
	await cleanup()


func _real_physics() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	mod.set_physics_process(true)
	var v := flag_car()
	v.gravity_scale = 0.0
	v.can_sleep = false
	v.rotation = Vector3(0, PI / 2, 0)  # faces +X
	var other := car(Vector3(50, 0, 0))
	other.gravity_scale = 0.0
	other.can_sleep = false
	mod._tick()
	press(mod)
	for i in 30:
		await physics_frame
	var fwd := v.global_transform.basis.z
	var along := v.linear_velocity.dot(fwd)
	check("in real physics, the car speeds up along its forward axis", along > 1.0
		and (v.linear_velocity - fwd * along).length() < 0.05, str(v.linear_velocity))
	check("other cars are not pushed", other.linear_velocity.length() < 0.001, str(other.linear_velocity))
	check("the tank drained while boosting", mod.tank < 1.0 and mod.tank > 0.0, str(mod.tank))
	release(mod)
	var before := v.linear_velocity.length()
	for i in 10:
		await physics_frame
	check("let go: the push stops (no more speed)", v.linear_velocity.length() <= before + 0.01,
		"%s -> %s" % [before, v.linear_velocity.length()])
	await cleanup()
	PhysicsServer3D.set_active(false)


func _driver() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var me := Node3D.new()
	add(me)
	hood.player_ready.emit(me)
	var mine := DriverCar.new()
	add(mine)
	var theirs := DriverCar.new()
	theirs.driver = Node3D.new()
	add(theirs.driver)
	add(theirs)
	mod._tick()
	check("a car with nobody driving is not yours", mod._current == null)
	mine.driver = me
	mod._tick()
	check("a car that names you as its driver is yours", mod._current == mine)
	var parked := flag_car(false)
	camera(Vector3(0, 2, -4), parked)
	mine.driver = null
	mod._tick()
	check("a car that says the player isn't driving is not yours, even with the camera in it", mod._current == null)
	var grouped := car(Vector3(30, 0, 0), Vector3.ZERO, "car")
	var seat := Node3D.new()
	add(seat, grouped)
	hood.player_ready.emit(seat)
	mod._tick()
	check("a grouped body you sit inside is yours", mod._current == grouped)
	await cleanup()


func _follow_camera() -> void:
	var mod := start_mod()
	var v := car()
	var c := camera(Vector3(0, 3, -6))
	var walker := car(Vector3(4, 0, 0))  # parked next to the camera
	for i in 4:
		mod._tick()
	check("a parked car near the camera is not yours", mod._current == null)
	v.linear_velocity = Vector3(0, 0, 15)
	for i in 3:
		v.global_position += Vector3(0, 0, STEP)
		c.global_position += Vector3(0, 0, STEP)
		mod._tick()
	check("a car the camera follows while it drives is yours", mod._current == v)
	v.linear_velocity = Vector3.ZERO
	mod._tick()
	check("stopping at a light keeps it", mod._current == v)
	c.global_position += Vector3(0, 0, -30)
	mod._tick()
	check("the camera leaving it (you got out) drops it", mod._current == null)
	var passing := car(Vector3(-5, 0, -40), Vector3(0, 0, 15))
	for i in 4:
		passing.global_position += Vector3(0, 0, STEP)
		mod._tick()
	check("a car driving past a still camera is not yours", mod._current == null)
	walker.free()
	await cleanup()


func _hud() -> void:
	var mod := start_mod()
	var v := flag_car()
	mod._tick()
	check("the bar shows while you drive", shown(mod))
	check("the bar sits in the bottom-left corner", mod.get_node("StreetNitroHUD/Panel").anchor_left == 0.0
		and mod.get_node("StreetNitroHUD/Panel").anchor_top == 1.0)
	press(mod)
	mod._physics_process(1.0)
	check("the bar shows how full the tank is", approx(bar(mod).value, mod.tank * 100.0) and bar(mod).value < 100.0,
		str(bar(mod).value))
	release(mod)
	v.is_player_driving = false
	mod._tick()
	check("on foot the bar hides", not shown(mod))
	v.is_player_driving = true
	mod.show_bar = false
	mod._tick()
	check("with the bar turned off it stays hidden while driving", not shown(mod))
	await cleanup()


func _disabled_and_exit() -> void:
	var mod := start_mod()
	var v := flag_car()
	mod._tick()
	press(mod)
	mod.enabled = false
	mod._apply_settings()
	mod._physics_process(0.5)
	check("turned off in the card: no boost, no bar", not mod.boosting and not shown(mod) and mod.tank == 1.0)
	mod.enabled = true
	press(mod)
	mod._physics_process(0.1)
	check("(setup) turned back on, it boosts", mod.boosting)
	var tree := mod.get_tree()
	root.remove_child(mod)  # the mod is turned off or removed
	check("leaving the tree: the boost lets go, the bar hides and the tree watch stops",
		not mod._held and not mod.boosting and not mod.get_node("StreetNitroHUD").visible
		and not tree.node_added.is_connected(mod._on_node_added))
	check("out of the tree it finds no car", mod.driven_vehicle() == null)
	var late := VehicleBody3D.new()
	add(late)
	check("out of the tree it doesn't track new cars", not mod._bodies.has(late.get_instance_id()))
	root.add_child(mod)
	check("added back, it watches again and sees cars", tree.node_added.is_connected(mod._on_node_added)
		and mod._bodies.has(late.get_instance_id()))
	mod._tick()
	check("added back, the bar shows again while driving", shown(mod))
	v.free()
	mod._tick()
	check("the car being freed is handled", mod._current == null and not shown(mod))
	await cleanup()


func _settings() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, Left Shift, 50%, bar shown", m0.enabled and m0.boost_key == "left_shift"
		and m0.strength == 50 and m0.show_bar)
	write_settings("[nitro]\nenabled=false\nkey=\"b\"\nstrength=80\nshow_bar=false\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.boost_key == "b" and m0.strength == 80 and not m0.show_bar)
	write_settings("[nitro]\nkey=\"rocket\"\nstrength=900\n")
	m0._load_settings()
	check("an unknown key falls back to Left Shift and strength is capped at 100",
		m0.boost_key == "left_shift" and m0.strength == 100)
	write_settings("[nitro]\nstrength=-5\n")
	m0._load_settings()
	check("strength never goes below 10%", m0.strength == 10)
	m0.enabled = true
	m0.boost_key = "caps_lock"
	m0.strength = 35
	m0.show_bar = true
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("nitro", "key") == "caps_lock"
		and cfg.get_value("nitro", "strength") == 35 and cfg.get_value("nitro", "enabled") == true
		and cfg.get_value("nitro", "show_bar") == true)
	m0.free()
	var mod := start_mod()
	check("the live mod uses the saved settings", mod.boost_key == "caps_lock" and mod.strength == 35)
	flag_car()
	mod._tick()
	check("(setup) bar shown", shown(mod))
	write_settings("[nitro]\nenabled=true\nkey=\"left_shift\"\nstrength=35\nshow_bar=false\n")
	for i in mod.SETTINGS_EVERY:
		mod._tick()
	check("settings saved elsewhere apply within a second", not shown(mod) and mod.boost_key == "left_shift")
	await cleanup()
	write_settings("")


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var v := flag_car()
	mod._tick()
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card: an on/off box, a key list, a strength slider and a bar box",
		checks.size() == 2 and picks.size() == 1 and sliders.size() == 1,
		"checks=%d picks=%d sliders=%d" % [checks.size(), picks.size(), sliders.size()])
	check("the card says everyone in co-op needs it",
		box.find_children("*", "Label", true, false).any(func(l): return "co-op" in l.text))
	if checks.size() != 2 or picks.size() != 1 or sliders.size() != 1:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var show: CheckBox = checks[1]
	var pick: OptionButton = picks[0]
	var slider: HSlider = sliders[0]
	var names := []
	for i in pick.item_count:
		names.append(pick.get_item_text(i))
	check("the key list is short and starts with Left Shift, selected",
		names == ["Left Shift", "Left Ctrl", "Left Alt", "Caps Lock", "N", "B"] and pick.selected == 0, str(names))
	check("the slider shows 50% between 10 and 100", slider.value == 50 and slider.min_value == 10
		and slider.max_value == 100 and on.button_pressed and show.button_pressed)
	pick.select(4)
	pick.item_selected.emit(4)
	check("picking N makes N the boost key at once", mod.boost_key == "n" and mod.is_boost_key(key(KEY_N, true))
		and not mod.is_boost_key(key(KEY_SHIFT, true, KEY_LOCATION_LEFT)))
	slider.value = 90
	var expect: float = 1000.0 * mod.MAX_ACCEL * 0.9
	check("moving the slider changes the push at once", approx(mod.boost_force(v).length(), expect),
		str(mod.boost_force(v)))
	check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "90%"))
	show.button_pressed = false
	check("unticking the bar box hides the bar at once", not shown(mod))
	press(mod, KEY_N, KEY_LOCATION_UNSPECIFIED)
	on.button_pressed = false
	mod._physics_process(0.2)
	check("turning it off stops the boost at once", not mod.boosting and not mod._held)
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("nitro", "key") == "n"
		and cfg.get_value("nitro", "strength") == 90 and cfg.get_value("nitro", "enabled") == false
		and cfg.get_value("nitro", "show_bar") == false)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var pick2: OptionButton = box2.find_children("*", "OptionButton", true, false)[0]
	var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
	var checks2 := box2.find_children("*", "CheckBox", true, false)
	check("a new card shows the saved settings", pick2.selected == 4 and slider2.value == 90
		and not checks2[0].button_pressed and not checks2[1].button_pressed)
	mod2.free()
	await cleanup()
	write_settings("")
