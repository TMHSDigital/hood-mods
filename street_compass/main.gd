extends Node

## Street Compass: a compass strip that scrolls as you turn the camera.
##
## Plain Godot, no game assets: the HUD is a CanvasLayer with a strip of Labels
## and ColorRects, built in code. Twenty times a second the mod reads the
## active Camera3D's yaw and slides the marks so your heading sits under the
## centre needle, with the heading in degrees underneath if you want it.
## Only your own screen changes (client mod).
##
## Which way is north: the game world has no north of its own, so this mod
## treats -Z (Godot's "forward") as north and +X as east, like a map with -Z
## at the top. Headings count clockwise from north seen from above:
## facing -Z is 0 (N), +X is 90 (E), +Z is 180 (S) and -X is 270 (W).
##
## The heading is where the camera looks, flattened onto the ground (pitch and
## roll are ignored). Looking straight up or down there is no flat direction,
## so the last heading stays. With no active Camera3D (a menu, a loading
## screen) the strip hides.

const SETTINGS_PATH := "user://mod_settings/street_compass.cfg"
const TICK_SECONDS := 0.05         # 20 updates a second, not every frame
const SETTINGS_EVERY := 20         # re-check the settings file once a second
const STRIP_WIDTH := 360.0         # pixels
const STRIP_HEIGHT := 34.0
const PX_PER_DEG := 2.0            # so the strip shows 90 degrees either side
const TICK_EVERY := 15             # a small tick every 15 degrees between the names
const LABEL_WIDTH := 40.0
const MARGIN := 16
const NAMES := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]  # every 45 degrees from north
const POSITIONS := ["top", "bottom"]
const POSITION_NAMES := ["Top of the screen", "Bottom of the screen"]

var hood
var mod_id := "street_compass"
var show_hud := true
var edge := "top"           # "top" or "bottom" of the screen
var show_degrees := true

var _layer: CanvasLayer
var _panel: PanelContainer
var _strip: Control
var _degrees: Label
var _marks := {}              # degrees (int) -> the Control drawn for that mark
var _timer: Timer
var _heading := 0.0           # degrees at the last update
var _ticks := 0
var _settings_seen := ""    # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_build_hud()
	_timer = Timer.new()
	_timer.name = "CompassTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	if hood != null:
		hood.log_info("Street Compass ready", mod_id)


## The camera the game is drawing with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## Heading in degrees (0 up to 360, clockwise from -Z) of where a camera with
## this basis looks, or `fallback` when it looks straight up or down.
static func heading_of(basis: Basis, fallback := 0.0) -> float:
	var forward := -basis.z
	var flat := Vector2(forward.x, -forward.z)  # x: east, y: north
	if flat.length() < 0.001:
		return fallback
	return fposmod(rad_to_deg(atan2(flat.x, flat.y)), 360.0)


## "045°" for a heading in degrees.
static func heading_text(degrees: float) -> String:
	return "%03d°" % (roundi(degrees) % 360)


## How far right of the centre needle (in pixels; negative is left) the mark
## for `mark` degrees sits while facing `heading` degrees.
static func offset_px(mark: float, heading: float) -> float:
	return wrapf(mark - heading, -180.0, 180.0) * PX_PER_DEG


func _tick() -> void:
	_ticks += 1
	if _ticks % SETTINGS_EVERY == 0:
		_reload_if_changed()
	if _layer == null:
		return
	var camera := active_camera()
	if camera == null or not show_hud:
		_layer.visible = false
		return
	_heading = heading_of(camera.global_transform.basis, _heading)
	_draw_heading()
	_layer.visible = true


## Slides every mark to where it belongs for the current heading. Marks past
## either end are hidden, and they fade towards the ends.
func _draw_heading() -> void:
	var half := STRIP_WIDTH / 2.0
	for deg in _marks:
		var mark: Control = _marks[deg]
		var x := offset_px(deg, _heading)
		mark.visible = absf(x) <= half
		mark.position.x = half + x - mark.size.x / 2.0
		mark.modulate.a = clampf(1.25 - absf(x) / half, 0.3, 1.0)
	_degrees.text = heading_text(_heading)


func _build_hud() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "StreetCompassHUD"
	_layer.layer = 50
	_layer.visible = false
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.5)
	style.set_corner_radius_all(8)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	_panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.name = "Box"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	_strip = Control.new()
	_strip.name = "Strip"
	_strip.custom_minimum_size = Vector2(STRIP_WIDTH, STRIP_HEIGHT)
	_strip.clip_contents = true
	_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for deg in range(0, 360, TICK_EVERY):
		if deg % 45 == 0:
			var name_label := _label("Mark_" + NAMES[int(deg / 45.0)], NAMES[int(deg / 45.0)], 22 if deg % 90 == 0 else 16)
			name_label.size = Vector2(LABEL_WIDTH, STRIP_HEIGHT - 6)
			name_label.position.y = 6
			if deg == 0:
				name_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3))
			_add_mark(deg, name_label)
		else:
			var tick := ColorRect.new()
			tick.name = "Tick_%d" % deg
			tick.color = Color(1, 1, 1, 0.8)
			tick.size = Vector2(2, 8)
			tick.position.y = STRIP_HEIGHT - 12
			tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_add_mark(deg, tick)
	var needle := ColorRect.new()
	needle.name = "Needle"
	needle.color = Color(1.0, 0.78, 0.2)
	needle.size = Vector2(2, 8)
	needle.position = Vector2(STRIP_WIDTH / 2.0 - 1.0, 0)
	needle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_strip.add_child(needle)
	box.add_child(_strip)
	_degrees = _label("Degrees", heading_text(0.0), 18)
	box.add_child(_degrees)
	_panel.add_child(box)
	_layer.add_child(_panel)
	add_child(_layer)
	_draw_heading()
	_apply_settings()


func _label(node_name: String, text: String, font_size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
	return label


func _add_mark(deg: int, mark: Control) -> void:
	_strip.add_child(mark)
	_marks[deg] = mark


## Puts the panel at the top or bottom centre, MARGIN pixels from the edge.
func _place() -> void:
	if _panel == null:
		return
	var preset := Control.PRESET_CENTER_BOTTOM if edge == "bottom" else Control.PRESET_CENTER_TOP
	_panel.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, MARGIN)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN if edge == "bottom" else Control.GROW_DIRECTION_END


## Applies changed settings to a running HUD (the card may belong to another
## instance of this script, so the running one also watches the file).
func _apply_settings() -> void:
	if _degrees != null:
		_degrees.visible = show_degrees
	if _panel != null:
		_panel.reset_size()  # shrink when the degrees line goes away
	_place()
	if _layer != null and not show_hud:
		_layer.visible = false


func _reload_if_changed() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	if FileAccess.get_file_as_string(SETTINGS_PATH) != _settings_seen:
		_load_settings()
		_apply_settings()


# Settings card in the MODS window.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Show the compass"
	on.button_pressed = show_hud
	box.add_child(on)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Position"
	var pick := OptionButton.new()
	for n in POSITION_NAMES:
		pick.add_item(n)
	pick.select(maxi(POSITIONS.find(edge), 0))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	var deg := CheckBox.new()
	deg.text = "Show the heading in degrees"
	deg.button_pressed = show_degrees
	box.add_child(deg)
	on.toggled.connect(func(v: bool) -> void:
		show_hud = v
		_changed())
	pick.item_selected.connect(func(i: int) -> void:
		edge = POSITIONS[clampi(i, 0, POSITIONS.size() - 1)]
		_changed())
	deg.toggled.connect(func(v: bool) -> void:
		show_degrees = v
		_changed())


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	show_hud = bool(cfg.get_value("compass", "show", true))
	var p := String(cfg.get_value("compass", "position", "top"))
	edge = p if p in POSITIONS else "top"
	show_degrees = bool(cfg.get_value("compass", "degrees", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("compass", "show", show_hud)
	cfg.set_value("compass", "position", edge)
	cfg.set_value("compass", "degrees", show_degrees)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Compass: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
