extends Node

## Street Rain: client-side rain, on this PC's screen only.
##
## Plain Godot, no game assets, no sound. Three things, all optional:
## - Rain: one particle emitter of our own (GPUParticles3D, or CPUParticles3D
##   where the GPU kind can't run), added as an internal, top-level child of the
##   active Camera3D (named StreetRain, marked with the RAIN meta). It hangs
##   above the camera, a little ahead of it, and moves with it every frame; the
##   drops themselves live in world space, so they fall past you as you move.
##   Each drop is a thin camera-facing streak drawn from a gradient made in code.
## - Haze: light fog on every Environment the game draws with (WorldEnvironment
##   nodes, cameras with their own, the world's). Only fog properties are
##   touched (FOG_KEYS); their original values are kept in the Environment's
##   meta and put back exactly on Off, with Haze off, and when the mod is turned
##   off. The adjustment_* properties Street Grade uses are never touched, so
##   both mods run together.
## - Wet look: a faint dark veil in front of the camera (another internal child
##   of the camera, StreetRainDim) that darkens the 3D picture a little, as on a
##   wet, overcast day. The HUD is drawn on top and stays as it is.
##
## When the camera changes (a cutscene, a new scene), our nodes move to the new
## one; when a camera is freed they go with it and are made again. Nothing of
## the game's is changed apart from the fog values above. Everything we added
## is taken away on Off and when the mod is turned off or freed.
## Cheap by design: a few hundred to a few thousand particles per preset (fewer
## on the CPU kind), no shadows, no collisions, one quad for the veil, and a
## once-a-second check for new environments and saved settings.
## Client mod: only your own screen changes.

const SETTINGS_PATH := "user://mod_settings/street_rain.cfg"
const ORIGINAL := "street_rain_original"  # Environment meta: its fog values before we changed them
const RAIN_NAME := "StreetRain"
const DIM_NAME := "StreetRainDim"
const RAIN_META := "street_rain"           # set on every node this mod adds
const WATCH_SECONDS := 1.0
## The only Environment properties this mod ever writes (those that exist on it).
const FOG_KEYS := ["fog_enabled", "fog_mode", "fog_light_color", "fog_light_energy",
	"fog_sun_scatter", "fog_density", "fog_aerial_perspective", "fog_sky_affect"]
## Presets in card order. count: particles at 100% density (GPU kind);
## speed: metres a second; length: streak length in metres; alpha: streak
## opacity; wind: sideways metres a second; haze: fog density at 100%;
## dim: the wet veil's darkness at 100%.
const PRESETS := {
	"off": {"name": "Off (no rain)"},
	"drizzle": {"name": "Drizzle", "count": 600, "speed": 8.0, "length": 0.3, "alpha": 0.25,
		"wind": 0.3, "haze": 0.004, "dim": 0.05},
	"rain": {"name": "Rain", "count": 1800, "speed": 14.0, "length": 0.55, "alpha": 0.35,
		"wind": 1.0, "haze": 0.008, "dim": 0.1},
	"storm": {"name": "Storm", "count": 4000, "speed": 20.0, "length": 0.85, "alpha": 0.42,
		"wind": 3.5, "haze": 0.015, "dim": 0.16},
}
const MAX_COUNT := 4000
const CPU_SHARE := 0.4          # the CPU kind draws this share of the drops
const CPU_MAX := 1500
const MIN_COUNT := 16
const AREA := 14.0              # half width of the rain box around the camera, metres
const HEIGHT := 9.0             # metres above the camera where drops start
const BELOW := 3.0              # metres below the camera where they end
const AHEAD := 5.0              # the box sits this far ahead of where the camera looks
const STREAK_WIDTH := 0.018
const STREAK_COLOR := Color(0.78, 0.83, 0.9)
const HAZE_COLOR := Color(0.45, 0.48, 0.53)
const DIM_DISTANCE := 0.12      # metres in front of the camera (past its near plane)
const DEFAULT_PRESET := "rain"
const DEFAULT_DENSITY := 100    # %
const MIN_DENSITY := 10
const MAX_DENSITY := 100

var hood
var mod_id := "street_rain"
var preset := DEFAULT_PRESET
var density := DEFAULT_DENSITY
var haze := true
var wet := true
## "gpu", "cpu", or "" to pick: GPU particles unless there is no real renderer.
var particle_kind := ""

var _rain: WeakRef          # our emitter, or null
var _dim: WeakRef           # our veil, or null
var _host: WeakRef          # the camera they hang on
var _fallback_cam: WeakRef  # a current camera in a SubViewport, found by the watcher
var _nodes := []            # WorldEnvironment / Camera3D nodes seen
var _fogged := {}           # Environment instance id -> WeakRef, so a shared one is changed once
var _streak_mat: StandardMaterial3D
var _settings_stamp := ""


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	_settings_stamp = _stamp(SETTINGS_PATH)
	var timer := Timer.new()
	timer.name = "WatchRain"
	timer.wait_time = WATCH_SECONDS
	timer.timeout.connect(_poll)
	add_child(timer)
	timer.start()
	get_tree().node_added.connect(_on_node_added)
	set_process(false)
	apply.call_deferred()
	if hood != null:
		hood.log_info("Street Rain ready (%s, %d%%)" % [preset, density], mod_id)


func _enter_tree() -> void:
	# Back in the tree after being taken out: rain again.
	if hood != null and not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)
		apply.call_deferred()


func _exit_tree() -> void:
	remove_all()
	if get_tree() != null and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node.has_meta(RAIN_META):
		return
	if node is WorldEnvironment or node is Camera3D:
		# Scripts often set the environment in _ready, which runs after this signal.
		_track.call_deferred(node)


func _track(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree() or not is_inside_tree():
		return
	if not _nodes.has(node):
		_nodes.append(node)
	if is_active() and haze:
		_fog(node.environment)


func is_active() -> bool:
	return preset != "off" and PRESETS.has(preset)


## Bring everything in line with the settings (or take it all away when Off).
func apply() -> void:
	if not is_inside_tree():
		return
	if not is_active():
		remove_all()
		return
	_sync_nodes()
	if haze:
		for env in _environments():
			_fog(env, true)
	else:
		restore_all()


## Take away every node this mod added and put the fog back.
func remove_all() -> void:
	_remove_nodes()
	restore_all()
	set_process(false)


# --- Camera and our nodes -----------------------------------------------------

## The camera the player sees through: the main viewport's, or else a current
## camera inside a SubViewport (found by the once-a-second watcher).
func camera() -> Camera3D:
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	if cam != null and cam.is_inside_tree():
		return cam
	var fb = _fallback_cam.get_ref() if _fallback_cam != null else null
	if fb != null and fb.is_inside_tree() and fb.get_viewport().get_camera_3d() == fb:
		return fb
	return null


func rain_node() -> Node3D:
	var n = _rain.get_ref() if _rain != null else null
	return n if n != null and is_instance_valid(n) else null


func dim_node() -> MeshInstance3D:
	var n = _dim.get_ref() if _dim != null else null
	return n if n != null and is_instance_valid(n) else null


func host() -> Camera3D:
	var n = _host.get_ref() if _host != null else null
	return n if n != null and is_instance_valid(n) else null


## Make, move, update or take away the rain and the veil to match the settings
## and the current camera.
func _sync_nodes() -> void:
	var cam := camera()
	if not is_active() or cam == null:
		_remove_nodes()
		set_process(is_active())  # keep looking for a camera each frame
		return
	if host() != cam:
		_remove_nodes()
		_host = weakref(cam)
	var rain := rain_node()
	if rain != null and rain.get_parent() != cam:
		_remove_node(rain)
		rain = null
	if rain != null and (rain is GPUParticles3D) != _use_gpu():
		_remove_node(rain)  # the kind changed: make it again
		rain = null
	if rain == null:
		rain = _make_rain()
		cam.add_child(rain, false, Node.INTERNAL_MODE_BACK)
		_rain = weakref(rain)
	_configure(rain)
	var dim := dim_node()
	if wet:
		if dim == null or dim.get_parent() != cam:
			_remove_node(dim)
			dim = _make_dim()
			cam.add_child(dim, false, Node.INTERNAL_MODE_BACK)
			_dim = weakref(dim)
		_style_dim(dim, cam)
	else:
		_remove_node(dim)
		_dim = null
	_follow(cam)
	set_process(true)


func _remove_nodes() -> void:
	_remove_node(rain_node())
	_remove_node(dim_node())
	# Belt and braces: anything else with our mark on the camera we used.
	var cam := host()
	if cam != null:
		for c in cam.get_children(true):
			if c.has_meta(RAIN_META):
				_remove_node(c)
	_rain = null
	_dim = null
	_host = null


static func _remove_node(n) -> void:
	if n == null or not is_instance_valid(n):
		return
	if n.get_parent() != null:
		n.get_parent().remove_child(n)
	n.queue_free()


## Every frame while raining: keep the rain box over the camera, a little
## ahead of where it looks, and move to a new camera when it changes.
func _process(_delta: float) -> void:
	if not is_active():
		set_process(false)
		return
	var cam := camera()
	if cam != host() or rain_node() == null or (wet and dim_node() == null):
		_sync_nodes()
		return
	_follow(cam)


func _follow(cam: Camera3D) -> void:
	var rain := rain_node()
	if rain == null or not rain.is_inside_tree():
		return
	rain.global_position = rain_origin(cam.global_transform)


## Where the rain box goes for a camera: above it, AHEAD metres along the
## level direction it looks in (straight above when it looks straight down).
static func rain_origin(cam_xform: Transform3D) -> Vector3:
	var look := -cam_xform.basis.z
	look.y = 0.0
	var ahead := look.normalized() * AHEAD if look.length() > 0.01 else Vector3.ZERO
	return cam_xform.origin + ahead + Vector3(0.0, HEIGHT, 0.0)


func _use_gpu() -> bool:
	if particle_kind == "gpu":
		return true
	if particle_kind == "cpu":
		return false
	# No real renderer (headless, dummy): the GPU kind can't draw.
	return DisplayServer.get_name() != "headless" and RenderingServer.get_video_adapter_name() != ""


## How many drops a preset draws at a density, for the GPU or CPU kind.
static func particle_count(preset_id: String, percent: int, gpu: bool) -> int:
	var p: Dictionary = PRESETS.get(preset_id, {})
	if not p.has("count"):
		return 0
	var n := float(p["count"]) * clampf(percent / 100.0, 0.0, 1.0)
	if not gpu:
		n = minf(n * CPU_SHARE, CPU_MAX)
	return clampi(roundi(n), MIN_COUNT, MAX_COUNT)


## How long a drop lives: the time to fall from HEIGHT above the camera to
## BELOW it at the preset's speed.
static func lifetime(preset_id: String) -> float:
	var p: Dictionary = PRESETS.get(preset_id, PRESETS[DEFAULT_PRESET])
	return (HEIGHT + BELOW) / float(p.get("speed", 14.0))


func _make_rain() -> GeometryInstance3D:
	var rain: GeometryInstance3D
	if _use_gpu():
		var g := GPUParticles3D.new()
		g.process_material = ParticleProcessMaterial.new()
		g.draw_pass_1 = _streak_mesh()
		rain = g
	else:
		var c := CPUParticles3D.new()
		c.mesh = _streak_mesh()
		rain = c
	rain.name = RAIN_NAME
	rain.set_meta(RAIN_META, true)
	rain.top_level = true  # placed in world space, not turned with the camera
	rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rain.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return rain


## Set the drops for the current preset and density. Only values that differ
## are written, so the drops already falling don't restart for nothing.
func _configure(rain) -> void:
	var p: Dictionary = PRESETS[preset]
	var gpu := rain is GPUParticles3D
	var count := particle_count(preset, density, gpu)
	var life := lifetime(preset)
	var speed: float = p["speed"]
	var dir := Vector3(float(p["wind"]) / speed, -1.0, 0.0).normalized()
	var box := Vector3(AREA, 0.5, AREA)
	var vis := AABB(Vector3(-AREA - 6.0, -HEIGHT - BELOW - 2.0, -AREA - 6.0),
		Vector3(2.0 * AREA + 12.0, HEIGHT + BELOW + 4.0, 2.0 * AREA + 12.0))
	var mesh = rain.draw_pass_1 if gpu else rain.mesh
	_put(mesh, "size", Vector2(STREAK_WIDTH, float(p["length"])))
	_put(mesh.material, "albedo_color", Color(STREAK_COLOR, float(p["alpha"])))
	var m = rain.process_material if gpu else rain
	if gpu:
		_put(rain, "visibility_aabb", vis)
		_put(m, "emission_shape", ParticleProcessMaterial.EMISSION_SHAPE_BOX)
	else:
		_put(m, "emission_shape", CPUParticles3D.EMISSION_SHAPE_BOX)
	_put(m, "emission_box_extents", box)
	_put(m, "direction", dir)
	_put(m, "spread", 2.0)
	_put(m, "gravity", Vector3.ZERO)
	_put(m, "initial_velocity_min", speed * 0.9)
	_put(m, "initial_velocity_max", speed * 1.1)
	_put(rain, "local_coords", false)
	_put(rain, "lifetime", life)
	_put(rain, "preprocess", life)  # already falling when it starts
	_put(rain, "amount", count)
	_put(rain, "emitting", true)


static func _put(obj: Object, prop: String, value) -> void:
	if obj.get(prop) != value:
		obj.set(prop, value)


## A thin quad that always faces the camera but stays upright, with a
## gradient that fades the top of the streak out.
func _streak_mesh() -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(STREAK_WIDTH, 0.5)
	q.material = _streak_material().duplicate()
	return q


func _streak_material() -> StandardMaterial3D:
	if _streak_mat != null:
		return _streak_mat
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0))
	g.set_color(1, Color(1, 1, 1, 1))
	g.add_point(0.65, Color(1, 1, 1, 0.55))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 4
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_LINEAR
	tex.fill_from = Vector2(0.5, 0.0)
	tex.fill_to = Vector2(0.5, 1.0)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows = true
	m.albedo_texture = tex
	m.albedo_color = Color(STREAK_COLOR, 0.35)
	_streak_mat = m
	return m


func _make_dim() -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = Vector2(4.0, 4.0)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.disable_fog = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = Material.RENDER_PRIORITY_MAX
	m.albedo_color = Color(0, 0, 0, 0)
	q.material = m
	var d := MeshInstance3D.new()
	d.name = DIM_NAME
	d.set_meta(RAIN_META, true)
	d.mesh = q
	d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	d.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	d.extra_cull_margin = 16384.0
	d.ignore_occlusion_culling = true
	return d


## How dark the wet veil is for a preset at a density (0 = clear).
static func dim_alpha(preset_id: String, percent: int) -> float:
	var p: Dictionary = PRESETS.get(preset_id, {})
	return float(p.get("dim", 0.0)) * clampf(percent / 100.0, 0.0, 1.0)


func _style_dim(dim, cam: Camera3D) -> void:
	# Just past the camera's near plane, big enough to fill any sensible view.
	var d := maxf(DIM_DISTANCE, cam.near * 1.5)
	_put(dim, "position", Vector3(0.0, 0.0, -d))
	_put(dim.mesh, "size", Vector2(40.0 * d, 40.0 * d))
	_put(dim.mesh.material, "albedo_color", Color(0, 0, 0, dim_alpha(preset, density)))


# --- Haze (fog on the game's Environments) ---------------------------------------

## Every Environment in use now: on WorldEnvironment nodes, cameras, and the world.
func _environments() -> Array:
	var found := []
	_nodes = _nodes.filter(func(n): return is_instance_valid(n) and n.is_inside_tree())
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if (n is WorldEnvironment or n is Camera3D) and not _nodes.has(n):
			_nodes.append(n)
		stack.append_array(n.get_children())
	for n in _nodes:
		if n.environment != null and not found.has(n.environment):
			found.append(n.environment)
	var world := get_viewport().find_world_3d() if get_viewport() != null else null
	if world != null:
		for env in [world.environment, world.fallback_environment]:
			if env != null and not found.has(env):
				found.append(env)
	return found


## Haze one Environment from its original fog values. A shared Environment is
## only changed once (unless force), and never on top of its own haze.
func _fog(env: Environment, force := false) -> void:
	if env == null or not is_active() or not haze:
		return
	var id := env.get_instance_id()
	if _fogged.has(id) and not force:
		return
	if not env.has_meta(ORIGINAL):
		var original := {}
		for k in FOG_KEYS:
			if k in env:
				original[k] = env.get(k)
		env.set_meta(ORIGINAL, original)
	_fogged[id] = weakref(env)
	var values := haze_values(env.get_meta(ORIGINAL), preset, density)
	for k in FOG_KEYS:
		if values.has(k):
			env.set(k, values[k])
		elif env.get_meta(ORIGINAL).has(k):
			env.set(k, env.get_meta(ORIGINAL)[k])


## The fog values for a preset at a density, from the original ones. Where the
## game has no fog, a light exponential haze; where it has its own, that fog
## is kept and only thickened (never thinned) and greyed a little.
static func haze_values(original: Dictionary, preset_id: String, percent: int) -> Dictionary:
	var p: Dictionary = PRESETS.get(preset_id, {})
	var t := clampf(percent / 100.0, 0.0, 1.0)
	var ours := float(p.get("haze", 0.0)) * t
	if bool(original.get("fog_enabled", false)):
		var own: Color = original.get("fog_light_color", HAZE_COLOR)
		return {
			"fog_density": maxf(float(original.get("fog_density", 0.0)), ours),
			"fog_light_color": own.lerp(HAZE_COLOR, 0.4 * t),
		}
	var out := {
		"fog_enabled": true,
		"fog_light_color": HAZE_COLOR,
		"fog_light_energy": 1.0,
		"fog_sun_scatter": 0.0,
		"fog_density": ours,
		"fog_aerial_perspective": 0.25,
		"fog_sky_affect": 0.5,
	}
	if original.has("fog_mode"):
		out["fog_mode"] = 0  # exponential (the game's fog was off, so it loses nothing)
	return out


## Put back the original fog values of every Environment we changed.
func restore_all() -> void:
	for id in _fogged:
		var env = _fogged[id].get_ref()
		if env != null:
			restore(env)
	_fogged.clear()


static func restore(env: Environment) -> void:
	if env == null or not env.has_meta(ORIGINAL):
		return
	var original: Dictionary = env.get_meta(ORIGINAL)
	for k in original:
		env.set(k, original[k])
	env.remove_meta(ORIGINAL)


# --- Watcher --------------------------------------------------------------------

## Once a second: pick up settings saved by another copy of the card, haze an
## Environment the game swapped in, and find a camera inside a SubViewport.
func _poll() -> void:
	if not is_inside_tree():
		return
	var stamp := _stamp(SETTINGS_PATH)
	if stamp != _settings_stamp:
		_settings_stamp = stamp
		_load_settings()
		apply()
		return
	if not is_active():
		return
	_nodes = _nodes.filter(func(n): return is_instance_valid(n) and n.is_inside_tree())
	if haze:
		for n in _nodes:
			_fog(n.environment)
	var vp := get_viewport()
	if vp == null or vp.get_camera_3d() == null:
		_fallback_cam = null
		for n in _cameras():
			if n.get_viewport().get_camera_3d() == n:
				_fallback_cam = weakref(n)
				break
	if host() != camera() or rain_node() == null:
		_sync_nodes()


func _cameras() -> Array:
	_environments()  # refreshes _nodes with a walk of the tree
	return _nodes.filter(func(n): return n is Camera3D)


static func _stamp(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	var size := f.get_length() if f != null else -1
	return "%d:%d" % [FileAccess.get_modified_time(path), size]


# --- Settings -------------------------------------------------------------------

# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Weather"
	var pick := OptionButton.new()
	var ids: Array = PRESETS.keys()
	for i in ids.size():
		pick.add_item(PRESETS[ids[i]]["name"], i)
	pick.select(ids.find(preset))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	var row2 := HBoxContainer.new()
	var label2 := Label.new()
	label2.text = "Density"
	var slider := HSlider.new()
	slider.min_value = MIN_DENSITY
	slider.max_value = MAX_DENSITY
	slider.step = 5
	slider.value = density
	slider.custom_minimum_size = Vector2(200, 0)
	var shown := Label.new()
	shown.text = "%d%%" % density
	row2.add_child(label2)
	row2.add_child(slider)
	row2.add_child(shown)
	box.add_child(row2)
	var haze_box := CheckBox.new()
	haze_box.text = "Light haze (fog)"
	haze_box.button_pressed = haze
	box.add_child(haze_box)
	var wet_box := CheckBox.new()
	wet_box.text = "Wet look (a slightly darker picture)"
	wet_box.button_pressed = wet
	box.add_child(wet_box)
	var note := Label.new()
	note.text = "Only your screen changes: other players don't see your rain."
	box.add_child(note)
	pick.item_selected.connect(func(index: int) -> void:
		preset = ids[clampi(index, 0, ids.size() - 1)]
		_changed())
	slider.value_changed.connect(func(value: float) -> void:
		density = clampi(int(value), MIN_DENSITY, MAX_DENSITY)
		shown.text = "%d%%" % density
		_changed())
	haze_box.toggled.connect(func(v: bool) -> void:
		haze = v
		_changed())
	wet_box.toggled.connect(func(v: bool) -> void:
		wet = v
		_changed())


func _changed() -> void:
	_save_settings()
	_settings_stamp = _stamp(SETTINGS_PATH)
	apply()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	preset = String(cfg.get_value("rain", "preset", DEFAULT_PRESET))
	if not PRESETS.has(preset):
		preset = DEFAULT_PRESET
	density = clampi(int(cfg.get_value("rain", "density", DEFAULT_DENSITY)), MIN_DENSITY, MAX_DENSITY)
	haze = bool(cfg.get_value("rain", "haze", true))
	wet = bool(cfg.get_value("rain", "wet", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("rain", "preset", preset)
	cfg.set_value("rain", "density", density)
	cfg.set_value("rain", "haze", haze)
	cfg.set_value("rain", "wet", wet)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Street Rain: could not save settings (error %d)" % err, mod_id)
