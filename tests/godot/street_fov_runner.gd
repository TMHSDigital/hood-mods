extends SceneTree
# Headless tests for street_fov/main.gd with a fake `hood` API. Builds Camera3Ds
# with known fields of view and small fake vehicles, then calls the mod's
# driving update (_tick) and its per-frame update (apply_fov) directly.
# Run by tests/test_street_fov.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.
# Physics is switched off so the velocities set here stay as they are.

const SETTINGS := "user://mod_settings/street_fov.cfg"
const FRAME := 1.0 / 60.0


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
class FlagCar extends VehicleBody3D:
	var is_player_driving := false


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
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_fov"})
	mod.get_node("FovTick").stop()  # the runner calls _tick itself
	mod.set_process(false)          # and apply_fov
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


func camera(fov := 70.0, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.fov = fov
	c.current = true
	return c


func flag_car(driving := true, velocity := Vector3.ZERO) -> FlagCar:
	var v := FlagCar.new()
	v.is_player_driving = driving
	add(v)
	v.global_position = Vector3(0, 0, -5)
	v.linear_velocity = velocity
	return v


func frames(mod: Node, n: int, dt := FRAME) -> void:
	for i in n:
		mod.apply_fov(dt)


func ticks(mod: Node, n: int) -> void:
	for i in n:
		mod._tick()


func near(a: float, b: float, eps := 0.01) -> bool:
	return absf(a - b) <= eps


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	await process_frame


func _run() -> void:
	await process_frame
	write_settings("")
	await _structure()
	await _static()
	await _on_foot()
	await _restore()
	await _cameras()
	await _driving()
	await _kick()
	await _settings()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _structure() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var t = mod.get_node_or_null("FovTick")
	check("driving is worked out ten times a second on a Timer", t is Timer and is_equal_approx(t.wait_time, 0.1))
	check("start is logged", hood.logs.has("Street FOV ready"), str(hood.logs))
	check("defaults: on, 75 on foot, 80 in a car, speed kick on at 50%",
		mod.enabled and mod.foot_fov == 75 and mod.car_fov == 80 and mod.speed_kick and mod.kick_strength == 50)
	frames(mod, 3)
	check("no camera: nothing happens and nothing goes wrong", mod.active_camera() == null)
	var loose: Node = mod_script.new()  # never added to the tree
	loose.apply_fov(FRAME)
	loose._tick()
	check("updates outside the tree do nothing", loose.active_camera() == null and not loose.is_driving())
	loose.free()
	await cleanup()


func _static() -> void:
	write_settings("")
	var mod := start_mod()
	var kmh := 1.0 / 3.6
	check("no kick when standing still or below 20 km/h",
		mod.kick_degrees(0.0, 100) == 0.0 and mod.kick_degrees(19.0 * kmh, 100) == 0.0)
	check("half the kick halfway (90 km/h), the whole 15 degrees from 160 km/h at 100%",
		near(mod.kick_degrees(90.0 * kmh, 100), 7.5) and near(mod.kick_degrees(160.0 * kmh, 100), 15.0)
		and near(mod.kick_degrees(300.0 * kmh, 100), 15.0),
		"%s %s" % [mod.kick_degrees(90.0 * kmh, 100), mod.kick_degrees(300.0 * kmh, 100)])
	check("strength scales the kick, 0% is none",
		near(mod.kick_degrees(200.0 * kmh, 50), 7.5) and mod.kick_degrees(200.0 * kmh, 0) == 0.0)
	check("smooth eases towards the target without overshooting",
		mod.smooth(0.0, 10.0, 0.0) == 0.0 and mod.smooth(0.0, 10.0, FRAME) > 0.0
		and mod.smooth(0.0, 10.0, FRAME) < 1.0 and near(mod.smooth(0.0, 10.0, 10.0), 10.0)
		and mod.smooth(0.0, 10.0, 10.0) <= 10.0)
	check("smooth is frame-rate independent (two half steps make one step)",
		near(mod.smooth(mod.smooth(0.0, 10.0, 0.05), 10.0, 0.05), mod.smooth(0.0, 10.0, 0.1), 0.0001))
	check("fov_for picks foot or car and adds the kick",
		mod.fov_for(false, 60, 90, 0.0) == 60.0 and mod.fov_for(true, 60, 90, 5.0) == 95.0)
	await cleanup()


func _on_foot() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera(70.0)
	frames(mod, 1)
	check("on foot: the camera gets the on-foot fov", c.fov == 75.0, str(c.fov))
	check("the game's own fov is kept on the camera", c.get_meta("street_fov_game", -1.0) == 70.0)
	c.fov = 64.0  # the game resets it
	frames(mod, 1)
	check("a reset by the game is undone the next frame", c.fov == 75.0, str(c.fov))
	check("and the game's new value is remembered", c.get_meta("street_fov_game", -1.0) == 64.0)
	frames(mod, 10)
	check("steady on foot: stays at the on-foot fov", c.fov == 75.0)
	await cleanup()


func _restore() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera(72.3)
	var game := c.fov  # as Godot stores it
	frames(mod, 5)
	mod.enabled = false
	mod._apply_settings()
	check("off puts the game's fov back exactly", c.fov == game, "%s vs %s" % [c.fov, game])
	check("and leaves no meta on the camera", not c.has_meta("street_fov_game") and not c.has_meta("street_fov_set"))
	frames(mod, 5)
	check("while off it is left alone", c.fov == game)
	c.fov = 90.0
	frames(mod, 1)
	check("while off the game can change it freely", c.fov == 90.0)
	mod.enabled = true
	frames(mod, 1)
	c.fov = 55.0  # the game changes it between our frames
	mod.restore(c)
	check("restoring never undoes a change the game made since", c.fov == 55.0, str(c.fov))
	frames(mod, 1)
	check("(setup) applied again", c.fov == 75.0)
	mod.get_parent().remove_child(mod)
	check("the mod leaving the tree puts the game's fov back", c.fov == 55.0, str(c.fov))
	root.add_child(mod)
	frames(mod, 1)
	check("coming back applies it again", c.fov == 75.0, str(c.fov))
	await cleanup()


func _cameras() -> void:
	write_settings("")
	var mod := start_mod()
	var a := camera(60.0)
	frames(mod, 1)
	var b := camera(68.0)  # the game switches cameras
	frames(mod, 1)
	check("switching cameras gives the old one its own fov back", a.fov == 60.0 and not a.has_meta("street_fov_game"),
		str(a.fov))
	check("and sets the new one", b.fov == 75.0, str(b.fov))
	b.free()
	frames(mod, 2)
	check("a freed camera is let go without trouble", mod.active_camera() == null or mod.active_camera() == a)
	await cleanup()


func _driving() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	mod.speed_kick = false
	var c := camera(70.0)
	var parked := flag_car(false)
	ticks(mod, 2)
	frames(mod, 1)
	check("a car that says someone else drives it: still on foot", not mod.is_driving() and c.fov == 75.0)
	parked.is_player_driving = true
	ticks(mod, 1)
	frames(mod, 1)
	check("a car that says you drive it: the in-a-car fov", mod.is_driving() and c.fov == 80.0, str(c.fov))
	parked.is_player_driving = false
	ticks(mod, 1)
	frames(mod, 1)
	check("getting out: back to the on-foot fov", not mod.is_driving() and c.fov == 75.0, str(c.fov))
	parked.free()
	# A car naming its driver: only the local player counts.
	var me := Node3D.new()
	add(me)
	hood.player_ready.emit(me)
	var named := DriverCar.new()
	add(named)
	named.driver = Node3D.new()
	add(named.driver)
	ticks(mod, 1)
	check("a car driven by someone else is not yours", not mod.is_driving())
	named.driver = me
	ticks(mod, 1)
	check("a car whose driver is the local player is yours", mod.is_driving())
	named.free()
	ticks(mod, 1)
	check("the car going away ends driving", not mod.is_driving())
	# A camera mounted inside a car (no flags at all).
	var body := VehicleBody3D.new()
	add(body)
	var seat_cam := camera(70.0, body)
	ticks(mod, 1)
	frames(mod, 1)
	check("a camera inside a car's node tree means driving", mod.is_driving() and seat_cam.fov == 80.0, str(seat_cam.fov))
	check("(the earlier camera got its own fov back)", c.fov == 70.0, str(c.fov))
	await cleanup()


func _kick() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera(70.0)
	var car := flag_car(true, Vector3(0, 0, -160.0 / 3.6))  # 160 km/h
	ticks(mod, 1)
	frames(mod, 1)
	check("the kick starts small, not in one jump", c.fov > 80.0 and c.fov < 81.0, str(c.fov))
	frames(mod, 600)
	check("and settles at 80 + 7.5 at 160 km/h and 50%", near(c.fov, 87.5), str(c.fov))
	car.linear_velocity = Vector3(0, 0, -90.0 / 3.6)
	ticks(mod, 1)
	frames(mod, 600)
	check("slower: a smaller kick (90 km/h: 80 + 3.75)", near(c.fov, 83.75), str(c.fov))
	mod.kick_strength = 100
	frames(mod, 600)
	check("strength 100%: twice that", near(c.fov, 87.5), str(c.fov))
	mod.speed_kick = false
	frames(mod, 1)
	check("kick off: it eases away rather than snapping", c.fov > 80.0 and c.fov < 87.5, str(c.fov))
	frames(mod, 600)
	check("and ends at the plain in-a-car fov", c.fov == 80.0, str(c.fov))
	mod.speed_kick = true
	frames(mod, 600)
	car.is_player_driving = false
	ticks(mod, 1)
	frames(mod, 1)
	check("on foot there is no kick base: the on-foot fov plus what is left easing out",
		c.fov > 75.0 and c.fov < 75.0 + 7.5, str(c.fov))
	frames(mod, 600)
	check("which ends at the on-foot fov", c.fov == 75.0, str(c.fov))
	await cleanup()


func _settings() -> void:
	write_settings("")
	var mod := start_mod()
	mod.enabled = false
	mod.foot_fov = 60
	mod.car_fov = 105
	mod.speed_kick = false
	mod.kick_strength = 20
	mod._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved to user://mod_settings/street_fov.cfg", cfg.load(SETTINGS) == OK
		and cfg.get_value("fov", "enabled") == false and cfg.get_value("fov", "foot") == 60
		and cfg.get_value("fov", "car") == 105 and cfg.get_value("fov", "speed_kick") == false
		and cfg.get_value("fov", "strength") == 20)
	await cleanup()
	mod = start_mod()
	check("a new instance loads them", not mod.enabled and mod.foot_fov == 60 and mod.car_fov == 105
		and not mod.speed_kick and mod.kick_strength == 20)
	var c := camera(70.0)
	frames(mod, 2)
	check("off: the camera is left alone", c.fov == 70.0)
	write_settings("[fov]\nenabled=true\nfoot=200\ncar=10\nspeed_kick=true\nstrength=500\n")
	ticks(mod, 10)  # the running mod re-reads its settings once a second
	check("the running mod picks up a changed file, right away", mod.enabled and c.fov == 110.0, str(c.fov))
	check("out-of-range values are clamped (50 to 110, 0 to 100%)",
		mod.foot_fov == 110 and mod.car_fov == 50 and mod.kick_strength == 100)
	write_settings("not a config file [[[")
	var fresh: Node = start_mod()
	check("an unreadable settings file keeps the defaults", fresh.enabled and fresh.foot_fov == 75
		and fresh.car_fov == 80 and fresh.speed_kick and fresh.kick_strength == 50)
	write_settings("")
	await cleanup()


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera(70.0)
	frames(mod, 1)
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	var buttons := box.find_children("Reset", "Button", true, false)
	check("card has on/off and speed kick toggles, three sliders and a Reset button",
		toggles.size() == 2 and sliders.size() == 3 and buttons.size() == 1,
		"toggles=%d sliders=%d buttons=%d" % [toggles.size(), sliders.size(), buttons.size()])
	if toggles.size() != 2 or sliders.size() != 3 or buttons.size() != 1:
		await cleanup()
		return
	var foot: HSlider = sliders[0]
	var car: HSlider = sliders[1]
	var strength: HSlider = sliders[2]
	check("the FOV sliders run from 50 to 110 and show the current values",
		foot.min_value == 50 and foot.max_value == 110 and car.min_value == 50 and car.max_value == 110
		and foot.value == 75 and car.value == 80 and strength.min_value == 0 and strength.max_value == 100
		and strength.value == 50 and toggles[0].button_pressed and toggles[1].button_pressed)
	var shown: Label = foot.get_parent().get_node("Value")
	foot.value = 95
	check("moving the on-foot slider changes the view right away", c.fov == 95.0, str(c.fov))
	check("and its number", shown.text == "95°", shown.text)
	car.value = 100
	strength.value = 30
	toggles[1].button_pressed = false
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("fov", "foot") == 95
		and cfg.get_value("fov", "car") == 100 and cfg.get_value("fov", "strength") == 30
		and cfg.get_value("fov", "speed_kick") == false)
	toggles[0].button_pressed = false
	check("turning it off puts the game's fov back right away", c.fov == 70.0, str(c.fov))
	buttons[0].pressed.emit()
	check("Reset brings back the defaults", mod.enabled and mod.foot_fov == 75 and mod.car_fov == 80
		and mod.speed_kick and mod.kick_strength == 50)
	check("and moves the controls", toggles[0].button_pressed and toggles[1].button_pressed
		and foot.value == 75 and car.value == 80 and strength.value == 50 and shown.text == "75°")
	check("and applies right away", c.fov == 75.0, str(c.fov))
	cfg = ConfigFile.new()
	check("and saves them", cfg.load(SETTINGS) == OK and cfg.get_value("fov", "enabled") == true
		and cfg.get_value("fov", "foot") == 75 and cfg.get_value("fov", "car") == 80
		and cfg.get_value("fov", "speed_kick") == true and cfg.get_value("fov", "strength") == 50)
	# A card shown by another instance: the running mod picks the change up from the file.
	var other: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	other._mod_settings(box2, Hood.new())
	var s2 := box2.find_children("*", "HSlider", true, false)
	check("a new card shows the saved choices", s2[0].value == 75 and s2[1].value == 80)
	s2[0].value = 58
	check("a card of another instance changes nothing by itself", c.fov == 75.0)
	ticks(mod, 10)
	frames(mod, 1)
	check("the running mod follows changes made on another card", c.fov == 58.0, str(c.fov))
	other.free()
	write_settings("")
	await cleanup()
