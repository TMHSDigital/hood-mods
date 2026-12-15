extends SceneTree
# Headless tests for street_cruise/main.gd with a fake `hood` API. Builds small
# fake cars (VehicleBody3D, a grouped RigidBody3D, cars that name their driver)
# and a Camera3D, feeds key events to the mod, and calls its update (_tick) and
# physics step (_physics_process) directly. Two cases turn physics on to see a
# real car hold its speed against drag and down a slope. Run by
# tests/test_street_cruise.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>" line
# per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_cruise.cfg"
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
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_cruise"})
	mod.get_node("CruiseTick").stop()  # the runner calls _tick itself
	mod.set_physics_process(false)  # ...and _physics_process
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


func flag_car(velocity := Vector3(0, 0, 15), driving := true) -> FlagCar:
	var v := FlagCar.new()
	v.is_player_driving = driving
	v.mass = 1000.0
	add(v)
	v.linear_velocity = velocity
	return v


func camera(at := Vector3.ZERO, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.global_position = at
	c.current = true
	return c


func key(code: Key, pressed: bool, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	e.echo = echo
	return e


## Press and let go of a key.
func tap(mod: Node, code := KEY_C) -> void:
	mod._input(key(code, true))
	mod._input(key(code, false))


func approx(a: float, b: float, eps := 0.01) -> bool:
	return absf(a - b) <= eps * maxf(1.0, absf(b))


func vapprox(a: Vector3, b: Vector3) -> bool:
	return a.distance_to(b) <= 0.01 * maxf(1.0, b.length())


func last_toast(hood) -> Array:
	return hood.ui.toasts.back() if not hood.ui.toasts.is_empty() else []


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
	await _set_and_cancel()
	await _accel()
	await _real_physics()
	await _driver()
	await _follow_camera()
	await _disabled_and_exit()
	await _settings()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _start() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("start is logged with the key and top speed", hood.logs.has("Street Cruise ready (C, no top speed)"), str(hood.logs))
	var t = mod.get_node_or_null("CruiseTick")
	check("which car is yours is checked ten times a second", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("not cruising at the start, and no toast", not mod.cruising and hood.ui.toasts.is_empty())
	check("the mod adds no HUD or other nodes besides its timer", mod.get_child_count() == 1)
	await cleanup()


func _keys() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("C is the default cruise key", mod.cruise_key == "c" and mod.is_cruise_key(key(KEY_C, true)))
	check("other keys are not the cruise key", not mod.is_cruise_key(key(KEY_V, true))
		and not mod.is_cruise_key(key(KEY_W, true)) and not mod.is_cruise_key(InputEventMouseButton.new()))
	tap(mod)
	check("on foot the key does nothing, quietly", not mod.cruising and hood.ui.toasts.is_empty())
	var v := flag_car()
	mod._tick()
	mod._input(key(KEY_C, true, true))
	check("key repeats are ignored", not mod.cruising)
	var field := LineEdit.new()
	add(field)
	field.grab_focus()
	tap(mod)
	check("while typing in a text box the key does nothing", not mod.cruising, str(root.gui_get_focus_owner()))
	field.release_focus()
	mod._input(key(KEY_C, false))
	check("letting go of the key does nothing", not mod.cruising)
	mod._input(key(KEY_C, true))
	check("pressing the key sets cruise control", mod.cruising)
	field.grab_focus()
	tap(mod, KEY_S)
	check("braking keys typed in a text box don't cancel it", mod.cruising)
	field.release_focus()
	mod.cancel("test")
	mod.cruise_key = "caps_lock"
	check("another key from the list works", mod.is_cruise_key(key(KEY_CAPSLOCK, true))
		and not mod.is_cruise_key(key(KEY_C, true)))
	mod.cruise_key = "l"
	var by_keycode := InputEventKey.new()
	by_keycode.keycode = KEY_L
	by_keycode.pressed = true
	check("an event with only a keycode is matched", mod.is_cruise_key(by_keycode))
	mod.cruise_key = "c"
	# A real key press through Godot's input reaches the mod.
	mod.set_process_input(true)
	Input.parse_input_event(key(KEY_C, true))
	Input.flush_buffered_events()
	await process_frame
	check("a real key press through Godot's input sets cruise control", mod.cruising)
	Input.parse_input_event(key(KEY_C, false))
	Input.parse_input_event(key(KEY_C, true))
	Input.flush_buffered_events()
	await process_frame
	check("and a second real press turns it off", not mod.cruising)
	Input.parse_input_event(key(KEY_C, false))
	Input.flush_buffered_events()
	v.free()
	await cleanup()


func _set_and_cancel() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := flag_car(Vector3(0, 0, 15))
	mod._tick()
	check("(setup) the flagged car is yours", mod._current == v)
	tap(mod)
	check("the key locks the speed you are going", mod.cruising and approx(mod.target, 15.0), str(mod.target))
	check("a toast says it is set, with the speed", last_toast(hood) == ["Cruise control set: 54 km/h", 1], str(hood.ui.toasts))
	tap(mod)
	check("pressing it again turns it off with a toast", not mod.cruising and mod.last_reason == "key"
		and last_toast(hood) == ["Cruise control off", 0], str(hood.ui.toasts))
	var n: int = hood.ui.toasts.size()
	tap(mod, KEY_S)
	check("braking when it's off shows no toast", hood.ui.toasts.size() == n)
	v.linear_velocity = Vector3(0, 0, 1.0)
	tap(mod)
	check("too slow: it won't set, and a warning says why", not mod.cruising
		and last_toast(hood) == ["Drive faster than 10 km/h to set cruise control", 2], str(hood.ui.toasts))
	v.linear_velocity = Vector3(0, 0, -12.0)
	tap(mod)
	check("reversing: it won't set", not mod.cruising)
	v.linear_velocity = Vector3(12.0, 0, 0)
	tap(mod)
	check("sliding sideways is not forward speed: it won't set", not mod.cruising)
	v.linear_velocity = Vector3(0, 0, 80.0)
	tap(mod)
	check("it never holds more than MAX_SPEED", mod.cruising and approx(mod.target, mod.MAX_SPEED))
	mod.cancel("test")
	mod.cap_kmh = 80
	v.linear_velocity = Vector3(0, 0, 30.0)
	tap(mod)
	check("with a top speed set, it holds that instead of going faster", mod.cruising
		and approx(mod.target, 80.0 / 3.6) and last_toast(hood)[0] == "Cruise control set: 80 km/h", str(mod.target))
	v.linear_velocity = Vector3(0, 0, 15.0)
	mod.cancel("test")
	mod.cap_kmh = 0
	for k in [KEY_S, KEY_DOWN, KEY_SPACE]:
		tap(mod)
		tap(mod, k)
		check("pressing %s (brake) turns it off" % OS.get_keycode_string(k), not mod.cruising and mod.last_reason == "brake")
	tap(mod)
	v.brake = 2.0
	mod._physics_process(0.016)
	check("the car's own brake turns it off", not mod.cruising and mod.last_reason == "brake"
		and mod.last_force == Vector3.ZERO)
	v.brake = 0.0
	tap(mod)
	v.engine_force = -500.0
	mod._physics_process(0.016)
	check("reversing turns it off", not mod.cruising and mod.last_reason == "brake")
	v.engine_force = 0.0
	tap(mod)
	mod._physics_process(0.016)
	check("(setup) it is still on after a normal frame", mod.cruising)
	v.linear_velocity = Vector3(0, 0, 2.0)
	mod._physics_process(0.5)
	check("a short slowdown keeps it on", mod.cruising)
	v.linear_velocity = Vector3(0, 0, 14.0)
	mod._physics_process(0.6)
	v.linear_velocity = Vector3(0, 0, 2.0)
	mod._physics_process(0.6)
	check("...and back up to speed, the stuck timer starts over", mod.cruising)
	mod._physics_process(0.6)
	check("stuck well below the set speed for a second turns it off", not mod.cruising and mod.last_reason == "stuck")
	v.linear_velocity = Vector3(0, 0, 15.0)
	tap(mod)
	mod._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check("the game losing focus turns it off", not mod.cruising and mod.last_reason == "focus")
	tap(mod)
	v.is_player_driving = false
	mod._tick()
	check("getting out turns it off", not mod.cruising and mod.last_reason == "left"
		and last_toast(hood) == ["Cruise control off", 0])
	v.is_player_driving = true
	mod._tick()
	tap(mod)
	v.free()
	mod._physics_process(0.016)
	check("the car being freed turns it off", not mod.cruising and mod.last_reason == "left")
	await cleanup()


func _accel() -> void:
	var mod := start_mod()
	mod.target = 20.0
	check("at the set speed on a flat road: no push", approx(mod.cruise_accel(20.0), 0.0))
	check("a little slow: pushes forward, KP per m/s", approx(mod.cruise_accel(19.0), mod.KP))
	check("far too slow: capped at MAX_ACCEL", approx(mod.cruise_accel(5.0), mod.MAX_ACCEL))
	check("too fast: slows down, capped at MAX_DECEL", approx(mod.cruise_accel(40.0), -mod.MAX_DECEL))
	check("uphill: makes up for the slope", approx(mod.cruise_accel(20.0, -2.0), 2.0))
	check("downhill: holds the car back", approx(mod.cruise_accel(20.0, 2.0), -2.0))
	mod._gas = true
	check("with the gas held it never slows the car", mod.cruise_accel(40.0) == 0.0
		and mod.cruise_accel(20.0, 2.0) == 0.0 and approx(mod.cruise_accel(19.0), mod.KP))
	mod._input(key(KEY_W, false))
	check("letting go of the gas lets it slow the car again", not mod._gas and mod.cruise_accel(40.0) < 0.0)
	mod._input(key(KEY_UP, true))
	check("Up is the gas too", mod._gas)
	mod._input(key(KEY_UP, false))
	var v := flag_car(Vector3(0, 0, 15))
	check("a level car has no slope", approx(mod.slope_accel(v), 0.0))
	v.rotation = Vector3(0.2, 0, 0)  # nose down
	check("nose down: gravity pulls it forward", approx(mod.slope_accel(v), 9.8 * sin(0.2)), str(mod.slope_accel(v)))
	v.rotation = Vector3(-0.2, 0, 0)
	check("nose up: gravity holds it back", approx(mod.slope_accel(v), -9.8 * sin(0.2)))
	v.gravity_scale = 0.0
	check("no gravity: no slope", approx(mod.slope_accel(v), 0.0))
	v.rotation = Vector3.ZERO
	v.gravity_scale = 1.0
	mod._tick()
	tap(mod)
	mod._physics_process(0.016)
	check("held at the set speed on the flat: no force", mod.cruising and mod.last_force.length() < 1.0, str(mod.last_force))
	v.linear_velocity = Vector3(0, 0, 14.0)
	mod._buildup = 0.0
	mod._physics_process(0.0)
	var m: float = mod.mass_of(v)
	check("below the set speed: pushed forward, mass times the acceleration",
		vapprox(mod.last_force, Vector3(0, 0, m * mod.KP)), str(mod.last_force))
	v.rotation = Vector3(0, 1.0, 0)  # turned: forward is now along +X and +Z
	var fwd := v.global_transform.basis.z
	v.linear_velocity = fwd * 14.0
	mod._buildup = 0.0
	mod._physics_process(0.0)
	check("the push is along the car's forward axis, never up or sideways",
		vapprox(mod.last_force, fwd * (m * mod.KP)), str(mod.last_force))
	mod._buildup = 0.0
	v.linear_velocity = fwd * 14.0  # 1 m/s under the set 15
	for i in 10:
		mod._physics_process(0.1)
	check("a steady gap builds up a slow extra push", mod.last_force.length() > m * (mod.KP + 0.5 * mod.KI), str(mod.last_force))
	for i in 100:
		mod._physics_process(0.1)
	check("the slow extra push is capped", approx(mod.last_force.length(), m * minf(mod.KP + mod.KI * mod.MAX_BUILDUP, mod.MAX_ACCEL)),
		str(mod.last_force))
	await cleanup()


func _real_physics() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	mod.set_physics_process(true)
	# On a flat, with drag: a car on cruise keeps its speed, one without slows.
	var v := FlagCar.new()
	add(v)
	var free_car := car(Vector3(50, 0, 0))
	for b in [v, free_car]:
		b.mass = 1000.0  # set in the tree, so the engine uses it
		b.gravity_scale = 0.0
		b.can_sleep = false
		b.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		b.linear_damp = 0.1
	v.rotation = Vector3(0, 0.6, 0)
	await physics_frame
	v.linear_velocity = v.global_transform.basis.z * 15.0
	free_car.linear_velocity = Vector3(0, 0, 15.0)
	mod._tick()
	tap(mod)
	check("(setup) cruise control set at 15 m/s", mod.cruising and approx(mod.target, 15.0), str(mod.target))
	for i in 300:
		await physics_frame
	var speed: float = mod.forward_speed(v)
	check("in real physics, a car with drag holds its set speed", absf(speed - 15.0) < 0.5, str(speed))
	check("...and doesn't drift sideways or up", (v.linear_velocity - v.global_transform.basis.z * speed).length() < 0.05,
		str(v.linear_velocity))
	check("...while a car without it slows down", free_car.linear_velocity.z < 12.0, str(free_car.linear_velocity))
	tap(mod)
	var off: float = mod.forward_speed(v)
	for i in 60:
		await physics_frame
	check("once off, nothing keeps pushing (it only slows)", mod.forward_speed(v) < off, "%s -> %s" % [off, mod.forward_speed(v)])
	# Down a slope: gravity on, nose down. It holds the forward speed.
	v.free()
	free_car.free()
	var hill := FlagCar.new()
	add(hill)
	hill.mass = 1000.0
	hill.can_sleep = false
	hill.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	hill.linear_damp = 0.0
	hill.rotation = Vector3(0.2, 0, 0)
	await physics_frame
	hill.linear_velocity = hill.global_transform.basis.z * 15.0
	mod._tick()
	tap(mod)
	for i in 120:
		await physics_frame
	speed = mod.forward_speed(hill)
	check("in real physics, down a slope it holds the speed instead of running away", mod.cruising
		and absf(speed - 15.0) < 0.3, str(speed))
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
	mine.linear_velocity = Vector3(0, 0, 15)
	var theirs := DriverCar.new()
	theirs.driver = Node3D.new()
	add(theirs.driver)
	add(theirs)
	mod._tick()
	check("a car with nobody driving is not yours", mod._current == null)
	mine.driver = me
	mod._tick()
	check("a car that names you as its driver is yours", mod._current == mine)
	tap(mod)
	check("(setup) cruise control set on it", mod.cruising)
	var parked := flag_car(Vector3.ZERO, false)
	camera(Vector3(0, 2, -4), parked)
	mine.driver = null
	mod._tick()
	check("a car that says the player isn't driving is not yours, even with the camera in it",
		mod._current == null and not mod.cruising)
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
	tap(mod)
	check("(setup) cruise control set on it", mod.cruising)
	c.global_position += Vector3(0, 0, -30)
	mod._tick()
	check("the camera leaving it (you got out) drops it and turns cruise off", mod._current == null and not mod.cruising)
	var passing := car(Vector3(-5, 0, -40), Vector3(0, 0, 15))
	for i in 4:
		passing.global_position += Vector3(0, 0, STEP)
		mod._tick()
	check("a car driving past a still camera is not yours", mod._current == null)
	walker.free()
	await cleanup()


func _disabled_and_exit() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := flag_car()
	mod._tick()
	tap(mod)
	mod.enabled = false
	mod._apply_settings()
	check("turned off in the card: cruise control turns off with a toast", not mod.cruising
		and mod.last_reason == "off" and last_toast(hood) == ["Cruise control off", 0])
	tap(mod)
	check("turned off: the key does nothing", not mod.cruising)
	mod.enabled = true
	tap(mod)
	check("(setup) turned back on, it sets", mod.cruising)
	var n: int = hood.ui.toasts.size()
	var tree := mod.get_tree()
	root.remove_child(mod)  # the mod is turned off or removed
	check("leaving the tree: cruise control stops quietly and the tree watch stops",
		not mod.cruising and hood.ui.toasts.size() == n and not tree.node_added.is_connected(mod._on_node_added))
	check("out of the tree it finds no car", mod.driven_vehicle() == null)
	var late := VehicleBody3D.new()
	add(late)
	check("out of the tree it doesn't track new cars", not mod._bodies.has(late.get_instance_id()))
	root.add_child(mod)
	check("added back, it watches again and sees cars", tree.node_added.is_connected(mod._on_node_added)
		and mod._bodies.has(late.get_instance_id()))
	mod._tick()
	check("added back, it finds your car again", mod._current == v)
	await cleanup()


func _settings() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, C, no top speed", m0.enabled and m0.cruise_key == "c" and m0.cap_kmh == 0)
	write_settings("[cruise]\nenabled=false\nkey=\"v\"\ncap_kmh=100\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.cruise_key == "v" and m0.cap_kmh == 100)
	write_settings("[cruise]\nkey=\"space\"\ncap_kmh=900\n")
	m0._load_settings()
	check("an unknown key falls back to C and an unknown top speed to none",
		m0.cruise_key == "c" and m0.cap_kmh == 0)
	m0.enabled = true
	m0.cruise_key = "l"
	m0.cap_kmh = 50
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("cruise", "key") == "l"
		and cfg.get_value("cruise", "cap_kmh") == 50 and cfg.get_value("cruise", "enabled") == true)
	m0.free()
	var mod := start_mod()
	check("the live mod uses the saved settings", mod.cruise_key == "l" and mod.cap_kmh == 50)
	write_settings("[cruise]\nenabled=false\nkey=\"c\"\ncap_kmh=50\n")
	for i in mod.SETTINGS_EVERY:
		mod._tick()
	check("settings saved elsewhere apply within a second", not mod.enabled and mod.cruise_key == "c")
	await cleanup()
	write_settings("")


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var v := flag_car(Vector3(0, 0, 30))
	mod._tick()
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	check("card: an on/off box, a key list and a top speed list", checks.size() == 1 and picks.size() == 2,
		"checks=%d picks=%d" % [checks.size(), picks.size()])
	check("the card says everyone in co-op needs it",
		box.find_children("*", "Label", true, false).any(func(l): return "co-op" in l.text))
	if checks.size() != 1 or picks.size() != 2:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var pick: OptionButton = picks[0]
	var caps: OptionButton = picks[1]
	var names := []
	for i in pick.item_count:
		names.append(pick.get_item_text(i))
	check("the key list starts with C, selected", names == ["C", "V", "L", "Caps Lock"] and pick.selected == 0, str(names))
	var cap_names := []
	for i in caps.item_count:
		cap_names.append(caps.get_item_text(i))
	check("the top speed list starts with None, selected",
		cap_names == ["None", "50 km/h", "80 km/h", "100 km/h", "130 km/h"] and caps.selected == 0 and on.button_pressed,
		str(cap_names))
	pick.select(1)
	pick.item_selected.emit(1)
	check("picking V makes V the cruise key at once", mod.cruise_key == "v" and mod.is_cruise_key(key(KEY_V, true))
		and not mod.is_cruise_key(key(KEY_C, true)))
	tap(mod, KEY_V)
	check("(setup) cruise set at 30 m/s with the new key", mod.cruising and approx(mod.target, 30.0))
	caps.select(2)
	caps.item_selected.emit(2)
	check("picking a top speed lowers the held speed at once", mod.cap_kmh == 80 and approx(mod.target, 80.0 / 3.6),
		str(mod.target))
	on.button_pressed = false
	check("turning it off stops cruise control at once", not mod.cruising)
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("cruise", "key") == "v"
		and cfg.get_value("cruise", "cap_kmh") == 80 and cfg.get_value("cruise", "enabled") == false)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var picks2 := box2.find_children("*", "OptionButton", true, false)
	var checks2 := box2.find_children("*", "CheckBox", true, false)
	check("a new card shows the saved settings", picks2[0].selected == 1 and picks2[1].selected == 2
		and not checks2[0].button_pressed)
	mod2.free()
	v.free()
	await cleanup()
	write_settings("")
