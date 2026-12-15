extends SceneTree
# Headless tests for street_glow/main.gd with a fake `hood` API. Builds small
# fake cars (a VehicleBody3D with a box body and wheels, grouped RigidBody3Ds,
# cars that name their driver or flag that the player drives them) and a
# Camera3D, then calls the mod's check (_tick) and sync() directly.
# Run by tests/test_street_glow.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.
# Physics is switched off so bodies stay where they are put.

const SETTINGS := "user://mod_settings/street_glow.cfg"
const META := "street_glow"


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


# A vehicle that names its driver, as many car scripts do.
class DriverCar extends VehicleBody3D:
	var driver = null


# A vehicle with a "the player is driving" flag.
class FlagCar extends RigidBody3D:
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
		f.store_string("[glow]\n" + text)
		f.close()


func start_mod(hood = null) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_glow"})
	mod.get_node("GlowTick").stop()  # the runner calls _tick itself
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


## A VehicleBody3D with a 2 x 1.2 x 4.5 m body (bottom 0.3 m up) and four
## 0.35 m wheels, so its box runs from the ground to 1.5 m.
func make_car(at := Vector3.ZERO, wheels := true, body: VehicleBody3D = null) -> VehicleBody3D:
	var car: VehicleBody3D = body if body != null else VehicleBody3D.new()
	car.name = "Car"
	var mesh := MeshInstance3D.new()
	mesh.name = "Body"
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 1.2, 4.5)
	mesh.mesh = box
	mesh.position = Vector3(0, 0.9, 0)
	mesh.material_override = StandardMaterial3D.new()
	car.add_child(mesh)
	if wheels:
		for i in 4:
			var w := VehicleWheel3D.new()
			w.name = "Wheel%d" % i
			w.wheel_radius = 0.35
			w.position = Vector3(-0.8 if i % 2 == 0 else 0.8, 0.35, -1.4 if i < 2 else 1.4)
			car.add_child(w)
	add(car)
	car.global_position = at
	return car


func grouped(group: String, at := Vector3.ZERO) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.name = "Grouped"
	b.add_to_group(group)
	add(b)
	b.global_position = at
	return b


func camera(at := Vector3.ZERO, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.global_position = at
	c.current = true
	return c


## Our lights under a node (internal children included).
func glows(n: Node) -> Array:
	return n.get_children(true).filter(func(c): return c.has_meta(META))


func lit(n: Node) -> bool:
	return glows(n).size() == 1


func light(n: Node) -> OmniLight3D:
	var g := glows(n)
	return g[0] if g.size() == 1 else null


## Every node with our mark anywhere in the tree.
func all_glows() -> Array:
	var out := []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_meta(META):
			out.append(n)
		stack.append_array(n.get_children(true))
	return out


func ticks(mod: Node, n: int) -> void:
	for i in n:
		mod._tick()


func near(a: float, b: float) -> bool:
	return absf(a - b) <= 0.001 * maxf(1.0, absf(b))


func same_color(a: Color, b: Color) -> bool:
	return a.is_equal_approx(b)


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	DirAccess.remove_absolute(SETTINGS)
	await process_frame


func _run() -> void:
	await process_frame
	_tables()
	_pulse_math()
	await _shape()
	await _every_car()
	await _later_cars()
	await _cap()
	await _mine_by_flag_and_driver()
	await _mine_by_camera()
	await _live_settings()
	await _pulse_live()
	await _cleanup_on_exit()
	await _settings_load_save()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _tables() -> void:
	check("colour presets: Cyan, Magenta, Lime, Amber, Red, then Custom",
		mod_script.COLOR_NAMES == ["Cyan", "Magenta", "Lime", "Amber", "Red", "Custom"]
		and mod_script.COLORS.size() == mod_script.COLOR_NAMES.size(), str(mod_script.COLOR_NAMES))
	check("every preset colour has a value", mod_script.COLORS.all(
		func(c): return c == "custom" or mod_script.COLOR_VALUES.has(c)))
	check("car choice: only mine, or every car", mod_script.WHICH == ["mine", "all"])
	check("the number of lights is capped", mod_script.MAX_LIGHTS > 0 and mod_script.MAX_LIGHTS <= 16)
	check("the full check runs about once a second",
		is_equal_approx(mod_script.TICK_SECONDS * mod_script.FULL_EVERY, 1.0))


func _pulse_math() -> void:
	var p: float = mod_script.PULSE_SECONDS
	var low: float = mod_script.PULSE_LOW
	check("the pulse starts at full brightness", near(mod_script.pulse_factor(0.0), 1.0))
	check("half a breath later it is at its dimmest", near(mod_script.pulse_factor(p / 2.0), low))
	check("a whole breath later it is back", near(mod_script.pulse_factor(p), 1.0))
	var ok := true
	for i in 50:
		var v: float = mod_script.pulse_factor(i * 0.137)
		ok = ok and v >= low - 0.0001 and v <= 1.0001
	check("the pulse stays between its low and full brightness", ok)
	check("the pulse is slow (a breath of two seconds or more)", p >= 2.0)


func _shape() -> void:
	var car := make_car(Vector3(10, 2, 5))
	car.rotation = Vector3(0, PI / 2, 0)
	var s: Dictionary = mod_script.glow_shape(car)
	check("with wheels: centred under the car, 0.3 m above the ground",
		s.position.is_equal_approx(Vector3(0, 0.3, 0)), str(s.position))
	check("the light reaches a bit past the car's longer side",
		near(s.range, 0.5 * 4.5 * 1.15 + 0.4), str(s.range))
	check("the shape is in the car's own space (moving or turning the car changes nothing)",
		s.position.is_equal_approx(mod_script.glow_shape(make_car(Vector3(-40, 0, 3))).position))
	var bare := make_car(Vector3.ZERO, false)
	var s2: Dictionary = mod_script.glow_shape(bare)
	check("without wheels: just above the bottom of the body",
		s2.position.is_equal_approx(Vector3(0, 0.6, 0)), str(s2.position))
	var empty := VehicleBody3D.new()
	add(empty)
	var s3: Dictionary = mod_script.glow_shape(empty)
	check("a vehicle with nothing to measure gets a car-sized glow",
		s3.range >= 1.5 and s3.range <= 8.0 and s3.position.y >= 0.0, str(s3))
	var bus := make_car()
	(bus.get_node("Body").mesh as BoxMesh).size = Vector3(3, 3, 40)
	var s4: Dictionary = mod_script.glow_shape(bus)
	check("a huge vehicle's glow is capped", s4.range <= 8.0, str(s4.range))
	await cleanup()


func _every_car() -> void:
	write_settings("which=\"all\"\ncolor=\"magenta\"\nbrightness=50\n")
	var cam := camera(Vector3(0, 5, 0))
	var car := make_car(Vector3(0, 0, 10))
	var truck := grouped("car", Vector3(5, 0, 0))
	var van := grouped("vehicles", Vector3(-5, 0, 0))
	var crate := RigidBody3D.new()
	add(crate)
	var car_children := car.get_children().size()
	var body_mat: Material = car.get_node("Body").material_override
	var mod := start_mod()
	await process_frame
	check("every car glows", lit(car) and lit(truck) and lit(van), "%d %d %d" % [glows(car).size(), glows(truck).size(), glows(van).size()])
	check("something that is not a vehicle doesn't", glows(crate).is_empty())
	var l := light(car)
	if l != null:
		check("the glow is one OmniLight3D named StreetGlow, marked as ours",
			l is OmniLight3D and l.name == "StreetGlow" and l.get_meta(META) == true)
		check("it has the chosen colour and brightness", same_color(l.light_color, mod_script.COLOR_VALUES.magenta)
			and near(l.light_energy, mod_script.MAX_ENERGY * 0.5), "%s %s" % [l.light_color, l.light_energy])
		check("it sits under the car, sized from the car", l.position.is_equal_approx(Vector3(0, 0.3, 0))
			and near(l.omni_range, 0.5 * 4.5 * 1.15 + 0.4), "%s %s" % [l.position, l.omni_range])
		check("it is cheap: no shadows, fades out with distance", not l.shadow_enabled and l.distance_fade_enabled)
	check("the game's nodes are untouched: no new ordinary children, same material",
		car.get_children().size() == car_children and car.get_node("Body").material_override == body_mat
		and car.get_node("Body").get_surface_override_material(0) == null)
	check("only our own nodes carry our mark", all_glows().all(func(n): return n is OmniLight3D and n.name == "StreetGlow"))
	mod.sync()
	mod.sync()
	check("repeated checks never add a second light", lit(car) and lit(truck) and all_glows().size() == 3,
		str(all_glows().size()))
	check("the camera's own position doesn't matter for every-car mode", cam.current)
	await cleanup()


func _later_cars() -> void:
	write_settings("which=\"all\"\n")
	var mod := start_mod()
	await process_frame
	var car := make_car(Vector3(3, 0, 3))
	await process_frame
	await process_frame
	check("a car that spawns later glows at once", lit(car), str(glows(car).size()))
	var late := RigidBody3D.new()
	add(late)
	await process_frame
	check("a body not yet in a vehicle group doesn't glow", glows(late).is_empty())
	late.add_to_group("cars")
	ticks(mod, mod_script.FULL_EVERY)
	check("it glows within a second of joining a vehicle group", lit(late))
	car.free()
	ticks(mod, mod_script.FULL_EVERY)
	check("a car that is gone is simply dropped", lit(late) and all_glows().size() == 1, str(all_glows().size()))
	await cleanup()


func _cap() -> void:
	write_settings("which=\"all\"\n")
	camera(Vector3(0, 2, 0))
	var cars := []
	for i in mod_script.MAX_LIGHTS + 5:
		cars.append(grouped("car", Vector3(0, 0, 3.0 * (i + 1))))
	var mod := start_mod()
	mod.sync()
	check("never more lights than the cap", all_glows().size() == mod_script.MAX_LIGHTS, str(all_glows().size()))
	var nearest := cars.slice(0, mod_script.MAX_LIGHTS)
	check("the cars nearest the camera get them", nearest.all(func(c): return lit(c))
		and cars.slice(mod_script.MAX_LIGHTS).all(func(c): return glows(c).is_empty()))
	await cleanup()


func _mine_by_flag_and_driver() -> void:
	write_settings("which=\"mine\"\n")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var other := make_car(Vector3(4, 0, 0))
	var flagged := FlagCar.new()
	flagged.add_to_group("vehicle")
	add(flagged)
	ticks(mod, 1)
	check("on foot (no camera, nothing says you drive): no glow", all_glows().is_empty())
	flagged.is_player_driving = true
	ticks(mod, 1)
	check("a car that flags the player as its driver glows, and only it", lit(flagged) and glows(other).is_empty())
	flagged.is_player_driving = false
	ticks(mod, 1)
	check("getting out turns it off", all_glows().is_empty())
	var player := Node3D.new()
	add(player)
	hood.player_ready.emit(player)
	var dc := make_car(Vector3(-4, 0, 0), true, DriverCar.new())
	dc.driver = Node3D.new()
	add(dc.driver)
	ticks(mod, 1)
	check("a car driven by someone else doesn't glow", glows(dc).is_empty())
	dc.driver = player
	ticks(mod, 1)
	check("a car whose driver is the local player glows", lit(dc) and glows(other).is_empty())
	await cleanup()


func _mine_by_camera() -> void:
	write_settings("which=\"mine\"\n")
	var mod := start_mod()
	var car := make_car(Vector3(0, 0, 0))
	var parked := make_car(Vector3(3, 0, 0))
	var cam := camera(Vector3(0, 3, -6))
	ticks(mod, 3)
	check("a parked car next to the camera doesn't glow", all_glows().is_empty())
	for i in 3:
		car.global_position += Vector3(0, 0, 1)
		cam.global_position += Vector3(0, 0, 1)
		mod._tick()
	check("the car the camera follows while it drives glows", lit(car) and glows(parked).is_empty())
	ticks(mod, 3)
	check("it keeps glowing while stopped", lit(car))
	cam.global_position = Vector3(100, 3, 100)
	ticks(mod, 1)
	check("when the camera leaves it, the glow goes", all_glows().is_empty())
	# A car driving past a camera that stands still never counts.
	var passer := make_car(Vector3(2, 0, -8))
	cam.global_position = Vector3(0, 2, 0)
	for i in 10:
		passer.global_position += Vector3(0, 0, 1.5)
		mod._tick()
	check("a car driving past doesn't glow", glows(passer).is_empty())
	# A camera inside the car (first person).
	var inside := make_car(Vector3(30, 0, 30))
	cam.reparent(inside, false)
	cam.position = Vector3(0, 1, 0)
	ticks(mod, 1)
	check("a camera inside a car makes it yours", lit(inside) and all_glows().size() == 1)
	# Standing visibly away from a followed car.
	cam.reparent(root, true)
	cam.global_position = car.global_position + Vector3(0, 3, -6)
	var walker := Node3D.new()
	walker.add_to_group("player")
	add(walker)
	walker.global_position = Vector3(50, 0, 50)
	for i in 4:
		car.global_position += Vector3(0, 0, 1)
		cam.global_position += Vector3(0, 0, 1)
		mod._tick()
	check("if you're standing far from the car, it isn't yours", glows(car).is_empty())
	await cleanup()


func _live_settings() -> void:
	write_settings("which=\"all\"\ncolor=\"cyan\"\nbrightness=60\n")
	var mod := start_mod()
	var car := make_car()
	mod.sync()
	write_settings("which=\"all\"\ncolor=\"amber\"\nbrightness=100\n")
	mod._reload_if_changed()
	var l := light(car)
	check("a new colour and brightness apply to existing lights at once", l != null
		and same_color(l.light_color, mod_script.COLOR_VALUES.amber) and near(l.light_energy, mod_script.MAX_ENERGY))
	write_settings("which=\"all\"\ncolor=\"custom\"\ncustom=\"336699\"\n")
	mod._reload_if_changed()
	l = light(car)
	check("a custom colour is used", l != null and same_color(l.light_color, Color("336699")), str(l.light_color if l else null))
	write_settings("enabled=false\nwhich=\"all\"\n")
	mod._reload_if_changed()
	check("switched off: every light is taken away", all_glows().is_empty())
	var later := make_car(Vector3(6, 0, 0))
	await process_frame
	ticks(mod, mod_script.FULL_EVERY)
	check("while off, new cars don't glow", all_glows().is_empty())
	write_settings("enabled=true\nwhich=\"all\"\n")
	mod._reload_if_changed()
	check("switched back on, every car glows again", lit(car) and lit(later))
	write_settings("which=\"mine\"\n")
	mod._reload_if_changed()
	check("only my car (and I'm on foot): the other cars' lights go", all_glows().is_empty())
	await process_frame
	check("removed lights are freed", not is_instance_valid(l))
	await cleanup()


func _pulse_live() -> void:
	write_settings("which=\"all\"\nbrightness=80\npulse=true\n")
	var mod := start_mod()
	var car := make_car()
	mod.sync()
	check("with the pulse on, the mod animates", mod.is_processing())
	var base: float = mod_script.MAX_ENERGY * 0.8
	var seen := []
	for i in 5:
		await process_frame
		seen.append(light(car).light_energy)
	check("pulsing energy stays between the low point and the brightness",
		seen.all(func(e): return e <= base + 0.001 and e >= base * mod_script.PULSE_LOW - 0.001), str(seen))
	write_settings("which=\"all\"\nbrightness=80\npulse=false\n")
	mod._reload_if_changed()
	await process_frame
	check("with the pulse off, nothing runs every frame and the light is steady",
		not mod.is_processing() and near(light(car).light_energy, base), str(light(car).light_energy))
	await cleanup()


func _cleanup_on_exit() -> void:
	write_settings("which=\"all\"\n")
	var mod := start_mod()
	var car := make_car()
	var truck := grouped("car", Vector3(4, 0, 0))
	mod.sync()
	check("lights are on before the mod is turned off", lit(car) and lit(truck))
	root.remove_child(mod)  # the mod is turned off or removed
	check("when the mod leaves the tree every light is taken away", all_glows().is_empty())
	var late := make_car(Vector3(8, 0, 0))
	await process_frame
	await process_frame
	check("once out of the tree it adds nothing", all_glows().is_empty())
	root.add_child(mod)
	await process_frame
	check("added back, the cars glow again", lit(car) and lit(truck) and lit(late))
	mod.free()
	check("when the mod is freed every light is taken away", all_glows().is_empty())
	var stray := OmniLight3D.new()
	stray.set_meta(META, true)
	car.add_child(stray, false, Node.INTERNAL_MODE_BACK)
	var mod2 := start_mod()
	mod2.remove_all()
	check("cleanup also catches a marked light it lost track of", all_glows().is_empty())
	await cleanup()


func _settings_load_save() -> void:
	write_settings("")
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults: on, only my car, Cyan, 60%, no pulse", m0.enabled and m0.which == "mine"
		and m0.color_id == "cyan" and m0.brightness == 60 and not m0.pulse)
	write_settings("enabled=false\nwhich=\"all\"\ncolor=\"lime\"\ncustom=\"ff8800\"\nbrightness=35\npulse=true\n")
	m0._load_settings()
	check("saved settings are loaded", not m0.enabled and m0.which == "all" and m0.color_id == "lime"
		and same_color(m0.custom_color, Color("ff8800")) and m0.brightness == 35 and m0.pulse)
	write_settings("which=\"bikes\"\ncolor=\"plaid\"\ncustom=\"nonsense\"\nbrightness=900\n")
	m0._load_settings()
	check("unknown values fall back to the defaults and brightness is capped", m0.which == "mine"
		and m0.color_id == "cyan" and same_color(m0.custom_color, mod_script.DEFAULT_CUSTOM) and m0.brightness == 100)
	write_settings("brightness=0\n")
	m0._load_settings()
	check("brightness never goes below its minimum", m0.brightness == mod_script.MIN_BRIGHTNESS)
	m0.enabled = true
	m0.which = "all"
	m0.color_id = "custom"
	m0.custom_color = Color(0.2, 0.4, 0.6)
	m0.brightness = 45
	m0.pulse = true
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("glow", "which") == "all"
		and cfg.get_value("glow", "color") == "custom" and cfg.get_value("glow", "brightness") == 45
		and cfg.get_value("glow", "pulse") == true and cfg.get_value("glow", "enabled") == true)
	var m1: Node = mod_script.new()
	m1._load_settings()
	check("a saved custom colour comes back", m1.color_id == "custom"
		and m1.custom_color.to_html(false) == Color(0.2, 0.4, 0.6).to_html(false), m1.custom_color.to_html(false))
	m0.free()
	m1.free()
	var mod := start_mod()
	var car := make_car()
	mod.sync()
	check("the live mod uses the saved settings", light(car) != null
		and same_color(light(car).light_color, Color(Color(0.2, 0.4, 0.6).to_html(false))))
	write_settings("enabled=false\n")  # saved by another copy of the card
	ticks(mod, mod_script.FULL_EVERY)
	check("settings saved elsewhere apply within a second", all_glows().is_empty())
	await cleanup()


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var car := make_car()
	camera(Vector3(0, 3, -6))
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var checks := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	var pickers := box.find_children("*", "ColorPickerButton", true, false)
	check("card: an on/off box, a pulse box, a car choice, a colour list, a colour picker and a brightness slider",
		checks.size() == 2 and picks.size() == 2 and sliders.size() == 1 and pickers.size() == 1,
		"checks=%d picks=%d sliders=%d pickers=%d" % [checks.size(), picks.size(), sliders.size(), pickers.size()])
	if checks.size() != 2 or picks.size() != 2 or sliders.size() != 1 or pickers.size() != 1:
		await cleanup()
		return
	var on: CheckBox = checks[0]
	var breathe: CheckBox = checks[1]
	var which_pick: OptionButton = picks[0]
	var color_pick: OptionButton = picks[1]
	var slider: HSlider = sliders[0]
	var picker: ColorPickerButton = pickers[0]
	check("the card shows the defaults", on.button_pressed and not breathe.button_pressed
		and which_pick.get_item_text(which_pick.selected) == "Only the car I'm driving"
		and color_pick.get_item_text(color_pick.selected) == "Cyan" and color_pick.item_count == 6
		and slider.value == 60 and slider.min_value == 10 and slider.max_value == 100)
	check("the card says only your screen changes",
		box.find_children("*", "Label", true, false).any(func(l): return "Only your screen" in l.text))
	check("on foot with only my car: no glow yet", all_glows().is_empty())
	which_pick.select(1)
	which_pick.item_selected.emit(1)
	check("picking every car lights it at once", lit(car))
	color_pick.select(3)
	color_pick.item_selected.emit(3)
	check("picking Amber recolours at once", same_color(light(car).light_color, mod_script.COLOR_VALUES.amber))
	picker.color = Color(0.1, 0.9, 0.3)
	picker.color_changed.emit(picker.color)
	check("the colour picker switches to Custom and recolours at once",
		color_pick.get_item_text(color_pick.selected) == "Custom"
		and same_color(light(car).light_color, Color(0.1, 0.9, 0.3)), str(light(car).light_color))
	slider.value = 100
	check("moving the slider changes the brightness at once", near(light(car).light_energy, mod_script.MAX_ENERGY))
	check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "100%"))
	breathe.button_pressed = true
	check("ticking the pulse starts it", mod.is_processing() and mod.pulse)
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("glow", "which") == "all"
		and cfg.get_value("glow", "color") == "custom" and cfg.get_value("glow", "brightness") == 100
		and cfg.get_value("glow", "pulse") == true)
	on.button_pressed = false
	check("unticking on/off takes every light away at once", all_glows().is_empty())
	on.button_pressed = true
	check("ticking it again brings them back", lit(car))
	# A card built by another copy of the script (as the MODS window may do).
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	mod2._mod_settings(box2, Hood.new())
	var picks2 := box2.find_children("*", "OptionButton", true, false)
	var picker2: ColorPickerButton = box2.find_children("*", "ColorPickerButton", true, false)[0]
	check("a new card shows the saved settings", picks2[0].selected == 1
		and picks2[1].get_item_text(picks2[1].selected) == "Custom"
		and picker2.color.to_html(false) == Color(0.1, 0.9, 0.3).to_html(false))
	var off: CheckBox = box2.find_children("*", "CheckBox", true, false)[0]
	off.button_pressed = false
	check("a card that isn't the running copy adds no lights of its own", all_glows().size() == 1)
	ticks(mod, mod_script.FULL_EVERY)
	check("the running copy follows it within a second", all_glows().is_empty())
	mod2.free()
	await cleanup()
