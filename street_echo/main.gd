extends Node

## Street Echo: the city's sound bounces off its walls.
##
## Four times a second the mod casts rays out from the camera in 13
## directions (eight around you, four up and out, one straight up) and works
## out how closed in you are and how far the walls are. Then it shapes a
## reverb and an echo on the game's sound to match: gunshots and engines ring
## in an alley, boom down a tunnel, slap back off the far side of a square and
## stay dry on an open road. Every change glides, so walking round a corner
## sounds like walking round a corner.
##
## The reverb and echo are plain Godot audio effects (AudioEffectReverb,
## AudioEffectDelay) that this mod adds to the end of the game's own effect
## buses ("Sfx" and "Ambience", or Master if you pick everything) and takes
## off again when it is turned off or leaves. They carry the meta MARK. The
## rays read the world and change nothing in it. A client mod: only your own
## speakers change, so it works in co-op without the others having it.

const SETTINGS_PATH := "user://mod_settings/street_echo.cfg"
const SECTION := "echo"
const MARK := "street_echo"

const TARGETS := {
	"effects": {"name": "Effects (guns, cars, steps, ambience)", "buses": ["Sfx", "Ambience"]},
	"all": {"name": "Everything, music too", "buses": ["Master"]},
}
const TARGET_ORDER := ["effects", "all"]

const RANGE := 80.0            # metres a ray looks for a wall
const START := 0.4             # metres from the camera a ray starts
const MEASURE_EVERY := 0.25    # seconds between measurements
const GLIDE := 2.5             # how fast the sound follows a change (per second)
const CEILING := 25.0          # a roof closer than this makes a tunnel or a room
const SOUND_SPEED := 343.0
const MIN_ECHO_MS := 70.0
const MAX_ECHO_MS := 900.0
const SILENT_DB := -60.0

var hood
var mod_id := "street_echo"
var enabled := true
var strength := 70             # %
var target_id := "effects"
var echoes := true

var reverb: AudioEffectReverb
var delay: AudioEffectDelay
var current := {}              # the parameters now on the effects
var goal := {}                 # the parameters the last measurement asks for
var place := ""                # what the last measurement found, for the card
var _measure_in := 0.0
var _reload_in := 0.0
var _buses: Array = []         # bus names the effects are on
var _place_label: Label        # the card's live readout, while the card is open


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	reverb = AudioEffectReverb.new()
	reverb.set_meta(MARK, true)
	reverb.dry = 1.0
	reverb.spread = 0.7
	reverb.hipass = 0.15
	reverb.predelay_feedback = 0.25
	delay = AudioEffectDelay.new()
	delay.set_meta(MARK, true)
	delay.dry = 1.0
	delay.feedback_active = false
	delay.tap1_active = true
	delay.tap2_active = true
	delay.tap1_pan = -0.3
	delay.tap2_pan = 0.35
	current = target_for({}, 0.0, false)
	goal = current.duplicate()
	if enabled:
		_apply()
	set_physics_process(true)
	if hood != null and hood.has_method("log_info"):
		hood.log_info("Street Echo ready (%s)" % ("on" if enabled else "off"), mod_id)


func _exit_tree() -> void:
	remove_effects()


func _physics_process(delta: float) -> void:
	tick(delta)


# --- Listening to the walls -----------------------------------------------------------

## The 13 directions the rays go: eight around, four up and out, one up.
static func directions() -> Array:
	var out := []
	for i in 8:
		var a := TAU * i / 8.0
		out.append(Vector3(cos(a), 0.0, sin(a)))
	for i in 4:
		var a := TAU * (i + 0.5) / 4.0
		out.append(Vector3(cos(a) * 0.8, 0.6, sin(a) * 0.8).normalized())
	out.append(Vector3.UP)
	return out


## What the rays from [param origin] find: "around" (the share of the twelve
## side rays that hit a wall), "mean" and "far" (metres to the walls they
## hit) and "roof" (metres to a roof, or -1 under open sky).
static func measure(space: PhysicsDirectSpaceState3D, origin: Vector3, exclude: Array) -> Dictionary:
	var hits := 0
	var total := 0.0
	var far := 0.0
	var roof := -1.0
	for dir in directions():
		var q := PhysicsRayQueryParameters3D.create(origin + dir * START, origin + dir * RANGE)
		q.exclude = exclude
		q.collide_with_areas = false
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var d := origin.distance_to(hit["position"])
		if dir == Vector3.UP:
			roof = d
			continue
		hits += 1
		total += d
		far = maxf(far, d)
	return {"around": hits / 12.0, "mean": total / hits if hits > 0 else 0.0, "far": far, "roof": roof}


## How closed in the place is, 0 (open ground) to 1 (a room or a tunnel).
static func enclosure(m: Dictionary) -> float:
	var around := float(m.get("around", 0.0))
	var roof := float(m.get("roof", -1.0))
	if roof >= 0.0 and roof < CEILING:
		return clampf(0.45 + 0.55 * around, 0.0, 1.0)
	return clampf(around, 0.0, 1.0)


## A name for the place, for the settings card.
static func place_name(m: Dictionary) -> String:
	if m.is_empty():
		return "nowhere yet"
	var e := enclosure(m)
	var roof := float(m.get("roof", -1.0))
	if roof >= 0.0 and roof < CEILING and e > 0.6:
		return "a tunnel or a room"
	if e > 0.6:
		return "an alley"
	if e > 0.25:
		return "a street"
	return "open ground"


## The reverb and echo settings for measurement [param m] at [param power]
## (0 to 1). With [param with_echo] off the echo taps stay silent.
static func target_for(m: Dictionary, power: float, with_echo: bool) -> Dictionary:
	var e := enclosure(m)
	var size := clampf(float(m.get("mean", 0.0)) / 40.0, 0.0, 1.0)
	var out := {
		"wet": clampf(power * 0.6 * pow(e, 1.3), 0.0, 0.6),
		"room": lerpf(0.3, 0.95, size),
		"damping": lerpf(0.55, 0.25, size),
		"predelay": lerpf(10.0, 110.0, size),
		"echo_db": SILENT_DB,
		"echo_ms": MIN_ECHO_MS,
	}
	# A distinct echo comes back from walls that are far off and few: a square,
	# a wide street. Closed rooms blur it into the reverb instead.
	var far := float(m.get("far", 0.0))
	var amount := power * sin(PI * clampf(float(m.get("around", 0.0)), 0.0, 1.0)) * smoothstep(12.0, 30.0, far)
	if with_echo and amount > 0.02:
		out["echo_db"] = maxf(SILENT_DB, linear_to_db(0.4 * amount))
		out["echo_ms"] = clampf(2.0 * far / SOUND_SPEED * 1000.0, MIN_ECHO_MS, MAX_ECHO_MS)
	return out


## The camera the game draws with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## The physics bodies the camera rides on (you, your car): the rays pass
## through them.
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
	if not enabled:
		remove_effects()
		return
	_measure_in -= delta
	if _measure_in <= 0.0:
		_measure_in = MEASURE_EVERY
		var camera := active_camera()
		var m := {}
		if camera != null and camera.get_world_3d() != null:
			m = measure(camera.get_world_3d().direct_space_state, camera.global_position, riders(camera))
		place = place_name(m)
		goal = target_for(m, strength / 100.0, echoes)
		if _place_label != null and is_instance_valid(_place_label):
			_place_label.text = "Right now you're in %s." % place
	var k := 1.0 - exp(-delta * GLIDE)
	for key in ["wet", "room", "damping", "predelay", "echo_db"]:
		current[key] = lerpf(float(current[key]), float(goal[key]), k)
	# A delay that slides makes the echo wail: it jumps instead, while it's quiet.
	if absf(float(goal["echo_ms"]) - float(current["echo_ms"])) > float(current["echo_ms"]) * 0.15 \
			or float(current["echo_db"]) < -40.0:
		current["echo_ms"] = goal["echo_ms"]
	_apply()


func _apply() -> void:
	_ensure_effects()
	reverb.wet = float(current["wet"])
	reverb.room_size = float(current["room"])
	reverb.damping = float(current["damping"])
	reverb.predelay_msec = float(current["predelay"])
	delay.tap1_delay_ms = float(current["echo_ms"])
	delay.tap1_level_db = float(current["echo_db"])
	delay.tap2_delay_ms = minf(float(current["echo_ms"]) * 1.6, 1500.0)
	delay.tap2_level_db = float(current["echo_db"]) - 7.0


## The buses the effects go on, as the game has them.
func wanted_buses() -> Array:
	var out := []
	for bus_name in TARGETS[target_id]["buses"]:
		if AudioServer.get_bus_index(bus_name) >= 0:
			out.append(bus_name)
	if out.is_empty():
		out.append(String(AudioServer.get_bus_name(0)))   # no effects bus: Master
	return out


static func _has(bus: int, effect: AudioEffect) -> bool:
	for i in AudioServer.get_bus_effect_count(bus):
		if AudioServer.get_bus_effect(bus, i) == effect:
			return true
	return false


## Puts the delay and the reverb at the end of each wanted bus (again, if the
## game rebuilt its buses) and takes them off any other.
func _ensure_effects() -> void:
	if reverb == null:
		return
	var want := wanted_buses()
	for b in AudioServer.bus_count:
		var bus_name := String(AudioServer.get_bus_name(b))
		if bus_name in want:
			if not _has(b, delay):
				AudioServer.add_bus_effect(b, delay, -1)
			if not _has(b, reverb):
				AudioServer.add_bus_effect(b, reverb, -1)
		_remove_from(b, bus_name in want)
	_buses = want


## Takes this mod's effects off bus [param b]: every one when [param keep_ours]
## is false, only strays (from an earlier copy of the mod) otherwise.
func _remove_from(b: int, keep_ours: bool) -> void:
	for i in range(AudioServer.get_bus_effect_count(b) - 1, -1, -1):
		var fx := AudioServer.get_bus_effect(b, i)
		if fx == null or not fx.has_meta(MARK):
			continue
		if keep_ours and (fx == reverb or fx == delay):
			continue
		AudioServer.remove_bus_effect(b, i)


## Takes the reverb and echo off every bus.
func remove_effects() -> void:
	for b in AudioServer.bus_count:
		_remove_from(b, false)
	_buses = []


## How many of this mod's effects are on the game's buses (for the tests).
static func effects_on(bus: String) -> int:
	var b := AudioServer.get_bus_index(bus)
	if b < 0:
		return 0
	var n := 0
	for i in AudioServer.get_bus_effect_count(b):
		var fx := AudioServer.get_bus_effect(b, i)
		if fx != null and fx.has_meta(MARK):
			n += 1
	return n


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var on_box := CheckBox.new()
	on_box.text = "Echo on"
	on_box.button_pressed = enabled
	box.add_child(on_box)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Strength"
	var slider := HSlider.new()
	slider.min_value = 10
	slider.max_value = 100
	slider.step = 5
	slider.value = strength
	slider.custom_minimum_size = Vector2(180, 0)
	var shown := Label.new()
	shown.text = "%d%%" % strength
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var trow := HBoxContainer.new()
	var tlabel := Label.new()
	tlabel.text = "Sounds"
	var targets := OptionButton.new()
	for i in TARGET_ORDER.size():
		targets.add_item(TARGETS[TARGET_ORDER[i]]["name"], i)
	targets.select(maxi(TARGET_ORDER.find(target_id), 0))
	trow.add_child(tlabel)
	trow.add_child(targets)
	box.add_child(trow)
	var echo_box := CheckBox.new()
	echo_box.text = "Echoes off far walls"
	echo_box.button_pressed = echoes
	box.add_child(echo_box)
	_place_label = Label.new()
	_place_label.text = "Right now you're in %s." % (place if place != "" else "nowhere yet")
	box.add_child(_place_label)
	var note := Label.new()
	note.text = "Only your own sound changes. Works in co-op."
	box.add_child(note)
	on_box.toggled.connect(func(v: bool) -> void:
		enabled = v
		_save_settings())
	slider.value_changed.connect(func(v: float) -> void:
		strength = clampi(int(v), 10, 100)
		shown.text = "%d%%" % strength
		_save_settings())
	targets.item_selected.connect(func(i: int) -> void:
		target_id = TARGET_ORDER[clampi(i, 0, TARGET_ORDER.size() - 1)]
		_save_settings())
	echo_box.toggled.connect(func(v: bool) -> void:
		echoes = v
		_save_settings())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	enabled = bool(cfg.get_value(SECTION, "enabled", true))
	strength = clampi(int(cfg.get_value(SECTION, "strength", 70)), 10, 100)
	target_id = String(cfg.get_value(SECTION, "sounds", "effects"))
	if not TARGETS.has(target_id):
		target_id = "effects"
	echoes = bool(cfg.get_value(SECTION, "echoes", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "enabled", enabled)
	cfg.set_value(SECTION, "strength", strength)
	cfg.set_value(SECTION, "sounds", target_id)
	cfg.set_value(SECTION, "echoes", echoes)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null and hood.has_method("log_info"):
		hood.log_info("Street Echo: could not save settings (error %d)" % err, mod_id)
