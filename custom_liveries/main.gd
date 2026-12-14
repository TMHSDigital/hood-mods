extends Node

## Custom Liveries: paint your own vehicle skins.
##
## Files live in the game's user folder (user:// = %APPDATA%\Godot\app_userdata\HOOD):
##   liveries/_templates/<vehicle>/<part>.png  the original texture of each paintable
##                                             part, exported the first time that
##                                             vehicle model is seen
##   liveries/<vehicle>/<part>.png             your skin for that part (same layout
##                                             as its template)
##   liveries/<vehicle>/<part>.color           a paint colour instead: "#1e90ff" tints
##                                             the part, "#1e90ff flat" paints it solid
## Saving a file updates the vehicles in game within a second (live reload).
## Only your own screen changes (client mod).

const ROOT_DIR := "user://liveries"
const TEMPLATES_DIR := "user://liveries/_templates"
const SETTINGS_PATH := "user://mod_settings/custom_liveries.cfg"
const VEHICLE_GROUPS := ["vehicle", "vehicles", "car", "cars"]
const MAX_SIZE := 4096
const WATCH_SECONDS := 1.0
const ORIGINAL := "custom_liveries_original_%d"  # mesh meta: material before we changed it
const HELP := """Custom Liveries
===============
Templates of every vehicle you have seen are in _templates/<vehicle>/.
1. Copy a template PNG into a folder named after the vehicle, here:
   liveries/<vehicle>/<part>.png  (keep the file name)
2. Paint over it in any image editor and save it as PNG.
3. Save it. The game picks up the change within a second.

For a plain colour instead of a skin, make a text file next to it:
   liveries/<vehicle>/<part>.color   containing   #1e90ff
That tints the part and keeps its details. Write "#1e90ff flat" for a solid colour.
Delete a file to get the original paint back.
"""

var hood
var mod_id := "custom_liveries"
var enabled := true
var export_templates := true
var watch_changes := true
var _exported := {}  # vehicle model -> true, once its templates are written
var _textures := {}  # skin path -> [file stamp, ImageTexture], so spawns don't re-read files
var _reported := {}  # problems already shown since the last reload
var _stamps := {}    # livery file path -> stamp, for live reload


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_write_help()
	_stamps = _scan()
	var timer := Timer.new()
	timer.name = "WatchLiveries"
	timer.wait_time = WATCH_SECONDS
	timer.timeout.connect(_poll_changes)
	add_child(timer)
	timer.start()
	get_tree().node_added.connect(_on_node_added)
	for node in _all_vehicles():
		_apply_vehicle.call_deferred(node)
	hood.log_info("Custom Liveries ready", mod_id)


func _on_node_added(node: Node) -> void:
	if is_vehicle(node):
		# Children enter the tree after the vehicle root; wait for them.
		_apply_vehicle.call_deferred(node)


static func is_vehicle(node: Node) -> bool:
	if node is VehicleBody3D:
		return true
	for g in VEHICLE_GROUPS:
		if node.is_in_group(g):
			return true
	return false


func _all_vehicles() -> Array:
	var found := []
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if is_vehicle(n):
			found.append(n)
		stack.append_array(n.get_children())
	return found


## The vehicle model's folder name: its scene file name ("sedan" for
## res://vehicles/sedan.tscn), or else its node name without trailing numbers.
static func model_name(vehicle: Node) -> String:
	var base := vehicle.scene_file_path.get_file().get_basename()
	if base == "":
		# Engine-made names look like "@Sedan@12" (or "_Sedan_12"): drop the
		# separators and the instance number.
		base = String(vehicle.name).replace("@", " ").rstrip("0123456789_ ").lstrip("_ ")
	return _clean(base.to_lower())


## A part is one surface of one mesh: "<path from the vehicle, dots for slashes>_s<surface>".
static func part_name(vehicle: Node, mesh: MeshInstance3D, surface: int) -> String:
	var rel := String(vehicle.get_path_to(mesh)).replace("/", ".")
	return "%s_s%d" % [_clean(rel), surface]


static func _clean(s: String) -> String:
	var out := ""
	for ch in s:
		out += ch if (ch.is_valid_identifier() or ch.is_valid_int() or ch in ".-") else "_"
	return out if out != "" else "vehicle"


func _parts(vehicle: Node) -> Array:
	var parts := []
	for mesh in vehicle.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			parts.append([mesh, i])
	return parts


func _apply_vehicle(vehicle: Node) -> void:
	if not is_instance_valid(vehicle) or not vehicle.is_inside_tree():
		return
	var model := model_name(vehicle)
	_restore(vehicle)
	if export_templates and not _exported.has(model):
		_export_templates(vehicle, model)
		_exported[model] = true
	if not enabled:
		return
	for p in _parts(vehicle):
		var mesh: MeshInstance3D = p[0]
		var i: int = p[1]
		var base := "%s/%s/%s" % [ROOT_DIR, model, part_name(vehicle, mesh, i)]
		if FileAccess.file_exists(base + ".png"):
			_apply_skin(mesh, i, base + ".png")
		elif FileAccess.file_exists(base + ".color"):
			_apply_colour(mesh, i, base + ".color")


func _restore(vehicle: Node) -> void:
	for p in _parts(vehicle):
		var mesh: MeshInstance3D = p[0]
		var key: String = ORIGINAL % p[1]
		if mesh.has_meta(key):
			mesh.set_surface_override_material(p[1], mesh.get_meta(key))
			mesh.remove_meta(key)


## Each change uses a copy of the material, so other vehicles that share
## it keep their paint.
func _own_material(mesh: MeshInstance3D, i: int) -> Material:
	var current := mesh.get_active_material(i)
	if current == null:
		return null
	mesh.set_meta(ORIGINAL % i, mesh.get_surface_override_material(i))
	var copy: Material = current.duplicate()
	mesh.set_surface_override_material(i, copy)
	return copy


## The skin as a texture, read from disk only when the file is new or changed.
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


func _apply_skin(mesh: MeshInstance3D, i: int, path: String) -> void:
	var tex := _texture(path)
	if tex == null:
		return
	var mat := _own_material(mesh, i)
	if mat is BaseMaterial3D:
		mat.albedo_texture = tex
		mat.albedo_color = Color.WHITE
	elif mat is ShaderMaterial and _shader_param(mat, TYPE_OBJECT) != "":
		mat.set_shader_parameter(_shader_param(mat, TYPE_OBJECT), tex)
	else:
		_restore_one(mesh, i)
		_problem("%s: this part's material can't take a skin" % path)


func _apply_colour(mesh: MeshInstance3D, i: int, path: String) -> void:
	var words := FileAccess.get_file_as_string(path).strip_edges().split(" ", false)
	if words.is_empty() or not Color.html_is_valid(words[0]):
		_problem("%s: write a colour like #1e90ff (or \"#1e90ff flat\")" % path)
		return
	var colour := Color.html(words[0])
	var flat := words.size() > 1 and words[1].to_lower() == "flat"
	var mat := _own_material(mesh, i)
	if mat is BaseMaterial3D:
		mat.albedo_color = colour
		if flat:
			mat.albedo_texture = null
	elif mat is ShaderMaterial and _shader_param(mat, TYPE_COLOR) != "":
		mat.set_shader_parameter(_shader_param(mat, TYPE_COLOR), colour)
	else:
		_restore_one(mesh, i)
		_problem("%s: this part's material can't take a colour" % path)


func _restore_one(mesh: MeshInstance3D, i: int) -> void:
	var key := ORIGINAL % i
	if mesh.has_meta(key):
		mesh.set_surface_override_material(i, mesh.get_meta(key))
		mesh.remove_meta(key)


## The shader uniform that holds the base texture (TYPE_OBJECT) or colour (TYPE_COLOR).
static func _shader_param(mat: ShaderMaterial, type: int) -> String:
	if mat.shader == null:
		return ""
	for u in mat.shader.get_shader_uniform_list():
		var n := String(u.name).to_lower()
		if u.type == type and ("albedo" in n or "base" in n or (type == TYPE_COLOR and "color" in n)
				or (type == TYPE_OBJECT and "texture" in n)):
			return u.name
	return ""


func _export_templates(vehicle: Node, model: String) -> void:
	var dir := "%s/%s" % [TEMPLATES_DIR, model]
	DirAccess.make_dir_recursive_absolute(dir)
	for p in _parts(vehicle):
		var mesh: MeshInstance3D = p[0]
		var path := "%s/%s.png" % [dir, part_name(vehicle, mesh, p[1])]
		if FileAccess.file_exists(path):
			continue
		var img := _template_image(mesh.get_active_material(p[1]))
		if img != null and img.save_png(path) != OK:
			_problem("couldn't write template %s" % path)


## The part's current base texture, or a swatch of its colour if it has none.
static func _template_image(mat: Material) -> Image:
	var tex: Texture2D = null
	var colour := Color.WHITE
	if mat is BaseMaterial3D:
		tex = mat.albedo_texture
		colour = mat.albedo_color
	elif mat is ShaderMaterial:
		var name := _shader_param(mat, TYPE_OBJECT)
		if name != "":
			tex = mat.get_shader_parameter(name)
	if tex != null:
		var img := tex.get_image()
		if img != null:
			img = img.duplicate()
			if img.is_compressed():
				img.decompress()
			img.clear_mipmaps()
			img.convert(Image.FORMAT_RGBA8)
			return img
	var swatch := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	swatch.fill(colour)
	return swatch


func reload() -> void:
	_load_settings()
	_reported.clear()
	_textures.clear()  # a reload always re-reads files, even ones saved twice in a second
	for v in _all_vehicles():
		_apply_vehicle(v)


## Live reload: when a livery file is added, changed or removed, repaint.
func _poll_changes() -> void:
	if not watch_changes or not enabled or not is_inside_tree():
		return
	var now := _scan()
	if now == _stamps:
		return
	_stamps = now
	reload()
	if hood != null:
		hood.ui.toast("Custom Liveries: paint updated", 0)


## Every livery file (skins and colours, not templates) with its stamp.
func _scan() -> Dictionary:
	var found := {}
	var d := DirAccess.open(ROOT_DIR)
	if d == null:
		return found
	for model in d.get_directories():
		if model.begins_with("_"):
			continue
		var sub := DirAccess.open(ROOT_DIR + "/" + model)
		if sub == null:
			continue
		for f in sub.get_files():
			if f.get_extension().to_lower() in ["png", "color"]:
				var path := "%s/%s/%s" % [ROOT_DIR, model, f]
				found[path] = _stamp(path)
	return found


## Modified time and size: changes when the file is saved again.
static func _stamp(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	var size := f.get_length() if f != null else -1
	return "%d:%d" % [FileAccess.get_modified_time(path), size]


## Each problem is shown once until the next reload, not once per vehicle.
func _problem(msg: String) -> void:
	if _reported.has(msg):
		return
	_reported[msg] = true
	if hood != null:
		hood.log_info("Custom Liveries: " + msg, mod_id)
		hood.ui.toast("Custom Liveries: " + msg, 2)


func _write_help() -> void:
	DirAccess.make_dir_recursive_absolute(TEMPLATES_DIR)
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
	var on := CheckBox.new()
	on.text = "Apply my custom liveries"
	on.button_pressed = enabled
	box.add_child(on)
	var export := CheckBox.new()
	export.text = "Export paint templates for vehicles I see"
	export.button_pressed = export_templates
	box.add_child(export)
	var watch := CheckBox.new()
	watch.text = "Update the paint as soon as I save a file"
	watch.button_pressed = watch_changes
	box.add_child(watch)
	var row := HBoxContainer.new()
	var open := Button.new()
	open.text = "Open liveries folder"
	var again := Button.new()
	again.text = "Reload liveries"
	row.add_child(open)
	row.add_child(again)
	box.add_child(row)
	on.toggled.connect(func(v: bool) -> void:
		enabled = v
		_save_settings())
	export.toggled.connect(func(v: bool) -> void:
		export_templates = v
		_save_settings())
	watch.toggled.connect(func(v: bool) -> void:
		watch_changes = v
		_save_settings())
	open.pressed.connect(func() -> void:
		_write_help()
		OS.shell_open(ProjectSettings.globalize_path(ROOT_DIR)))
	again.pressed.connect(func() -> void:
		if is_inside_tree():
			reload())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	enabled = bool(cfg.get_value("liveries", "enabled", true))
	export_templates = bool(cfg.get_value("liveries", "export_templates", true))
	watch_changes = bool(cfg.get_value("liveries", "watch_changes", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("liveries", "enabled", enabled)
	cfg.set_value("liveries", "export_templates", export_templates)
	cfg.set_value("liveries", "watch_changes", watch_changes)
	if cfg.save(SETTINGS_PATH) != OK and hood != null:
		hood.log_info("Custom Liveries: could not save settings", mod_id)
