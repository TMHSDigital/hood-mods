extends Node

## Street Storm: lightning over the city.
##
## Bolts tear down out of the sky around you, 60 metres to a kilometre away,
## and hit the roofs and streets they meet. Each is a fresh branching bolt
## that flickers through two to four strokes, and every stroke lights the
## whole city from where it fell, with long shadows, a blue glow around the
## point it struck and a flash across the sky. The thunder comes as late as
## the strike was far (sound travels about 343 metres a second): a tearing
## crack when it's close, a long roll when it's far. A key calls a bolt down
## on whatever you're looking at.
##
## Everything is this mod's own and made in code: the bolts are meshes built
## from random midpoint displacement when they strike, the flashes are a
## DirectionalLight3D, OmniLight3Ds and a screen tint, and the thunder is
## generated when the mod loads. The 3D nodes live under one Node3D marked
## with MARK in the world of the camera the game draws with. Nothing of the
## game's is changed. A client mod: the storm is on your screen only, so it
## works in co-op without the others having it (they won't see your bolts).

const SETTINGS_PATH := "user://mod_settings/street_storm.cfg"
const SECTION := "storm"
const MARK := "street_storm"

const MODES := {"always": "All the time", "night": "At night", "rain": "When Street Rain's rain falls",
	"key": "Only when I press the key"}
const MODE_ORDER := ["always", "night", "rain", "key"]
const PACES := {
	"rare": {"name": "Now and then", "gap": Vector2(25, 60)},
	"stormy": {"name": "Stormy", "gap": Vector2(8, 20)},
	"violent": {"name": "Violent", "gap": Vector2(2.5, 7)},
}
const PACE_ORDER := ["rare", "stormy", "violent"]
const KEYS := {
	"k": {"name": "K", "key": KEY_K},
	"j": {"name": "J", "key": KEY_J},
	"b": {"name": "B", "key": KEY_B},
	"h": {"name": "H", "key": KEY_H},
	"mouse5": {"name": "Mouse button 5", "mouse": MOUSE_BUTTON_XBUTTON2},
	"mouse4": {"name": "Mouse button 4", "mouse": MOUSE_BUTTON_XBUTTON1},
}
const KEY_ORDER := ["k", "j", "b", "h", "mouse5", "mouse4"]
const RAIN_MARK := "street_rain"   # the meta Street Rain puts on its rain

## The strokes of a strike: [start, peak, decay] in seconds.
const STROKES := [[0.0, 1.0, 0.045], [0.11, 0.55, 0.05], [0.2, 0.85, 0.07], [0.42, 0.35, 0.12]]
const STRIKE_LIFE := 1.0
const NIGHT_FROM := 20
const NIGHT_UNTIL := 5
const CLOUD := 320.0          # metres above you the bolts start
const NEAR := 60.0
const CLOSE := 150.0          # strikes nearer than this are rare
const FAR := 1000.0
const AIM_RANGE := 600.0      # metres the key looks for something to hit
const AHEAD := 200.0          # where the key's bolt falls when it finds nothing
const MAX_LIVE := 3
const COOLDOWN := 1.0
const SKY_ENERGY := 2.6       # the directional flash at a stroke's peak
const GLOW_ENERGY := 18.0     # the omni light where it struck
const GLOW_RANGE := 220.0
const TINT_ALPHA := 0.22      # the screen flash at a stroke's peak
const FLASH_COLOR := Color(0.72, 0.78, 1.0)
const SOUND_SPEED := 343.0
const MAX_DELAY := 4.0
const MIX_RATE := 16000
const THUNDER_SECONDS := 6.0

const BOLT_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform float level = 1.0;
uniform vec4 tint : source_color = vec4(0.6, 0.68, 1.0, 1.0);

void fragment() {
	float x = abs(UV.y * 2.0 - 1.0);
	float core = 1.0 - smoothstep(0.0, 0.3, x);
	float glow = pow(1.0 - x, 2.5);
	ALBEDO = (tint.rgb * glow * 1.6 + vec3(1.0) * core * 2.2) * COLOR.r * level;
}
"""

var hood
var mod_id := "street_storm"
var mode := "always"
var pace := "stormy"
var key_id := ""              # "" until chosen: default_key() then
var volume := 80              # %
var shadows := true
## Only strike on the key while you play (the mouse is captured); the tests turn this off.
var gameplay_only := true

var rng := RandomNumberGenerator.new()
var container: Node3D
var sky_light: DirectionalLight3D
var strikes: Array = []       # {bolt, glow, t, power, strokes, top, ground}
var pending_thunder: Array = []   # {at, id, db}
var next_strike := 4.0
var cooldown := 0.0
var level := 0.0              # the brightest stroke now, 0 to 1
var _want_aim := false
var _reload_in := 0.0
var _tint_layer: CanvasLayer
var _tint: ColorRect
var _bolt_shader: Shader
var _bake_task := -1
var _baked := {}
var _streams := {}


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	rng.randomize()
	_load_settings()
	start_bake()
	set_physics_process(true)
	if hood != null and hood.has_method("log_info"):
		hood.log_info("Street Storm ready (%s, %s)" % [mode, KEYS[current_key()]["name"]], mod_id)


func _exit_tree() -> void:
	clear()
	if _bake_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


func _physics_process(delta: float) -> void:
	tick(delta)   # here, so the rays that find the ground can read the world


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
		_want_aim = true   # struck on the next physics frame, where the aim ray can run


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


## True while Street Rain's rain is falling on [param camera].
static func rain_falling(camera: Node) -> bool:
	for c in camera.get_children():
		if c.has_meta(RAIN_MARK) and c is Node3D and (c as Node3D).visible:
			return true
	return false


## Should bolts fall by themselves now? Without a clock to read, "night"
## storms go on at any hour.
func storm_time(camera: Node) -> bool:
	match mode:
		"always":
			return true
		"night":
			var hour := clock_hour()
			return hour < 0 or is_night(hour)
		"rain":
			return rain_falling(camera)
	return false


# --- The storm ----------------------------------------------------------------------------

## The camera the game draws with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## The physics bodies the camera rides on (you, your car): the aim ray passes through them.
static func riders(camera: Node) -> Array:
	var out := []
	var n := camera
	while n != null:
		if n is CollisionObject3D:
			out.append((n as CollisionObject3D).get_rid())
		n = n.get_parent()
	return out


func tick(delta: float) -> void:
	_reload_in -= delta
	if _reload_in <= 0.0:
		_reload_in = 2.0
		_load_settings()   # the settings card may belong to another copy of this script
	cooldown = maxf(0.0, cooldown - delta)
	var camera := active_camera()
	if camera == null:
		clear()   # no world on screen: nothing to strike
		_want_aim = false
		return
	_ensure_nodes(camera)
	if _want_aim:
		_want_aim = false
		strike_at_aim()
	if storm_time(camera):
		next_strike -= delta
		if next_strike <= 0.0:
			var gap: Vector2 = PACES[pace]["gap"]
			next_strike = rng.randf_range(gap.x, gap.y)
			strike_around(camera)
	_update(delta)


func _ensure_nodes(camera: Camera3D) -> void:
	var world_root := camera.get_viewport()
	if container == null or not is_instance_valid(container) or container.get_parent() != world_root:
		clear()
		container = Node3D.new()
		container.name = "StreetStorm"
		container.set_meta(MARK, true)
		world_root.add_child(container)
		sky_light = DirectionalLight3D.new()
		sky_light.name = "StormSky"
		sky_light.light_color = FLASH_COLOR
		sky_light.light_energy = 0.0
		sky_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY   # no sun disc in the game's sky
		sky_light.visible = false
		container.add_child(sky_light)
	sky_light.shadow_enabled = shadows
	if _tint_layer == null or not is_instance_valid(_tint_layer):
		_tint_layer = CanvasLayer.new()
		_tint_layer.name = "StreetStormFlash"
		_tint_layer.layer = -1   # under the game's HUD
		_tint_layer.set_meta(MARK, true)
		_tint = ColorRect.new()
		_tint.set_anchors_preset(Control.PRESET_FULL_RECT)
		_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		_tint.material = mat
		_tint.color = Color(FLASH_COLOR, 0.0)
		_tint_layer.add_child(_tint)
		add_child(_tint_layer)


## Takes every bolt, light, flash and pending thunder away.
func clear() -> void:
	if container != null and is_instance_valid(container):
		container.visible = false   # its parent may be busy: free it after this frame
		container.queue_free()
	container = null
	sky_light = null
	strikes.clear()
	pending_thunder.clear()
	level = 0.0
	if _tint != null and is_instance_valid(_tint):
		_tint.color = Color(FLASH_COLOR, 0.0)


## Where a bolt coming down at [param x], [param z] lands: the first thing it
## meets (a roof, a street), or [param floor_y] if the world there is empty.
static func landing(space: PhysicsDirectSpaceState3D, x: float, z: float, top_y: float, floor_y: float) -> Vector3:
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, top_y, z), Vector3(x, floor_y - 150.0, z))
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			return hit["position"]
	return Vector3(x, floor_y, z)


func _space(camera: Camera3D) -> PhysicsDirectSpaceState3D:
	var world := camera.get_world_3d()
	return world.direct_space_state if world != null else null


## A bolt on a random spot around the camera.
func strike_around(camera: Camera3D) -> bool:
	var angle := rng.randf() * TAU
	var dist := rng.randf_range(NEAR, CLOSE) if rng.randf() < 0.1 else rng.randf_range(CLOSE, FAR)
	var spot := camera.global_position + Vector3(cos(angle), 0.0, sin(angle)) * dist
	var top_y := camera.global_position.y + CLOUD
	return strike(landing(_space(camera), spot.x, spot.z, top_y, camera.global_position.y - 2.0))


## A bolt on whatever the camera looks at (or AHEAD metres on, if nothing).
func strike_at_aim() -> bool:
	if cooldown > 0.0:
		return false
	var camera := active_camera()
	if camera == null:
		return false
	_ensure_nodes(camera)
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var space := _space(camera)
	var spot := Vector3.ZERO
	var found := false
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(from, from + forward * AIM_RANGE)
		q.exclude = riders(camera)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			spot = hit["position"]
			found = true
	if not found:
		var flat := Vector3(forward.x, 0.0, forward.z)
		flat = flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
		var ahead := from + flat * AHEAD
		spot = landing(space, ahead.x, ahead.z, from.y + CLOUD, from.y - 2.0)
	if strike(spot):
		cooldown = COOLDOWN
		return true
	return false


## A bolt from the clouds down to [param ground].
func strike(ground: Vector3) -> bool:
	if container == null or not is_instance_valid(container) or strikes.size() >= MAX_LIVE:
		return false
	var camera := active_camera()
	var eye := camera.global_position if camera != null else ground + Vector3(0, 0, 100)
	var top := Vector3(ground.x + rng.randf_range(-40, 40), eye.y + CLOUD, ground.z + rng.randf_range(-40, 40))
	if top.y < ground.y + 60.0:
		top.y = ground.y + 60.0
	var dist := Vector2(eye.x, eye.z).distance_to(Vector2(ground.x, ground.z))
	var power := clampf(1.15 - dist / 1400.0, 0.4, 1.0)
	var bolt := MeshInstance3D.new()
	bolt.name = "Bolt"
	bolt.mesh = bolt_mesh(make_strands(top, ground, rng), eye, clampf(eye.distance_to(ground) * 0.007, 1.0, 8.0))
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	if _bolt_shader == null:
		_bolt_shader = Shader.new()
		_bolt_shader.code = BOLT_SHADER
	mat.shader = _bolt_shader
	bolt.material_override = mat
	container.add_child(bolt, true)
	var glow := OmniLight3D.new()
	glow.name = "StrikeGlow"
	glow.light_color = FLASH_COLOR
	glow.omni_range = GLOW_RANGE
	glow.light_energy = 0.0
	container.add_child(glow, true)
	glow.global_position = ground + Vector3(0, 25, 0)
	var strokes := STROKES.slice(0, rng.randi_range(2, STROKES.size()))
	strikes.append({"bolt": bolt, "glow": glow, "t": 0.0, "power": power, "strokes": strokes,
		"top": top, "ground": ground})
	var id := "crack" if dist < 300.0 else ("roll_a" if rng.randf() < 0.5 else "roll_b")
	var db := lerpf(0.0, -14.0, clampf((dist - 100.0) / 1100.0, 0.0, 1.0))
	_thunder(id, db, minf(dist / SOUND_SPEED, MAX_DELAY))
	return true


## How bright a strike is [param t] seconds in.
static func flash_level(strokes: Array, t: float) -> float:
	var out := 0.0
	for s in strokes:
		var d := t - float(s[0])
		if d >= 0.0:
			out = maxf(out, float(s[1]) * exp(-d / float(s[2])))
	return out


func _update(delta: float) -> void:
	level = 0.0
	var brightest: Dictionary = {}
	for s in strikes.duplicate():
		s["t"] += delta
		var bolt: MeshInstance3D = s["bolt"]
		if s["t"] > STRIKE_LIFE or not is_instance_valid(bolt):
			strikes.erase(s)
			for key in ["bolt", "glow"]:
				if is_instance_valid(s[key]):
					s[key].queue_free()
			continue
		var lit: float = flash_level(s["strokes"], s["t"]) * s["power"]
		# The channel stays faintly lit between strokes for the first half second.
		var seen := maxf(lit, 0.12 * (1.0 - smoothstep(0.3, 0.6, s["t"])))
		(bolt.material_override as ShaderMaterial).set_shader_parameter("level", seen)
		(s["glow"] as OmniLight3D).light_energy = GLOW_ENERGY * lit
		if lit > level:
			level = lit
			brightest = s
	if sky_light != null and is_instance_valid(sky_light):
		sky_light.light_energy = SKY_ENERGY * level
		sky_light.visible = level > 0.01
		if not brightest.is_empty():
			var camera := active_camera()
			var eye: Vector3 = camera.global_position if camera != null else Vector3.ZERO
			var dir: Vector3 = eye - (brightest["top"] as Vector3)
			if dir.length() > 0.01:
				var up := Vector3.FORWARD if absf(dir.normalized().y) > 0.98 else Vector3.UP
				sky_light.basis = Basis.looking_at(dir, up)   # the container sits at the origin
	if _tint != null and is_instance_valid(_tint):
		_tint.color = Color(FLASH_COLOR, TINT_ALPHA * level)
	for p in pending_thunder.duplicate():
		p["at"] -= delta
		if p["at"] <= 0.0:
			pending_thunder.erase(p)
			_play(p["id"], p["db"])


# --- Bolts, made in code ------------------------------------------------------------------

## A jagged line from [param a] to [param b]: each pass puts a kink in the
## middle of every piece, sideways by up to [param rough] of its length.
static func jagged(a: Vector3, b: Vector3, rng2: RandomNumberGenerator, passes: int, rough: float) -> PackedVector3Array:
	var pts := PackedVector3Array([a, b])
	for _p in passes:
		var next := PackedVector3Array()
		for i in pts.size() - 1:
			var p := pts[i]
			var q := pts[i + 1]
			var kink := Vector3(rng2.randf_range(-1, 1), rng2.randf_range(-0.25, 0.25), rng2.randf_range(-1, 1))
			next.append(p)
			next.append((p + q) * 0.5 + kink * p.distance_to(q) * rough)
		next.append(pts[pts.size() - 1])
		pts = next
	return pts


## The main channel from [param top] to [param ground] and three to six
## branches off its upper part: [{points, width, glow}].
static func make_strands(top: Vector3, ground: Vector3, rng2: RandomNumberGenerator) -> Array:
	var main := jagged(top, ground, rng2, 7, 0.32)
	var out := [{"points": main, "width": 1.0, "glow": 1.0}]
	var length := top.distance_to(ground)
	for _b in rng2.randi_range(3, 6):
		var from := main[rng2.randi_range(int(main.size() * 0.08), int(main.size() * 0.65))]
		var dir := Vector3(rng2.randf_range(-1, 1), -rng2.randf_range(0.6, 1.3), rng2.randf_range(-1, 1)).normalized()
		var to := from + dir * length * rng2.randf_range(0.12, 0.3)
		out.append({"points": jagged(from, to, rng2, 5, 0.35), "width": 0.45, "glow": 0.55})
	return out


## The strands as ribbons turned to face [param eye], [param width] metres wide
## for the main channel. UV.y runs across a ribbon; COLOR.r is its glow.
static func bolt_mesh(strands: Array, eye: Vector3, width: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	for strand in strands:
		var pts: PackedVector3Array = strand["points"]
		var w: float = width * float(strand["width"]) * 0.5
		var c := Color(float(strand["glow"]), 0, 0)
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var along := (b - a).normalized()
			var side := along.cross((a + b) * 0.5 - eye).normalized() * w
			if side == Vector3.ZERO:
				side = Vector3.RIGHT * w
			var a2 := a - along * w * 0.5   # overlap the joints
			var b2 := b + along * w * 0.5
			for v in [[a2 - side, 0.0], [a2 + side, 1.0], [b2 + side, 1.0],
					[a2 - side, 0.0], [b2 + side, 1.0], [b2 - side, 0.0]]:
				verts.append(v[0])
				uvs.append(Vector2(0.0, v[1]))
				colors.append(c)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# --- Thunder, made in code -------------------------------------------------------------

func start_bake() -> void:
	if _bake_task >= 0 or not _streams.is_empty():
		return
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		_baked = {"crack": pcm16(thunder_samples(21, true)), "roll_a": pcm16(thunder_samples(22, false)),
			"roll_b": pcm16(thunder_samples(23, false))})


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


func _thunder(id: String, db: float, delay: float) -> void:
	if volume <= 0:
		return
	pending_thunder.append({"at": delay, "id": id, "db": db})


func _play(id: String, db: float) -> void:
	_finish_bake()
	if not _streams.has(id) or container == null or not is_instance_valid(container):
		return
	var p := AudioStreamPlayer.new()
	p.name = "Thunder"
	p.set_meta(MARK, true)
	p.stream = _streams[id]
	p.volume_db = db + linear_to_db(volume / 100.0)
	for bus in [&"Ambience", &"Sfx"]:
		if AudioServer.get_bus_index(bus) >= 0:
			p.bus = bus
			break
	container.add_child(p, true)
	p.finished.connect(p.queue_free)
	p.play()


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in samples.size():
		out.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return out


## Thunder: a deep rumble that rolls in waves. [param near] thunder starts
## with a tearing crack and a thump; far thunder swells in softly and duller.
static func thunder_samples(seed_value: int, near: bool) -> PackedFloat32Array:
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = seed_value
	var n := int(THUNDER_SECONDS * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var rolls := []
	var at := 0.0 if near else rng2.randf_range(0.0, 0.3)
	var amp := 1.0
	for _r in rng2.randi_range(5, 8):
		rolls.append([at, amp])
		at += rng2.randf_range(0.25, 0.9)
		amp *= rng2.randf_range(0.6, 0.95)
	var a1 := 0.09 if near else 0.04
	var a2 := 0.14 if near else 0.07
	var attack := 0.03 if near else 0.35
	var low := 0.0
	var lower := 0.0
	var peak := 0.0
	for i in n:
		var t := float(i) / MIX_RATE
		low += (rng2.randf_range(-1.0, 1.0) - low) * a1
		lower += (low - lower) * a2
		var env := 0.0
		for r in rolls:
			var d: float = t - float(r[0])
			if d >= 0.0:
				env += float(r[1]) * minf(1.0, d / attack) * exp(-d / 0.75)
		out[i] = lower * env
		peak = maxf(peak, absf(out[i]))
	var gain := 0.8 / peak if peak > 0.0 else 0.0
	var fade_from := n - int(0.5 * MIX_RATE)
	for i in n:
		var t := float(i) / MIX_RATE
		var v := out[i] * gain
		if near:
			v += rng2.randf_range(-1.0, 1.0) * 0.9 * exp(-t / 0.03)       # the crack
			if t < 0.35 and rng2.randf() < 0.004:
				v += rng2.randf_range(-0.7, 0.7)                           # tearing
			v += sin(TAU * 44.0 * t) * 0.5 * exp(-t / 0.35)                # the thump
		if i > fade_from:
			v *= float(n - i) / (n - fade_from)
		out[i] = clampf(v, -1.0, 1.0)
	return out


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var modes := _pick(box, "Lightning", MODE_ORDER.map(func(id): return MODES[id]), MODE_ORDER.find(mode))
	var paces := _pick(box, "How often", PACE_ORDER.map(func(id): return PACES[id]["name"]), PACE_ORDER.find(pace))
	var keys := _pick(box, "Strike key", KEY_ORDER.map(func(id): return KEYS[id]["name"]), KEY_ORDER.find(current_key()))
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Thunder volume"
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
	var shadow_box := CheckBox.new()
	shadow_box.text = "Shadows from the flashes"
	shadow_box.button_pressed = shadows
	box.add_child(shadow_box)
	var note := Label.new()
	note.text = "The key strikes whatever you look at. Only you see the storm."
	box.add_child(note)
	modes.item_selected.connect(func(i: int) -> void:
		mode = MODE_ORDER[clampi(i, 0, MODE_ORDER.size() - 1)]
		_save_settings())
	paces.item_selected.connect(func(i: int) -> void:
		pace = PACE_ORDER[clampi(i, 0, PACE_ORDER.size() - 1)]
		_save_settings())
	keys.item_selected.connect(func(i: int) -> void:
		key_id = KEY_ORDER[clampi(i, 0, KEY_ORDER.size() - 1)]
		_save_settings())
	slider.value_changed.connect(func(v: float) -> void:
		volume = clampi(int(v), 0, 100)
		shown.text = "%d%%" % volume
		_save_settings())
	shadow_box.toggled.connect(func(v: bool) -> void:
		shadows = v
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
	mode = String(cfg.get_value(SECTION, "mode", "always"))
	if not MODES.has(mode):
		mode = "always"
	pace = String(cfg.get_value(SECTION, "pace", "stormy"))
	if not PACES.has(pace):
		pace = "stormy"
	key_id = String(cfg.get_value(SECTION, "key", ""))
	if not KEYS.has(key_id):
		key_id = ""
	volume = clampi(int(cfg.get_value(SECTION, "volume", 80)), 0, 100)
	shadows = bool(cfg.get_value(SECTION, "shadows", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "mode", mode)
	cfg.set_value(SECTION, "pace", pace)
	cfg.set_value(SECTION, "key", key_id)
	cfg.set_value(SECTION, "volume", volume)
	cfg.set_value(SECTION, "shadows", shadows)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null and hood.has_method("log_info"):
		hood.log_info("Street Storm: could not save settings (error %d)" % err, mod_id)
