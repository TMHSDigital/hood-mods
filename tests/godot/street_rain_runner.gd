extends SceneTree
# Headless tests for street_rain/main.gd with a fake `hood` API. Builds plain
# Camera3Ds and fake game Environments (on WorldEnvironment nodes, cameras and
# the world); the settings file is real.
# Run by tests/test_street_rain.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/street_rain.cfg"
const META := "street_rain_original"
const MARK := "street_rain"


class UI:
	var toasts := []
	func toast(text, kind):
		toasts.append([text, kind])


class Hood:
	var ui := UI.new()
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


var failures := 0
var mod_script: Script


func _initialize() -> void:
	mod_script = load("res://main.gd")
	_run()


func check(name: String, ok: bool, why := "") -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func settings(preset: String, density := 100, haze := true, wet := true) -> void:
	write_text(SETTINGS, "[rain]\npreset=\"%s\"\ndensity=%d\nhaze=%s\nwet=%s\n"
		% [preset, density, str(haze).to_lower(), str(wet).to_lower()])


func reload(mod: Node, preset: String, density := 100, haze := true, wet := true) -> void:
	settings(preset, density, haze, wet)
	mod._load_settings()
	mod.apply()


## A game Environment with fog off and unusual stored fog values, plus
## adjustment values as Street Grade would leave them, so a restore that only
## resets to defaults, or a stray write, would be caught.
func game_env() -> Environment:
	var e := Environment.new()
	e.fog_enabled = false
	e.fog_mode = Environment.FOG_MODE_DEPTH
	e.fog_density = 0.123
	e.fog_light_color = Color(0.9, 0.1, 0.2)
	e.fog_light_energy = 2.5
	e.fog_sun_scatter = 0.33
	e.fog_aerial_perspective = 0.7
	e.fog_sky_affect = 0.3
	e.fog_height = 12.0
	e.adjustment_enabled = true
	e.adjustment_brightness = 1.2
	e.adjustment_contrast = 0.8
	e.adjustment_saturation = 1.4
	return e


## A game Environment that already has its own fog.
func foggy_env() -> Environment:
	var e := Environment.new()
	e.fog_enabled = true
	e.fog_density = 0.05
	e.fog_light_color = Color(0.2, 0.3, 0.9)
	e.fog_sky_affect = 0.8
	return e


## Every stored property of an Environment, as name -> value.
func snapshot(e: Environment) -> Dictionary:
	var out := {}
	for p in e.get_property_list():
		if p.usage & PROPERTY_USAGE_STORAGE:
			out[p.name] = e.get(p.name)
	return out


## The names of the stored properties that differ between two snapshots.
func changed(a: Dictionary, b: Dictionary) -> Array:
	var out := []
	for k in a:
		if a[k] != b.get(k):
			out.append(k)
	return out


func start_mod(hood := Hood.new()) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "street_rain"})
	mod.get_node("WatchRain").stop()  # the runner calls _poll itself
	return mod


func frames(n := 2) -> void:
	for i in n:
		await process_frame


func add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else root).add_child(n)
	await frames()
	return n


func ours(cam: Node) -> Array:
	if cam == null or not is_instance_valid(cam):
		return []
	return cam.get_children(true).filter(func(c): return c.has_meta(MARK))


func cleanup(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	await frames()


func _run() -> void:
	await process_frame
	_preset_table()
	_math()
	await _rain_on_camera()
	await _follows_camera()
	await _camera_changes()
	await _subviewport_camera()
	await _presets_live()
	await _gpu_kind()
	await _haze_only_fog()
	await _haze_on_game_fog()
	await _later_environments()
	await _shared_environment()
	await _toggles()
	await _off_and_exit()
	await _settings_load_save()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _preset_table() -> void:
	var p: Dictionary = mod_script.PRESETS
	check("the four presets are offered in order", p.keys() == ["off", "drizzle", "rain", "storm"], str(p.keys()))
	check("each preset is heavier than the one before",
		p.drizzle.count < p.rain.count and p.rain.count < p.storm.count
		and p.drizzle.speed < p.rain.speed and p.rain.speed < p.storm.speed
		and p.drizzle.haze < p.rain.haze and p.rain.haze < p.storm.haze
		and p.drizzle.dim < p.rain.dim and p.rain.dim < p.storm.dim)
	check("particle counts stay cheap (at most 4000, the CPU kind at most 1500)",
		p.storm.count <= 4000 and mod_script.particle_count("storm", 100, false) <= 1500)
	check("Off has no rain at all", not p.off.has("count") and mod_script.particle_count("off", 100, true) == 0)


func _math() -> void:
	var s: Script = mod_script
	check("100% density draws the preset's count", s.particle_count("rain", 100, true) == s.PRESETS.rain.count)
	check("50% density draws half", s.particle_count("rain", 50, true) == s.PRESETS.rain.count / 2)
	check("the CPU kind draws fewer drops", s.particle_count("rain", 100, false) == roundi(s.PRESETS.rain.count * s.CPU_SHARE))
	check("density above 100% is capped", s.particle_count("storm", 300, true) == s.PRESETS.storm.count)
	check("a tiny density still draws a few drops", s.particle_count("drizzle", 0, false) == s.MIN_COUNT)
	check("a drop lives as long as its fall past the camera",
		is_equal_approx(s.lifetime("rain"), (s.HEIGHT + s.BELOW) / s.PRESETS.rain.speed))
	var flat := Transform3D.IDENTITY.translated(Vector3(10, 2, 5))  # looking along -Z
	check("the rain box sits above the camera, ahead of where it looks",
		s.rain_origin(flat).is_equal_approx(Vector3(10, 2 + s.HEIGHT, 5 - s.AHEAD)), str(s.rain_origin(flat)))
	var down := Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3(1, 30, 1))  # looking straight down
	check("looking straight down, the box is straight above",
		s.rain_origin(down).is_equal_approx(Vector3(1, 30 + s.HEIGHT, 1)), str(s.rain_origin(down)))
	check("the wet veil darkens more with heavier rain and less at low density",
		s.dim_alpha("storm", 100) > s.dim_alpha("rain", 100) and is_equal_approx(s.dim_alpha("rain", 50), s.PRESETS.rain.dim / 2)
		and s.dim_alpha("off", 100) == 0.0)


func _rain_on_camera() -> void:
	settings("rain", 100)
	var mod := start_mod()
	await frames()
	check("with no camera nothing is added and nothing breaks", mod.rain_node() == null)
	var cam := Camera3D.new()
	cam.fov = 70.0
	await add(cam)
	var rain = mod.rain_node()
	check("a camera added later gets the rain within a frame", rain != null and rain.get_parent() == cam)
	if rain != null:
		check("the rain is the mod's own, marked node", rain.name == "StreetRain" and rain.has_meta(MARK))
		check("it is internal, so the game's scripts don't see it among the camera's children",
			cam.get_child_count() == 0 and cam.get_child_count(true) == 2, "children=%d/%d" % [cam.get_child_count(), cam.get_child_count(true)])
		check("it is top-level, so it is placed in the world and not turned with the camera", rain.top_level)
		check("headless, the CPU kind is used", rain is CPUParticles3D, rain.get_class())
		check("the drop count matches the preset", rain.amount == mod_script.particle_count("rain", 100, false), str(rain.amount))
		check("drops fall in world space, emitting, without shadows",
			rain.emitting and not rain.local_coords and rain.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		check("drops fall down from a box around the camera",
			rain.direction.y < -0.9 and rain.emission_shape == CPUParticles3D.EMISSION_SHAPE_BOX
			and rain.emission_box_extents.x >= 10.0 and rain.gravity == Vector3.ZERO)
		var mesh = rain.mesh
		var mat = mesh.material if mesh != null else null
		check("each drop is a thin upright streak drawn from a gradient made in code",
			mesh is QuadMesh and mesh.size.x < 0.05 and mesh.size.y > 0.2 and mat is StandardMaterial3D
			and mat.billboard_mode == BaseMaterial3D.BILLBOARD_FIXED_Y and mat.albedo_texture is GradientTexture2D
			and mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
	var dim = mod.dim_node()
	check("the wet veil sits just in front of the camera", dim != null and dim.get_parent() == cam
		and dim.name == "StreetRainDim" and dim.position.z < 0.0 and dim.position.z > -1.0)
	if dim != null:
		var m = dim.mesh.material
		check("the veil is a faint dark layer drawn over the 3D picture",
			m.no_depth_test and is_equal_approx(m.albedo_color.a, mod_script.dim_alpha("rain", 100)) and m.albedo_color.r == 0.0)
	check("the camera itself is not changed", is_equal_approx(cam.fov, 70.0) and cam.environment == null
		and cam.position == Vector3.ZERO)
	check("a ready message is logged", mod.hood.logs.size() == 1 and "Street Rain ready" in mod.hood.logs[0])
	await cleanup([cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _follows_camera() -> void:
	settings("storm", 100)
	var mod := start_mod()
	var cam := Camera3D.new()
	await add(cam)
	cam.global_position = Vector3(50, 3, -20)
	cam.rotation = Vector3(0, PI / 2, 0)  # looking along -X
	await frames(1)
	var rain = mod.rain_node()
	check("the rain moves with the camera every frame", rain != null
		and rain.global_position.is_equal_approx(mod_script.rain_origin(cam.global_transform)),
		str(rain.global_position if rain != null else null))
	check("and stays ahead of where it looks", rain != null and rain.global_position.x < 50.0)
	cam.global_position = Vector3(-100, 5, 100)
	await frames(1)
	check("after a long move it is still over the camera", rain != null
		and rain.global_position.is_equal_approx(mod_script.rain_origin(cam.global_transform)))
	await cleanup([cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _camera_changes() -> void:
	settings("rain", 100)
	var mod := start_mod()
	var cam1 := Camera3D.new()
	await add(cam1)
	var first = mod.rain_node()
	var cam2 := Camera3D.new()
	await add(cam2)
	cam2.make_current()
	await frames()
	check("a new current camera gets the rain", mod.rain_node() != null and mod.rain_node().get_parent() == cam2
		and mod.dim_node() != null and mod.dim_node().get_parent() == cam2)
	check("the old camera keeps nothing of ours", ours(cam1).is_empty(), str(ours(cam1)))
	await frames()
	check("the old rain is freed", not is_instance_valid(first))
	# A scene change: every camera goes, a new scene brings its own.
	cam1.queue_free()
	cam2.queue_free()
	await frames()
	check("with the cameras gone the rain is gone too", mod.rain_node() == null)
	var holder := Node3D.new()
	var cam3 := Camera3D.new()
	holder.add_child(cam3)
	await add(holder)
	check("the next scene's camera gets the rain", mod.rain_node() != null and mod.rain_node().get_parent() == cam3)
	check("only one rain at a time", root.find_children("StreetRain", "", true, false).size() <= 1
		and cam3.get_children(true).filter(func(c): return c.name == "StreetRain").size() == 1)
	await cleanup([holder, mod])
	DirAccess.remove_absolute(SETTINGS)


func _subviewport_camera() -> void:
	settings("drizzle", 100)
	var mod := start_mod()
	var svp := SubViewport.new()
	var cam := Camera3D.new()
	svp.add_child(cam)
	await add(svp)
	mod._poll()
	await frames()
	check("a camera inside a SubViewport is found by the watcher", mod.rain_node() != null
		and mod.rain_node().get_parent() == cam)
	await cleanup([svp, mod])
	DirAccess.remove_absolute(SETTINGS)


func _presets_live() -> void:
	settings("drizzle", 100)
	var mod := start_mod()
	var cam := Camera3D.new()
	await add(cam)
	var rain = mod.rain_node()
	check("Drizzle: few, slow, short drops", rain != null and rain.amount == mod_script.particle_count("drizzle", 100, false)
		and is_equal_approx(rain.initial_velocity_max, mod_script.PRESETS.drizzle.speed * 1.1))
	reload(mod, "storm", 100)
	check("Storm applies at once to the same emitter", mod.rain_node() == rain
		and rain.amount == mod_script.particle_count("storm", 100, false)
		and is_equal_approx(rain.mesh.size.y, mod_script.PRESETS.storm.length)
		and rain.direction.x > 0.1, str(rain.direction))
	reload(mod, "storm", 40)
	check("lower density draws fewer drops at once", rain.amount == mod_script.particle_count("storm", 40, false))
	reload(mod, "off", 40)
	check("Off takes the rain and the veil away at once", ours(cam).is_empty() and mod.rain_node() == null and mod.dim_node() == null)
	await frames()
	check("and the mod stops its per-frame work", not mod.is_processing())
	reload(mod, "rain", 100)
	check("switching back on rains again", mod.rain_node() != null and mod.is_processing())
	await cleanup([cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _gpu_kind() -> void:
	settings("rain", 100)
	var mod: Node = mod_script.new()
	mod.particle_kind = "gpu"
	root.add_child(mod)
	mod._mod_init(Hood.new(), {"id": "street_rain"})
	var cam := Camera3D.new()
	await add(cam)
	var rain = mod.rain_node()
	check("the GPU kind uses GPUParticles3D", rain is GPUParticles3D, rain.get_class() if rain != null else "none")
	if rain is GPUParticles3D:
		var m = rain.process_material
		check("with the preset's full count and a box emitter", rain.amount == mod_script.PRESETS.rain.count
			and m is ParticleProcessMaterial and m.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_BOX
			and m.direction.y < -0.9 and not rain.local_coords and rain.draw_pass_1 is QuadMesh)
		check("its bounds cover the whole fall", rain.visibility_aabb.size.y >= mod_script.HEIGHT + mod_script.BELOW
			and rain.visibility_aabb.size.x >= 2.0 * mod_script.AREA)
	mod.particle_kind = "cpu"
	mod.apply()
	check("switching kinds remakes the emitter", mod.rain_node() is CPUParticles3D and ours(cam).filter(func(c): return c is GPUParticles3D).is_empty())
	await cleanup([cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _haze_only_fog() -> void:
	settings("rain", 100)
	var e := game_env()
	var before := snapshot(e)
	e.set_meta("street_grade_original", {"adjustment_enabled": false})  # as Street Grade leaves it
	var w := WorldEnvironment.new()
	w.environment = e
	await add(w)
	var mod := start_mod()
	await frames()
	var p: Dictionary = mod_script.PRESETS
	check("Rain hazes the picture: light exponential fog", e.fog_enabled and e.fog_mode == Environment.FOG_MODE_EXPONENTIAL
		and is_equal_approx(e.fog_density, p.rain.haze))
	var diff := changed(before, snapshot(e))
	var stray := diff.filter(func(k): return not k in mod_script.FOG_KEYS)
	check("only fog properties are changed", stray.is_empty() and not diff.is_empty(), str(diff))
	check("Street Grade's adjustments and its saved values are left alone",
		e.adjustment_enabled and is_equal_approx(e.adjustment_brightness, 1.2) and is_equal_approx(e.adjustment_contrast, 0.8)
		and is_equal_approx(e.adjustment_saturation, 1.4) and e.has_meta("street_grade_original"))
	check("the original fog values are kept in the environment's meta", e.has_meta(META)
		and is_equal_approx(e.get_meta(META).fog_density, 0.123) and e.get_meta(META).fog_enabled == false)
	reload(mod, "rain", 50)
	check("density thins the haze too", is_equal_approx(e.fog_density, p.rain.haze * 0.5))
	# Street Grade changes the adjustments while we run; we must not undo that.
	e.adjustment_saturation = 0.3
	reload(mod, "storm", 100)
	check("a preset change does not touch the adjustments", is_equal_approx(e.adjustment_saturation, 0.3))
	e.adjustment_saturation = 1.4
	reload(mod, "off", 100)
	check("Off puts every value back exactly", changed(before, snapshot(e)).is_empty() and not e.has_meta(META),
		str(changed(before, snapshot(e))))
	check("and leaves Street Grade's meta alone", e.has_meta("street_grade_original"))
	await cleanup([w, mod])
	DirAccess.remove_absolute(SETTINGS)


func _haze_on_game_fog() -> void:
	settings("drizzle", 100)
	var e := foggy_env()
	var before := snapshot(e)
	var w := WorldEnvironment.new()
	w.environment = e
	await add(w)
	var mod := start_mod()
	await frames()
	check("the game's own thicker fog is kept, not thinned", is_equal_approx(e.fog_density, 0.05)
		and e.fog_enabled and is_equal_approx(e.fog_sky_affect, 0.8))
	check("and only greyed a little", e.fog_light_color != Color(0.2, 0.3, 0.9) and e.fog_light_color.b > e.fog_light_color.r)
	reload(mod, "storm", 100)
	check("Storm thickens thin game fog", is_equal_approx(e.fog_density, maxf(0.05, mod_script.PRESETS.storm.haze)))
	await cleanup([w, mod])
	check("leaving puts the game's fog back exactly", changed(before, snapshot(e)).is_empty(), str(changed(before, snapshot(e))))
	DirAccess.remove_absolute(SETTINGS)


func _later_environments() -> void:
	settings("rain", 100)
	var mod := start_mod()
	await frames()
	var h: float = mod_script.PRESETS.rain.haze
	var e1 := game_env()
	var w := WorldEnvironment.new()
	w.environment = e1
	await add(w)
	check("a WorldEnvironment added later is hazed", e1.fog_enabled and is_equal_approx(e1.fog_density, h))
	var w2 := WorldEnvironment.new()
	var e2 := game_env()
	root.add_child(w2)
	w2.environment = e2  # set in _ready, after the node entered the tree
	await frames()
	check("an environment set right after entering the tree is hazed", e2.fog_enabled and is_equal_approx(e2.fog_density, h))
	var cam := Camera3D.new()
	var e3 := game_env()
	cam.environment = e3
	await add(cam)
	check("a camera's own environment is hazed", e3.fog_enabled and is_equal_approx(e3.fog_density, h))
	var e4 := game_env()
	w.environment = e4  # the game swaps in a new environment on a node we know
	check("the watcher runs about once a second", mod.get_node_or_null("WatchRain") is Timer
		and is_equal_approx(mod.get_node("WatchRain").wait_time, 1.0))
	mod._poll()
	check("an environment swapped in later is hazed within a second", e4.fog_enabled and is_equal_approx(e4.fog_density, h))
	var fallback := game_env()
	var before := snapshot(fallback)
	root.world_3d.fallback_environment = fallback
	mod.apply()
	check("the world's fallback environment is hazed", fallback.fog_enabled)
	check("the camera's environment is left as the game set it", cam.environment == e3)
	await cleanup([w, w2, cam, mod])
	check("leaving the game puts the fallback back exactly", changed(before, snapshot(fallback)).is_empty())
	check("and the swapped-out environments too", not e1.fog_enabled and not e2.fog_enabled and not e3.fog_enabled
		and is_equal_approx(e1.fog_density, 0.123))
	root.world_3d.fallback_environment = null
	DirAccess.remove_absolute(SETTINGS)


func _shared_environment() -> void:
	settings("rain", 100)
	var shared := foggy_env()
	shared.fog_density = 0.001
	var before := snapshot(shared)
	var a := WorldEnvironment.new()
	a.environment = shared
	await add(a)
	var mod := start_mod()
	await frames()
	var b := WorldEnvironment.new()
	b.environment = shared
	var cam := Camera3D.new()
	cam.environment = shared
	await add(b)
	await add(cam)
	mod._poll()
	mod.apply()
	mod.apply()
	check("a shared environment is hazed once, not on top of itself",
		is_equal_approx(shared.fog_density, mod_script.PRESETS.rain.haze)
		and is_equal_approx(shared.get_meta(META).fog_density, 0.001)
		and shared.fog_light_color.is_equal_approx(Color(0.2, 0.3, 0.9).lerp(mod_script.HAZE_COLOR, 0.4)))
	reload(mod, "off")
	check("a shared environment is restored exactly", changed(before, snapshot(shared)).is_empty())
	await cleanup([a, b, cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _toggles() -> void:
	settings("rain", 100, true, true)
	var e := game_env()
	var before := snapshot(e)
	var w := WorldEnvironment.new()
	w.environment = e
	await add(w)
	var mod := start_mod()
	var cam := Camera3D.new()
	await add(cam)
	reload(mod, "rain", 100, false, true)
	check("Haze off puts the fog back exactly while it keeps raining",
		changed(before, snapshot(e)).is_empty() and mod.rain_node() != null)
	reload(mod, "rain", 100, true, false)
	check("Wet look off takes the veil away, Haze on brings the fog back",
		mod.dim_node() == null and ours(cam).size() == 1 and e.fog_enabled)
	reload(mod, "rain", 100, true, true)
	check("Wet look on brings the veil back", mod.dim_node() != null and mod.dim_node().get_parent() == cam)
	await cleanup([w, cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _off_and_exit() -> void:
	settings("storm", 100)
	var e := game_env()
	var before := snapshot(e)
	var w := WorldEnvironment.new()
	w.environment = e
	await add(w)
	var mod := start_mod()
	var cam := Camera3D.new()
	await add(cam)
	check("raining before the mod is turned off", mod.rain_node() != null and e.fog_enabled)
	root.remove_child(mod)  # the mod is turned off or removed
	check("when the mod leaves the tree our nodes go at once", ours(cam).is_empty())
	check("and the fog comes back exactly", changed(before, snapshot(e)).is_empty() and not e.has_meta(META))
	var late := game_env()
	var late_w := WorldEnvironment.new()
	late_w.environment = late
	await add(late_w)
	check("once out of the tree it changes nothing new", not late.fog_enabled and ours(cam).is_empty())
	root.add_child(mod)
	await frames()
	check("added back, it rains again", mod.rain_node() != null and e.fog_enabled and late.fog_enabled)
	mod.queue_free()
	await frames()
	check("when the mod is freed everything goes", ours(cam).is_empty() and changed(before, snapshot(e)).is_empty()
		and not late.fog_enabled)
	await cleanup([w, late_w, cam])
	DirAccess.remove_absolute(SETTINGS)


func _settings_load_save() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var m0: Node = mod_script.new()
	m0._load_settings()
	check("defaults without a settings file: Rain at 100% with haze and the wet look",
		m0.preset == "rain" and m0.density == 100 and m0.haze and m0.wet)
	settings("storm", 40, false, false)
	m0._load_settings()
	check("saved settings are loaded", m0.preset == "storm" and m0.density == 40 and not m0.haze and not m0.wet)
	write_text(SETTINGS, "[rain]\npreset=\"monsoon\"\ndensity=400\n")
	m0._load_settings()
	check("an unknown preset falls back to Rain and density is capped at 100", m0.preset == "rain" and m0.density == 100)
	write_text(SETTINGS, "[rain]\ndensity=-5\n")
	m0._load_settings()
	check("density is at least 10%", m0.density == 10)
	m0.preset = "drizzle"
	m0.density = 65
	m0.haze = false
	m0.wet = true
	m0._save_settings()
	var cfg := ConfigFile.new()
	check("settings are saved", cfg.load(SETTINGS) == OK and cfg.get_value("rain", "preset") == "drizzle"
		and cfg.get_value("rain", "density") == 65 and cfg.get_value("rain", "haze") == false
		and cfg.get_value("rain", "wet") == true)
	m0.free()
	# Settings saved by another copy (a card not on the live mod) are picked up.
	var mod := start_mod()
	var cam := Camera3D.new()
	await add(cam)
	check("the live mod uses the saved settings", mod.rain_node() != null
		and mod.rain_node().amount == mod_script.particle_count("drizzle", 65, false))
	OS.delay_msec(1100)  # file times have one-second resolution
	settings("off")
	mod._poll()
	check("settings saved elsewhere apply within a second", ours(cam).is_empty())
	await cleanup([cam, mod])
	DirAccess.remove_absolute(SETTINGS)


func _card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var e := game_env()
	var before := snapshot(e)
	var w := WorldEnvironment.new()
	w.environment = e
	await add(w)
	var mod := start_mod()
	var cam := Camera3D.new()
	await add(cam)
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var picks := box.find_children("*", "OptionButton", true, false)
	var sliders := box.find_children("*", "HSlider", true, false)
	var checks := box.find_children("*", "CheckBox", true, false)
	check("card has a weather list with four presets, a density slider and two toggles",
		picks.size() == 1 and sliders.size() == 1 and checks.size() == 2 and picks[0].item_count == 4,
		"picks=%d sliders=%d checks=%d" % [picks.size(), sliders.size(), checks.size()])
	if picks.size() == 1 and sliders.size() == 1 and checks.size() == 2:
		var pick: OptionButton = picks[0]
		var slider: HSlider = sliders[0]
		var haze_box: CheckBox = checks[0]
		var wet_box: CheckBox = checks[1]
		check("the card shows Rain at 100% with haze and the wet look on", pick.get_item_text(pick.selected) == "Rain"
			and slider.value == 100 and slider.min_value == 10 and slider.max_value == 100
			and haze_box.button_pressed and wet_box.button_pressed and "haze" in haze_box.text.to_lower())
		check("the card says only your screen changes",
			box.find_children("*", "Label", true, false).any(func(l): return "Only your screen" in l.text))
		pick.select(3)
		pick.item_selected.emit(3)
		check("picking Storm applies at once", mod.rain_node() != null
			and mod.rain_node().amount == mod_script.particle_count("storm", 100, false)
			and is_equal_approx(e.fog_density, mod_script.PRESETS.storm.haze))
		slider.value = 50
		check("moving the slider applies at once", mod.rain_node().amount == mod_script.particle_count("storm", 50, false))
		check("the slider shows its value", box.find_children("*", "Label", true, false).any(func(l): return l.text == "50%"))
		haze_box.button_pressed = false
		check("unticking the haze puts the fog back at once", changed(before, snapshot(e)).is_empty())
		wet_box.button_pressed = false
		check("unticking the wet look takes the veil away at once", mod.dim_node() == null)
		var cfg := ConfigFile.new()
		check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("rain", "preset") == "storm"
			and cfg.get_value("rain", "density") == 50 and cfg.get_value("rain", "haze") == false
			and cfg.get_value("rain", "wet") == false)
		pick.select(0)
		pick.item_selected.emit(0)
		check("picking Off takes the rain away at once", ours(cam).is_empty())
		var mod2: Node = mod_script.new()
		var box2 := VBoxContainer.new()
		root.add_child(box2)
		mod2._mod_settings(box2, Hood.new())
		var pick2: OptionButton = box2.find_children("*", "OptionButton", true, false)[0]
		var slider2: HSlider = box2.find_children("*", "HSlider", true, false)[0]
		var checks2 := box2.find_children("*", "CheckBox", true, false)
		check("a new card shows the saved settings", pick2.selected == 0 and slider2.value == 50
			and not checks2[0].button_pressed and not checks2[1].button_pressed)
		mod2.free()
		box2.free()
	box.free()
	await cleanup([w, cam, mod])
	DirAccess.remove_absolute(SETTINGS)
