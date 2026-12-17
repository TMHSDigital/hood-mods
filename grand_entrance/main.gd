extends Node

## Grand Entrance: a cinematic drone shot every time you spawn.
##
## When the game says the local player is in the world (hood.player_ready),
## this mod waits until the game's own camera has been showing the world for
## a moment, then makes a Camera3D of its own (GrandEntranceCam, marked with
## the MARK meta) current. That camera starts high over the city behind you,
## sweeps down on a curve while looking at you, and in the last stretch turns
## into exactly what the game's camera sees at that moment, so the hand-over
## back to it is seamless wherever you have looked meanwhile.
##
## By default it plays once each time you join a game (the first spawn after
## hood.world_ready); the settings card can make it play on every spawn, or
## only once after starting HOOD. While it flies: black letterbox bars slide in, the HUD is hidden, a title
## card shows the in-game time and the part of the day, and a whoosh and a
## deep boom (made in code) play. Any key, click or pad button skips to the
## landing. If the game switches to another camera on its own (a car, a
## cutscene), the shot ends at once and never takes the view back.
##
## The game's camera is never moved: ours is a separate node, freed at the
## end along with the bars and the card; the HUD's visibility is put back.
## Client mod: only your own screen changes.

const SETTINGS_PATH := "user://mod_settings/grand_entrance.cfg"
const MARK := "grand_entrance"
const HUD_SCRIPT := "res://scripts/ui/hud.gd"
const CAM_NAME := "GrandEntranceCam"

## Shot lengths in seconds, in card order.
const LENGTHS := {"short": 5.0, "normal": 8.0, "long": 12.0}
const LENGTH_ORDER := ["short", "normal", "long"]
const LENGTH_NAMES := {"short": "Short (5 s)", "normal": "Normal (8 s)", "long": "Long (12 s)"}
const WHEN_ORDER := ["session", "every", "first"]
const WHEN_NAMES := {"session": "Each time I join a game", "every": "Every time I spawn (also after dying)",
	"first": "Only once after starting HOOD"}

const SETTLE := 1.0           # seconds the game's camera must show the world first
const GIVE_UP := 30.0         # seconds to wait for it before giving up
const START_DISTANCE := 120.0 # metres out from you where the shot starts
const START_HEIGHT := 80.0    # metres up
const START_TURN := 150.0     # degrees round from where the game camera looks
const MID_DISTANCE := 40.0
const MID_HEIGHT := 28.0
const MID_TURN := 60.0
const START_FOV := 58.0
const HAND_OVER := 0.72       # share of the shot after which the view turns into the game's
const SKIP_SECONDS := 0.6
const EYE_HEIGHT := 1.6
const MIN_FAR := 1500.0

const BAR_SHARE := 0.12       # of the screen height, each bar
const BAR_SECONDS := 0.8
const CARD_IN := 0.18         # share of the shot when the card shows
const CARD_OUT := 0.8
const CARD_FADE := 0.6        # seconds
const LAYER := 90

const MIX_RATE := 22050
const WHOOSH_SECONDS := 3.5
const BOOM_SECONDS := 2.5
const SOUND_DB := -4.0

const DEFAULT_LENGTH := "normal"
const DEFAULT_WHEN := "session"

enum State { IDLE, WAITING, FLYING }

var hood
var mod_id := "grand_entrance"
var length := DEFAULT_LENGTH
var when := DEFAULT_WHEN
var title_card := true
var sound := true

var state := State.IDLE
var played := false            # the shot has played since HOOD started
var session_played := false    # ... since the current game's world came up
var _player: WeakRef
var _game_cam: WeakRef
var _cam: WeakRef
var _overlay: WeakRef
var _huds: Array = []         # WeakRefs to HUD nodes the game built
var _hidden: Array = []       # [WeakRef, was_visible] for the HUDs we hid
var _waited := 0.0
var _settled := 0.0
var _seen_cam: WeakRef
var _t := 0.0
var _duration := 8.0
var _skip_t := -1.0           # seconds into a skip; < 0: not skipping
var _skip_from := Transform3D.IDENTITY
var _skip_fov := 60.0
var _start := Vector3.ZERO
var _mid := Vector3.ZERO
var _boomed := false
var _bake_task := -1
var _baked := {}
var _whoosh: AudioStreamWAV
var _boom: AudioStreamWAV


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_load_settings()
	start_bake()
	if hood != null:
		if hood.has_signal("player_ready"):
			hood.player_ready.connect(_on_player)
		if hood.has_signal("world_ready"):
			hood.world_ready.connect(func(_world: Node) -> void: session_played = false)
		if hood.get("ui") != null and hood.ui.has_method("on_node"):
			hood.ui.on_node(HUD_SCRIPT, _on_hud)
		hood.log_info("Grand Entrance ready (%s)" % length, mod_id)
	set_process(false)


func _exit_tree() -> void:
	finish()
	if _bake_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_bake_task = -1


func _on_hud(hud: Node) -> void:
	_huds = _huds.filter(func(w): return w.get_ref() != null)
	_huds.append(weakref(hud))
	if state == State.FLYING:
		_hide_hud()


## The local player is in the world: get ready to fly in.
func _on_player(player: Node) -> void:
	if not is_instance_valid(player) or not player is Node3D:
		return
	if (when == "first" and played) or (when == "session" and session_played):
		return
	finish()
	_player = weakref(player)
	state = State.WAITING
	_waited = 0.0
	_settled = 0.0
	_seen_cam = null
	set_process(true)


static func _ref(w: WeakRef) -> Object:
	var n = w.get_ref() if w != null else null
	return n if n != null and is_instance_valid(n) else null


func player() -> Node3D:
	return _ref(_player) as Node3D


func shot_camera() -> Camera3D:
	return _ref(_cam) as Camera3D


func game_camera() -> Camera3D:
	return _ref(_game_cam) as Camera3D


## The camera the game shows the world through now (never ours).
func live_camera() -> Camera3D:
	var p := player()
	var vp := p.get_viewport() if p != null and p.is_inside_tree() else get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	if cam == null or cam.has_meta(MARK) or not cam.is_inside_tree():
		return null
	return cam


func _process(delta: float) -> void:
	match state:
		State.WAITING:
			_wait(delta)
		State.FLYING:
			_fly(delta)
		_:
			set_process(false)


func _wait(delta: float) -> void:
	_waited += delta
	var p := player()
	if p == null or not p.is_inside_tree() or _waited > GIVE_UP:
		finish()
		return
	var cam := live_camera()
	if cam == null or get_tree().paused:
		_settled = 0.0
		return
	if _ref(_seen_cam) != cam:
		_seen_cam = weakref(cam)
		_settled = 0.0
	_settled += delta
	if _settled >= SETTLE:
		begin(cam)


# --- The shot --------------------------------------------------------------------

## Start the shot now, handing back to [param game_cam] at the end.
func begin(game_cam: Camera3D) -> void:
	var p := player()
	if p == null or game_cam == null:
		finish()
		return
	_finish_bake()
	_game_cam = weakref(game_cam)
	var cam := Camera3D.new()
	cam.name = CAM_NAME
	cam.set_meta(MARK, true)
	cam.fov = START_FOV
	cam.near = game_cam.near
	cam.far = maxf(game_cam.far, MIN_FAR)
	cam.cull_mask = game_cam.cull_mask
	cam.environment = game_cam.environment
	cam.attributes = game_cam.attributes
	game_cam.get_viewport().add_child(cam, false, Node.INTERNAL_MODE_BACK)
	_cam = weakref(cam)
	var plan := flight_plan(focus_point(), game_cam.global_transform)
	_start = plan[0]
	_mid = plan[1]
	cam.global_transform = shot_transform(0.0, _start, _mid, focus_point(), game_cam.global_transform)
	cam.make_current()
	state = State.FLYING
	played = true
	session_played = true
	_t = 0.0
	_duration = float(LENGTHS.get(length, LENGTHS[DEFAULT_LENGTH]))
	_skip_t = -1.0
	_boomed = false
	_hide_hud()
	_make_overlay()
	_play(_whoosh)
	set_process(true)


## Where the shot starts and the point it curves through, for a player at
## [param target] whose game camera is at [param end].
static func flight_plan(target: Vector3, end: Transform3D) -> Array:
	var look := -end.basis.z
	look.y = 0.0
	if look.length() < 0.01:
		look = Vector3.FORWARD
	look = look.normalized()
	var away := look.rotated(Vector3.UP, deg_to_rad(START_TURN))
	var start := target + away * START_DISTANCE + Vector3.UP * START_HEIGHT
	var mid_dir := look.rotated(Vector3.UP, deg_to_rad(MID_TURN))
	var mid := target + mid_dir * MID_DISTANCE + Vector3.UP * MID_HEIGHT
	return [start, mid]


## Eased 0..1: slow out of the start, fast through the middle, slow landing.
static func ease_shot(k: float) -> float:
	k = clampf(k, 0.0, 1.0)
	return 0.5 - 0.5 * cos(PI * k)


## The camera at [param k] (0..1) of the shot: along the curve from [param
## start] through [param mid] to the game camera's place, looking at the
## player, and turning into exactly the game camera's view after HAND_OVER.
static func shot_transform(k: float, start: Vector3, mid: Vector3, target: Vector3, end: Transform3D) -> Transform3D:
	var e := ease_shot(k)
	var a := start.lerp(mid, e)
	var b := mid.lerp(end.origin, e)
	var pos := a.lerp(b, e)
	var basis := Basis.IDENTITY
	if pos.distance_to(target) > 0.05:
		var up := Vector3.UP if absf((target - pos).normalized().y) < 0.99 else Vector3.FORWARD
		basis = Basis.looking_at(target - pos, up)
	if k >= HAND_OVER:
		var h := ease_shot((k - HAND_OVER) / (1.0 - HAND_OVER))
		basis = basis.slerp(end.basis.orthonormalized(), h)
		pos = pos.lerp(end.origin, h)
	if k >= 1.0:
		return end
	return Transform3D(basis.orthonormalized(), pos)


func focus_point() -> Vector3:
	var p := player()
	return p.global_position + Vector3.UP * EYE_HEIGHT if p != null else Vector3.ZERO


func _fly(delta: float) -> void:
	var cam := shot_camera()
	var game_cam := game_camera()
	if cam == null or game_cam == null or not game_cam.is_inside_tree() or player() == null:
		finish()
		return
	if cam.get_viewport().get_camera_3d() != cam:
		finish(false)  # the game switched cameras itself: leave it be
		return
	var end := game_cam.global_transform
	if _skip_t >= 0.0:
		_skip_t += delta
		var h := ease_shot(_skip_t / SKIP_SECONDS)
		cam.global_transform = _skip_from.interpolate_with(end, h)
		cam.fov = lerpf(_skip_fov, game_cam.fov, h)
		_overlay_at(1.0 - h)
		if _skip_t >= SKIP_SECONDS:
			finish()
		return
	_t += delta
	var k := _t / _duration
	cam.global_transform = shot_transform(k, _start, _mid, focus_point(), end)
	cam.fov = lerpf(START_FOV, game_cam.fov, ease_shot(k))
	_overlay_at(k)
	if not _boomed and k >= 0.93:
		_boomed = true
		_play(_boom)
	if k >= 1.0:
		finish()


## Any key, click or pad button: land now.
func _input(event: InputEvent) -> void:
	if state != State.FLYING or _skip_t >= 0.0:
		return
	var pressed: bool = (event is InputEventKey and event.pressed and not event.echo) \
		or (event is InputEventMouseButton and event.pressed) \
		or (event is InputEventJoypadButton and event.pressed)
	if pressed:
		skip()


func skip() -> void:
	var cam := shot_camera()
	if state != State.FLYING or cam == null:
		return
	_skip_t = 0.0
	_skip_from = cam.global_transform
	_skip_fov = cam.fov


## End the shot: the game's camera current again (when [param hand_back] and
## ours still was), our nodes gone, the HUD as it was.
func finish(hand_back := true) -> void:
	var cam := shot_camera()
	var game_cam := game_camera()
	if cam != null:
		if hand_back and game_cam != null and game_cam.is_inside_tree() \
				and cam.is_inside_tree() and cam.get_viewport().get_camera_3d() == cam:
			game_cam.make_current()
		elif cam.is_inside_tree() and cam.get_viewport().get_camera_3d() == cam:
			cam.clear_current(false)
		# Freed at the end of the frame: removing it now fails while its
		# parent is busy (the mod being taken out of the same parent).
		cam.queue_free()
	_cam = null
	_game_cam = null
	var overlay := _ref(_overlay) as Node
	if overlay != null:
		overlay.visible = false
		overlay.queue_free()
	_overlay = null
	_show_hud()
	state = State.IDLE
	set_process(false)


func _hide_hud() -> void:
	for w in _huds:
		var hud = _ref(w)
		if hud == null or not hud is CanvasItem and not hud is CanvasLayer:
			continue
		var known := false
		for h in _hidden:
			if _ref(h[0]) == hud:
				known = true
		if not known:
			_hidden.append([weakref(hud), hud.visible])
		hud.visible = false


func _show_hud() -> void:
	for h in _hidden:
		var hud = _ref(h[0])
		if hud != null:
			hud.visible = h[1]
	_hidden.clear()


# --- Letterbox and title card ------------------------------------------------------

func _make_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.name = "GrandEntrance"
	layer.layer = LAYER
	layer.set_meta(MARK, true)
	var top := ColorRect.new()
	top.name = "Top"
	top.color = Color.BLACK
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	layer.add_child(top)
	var bottom := ColorRect.new()
	bottom.name = "Bottom"
	bottom.color = Color.BLACK
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	layer.add_child(bottom)
	if title_card:
		var card := VBoxContainer.new()
		card.name = "Card"
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		card.anchor_top = 1.0 - BAR_SHARE - 0.2
		card.anchor_bottom = 1.0 - BAR_SHARE - 0.02
		card.offset_left = 64
		card.offset_right = 900
		card.alignment = BoxContainer.ALIGNMENT_END
		card.modulate.a = 0.0
		var big := Label.new()
		big.name = "Time"
		big.text = card_title()
		big.add_theme_font_size_override("font_size", 72)
		big.add_theme_color_override("font_color", Color(1, 1, 1))
		big.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
		big.add_theme_constant_override("shadow_offset_y", 4)
		card.add_child(big)
		var small := Label.new()
		small.name = "Line"
		small.text = card_line()
		small.add_theme_font_size_override("font_size", 26)
		small.add_theme_color_override("font_color", Color(1.0, 0.78, 0.35))
		card.add_child(small)
		layer.add_child(card)
	get_tree().root.add_child(layer)
	_overlay = weakref(layer)
	_overlay_at(0.0)


## Bars and card for [param k] (0..1) of the shot.
func _overlay_at(k: float) -> void:
	var layer := _ref(_overlay) as CanvasLayer
	if layer == null:
		return
	var t := k * _duration
	var bars := clampf(minf(t / BAR_SECONDS, (_duration - t) / BAR_SECONDS), 0.0, 1.0)
	bars = ease_shot(bars)
	var top := layer.get_node(^"Top") as ColorRect
	var bottom := layer.get_node(^"Bottom") as ColorRect
	top.anchor_bottom = BAR_SHARE * bars
	top.offset_bottom = 0
	bottom.anchor_top = 1.0 - BAR_SHARE * bars
	bottom.offset_top = 0
	var card := layer.get_node_or_null(^"Card") as Control
	if card != null:
		var fade := CARD_FADE / _duration
		var a := clampf(minf((k - CARD_IN) / fade, (CARD_OUT - k) / fade), 0.0, 1.0)
		card.modulate.a = a
		card.position.x = 64 + 24.0 * (1.0 - a)  # slides in from the left as it shows


## The game's clock, if it has one this mod can find: "HH:MM" and the hour.
func game_clock() -> Array:
	for n in get_tree().root.get_children():
		if n.has_method("clock_string") and n.has_method("clock_hour"):
			var text = n.clock_string()
			var hour = n.clock_hour()
			if text is String and (hour is int or hour is float):
				return [text, int(hour)]
	return []


func card_title() -> String:
	var clock := game_clock()
	return String(clock[0]) if not clock.is_empty() else "WELCOME BACK"


func card_line() -> String:
	var clock := game_clock()
	return day_part(int(clock[1])) if not clock.is_empty() else "THE STREETS ARE WAITING"


static func day_part(hour: int) -> String:
	hour = posmod(hour, 24)
	if hour < 5:
		return "LATE NIGHT"
	if hour < 12:
		return "MORNING"
	if hour < 17:
		return "AFTERNOON"
	if hour < 21:
		return "EVENING"
	return "NIGHT"


# --- Sound, made in code ---------------------------------------------------------------

func start_bake() -> void:
	if _bake_task >= 0 or _whoosh != null:
		return
	_bake_task = WorkerThreadPool.add_task(func() -> void:
		_baked = {"whoosh": pcm16(whoosh_samples(11)), "boom": pcm16(boom_samples(23))})


func _finish_bake() -> void:
	if _bake_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_bake_task)
	_bake_task = -1
	if _baked.has("whoosh"):
		_whoosh = wav(_baked["whoosh"])
	if _baked.has("boom"):
		_boom = wav(_baked["boom"])
	_baked = {}


func _play(stream: AudioStream) -> void:
	if not sound or stream == null:
		return
	var player := AudioStreamPlayer.new()
	player.name = "GrandEntranceSound"
	player.set_meta(MARK, true)
	player.stream = stream
	player.volume_db = SOUND_DB
	player.bus = &"Sfx" if AudioServer.get_bus_index(&"Sfx") >= 0 else &"Master"
	add_child(player)
	player.finished.connect(player.queue_free)
	player.play()


static func wav(data: PackedByteArray) -> AudioStreamWAV:
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = MIX_RATE
	s.stereo = false
	s.data = data
	return s


static func pcm16(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in samples.size():
		out.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	return out


## Wind rushing past: noise through a filter that opens and closes, swelling
## in and dying away.
static func whoosh_samples(seed_value: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := int(WHOOSH_SECONDS * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var low := 0.0
	var band := 0.0
	for i in n:
		var k := float(i) / n
		var white := rng.randf_range(-1.0, 1.0)
		var open := 0.02 + 0.25 * sin(PI * k)          # filter opens mid-way
		low += (white - low) * open
		band += (low - band) * 0.5
		var env := pow(sin(PI * k), 1.5)
		out[i] = clampf((low - band * 0.6) * env * 1.6, -1.0, 1.0)
	return out


## A deep cinematic boom: a falling sine with a soft noise hit on top.
static func boom_samples(seed_value: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := int(BOOM_SECONDS * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var low := 0.0
	for i in n:
		var t := float(i) / MIX_RATE
		var freq := 34.0 + 60.0 * exp(-t / 0.15)
		phase += TAU * freq / MIX_RATE
		low += (rng.randf_range(-1.0, 1.0) - low) * 0.05
		var env := minf(t / 0.008, 1.0) * exp(-t / 0.7)
		out[i] = clampf(sin(phase) * env * 0.9 + low * exp(-t / 0.12) * 1.5, -1.0, 1.0)
	return out


# --- Settings ------------------------------------------------------------------------------

func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Shot length"
	var pick := OptionButton.new()
	for i in LENGTH_ORDER.size():
		pick.add_item(LENGTH_NAMES[LENGTH_ORDER[i]], i)
	pick.select(LENGTH_ORDER.find(length))
	row.add_child(label)
	row.add_child(pick)
	box.add_child(row)
	var row2 := HBoxContainer.new()
	var label2 := Label.new()
	label2.text = "Play it"
	var pick2 := OptionButton.new()
	for i in WHEN_ORDER.size():
		pick2.add_item(WHEN_NAMES[WHEN_ORDER[i]], i)
	pick2.select(WHEN_ORDER.find(when))
	row2.add_child(label2)
	row2.add_child(pick2)
	box.add_child(row2)
	var card_box := CheckBox.new()
	card_box.text = "Title card (the in-game time)"
	card_box.button_pressed = title_card
	box.add_child(card_box)
	var sound_box := CheckBox.new()
	sound_box.text = "Sound (a whoosh and a boom)"
	sound_box.button_pressed = sound
	box.add_child(sound_box)
	var note := Label.new()
	note.text = "Any key, click or pad button skips the shot. Only your screen changes."
	box.add_child(note)
	pick.item_selected.connect(func(index: int) -> void:
		length = LENGTH_ORDER[clampi(index, 0, LENGTH_ORDER.size() - 1)]
		_save_settings())
	pick2.item_selected.connect(func(index: int) -> void:
		when = WHEN_ORDER[clampi(index, 0, WHEN_ORDER.size() - 1)]
		_save_settings())
	card_box.toggled.connect(func(v: bool) -> void:
		title_card = v
		_save_settings())
	sound_box.toggled.connect(func(v: bool) -> void:
		sound = v
		_save_settings())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	length = String(cfg.get_value("entrance", "length", DEFAULT_LENGTH))
	if not LENGTHS.has(length):
		length = DEFAULT_LENGTH
	when = String(cfg.get_value("entrance", "when", DEFAULT_WHEN))
	if not WHEN_NAMES.has(when):
		when = DEFAULT_WHEN
	title_card = bool(cfg.get_value("entrance", "title_card", true))
	sound = bool(cfg.get_value("entrance", "sound", true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("entrance", "length", length)
	cfg.set_value("entrance", "when", when)
	cfg.set_value("entrance", "title_card", title_card)
	cfg.set_value("entrance", "sound", sound)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Grand Entrance: could not save settings (error %d)" % err, mod_id)
