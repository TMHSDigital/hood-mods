extends SceneTree
# Headless tests for street_shots/main.gd with a fake `hood` API and fake HUD
# nodes. Headless Godot draws no picture, so saving is tested with synthetic
# Images and the real key-to-file path is checked to fail safely.
# Run by tests/test_street_shots.py, which copies this file and main.gd into
# a temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_shots.cfg"
const SHOTS := "user://street_shots/screenshots"
const SCRATCH := "user://scratch_shots"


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


func files_in(dir: String) -> PackedStringArray:
	return DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray()


func clear_dir(dir: String) -> void:
	for f in files_in(dir):
		DirAccess.remove_absolute(dir.path_join(f))


func start_mod(hood = null) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood if hood != null else Hood.new(), {"id": "street_shots"})
	_nodes.append(mod)
	return mod


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	_nodes.append(n)
	return n


func key(code: int, pressed := true, echo := false, physical := false) -> InputEventKey:
	var e := InputEventKey.new()
	if physical:
		e.physical_keycode = code
	else:
		e.keycode = code
	e.pressed = pressed
	e.echo = echo
	return e


func picture(w: int, h: int, color: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img


## Fake game HUD: what should be hidden for a shot and what should not.
func fake_hud() -> Dictionary:
	var hud := {}
	var world := add(Node3D.new())
	hud.layer = add(CanvasLayer.new())                 # visible HUD layer: hidden
	hud.layer.layer = 3
	hud.in_layer = add(Label.new(), hud.layer)         # under the layer: left to it
	hud.off_layer = add(CanvasLayer.new())             # already hidden: untouched
	hud.off_layer.visible = false
	hud.back = add(CanvasLayer.new())                  # background layer: untouched
	hud.back.layer = -1
	hud.backdrop = add(ColorRect.new(), hud.back)      # a background picture: untouched
	hud.panel = add(Control.new(), world)              # top-level UI: hidden
	hud.child = add(Button.new(), hud.panel)           # inside it: left to it
	hud.off_panel = add(Control.new())                 # already hidden: untouched
	hud.off_panel.visible = false
	var sub := add(SubViewport.new())
	hud.screen = add(Control.new(), sub)               # an in-world screen: untouched
	return hud


func hud_state(hud: Dictionary) -> String:
	var parts := []
	for k in ["layer", "in_layer", "off_layer", "back", "backdrop", "panel", "child", "off_panel", "screen"]:
		parts.append("%s=%s" % [k, hud[k].visible])
	return " ".join(parts)


func hud_as_before(hud: Dictionary) -> bool:
	return hud.layer.visible and hud.in_layer.visible and not hud.off_layer.visible \
		and hud.back.visible and hud.backdrop.visible and hud.panel.visible and hud.child.visible \
		and not hud.off_panel.visible and hud.screen.visible


func cleanup() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	await process_frame


func _run() -> void:
	await process_frame
	write_settings("")
	clear_dir(SHOTS)
	await _structure()
	await _keys()
	await _input_and_cooldown()
	await _naming()
	await _scaling()
	await _deliver()
	await _hide_and_restore()
	await _cleanup_on_exit()
	await _give_up()
	await _headless_shot()
	await _settings()
	await _card()
	clear_dir(SHOTS)
	clear_dir(SCRATCH)
	write_settings("")
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _structure() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("defaults: F9, hide the HUD, full size, a message",
		mod.key_name == "F9" and mod.hide_hud and mod.scale_percent == 100 and mod.toast)
	var t = mod.get_node_or_null("ShotsWatch")
	check("the settings file is watched once a second on a Timer", t is Timer and is_equal_approx(t.wait_time, 1.0))
	check("start is logged with the key", hood.logs.has("Street Shots ready (key F9)"), str(hood.logs))
	check("nothing runs every frame until a shot", not mod.is_processing())
	check("no InputMap action is added", not InputMap.has_action("street_shots")
		and InputMap.get_actions().filter(func(a): return String(a).contains("shot")).is_empty())
	await cleanup()


func _keys() -> void:
	var mod: Node = mod_script.new()
	check("a fresh F9 press counts", mod.is_shot_key(key(KEY_F9), KEY_F9))
	check("a physical F9 press counts", mod.is_shot_key(key(KEY_F9, true, false, true), KEY_F9))
	check("key repeat (echo) is ignored", not mod.is_shot_key(key(KEY_F9, true, true), KEY_F9))
	check("a key release is ignored", not mod.is_shot_key(key(KEY_F9, false), KEY_F9))
	check("another key is ignored", not mod.is_shot_key(key(KEY_F8), KEY_F9))
	var click := InputEventMouseButton.new()
	click.pressed = true
	check("a mouse click is ignored", not mod.is_shot_key(click, KEY_F9))
	check("key names map to keys", mod.key_code("F6") == KEY_F6 and mod.key_code("F11") == KEY_F11
		and mod.key_code("Print Screen") == KEY_PRINT and mod.key_code("nonsense") == KEY_F9)
	mod.free()


func _input_and_cooldown() -> void:
	write_settings("")
	var mod := start_mod()
	mod.hide_hud = false
	mod._input(key(KEY_F8))
	check("a different key starts nothing", not mod._pending)
	mod._input(key(KEY_F9, true, true))
	check("a repeat of the key starts nothing", not mod._pending)
	mod._input(key(KEY_F9))
	check("the key starts a shot", mod._pending and mod.is_processing())
	mod.finish_shot()
	check("(setup) the shot is done", not mod._pending)
	mod._input(key(KEY_F9))
	check("pressing again within the cooldown starts nothing", not mod._pending)
	mod._last_shot_ms -= 1000
	mod._input(key(KEY_F9))
	check("after the cooldown it works again", mod._pending)
	check("a second start while a shot is under way is refused", not mod.start_shot())
	mod.finish_shot()
	mod.key_name = "F6"
	mod._last_shot_ms -= 1000
	mod._input(key(KEY_F9))
	check("with F6 picked, F9 does nothing", not mod._pending)
	mod._input(key(KEY_F6))
	check("and F6 takes the shot", mod._pending)
	mod.finish_shot()
	await cleanup()


func _naming() -> void:
	var mod: Node = mod_script.new()
	var stamp: String = mod.file_stamp({"year": 2026, "month": 3, "day": 7, "hour": 9, "minute": 5, "second": 2})
	check("timestamp is zero-padded and file-name safe", stamp == "2026-03-07_09-05-02", stamp)
	clear_dir(SCRATCH)
	var first: String = mod.unique_path(SCRATCH, stamp)
	check("first name is shot_<stamp>.png", first == SCRATCH + "/shot_2026-03-07_09-05-02.png", first)
	var a: String = mod.save_shot(picture(4, 4, Color.RED), SCRATCH, stamp)
	var b: String = mod.save_shot(picture(4, 4, Color.BLUE), SCRATCH, stamp)
	var c: String = mod.save_shot(picture(4, 4, Color.GREEN), SCRATCH, stamp)
	check("the same second never overwrites: _2, then _3",
		a == first and b == SCRATCH + "/shot_2026-03-07_09-05-02_2.png"
		and c == SCRATCH + "/shot_2026-03-07_09-05-02_3.png", "%s %s %s" % [a, b, c])
	var back := Image.load_from_file(a)
	check("the first file still holds the first picture", back != null and back.get_pixel(0, 0).is_equal_approx(Color.RED))
	check("save_shot makes the folder if it is missing", DirAccess.dir_exists_absolute(SCRATCH))
	mod.free()


func _scaling() -> void:
	var mod: Node = mod_script.new()
	var img := picture(64, 40, Color(0.2, 0.4, 0.6))
	var half: Image = mod.scaled(img, 50)
	check("50% halves both sides", half.get_width() == 32 and half.get_height() == 20,
		"%dx%d" % [half.get_width(), half.get_height()])
	check("and keeps the colours", half.get_pixel(5, 5).is_equal_approx(img.get_pixel(5, 5)))
	var full: Image = mod.scaled(img, 100)
	full.set_pixel(0, 0, Color.BLACK)
	check("100% is a same-size copy and the original is untouched",
		full.get_size() == img.get_size() and not img.get_pixel(0, 0).is_equal_approx(Color.BLACK))
	var tiny: Image = mod.scaled(picture(1, 1, Color.WHITE), 50)
	var odd: Image = mod.scaled(picture(5, 3, Color.WHITE), 50)
	check("tiny and odd sizes round down, never below 1x1",
		tiny.get_size() == Vector2i(1, 1) and odd.get_size() == Vector2i(2, 1), "%s %s" % [tiny.get_size(), odd.get_size()])
	mod.free()


func _deliver() -> void:
	write_settings("")
	clear_dir(SHOTS)
	var hood := Hood.new()
	var mod := start_mod(hood)
	mod.scale_percent = 50
	var path: String = mod.deliver(picture(40, 20, Color.YELLOW))
	var saved := Image.load_from_file(path) if path != "" else null
	check("a picture is saved in user://street_shots/screenshots",
		path.begins_with(SHOTS + "/shot_") and path.ends_with(".png") and FileAccess.file_exists(path), path)
	check("at the chosen size", saved != null and saved.get_size() == Vector2i(20, 10),
		str(saved.get_size()) if saved != null else "null")
	check("the message names the file", hood.ui.toasts.size() == 1
		and hood.ui.toasts[0][0] == "Screenshot saved: " + path.get_file() and hood.ui.toasts[0][1] == 1, str(hood.ui.toasts))
	check("the save is logged", hood.logs.has("Street Shots: saved " + path), str(hood.logs))
	var again: String = mod.deliver(picture(40, 20, Color.YELLOW))
	check("a second shot gets its own file", again != "" and again != path and FileAccess.file_exists(path))
	mod.toast = false
	hood.ui.toasts.clear()
	mod.deliver(picture(8, 8, Color.WHITE))
	check("with messages off there is no message", hood.ui.toasts.is_empty(), str(hood.ui.toasts))
	mod.toast = true
	check("no picture: nothing saved", mod.deliver(null) == "" and mod.deliver(Image.new()) == "")
	check("and an error message even with messages off or on", hood.ui.toasts.size() == 2
		and hood.ui.toasts[0][1] == 3, str(hood.ui.toasts))
	clear_dir(SHOTS)
	await cleanup()


func _hide_and_restore() -> void:
	write_settings("")
	var mod := start_mod()
	var hud := fake_hud()
	check("(setup) fake HUD", hud_as_before(hud), hud_state(hud))
	check("start a shot", mod.start_shot())
	check("the visible HUD layer and top-level UI are hidden",
		not hud.layer.visible and not hud.panel.visible, hud_state(hud))
	check("their children, background layers, in-world screens and hidden UI are not touched",
		hud.in_layer.visible and hud.child.visible and hud.back.visible and hud.backdrop.visible
		and hud.screen.visible
		and not hud.off_layer.visible and not hud.off_panel.visible, hud_state(hud))
	check("exactly two nodes were hidden", mod._hidden.size() == 2, str(mod._hidden.size()))
	mod._process(0.016)
	check("one frame later it still waits", mod._pending and not hud.layer.visible)
	mod._process(0.016)
	check("two frames later the shot is done", not mod._pending and not mod.is_processing())
	check("and exactly what was visible before is visible again", hud_as_before(hud), hud_state(hud))
	# A hidden node freed by the game mid-shot is skipped on restore.
	mod._last_shot_ms -= 1000
	mod.start_shot()
	hud.panel.free()
	mod.finish_shot()
	check("a node freed mid-shot is skipped and the rest restored", hud.layer.visible and mod._hidden.is_empty())
	# Hiding off: nothing changes.
	mod.hide_hud = false
	mod._last_shot_ms -= 1000
	mod.start_shot()
	check("with hiding off nothing is hidden", hud.layer.visible and mod._hidden.is_empty() and mod._frames_left == 1)
	mod.finish_shot()
	check("restore can run any number of times", (func():
		mod.restore_ui()
		mod.restore_ui()
		return true).call())
	await cleanup()


func _cleanup_on_exit() -> void:
	write_settings("")
	var mod := start_mod()
	var hud := fake_hud()
	mod.start_shot()
	check("(setup) HUD hidden mid-shot", not hud.layer.visible and not hud.panel.visible)
	root.remove_child(mod)  # the mod being turned off
	check("turning the mod off mid-shot shows the HUD again", hud_as_before(hud), hud_state(hud))
	check("and drops the shot", not mod._pending)
	root.add_child(mod)
	await process_frame
	check("nothing is left hidden on the next frames", hud_as_before(hud), hud_state(hud))
	await cleanup()


func _give_up() -> void:
	write_settings("")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var hud := fake_hud()
	mod.start_shot()
	mod._started_ms -= 2000
	mod._process(0.016)
	check("a shot stuck for over a second is given up and the HUD shown",
		not mod._pending and hud_as_before(hud), hud_state(hud))
	check("with a warning", hood.ui.toasts.size() == 1 and hood.ui.toasts[0][1] == 2, str(hood.ui.toasts))
	await cleanup()


func _headless_shot() -> void:
	write_settings("")
	clear_dir(SHOTS)
	var hood := Hood.new()
	var mod := start_mod(hood)
	var hud := fake_hud()
	check("headless: no picture to read, and no crash", mod.grab_picture() == null)
	mod._input(key(KEY_F9))
	for i in 4:
		await process_frame
	check("the real key-to-file path runs over real frames and finishes", not mod._pending)
	check("the HUD is back", hud_as_before(hud), hud_state(hud))
	check("no file was written and an error message was shown",
		files_in(SHOTS).is_empty() and hood.ui.toasts.size() == 1
		and hood.ui.toasts[0][1] == 3, str(hood.ui.toasts))
	await cleanup()


func _settings() -> void:
	write_settings("")
	var mod := start_mod()
	mod.key_name = "Print Screen"
	mod.hide_hud = false
	mod.scale_percent = 50
	mod.toast = false
	mod._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved to user://mod_settings/street_shots.cfg", cfg.load(SETTINGS) == OK
		and cfg.get_value("shots", "key") == "Print Screen" and cfg.get_value("shots", "hide_hud") == false
		and cfg.get_value("shots", "scale") == 50 and cfg.get_value("shots", "toast") == false)
	await cleanup()
	mod = start_mod()
	check("a new instance loads them", mod.key_name == "Print Screen" and not mod.hide_hud
		and mod.scale_percent == 50 and not mod.toast)
	write_settings("[shots]\nkey=\"F13\"\nhide_hud=true\nscale=75\ntoast=true\n")
	mod._reload_if_changed()
	check("the running mod picks up a changed file", mod.hide_hud and mod.toast)
	check("an unknown key or size falls back to F9 and 100%", mod.key_name == "F9" and mod.scale_percent == 100,
		"%s %s" % [mod.key_name, mod.scale_percent])
	write_settings("not a config file [[[")
	var fresh: Node = start_mod()
	check("an unreadable settings file keeps the defaults", fresh.key_name == "F9" and fresh.hide_hud
		and fresh.scale_percent == 100 and fresh.toast)
	write_settings("")
	await cleanup()


func _card() -> void:
	write_settings("")
	var mod := start_mod()
	var box := VBoxContainer.new()
	add(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	var picks := box.find_children("*", "OptionButton", true, false)
	var buttons := box.find_children("*", "Button", true, false).filter(
		func(b): return not (b is CheckBox) and not (b is OptionButton))
	check("card: a key picker (F9), a size picker (100%), two toggles (on) and an open button",
		picks.size() == 2 and picks[0].item_count == 7 and picks[0].get_item_text(picks[0].selected) == "F9"
		and picks[1].item_count == 2 and picks[1].selected == 0
		and toggles.size() == 2 and toggles[0].button_pressed and toggles[1].button_pressed
		and buttons.size() == 1 and buttons[0].text == "Open screenshots folder",
		"picks=%d toggles=%d buttons=%d" % [picks.size(), toggles.size(), buttons.size()])
	if picks.size() != 2 or toggles.size() != 2 or buttons.size() != 1:
		await cleanup()
		return
	check("the key list is F6 to F11 and Print Screen",
		range(7).map(func(i): return picks[0].get_item_text(i)) == ["F6", "F7", "F8", "F9", "F10", "F11", "Print Screen"])
	picks[0].select(1)
	picks[0].item_selected.emit(1)
	picks[1].select(1)
	picks[1].item_selected.emit(1)
	toggles[0].button_pressed = false
	toggles[1].button_pressed = false
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("shots", "key") == "F7"
		and cfg.get_value("shots", "scale") == 50 and cfg.get_value("shots", "hide_hud") == false
		and cfg.get_value("shots", "toast") == false)
	check("and apply to this instance", mod.key_name == "F7" and mod.scale_percent == 50
		and not mod.hide_hud and not mod.toast)
	# A card shown by another instance: the running mod picks the change up from the file.
	var other: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	add(box2)
	other._mod_settings(box2, Hood.new())
	var p2 := box2.find_children("*", "OptionButton", true, false)
	var t2 := box2.find_children("*", "CheckBox", true, false)
	check("a new card shows the saved choices", p2[0].get_item_text(p2[0].selected) == "F7"
		and p2[1].selected == 1 and not t2[0].button_pressed and not t2[1].button_pressed)
	p2[0].select(6)
	p2[0].item_selected.emit(6)
	mod._reload_if_changed()
	check("the running mod follows changes made on another card", mod.key_name == "Print Screen")
	mod._input(key(KEY_PRINT))
	check("and the new key takes shots", mod._pending)
	mod.finish_shot()
	var opened := []
	mod.opener = func(p): opened.append(p)
	DirAccess.remove_absolute(SHOTS)
	buttons[0].pressed.emit()
	check("Open screenshots folder makes the folder and opens its full path",
		opened.size() == 1 and opened[0] == ProjectSettings.globalize_path(SHOTS)
		and DirAccess.dir_exists_absolute(SHOTS), str(opened))
	other.free()
	write_settings("")
	await cleanup()
