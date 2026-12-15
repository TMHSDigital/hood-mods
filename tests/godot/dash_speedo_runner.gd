extends SceneTree
# Headless tests for dash_speedo/main.gd with a fake `hood` API. Builds small
# fake vehicles (VehicleBody3D, grouped RigidBody3D, bodies that name their
# driver) and a Camera3D, then calls the mod's update (_tick) directly.
# Run by tests/test_dash_speedo.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.
# Physics is switched off so the velocities set here stay as they are.

const SETTINGS := "user://mod_settings/dash_speedo.cfg"
const STEP := 1.5  # metres a 15 m/s (54 km/h) vehicle moves per 0.1 s update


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


# A vehicle that names its driver, like many games' car scripts do.
class DriverCar extends VehicleBody3D:
	var driver = null


# A vehicle with a "the player is driving" flag.
class FlagCar extends RigidBody3D:
	var is_player_driving := false


# A vehicle without linear_velocity: its speed comes from how far it moved.
class Kart extends Node3D:
	pass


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
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "dash_speedo"})
	mod.get_node("SpeedoTick").stop()  # the runner calls _tick itself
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
	add(v)
	v.global_position = at
	v.linear_velocity = velocity
	return v


func camera(at := Vector3.ZERO, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.global_position = at
	c.current = true
	return c


func shown(mod: Node) -> bool:
	return mod.get_node("DashSpeedoHUD").visible


func text(mod: Node) -> String:
	return mod.get_node("DashSpeedoHUD/Panel/Speed").text


func panel(mod: Node) -> Control:
	return mod.get_node("DashSpeedoHUD/Panel")


func ticks(mod: Node, n: int) -> void:
	for i in n:
		mod._tick()


# Drives a vehicle (and anything riding along) by one update step, then updates.
func drive(mod: Node, v: Node3D, step: Vector3, riders: Array = []) -> void:
	v.global_position += step
	for r in riders:
		r.global_position += step
	mod._tick()


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	await process_frame


func _run() -> void:
	await process_frame
	write_settings("")
	await _no_vehicle()
	await _no_camera()
	await _camera_in_car()
	await _follow_camera()
	await _not_driving()
	await _explicit_driver()
	await _position_speed()
	await _settings()
	await _corners()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _no_vehicle() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	camera(Vector3(0, 2, 0))
	ticks(mod, 3)
	check("no vehicle: the HUD is hidden", not shown(mod))
	check("the HUD is a CanvasLayer with a Label, built in code",
		mod.get_node_or_null("DashSpeedoHUD") is CanvasLayer and mod.get_node_or_null("DashSpeedoHUD/Panel/Speed") is Label)
	var t = mod.get_node_or_null("SpeedoTick")
	check("updates run ten times a second on a Timer", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("start is logged", hood.logs.has("Dash Speedo ready"), str(hood.logs))
	await cleanup()


func _no_camera() -> void:
	var mod := start_mod()
	car(Vector3.ZERO, Vector3(15, 0, 0))
	car(Vector3(5, 0, 0), Vector3(0, 0, 15), "vehicles")
	ticks(mod, 4)
	check("no camera: hidden, and nothing goes wrong", not shown(mod))
	# Driving with the camera in the car, then the camera disappears.
	var v := car(Vector3(20, 0, 0), Vector3(10, 0, 0))
	var c := camera(Vector3(20, 2, -5), v)
	ticks(mod, 1)
	check("(setup) shown while the camera is in the car", shown(mod))
	c.free()
	ticks(mod, 2)
	check("the camera going away hides the HUD", not shown(mod))
	v.free()
	ticks(mod, 2)
	check("the vehicle being freed is handled", not shown(mod))
	var loose: Node = mod_script.new()  # never added to the tree
	loose._tick()
	check("an update outside the tree does nothing", loose.driven_vehicle() == null)
	loose.free()
	await cleanup()


func _camera_in_car() -> void:
	write_settings("")
	var mod := start_mod()
	var v := car(Vector3.ZERO, Vector3(10, 0, 0))
	camera(Vector3(0, 2, -5), v)
	ticks(mod, 1)
	check("camera mounted in a VehicleBody3D: shown at once", shown(mod))
	check("10 m/s shows as 36 km/h", text(mod) == "36 km/h", text(mod))
	v.linear_velocity = Vector3(0, 0, -25)
	ticks(mod, 1)
	check("the speed follows the vehicle (25 m/s = 90 km/h)", text(mod) == "90 km/h", text(mod))
	write_settings("[speedo]\nshow=true\nunits=\"mph\"\ncorner=\"bottom_right\"\n")
	ticks(mod, 10)  # the running mod re-reads its settings once a second
	check("in mph: 25 m/s shows as 56 mph", text(mod) == "56 mph", text(mod))
	v.linear_velocity = Vector3(10, 0, 0)
	ticks(mod, 1)
	check("10 m/s shows as 22 mph", text(mod) == "22 mph", text(mod))
	write_settings("")
	await cleanup()


func _follow_camera() -> void:
	write_settings("")
	var mod := start_mod()
	var player := Node3D.new()
	player.add_to_group("player")
	var v := car(Vector3.ZERO, Vector3(0, 0, 15), "cars")
	add(player, v)  # the player rides in the car
	var c := camera(Vector3(0, 3, -6))
	var step := Vector3(0, 0, STEP)
	drive(mod, v, step, [c])
	check("player riding inside a grouped vehicle: shown at once", shown(mod) and text(mod) == "54 km/h", text(mod))
	await cleanup()
	# The same, but the game doesn't put the player in the car's tree: the camera
	# following is what counts.
	mod = start_mod()
	v = car(Vector3.ZERO, Vector3(0, 0, 15), "vehicle")
	c = camera(Vector3(0, 3, -6))
	drive(mod, v, step, [c])
	check("a chase camera isn't trusted on the first update", not shown(mod))
	drive(mod, v, step, [c])
	check("not shown before the vehicle has been followed for two updates", not shown(mod))
	drive(mod, v, step, [c])
	check("a chase camera following a moving vehicle: shown", shown(mod) and text(mod) == "54 km/h", text(mod))
	v.linear_velocity = Vector3.ZERO
	ticks(mod, 5)
	check("stopped at a light: still shown, at 0 km/h", shown(mod) and text(mod) == "0 km/h", text(mod))
	c.global_position = v.global_position + Vector3(6, 3, 0)  # orbit the camera around the car
	ticks(mod, 1)
	check("orbiting the camera keeps it shown", shown(mod))
	# Getting out: the camera goes back to the player, a few metres away.
	c.global_position = v.global_position + Vector3(8, 1.6, 6)
	ticks(mod, 1)
	check("leaving the vehicle hides the HUD", not shown(mod))
	ticks(mod, 10)
	check("standing next to the parked car keeps it hidden", not shown(mod))
	await cleanup()


func _not_driving() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera(Vector3(0, 1.6, 0))
	car(Vector3(3, 0, 0))  # parked right next to you
	ticks(mod, 10)
	check("on foot next to a parked car: hidden", not shown(mod))
	var passing := car(Vector3(-12, 0, 5), Vector3(15, 0, 0), "car")
	for i in 16:  # drives past you, from x=-12 to x=12
		drive(mod, passing, Vector3(STEP, 0, 0))
		if shown(mod):
			break
	check("a car driving past while you stand still: hidden", not shown(mod), "shown at x=%.1f" % passing.global_position.x)
	# A visible player standing well away from the vehicle the camera follows.
	var player := Node3D.new()
	player.add_to_group("local_player")
	add(player)
	player.global_position = Vector3(0, 0, -30)
	var v := car(Vector3(0, 0, 20), Vector3(0, 0, 15), "vehicles")
	c.global_position = Vector3(0, 3, 14)
	for i in 5:
		drive(mod, v, Vector3(0, 0, STEP), [c])
	check("the camera follows a car but you are standing far away: hidden", not shown(mod))
	player.visible = false  # games often hide the player while driving
	for i in 3:
		drive(mod, v, Vector3(0, 0, STEP), [c])
	check("a hidden player doesn't block the camera rule", shown(mod))
	await cleanup()


func _explicit_driver() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var player := Node3D.new()
	add(player)
	hood.player_ready.emit(player)
	var mine := DriverCar.new()
	add(mine)
	mine.global_position = Vector3(50, 0, 0)  # far from the camera
	mine.linear_velocity = Vector3(20, 0, 0)
	var npc := DriverCar.new()
	add(npc)
	npc.linear_velocity = Vector3(0, 0, 5)
	npc.driver = Node3D.new()  # someone else drives this one
	add(npc.driver)
	var c := camera(Vector3(0, 2, -4), npc)  # the camera is even inside it
	ticks(mod, 2)
	check("a vehicle whose driver is someone else is never yours", not shown(mod))
	mine.driver = player
	ticks(mod, 1)
	check("the vehicle naming you as driver is shown (72 km/h)", shown(mod) and text(mod) == "72 km/h", text(mod))
	mine.driver = null
	ticks(mod, 1)
	check("its driver set back to nobody hides the HUD", not shown(mod))
	c.free()
	var flagged := FlagCar.new()
	flagged.add_to_group("vehicles")
	add(flagged)
	flagged.linear_velocity = Vector3(0, 0, 30)
	ticks(mod, 1)
	check("is_player_driving false: hidden", not shown(mod))
	flagged.is_player_driving = true
	ticks(mod, 1)
	check("is_player_driving true: shown even with no camera", shown(mod) and text(mod) == "108 km/h", text(mod))
	await cleanup()


func _position_speed() -> void:
	write_settings("")
	var mod := start_mod()
	var kart := Kart.new()
	kart.add_to_group("vehicle")
	add(kart)
	var c := camera(Vector3(0, 2, -4), kart)
	ticks(mod, 1)
	drive(mod, kart, Vector3(2, 0, 0))  # 2 m in 0.1 s = 20 m/s
	check("no velocity property: speed from distance moved (72 km/h)", shown(mod) and text(mod) == "72 km/h", text(mod))
	await cleanup()


func _settings() -> void:
	write_settings("")
	var mod := start_mod()
	check("defaults: shown, km/h, bottom right",
		mod.show_hud and mod.units == "kmh" and mod.corner == "bottom_right")
	mod.show_hud = false
	mod.units = "mph"
	mod.corner = "top_left"
	mod._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved to user://mod_settings/dash_speedo.cfg", cfg.load(SETTINGS) == OK
		and cfg.get_value("speedo", "show") == false and cfg.get_value("speedo", "units") == "mph"
		and cfg.get_value("speedo", "corner") == "top_left")
	await cleanup()
	mod = start_mod()
	check("a new instance loads them", not mod.show_hud and mod.units == "mph" and mod.corner == "top_left")
	var v := car(Vector3.ZERO, Vector3(10, 0, 0))
	camera(Vector3(0, 2, -5), v)
	ticks(mod, 2)
	check("show off: hidden even while driving", not shown(mod))
	write_settings("[speedo]\nshow=true\nunits=\"furlongs\"\ncorner=\"middle\"\n")
	mod._load_settings()
	check("unknown units and corners fall back to the defaults", mod.units == "kmh" and mod.corner == "bottom_right",
		"%s %s" % [mod.units, mod.corner])
	write_settings("not a config file [[[")
	var fresh: Node = start_mod()
	check("an unreadable settings file keeps the defaults", fresh.show_hud and fresh.units == "kmh")
	write_settings("")
	await cleanup()


func _corners() -> void:
	var want := {
		"top_left": [0.0, 0.0, Control.GROW_DIRECTION_END, Control.GROW_DIRECTION_END],
		"top_right": [1.0, 0.0, Control.GROW_DIRECTION_BEGIN, Control.GROW_DIRECTION_END],
		"bottom_left": [0.0, 1.0, Control.GROW_DIRECTION_END, Control.GROW_DIRECTION_BEGIN],
		"bottom_right": [1.0, 1.0, Control.GROW_DIRECTION_BEGIN, Control.GROW_DIRECTION_BEGIN],
	}
	for name in want:
		write_settings("[speedo]\nshow=true\nunits=\"kmh\"\ncorner=\"%s\"\n" % name)
		var mod := start_mod()
		var p := panel(mod)
		var w: Array = want[name]
		var margin_ok := absf(absf(p.offset_left if w[0] == 0.0 else p.offset_right) - 24) < 0.5 \
			and absf(absf(p.offset_top if w[1] == 0.0 else p.offset_bottom) - 24) < 0.5
		check("corner %s: anchored there, 24 px in" % name,
			p.anchor_left == w[0] and p.anchor_right == w[0] and p.anchor_top == w[1] and p.anchor_bottom == w[1]
			and p.grow_horizontal == w[2] and p.grow_vertical == w[3] and margin_ok,
			"anchors %s,%s offsets %s,%s,%s,%s" % [p.anchor_left, p.anchor_top, p.offset_left, p.offset_top, p.offset_right, p.offset_bottom])
		await cleanup()
	write_settings("")


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	check("card has a show toggle (on) and two pickers (km/h, bottom right)",
		toggles.size() == 1 and toggles[0].button_pressed and picks.size() == 2
		and picks[0].item_count == 2 and picks[0].get_item_text(picks[0].selected) == "km/h"
		and picks[1].item_count == 4 and picks[1].get_item_text(picks[1].selected) == "Bottom right",
		"toggles=%d picks=%d" % [toggles.size(), picks.size()])
	if toggles.size() != 1 or picks.size() != 2:
		await cleanup()
		return
	var v := car(Vector3.ZERO, Vector3(10, 0, 0))
	camera(Vector3(0, 2, -5), v)
	ticks(mod, 1)
	picks[0].select(1)
	picks[0].item_selected.emit(1)
	check("picking mph changes the HUD right away", text(mod) == "22 mph", text(mod))
	picks[1].select(0)
	picks[1].item_selected.emit(0)
	check("picking a corner moves the HUD right away", panel(mod).anchor_left == 0.0 and panel(mod).anchor_top == 0.0)
	toggles[0].button_pressed = false
	check("turning it off hides the HUD right away", not shown(mod))
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("speedo", "show") == false
		and cfg.get_value("speedo", "units") == "mph" and cfg.get_value("speedo", "corner") == "top_left")
	# A card shown by another instance: the running mod picks the change up from the file.
	var other: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	other._mod_settings(box2, Hood.new())
	var t2 := box2.find_children("*", "CheckBox", true, false)
	var p2 := box2.find_children("*", "OptionButton", true, false)
	check("a new card shows the saved choices", not t2[0].button_pressed
		and p2[0].get_item_text(p2[0].selected) == "mph" and p2[1].get_item_text(p2[1].selected) == "Top left")
	t2[0].button_pressed = true
	p2[1].select(3)
	p2[1].item_selected.emit(3)
	ticks(mod, 10)
	check("the running HUD follows changes made on another card", shown(mod)
		and panel(mod).anchor_left == 1.0 and panel(mod).anchor_top == 1.0)
	other.free()
	write_settings("")
	await cleanup()
