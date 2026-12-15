extends SceneTree
# Headless tests for street_crosshair/main.gd with a fake `hood` API. Builds
# cameras, players and vehicles, then calls the mod's update (_tick) directly
# and reads the HUD it built.
# Run by tests/test_street_crosshair.py, which copies this file and main.gd into
# a temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_crosshair.cfg"
const HUD := "StreetCrosshairHUD"
# Settings that leave only the camera and driving rules in play (the headless
# mouse is always free, so "hide when the mouse is free" is tested apart).
const NO_MOUSE := "[crosshair]\nhide_with_mouse=false\n"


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


class FootPlayer extends Node3D:
	var in_vehicle := false


class SeatPlayer extends Node3D:
	var current_vehicle: Node = null


class FlagCar extends VehicleBody3D:
	var is_player_driving := false


class DriverCar extends RigidBody3D:
	var driver: Node = null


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


func start_mod(hood = null) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_crosshair"})
	mod.get_node("CrosshairTick").stop()  # the runner calls _tick itself
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


func camera(parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.current = true
	return c


func shown(mod: Node) -> bool:
	var layer = mod.get_node_or_null(HUD)
	return layer != null and layer.visible


func ticks(mod: Node, n: int) -> void:
	for i in n:
		mod._tick()


## How many StreetCrosshairHUD layers are in the whole tree.
func huds() -> int:
	return root.find_children(HUD, "CanvasLayer", true, false).size()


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
	await _shapes()
	await _colours()
	await _drawing()
	await _rules()
	await _camera()
	await _mouse()
	await _driving()
	await _turn_off()
	await _settings()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _structure() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var layer = mod.get_node_or_null(HUD)
	check("the HUD is a CanvasLayer of the mod's own, hidden until a check",
		layer is CanvasLayer and not layer.visible and layer.layer == 60)
	var r = mod.get_node_or_null(HUD + "/Reticle")
	check("the crosshair is a Control drawn with code, covering the screen, ignoring the mouse",
		r is Control and r.anchor_left == 0.0 and r.anchor_right == 1.0 and r.anchor_top == 0.0
		and r.anchor_bottom == 1.0 and r.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and r.get_child_count() == 0 and not r is TextureRect)
	var t = mod.get_node_or_null("CrosshairTick")
	check("checks run twenty times a second on a Timer that keeps running while paused",
		t is Timer and is_equal_approx(t.wait_time, 0.05) and t.process_mode == Node.PROCESS_MODE_ALWAYS)
	check("start is logged", hood.logs.has("Street Crosshair ready"), str(hood.logs))
	check("defaults: shown, white cross, 8/2/4 px, 90%, outline, only on foot, hide with the mouse",
		mod.enabled and mod.style == "cross" and mod.color_id == "white" and mod.arm == 8
		and mod.thickness == 2 and mod.gap == 4 and mod.opacity == 90 and mod.outline
		and mod.foot_only and mod.hide_with_mouse)
	check("opacity is applied to the crosshair", is_equal_approx(r.modulate.a, 0.9), str(r.modulate.a))
	await cleanup()


func _rects(shapes: Array) -> Array:
	var out := []
	for s in shapes:
		if s.has("rect"):
			out.append(s["rect"])
	return out


func _shapes() -> void:
	var mod := start_mod()
	var cross: Array = mod.shapes_for("cross", 8, 2, 4)
	var r := _rects(cross)
	check("cross: four arms 8 px long, 2 px thick, starting 4 px from the centre",
		cross.size() == 4 and r.has(Rect2(4, -1, 8, 2)) and r.has(Rect2(-12, -1, 8, 2))
		and r.has(Rect2(-1, 4, 2, 8)) and r.has(Rect2(-1, -12, 2, 8)), str(cross))
	var tee: Array = mod.shapes_for("t_shape", 8, 2, 4)
	check("T-shape: the same without the top arm",
		tee.size() == 3 and not _rects(tee).has(Rect2(-1, -12, 2, 8)) and _rects(tee).has(Rect2(-1, 4, 2, 8)), str(tee))
	var dot: Array = mod.shapes_for("dot", 8, 3, 4)
	check("dot: one filled circle sized by the thickness", dot.size() == 1 and is_equal_approx(dot[0].get("dot", 0.0), 3.0), str(dot))
	var both: Array = mod.shapes_for("cross_dot", 8, 2, 4)
	var dots := both.filter(func(s): return s.has("dot"))
	check("cross + dot: four arms and a dot", both.size() == 5 and _rects(both).size() == 4 and dots.size() == 1, str(both))
	var ring: Array = mod.shapes_for("circle", 10, 2, 4)
	check("circle: a ring of radius gap + size/2, as thick as the lines",
		ring.size() == 1 and ring[0].has("ring") and is_equal_approx(ring[0]["ring"][0], 9.0)
		and is_equal_approx(ring[0]["ring"][1], 2.0), str(ring))
	var zero: Array = mod.shapes_for("cross", 6, 3, 0)
	check("no gap: the arms meet in the middle", _rects(zero).has(Rect2(0, -1.5, 6, 3)), str(zero))
	check("an unknown style draws nothing", mod.shapes_for("banana", 8, 2, 4).is_empty())
	await cleanup()


func _colours() -> void:
	write_settings("")
	var mod := start_mod()
	var ok := true
	for id in mod.COLOR_VALUES:
		mod.color_id = id
		if mod.line_color() != mod.COLOR_VALUES[id]:
			ok = false
	check("each preset gives its colour", ok)
	mod.color_id = "custom"
	mod.custom_color = Color(0.1, 0.2, 0.3, 0.4)
	var c: Color = mod.line_color()
	check("custom uses the picked colour (opaque: opacity is its own setting)",
		c.is_equal_approx(Color(0.1, 0.2, 0.3, 1.0)), str(c))
	mod.color_id = "nope"
	check("an unknown colour falls back to white", mod.line_color() == Color(1, 1, 1))
	await cleanup()


## Headless Godot still runs _draw, so every style is drawn once with and once
## without the outline; any drawing error fails the Python side (SCRIPT ERROR).
func _drawing() -> void:
	write_settings(NO_MOUSE)
	var mod := start_mod()
	camera()
	ticks(mod, 1)
	var r: Control = mod.get_node(HUD + "/Reticle")
	for s in mod.STYLES:
		for edge in [true, false]:
			mod.style = s
			mod.outline = edge
			mod._apply_settings()
			await process_frame
	check("every style draws, with and without the outline", shown(mod) and r.is_visible_in_tree())
	await cleanup()


func _rules() -> void:
	var mod := start_mod()
	# should_show(on, has_camera, mouse_free, paused, driving, only_on_foot, hide_for_mouse)
	check("rule: on, camera, captured mouse, on foot: shown", mod.should_show(true, true, false, false, false, true, true))
	check("rule: turned off: hidden", not mod.should_show(false, true, false, false, false, true, true))
	check("rule: no camera: always hidden", not mod.should_show(true, false, false, false, false, false, false))
	check("rule: mouse free: hidden", not mod.should_show(true, true, true, false, false, true, true))
	check("rule: paused (a menu): hidden", not mod.should_show(true, true, false, true, false, true, true))
	check("rule: mouse free or paused, with that option off: shown",
		mod.should_show(true, true, true, true, false, true, false))
	check("rule: driving: hidden", not mod.should_show(true, true, false, false, true, true, true))
	check("rule: driving with 'only on foot' off: shown", mod.should_show(true, true, false, false, true, false, true))
	await cleanup()


func _camera() -> void:
	write_settings(NO_MOUSE)
	var mod := start_mod()
	ticks(mod, 2)
	check("no camera: hidden", not shown(mod))
	var c := camera()
	ticks(mod, 1)
	check("an active camera shows it", shown(mod))
	c.current = false
	ticks(mod, 1)
	check("no current camera: hidden again", not shown(mod))
	c.current = true
	ticks(mod, 1)
	c.free()
	ticks(mod, 1)
	check("the camera being freed hides it, and nothing goes wrong", not shown(mod))
	camera()
	mod.enabled = false
	mod._apply_settings()
	check("turned off in the settings: hidden right away", not shown(mod))
	ticks(mod, 1)
	check("and stays hidden", not shown(mod))
	var loose: Node = mod_script.new()  # never added to the tree
	loose._tick()
	check("an update outside the tree does nothing", loose.active_camera() == null and not loose.driving())
	loose.free()
	await cleanup()


func _mouse() -> void:
	write_settings("")
	var mod := start_mod()
	camera()
	var free_now: bool = mod.mouse_is_free()
	var want_free := Input.mouse_mode == Input.MOUSE_MODE_VISIBLE or Input.mouse_mode == Input.MOUSE_MODE_CONFINED
	check("mouse_is_free follows Input.mouse_mode", free_now == want_free)
	ticks(mod, 1)
	check("with 'hide when the mouse is free' on, a free mouse hides it", shown(mod) == (not free_now))
	mod.hide_with_mouse = false
	ticks(mod, 1)
	check("with it off, it shows", shown(mod))
	mod.hide_with_mouse = true
	paused = true
	ticks(mod, 1)
	check("a paused game (a menu) hides it", not shown(mod))
	mod.hide_with_mouse = false
	ticks(mod, 1)
	check("unless that option is off", shown(mod))
	paused = false
	await cleanup()


func _driving() -> void:
	write_settings(NO_MOUSE)
	var hood := Hood.new()
	var mod := start_mod(hood)
	var c := camera()
	ticks(mod, 1)
	check("on foot with a camera: shown", shown(mod) and not mod.driving())
	# The camera inside a car's tree.
	c.free()
	var car := VehicleBody3D.new()
	add(car)
	var in_car := camera(car)
	ticks(mod, 1)
	check("a camera inside a car: driving, hidden", mod.driving() and not shown(mod))
	mod.foot_only = false
	ticks(mod, 1)
	check("with 'only on foot' off: shown in the car", shown(mod))
	mod.foot_only = true
	in_car.free()
	camera()
	ticks(mod, 1)
	check("back to a camera outside the car: shown", shown(mod))
	# A car that says the player drives it (a group car, not a VehicleBody3D).
	var dcar := DriverCar.new()
	add(dcar)
	dcar.add_to_group("cars")
	var me := Node3D.new()
	add(me)
	hood.player_ready.emit(me)
	dcar.driver = Node3D.new()
	add(dcar.driver)
	ticks(mod, 1)
	check("a car driven by someone else: still on foot", shown(mod))
	dcar.driver = me
	ticks(mod, 1)
	check("a car whose driver is you: hidden", not shown(mod))
	dcar.driver = null
	# A VehicleBody3D added after the mod started, with a flag.
	var fcar := FlagCar.new()
	add(fcar)
	fcar.global_position = Vector3(50, 0, 0)
	ticks(mod, 1)
	check("(setup) a flag car, not driving", shown(mod))
	fcar.is_player_driving = true
	ticks(mod, 1)
	check("a car flagged as player-driven: hidden", not shown(mod))
	fcar.is_player_driving = false
	# The player hidden next to a car (sitting in it).
	me.global_position = Vector3(51, 0, 0)
	me.visible = false
	ticks(mod, 1)
	check("your character hidden next to a car: driving", not shown(mod))
	me.global_position = Vector3(80, 0, 0)
	ticks(mod, 1)
	check("hidden but far from any car: on foot", shown(mod))
	me.visible = true
	me.global_position = Vector3(51, 0, 0)
	ticks(mod, 1)
	check("visible next to a car: on foot", shown(mod))
	# The player says so itself, and that wins.
	var walker := FootPlayer.new()
	add(walker)
	hood.player_ready.emit(walker)
	fcar.is_player_driving = true
	ticks(mod, 1)
	check("a player saying it is not in a vehicle wins over the car", shown(mod))
	walker.in_vehicle = true
	fcar.is_player_driving = false
	ticks(mod, 1)
	check("a player saying it is in a vehicle: hidden", not shown(mod))
	var seat := SeatPlayer.new()
	add(seat)
	hood.player_ready.emit(seat)
	ticks(mod, 1)
	check("a player with no current_vehicle: on foot", shown(mod))
	seat.current_vehicle = fcar
	ticks(mod, 1)
	check("a player with a current_vehicle: hidden", not shown(mod))
	await cleanup()
	# Without player_ready: the only node in the player group.
	write_settings(NO_MOUSE)
	mod = start_mod()
	var car2 := VehicleBody3D.new()
	add(car2)
	var p := Node3D.new()
	p.add_to_group("player")
	add(p, car2)
	camera()
	ticks(mod, 1)
	check("the player-group node inside a car: hidden", not shown(mod))
	await cleanup()


func _turn_off() -> void:
	write_settings(NO_MOUSE)
	var mod := start_mod()
	camera()
	ticks(mod, 1)
	check("(setup) shown", shown(mod) and huds() == 1)
	root.remove_child(mod)
	await process_frame
	check("turning the mod off removes its HUD", huds() == 0 and mod.get_node_or_null(HUD) == null)
	check("and stops watching the scene tree", not node_added.is_connected(mod._on_node_added))
	root.add_child(mod)
	ticks(mod, 1)
	check("turning it back on builds the HUD again", huds() == 1 and shown(mod))
	mod.free()
	await process_frame
	check("freeing the mod leaves nothing behind", huds() == 0)
	await cleanup()


func _settings() -> void:
	write_settings("")
	var mod := start_mod()
	mod.enabled = false
	mod.style = "t_shape"
	mod.color_id = "custom"
	mod.custom_color = Color(0.2, 0.4, 0.6)
	mod.arm = 20
	mod.thickness = 4
	mod.gap = 0
	mod.opacity = 50
	mod.outline = false
	mod.foot_only = false
	mod.hide_with_mouse = false
	mod._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved to user://mod_settings/street_crosshair.cfg", cfg.load(SETTINGS) == OK
		and cfg.get_value("crosshair", "show") == false and cfg.get_value("crosshair", "style") == "t_shape"
		and cfg.get_value("crosshair", "color") == "custom" and cfg.get_value("crosshair", "size") == 20
		and cfg.get_value("crosshair", "opacity") == 50 and cfg.get_value("crosshair", "outline") == false)
	await cleanup()
	mod = start_mod()
	check("a new instance loads them", not mod.enabled and mod.style == "t_shape" and mod.color_id == "custom"
		and mod.custom_color.is_equal_approx(Color(0.2, 0.4, 0.6)) and mod.arm == 20 and mod.thickness == 4
		and mod.gap == 0 and mod.opacity == 50 and not mod.outline and not mod.foot_only and not mod.hide_with_mouse)
	check("the loaded opacity is applied", is_equal_approx(mod.get_node(HUD + "/Reticle").modulate.a, 0.5))
	camera()
	ticks(mod, 1)
	check("show off: hidden even with a camera", not shown(mod))
	write_settings("[crosshair]\nshow=true\nstyle=\"star\"\ncolor=\"plaid\"\nsize=999\nthickness=0\ngap=-5\nopacity=3\nhide_with_mouse=false\n")
	ticks(mod, 20)  # the running mod re-reads its settings once a second
	check("the running mod picks up a changed file", shown(mod))
	check("unknown style and colour fall back to cross and white", mod.style == "cross" and mod.color_id == "white")
	check("numbers are kept in range", mod.arm == 40 and mod.thickness == 1 and mod.gap == 0 and mod.opacity == 10,
		"%d %d %d %d" % [mod.arm, mod.thickness, mod.gap, mod.opacity])
	write_settings("not a config file [[[")
	var fresh: Node = start_mod()
	check("an unreadable settings file keeps the defaults", fresh.enabled and fresh.style == "cross" and fresh.arm == 8)
	write_settings("")
	await cleanup()


func _card() -> void:
	write_settings(NO_MOUSE)
	var mod := start_mod()
	camera()
	ticks(mod, 1)
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	var pickers := box.find_children("*", "ColorPickerButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	var preview = box.find_child("Preview", true, false)
	check("card: 4 toggles, style and colour pickers, a custom colour, 4 sliders and a preview",
		toggles.size() == 4 and picks.size() == 2 and pickers.size() == 1 and sliders.size() == 4
		and preview is Control and preview.get_node_or_null("Reticle") is Control,
		"toggles=%d picks=%d pickers=%d sliders=%d preview=%s" % [toggles.size(), picks.size(), pickers.size(), sliders.size(), preview])
	if toggles.size() != 4 or picks.size() != 2 or pickers.size() != 1 or sliders.size() != 4 or preview == null:
		await cleanup()
		return
	check("the card shows the current choices", toggles[0].button_pressed and toggles[1].button_pressed
		and toggles[2].button_pressed and not toggles[3].button_pressed
		and picks[0].get_item_text(picks[0].selected) == "Cross" and picks[1].get_item_text(picks[1].selected) == "White"
		and picks[0].item_count == 5 and picks[1].item_count == 7)
	var by_name := {}
	for s in sliders:
		by_name[String(s.name)] = s
	check("sliders for size, thickness, gap and opacity with their values",
		by_name.has("Size") and by_name.has("Thickness") and by_name.has("Gap") and by_name.has("Opacity")
		and by_name["Size"].value == 8 and by_name["Opacity"].value == 90, str(by_name.keys()))
	if by_name.size() != 4:
		await cleanup()
		return
	await process_frame  # the preview draws (when anything draws) with no errors
	picks[0].select(3)
	picks[0].item_selected.emit(3)
	check("picking a style applies right away", mod.style == "cross_dot")
	picks[1].select(2)
	picks[1].item_selected.emit(2)
	check("picking a colour applies right away", mod.color_id == "red" and mod.line_color() == Color(1.0, 0.2, 0.2))
	pickers[0].color = Color(0.1, 0.9, 0.5)
	pickers[0].color_changed.emit(Color(0.1, 0.9, 0.5))
	check("a custom colour switches the colour to Custom", mod.color_id == "custom"
		and picks[1].get_item_text(picks[1].selected) == "Custom" and mod.line_color().is_equal_approx(Color(0.1, 0.9, 0.5)))
	by_name["Size"].value = 15
	by_name["Thickness"].value = 3
	by_name["Gap"].value = 2
	check("size, thickness and gap apply right away", mod.arm == 15 and mod.thickness == 3 and mod.gap == 2)
	by_name["Opacity"].value = 40
	var hud_r: Control = mod.get_node(HUD + "/Reticle")
	var prev_r: Control = preview.get_node("Reticle")
	check("opacity applies to the crosshair and the preview", is_equal_approx(hud_r.modulate.a, 0.4)
		and is_equal_approx(prev_r.modulate.a, 0.4), "%s %s" % [hud_r.modulate.a, prev_r.modulate.a])
	toggles[1].button_pressed = false
	check("the outline toggle applies", not mod.outline)
	await process_frame  # redraws with the new look, no errors
	toggles[0].button_pressed = false
	check("turning it off hides the crosshair right away", not shown(mod))
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("crosshair", "show") == false
		and cfg.get_value("crosshair", "style") == "cross_dot" and cfg.get_value("crosshair", "color") == "custom"
		and cfg.get_value("crosshair", "size") == 15 and cfg.get_value("crosshair", "opacity") == 40
		and cfg.get_value("crosshair", "outline") == false)
	# A card shown by another instance: the running mod picks the change up from the file.
	var other: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	other._mod_settings(box2, Hood.new())
	var t2 := box2.find_children("*", "CheckBox", true, false)
	var p2 := box2.find_children("*", "OptionButton", true, false)
	check("a new card shows the saved choices", not t2[0].button_pressed and not t2[1].button_pressed
		and p2[0].get_item_text(p2[0].selected) == "Cross + Dot" and p2[1].get_item_text(p2[1].selected) == "Custom")
	t2[0].button_pressed = true
	p2[0].select(1)
	p2[0].item_selected.emit(1)
	ticks(mod, 20)
	check("the running crosshair follows changes made on another card", shown(mod) and mod.style == "dot"
		and is_equal_approx(hud_r.modulate.a, 0.4))
	box.free()  # the first card closes: its preview goes with it
	mod._apply_settings()
	check("a closed card's preview is let go of safely", true)
	other.free()
	write_settings("")
	await cleanup()
