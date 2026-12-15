extends Node

## Street Shots: a screenshot key.
##
## Press the key (F9 unless you pick another in the settings card) and the
## game picture is saved as a PNG in the game's user folder
## (user:// = %APPDATA%\Godot\app_userdata\HOOD):
##   street_shots/screenshots/shot_2026-12-15_14-03-22.png
## A second shot in the same second gets _2, _3 and so on: a file is never
## overwritten.
##
## Hiding the HUD: for the shot, every visible CanvasLayer (layer 0 and up) and
## every visible top-level Control of the game window is hidden, the picture
## is read two frames later, and exactly those nodes are shown again. They are
## also shown again if the mod is turned off mid-shot, and a shot that takes
## more than a second is given up. Background layers (negative layer numbers),
## in-world screens (SubViewports) and pop-up windows are left alone.
##
## The key is read in _input as a plain key press (no InputMap action, so it
## cannot clash with the game's bindings, and the event is not consumed). Key
## repeat is ignored and there is a short cooldown between shots.
## Only your own PC changes (client mod).

const SETTINGS_PATH := "user://mod_settings/street_shots.cfg"
const SHOTS_DIR := "user://street_shots/screenshots"
const PREFIX := "shot_"
const COOLDOWN_MS := 750
const HIDE_FRAMES := 2         # frames between hiding the HUD and reading the picture
const GIVE_UP_MS := 1000       # a shot still waiting after this is abandoned
const WATCH_SECONDS := 1.0     # re-check the settings file this often
const KEY_NAMES := ["F6", "F7", "F8", "F9", "F10", "F11", "Print Screen"]
const KEY_CODES := [KEY_F6, KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_F11, KEY_PRINT]
const SCALES := [100, 50]
const SCALE_NAMES := ["100% (full size)", "50% (half size)"]

var hood
var mod_id := "street_shots"
var key_name := "F9"
var hide_hud := true
var scale_percent := 100
var toast := true

## Opens a folder in the file manager. A variable so the tests can swap it.
var opener: Callable = func(path: String) -> void: OS.shell_open(path)

var _running := false
var _last_shot_ms := -COOLDOWN_MS * 10
var _pending := false          # a shot is waiting for its frames
var _frames_left := 0
var _started_ms := 0
var _hidden := []              # the nodes we hid for the current shot
var _timer: Timer
var _settings_seen := ""       # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_running = true
	process_mode = Node.PROCESS_MODE_ALWAYS  # shots work in pause menus too
	set_process(false)
	_load_settings()
	_timer = Timer.new()
	_timer.name = "ShotsWatch"
	_timer.wait_time = WATCH_SECONDS
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.timeout.connect(_reload_if_changed)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Shots ready (key %s)" % key_name, mod_id)


## Turning the mod off (or quitting) mid-shot shows the HUD again.
func _exit_tree() -> void:
	_pending = false
	restore_ui()


func _input(event: InputEvent) -> void:
	if not _running:
		return
	if is_shot_key(event, key_code(key_name)):
		start_shot()


## Whether `event` is a fresh press (not a repeat) of `code`.
static func is_shot_key(event: InputEvent, code: int) -> bool:
	if not (event is InputEventKey):
		return false
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return false
	return k.keycode == code or k.physical_keycode == code


## The Godot key code for a name in KEY_NAMES (F9 for an unknown name).
static func key_code(name: String) -> int:
	var i := KEY_NAMES.find(name)
	return KEY_CODES[i] if i >= 0 else KEY_F9


## Starts a shot. Returns false while one is under way or during the cooldown.
func start_shot() -> bool:
	var now := Time.get_ticks_msec()
	if _pending or now - _last_shot_ms < COOLDOWN_MS:
		return false
	_last_shot_ms = now
	_started_ms = now
	_pending = true
	_frames_left = 1
	if hide_hud:
		_hidden = hide_ui(get_tree().root if is_inside_tree() else null)
		if not _hidden.is_empty():
			_frames_left = HIDE_FRAMES
	set_process(true)
	return true


func _process(_delta: float) -> void:
	if not _pending:
		set_process(false)
		return
	if Time.get_ticks_msec() - _started_ms > GIVE_UP_MS:
		_pending = false
		set_process(false)
		restore_ui()
		_report("Street Shots: the shot took too long and was skipped", 2)
		return
	_frames_left -= 1
	if _frames_left > 0:
		return
	finish_shot()


## Reads the picture, shows the HUD again and saves. Returns the saved path,
## or "" if nothing was saved.
func finish_shot() -> String:
	_pending = false
	set_process(false)
	var img := grab_picture()
	restore_ui()  # before anything else can go wrong
	if img == null:
		_report("Street Shots: could not read the game picture", 3)
		return ""
	return deliver(img)


## The game window's picture, or null (no window, or a renderer without one,
## such as headless mode).
func grab_picture() -> Image:
	if not is_inside_tree() or DisplayServer.get_name() == "headless":
		return null
	var vp := get_tree().root
	if vp == null:
		return null
	var tex := vp.get_texture()
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	return img


## Scales, saves and reports a picture. Returns the saved path or "".
func deliver(img: Image) -> String:
	if img == null or img.is_empty():
		_report("Street Shots: could not read the game picture", 3)
		return ""
	var shot := scaled(img, scale_percent)
	var path := save_shot(shot, SHOTS_DIR, file_stamp(Time.get_datetime_dict_from_system()))
	if path == "":
		_report("Street Shots: could not save the picture (see mods_log.txt)", 3)
		return ""
	if hood != null:
		hood.log_info("Street Shots: saved " + path, mod_id)
	if toast:
		_toast("Screenshot saved: " + path.get_file(), 1)
	return path


## A copy of `img` at `percent` of its size (at least 1x1). 100 gives a copy
## of the same size.
static func scaled(img: Image, percent: int) -> Image:
	var out := img.duplicate() as Image
	if percent >= 100 or percent <= 0:
		return out
	var w := maxi(1, img.get_width() * percent / 100)
	var h := maxi(1, img.get_height() * percent / 100)
	out.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return out


## "2026-12-15_14-03-22" for a Time datetime dictionary.
static func file_stamp(dt: Dictionary) -> String:
	return "%04d-%02d-%02d_%02d-%02d-%02d" % [int(dt.get("year", 0)), int(dt.get("month", 0)),
		int(dt.get("day", 0)), int(dt.get("hour", 0)), int(dt.get("minute", 0)), int(dt.get("second", 0))]


## A path in `dir` for `stamp` that no file has yet: shot_<stamp>.png, then
## shot_<stamp>_2.png, _3 and so on.
static func unique_path(dir: String, stamp: String) -> String:
	var base := dir.path_join(PREFIX + stamp)
	var path := base + ".png"
	var n := 2
	while FileAccess.file_exists(path):
		path = "%s_%d.png" % [base, n]
		n += 1
	return path


## Saves `img` as a new PNG in `dir`. Returns its path, or "" on failure.
func save_shot(img: Image, dir: String, stamp: String) -> String:
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK and not DirAccess.dir_exists_absolute(dir):
		_log("Street Shots: could not make %s (error %d)" % [dir, err])
		return ""
	var path := unique_path(dir, stamp)
	err = img.save_png(path)
	if err != OK:
		_log("Street Shots: could not save %s (error %d)" % [path, err])
		return ""
	return path


## Hides the visible HUD under `root` and returns what it hid. Only nodes of
## root's own window count: CanvasLayers with a layer of 0 or more (a layer
## decides for everything on it, so a background layer keeps its Controls),
## and top-level Controls on the window's own canvas (not inside another
## CanvasItem or any CanvasLayer).
static func hide_ui(root: Node) -> Array:
	var hidden := []
	if root == null:
		return hidden
	var vp: Viewport = root as Viewport if root is Viewport else root.get_viewport()
	for n in root.find_children("*", "CanvasLayer", true, false):
		var layer := n as CanvasLayer
		if layer.visible and layer.layer >= 0 and layer.get_viewport() == vp:
			layer.visible = false
			hidden.append(layer)
	for n in root.find_children("*", "Control", true, false):
		var c := n as Control
		if c.visible and not (c.get_parent() is CanvasItem) and c.get_viewport() == vp \
				and not _in_canvas_layer(c):
			c.visible = false
			hidden.append(c)
	return hidden


## Whether `node` is drawn on a CanvasLayer (one between it and its window).
static func _in_canvas_layer(node: Node) -> bool:
	var p := node.get_parent()
	while p != null and not (p is Viewport):
		if p is CanvasLayer:
			return true
		p = p.get_parent()
	return false


## Shows again everything hide_ui hid for this shot (nodes since freed are
## skipped). Safe to call any number of times.
func restore_ui() -> void:
	for n in _hidden:
		if is_instance_valid(n):
			n.visible = true
	_hidden = []


func _report(msg: String, kind: int) -> void:
	_log(msg)
	_toast(msg, kind)


func _toast(msg: String, kind: int) -> void:
	if hood != null and hood.get("ui") != null:
		hood.ui.toast(msg, kind)


func _log(msg: String) -> void:
	if hood != null:
		hood.log_info(msg, mod_id)


## Opens the screenshots folder (made first if needed). Returns its full path.
func open_folder() -> String:
	DirAccess.make_dir_recursive_absolute(SHOTS_DIR)
	var full := ProjectSettings.globalize_path(SHOTS_DIR)
	opener.call(full)
	return full


func _reload_if_changed() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	if FileAccess.get_file_as_string(SETTINGS_PATH) != _settings_seen:
		_load_settings()


# Settings card in the MODS window.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var key_row := HBoxContainer.new()
	var key_label := Label.new()
	key_label.text = "Screenshot key"
	var key_pick := OptionButton.new()
	for n in KEY_NAMES:
		key_pick.add_item(n)
	key_pick.select(maxi(KEY_NAMES.find(key_name), 0))
	key_row.add_child(key_label)
	key_row.add_child(key_pick)
	box.add_child(key_row)
	var hide_box := CheckBox.new()
	hide_box.text = "Hide the HUD in screenshots"
	hide_box.button_pressed = hide_hud
	box.add_child(hide_box)
	var size_row := HBoxContainer.new()
	var size_label := Label.new()
	size_label.text = "Image size"
	var size_pick := OptionButton.new()
	for n in SCALE_NAMES:
		size_pick.add_item(n)
	size_pick.select(maxi(SCALES.find(scale_percent), 0))
	size_row.add_child(size_label)
	size_row.add_child(size_pick)
	box.add_child(size_row)
	var note := CheckBox.new()
	note.text = "Show a message after each screenshot"
	note.button_pressed = toast
	box.add_child(note)
	var open := Button.new()
	open.text = "Open screenshots folder"
	box.add_child(open)
	key_pick.item_selected.connect(func(i: int) -> void:
		key_name = KEY_NAMES[clampi(i, 0, KEY_NAMES.size() - 1)]
		_save_settings())
	hide_box.toggled.connect(func(v: bool) -> void:
		hide_hud = v
		_save_settings())
	size_pick.item_selected.connect(func(i: int) -> void:
		scale_percent = SCALES[clampi(i, 0, SCALES.size() - 1)]
		_save_settings())
	note.toggled.connect(func(v: bool) -> void:
		toast = v
		_save_settings())
	open.pressed.connect(func() -> void:
		open_folder())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	var k := String(cfg.get_value("shots", "key", "F9"))
	key_name = k if k in KEY_NAMES else "F9"
	hide_hud = bool(cfg.get_value("shots", "hide_hud", true))
	var s := int(cfg.get_value("shots", "scale", 100))
	scale_percent = s if s in SCALES else 100
	toast = bool(cfg.get_value("shots", "toast", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("shots", "key", key_name)
	cfg.set_value("shots", "hide_hud", hide_hud)
	cfg.set_value("shots", "scale", scale_percent)
	cfg.set_value("shots", "toast", toast)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		_log("Street Shots: could not save settings (error %d)" % err)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
