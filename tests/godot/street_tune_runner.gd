extends SceneTree
# Headless tests for street_tune/main.gd with a fake `hood` API. Builds small
# fake cars (a VehicleBody3D with four wheels, a grouped RigidBody3D) and a fake
# car script that sets the engine force every physics frame; the settings file
# is real. Run by tests/test_street_tune.py, which copies this file and main.gd
# into a temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.
# Physics is switched off so bodies stay put; _physics_process still runs.

const SETTINGS := "user://mod_settings/street_tune.cfg"
const META := "street_tune_original"
const DRIVE_META := "street_tune_drive"
# The game's values for a fake car: unusual, so a restore that only resets to
# Godot's defaults would be caught.
const MASS := 1234.5
const ENGINE := 80.0
const BRAKE := 3.0
const WHEEL := {
	"wheel_friction_slip": 7.25,
	"suspension_stiffness": 33.0,
	"suspension_max_force": 5500.0,
	"damping_compression": 0.7,
	"damping_relaxation": 0.95,
	"wheel_roll_influence": 0.15,
}


class UI:
	var toasts := []
	func toast(text, kind):
		toasts.append([text, kind])


class Hood:
	var ui := UI.new()
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


# A car script that sets the engine force and brake every physics frame from
# its "controls", as most car scripts do.
class Driver extends Node:
	var car: VehicleBody3D
	var throttle := 100.0
	var braking := 0.0
	func _physics_process(_delta: float) -> void:
		car.engine_force = throttle
		car.brake = braking


var failures := 0
var mod_script: Script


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


func settings(preset: String, intensity: int) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var f := FileAccess.open(SETTINGS, FileAccess.WRITE)
	f.store_string("[tune]\npreset=\"%s\"\nintensity=%d\n" % [preset, intensity])
	f.close()


func make_car() -> VehicleBody3D:
	var car := VehicleBody3D.new()
	car.mass = MASS
	for i in 4:
		var w := VehicleWheel3D.new()
		w.name = "Wheel%d" % i
		w.use_as_steering = i < 2  # front wheels steer
		w.use_as_traction = true
		for k in WHEEL:
			w.set(k, WHEEL[k])
		car.add_child(w)
	car.engine_force = ENGINE
	car.brake = BRAKE
	return car


func wheels(car: Node) -> Array:
	return car.find_children("*", "VehicleWheel3D", true, false)


func f(preset: String, what: String, pct := 100) -> float:
	return mod_script.factor(preset, what, pct)


func approx(a: float, b: float) -> bool:
	return absf(a - b) <= 0.001 * maxf(1.0, absf(b))


## Every value of the car is the game's value times the preset's multiplier.
func tuned_as(car: VehicleBody3D, preset: String, pct := 100) -> bool:
	if not approx(car.mass, MASS * f(preset, "mass", pct)):
		return false
	if not approx(car.engine_force, ENGINE * f(preset, "engine", pct)) or not approx(car.brake, BRAKE * f(preset, "brake", pct)):
		return false
	for w in wheels(car):
		var grip := "grip" if w.use_as_steering else "grip_rear"
		if not approx(w.wheel_friction_slip, WHEEL.wheel_friction_slip * f(preset, grip, pct)) \
				or not approx(w.suspension_stiffness, WHEEL.suspension_stiffness * f(preset, "stiffness", pct)) \
				or not approx(w.suspension_max_force, WHEEL.suspension_max_force * f(preset, "max_force", pct)) \
				or not approx(w.damping_compression, WHEEL.damping_compression * f(preset, "damping", pct)) \
				or not approx(w.damping_relaxation, WHEEL.damping_relaxation * f(preset, "damping", pct)) \
				or not approx(w.wheel_roll_influence, WHEEL.wheel_roll_influence * f(preset, "roll", pct)):
			return false
	return true


## The game's values exactly, with no meta left behind.
func stock(car: VehicleBody3D) -> bool:
	if car.mass != float(MASS) or car.engine_force != ENGINE or car.brake != BRAKE:
		return false
	if car.has_meta(META) or car.has_meta(DRIVE_META):
		return false
	for w in wheels(car):
		if w.has_meta(META):
			return false
		for k in WHEEL:
			if w.get(k) != make_wheel_value(k):
				return false
	return true


## The value a wheel property holds after being set to WHEEL[k] (float32).
func make_wheel_value(k: String) -> float:
	var w := VehicleWheel3D.new()
	w.set(k, WHEEL[k])
	var v: float = w.get(k)
	w.free()
	return v


func describe(car: VehicleBody3D) -> String:
	var w: VehicleWheel3D = wheels(car)[0]
	var r: VehicleWheel3D = wheels(car)[3]
	return "mass=%s engine=%s brake=%s front grip=%s rear grip=%s stiff=%s" % [car.mass, car.engine_force,
		car.brake, w.wheel_friction_slip, r.wheel_friction_slip, w.suspension_stiffness]


func start_mod(hood := Hood.new()) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "street_tune"})
	return mod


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
	_factors()
	await _each_preset_live()
	await _intensity_live()
	await _restore_stock_and_exit()
	await _later_vehicles()
	await _driving_script()
	await _no_double_tuning()
	await _settings_load_save()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _preset_table() -> void:
	var p: Dictionary = mod_script.PRESETS
	check("the five presets are offered in order", p.keys() == ["stock", "grip", "drift", "heavy", "street_racer"], str(p.keys()))
	check("Stock changes nothing", p.stock.keys() == ["name"], str(p.stock))
	check("Grip grips harder and leans less", p.grip.grip > 1.3 and p.grip.roll < 1.0)
	check("Drift loosens the rear more than the front and adds power",
		p.drift.grip_rear < p.drift.grip and p.drift.grip < 1.0 and p.drift.engine > 1.0)
	check("Heavy is heavier, with springs and engine to carry it",
		p.heavy.mass > 1.3 and p.heavy.max_force >= p.heavy.mass and p.heavy.engine > 1.0 and p.heavy.stiffness > 1.0)
	check("Street Racer is lighter, more powerful and sharper",
		p.street_racer.mass < 1.0 and p.street_racer.engine > 1.3 and p.street_racer.brake > 1.0 and p.street_racer.grip > 1.0)
	var keys := []
	for id in p:
		for k in p[id]:
			if k != "name" and not keys.has(k):
				keys.append(k)
	var known: Array = mod_script.KEYS.values() + mod_script.DRIVE_KEYS.values() + ["grip_rear"]
	check("every multiplier in the presets is used", keys.all(func(k): return known.has(k)), str(keys))


func _factors() -> void:
	check("0% is no change", f("heavy", "mass", 0) == 1.0)
	check("100% is the preset's multiplier", is_equal_approx(f("heavy", "mass"), mod_script.PRESETS.heavy.mass))
	check("50% is halfway", is_equal_approx(f("heavy", "mass", 50), lerpf(1.0, mod_script.PRESETS.heavy.mass, 0.5)))
	check("above 100% is capped", is_equal_approx(f("heavy", "mass", 300), mod_script.PRESETS.heavy.mass))
	check("a multiplier a preset leaves out is 1", f("grip", "mass") == 1.0 and f("stock", "engine") == 1.0)
	check("rear grip falls back to grip", is_equal_approx(f("grip", "grip_rear"), mod_script.PRESETS.grip.grip))


func _each_preset_live() -> void:
	for id in ["grip", "drift", "heavy", "street_racer"]:
		settings(id, 100)
		var car := make_car()
		await add(car)
		var mod := start_mod()
		await process_frame
		check("%s at 100%%: the car and its wheels get the preset's values" % id, tuned_as(car, id), describe(car))
		await cleanup([car, mod])
	DirAccess.remove_absolute(SETTINGS)


func _intensity_live() -> void:
	settings("drift", 50)
	var car := make_car()
	await add(car)
	var mod := start_mod()
	await process_frame
	check("50% in game: halfway between the game's handling and the preset", tuned_as(car, "drift", 50), describe(car))
	settings("drift", 0)
	mod._reload_if_changed()
	check("0% in game: the game's values exactly, nothing left behind", stock(car), describe(car))
	await cleanup([car, mod])
	DirAccess.remove_absolute(SETTINGS)


func _restore_stock_and_exit() -> void:
	settings("heavy", 100)
	var car := make_car()
	await add(car)
	var mod := start_mod()
	await process_frame
	check("tuned: the original values are kept in the nodes' meta", car.has_meta(META)
		and approx(car.get_meta(META).mass, MASS) and wheels(car)[0].has_meta(META)
		and approx(wheels(car)[0].get_meta(META).wheel_friction_slip, WHEEL.wheel_friction_slip))
	settings("stock", 100)
	mod._reload_if_changed()
	check("Stock restores the game's values exactly", stock(car), describe(car))
	settings("street_racer", 100)
	mod._reload_if_changed()
	check("switching back on tunes again", tuned_as(car, "street_racer"), describe(car))
	settings("grip", 100)
	mod._reload_if_changed()
	check("switching presets tunes from the game's values, not on top", tuned_as(car, "grip"), describe(car))
	root.remove_child(mod)  # the mod is turned off or removed
	check("when the mod leaves the tree the game's values come back exactly", stock(car), describe(car))
	var late := make_car()
	await add(late)
	check("once out of the tree it tunes nothing new", stock(late), describe(late))
	root.add_child(mod)
	await process_frame
	check("added back, it tunes again", tuned_as(car, "grip") and tuned_as(late, "grip"), describe(car))
	mod.queue_free()
	await process_frame
	check("when the mod is freed the game's values come back exactly", stock(car) and stock(late), describe(car))
	await cleanup([car, late])
	DirAccess.remove_absolute(SETTINGS)


func _later_vehicles() -> void:
	settings("street_racer", 100)
	var mod := start_mod()
	await process_frame
	var car := make_car()
	await add(car)
	check("a vehicle that spawns later is tuned", tuned_as(car, "street_racer"), describe(car))
	var extra := VehicleWheel3D.new()
	extra.use_as_steering = false
	extra.wheel_friction_slip = 6.0
	car.add_child(extra)
	await process_frame
	await process_frame
	check("a wheel added to a car later is tuned (it doesn't steer: rear grip)",
		approx(extra.wheel_friction_slip, 6.0 * f("street_racer", "grip_rear")), str(extra.wheel_friction_slip))
	var loose := VehicleWheel3D.new()
	loose.wheel_friction_slip = 6.0
	await add(loose)
	check("a wheel outside any vehicle is left alone", loose.wheel_friction_slip == 6.0)
	var truck := RigidBody3D.new()
	truck.mass = 900.0
	truck.add_to_group("car")
	await add(truck)
	var crate := RigidBody3D.new()
	crate.mass = 50.0
	await add(crate)
	var late_group := RigidBody3D.new()
	late_group.mass = 700.0
	await add(late_group)
	late_group.add_to_group("vehicles")  # joins a vehicle group after entering the tree
	check("the watcher runs about once a second", mod.get_node_or_null("WatchTune") is Timer
		and is_equal_approx(mod.get_node("WatchTune").wait_time, 1.0) and not mod.get_node("WatchTune").is_stopped())
	mod._poll()
	check("a body in a car group is tuned", approx(truck.mass, 900.0 * f("street_racer", "mass")), str(truck.mass))
	check("a body that joins a vehicle group later is tuned within a second",
		approx(late_group.mass, 700.0 * f("street_racer", "mass")), str(late_group.mass))
	check("a body that is not a vehicle is left alone", crate.mass == 50.0 and not crate.has_meta(META))
	await cleanup([mod])
	car.remove_child(extra)  # stock() expects the car's own four wheels
	check("leaving the game puts every late vehicle back", stock(car) and extra.wheel_friction_slip == 6.0
		and not extra.has_meta(META)
		and truck.mass == 900.0 and late_group.mass == 700.0, describe(car))
	await cleanup([car, extra, loose, truck, crate, late_group])
	DirAccess.remove_absolute(SETTINGS)


func _driving_script() -> void:
	settings("street_racer", 100)
	var car := make_car()
	var driver := Driver.new()
	driver.car = car
	car.add_child(driver)
	await add(car)
	var mod := start_mod()
	for i in 5:
		await physics_frame
	var k := f("street_racer", "engine")
	check("an engine force the car script sets every frame is multiplied once, not compounded",
		approx(car.engine_force, 100.0 * k), str(car.engine_force))
	driver.throttle = 40.0
	driver.braking = 2.0
	for i in 3:
		await physics_frame
	check("a new throttle from the car script is followed", approx(car.engine_force, 40.0 * k)
		and approx(car.brake, 2.0 * f("street_racer", "brake")), "%s %s" % [car.engine_force, car.brake])
	check("traction wheels get the tuned engine force", approx(wheels(car)[0].engine_force, 40.0 * k),
		str(wheels(car)[0].engine_force))
	settings("grip", 100)
	mod._reload_if_changed()
	await physics_frame
	await physics_frame
	check("a new preset re-multiplies the game's own value", approx(car.engine_force, 40.0 * f("grip", "engine"))
		and approx(car.brake, 2.0 * f("grip", "brake")), "%s %s" % [car.engine_force, car.brake])
	settings("stock", 100)
	mod._reload_if_changed()
	check("Stock puts back what the car script last wrote", car.engine_force == 40.0 and car.brake == 2.0,
		"%s %s" % [car.engine_force, car.brake])
	for i in 3:
		await physics_frame
	check("on Stock the car script's values stay as they are", car.engine_force == 40.0, str(car.engine_force))
	await cleanup([car, mod])
	DirAccess.remove_absolute(SETTINGS)


func _no_double_tuning() -> void:
	settings("heavy", 100)
	var car := make_car()
	await add(car)
	var mod := start_mod()
	await process_frame
	for i in 3:
		mod._poll()
		mod.apply()
		await physics_frame
	check("repeated checks never tune on top of the tuning", tuned_as(car, "heavy"), describe(car))
	check("the original is the game's, not a tuned value", approx(car.get_meta(META).mass, MASS)
		and approx(car.get_meta(DRIVE_META).engine_force[0], ENGINE))
	await cleanup([mod])
	check("everything comes back exactly afterwards", stock(car), describe(car))
	await cleanup([car])
	DirAccess.remove_absolute(SETTINGS)


func _settings_load_save() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults without a settings file: Street Racer at 100%", m0.preset == "street_racer" and m0.intensity == 100)
	settings("drift", 40)
	m0._load_settings()
	check("saved settings are loaded", m0.preset == "drift" and m0.intensity == 40)
	settings("rocket", 400)
	m0._load_settings()
	check("an unknown preset falls back to Street Racer and intensity is capped at 100",
		m0.preset == "street_racer" and m0.intensity == 100)
	m0.preset = "heavy"
	m0.intensity = 65
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("tune", "preset") == "heavy"
		and cfg.get_value("tune", "intensity") == 65)
	m0.free()
	var car := make_car()
	await add(car)
	var mod := start_mod()
	await process_frame
	check("the live mod uses the saved settings", tuned_as(car, "heavy", 65), describe(car))
	settings("stock", 100)  # saved by another copy of the card
	mod._poll()
	check("settings saved elsewhere apply within a second", stock(car), describe(car))
	await cleanup([car, mod])
	DirAccess.remove_absolute(SETTINGS)


func _card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var car := make_car()
	await add(car)
	var mod := start_mod()
	await process_frame
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	check("card has a preset list with five presets and an intensity slider", picks.size() == 1 and sliders.size() == 1
		and picks[0].item_count == 5, "picks=%d sliders=%d" % [picks.size(), sliders.size()])
	check("the card says co-op players should match the host",
		box.find_children("*", "Label", true, false).any(func(l): return "host" in l.text))
	if picks.size() == 1 and sliders.size() == 1:
		var pick: OptionButton = picks[0]
		var slider: HSlider = sliders[0]
		check("the card shows Street Racer at 100%", pick.get_item_text(pick.selected) == "Street Racer"
			and slider.value == 100 and slider.min_value == 0 and slider.max_value == 100)
		pick.select(2)
		pick.item_selected.emit(2)
		check("picking Drift tunes the car at once", tuned_as(car, "drift"), describe(car))
		slider.value = 50
		check("moving the slider blends at once", tuned_as(car, "drift", 50), describe(car))
		check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "50%"))
		var cfg := ConfigFile.new()
		check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("tune", "preset") == "drift"
			and cfg.get_value("tune", "intensity") == 50)
		pick.select(0)
		pick.item_selected.emit(0)
		check("picking Stock restores the car at once", stock(car), describe(car))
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
	await cleanup([car, mod])
	DirAccess.remove_absolute(SETTINGS)
