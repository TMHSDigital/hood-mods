extends SceneTree
# Headless tests for street_hop/main.gd with a fake `hood` API. Builds small
# fake cars (VehicleBody3D, a grouped RigidBody3D, cars that name their driver)
# and a Camera3D, feeds key events to the mod, and calls its update (_tick) and
# physics step (_physics_process) directly. One case turns physics on to see a
# real car hop. Run by tests/test_street_hop.py, which copies this file and
# main.gd into a temporary Godot project. Prints one "PASS <name>" or
# "FAIL <name>: <why>" line per case, then "DONE <failures>", and exits 1 if
# any case failed.

const SETTINGS := "user://mod_settings/street_hop.cfg"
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
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_hop"})
	mod.get_node("HopTick").stop()  # the runner calls _tick itself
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


func key(code: Key, pressed: bool, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	e.echo = echo
	return e


func press(mod: Node, code := KEY_H) -> void:
	mod._input(key(code, true))


func release(mod: Node, code := KEY_H) -> void:
	mod._input(key(code, false))


## Press, hold for `held` seconds of physics, let go and run the next frame.
func tap(mod: Node, held := 0.1, code := KEY_H) -> void:
	press(mod, code)
	mod._physics_process(held)
	release(mod, code)
	mod._physics_process(0.0)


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
	await _impulse()
	await _hop_flow()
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
	check("start is logged with the key and strength", hood.logs.has("Street Hop ready (H, 50%)"), str(hood.logs))
	var t = mod.get_node_or_null("HopTick")
	check("which car is yours is checked ten times a second", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("no hops and no cooldown at the start", mod.hops == 0 and mod.cooldown == 0.0)
	check("the mod adds no HUD or other nodes besides its timer", mod.get_child_count() == 1)
	await cleanup()


func _keys() -> void:
	var mod := start_mod()
	check("H is the default hop key", mod.hop_key == "h" and mod.is_hop_key(key(KEY_H, true)))
	check("Space is not offered", not mod.HOP_KEYS.values().any(func(s): return s[1] == KEY_SPACE))
	check("other keys are not the hop key", not mod.is_hop_key(key(KEY_SPACE, true))
		and not mod.is_hop_key(key(KEY_W, true)) and not mod.is_hop_key(InputEventMouseButton.new()))
	press(mod)
	check("pressing the key holds it", mod._held)
	release(mod)
	check("letting go asks for a hop", not mod._held and mod._release)
	mod._release = false
	release(mod)
	check("a release without a press asks for nothing", not mod._release)
	mod._input(key(KEY_H, true, true))
	check("key repeats are ignored", not mod._held)
	var field := LineEdit.new()
	add(field)
	field.grab_focus()
	press(mod)
	check("while typing in a text box the key does nothing", not mod._held, str(root.gui_get_focus_owner()))
	release(mod)
	check("...and its release doesn't hop", not mod._release)
	field.release_focus()
	press(mod)
	check("(setup) the key works again once the text box lets go", mod._held)
	mod._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check("the game losing focus lets go of the key without a hop", not mod._held and not mod._release)
	mod.hop_key = "caps_lock"
	check("another key from the list works", mod.is_hop_key(key(KEY_CAPSLOCK, true))
		and not mod.is_hop_key(key(KEY_H, true)))
	mod.hop_key = "j"
	var by_keycode := InputEventKey.new()
	by_keycode.keycode = KEY_J
	by_keycode.pressed = true
	check("an event with only a keycode is matched", mod.is_hop_key(by_keycode))
	mod.hop_key = "h"
	# A real key press through Godot's input reaches the mod.
	mod.set_process_input(true)
	Input.parse_input_event(key(KEY_H, true))
	Input.flush_buffered_events()
	await process_frame
	check("a real key press through Godot's input holds the key", mod._held)
	Input.parse_input_event(key(KEY_H, false))
	Input.flush_buffered_events()
	await process_frame
	check("and the real release asks for a hop", not mod._held and mod._release)
	await cleanup()


func _impulse() -> void:
	var mod := start_mod()
	var v := car()
	# Physics is off here, so the engine reports its default mass; the real
	# masses are checked in _real_physics().
	var m: float = mod.mass_of(v)
	var tap_kick: float = m * mod.MAX_HOP_SPEED * 0.5  # 50% strength
	var f: Vector3 = mod.hop_impulse(v)
	check("a tap hop is mass x speed x strength, straight up", vapprox(f, Vector3(0, tap_kick, 0)), str(f))
	f = mod.hop_impulse(v, 1.0)
	check("a fully charged hop is CHARGED_MULT times as strong", vapprox(f, Vector3(0, tap_kick * mod.CHARGED_MULT, 0)), str(f))
	f = mod.hop_impulse(v, 7.0)
	check("charge past full is capped", vapprox(f, Vector3(0, tap_kick * mod.CHARGED_MULT, 0)), str(f))
	v.rotation = Vector3(0.5, 0.9, -0.4)
	f = mod.hop_impulse(v)
	check("a tilted car still hops straight up, never sideways", vapprox(f, Vector3(0, tap_kick, 0)), str(f))
	v.rotation = Vector3.ZERO
	mod.strength = 100
	check("100% strength is the full hop speed", approx(mod.hop_impulse(v).y, m * mod.MAX_HOP_SPEED))
	v.linear_velocity = Vector3(0, 5.0, 0)
	check("a car already rising only gets up to MAX_RISE",
		approx(mod.hop_impulse(v, 1.0).y, m * (mod.MAX_RISE - 5.0)), str(mod.hop_impulse(v, 1.0)))
	v.linear_velocity = Vector3(0, mod.MAX_RISE + 1.0, 0)
	check("a car rising fast gets no more lift", mod.hop_impulse(v) == Vector3.ZERO)
	v.linear_velocity = Vector3(0, -6.0, 20.0)
	check("a falling or speeding car gets the normal hop", approx(mod.hop_impulse(v).y, m * mod.MAX_HOP_SPEED))
	check("the biggest hop is sane (under 3 m high)",
		pow(minf(mod.MAX_HOP_SPEED * mod.CHARGED_MULT, mod.MAX_RISE), 2) / (2.0 * 9.8) < 3.0)
	v.linear_velocity = Vector3.ZERO
	var w := VehicleWheel3D.new()
	add(w, v)
	check("a car with wheels off the ground can't hop (no mid-air hops)", not mod.can_hop(v)
		and mod.hop_impulse(v) == Vector3.ZERO)
	var plain := Node3D.new()
	plain.add_to_group("vehicles")
	add(plain)
	check("a vehicle that isn't a physics body never hops", mod.hop_impulse(plain) == Vector3.ZERO)
	mod.strength = 50
	check("a tap (up to TAP_SECONDS) has no charge", mod.charge_for(0.0) == 0.0 and mod.charge_for(mod.TAP_SECONDS) == 0.0)
	check("charge grows while held", approx(mod.charge_for(mod.TAP_SECONDS + mod.CHARGE_SECONDS / 2.0), 0.5))
	check("charge is full after TAP_SECONDS + CHARGE_SECONDS and stays full",
		mod.charge_for(mod.TAP_SECONDS + mod.CHARGE_SECONDS) == 1.0 and mod.charge_for(60.0) == 1.0)
	mod.charging = false
	check("with charging off, holding is just a normal hop", mod.charge_for(5.0) == 0.0)
	await cleanup()


func _hop_flow() -> void:
	var mod := start_mod()
	var v := flag_car()
	var tap_kick: float = mod.mass_of(v) * mod.MAX_HOP_SPEED * 0.5
	tap(mod)
	check("on foot the key does nothing", mod.hops == 0)
	mod._tick()
	check("(setup) the flagged car is yours", mod._current == v)
	press(mod)
	mod._physics_process(0.05)
	check("pressing doesn't hop yet", mod.hops == 0)
	release(mod)
	mod._physics_process(0.0)
	check("letting go hops the car you drive once", mod.hops == 1 and vapprox(mod.last_impulse, Vector3(0, tap_kick, 0)),
		str(mod.last_impulse))
	check("the key then rests for COOLDOWN", approx(mod.cooldown, mod.COOLDOWN))
	tap(mod, 0.1)
	check("tapping again during the rest does nothing", mod.hops == 1)
	mod._physics_process(mod.COOLDOWN)
	check("the rest runs out", mod.cooldown == 0.0)
	tap(mod, 0.1)
	check("after the rest it hops again", mod.hops == 2)
	mod._physics_process(mod.COOLDOWN)
	press(mod)
	for i in 15:
		mod._physics_process(0.1)
	release(mod)
	mod._physics_process(0.0)
	check("holding for 1.5 s gives a fully charged hop", mod.hops == 3
		and vapprox(mod.last_impulse, Vector3(0, tap_kick * mod.CHARGED_MULT, 0)), str(mod.last_impulse))
	mod._physics_process(mod.COOLDOWN)
	press(mod)
	mod._physics_process(mod.TAP_SECONDS + mod.CHARGE_SECONDS / 2.0)
	release(mod)
	mod._physics_process(0.0)
	check("a half hold gives a half-charged hop",
		vapprox(mod.last_impulse, Vector3(0, tap_kick * lerpf(1.0, mod.CHARGED_MULT, 0.5), 0)), str(mod.last_impulse))
	mod._physics_process(mod.COOLDOWN)
	mod.charging = false
	press(mod)
	mod._physics_process(1.5)
	release(mod)
	mod._physics_process(0.0)
	check("with charging off, a long hold is a normal hop", vapprox(mod.last_impulse, Vector3(0, tap_kick, 0)),
		str(mod.last_impulse))
	mod.charging = true
	mod._physics_process(mod.COOLDOWN)
	v.is_player_driving = false
	mod._tick()
	var before: int = mod.hops
	tap(mod)
	check("after you get out, the key does nothing", mod.hops == before)
	await cleanup()


func _real_physics() -> void:
	PhysicsServer3D.set_active(true)
	var mod := start_mod()
	mod.set_physics_process(true)
	var v := FlagCar.new()
	add(v)
	v.mass = 1000.0  # set in the tree, so the engine uses it
	v.gravity_scale = 0.0
	v.can_sleep = false
	v.rotation = Vector3(0.3, 0.7, 0.2)  # tilted
	var other := car(Vector3(50, 0, 0))
	other.gravity_scale = 0.0
	other.can_sleep = false
	for i in 2:
		await physics_frame
	check("the mass comes from the physics engine", approx(mod.mass_of(v), 1000.0), str(mod.mass_of(v)))
	mod._tick()
	press(mod)
	await physics_frame
	release(mod)
	for i in 3:
		await physics_frame
	var expect: float = mod.MAX_HOP_SPEED * 0.5
	check("in real physics, the car rises straight up at the hop speed", approx(v.linear_velocity.y, expect, 0.03)
		and Vector2(v.linear_velocity.x, v.linear_velocity.z).length() < 0.01, str(v.linear_velocity))
	check("other cars don't hop", other.linear_velocity.length() < 0.001, str(other.linear_velocity))
	check("it hopped once", mod.hops == 1)
	var after := v.linear_velocity
	for i in 10:
		await physics_frame
	check("nothing keeps pushing after the hop (it only slows)", v.linear_velocity.y <= after.y + 0.001,
		"%s -> %s" % [after, v.linear_velocity])
	await _real_hop_speed(mod, 50000.0, true, mod.MAX_HOP_SPEED * 0.5 * mod.MAX_MASS / 50000.0,
		"a very heavy car hops as if it weighed MAX_MASS (so only a little)")
	await _real_hop_speed(mod, 1000.0, false, mod.MAX_HOP_SPEED * 0.5,
		"a car whose mass property disagrees with the engine still hops at the hop speed, not flung")
	await cleanup()
	PhysicsServer3D.set_active(false)


## Hop a fresh flagged car of this mass in real physics and check its upward
## speed. in_tree: set the mass after it enters the tree (the engine uses it);
## otherwise before (the engine treats it as 1 kg, the property says `mass`).
func _real_hop_speed(mod: Node, mass: float, in_tree: bool, expect: float, name: String) -> void:
	for n in root.get_children():
		if n is FlagCar:
			n.free()
	var v := FlagCar.new()
	if not in_tree:
		v.mass = mass
	add(v)
	if in_tree:
		v.mass = mass
	v.gravity_scale = 0.0
	v.can_sleep = false
	await physics_frame
	mod._tick()
	mod.cooldown = 0.0
	press(mod)
	await physics_frame
	release(mod)
	for i in 3:
		await physics_frame
	check(name, mod._current == v and approx(v.linear_velocity.y, expect, 0.03), str(v.linear_velocity))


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
	check("stopping at a light keeps it (so you can hop in place)", mod._current == v)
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


func _disabled_and_exit() -> void:
	var mod := start_mod()
	var v := flag_car()
	mod._tick()
	press(mod)
	mod.enabled = false
	mod._apply_settings()
	release(mod)
	mod._physics_process(0.1)
	check("turned off in the card: a held key lets go without a hop", mod.hops == 0 and not mod._held)
	tap(mod)
	check("turned off: the key does nothing", mod.hops == 0)
	check("turned off: hop() refuses", not mod.hop())
	mod.enabled = true
	tap(mod)
	check("(setup) turned back on, it hops", mod.hops == 1)
	press(mod)
	var tree := mod.get_tree()
	root.remove_child(mod)  # the mod is turned off or removed
	check("leaving the tree: the key lets go and the tree watch stops",
		not mod._held and not mod._release and not tree.node_added.is_connected(mod._on_node_added))
	check("out of the tree it finds no car", mod.driven_vehicle() == null)
	var late := VehicleBody3D.new()
	add(late)
	check("out of the tree it doesn't track new cars", not mod._bodies.has(late.get_instance_id()))
	root.add_child(mod)
	check("added back, it watches again and sees cars", tree.node_added.is_connected(mod._on_node_added)
		and mod._bodies.has(late.get_instance_id()))
	mod._tick()
	check("added back, it finds your car again", mod._current == v)
	v.free()
	mod._tick()
	mod._physics_process(mod.COOLDOWN)
	tap(mod)
	check("the car being freed is handled", mod._current == null and mod.hops == 1)
	await cleanup()


func _settings() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, H, 50%, charging on", m0.enabled and m0.hop_key == "h"
		and m0.strength == 50 and m0.charging)
	write_settings("[hop]\nenabled=false\nkey=\"g\"\nstrength=80\ncharging=false\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.hop_key == "g" and m0.strength == 80 and not m0.charging)
	write_settings("[hop]\nkey=\"space\"\nstrength=900\n")
	m0._load_settings()
	check("an unknown key (even Space) falls back to H and strength is capped at 100",
		m0.hop_key == "h" and m0.strength == 100)
	write_settings("[hop]\nstrength=-5\n")
	m0._load_settings()
	check("strength never goes below 10%", m0.strength == 10)
	m0.enabled = true
	m0.hop_key = "k"
	m0.strength = 35
	m0.charging = true
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("hop", "key") == "k"
		and cfg.get_value("hop", "strength") == 35 and cfg.get_value("hop", "enabled") == true
		and cfg.get_value("hop", "charging") == true)
	m0.free()
	var mod := start_mod()
	check("the live mod uses the saved settings", mod.hop_key == "k" and mod.strength == 35)
	write_settings("[hop]\nenabled=false\nkey=\"h\"\nstrength=35\ncharging=true\n")
	for i in mod.SETTINGS_EVERY:
		mod._tick()
	check("settings saved elsewhere apply within a second", not mod.enabled and mod.hop_key == "h")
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
	check("card: an on/off box, a key list, a strength slider and a charge box",
		checks.size() == 2 and picks.size() == 1 and sliders.size() == 1,
		"checks=%d picks=%d sliders=%d" % [checks.size(), picks.size(), sliders.size()])
	check("the card says everyone in co-op needs it",
		box.find_children("*", "Label", true, false).any(func(l): return "co-op" in l.text))
	if checks.size() != 2 or picks.size() != 1 or sliders.size() != 1:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var charge: CheckBox = checks[1]
	var pick: OptionButton = picks[0]
	var slider: HSlider = sliders[0]
	var names := []
	for i in pick.item_count:
		names.append(pick.get_item_text(i))
	check("the key list is short and starts with H, selected",
		names == ["H", "J", "K", "G", "Caps Lock"] and pick.selected == 0, str(names))
	check("the slider shows 50% between 10 and 100", slider.value == 50 and slider.min_value == 10
		and slider.max_value == 100 and on.button_pressed and charge.button_pressed)
	pick.select(3)
	pick.item_selected.emit(3)
	check("picking G makes G the hop key at once", mod.hop_key == "g" and mod.is_hop_key(key(KEY_G, true))
		and not mod.is_hop_key(key(KEY_H, true)))
	slider.value = 90
	var expect: float = mod.mass_of(v) * mod.MAX_HOP_SPEED * 0.9
	check("moving the slider changes the hop at once", approx(mod.hop_impulse(v).y, expect), str(mod.hop_impulse(v)))
	check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "90%"))
	charge.button_pressed = false
	check("unticking the charge box turns charging off at once", not mod.charging and mod.charge_for(5.0) == 0.0)
	press(mod, KEY_G)
	on.button_pressed = false
	release(mod, KEY_G)
	mod._physics_process(0.1)
	check("turning it off stops hops at once", mod.hops == 0 and not mod._held)
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("hop", "key") == "g"
		and cfg.get_value("hop", "strength") == 90 and cfg.get_value("hop", "enabled") == false
		and cfg.get_value("hop", "charging") == false)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var pick2: OptionButton = box2.find_children("*", "OptionButton", true, false)[0]
	var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
	var checks2 := box2.find_children("*", "CheckBox", true, false)
	check("a new card shows the saved settings", pick2.selected == 3 and slider2.value == 90
		and not checks2[0].button_pressed and not checks2[1].button_pressed)
	mod2.free()
	await cleanup()
	write_settings("")
