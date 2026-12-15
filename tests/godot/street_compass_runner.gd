extends SceneTree
# Headless tests for street_compass/main.gd with a fake `hood` API. Builds a
# Camera3D turned to known headings, then calls the mod's update (_tick)
# directly and reads the HUD it built.
# Run by tests/test_street_compass.py, which copies this file and main.gd into
# a temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_compass.cfg"
const HALF := 180.0  # half the strip width in pixels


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
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_compass"})
	mod.get_node("CompassTick").stop()  # the runner calls _tick itself
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


## A current camera turned `yaw` radians about +Y (Godot's own rotation: a
## positive yaw turns from -Z towards -X), tilted `pitch` radians.
func camera(yaw := 0.0, pitch := 0.0, parent: Node = null) -> Camera3D:
	var c := Camera3D.new()
	add(c, parent)
	c.rotation = Vector3(pitch, yaw, 0)
	c.current = true
	return c


func shown(mod: Node) -> bool:
	return mod.get_node("StreetCompassHUD").visible


func degrees(mod: Node) -> Label:
	return mod.get_node("StreetCompassHUD/Panel/Box/Degrees")


func panel(mod: Node) -> Control:
	return mod.get_node("StreetCompassHUD/Panel")


func mark(mod: Node, name: String) -> Control:
	return mod.get_node("StreetCompassHUD/Panel/Box/Strip/" + name)


## Where a mark's centre is, in pixels right of the centre needle.
func mark_x(mod: Node, name: String) -> float:
	var m := mark(mod, name)
	return m.position.x + m.size.x / 2.0 - HALF


func ticks(mod: Node, n: int) -> void:
	for i in n:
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
	await _structure()
	await _no_camera()
	await _headings()
	await _strip()
	await _pitch()
	await _settings()
	await _positions()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _structure() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("the HUD is a CanvasLayer with a strip and a degrees Label, built in code",
		mod.get_node_or_null("StreetCompassHUD") is CanvasLayer
		and mod.get_node_or_null("StreetCompassHUD/Panel/Box/Strip") is Control
		and mod.get_node_or_null("StreetCompassHUD/Panel/Box/Degrees") is Label)
	var names := []
	for n in ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]:
		var m = mod.get_node_or_null("StreetCompassHUD/Panel/Box/Strip/Mark_" + n)
		if m is Label and m.text == n:
			names.append(n)
	check("the strip has all eight compass points", names.size() == 8, str(names))
	var tick_count := 0
	for d in range(0, 360, 15):
		if d % 45 != 0 and mod.get_node_or_null("StreetCompassHUD/Panel/Box/Strip/Tick_%d" % d) is ColorRect:
			tick_count += 1
	check("and a small tick every 15 degrees between them", tick_count == 16, str(tick_count))
	var t = mod.get_node_or_null("CompassTick")
	check("updates run twenty times a second on a Timer", t is Timer and is_equal_approx(t.wait_time, 0.05))
	check("start is logged", hood.logs.has("Street Compass ready"), str(hood.logs))
	await cleanup()


func _no_camera() -> void:
	write_settings("")
	var mod := start_mod()
	ticks(mod, 3)
	check("no camera: the compass is hidden", not shown(mod))
	var c := camera()
	ticks(mod, 1)
	check("an active camera shows it", shown(mod))
	c.current = false
	ticks(mod, 1)
	check("no current camera: hidden again", not shown(mod))
	c.current = true
	ticks(mod, 1)
	check("(setup) shown again", shown(mod))
	c.free()
	ticks(mod, 2)
	check("the camera being freed hides it, and nothing goes wrong", not shown(mod))
	var loose: Node = mod_script.new()  # never added to the tree
	loose._tick()
	check("an update outside the tree does nothing", loose.active_camera() == null)
	loose.free()
	await cleanup()


func _headings() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera()
	var want := [[0.0, "000°"], [-PI / 2, "090°"], [PI, "180°"], [PI / 2, "270°"],
		[-PI / 4, "045°"], [deg_to_rad(-123.4), "123°"], [deg_to_rad(0.4), "000°"]]
	for w in want:
		c.rotation.y = w[0]
		ticks(mod, 1)
		check("yaw %.2f rad reads %s" % [w[0], w[1]], degrees(mod).text == w[1], degrees(mod).text)
	check("-Z is north, +X east (static heading_of)",
		is_equal_approx(mod.heading_of(Basis.looking_at(Vector3(0, 0, -1))), 0.0)
		and is_equal_approx(mod.heading_of(Basis.looking_at(Vector3(1, 0, 0))), 90.0)
		and is_equal_approx(mod.heading_of(Basis.looking_at(Vector3(0, 0, 1))), 180.0)
		and is_equal_approx(mod.heading_of(Basis.looking_at(Vector3(-1, 0, 0))), 270.0))
	# A camera on a turned parent: the global heading counts.
	c.free()
	var car := Node3D.new()
	add(car)
	car.rotation.y = -PI / 2  # faces east
	var mounted := camera(0.0, 0.0, car)
	ticks(mod, 1)
	check("a camera on a turned parent uses its global heading", degrees(mod).text == "090°", degrees(mod).text)
	mounted.rotation.y = PI / 2  # turned back to north on the parent
	ticks(mod, 1)
	check("and follows the camera turning on it", degrees(mod).text == "000°", degrees(mod).text)
	await cleanup()


func _strip() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera()
	ticks(mod, 1)
	check("facing north: N is under the needle", absf(mark_x(mod, "Mark_N")) < 0.5 and mark(mod, "Mark_N").visible,
		str(mark_x(mod, "Mark_N")))
	check("E is 90 degrees right (180 px), W 90 left",
		absf(mark_x(mod, "Mark_E") - 180) < 0.5 and absf(mark_x(mod, "Mark_W") + 180) < 0.5,
		"%s %s" % [mark_x(mod, "Mark_E"), mark_x(mod, "Mark_W")])
	check("S (behind you) is hidden", not mark(mod, "Mark_S").visible)
	check("the tick at 15 degrees is 30 px right", absf(mark_x(mod, "Tick_15") - 30) < 0.5, str(mark_x(mod, "Tick_15")))
	c.rotation.y = PI / 2  # face west
	ticks(mod, 1)
	check("facing west: W centred, N 90 degrees to the right",
		absf(mark_x(mod, "Mark_W")) < 0.5 and absf(mark_x(mod, "Mark_N") - 180) < 0.5,
		"%s %s" % [mark_x(mod, "Mark_W"), mark_x(mod, "Mark_N")])
	c.rotation.y = deg_to_rad(10)  # heading 350
	ticks(mod, 1)
	check("at 350 degrees N wraps round to 20 px right, NW to 70 px left",
		absf(mark_x(mod, "Mark_N") - 20) < 0.5 and absf(mark_x(mod, "Mark_NW") + 70) < 0.5,
		"%s %s" % [mark_x(mod, "Mark_N"), mark_x(mod, "Mark_NW")])
	check("marks fade towards the ends",
		mark(mod, "Mark_N").modulate.a > mark(mod, "Mark_NE").modulate.a)
	check("(static) offset_px wraps across north", is_equal_approx(mod.offset_px(10, 350), 40.0)
		and is_equal_approx(mod.offset_px(350, 10), -40.0))
	await cleanup()


func _pitch() -> void:
	write_settings("")
	var mod := start_mod()
	var c := camera(-PI / 2, -0.6)  # east, looking down a little
	ticks(mod, 1)
	check("looking down at an angle: pitch is ignored", degrees(mod).text == "090°", degrees(mod).text)
	c.rotation = Vector3(0.5, PI, 0.3)  # south, looking up, rolled
	ticks(mod, 1)
	check("looking up and rolled: still the flat heading", degrees(mod).text == "180°", degrees(mod).text)
	c.rotation = Vector3(-PI / 2, 0, 0)  # straight down
	ticks(mod, 1)
	check("looking straight down keeps the last heading", degrees(mod).text == "180°", degrees(mod).text)
	await cleanup()


func _settings() -> void:
	write_settings("")
	var mod := start_mod()
	check("defaults: shown, top, with degrees", mod.show_hud and mod.edge == "top" and mod.show_degrees)
	mod.show_hud = false
	mod.edge = "bottom"
	mod.show_degrees = false
	mod._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved to user://mod_settings/street_compass.cfg", cfg.load(SETTINGS) == OK
		and cfg.get_value("compass", "show") == false and cfg.get_value("compass", "position") == "bottom"
		and cfg.get_value("compass", "degrees") == false)
	await cleanup()
	mod = start_mod()
	check("a new instance loads them", not mod.show_hud and mod.edge == "bottom" and not mod.show_degrees)
	check("degrees off: the degrees line is hidden", not degrees(mod).visible)
	camera()
	ticks(mod, 2)
	check("show off: hidden even with a camera", not shown(mod))
	write_settings("[compass]\nshow=true\nposition=\"middle\"\ndegrees=true\n")
	ticks(mod, 20)  # the running mod re-reads its settings once a second
	check("the running mod picks up a changed file", shown(mod) and degrees(mod).visible)
	check("an unknown position falls back to top", mod.edge == "top", mod.edge)
	write_settings("not a config file [[[")
	var fresh: Node = start_mod()
	check("an unreadable settings file keeps the defaults", fresh.show_hud and fresh.edge == "top" and fresh.show_degrees)
	write_settings("")
	await cleanup()


func _positions() -> void:
	for edge in ["top", "bottom"]:
		write_settings("[compass]\nshow=true\nposition=\"%s\"\ndegrees=true\n" % edge)
		var mod := start_mod()
		var p := panel(mod)
		var top: bool = edge == "top"
		var margin_ok := absf((p.offset_top if top else -p.offset_bottom) - 16) < 0.5
		var centred := absf(p.offset_left + p.offset_right) < 1.0
		check("position %s: centred, anchored there, 16 px in" % edge,
			p.anchor_left == 0.5 and p.anchor_right == 0.5 and p.anchor_top == (0.0 if top else 1.0)
			and p.anchor_bottom == (0.0 if top else 1.0) and margin_ok and centred
			and p.grow_horizontal == Control.GROW_DIRECTION_BOTH,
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
	check("card has a show toggle and a degrees toggle (both on) and a position picker (top)",
		toggles.size() == 2 and toggles[0].button_pressed and toggles[1].button_pressed and picks.size() == 1
		and picks[0].item_count == 2 and picks[0].get_item_text(picks[0].selected) == "Top of the screen",
		"toggles=%d picks=%d" % [toggles.size(), picks.size()])
	if toggles.size() != 2 or picks.size() != 1:
		await cleanup()
		return
	camera()
	ticks(mod, 1)
	picks[0].select(1)
	picks[0].item_selected.emit(1)
	check("picking the bottom moves the HUD right away", panel(mod).anchor_top == 1.0)
	toggles[1].button_pressed = false
	check("turning degrees off hides them right away", not degrees(mod).visible)
	toggles[0].button_pressed = false
	check("turning it off hides the HUD right away", not shown(mod))
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("compass", "show") == false
		and cfg.get_value("compass", "position") == "bottom" and cfg.get_value("compass", "degrees") == false)
	# A card shown by another instance: the running mod picks the change up from the file.
	var other: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	other._mod_settings(box2, Hood.new())
	var t2 := box2.find_children("*", "CheckBox", true, false)
	var p2 := box2.find_children("*", "OptionButton", true, false)
	check("a new card shows the saved choices", not t2[0].button_pressed and not t2[1].button_pressed
		and p2[0].get_item_text(p2[0].selected) == "Bottom of the screen")
	t2[0].button_pressed = true
	t2[1].button_pressed = true
	p2[0].select(0)
	p2[0].item_selected.emit(0)
	ticks(mod, 20)
	check("the running HUD follows changes made on another card", shown(mod)
		and degrees(mod).visible and panel(mod).anchor_top == 0.0)
	other.free()
	write_settings("")
	await cleanup()
