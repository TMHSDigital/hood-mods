extends SceneTree
# Headless tests for grand_entrance/main.gd with a fake `hood` API (its
# player_ready / world_ready signals and ui.on_node), a fake world (a player
# and the game's camera), a fake HUD and a fake game clock. The settings file
# is real. Run by tests/test_grand_entrance.py, which copies this file and
# main.gd into a temporary Godot project. Prints one "PASS <name>" or
# "FAIL <name>: <why>" line per case, then "DONE <failures>", and exits 1 if
# any case failed.

const SETTINGS := "user://mod_settings/grand_entrance.cfg"
const MARK := "grand_entrance"


class UI:
	var hooks := []
	func on_node(match: String, cb: Callable) -> void:
		hooks.append([match, cb])


class Hood:
	signal player_ready(player: Node)
	signal world_ready(world: Node)
	var ui := UI.new()
	var logs := []
	func log_info(msg, _id):
		logs.append(msg)


class Clock extends Node:
	var text := "23:42"
	var hour := 23
	func clock_string() -> String:
		return text
	func clock_hour() -> int:
		return hour


var failures := 0
var mod_script: Script


func _initialize() -> void:
	print("USERDIR ", ProjectSettings.globalize_path("user://"))
	mod_script = load("res://main.gd")
	_run()


func check(name: String, ok: bool, why := "") -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func settings(length := "short", when := "session", card := true, sound := true) -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("entrance", "length", length)
	cfg.set_value("entrance", "when", when)
	cfg.set_value("entrance", "title_card", card)
	cfg.set_value("entrance", "sound", sound)
	cfg.save(SETTINGS)


## A fake session: a world with a player and the game's (current) camera, a
## HUD the game "built", and the mod hooked up.
class Scene:
	var hood: Hood
	var mod: Node
	var world: Node3D
	var player: Node3D
	var cam: Camera3D
	var hud: Control


func make_scene() -> Scene:
	var s := Scene.new()
	s.hood = Hood.new()
	s.mod = mod_script.new()
	root.add_child(s.mod)
	s.mod._mod_init(s.hood, {"id": "grand_entrance"})
	s.world = Node3D.new()
	s.world.name = "World"
	root.add_child(s.world)
	s.player = Node3D.new()
	s.player.name = "Player"
	s.world.add_child(s.player)
	s.player.global_position = Vector3(10, 0, 5)
	s.cam = Camera3D.new()
	s.cam.name = "GameCam"
	s.cam.fov = 75.0
	s.world.add_child(s.cam)
	s.cam.global_position = Vector3(10, 1.6, 5)
	s.cam.make_current()
	s.hud = Control.new()
	s.hud.name = "HUD"
	root.add_child(s.hud)
	for h in s.hood.ui.hooks:
		if h[0] == "res://scripts/ui/hud.gd":
			h[1].call(s.hud)
	return s


func drop(s: Scene) -> void:
	for n in [s.mod, s.world, s.hud]:
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
	for c in root.get_children(true):
		if c.has_meta(MARK) and not c.is_queued_for_deletion():
			c.queue_free()


func step(mod: Node, seconds: float, dt := 0.05) -> void:
	var t := 0.0
	while t < seconds - 0.0001:
		mod._process(dt)
		t += dt


func overlay() -> CanvasLayer:
	for c in root.get_children():
		if c is CanvasLayer and c.has_meta(MARK) and not c.is_queued_for_deletion():
			return c
	return null


func ours_current() -> bool:
	var c := root.get_camera_3d()
	return c != null and c.has_meta(MARK)


func _run() -> void:
	await process_frame
	DirAccess.remove_absolute(SETTINGS)
	var clock := Clock.new()
	clock.name = "FakeClock"
	root.add_child(clock)
	_case_hooks()
	_case_waits_then_flies()
	_case_lands_on_the_game_camera()
	_case_skip()
	_case_game_takes_the_camera()
	_case_when_modes()
	_case_card_and_sound_off()
	_case_no_clock(clock)
	_case_mod_removed()
	_case_gives_up()
	_case_pure_helpers()
	_case_settings_card()
	DirAccess.remove_absolute(SETTINGS)
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _case_hooks() -> void:
	var s := make_scene()
	check("listens for the player and the world", s.hood.player_ready.get_connections().size() == 1
		and s.hood.world_ready.get_connections().size() == 1)
	check("watches for the HUD", s.hood.ui.hooks.size() == 1 and s.hood.ui.hooks[0][0] == "res://scripts/ui/hud.gd")
	drop(s)


func _case_waits_then_flies() -> void:
	settings("short")
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 0.5)
	check("waits for the game's camera to settle", not ours_current() and s.mod.state == s.mod.State.WAITING)
	step(s.mod, 0.6)
	check("takes over the view", ours_current() and s.mod.state == s.mod.State.FLYING)
	var cam: Camera3D = s.mod.shot_camera()
	check("starts high over the city", cam != null and cam.global_position.y > 50.0, str(cam.global_position if cam else null))
	check("starts far out", cam != null and cam.global_position.distance_to(s.player.global_position) > 100.0)
	check("the game's camera is not moved", s.cam.global_position == Vector3(10, 1.6, 5))
	check("hides the HUD", not s.hud.visible)
	var layer := overlay()
	check("adds the letterbox and card", layer != null and layer.get_node_or_null(^"Top") != null
		and layer.get_node_or_null(^"Bottom") != null and layer.get_node_or_null(^"Card") != null)
	if layer != null and layer.get_node_or_null(^"Card") != null:
		check("card shows the game's time", layer.get_node(^"Card/Time").text == "23:42"
			and layer.get_node(^"Card/Line").text == "NIGHT", layer.get_node(^"Card/Time").text)
	step(s.mod, 1.5)
	cam = s.mod.shot_camera()
	var to_player: Vector3 = (s.player.global_position + Vector3.UP * 1.6 - cam.global_position).normalized()
	check("looks at you on the way down", (-cam.global_transform.basis.z).dot(to_player) > 0.95)
	var bars: float = overlay().get_node(^"Top").anchor_bottom
	check("bars are in mid-shot", is_equal_approx(bars, s.mod.BAR_SHARE), str(bars))
	check("card is up mid-shot", overlay().get_node(^"Card").modulate.a > 0.9)
	check("plays the whoosh", s.mod.get_children().filter(func(c): return c is AudioStreamPlayer).size() >= 1)
	drop(s)


func _case_lands_on_the_game_camera() -> void:
	settings("short")
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 1.0)   # settle
	step(s.mod, 3.0)
	# You look around and walk during the shot: it lands on where the game's camera is now.
	s.cam.global_transform = Transform3D(Basis(Vector3.UP, 1.1), Vector3(12, 1.6, 4))
	step(s.mod, 1.9)
	var cam: Camera3D = s.mod.shot_camera()
	var end := s.cam.global_transform
	check("ends on the game camera's view", cam != null and cam.global_position.distance_to(end.origin) < 0.2
		and (-cam.global_transform.basis.z).dot(-end.basis.z) > 0.995,
		str(cam.global_position if cam else null))
	check("fov lands on the game's", cam != null and absf(cam.fov - s.cam.fov) < 1.0, str(cam.fov if cam else null))
	step(s.mod, 0.3)
	check("hands the view back", root.get_camera_3d() == s.cam)
	var live_ours := func(c): return c is Camera3D and c.has_meta(MARK) and not c.is_queued_for_deletion()
	var left := root.get_children(true).filter(live_ours)
	check("its camera is gone", s.mod.shot_camera() == null and left.is_empty(), str(left))
	check("HUD back", s.hud.visible)
	check("letterbox gone", overlay() == null)
	check("idle again", s.mod.state == s.mod.State.IDLE and not s.mod.is_processing())
	drop(s)


func _case_skip() -> void:
	settings("long")
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 1.0)
	step(s.mod, 2.0)
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	s.mod._input(key)
	step(s.mod, 0.35)
	check("skipping lands quickly, still flying", s.mod.state == s.mod.State.FLYING)
	step(s.mod, 0.35)
	check("skip ends the shot", root.get_camera_3d() == s.cam and s.hud.visible and overlay() == null)
	drop(s)


func _case_game_takes_the_camera() -> void:
	settings("normal")
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 1.0)
	step(s.mod, 1.0)
	var car_cam := Camera3D.new()
	s.world.add_child(car_cam)
	car_cam.make_current()   # you got in a car: the game switched cameras
	step(s.mod, 0.1)
	check("leaves the game's new camera alone", root.get_camera_3d() == car_cam)
	check("cleans up when the game switches", s.mod.state == s.mod.State.IDLE and s.hud.visible and overlay() == null)
	drop(s)


func _fly_once(s: Scene) -> void:
	s.hood.player_ready.emit(s.player)
	step(s.mod, 1.0)
	step(s.mod, 6.0)


func _case_when_modes() -> void:
	settings("short", "session")
	var s := make_scene()
	s.hood.world_ready.emit(s.world)
	_fly_once(s)
	check("session: plays on joining", s.mod.played)
	s.hood.player_ready.emit(s.player)   # a respawn
	check("session: not again on a respawn", s.mod.state == s.mod.State.IDLE)
	s.hood.world_ready.emit(s.world)     # a new game
	s.hood.player_ready.emit(s.player)
	check("session: again in the next game", s.mod.state == s.mod.State.WAITING)
	drop(s)
	settings("short", "every")
	s = make_scene()
	_fly_once(s)
	s.hood.player_ready.emit(s.player)
	check("every: again on a respawn", s.mod.state == s.mod.State.WAITING)
	drop(s)
	settings("short", "first")
	s = make_scene()
	_fly_once(s)
	s.hood.world_ready.emit(s.world)
	s.hood.player_ready.emit(s.player)
	check("first: only once", s.mod.state == s.mod.State.IDLE)
	drop(s)


func _case_card_and_sound_off() -> void:
	settings("short", "every", false, false)
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 1.1)
	check("card off: no card", overlay() != null and overlay().get_node_or_null(^"Card") == null)
	check("sound off: silent", s.mod.get_children().filter(func(c): return c is AudioStreamPlayer).is_empty())
	drop(s)


func _case_no_clock(clock: Node) -> void:
	settings("short")
	root.remove_child(clock)
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 1.1)
	var layer := overlay()
	check("no clock: a plain card", layer != null and layer.get_node(^"Card/Time").text == "WELCOME BACK")
	drop(s)
	root.add_child(clock)


func _case_mod_removed() -> void:
	settings("short")
	var s := make_scene()
	s.hood.player_ready.emit(s.player)
	step(s.mod, 2.0)
	root.remove_child(s.mod)   # the mod is turned off mid-shot
	check("turning the mod off gives the view back", root.get_camera_3d() == s.cam and s.hud.visible and overlay() == null)
	drop(s)


func _case_gives_up() -> void:
	settings("short")
	var s := make_scene()
	s.cam.clear_current(false)
	s.world.remove_child(s.cam)
	s.hood.player_ready.emit(s.player)
	step(s.mod, s.mod.GIVE_UP + 1.0, 0.5)
	check("gives up without a camera", s.mod.state == s.mod.State.IDLE and not s.mod.is_processing())
	s.cam.free()
	drop(s)


func _case_pure_helpers() -> void:
	var mod: Node = mod_script.new()
	check("day parts", mod.day_part(2) == "LATE NIGHT" and mod.day_part(8) == "MORNING"
		and mod.day_part(14) == "AFTERNOON" and mod.day_part(19) == "EVENING" and mod.day_part(23) == "NIGHT")
	var end := Transform3D(Basis(Vector3.UP, 0.4), Vector3(3, 1.6, 2))
	var target := Vector3(3, 1.6, 2.5)
	var plan: Array = mod.flight_plan(target, end)
	check("path starts at the start", mod.shot_transform(0.0, plan[0], plan[1], target, end).origin.is_equal_approx(plan[0]))
	check("path ends exactly on the game camera", mod.shot_transform(1.0, plan[0], plan[1], target, end) == end)
	var ok := true
	var last: Vector3 = plan[0]
	for i in range(1, 101):
		var p: Vector3 = mod.shot_transform(i / 100.0, plan[0], plan[1], target, end).origin
		ok = ok and p.distance_to(last) < 15.0   # no jumps
		last = p
	check("path is smooth", ok)
	check("ease ends", mod.ease_shot(0.0) == 0.0 and is_equal_approx(mod.ease_shot(1.0), 1.0))
	mod.free()


func _case_settings_card() -> void:
	DirAccess.remove_absolute(SETTINGS)
	var s := make_scene()
	check("defaults", s.mod.length == "normal" and s.mod.when == "session" and s.mod.title_card and s.mod.sound)
	var box := VBoxContainer.new()
	root.add_child(box)
	s.mod._mod_settings(box, s.hood)
	var picks := box.find_children("*", "OptionButton", true, false)
	var checks := box.find_children("*", "CheckBox", true, false)
	check("card controls", picks.size() == 2 and checks.size() == 2, "%d %d" % [picks.size(), checks.size()])
	picks[0].select(2)
	picks[0].item_selected.emit(2)
	picks[1].select(1)
	picks[1].item_selected.emit(1)
	checks[1].button_pressed = false
	checks[1].toggled.emit(false)
	var cfg := ConfigFile.new()
	check("card changes are saved", cfg.load(SETTINGS) == OK and cfg.get_value("entrance", "length") == "long"
		and cfg.get_value("entrance", "when") == "every" and cfg.get_value("entrance", "sound") == false)
	box.queue_free()
	drop(s)
