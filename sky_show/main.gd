extends Node

## Sky Show: fireworks over the city.
##
## At night (by the game's clock, when the mod can find it) shows go up
## around you: salvos of rockets climb from the streets 90 to 220 metres away
## with a whistle and a glowing trail, then burst high over the roofs as
## peonies, tilted rings, golden willows or crackling stars. Each burst lights
## the city around it in its colour for a moment, and its boom arrives late,
## as far away as it was (sound travels about 343 metres a second). A key
## launches one rocket 120 metres ahead of you whenever you like.
##
## Everything is this mod's own: the rockets, sparks and flashes are plain
## Godot nodes (CPUParticles3D, OmniLight3D) under one Node3D, marked with
## MARK, in the world of the camera the game draws with; the sounds are made
## in code when the mod loads. Nothing of the game's is changed. A client
## mod: the show is on your screen only, so it works in co-op without the
## others having it (they won't see your fireworks).

const SETTINGS_PATH := "user://mod_settings/sky_show.cfg"
const SECTION := "show"
const MARK := "sky_show"

const MODES := {"night": "Shows at night", "always": "Shows day and night", "key": "Only when I press the key"}
const MODE_ORDER := ["night", "always", "key"]
const SIZES := {
	"calm": {"name": "Calm", "gap": Vector2(25, 50), "shells": Vector2i(2, 4)},
	"festival": {"name": "Festival", "gap": Vector2(10, 22), "shells": Vector2i(4, 7)},
	"finale": {"name": "Grand finale", "gap": Vector2(4, 9), "shells": Vector2i(6, 10)},
}
const SIZE_ORDER := ["calm", "festival", "finale"]
const KEYS := {
	"o": {"name": "O", "key": KEY_O},
	"i": {"name": "I", "key": KEY_I},
	"t": {"name": "T", "key": KEY_T},
	"mouse5": {"name": "Mouse button 5", "mouse": MOUSE_BUTTON_XBUTTON2},
	"mouse4": {"name": "Mouse button 4", "mouse": MOUSE_BUTTON_XBUTTON1},
}
const KEY_ORDER := ["o", "i", "t", "mouse5", "mouse4"]
const PALETTE := [Color(1.0, 0.25, 0.3), Color(0.3, 0.6, 1.0), Color(0.4, 1.0, 0.45),
	Color(1.0, 0.85, 0.3), Color(0.85, 0.4, 1.0), Color(1.0, 0.5, 0.15), Color(0.4, 1.0, 1.0)]
const KINDS := ["peony", "peony", "ring", "willow", "crackle"]

const NIGHT_FROM := 20        # the game's clock hour shows start
const NIGHT_UNTIL := 5        # and end
const NEAR := 90.0            # metres from you rockets go up, at least
const FAR := 220.0
const AHEAD := 120.0          # metres ahead for the key's rocket
const RISE_SPEED := 45.0      # metres per second
const MIN_HEIGHT := 55.0
const MAX_HEIGHT := 95.0
const SOUND_SPEED := 343.0
const MAX_LIVE := 14          # rockets and bursts at once
const FLASH_ENERGY := 30.0
const FLASH_RANGE := 200.0
const MIX_RATE := 22050

var hood
var mod_id := "sky_show"
var mode := "night"
var size_id := "festival"
var key_id := ""              # "" until chosen: default_key() then
var volume := 80              # %
## Only launch on the key while you play (the mouse is captured); the tests turn this off.
var gameplay_only := true

var rng := RandomNumberGenerator.new()
var container: Node3D
var rockets: Array = []       # {node, vel, fuse, color, kind}
var bursts: Array = []        # {node, life, start_in (optional: seconds until it goes off)}
var flashes: Array = []       # {light, t}
var pending_sounds: Array = []  # {at, id, pos, db}
var salvo_left := 0
var next_shell := 0.0
var next_salvo := 3.0
var _reload_in := 0.0
var _bake_task := -1
var _baked := {}
var _streams := {}
var _spark_mesh: QuadMesh


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	rng.randomize()
	_load_settings()
	start_bake()
	set_process(true)
	if hood != null and hood.has_method("log_info"):
		hood.log_info("Sky Show ready (%s, %s)" % [mode, KEYS[current_key()]["name"]], mod_id)


func _exit_tree() -> void:
	clear()
	if _bake_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


func _process(delta: float) -> void:
	tick(delta)


# --- Keys ----------------------------------------------------------------------------

## True if one of the game's own input actions uses this key or button.
static func key_taken(k: Dictionary) -> bool:
	for action in InputMap.get_actions():
		if String(action).begins_with("ui_"):
			continue
		for e in InputMap.action_get_events(action):
			if k.has("key") and e is InputEventKey \
					and (e.keycode == k["key"] or e.physical_keycode == k["key"]):
				return true
			if k.has("mouse") and e is InputEventMouseButton and e.button_index == k["mouse"]:
				return true
	return false


## The first key in KEY_ORDER the game doesn't use.
static func default_key() -> String:
	for id in KEY_ORDER:
		if not key_taken(KEYS[id]):
			return id
	return KEY_ORDER[0]


func current_key() -> String:
	return key_id if KEYS.has(key_id) else default_key()


func _input(event: InputEvent) -> void:
	var k: Dictionary = KEYS[current_key()]
	var hit := false
	if k.has("key") and event is InputEventKey and event.pressed and not event.echo:
		hit = event.keycode == k["key"] or event.physical_keycode == k["key"]
	elif k.has("mouse") and event is InputEventMouseButton and event.pressed:
		hit = event.button_index == k["mouse"]
	if hit and (not gameplay_only or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED):
		launch_ahead()


# --- When ----------------------------------------------------------------------------

## The game's clock hour, or -1 if this mod can't find the clock.
func clock_hour() -> int:
	if not is_inside_tree():
		return -1
	for n in get_tree().root.get_children():
		if n.has_method("clock_string") and n.has_method("clock_hour"):
			var hour = n.clock_hour()
			if hour is int or hour is float:
				return int(hour)
	return -1


static func is_night(hour: int) -> bool:
	return hour >= NIGHT_FROM or hour < NIGHT_UNTIL


## Should shows go up by themselves now? Without a clock to read, "night"
## shows go up at any hour.
func show_time() -> bool:
	if mode == "always":
		return true
	if mode == "night":
		var hour := clock_hour()
		return hour < 0 or is_night(hour)
	return false


# --- Running the show -------------------------------------------------------------------

## The camera the game draws with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


func tick(delta: float) -> void:
	_reload_in -= delta
	if _reload_in <= 0.0:
		_reload_in = 2.0
		_load_settings()   # the settings card may belong to another copy of this script
	var camera := active_camera()
	if camera == null:
		clear()   # no world on screen: nothing to show it in
		return
	_ensure_container(camera)
	if show_time():
		next_salvo -= delta
		if next_salvo <= 0.0 and salvo_left <= 0:
			var size: Dictionary = SIZES[size_id]
			salvo_left = rng.randi_range(size["shells"].x, size["shells"].y)
			next_salvo = rng.randf_range(size["gap"].x, size["gap"].y)
			next_shell = 0.0
	else:
		salvo_left = 0
	if salvo_left > 0:
		next_shell -= delta
		if next_shell <= 0.0:
			launch_around(camera)
			salvo_left -= 1
			next_shell = rng.randf_range(0.25, 0.9)
	_update(delta)


func _ensure_container(camera: Camera3D) -> void:
	var world_root := camera.get_viewport()
	if container != null and is_instance_valid(container) and container.get_parent() == world_root:
		return
	clear()
	container = Node3D.new()
	container.name = "SkyShow"
	container.set_meta(MARK, true)
	world_root.add_child(container)


## Removes every rocket, burst, flash and sound of the show.
func clear() -> void:
	if container != null and is_instance_valid(container):
		container.visible = false   # its parent may be busy (the mod leaving it): free it after this frame
		container.queue_free()
	container = null
	rockets.clear()
	bursts.clear()
	flashes.clear()
	pending_sounds.clear()
	salvo_left = 0


func live() -> int:
	return rockets.size() + bursts.size()


## Launches a rocket from a random street around the camera.
func launch_around(camera: Camera3D) -> bool:
	var angle := rng.randf() * TAU
	var base := camera.global_position + Vector3(cos(angle), 0.0, sin(angle)) * rng.randf_range(NEAR, FAR)
	base.y = camera.global_position.y - 3.0
	return launch(base)


## Launches a rocket AHEAD metres in front of the camera.
func launch_ahead() -> bool:
	var camera := active_camera()
	if camera == null:
		return false
	_ensure_container(camera)
	var forward := -camera.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length() > 0.01 else Vector3.FORWARD
	var base := camera.global_position + forward * AHEAD
	base.y = camera.global_position.y - 3.0
	return launch(base)


func launch(base: Vector3) -> bool:
	if container == null or live() >= MAX_LIVE:
		return false
	var rocket := Node3D.new()
	rocket.name = "Rocket"
	container.add_child(rocket, true)
	rocket.global_position = base
	var head := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.35
	ball.height = 0.7
	head.mesh = ball
	head.material_override = _glow_material(false)
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rocket.add_child(head)
	var trail := _sparks(36, 0.9, Color(1.0, 0.8, 0.45))
	trail.name = "Trail"
	trail.one_shot = false
	trail.explosiveness = 0.0
	trail.spread = 12.0
	trail.direction = Vector3.DOWN
	trail.initial_velocity_min = 2.0
	trail.initial_velocity_max = 5.0
	trail.gravity = Vector3(0, -3, 0)
	rocket.add_child(trail)
	trail.emitting = true
	var height := rng.randf_range(MIN_HEIGHT, MAX_HEIGHT)
	rockets.append({"node": rocket, "vel": Vector3(rng.randf_range(-3, 3), RISE_SPEED, rng.randf_range(-3, 3)),
		"fuse": height / RISE_SPEED, "color": PALETTE[rng.randi() % PALETTE.size()],
		"kind": KINDS[rng.randi() % KINDS.size()]})
	_sound_at("whistle", base, -8.0)
	return true


func _update(delta: float) -> void:
	for r in rockets.duplicate():
		var node: Node3D = r["node"]
		if not is_instance_valid(node):
			rockets.erase(r)
			continue
		r["vel"] += Vector3(0, -4.0, 0) * delta
		node.global_position += r["vel"] * delta
		r["fuse"] -= delta
		if r["fuse"] <= 0.0:
			rockets.erase(r)
			burst(node.global_position, r["color"], r["kind"])
			node.get_child(0).visible = false
			(node.get_node("Trail") as CPUParticles3D).emitting = false
			bursts.append({"node": node, "life": 1.0})   # let the trail fade out
	for b in bursts.duplicate():
		b["life"] -= delta
		if b.has("start_in"):
			b["start_in"] -= delta
			if b["start_in"] <= 0.0:
				b.erase("start_in")
				if is_instance_valid(b["node"]):
					(b["node"] as CPUParticles3D).restart()
		if b["life"] <= 0.0 or not is_instance_valid(b["node"]):
			bursts.erase(b)
			if is_instance_valid(b["node"]):
				b["node"].queue_free()
	for f in flashes.duplicate():
		f["t"] += delta
		var light: OmniLight3D = f["light"]
		if f["t"] > 1.2 or not is_instance_valid(light):
			flashes.erase(f)
			if is_instance_valid(light):
				light.queue_free()
		else:
			light.light_energy = FLASH_ENERGY * exp(-f["t"] * 3.2)
	for s in pending_sounds.duplicate():
		s["at"] -= delta
		if s["at"] <= 0.0:
			pending_sounds.erase(s)
			_play_at(s["id"], s["pos"], s["db"])


## A burst of [param kind] in [param color] at [param pos], with its flash and boom.
func burst(pos: Vector3, color: Color, kind: String) -> void:
	if container == null:
		return
	var p := _sparks(240, 2.6, color)
	p.name = "Burst"
	p.spread = 180.0
	p.initial_velocity_min = 30.0
	p.initial_velocity_max = 36.0
	p.gravity = Vector3(0, -4, 0)
	p.damping_min = 5.0
	p.damping_max = 6.5
	match kind:
		"ring":
			p.flatness = 1.0
			p.amount = 140
			p.rotation = Vector3(rng.randf_range(-0.9, 0.9), rng.randf() * TAU, rng.randf_range(-0.9, 0.9))
		"willow":
			p.color_ramp = _ramp(Color(1.0, 0.75, 0.3))
			p.lifetime = 4.0
			p.initial_velocity_min = 16.0
			p.initial_velocity_max = 21.0
			p.gravity = Vector3(0, -7, 0)
			p.damping_min = 5.0
			p.damping_max = 6.0
		"crackle":
			var pop := _sparks(70, 0.5, Color(1, 1, 1))
			pop.name = "Crackle"
			pop.spread = 180.0
			pop.initial_velocity_min = 8.0
			pop.initial_velocity_max = 14.0
			pop.gravity = Vector3.ZERO
			container.add_child(pop, true)
			pop.global_position = pos
			pop.emitting = false
			bursts.append({"node": pop, "life": 2.0, "start_in": 0.9})
	container.add_child(p, true)
	p.global_position = pos
	p.emitting = true
	bursts.append({"node": p, "life": p.lifetime + 0.4})
	var light := OmniLight3D.new()
	light.name = "Flash"
	light.light_color = color
	light.omni_range = FLASH_RANGE
	light.light_energy = FLASH_ENERGY
	light.shadow_enabled = false
	container.add_child(light, true)
	light.global_position = pos
	flashes.append({"light": light, "t": 0.0})
	var camera := active_camera()
	var delay := 0.0
	if camera != null:
		delay = minf(camera.global_position.distance_to(pos) / SOUND_SPEED, 1.2)
	_sound_at("boom", pos, 0.0, delay)
	if kind == "crackle":
		_sound_at("crackle", pos, -4.0, delay + 0.9)


## Sparks that glow in [param color] and fade out over [param lifetime].
func _sparks(amount: int, lifetime: float, color: Color) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.set_meta(MARK, true)
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.explosiveness = 1.0
	p.local_coords = false
	p.emitting = false
	p.mesh = _spark()
	p.color_ramp = _ramp(color)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.2
	p.randomness = 0.3
	return p


func _spark() -> QuadMesh:
	if _spark_mesh == null:
		_spark_mesh = QuadMesh.new()
		_spark_mesh.size = Vector2(1.5, 1.5)
		_spark_mesh.material = _glow_material(true)
	return _spark_mesh


func _glow_material(particles: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = particles
	m.albedo_color = Color(1, 1, 1) if particles else Color(1.0, 0.85, 0.5)
	if particles:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	return m


static func _ramp(color: Color) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.15, 0.7, 1.0])
	var dim := color.darkened(0.4)
	dim.a = 0.0
	g.colors = PackedColorArray([Color(1, 1, 1, 1), color, color, dim])
	return g


# --- Sound, made in code --------------------------------------------------------------

func start_bake() -> void:
	if _bake_task >= 0 or not _streams.is_empty():
		return
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		_baked = {"boom": pcm16(boom_samples()), "whistle": pcm16(whistle_samples()),
			"crackle": pcm16(crackle_samples())})


func _finish_bake() -> void:
	if _bake_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_bake_task)
	_bake_task = -1
	for k in _baked:
		var s := AudioStreamWAV.new()
		s.format = AudioStreamWAV.FORMAT_16_BITS
		s.mix_rate = MIX_RATE
		s.data = _baked[k]
		_streams[k] = s
	_baked = {}


func _sound_at(id: String, pos: Vector3, db: float, delay := 0.0) -> void:
	if volume <= 0:
		return
	if delay > 0.0:
		pending_sounds.append({"at": delay, "id": id, "pos": pos, "db": db})
	else:
		_play_at(id, pos, db)


func _play_at(id: String, pos: Vector3, db: float) -> void:
	_finish_bake()
	if not _streams.has(id) or container == null or not is_instance_valid(container):
		return
	var p := AudioStreamPlayer3D.new()
	p.name = "SkyShowSound"
	p.set_meta(MARK, true)
	p.stream = _streams[id]
	p.volume_db = db + linear_to_db(volume / 100.0)
	p.unit_size = 60.0
	p.max_distance = 1200.0
	p.bus = &"Sfx" if AudioServer.get_bus_index(&"Sfx") >= 0 else &"Master"
	container.add_child(p, true)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in samples.size():
		out.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return out


## A burst's boom: a sharp crack, then a deep rumble that rolls away.
static func boom_samples() -> PackedFloat32Array:
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 11
	var n := int(2.4 * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var low := 0.0
	var lower := 0.0
	for i in n:
		var t := float(i) / MIX_RATE
		var noise := rng2.randf_range(-1.0, 1.0)
		low += (noise - low) * 0.05
		lower += (low - lower) * 0.08
		var crack := noise * exp(-t / 0.012)
		var rumble := lower * 9.0 * exp(-t / 0.7) * minf(1.0, t / 0.01)
		var thump := sin(TAU * 42.0 * t) * exp(-t / 0.25)
		out[i] = clampf(crack * 0.7 + rumble + thump * 0.6, -1.0, 1.0)
	return out


## A rocket's rising whistle with a hiss of sparks under it.
static func whistle_samples() -> PackedFloat32Array:
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 12
	var n := int(1.4 * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	for i in n:
		var k := float(i) / n
		phase += TAU * lerpf(700.0, 1900.0, k) / MIX_RATE
		var env := minf(1.0, k * 12.0) * (1.0 - k)
		out[i] = clampf((sin(phase) * 0.35 + rng2.randf_range(-1.0, 1.0) * 0.12) * env, -1.0, 1.0)
	return out


## The crackle after a crackling star: a second of random pops.
static func crackle_samples() -> PackedFloat32Array:
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 13
	var n := int(1.3 * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var i := 0
	while i < n:
		var pop_len := rng2.randi_range(60, 220)
		var amp := rng2.randf_range(0.3, 0.9) * (1.0 - float(i) / n)
		for j in pop_len:
			if i + j < n:
				out[i + j] = rng2.randf_range(-1.0, 1.0) * amp * exp(-float(j) / 40.0)
		i += pop_len + rng2.randi_range(80, 900)
	return out


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var modes := _pick(box, "Fireworks", MODE_ORDER.map(func(id): return MODES[id]), MODE_ORDER.find(mode))
	var sizes := _pick(box, "Show size", SIZE_ORDER.map(func(id): return SIZES[id]["name"]), SIZE_ORDER.find(size_id))
	var keys := _pick(box, "Launch key", KEY_ORDER.map(func(id): return KEYS[id]["name"]), KEY_ORDER.find(current_key()))
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Volume"
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 5
	slider.value = volume
	slider.custom_minimum_size = Vector2(180, 0)
	var shown := Label.new()
	shown.text = "%d%%" % volume
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var note := Label.new()
	note.text = "Night is %d:00 to %d:00 on the game's clock. Only you see your fireworks." % [NIGHT_FROM, NIGHT_UNTIL]
	box.add_child(note)
	modes.item_selected.connect(func(i: int) -> void:
		mode = MODE_ORDER[clampi(i, 0, MODE_ORDER.size() - 1)]
		_save_settings())
	sizes.item_selected.connect(func(i: int) -> void:
		size_id = SIZE_ORDER[clampi(i, 0, SIZE_ORDER.size() - 1)]
		_save_settings())
	keys.item_selected.connect(func(i: int) -> void:
		key_id = KEY_ORDER[clampi(i, 0, KEY_ORDER.size() - 1)]
		_save_settings())
	slider.value_changed.connect(func(v: float) -> void:
		volume = clampi(int(v), 0, 100)
		shown.text = "%d%%" % volume
		_save_settings())


func _pick(box, title: String, names: Array, selected: int) -> OptionButton:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	var pick := OptionButton.new()
	for i in names.size():
		pick.add_item(String(names[i]), i)
	pick.select(maxi(selected, 0))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	return pick


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	mode = String(cfg.get_value(SECTION, "mode", "night"))
	if not MODES.has(mode):
		mode = "night"
	size_id = String(cfg.get_value(SECTION, "size", "festival"))
	if not SIZES.has(size_id):
		size_id = "festival"
	key_id = String(cfg.get_value(SECTION, "key", ""))
	if not KEYS.has(key_id):
		key_id = ""
	volume = clampi(int(cfg.get_value(SECTION, "volume", 80)), 0, 100)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "mode", mode)
	cfg.set_value(SECTION, "size", size_id)
	cfg.set_value(SECTION, "key", key_id)
	cfg.set_value(SECTION, "volume", volume)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null and hood.has_method("log_info"):
		hood.log_info("Sky Show: could not save settings (error %d)" % err, mod_id)
