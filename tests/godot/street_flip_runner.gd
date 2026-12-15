extends SceneTree
# Headless tests for street_flip/main.gd with a fake `hood` API. Builds small
# fake cars (VehicleBody3D, a grouped RigidBody3D, cars that name their driver)
# and a Camera3D, rolls them over, feeds key events to the mod, and calls its
# update (_tick) and physics step (_physics_process) directly. One case turns
# physics on to see a real flipped car land on its wheels. Run by
# tests/test_street_flip.py, which copies this file and main.gd into a temporary
# Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>" line per case,
# then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_flip.cfg"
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
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_flip"})
	mod.get_node("FlipTick").stop()  # the runner calls _tick itself
	mod.set_physics_process(false)   # ...and _physics_process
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
	v.name = "FlagCar"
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


func key(code: Key, pressed := true, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	e.echo = echo
	return e


func press(mod: Node, code := KEY_BACKSPACE) -> void:
	mod._input(key(code, true))
	mod._input(key(code, false))


## Rolls a car onto its roof (or by another angle around its forward axis),
## facing `yaw`.
func roll(v: Node3D, degrees := 180.0, yaw := 0.0) -> void:
	v.rotation = Vector3.ZERO
	v.rotate_y(yaw)
	v.rotate_object_local(Vector3(0, 0, 1), deg_to_rad(degrees))


func toasts(hood: Hood) -> Array:
	return hood.ui.toasts.map(func(t): return t[0])


func approx(a: float, b: float, eps := 0.01) -> bool:
	return absf(a - b) <= eps * maxf(1.0, absf(b))


func vapprox(a: Vector3, b: Vector3, eps := 0.01) -> bool:
	return a.distance_to(b) <= eps * maxf(1.0, b.length())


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
	await _tilt()
	await _flip()
	await _refusals()
	await _cooldown()
	await _auto()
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
	check("start is logged with the key", hood.logs.has("Street Flip ready (Backspace)"), str(hood.logs))
	var t = mod.get_node_or_null("FlipTick")
	check("which car is yours is checked ten times a second", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("defaults: on, Backspace, no auto flip, 5 s delay, no cooldown", mod.enabled and mod.flip_key == "backspace"
		and not mod.auto_flip and mod.auto_delay == 5 and mod.cooldown == 0.0)
	await cleanup()


func _keys() -> void:
	var mod := start_mod()
	check("Backspace is the default flip key", mod.is_flip_key(key(KEY_BACKSPACE)))
	check("other keys and the mouse are not the flip key", not mod.is_flip_key(key(KEY_W))
		and not mod.is_flip_key(key(KEY_DELETE)) and not mod.is_flip_key(InputEventMouseButton.new()))
	var by_keycode := InputEventKey.new()
	by_keycode.keycode = KEY_BACKSPACE
	by_keycode.pressed = true
	check("an event with only a keycode is matched", mod.is_flip_key(by_keycode))
	mod.flip_key = "home"
	check("another key from the list works", mod.is_flip_key(key(KEY_HOME)) and not mod.is_flip_key(key(KEY_BACKSPACE)))
	mod.flip_key = "rocket"
	check("an unknown key id falls back to Backspace", mod.is_flip_key(key(KEY_BACKSPACE)))
	mod.flip_key = "backspace"
	await cleanup()


func _tilt() -> void:
	var mod := start_mod()
	var v := car()
	check("upright: tilt 0, not upset", approx(mod.tilt_degrees(v), 0.0) and not mod.is_upset(v))
	roll(v, 30.0)
	check("leaning 30 degrees (a bank, a kerb) is not upset", approx(mod.tilt_degrees(v), 30.0) and not mod.is_upset(v),
		str(mod.tilt_degrees(v)))
	roll(v, 90.0)
	check("on its side is upset", approx(mod.tilt_degrees(v), 90.0) and mod.is_upset(v))
	roll(v, 180.0)
	check("on its roof is upset", approx(mod.tilt_degrees(v), 180.0) and mod.is_upset(v))
	v.rotation = Vector3(deg_to_rad(-75.0), 0, 0)
	check("nose down in a ditch, past the limit, is upset", mod.is_upset(v), str(mod.tilt_degrees(v)))
	roll(v, 180.0, 0.7)
	check("the heading of a car on its roof is the way its nose points", approx(mod.heading(v), 0.7), str(mod.heading(v)))
	v.rotation = Vector3(deg_to_rad(-90.0), 0.0, 0.0)
	v.rotate_y(1.2)
	check("standing on its nose, the heading comes from the roof", is_finite(mod.heading(v)))
	await cleanup()


func _flip() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := flag_car()
	v.global_position = Vector3(10, 2, -5)
	roll(v, 170.0, -2.0)
	v.linear_velocity = Vector3(0.5, -0.3, 0.2)
	v.angular_velocity = Vector3(1, 2, 3)
	var nose := v.global_transform.basis.z
	mod._tick()
	check("(setup) the rolled car is yours", mod._current == v)
	check("a slow car on its roof can be flipped", mod.can_flip(v), mod.refusal(v))
	press(mod)
	var b := v.global_transform.basis
	check("the key flips it: upright", vapprox(b.y, Vector3.UP, 0.001), str(b.y))
	var flat := Vector3(nose.x, 0, nose.z).normalized()
	check("with the same heading", vapprox(b.z, flat, 0.001), "%s vs %s" % [b.z, flat])
	check("lifted by LIFT metres, not moved sideways", vapprox(v.global_position, Vector3(10, 2 + mod.LIFT, -5), 0.001),
		str(v.global_position))
	check("no speed and no spin left", v.linear_velocity == Vector3.ZERO and v.angular_velocity == Vector3.ZERO)
	check("the flip is toasted as good news", hood.ui.toasts.size() == 1 and hood.ui.toasts[0][1] == 1, str(hood.ui.toasts))
	check("and logged", hood.logs.any(func(l): return "flipped" in l), str(hood.logs))
	check("the cooldown starts", mod.cooldown == mod.COOLDOWN and mod.flips == 1)
	# A car you drive that is a plain node (no physics) keeps its scale.
	var plain := Node3D.new()
	plain.add_to_group("vehicles")
	add(plain)
	plain.scale = Vector3(2, 2, 2)
	roll(plain, 120.0, 0.3)
	plain.scale = Vector3(2, 2, 2)
	mod.flip(plain)
	check("a scaled car keeps its scale", vapprox(plain.scale, Vector3(2, 2, 2), 0.001)
		and vapprox(plain.global_transform.basis.y.normalized(), Vector3.UP, 0.001), str(plain.scale))
	await cleanup()


func _refusals() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := flag_car()
	mod._tick()
	press(mod)
	check("upright: the key refuses with a toast and nothing moves", mod.flips == 0 and v.rotation == Vector3.ZERO
		and toasts(hood) == ["Your car is already on its wheels"] and hood.ui.toasts[0][1] == 2, str(hood.ui.toasts))
	roll(v, 30.0)
	press(mod)
	check("leaning a little still counts as upright", mod.flips == 0)
	roll(v, 180.0)
	v.linear_velocity = Vector3(0, 0, 8)
	hood.ui.toasts.clear()
	press(mod)
	check("upside down but still moving fast: refused", mod.flips == 0
		and toasts(hood) == ["Slow down to flip the car"], str(hood.ui.toasts))
	v.linear_velocity = Vector3(0, 0, 2)
	press(mod)
	check("slow enough (under MAX_FLIP_SPEED): flipped", mod.flips == 1)
	roll(v, 180.0)
	v.linear_velocity = Vector3.ZERO
	mod._input(key(KEY_BACKSPACE, true, true))
	check("a key repeat doesn't flip", mod.flips == 1)
	mod._input(key(KEY_BACKSPACE, false))
	check("letting go of the key doesn't flip", mod.flips == 1)
	mod.cooldown = 0.0
	var field := LineEdit.new()
	add(field)
	field.grab_focus()
	press(mod)
	check("while typing in a text box the key doesn't flip", mod.flips == 1, str(root.gui_get_focus_owner()))
	field.release_focus()
	v.is_player_driving = false
	mod._tick()
	hood.ui.toasts.clear()
	press(mod)
	check("on foot the key does nothing, not even a toast", mod.flips == 1 and hood.ui.toasts.is_empty(),
		str(hood.ui.toasts))
	var someone_elses := flag_car(false)
	roll(someone_elses, 180.0)
	press(mod)
	check("another car on its roof is never touched", someone_elses.global_transform.basis.y.y < -0.9)
	v.is_player_driving = true
	mod._tick()
	# A real key press through Godot's input reaches the mod.
	mod.set_process_input(true)
	Input.parse_input_event(key(KEY_BACKSPACE, true))
	Input.flush_buffered_events()
	Input.parse_input_event(key(KEY_BACKSPACE, false))
	Input.flush_buffered_events()
	await process_frame
	check("a real key press through Godot's input flips the car", mod.flips == 2
		and v.global_transform.basis.y.y > 0.99)
	await cleanup()


func _cooldown() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := flag_car()
	mod._tick()
	roll(v, 180.0)
	press(mod)
	roll(v, 180.0)  # rolled straight over again
	hood.ui.toasts.clear()
	press(mod)
	check("right after a flip the key waits, and says for how long", mod.flips == 1
		and toasts(hood) == ["Flip ready again in 3 s"], str(hood.ui.toasts))
	mod._physics_process(2.5)
	hood.ui.toasts.clear()
	press(mod)
	check("the wait counts down", mod.flips == 1 and toasts(hood) == ["Flip ready again in 1 s"], str(hood.ui.toasts))
	mod._physics_process(0.6)
	press(mod)
	check("after COOLDOWN seconds it flips again", mod.flips == 2 and mod.cooldown == mod.COOLDOWN)
	check("the cooldown is a few seconds", mod.COOLDOWN >= 1.0 and mod.COOLDOWN <= 10.0)
	await cleanup()


func _auto() -> void:
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := flag_car()
	mod._tick()
	roll(v, 180.0)
	for i in 20:
		mod._physics_process(1.0)
	check("auto flip is off by default: the car stays on its roof", mod.flips == 0 and v.global_transform.basis.y.y < -0.9)
	mod.auto_flip = true
	mod.auto_delay = 4
	mod._physics_process(2.0)
	check("auto flip on: it counts the time upside down and still", mod.flips == 0 and approx(mod.upset_time, 2.0))
	v.linear_velocity = Vector3(0, 0, 3)
	mod._physics_process(0.5)
	check("moving resets the count (sliding on the roof)", mod.upset_time == 0.0)
	v.linear_velocity = Vector3.ZERO
	mod._physics_process(3.9)
	check("not before the delay", mod.flips == 0)
	mod._physics_process(0.2)
	check("after the delay the car flips by itself", mod.flips == 1 and v.global_transform.basis.y.y > 0.99
		and toasts(hood).size() == 1)
	for i in 10:
		mod._physics_process(1.0)
	check("upright, it isn't flipped again", mod.flips == 1 and mod.upset_time == 0.0)
	roll(v, 90.0)
	for i in 5:
		mod._physics_process(1.0)
	check("on its side, still, it flips by itself too", mod.flips == 2)
	v.is_player_driving = false
	mod._tick()
	roll(v, 180.0)
	for i in 10:
		mod._physics_process(1.0)
	check("a car you got out of is never auto flipped", mod.flips == 2)
	mod.enabled = false
	v.is_player_driving = true
	mod._tick()
	for i in 10:
		mod._physics_process(1.0)
	check("turned off: no auto flip", mod.flips == 2)
	await cleanup()


func _real_physics() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	mod.set_physics_process(true)
	var floor := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	var plane := BoxShape3D.new()
	plane.size = Vector3(100, 1, 100)
	floor_shape.shape = plane
	floor.add_child(floor_shape)
	add(floor)
	floor.global_position = Vector3(0, -0.5, 0)
	var v := car(Vector3(0, 0.75, 0), Vector3.ZERO, "car")
	var body := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2, 1.5, 4)
	body.shape = box
	v.add_child(body)
	v.can_sleep = false
	roll(v, 180.0, 0.5)
	camera(Vector3(0, 2, -4), v)  # the camera rides in the car: it's yours
	for i in 30:
		await physics_frame
	check("(setup) in real physics the car lies on its roof", v.global_transform.basis.y.y < -0.9, str(v.global_transform.basis.y))
	mod._tick()
	press(mod)
	for i in 90:
		await physics_frame
	var b := v.global_transform.basis
	check("in real physics the flipped car lands on its wheels and stays there", b.y.y > 0.99, str(b.y))
	check("still facing the same way", approx(mod.heading(v), 0.5, 0.02), str(mod.heading(v)))
	check("and comes to rest", v.linear_velocity.length() < 0.5, str(v.linear_velocity))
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
	roll(theirs, 180.0)
	roll(mine, 180.0)
	press(mod)
	check("only the car you drive is flipped", mine.global_transform.basis.y.y > 0.99
		and theirs.global_transform.basis.y.y < -0.9)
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
	roll(v, 180.0)
	mod._tick()
	mod._tick()
	check("rolled over and stopped, it's still yours", mod._current == v)
	press(mod)
	check("so the key flips it", mod.flips == 1 and v.global_transform.basis.y.y > 0.99)
	mod._tick()
	mod._tick()
	check("after the lift it's still yours", mod._current == v)
	c.global_position += Vector3(0, 0, -30)
	mod._tick()
	check("the camera leaving it (you got out) drops it", mod._current == null)
	walker.free()
	await cleanup()


func _disabled_and_exit() -> void:
	var mod := start_mod()
	var v := flag_car()
	mod._tick()
	roll(v, 180.0)
	mod.enabled = false
	mod._apply_settings()
	press(mod)
	check("turned off in the card: the key does nothing", mod.flips == 0)
	mod.enabled = true
	var tree := mod.get_tree()
	root.remove_child(mod)  # the mod is turned off or removed
	check("leaving the tree: the car is forgotten and the tree watch stops",
		mod._current == null and not tree.node_added.is_connected(mod._on_node_added))
	check("out of the tree it finds no car", mod.driven_vehicle() == null)
	check("out of the tree it doesn't flip", not mod.try_flip())
	var late := VehicleBody3D.new()
	add(late)
	check("out of the tree it doesn't track new cars", not mod._bodies.has(late.get_instance_id()))
	root.add_child(mod)
	check("added back, it watches again and sees cars", tree.node_added.is_connected(mod._on_node_added)
		and mod._bodies.has(late.get_instance_id()))
	mod._tick()
	press(mod)
	check("added back, the key flips again", mod.flips == 1)
	v.free()
	mod._tick()
	mod.cooldown = 0.0
	check("the car being freed is handled", mod._current == null and not mod.try_flip())
	mod.auto_flip = true
	mod._physics_process(10.0)
	check("auto flip with no car is harmless", mod.flips == 1)
	await cleanup()


func _settings() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, Backspace, auto off, 5 s", m0.enabled and m0.flip_key == "backspace"
		and not m0.auto_flip and m0.auto_delay == 5)
	write_settings("[flip]\nenabled=false\nkey=\"end\"\nauto=true\nauto_delay=9\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.flip_key == "end" and m0.auto_flip and m0.auto_delay == 9)
	write_settings("[flip]\nkey=\"rocket\"\nauto_delay=900\n")
	m0._load_settings()
	check("an unknown key falls back to Backspace and the delay is capped at 15",
		m0.flip_key == "backspace" and m0.auto_delay == 15)
	write_settings("[flip]\nauto_delay=-5\n")
	m0._load_settings()
	check("the delay never goes below 2 s", m0.auto_delay == 2)
	m0.enabled = true
	m0.flip_key = "insert"
	m0.auto_flip = true
	m0.auto_delay = 7
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("flip", "key") == "insert"
		and cfg.get_value("flip", "auto") == true and cfg.get_value("flip", "auto_delay") == 7
		and cfg.get_value("flip", "enabled") == true)
	m0.free()
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("the live mod uses the saved settings", mod.flip_key == "insert" and mod.auto_flip and mod.auto_delay == 7)
	check("the start log says auto flip is on", hood.logs.has("Street Flip ready (Insert, auto flip after 7 s)"),
		str(hood.logs))
	write_settings("[flip]\nenabled=true\nkey=\"delete\"\nauto=false\nauto_delay=7\n")
	for i in mod.SETTINGS_EVERY:
		mod._tick()
	check("settings saved elsewhere apply within a second", mod.flip_key == "delete" and not mod.auto_flip)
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
	check("card: an on/off box, a key list, an auto flip box and a delay slider",
		checks.size() == 2 and picks.size() == 1 and sliders.size() == 1,
		"checks=%d picks=%d sliders=%d" % [checks.size(), picks.size(), sliders.size()])
	check("the card says everyone in co-op needs it",
		box.find_children("*", "Label", true, false).any(func(l): return "co-op" in l.text))
	if checks.size() != 2 or picks.size() != 1 or sliders.size() != 1:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var auto: CheckBox = checks[1]
	var pick: OptionButton = picks[0]
	var slider: HSlider = sliders[0]
	var names := []
	for i in pick.item_count:
		names.append(pick.get_item_text(i))
	check("the key list is short and starts with Backspace, selected",
		names == ["Backspace", "Insert", "Home", "End", "Delete"] and pick.selected == 0, str(names))
	check("the slider shows 5 s between 2 and 15, greyed out while auto flip is off", slider.value == 5
		and slider.min_value == 2 and slider.max_value == 15 and not slider.editable
		and on.button_pressed and not auto.button_pressed)
	pick.select(2)
	pick.item_selected.emit(2)
	check("picking Home makes Home the flip key at once", mod.flip_key == "home" and mod.is_flip_key(key(KEY_HOME))
		and not mod.is_flip_key(key(KEY_BACKSPACE)))
	auto.button_pressed = true
	check("ticking auto flip turns it on at once and frees the slider", mod.auto_flip and slider.editable)
	slider.value = 3
	check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "3 s"))
	roll(v, 180.0)
	for i in 4:
		mod._physics_process(1.0)
	check("moving the slider changes the auto flip delay at once", mod.auto_delay == 3 and mod.flips == 1)
	on.button_pressed = false
	roll(v, 180.0)
	mod.cooldown = 0.0
	press(mod, KEY_HOME)
	check("turning it off stops the key at once", mod.flips == 1)
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("flip", "key") == "home"
		and cfg.get_value("flip", "auto") == true and cfg.get_value("flip", "auto_delay") == 3
		and cfg.get_value("flip", "enabled") == false)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var pick2: OptionButton = box2.find_children("*", "OptionButton", true, false)[0]
	var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
	var checks2 := box2.find_children("*", "CheckBox", true, false)
	check("a new card shows the saved settings", pick2.selected == 2 and slider2.value == 3 and slider2.editable
		and not checks2[0].button_pressed and checks2[1].button_pressed)
	mod2.free()
	await cleanup()
	write_settings("")
