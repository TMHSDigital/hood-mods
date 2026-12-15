extends Node

## Street Crosshair: a custom crosshair in the centre of your screen.
##
## Plain Godot, no game assets and no image files: the crosshair is drawn with
## code (rectangles and circles) on a CanvasLayer of the mod's own. Nothing of
## the game's HUD is touched. Only your own screen changes (client mod).
##
## Styles: Cross, Dot, Circle, Cross + Dot and T-shape. The arm length (size),
## line thickness, gap from the centre, opacity, colour and an optional dark
## outline are all settings; shapes_for() gives the shapes in pixels around the
## centre, and the HUD and the settings card's preview both draw from it.
##
## When it shows, checked twenty times a second (see should_show()):
## - never without an active Camera3D (a menu, a loading screen);
## - with "Hide when the mouse is free" (on by default), not while the mouse
##   pointer is visible (Input.mouse_mode VISIBLE or CONFINED) or the game is
##   paused: menus, the phone, the MODS window;
## - with "Only on foot" (on by default), not while you drive (see driving()).
##
## Driving, in order:
## 1. The local player (from hood.player_ready, or the only node in a
##    local_player / player group) says so: a true is_driving / driving /
##    in_vehicle / is_in_vehicle property, or a vehicle / current_vehicle
##    property holding a node. If it has one of those and none is set, you are
##    on foot.
## 2. A vehicle (any VehicleBody3D, or a node in a vehicle/vehicles/car/cars
##    group, the same rule as the other mods here) says the local player drives
##    it: a true is_player_driving / player_driving / player_controlled /
##    is_player_controlled property, or a driver / player / occupant property
##    holding the local player node.
## 3. The active camera or the local player node is inside a vehicle's tree.
## 4. The local player node is hidden and within SEAT_RADIUS of a vehicle
##    (games often hide the character while it sits in a car).
##
## Turning the mod off (it leaves the tree) frees the HUD and disconnects from
## the scene tree; turning it back on builds the HUD again.

const SETTINGS_PATH := "user://mod_settings/street_crosshair.cfg"
const TICK_SECONDS := 0.05         # 20 checks a second, not every frame
const SETTINGS_EVERY := 20         # re-check the settings file once a second
const HUD_NAME := "StreetCrosshairHUD"
const LAYER := 60
const OUTLINE := 1.0               # pixels of dark outline around every shape
const SEAT_RADIUS := 4.0           # metres from a vehicle's origin to its seats
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const DRIVING_FLAGS := ["is_player_driving", "player_driving", "player_controlled", "is_player_controlled"]
const DRIVER_PROPS := ["driver", "player", "occupant"]
const PLAYER_FLAGS := ["is_driving", "driving", "in_vehicle", "is_in_vehicle"]
const PLAYER_VEHICLE_PROPS := ["vehicle", "current_vehicle"]
const PLAYER_GROUPS := ["local_player", "player"]

const STYLES := ["cross", "dot", "circle", "cross_dot", "t_shape"]
const STYLE_NAMES := ["Cross", "Dot", "Circle", "Cross + Dot", "T-shape"]
const COLORS := ["white", "green", "red", "cyan", "yellow", "magenta", "custom"]
const COLOR_NAMES := ["White", "Green", "Red", "Cyan", "Yellow", "Magenta", "Custom"]
const COLOR_VALUES := {
	"white": Color(1, 1, 1),
	"green": Color(0.2, 1.0, 0.3),
	"red": Color(1.0, 0.2, 0.2),
	"cyan": Color(0.2, 0.9, 1.0),
	"yellow": Color(1.0, 0.9, 0.2),
	"magenta": Color(1.0, 0.3, 0.9),
}

const DEFAULT_STYLE := "cross"
const DEFAULT_COLOR := "white"
const DEFAULT_CUSTOM := Color(1.0, 0.5, 0.1)
const DEFAULT_SIZE := 8            # arm length in pixels
const DEFAULT_THICKNESS := 2
const DEFAULT_GAP := 4
const DEFAULT_OPACITY := 90        # percent
const MIN_SIZE := 2
const MAX_SIZE := 40
const MIN_THICKNESS := 1
const MAX_THICKNESS := 8
const MIN_GAP := 0
const MAX_GAP := 20
const MIN_OPACITY := 10
const MAX_OPACITY := 100
const PREVIEW_SIZE := Vector2(140, 140)


## Draws the crosshair centred in its own rect, from a mod instance's settings.
class Reticle extends Control:
	var source  # the mod instance whose settings are drawn

	func _draw() -> void:
		if source != null:
			source.paint(self, (size / 2.0).floor())


var hood
var mod_id := "street_crosshair"
var enabled := true
var style := DEFAULT_STYLE
var color_id := DEFAULT_COLOR
var custom_color := DEFAULT_CUSTOM
var arm := DEFAULT_SIZE
var thickness := DEFAULT_THICKNESS
var gap := DEFAULT_GAP
var opacity := DEFAULT_OPACITY
var outline := true
var foot_only := true
var hide_with_mouse := true

var _layer: CanvasLayer
var _reticle: Reticle
var _preview                  # the card's preview Reticle (freed with the card)
var _timer: Timer
var _player: Node             # the local player, from hood.player_ready
var _bodies := {}             # instance id -> VehicleBody3D seen entering the tree
var _ticks := 0
var _ready_done := false      # _mod_init ran
var _settings_seen := ""    # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	if hood != null and hood.has_signal("player_ready"):
		hood.player_ready.connect(_on_player_ready)
	_timer = Timer.new()
	_timer.name = "CrosshairTick"
	_timer.wait_time = TICK_SECONDS
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS  # keeps checking while paused, to hide
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	_ready_done = true
	_attach()
	if hood != null:
		hood.log_info("Street Crosshair ready", mod_id)


func _enter_tree() -> void:
	if _ready_done:
		_attach()  # turned back on


func _exit_tree() -> void:
	remove_all()


## Builds the HUD and starts watching the scene tree (once).
func _attach() -> void:
	if not is_inside_tree():
		return
	if _layer == null:
		_build_hud()
	var tree := get_tree()
	if not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)
		_scan_bodies()


## Takes away everything the mod added outside its own node: the HUD layer and
## the scene tree connection.
func remove_all() -> void:
	if _layer != null:
		if is_instance_valid(_layer):
			_layer.queue_free()  # the node is busy leaving the tree, so not free() now
		_layer = null
		_reticle = null
	var tree := get_tree()
	if tree != null and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)
	_bodies.clear()


func _on_player_ready(player) -> void:
	if player is Node:
		_player = player


func _on_node_added(node: Node) -> void:
	if node is VehicleBody3D:
		_bodies[node.get_instance_id()] = node


func _scan_bodies() -> void:
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		_on_node_added(n)
		stack.append_array(n.get_children())


# --- Drawing ------------------------------------------------------------------

## The colour the crosshair is drawn in (alpha 1; opacity is applied apart).
func line_color() -> Color:
	if color_id == "custom":
		return Color(custom_color.r, custom_color.g, custom_color.b)
	return COLOR_VALUES.get(color_id, COLOR_VALUES[DEFAULT_COLOR])


## The shapes of a crosshair, in pixels around the centre (0, 0):
## {"rect": Rect2} for a line, {"dot": radius} for a filled circle and
## {"ring": [radius, width]} for a circle outline.
static func shapes_for(style_id: String, size_px: float, thick: float, gap_px: float) -> Array:
	var out := []
	var half := thick / 2.0
	if style_id in ["cross", "cross_dot", "t_shape"]:
		out.append({"rect": Rect2(gap_px, -half, size_px, thick)})              # right
		out.append({"rect": Rect2(-gap_px - size_px, -half, size_px, thick)})   # left
		out.append({"rect": Rect2(-half, gap_px, thick, size_px)})              # down
		if style_id != "t_shape":
			out.append({"rect": Rect2(-half, -gap_px - size_px, thick, size_px)})  # up
	if style_id in ["dot", "cross_dot"]:
		out.append({"dot": maxf(thick, 1.0)})
	if style_id == "circle":
		out.append({"ring": [maxf(gap_px + size_px / 2.0, thick), thick]})
	return out


## Draws the crosshair on `canvas` around `centre`: the dark outline first, then
## the colour on top. Opacity is the canvas's modulate (see _apply_look), so
## the outline never shows through the lines.
func paint(canvas: CanvasItem, centre: Vector2) -> void:
	var shapes := shapes_for(style, arm, thickness, gap)
	if outline:
		for s in shapes:
			_draw_shape(canvas, centre, s, Color(0, 0, 0), OUTLINE)
	for s in shapes:
		_draw_shape(canvas, centre, s, line_color(), 0.0)


static func _draw_shape(canvas: CanvasItem, centre: Vector2, s: Dictionary, color: Color, grow: float) -> void:
	if s.has("rect"):
		var r: Rect2 = s["rect"]
		canvas.draw_rect(Rect2(r.position + centre, r.size).grow(grow), color)
	elif s.has("dot"):
		canvas.draw_circle(centre, float(s["dot"]) + grow, color, true, -1.0, true)
	elif s.has("ring"):
		var ring: Array = s["ring"]
		canvas.draw_arc(centre, float(ring[0]), 0.0, TAU, 48, color, float(ring[1]) + grow * 2.0, true)


## Applies opacity to a reticle and asks it to draw again.
func _apply_look(r) -> void:
	if r != null and is_instance_valid(r):
		r.modulate.a = opacity / 100.0
		r.queue_redraw()


func _build_hud() -> void:
	_layer = CanvasLayer.new()
	_layer.name = HUD_NAME
	_layer.layer = LAYER
	_layer.visible = false
	_reticle = Reticle.new()
	_reticle.name = "Reticle"
	_reticle.source = self
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reticle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(_reticle)
	add_child(_layer)
	_apply_settings()


# --- When to show ---------------------------------------------------------------

## Whether the crosshair shows, from what the game is doing right now.
static func should_show(on: bool, has_camera: bool, mouse_free: bool, paused: bool,
		is_driving: bool, only_on_foot: bool, hide_for_mouse: bool) -> bool:
	if not on or not has_camera:
		return false
	if hide_for_mouse and (mouse_free or paused):
		return false
	if only_on_foot and is_driving:
		return false
	return true


## The camera the game is drawing with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## Whether the mouse pointer can be seen (a menu or window wants it).
static func mouse_is_free() -> bool:
	return Input.mouse_mode == Input.MOUSE_MODE_VISIBLE or Input.mouse_mode == Input.MOUSE_MODE_CONFINED


func _local_player() -> Node:
	if is_instance_valid(_player) and _player.is_inside_tree():
		return _player
	for g in PLAYER_GROUPS:
		var nodes := get_tree().get_nodes_in_group(g)
		if nodes.size() == 1:  # several players (co-op): can't tell which is us
			return nodes[0]
	return null


func _vehicles() -> Array:
	var found := {}
	for id in _bodies.keys():
		var v = _bodies[id]
		if is_instance_valid(v) and v.is_inside_tree():
			found[id] = v
		else:
			_bodies.erase(id)
	for g in VEHICLE_GROUPS:
		for v in get_tree().get_nodes_in_group(g):
			if v is Node3D:
				found[v.get_instance_id()] = v
	return found.values()


## true: the player node says it is in a vehicle; false: it says it isn't;
## null: it doesn't say.
static func _player_says(player: Node):
	if player == null:
		return null
	var says = null
	for p in PLAYER_FLAGS:
		if p in player:
			if bool(player.get(p)):
				return true
			says = false
	for p in PLAYER_VEHICLE_PROPS:
		if p in player:
			var v = player.get(p)
			if v is Node and is_instance_valid(v):
				return true
			says = false
	return says


static func _vehicle_says(vehicle: Node, player: Node) -> bool:
	for p in DRIVING_FLAGS:
		if p in vehicle and bool(vehicle.get(p)):
			return true
	for p in DRIVER_PROPS:
		if p in vehicle:
			var who = vehicle.get(p)
			if who is Node and is_instance_valid(who) and player != null and who == player:
				return true
	return false


## Whether the local player is driving (or riding in) a vehicle. See the notes
## at the top.
func driving() -> bool:
	if not is_inside_tree():
		return false
	var player := _local_player()
	var says = _player_says(player)
	if says != null:
		return says
	var camera := active_camera()
	for v in _vehicles():
		if _vehicle_says(v, player):
			return true
		if camera != null and v.is_ancestor_of(camera):
			return true
		if player != null and v.is_ancestor_of(player):
			return true
		if player is Node3D and player.is_inside_tree() and not player.is_visible_in_tree() \
				and player.global_position.distance_to(v.global_position) <= SEAT_RADIUS:
			return true
	return false


func _tick() -> void:
	_ticks += 1
	if _ticks % SETTINGS_EVERY == 0:
		_reload_if_changed()
	if _layer == null:
		return
	var has_camera := active_camera() != null
	var drive := enabled and has_camera and foot_only and driving()  # only worked out when it matters
	_layer.visible = should_show(enabled, has_camera, mouse_is_free(),
		is_inside_tree() and get_tree().paused, drive, foot_only, hide_with_mouse)


# --- Settings -------------------------------------------------------------------

## Applies changed settings to the running HUD and the card's preview (the card
## may belong to another instance of this script, so the running one also
## watches the file).
func _apply_settings() -> void:
	_apply_look(_reticle)
	_apply_look(_preview)
	if _layer != null and not enabled:
		_layer.visible = false


func _reload_if_changed() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	if FileAccess.get_file_as_string(SETTINGS_PATH) != _settings_seen:
		_load_settings()
		_apply_settings()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on := CheckBox.new()
	on.text = "Show the crosshair"
	on.button_pressed = enabled
	box.add_child(on)
	var style_pick := _choice(box, "Style", STYLE_NAMES, STYLES.find(style))
	var color_pick := _choice(box, "Colour", COLOR_NAMES, COLORS.find(color_id))
	var picker := ColorPickerButton.new()
	picker.name = "CustomColour"
	picker.color = custom_color
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(48, 0)
	picker.tooltip_text = "Custom colour"
	color_pick.get_parent().add_child(picker)
	var size_slider := _slider(box, "Size", MIN_SIZE, MAX_SIZE, arm, "%d px")
	var thick_slider := _slider(box, "Thickness", MIN_THICKNESS, MAX_THICKNESS, thickness, "%d px")
	var gap_slider := _slider(box, "Gap", MIN_GAP, MAX_GAP, gap, "%d px")
	var opacity_slider := _slider(box, "Opacity", MIN_OPACITY, MAX_OPACITY, opacity, "%d%%")
	var edge := CheckBox.new()
	edge.text = "Dark outline (easier to see on bright backgrounds)"
	edge.button_pressed = outline
	box.add_child(edge)
	var foot := CheckBox.new()
	foot.text = "Only on foot (hide while driving)"
	foot.button_pressed = foot_only
	box.add_child(foot)
	var mouse := CheckBox.new()
	mouse.text = "Hide when the mouse is free or a menu is open"
	mouse.button_pressed = hide_with_mouse
	box.add_child(mouse)
	box.add_child(_build_preview())
	var note := Label.new()
	note.text = "Only your screen changes. The game's own HUD is left as it is."
	box.add_child(note)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_changed())
	style_pick.item_selected.connect(func(i: int) -> void:
		style = STYLES[clampi(i, 0, STYLES.size() - 1)]
		_changed())
	color_pick.item_selected.connect(func(i: int) -> void:
		color_id = COLORS[clampi(i, 0, COLORS.size() - 1)]
		_changed())
	picker.color_changed.connect(func(c: Color) -> void:
		custom_color = Color(c.r, c.g, c.b)
		color_id = "custom"
		color_pick.select(COLORS.find("custom"))
		_changed())
	size_slider.value_changed.connect(func(v: float) -> void:
		arm = clampi(int(v), MIN_SIZE, MAX_SIZE)
		_changed())
	thick_slider.value_changed.connect(func(v: float) -> void:
		thickness = clampi(int(v), MIN_THICKNESS, MAX_THICKNESS)
		_changed())
	gap_slider.value_changed.connect(func(v: float) -> void:
		gap = clampi(int(v), MIN_GAP, MAX_GAP)
		_changed())
	opacity_slider.value_changed.connect(func(v: float) -> void:
		opacity = clampi(int(v), MIN_OPACITY, MAX_OPACITY)
		_changed())
	edge.toggled.connect(func(v: bool) -> void:
		outline = v
		_changed())
	foot.toggled.connect(func(v: bool) -> void:
		foot_only = v
		_changed())
	mouse.toggled.connect(func(v: bool) -> void:
		hide_with_mouse = v
		_changed())


## A dark square with the crosshair drawn live in its centre.
func _build_preview() -> Control:
	var frame := PanelContainer.new()
	frame.name = "Preview"
	frame.custom_minimum_size = PREVIEW_SIZE
	frame.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.35, 0.4, 0.45)  # mid grey-blue, so light and dark colours both show
	bg.set_corner_radius_all(6)
	frame.add_theme_stylebox_override("panel", bg)
	_preview = Reticle.new()
	_preview.name = "Reticle"
	_preview.source = self
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview.custom_minimum_size = PREVIEW_SIZE
	frame.add_child(_preview)
	_apply_look(_preview)
	return frame


func _choice(box, title: String, names: Array, selected: int) -> OptionButton:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	var pick := OptionButton.new()
	for n in names:
		pick.add_item(n)
	pick.select(maxi(selected, 0))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	return pick


## A labelled slider with its value shown next to it (`fmt` like "%d px").
func _slider(box, title: String, lo: int, hi: int, value: int, fmt: String) -> HSlider:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(80, 0)
	var slider := HSlider.new()
	slider.name = title
	slider.min_value = lo
	slider.max_value = hi
	slider.step = 1
	slider.value = value
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = fmt % value
	slider.value_changed.connect(func(v: float) -> void:
		shown.text = fmt % int(v))
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	return slider


func _changed() -> void:
	_save_settings()
	_apply_settings()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	enabled = bool(cfg.get_value("crosshair", "show", true))
	var s := String(cfg.get_value("crosshair", "style", DEFAULT_STYLE))
	style = s if s in STYLES else DEFAULT_STYLE
	var c := String(cfg.get_value("crosshair", "color", DEFAULT_COLOR))
	color_id = c if c in COLORS else DEFAULT_COLOR
	var html := String(cfg.get_value("crosshair", "custom", DEFAULT_CUSTOM.to_html(false)))
	custom_color = Color.from_string(html, DEFAULT_CUSTOM)
	custom_color.a = 1.0
	arm = clampi(int(cfg.get_value("crosshair", "size", DEFAULT_SIZE)), MIN_SIZE, MAX_SIZE)
	thickness = clampi(int(cfg.get_value("crosshair", "thickness", DEFAULT_THICKNESS)), MIN_THICKNESS, MAX_THICKNESS)
	gap = clampi(int(cfg.get_value("crosshair", "gap", DEFAULT_GAP)), MIN_GAP, MAX_GAP)
	opacity = clampi(int(cfg.get_value("crosshair", "opacity", DEFAULT_OPACITY)), MIN_OPACITY, MAX_OPACITY)
	outline = bool(cfg.get_value("crosshair", "outline", true))
	foot_only = bool(cfg.get_value("crosshair", "foot_only", true))
	hide_with_mouse = bool(cfg.get_value("crosshair", "hide_with_mouse", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("crosshair", "show", enabled)
	cfg.set_value("crosshair", "style", style)
	cfg.set_value("crosshair", "color", color_id)
	cfg.set_value("crosshair", "custom", custom_color.to_html(false))
	cfg.set_value("crosshair", "size", arm)
	cfg.set_value("crosshair", "thickness", thickness)
	cfg.set_value("crosshair", "gap", gap)
	cfg.set_value("crosshair", "opacity", opacity)
	cfg.set_value("crosshair", "outline", outline)
	cfg.set_value("crosshair", "foot_only", foot_only)
	cfg.set_value("crosshair", "hide_with_mouse", hide_with_mouse)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Crosshair: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
