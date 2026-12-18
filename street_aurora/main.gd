extends Node

## Street Aurora: the northern lights over the city.
##
## At night (by the game's clock, when the mod can find it) curtains of light
## fade in over the roofs: green sheets with sharp lower edges and fine rays
## that rise into violet, folding and drifting slowly across the whole sky.
## A field of twinkling stars sits behind them, and now and then a shooting
## star streaks down. At dawn it all fades out again.
##
## Everything is this mod's own: one shader on a sky dome (a hemisphere mesh
## that follows the camera the game draws with, drawn behind the city and in
## front of the game's sky), marked with MARK. Nothing of the game's is
## changed. A client mod: the sky is on your screen only, so it works in co-op
## without the others having it.

const SETTINGS_PATH := "user://mod_settings/street_aurora.cfg"
const SECTION := "aurora"
const MARK := "street_aurora"

const MODES := {"night": "At night", "always": "Day and night"}
const MODE_ORDER := ["night", "always"]
const COLORS := {
	"classic": {"name": "Classic green", "low": Color(0.2, 1.0, 0.45), "high": Color(0.55, 0.25, 0.95)},
	"violet": {"name": "Violet and pink", "low": Color(0.55, 0.3, 1.0), "high": Color(1.0, 0.3, 0.6)},
	"crimson": {"name": "Crimson", "low": Color(1.0, 0.25, 0.3), "high": Color(1.0, 0.55, 0.2)},
	"ice": {"name": "Ice blue", "low": Color(0.3, 0.85, 1.0), "high": Color(0.45, 0.35, 1.0)},
}
const COLOR_ORDER := ["classic", "violet", "crimson", "ice"]

const NIGHT_FROM := 20
const NIGHT_UNTIL := 5
const FADE_SECONDS := 20.0     # to fade fully in or out
const MAX_RADIUS := 1800.0     # metres: the dome's size, at most
const FAR_SHARE := 0.8         # of the camera's far plane, so it is never clipped
const STAR_GAP := Vector2(6.0, 18.0)   # seconds between shooting stars
const STAR_TIME := Vector2(0.7, 1.3)   # seconds a shooting star lasts

const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform float strength = 0.0;
uniform float brightness = 0.7;
uniform vec4 color_low : source_color = vec4(0.2, 1.0, 0.45, 1.0);
uniform vec4 color_high : source_color = vec4(0.55, 0.25, 0.95, 1.0);
uniform float stars = 1.0;
uniform vec3 star_from = vec3(0.0, 1.0, 0.0);
uniform vec3 star_to = vec3(0.0, 1.0, 0.0);
uniform float star_t = -1.0;

varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float hash3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// How bright the curtains are at point p of a layer, at time t.
float curtain(vec2 p, float t) {
	float wave = p.x + 0.9 * sin(p.y * 0.35 + t * 0.07) + 0.45 * sin(p.y * 0.9 - t * 0.11)
		+ 1.2 * (vnoise(vec2(p.y * 0.22, t * 0.04)) - 0.5);
	float sheet = pow(1.0 - abs(sin(wave * 1.1)), 7.0);
	float rays = 0.55 + 0.45 * vnoise(vec2(wave * 22.0, t * 0.25));
	float patch = smoothstep(0.25, 0.75, vnoise(p * 0.12 + vec2(t * 0.01, 0.0)));
	return sheet * rays * patch;
}

void fragment() {
	vec3 dir = normalize(world - CAMERA_POSITION_WORLD);
	if (dir.y <= 0.0) {
		discard;
	}
	float t = TIME;
	vec3 glow = vec3(0.0);
	if (strength > 0.001) {
		const int LAYERS = 30;
		for (int i = 0; i < LAYERS; i++) {
			float f = float(i) / float(LAYERS);
			vec2 p = dir.xz / max(dir.y, 0.04) * (1.0 + f * 0.9) * 2.2;
			float c = curtain(p, t);
			vec3 col = mix(color_low.rgb, color_high.rgb, smoothstep(0.15, 0.95, f));
			glow += col * c * pow(1.0 - f, 1.6);
		}
		glow *= 3.2 / float(LAYERS);
		glow *= smoothstep(0.0, 0.14, dir.y);
		glow *= strength * brightness;
	}
	if (stars > 0.5 && strength > 0.001) {
		vec3 cell = floor(dir * 260.0);
		float h = hash3(cell);
		if (h > 0.996) {
			vec3 centre = (cell + 0.5 + (vec3(hash3(cell + 1.3), hash3(cell + 2.7), hash3(cell + 4.1)) - 0.5) * 0.6) / 260.0;
			float d = distance(dir, normalize(centre)) * 260.0;
			float twinkle = 0.6 + 0.4 * sin(t * (2.0 + h * 9.0) + h * 80.0);
			glow += vec3(0.9, 0.93, 1.0) * exp(-d * d * 18.0) * twinkle * strength * smoothstep(0.02, 0.2, dir.y);
		}
	}
	if (star_t >= 0.0 && star_t <= 1.0) {
		vec3 head = normalize(mix(star_from, star_to, star_t));
		vec3 tail = normalize(mix(star_from, star_to, max(star_t - 0.3, 0.0)));
		vec3 seg = head - tail;
		float k = clamp(dot(dir - tail, seg) / max(dot(seg, seg), 0.000001), 0.0, 1.0);
		float d = distance(dir, tail + seg * k);
		glow += vec3(1.0, 0.97, 0.9) * exp(-d / 0.0012) * k * k * sin(3.14159 * star_t) * 2.0;
	}
	ALBEDO = glow;
}
"""

var hood
var mod_id := "street_aurora"
var mode := "night"
var color_id := "classic"
var brightness := 70           # %
var stars := true
var shooting := true

var rng := RandomNumberGenerator.new()
var dome: MeshInstance3D
var strength := 0.0            # how far it has faded in, 0 to 1
var shooting_star := {}        # {from, to, t, length} while one streaks
var next_star := 5.0
var _reload_in := 0.0
var _fresh := true             # no camera seen since the last one went away
var _shader: Shader


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	rng.randomize()
	_load_settings()
	set_process(true)
	if hood != null and hood.has_method("log_info"):
		hood.log_info("Street Aurora ready (%s)" % mode, mod_id)


func _exit_tree() -> void:
	clear()


func _process(delta: float) -> void:
	tick(delta)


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


## Should the lights be up now? Without a clock to read, "night" means always.
func sky_time() -> bool:
	if mode == "always":
		return true
	var hour := clock_hour()
	return hour < 0 or is_night(hour)


# --- The sky ----------------------------------------------------------------------------

## The camera the game draws with, or null.
func active_camera() -> Camera3D:
	if not is_inside_tree() or get_viewport() == null:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return null
	return camera


## The dome's radius for [param camera]: inside its far plane, never huge.
static func radius_for(camera: Camera3D) -> float:
	return minf(camera.far * FAR_SHARE, MAX_RADIUS)


func tick(delta: float) -> void:
	_reload_in -= delta
	if _reload_in <= 0.0:
		_reload_in = 2.0
		_load_settings()   # the settings card may belong to another copy of this script
	var goal := 1.0 if sky_time() else 0.0
	var camera := active_camera()
	if camera == null:
		clear()   # no world on screen to draw it in
		_fresh = true
		return
	if _fresh:
		strength = goal   # coming into a game at night, the lights are already up
		_fresh = false
	strength = move_toward(strength, goal, delta / FADE_SECONDS)
	if strength <= 0.0:
		clear()   # it has faded out
		return
	_ensure_dome(camera)
	dome.global_position = camera.global_position
	var mat := dome.material_override as ShaderMaterial
	mat.set_shader_parameter("strength", strength)
	mat.set_shader_parameter("brightness", brightness / 100.0)
	mat.set_shader_parameter("color_low", COLORS[color_id]["low"])
	mat.set_shader_parameter("color_high", COLORS[color_id]["high"])
	mat.set_shader_parameter("stars", 1.0 if stars else 0.0)
	_shooting_stars(delta, mat)


func _ensure_dome(camera: Camera3D) -> void:
	var world_root := camera.get_viewport()
	if dome == null or not is_instance_valid(dome) or dome.get_parent() != world_root:
		clear()
		if _shader == null:
			_shader = Shader.new()
			_shader.code = SHADER
		var mat := ShaderMaterial.new()
		mat.shader = _shader
		mat.render_priority = -100   # under any other see-through thing
		dome = MeshInstance3D.new()
		dome.name = "StreetAurora"
		dome.set_meta(MARK, true)
		dome.mesh = SphereMesh.new()
		dome.material_override = mat
		dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		world_root.add_child(dome)
	var r := radius_for(camera)
	var sphere := dome.mesh as SphereMesh
	if not is_equal_approx(sphere.radius, r):
		sphere.is_hemisphere = true
		sphere.radius = r
		sphere.height = r
		sphere.radial_segments = 48
		sphere.rings = 16


## Starts, moves and ends the shooting stars.
func _shooting_stars(delta: float, mat: ShaderMaterial) -> void:
	if shooting_star.is_empty():
		if shooting:
			next_star -= delta
			if next_star <= 0.0:
				next_star = rng.randf_range(STAR_GAP.x, STAR_GAP.y)
				shooting_star = new_star(rng)
	else:
		shooting_star["t"] += delta / float(shooting_star["length"])
		if shooting_star["t"] > 1.0:
			shooting_star = {}
	if shooting_star.is_empty():
		mat.set_shader_parameter("star_t", -1.0)
	else:
		mat.set_shader_parameter("star_from", shooting_star["from"])
		mat.set_shader_parameter("star_to", shooting_star["to"])
		mat.set_shader_parameter("star_t", shooting_star["t"])


## A shooting star: from a point 25 to 70 degrees up to one 12 to 25 degrees
## away, heading down.
static func new_star(rng2: RandomNumberGenerator) -> Dictionary:
	var az := rng2.randf() * TAU
	var el := deg_to_rad(rng2.randf_range(25.0, 70.0))
	var from := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el))
	var side := Vector3(-sin(az), 0.0, cos(az)) * (1.0 if rng2.randf() < 0.5 else -1.0)
	var down := from.cross(side).normalized()
	if down.y > 0.0:
		down = -down
	var travel := side.lerp(down, rng2.randf_range(0.3, 0.7)).normalized()
	var to := from.rotated(from.cross(travel).normalized(), deg_to_rad(rng2.randf_range(12.0, 25.0)))
	return {"from": from, "to": to, "t": 0.0, "length": rng2.randf_range(STAR_TIME.x, STAR_TIME.y)}


## Takes the sky away.
func clear() -> void:
	if dome != null and is_instance_valid(dome):
		dome.visible = false   # its parent may be busy: free it after this frame
		dome.queue_free()
	dome = null
	shooting_star = {}


# --- Settings ----------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var modes := _pick(box, "Northern lights", MODE_ORDER.map(func(id): return MODES[id]), MODE_ORDER.find(mode))
	var colors := _pick(box, "Colours", COLOR_ORDER.map(func(id): return COLORS[id]["name"]), COLOR_ORDER.find(color_id))
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Brightness"
	var slider := HSlider.new()
	slider.min_value = 20
	slider.max_value = 100
	slider.step = 5
	slider.value = brightness
	slider.custom_minimum_size = Vector2(180, 0)
	var shown := Label.new()
	shown.text = "%d%%" % brightness
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	var star_box := CheckBox.new()
	star_box.text = "Stars"
	star_box.button_pressed = stars
	box.add_child(star_box)
	var shooting_box := CheckBox.new()
	shooting_box.text = "Shooting stars"
	shooting_box.button_pressed = shooting
	box.add_child(shooting_box)
	var note := Label.new()
	note.text = "Night is %d:00 to %d:00 on the game's clock. Only you see the sky." % [NIGHT_FROM, NIGHT_UNTIL]
	box.add_child(note)
	modes.item_selected.connect(func(i: int) -> void:
		mode = MODE_ORDER[clampi(i, 0, MODE_ORDER.size() - 1)]
		_save_settings())
	colors.item_selected.connect(func(i: int) -> void:
		color_id = COLOR_ORDER[clampi(i, 0, COLOR_ORDER.size() - 1)]
		_save_settings())
	slider.value_changed.connect(func(v: float) -> void:
		brightness = clampi(int(v), 20, 100)
		shown.text = "%d%%" % brightness
		_save_settings())
	star_box.toggled.connect(func(v: bool) -> void:
		stars = v
		_save_settings())
	shooting_box.toggled.connect(func(v: bool) -> void:
		shooting = v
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
	color_id = String(cfg.get_value(SECTION, "colors", "classic"))
	if not COLORS.has(color_id):
		color_id = "classic"
	brightness = clampi(int(cfg.get_value(SECTION, "brightness", 70)), 20, 100)
	stars = bool(cfg.get_value(SECTION, "stars", true))
	shooting = bool(cfg.get_value(SECTION, "shooting", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "mode", mode)
	cfg.set_value(SECTION, "colors", color_id)
	cfg.set_value(SECTION, "brightness", brightness)
	cfg.set_value(SECTION, "stars", stars)
	cfg.set_value(SECTION, "shooting", shooting)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null and hood.has_method("log_info"):
		hood.log_info("Street Aurora: could not save settings (error %d)" % err, mod_id)
