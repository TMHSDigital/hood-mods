extends SceneTree
# Headless tests for custom_graffiti/main.gd. Fake graffiti textures carry the
# game's resource paths (res://assets/Community/Graffiti/<design>.png); the
# player's art is real files under user://graffiti. Run by
# tests/test_graffiti.py. Prints PASS/FAIL lines, then "DONE <failures>".

const ROOT := "user://graffiti"
const SETTINGS := "user://mod_settings/custom_graffiti.cfg"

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
var _game_textures := {}  # design -> the one texture "loaded" from that game path


func _initialize() -> void:
	mod_script = load("res://main.gd")
	_run()


func check(name: String, ok: bool, why := "") -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func solid(colour: Color, size := 4) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(colour)
	return img


## The game's texture for a graffiti design (red, or the given colour).
func game_tex(design: String, colour := Color.RED) -> Texture2D:
	if not _game_textures.has(design):
		var t := ImageTexture.create_from_image(solid(colour))
		t.resource_path = "res://assets/Community/Graffiti/%s.png" % design
		_game_textures[design] = t
	return _game_textures[design]


func colour_of(tex) -> Color:
	return tex.get_image().get_pixel(0, 0) if tex is Texture2D else Color(0, 0, 0, 0)


func wipe(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		wipe(path + "/" + sub)
		d.remove(sub)


func fresh() -> void:
	wipe(ROOT)
	DirAccess.remove_absolute(SETTINGS)


func art(name: String, colour: Color, size := 4) -> void:
	DirAccess.make_dir_recursive_absolute(ROOT)
	solid(colour, size).save_png("%s/%s.png" % [ROOT, name])


func write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func start_mod(hood := Hood.new()) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "custom_graffiti"})
	return mod


func decal(design := "tuffd") -> Decal:
	var d := Decal.new()
	d.texture_albedo = game_tex(design)
	return d


func add(n: Node) -> void:
	root.add_child(n)
	await process_frame
	await process_frame


func cleanup(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	await process_frame


func _run() -> void:
	await process_frame
	_design_names()
	await _decal_sprite_mesh()
	await _everywhere()
	await _late_texture_and_start()
	await _settings_off()
	await _live_and_restore()
	await _problems()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _design_names() -> void:
	check("a game graffiti texture's design is its file name", mod_script.design_of(game_tex("tuffd")) == "tuffd")
	var other := ImageTexture.create_from_image(solid(Color.RED))
	other.resource_path = "res://assets/Vehicles/sedan.png"
	check("textures outside the graffiti folder are not graffiti", mod_script.design_of(other) == "")
	check("a texture without a path is not graffiti", mod_script.design_of(ImageTexture.create_from_image(solid(Color.RED))) == "")
	check("null is not graffiti", mod_script.design_of(null) == "")


func _decal_sprite_mesh() -> void:
	fresh()
	art("tuffd", Color.GREEN)
	var mod := start_mod()
	check("a README is written to the graffiti folder", FileAccess.file_exists(ROOT + "/README.txt"))
	var d := decal()
	await add(d)
	check("a graffiti decal shows the player's art", colour_of(d.texture_albedo).is_equal_approx(Color.GREEN))
	var orig := Image.load_from_file(ROOT + "/_originals/tuffd.png")
	check("the original design is saved for reference", orig != null and orig.get_pixel(0, 0).is_equal_approx(Color.RED))
	check("the game's own texture is not changed", colour_of(game_tex("tuffd")).is_equal_approx(Color.RED))
	var s := Sprite3D.new()
	s.texture = game_tex("tuffd")
	await add(s)
	check("a graffiti sprite shows the player's art", colour_of(s.texture).is_equal_approx(Color.GREEN))
	var shared := StandardMaterial3D.new()
	shared.albedo_texture = game_tex("tuffd")
	var m := MeshInstance3D.new()
	m.mesh = QuadMesh.new()
	m.mesh.material = shared
	await add(m)
	check("a graffiti mesh material shows the player's art", colour_of((m.get_active_material(0) as BaseMaterial3D).albedo_texture).is_equal_approx(Color.GREEN))
	check("the shared material itself is untouched", colour_of(shared.albedo_texture).is_equal_approx(Color.RED))
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nuniform sampler2D tag_tex;\nvoid fragment() { ALBEDO = texture(tag_tex, UV).rgb; }\n"
	var sm := ShaderMaterial.new()
	sm.shader = shader
	sm.set_shader_parameter("tag_tex", game_tex("tuffd"))
	var ms := MeshInstance3D.new()
	ms.mesh = QuadMesh.new()
	ms.mesh.material = sm
	await add(ms)
	check("a graffiti shader material shows the player's art",
		colour_of((ms.get_active_material(0) as ShaderMaterial).get_shader_parameter("tag_tex")).is_equal_approx(Color.GREEN))
	var plain := Decal.new()
	var not_graffiti := ImageTexture.create_from_image(solid(Color.RED))
	plain.texture_albedo = not_graffiti
	await add(plain)
	check("decals that aren't graffiti are left alone", plain.texture_albedo == not_graffiti)
	var other := decal("crown")
	await add(other)
	check("a design without player art keeps the game's", other.texture_albedo == game_tex("crown"))
	await cleanup([d, s, m, ms, plain, other, mod])


func _everywhere() -> void:
	fresh()
	art("_everywhere", Color.BLUE)
	art("tuffd", Color.GREEN)
	var mod := start_mod()
	var a := decal("tuffd")
	var b := decal("crown")
	await add(a)
	await add(b)
	check("a design's own art beats _everywhere.png", colour_of(a.texture_albedo).is_equal_approx(Color.GREEN))
	check("_everywhere.png covers designs without their own art", colour_of(b.texture_albedo).is_equal_approx(Color.BLUE))
	await cleanup([a, b, mod])


func _late_texture_and_start() -> void:
	fresh()
	art("tuffd", Color.GREEN)
	var early := decal()
	await add(early)
	var mod := start_mod()
	await process_frame
	check("graffiti already in the world is painted at start", colour_of(early.texture_albedo).is_equal_approx(Color.GREEN))
	var late := Decal.new()
	root.add_child(late)
	late.texture_albedo = game_tex("tuffd")  # set in _ready, after the node entered the tree
	await process_frame
	await process_frame
	check("graffiti picked right after entering the tree is painted", colour_of(late.texture_albedo).is_equal_approx(Color.GREEN))
	await cleanup([early, late, mod])


func _settings_off() -> void:
	fresh()
	art("tuffd", Color.GREEN)
	write_text(SETTINGS, "[graffiti]\nenabled=false\nsave_originals=false\nwatch_changes=true\n")
	var mod := start_mod()
	var d := decal()
	await add(d)
	check("graffiti off: the game's design stays", d.texture_albedo == game_tex("tuffd"))
	check("saving originals off: nothing is saved", not FileAccess.file_exists(ROOT + "/_originals/tuffd.png"))
	await cleanup([d, mod])
	DirAccess.remove_absolute(SETTINGS)
	DirAccess.make_dir_recursive_absolute(ROOT + "/_originals")
	solid(Color.YELLOW).save_png(ROOT + "/_originals/tuffd.png")
	var mod2 := start_mod()  # a later session that sees the same design
	var d2 := decal()
	await add(d2)
	check("a saved original is never overwritten",
		Image.load_from_file(ROOT + "/_originals/tuffd.png").get_pixel(0, 0).is_equal_approx(Color.YELLOW))
	await cleanup([d2, mod2])


func _live_and_restore() -> void:
	fresh()
	var hood := Hood.new()
	var mod := start_mod(hood)
	var d := decal()
	await add(d)
	check("the watcher runs about once a second", mod.get_node_or_null("WatchGraffiti") is Timer
		and is_equal_approx(mod.get_node("WatchGraffiti").wait_time, 1.0) and not mod.get_node("WatchGraffiti").is_stopped())
	mod._poll_changes()
	check("no changes: no toast", hood.ui.toasts.is_empty(), str(hood.ui.toasts))
	art("tuffd", Color.GREEN)
	mod._poll_changes()
	check("new art is applied live", colour_of(d.texture_albedo).is_equal_approx(Color.GREEN))
	check("a live update shows a toast", hood.ui.toasts.any(func(t): return "walls updated" in t[0]), str(hood.ui.toasts))
	art("tuffd", Color.BLUE, 8)
	mod._poll_changes()
	check("edited art is applied live", colour_of(d.texture_albedo).is_equal_approx(Color.BLUE))
	hood.ui.toasts.clear()
	solid(Color.YELLOW, 16).save_png(ROOT + "/_originals/tuffd.png")
	mod._poll_changes()
	check("changes to saved originals don't trigger an update", hood.ui.toasts.is_empty(), str(hood.ui.toasts))
	DirAccess.remove_absolute(ROOT + "/tuffd.png")
	mod._poll_changes()
	check("deleting the art restores the game's design", d.texture_albedo == game_tex("tuffd") and not d.has_meta("custom_graffiti_original"))
	write_text(SETTINGS, "[graffiti]\nenabled=true\nsave_originals=true\nwatch_changes=false\n")
	mod._load_settings()
	art("tuffd", Color.GREEN)
	mod._poll_changes()
	check("with live updates off, saving a file changes nothing", d.texture_albedo == game_tex("tuffd"))
	mod.reload()
	check("the Reload button still applies it", colour_of(d.texture_albedo).is_equal_approx(Color.GREEN))
	await cleanup([d, mod])


func _problems() -> void:
	fresh()
	write_text(ROOT + "/tuffd.png", "not a png")
	art("crown", Color.GREEN, 4097)
	var hood := Hood.new()
	var mod := start_mod(hood)
	var nodes := []
	for n in 3:
		var d := decal()
		nodes.append(d)
		await add(d)
	var big := decal("crown")
	nodes.append(big)
	await add(big)
	check("unreadable art keeps the game's design", nodes[0].texture_albedo == game_tex("tuffd"))
	check("unreadable art is reported once, not once per wall",
		hood.logs.filter(func(l): return "can't read" in l).size() == 1, str(hood.logs))
	check("art over 4096 pixels is refused", big.texture_albedo == game_tex("crown")
		and hood.logs.any(func(l): return "larger than" in l), str(hood.logs))
	await cleanup(nodes + [mod])


func _card() -> void:
	fresh()
	var mod: Node = mod_script.new()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	var buttons := box.find_children("*", "Button", true, false).filter(func(b): return not (b is CheckBox))
	check("card has three toggles (all on) and two buttons", toggles.size() == 3
		and toggles.all(func(t): return t.button_pressed) and buttons.size() == 2,
		"toggles=%d buttons=%d" % [toggles.size(), buttons.size()])
	if toggles.size() == 3:
		toggles[0].button_pressed = false
		toggles[2].button_pressed = false
		var cfg := ConfigFile.new()
		check("toggles are saved", cfg.load(SETTINGS) == OK and cfg.get_value("graffiti", "enabled") == false
			and cfg.get_value("graffiti", "save_originals") == true and cfg.get_value("graffiti", "watch_changes") == false)
		var mod2: Node = mod_script.new()
		var box2 := VBoxContainer.new()
		root.add_child(box2)
		mod2._mod_settings(box2, Hood.new())
		var t2 := box2.find_children("*", "CheckBox", true, false)
		check("a new instance shows the saved toggles", not t2[0].button_pressed and t2[1].button_pressed and not t2[2].button_pressed)
		mod2.free()
		box2.free()
	mod.free()
	box.free()
