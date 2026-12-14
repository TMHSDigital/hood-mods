extends Node

## Custom Graffiti: put your own art on the town's graffiti spots.
##
## Files live in the game's user folder (user:// = %APPDATA%\Godot\app_userdata\HOOD):
##   graffiti/_originals/<name>.png  each graffiti design the game uses, saved the
##                                   first time you see it (for size and reference)
##   graffiti/<name>.png             your art for that design
##   graffiti/_everywhere.png        your art for every design you haven't made
##                                   your own version of
## Saving a file updates the walls within a second. Only your own screen changes.

const GAME_DIR := "res://assets/Community/Graffiti/"
const ROOT_DIR := "user://graffiti"
const ORIGINALS_DIR := "user://graffiti/_originals"
const EVERYWHERE := "_everywhere"
const SETTINGS_PATH := "user://mod_settings/custom_graffiti.cfg"
const MAX_SIZE := 4096
const WATCH_SECONDS := 1.0
const ORIGINAL := "custom_graffiti_original"  # node meta: what we replaced
const HELP := """Custom Graffiti
===============
_originals/ has every graffiti design you have walked past, as the game draws it.
1. Make your art as a PNG with a transparent background. Use the same size as
   the original (open it to check), or at least the same shape, or it stretches.
2. Save it here, named after the design it replaces:
     graffiti/tuffd.png         replaces the "tuffd" design
     graffiti/_everywhere.png   goes on every design you haven't replaced
3. The walls update within a second. Delete a file to get the original back.
"""

var hood
var mod_id := "custom_graffiti"
var enabled := true
var save_originals := true
var watch_changes := true
var _textures := {}  # path -> [stamp, ImageTexture]
var _reported := {}
var _stamps := {}
var _saved := {}     # design name -> true once its original is saved


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_write_help()
	_stamps = _scan()
	var timer := Timer.new()
	timer.name = "WatchGraffiti"
	timer.wait_time = WATCH_SECONDS
	timer.timeout.connect(_poll_changes)
	add_child(timer)
	timer.start()
	get_tree().node_added.connect(_on_node_added)
	reload.call_deferred()
	hood.log_info("Custom Graffiti ready", mod_id)


func _on_node_added(node: Node) -> void:
	if node is Decal or node is Sprite3D or node is MeshInstance3D:
		# Scripts often pick the graffiti in _ready, which runs after this signal.
		_apply_node.call_deferred(node)


## The graffiti design a texture shows ("tuffd"), or "" if it isn't graffiti.
static func design_of(tex) -> String:
	if not (tex is Texture2D):
		return ""
	var path: String = tex.resource_path
	if not path.begins_with(GAME_DIR) or path.get_extension().to_lower() not in ["png", "jpg", "jpeg", "webp"]:
		return ""
	return path.get_file().get_basename()


## Where a node shows a texture: [getter, setter] pairs for each slot.
func _slots(node: Node) -> Array:
	var slots := []
	if node is Decal:
		slots.append([func(): return node.texture_albedo, func(t): node.texture_albedo = t, "decal"])
	elif node is Sprite3D:
		slots.append([func(): return node.texture, func(t): node.texture = t, "sprite"])
	elif node is MeshInstance3D and node.mesh != null:
		for i in node.mesh.get_surface_count():
			slots.append([func(): return node.get_active_material(i), func(m): node.set_surface_override_material(i, m), "surface%d" % i])
	return slots


func _apply_node(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return
	_restore(node)
	for slot in _slots(node):
		var current = slot[0].call()
		var design := _design_in(current)
		if design == "":
			continue
		if save_originals and not _saved.has(design):
			_save_original(design, _texture_in(current))
			_saved[design] = true
		if not enabled:
			continue
		var art := _art_for(design)
		if art == null:
			continue
		var originals: Dictionary = node.get_meta(ORIGINAL, {})
		originals[slot[2]] = current
		node.set_meta(ORIGINAL, originals)
		slot[1].call(_with_texture(current, art))


func _restore(node: Node) -> void:
	if not node.has_meta(ORIGINAL):
		return
	var originals: Dictionary = node.get_meta(ORIGINAL)
	for slot in _slots(node):
		if originals.has(slot[2]):
			slot[1].call(originals[slot[2]])
	node.remove_meta(ORIGINAL)


## The graffiti texture inside a slot's value (a texture, or a material using one).
static func _texture_in(value) -> Texture2D:
	if value is Texture2D:
		return value
	if value is BaseMaterial3D:
		return value.albedo_texture
	if value is ShaderMaterial and value.shader != null:
		for u in value.shader.get_shader_uniform_list():
			var t = value.get_shader_parameter(u.name)
			if t is Texture2D and design_of(t) != "":
				return t
	return null


static func _design_in(value) -> String:
	return design_of(_texture_in(value))


## A copy of the slot's value with the art in place of the graffiti texture.
static func _with_texture(value, art: Texture2D):
	if value is Texture2D:
		return art
	var copy: Material = value.duplicate()
	if copy is BaseMaterial3D:
		copy.albedo_texture = art
	elif copy is ShaderMaterial:
		for u in copy.shader.get_shader_uniform_list():
			var t = copy.get_shader_parameter(u.name)
			if t is Texture2D and design_of(t) != "":
				copy.set_shader_parameter(u.name, art)
	return copy


## The player's art for a design: its own file, else _everywhere.png, else null.
func _art_for(design: String) -> Texture2D:
	for name in [design, EVERYWHERE]:
		var path := "%s/%s.png" % [ROOT_DIR, name]
		if FileAccess.file_exists(path):
			return _texture(path)
	return null


func _texture(path: String) -> ImageTexture:
	var stamp := _stamp(path)
	if _textures.has(path) and _textures[path][0] == stamp:
		return _textures[path][1]
	_textures.erase(path)
	var img := Image.new()
	if img.load(path) != OK or img.is_empty():
		_problem("can't read %s (save it as PNG)" % path)
		return null
	if img.get_width() > MAX_SIZE or img.get_height() > MAX_SIZE:
		_problem("%s is larger than %dx%d" % [path, MAX_SIZE, MAX_SIZE])
		return null
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_textures[path] = [stamp, tex]
	return tex


func _save_original(design: String, tex: Texture2D) -> void:
	var path := "%s/%s.png" % [ORIGINALS_DIR, design]
	if tex == null or FileAccess.file_exists(path):
		return
	var img := tex.get_image()
	if img == null:
		return
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	DirAccess.make_dir_recursive_absolute(ORIGINALS_DIR)
	if img.save_png(path) != OK:
		_problem("couldn't save %s" % path)


func _graffiti_nodes() -> Array:
	var found := []
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_meta(ORIGINAL) or _slots(n).any(func(s): return _design_in(s[0].call()) != ""):
			found.append(n)
		stack.append_array(n.get_children())
	return found


func reload() -> void:
	_load_settings()
	_reported.clear()
	_textures.clear()
	for n in _graffiti_nodes():
		_apply_node(n)


func _poll_changes() -> void:
	if not watch_changes or not enabled or not is_inside_tree():
		return
	var now := _scan()
	if now == _stamps:
		return
	_stamps = now
	reload()
	if hood != null:
		hood.ui.toast("Custom Graffiti: walls updated", 0)


func _scan() -> Dictionary:
	var found := {}
	var d := DirAccess.open(ROOT_DIR)
	if d == null:
		return found
	for f in d.get_files():
		if f.get_extension().to_lower() == "png":
			var path := "%s/%s" % [ROOT_DIR, f]
			found[path] = _stamp(path)
	return found


static func _stamp(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	var size := f.get_length() if f != null else -1
	return "%d:%d" % [FileAccess.get_modified_time(path), size]


func _problem(msg: String) -> void:
	if _reported.has(msg):
		return
	_reported[msg] = true
	if hood != null:
		hood.log_info("Custom Graffiti: " + msg, mod_id)
		hood.ui.toast("Custom Graffiti: " + msg, 2)


func _write_help() -> void:
	DirAccess.make_dir_recursive_absolute(ORIGINALS_DIR)
	var path := ROOT_DIR + "/README.txt"
	if not FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string(HELP)


# Settings card in the MODS window.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var toggles := [
		["Show my graffiti", "enabled"],
		["Save the original designs I walk past", "save_originals"],
		["Update the walls as soon as I save a file", "watch_changes"],
	]
	for t in toggles:
		var cb := CheckBox.new()
		cb.text = t[0]
		var key: String = t[1]
		cb.button_pressed = get(key)
		cb.toggled.connect(func(v: bool) -> void:
			set(key, v)
			_save_settings())
		box.add_child(cb)
	var row := HBoxContainer.new()
	var open := Button.new()
	open.text = "Open graffiti folder"
	open.pressed.connect(func() -> void:
		_write_help()
		OS.shell_open(ProjectSettings.globalize_path(ROOT_DIR)))
	var again := Button.new()
	again.text = "Reload graffiti"
	again.pressed.connect(func() -> void:
		if is_inside_tree():
			reload())
	row.add_child(open)
	row.add_child(again)
	box.add_child(row)


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	enabled = bool(cfg.get_value("graffiti", "enabled", true))
	save_originals = bool(cfg.get_value("graffiti", "save_originals", true))
	watch_changes = bool(cfg.get_value("graffiti", "watch_changes", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("graffiti", "enabled", enabled)
	cfg.set_value("graffiti", "save_originals", save_originals)
	cfg.set_value("graffiti", "watch_changes", watch_changes)
	if cfg.save(SETTINGS_PATH) != OK and hood != null:
		hood.log_info("Custom Graffiti: could not save settings", mod_id)
