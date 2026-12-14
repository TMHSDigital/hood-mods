extends SceneTree
# Headless tests for custom_liveries/main.gd. Builds small fake vehicles
# (VehicleBody3D or grouped bodies with MeshInstance3D parts) and real files
# under user://liveries. Run by tests/test_liveries.py. Prints PASS/FAIL lines,
# then "DONE <failures>", and exits 1 if any case failed.

const ROOT := "user://liveries"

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


func wipe(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		wipe(path + "/" + sub)
		d.remove(sub)


func solid(colour: Color, size := 4) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(colour)
	return img


func textured_material(colour: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(solid(colour))
	m.albedo_color = Color(0.8, 0.8, 0.8)  # a tint the skin must clear
	return m


# A vehicle root with a "Body" mesh (surface 0 textured red) and a nested
# "Body/Trim" mesh whose material has only a colour.
func make_vehicle(name: String, scene := "", grouped := "", shared: Material = null) -> Node3D:
	var v: Node3D
	if grouped != "":
		v = RigidBody3D.new()
		v.add_to_group(grouped)
	else:
		v = VehicleBody3D.new()
	v.name = name
	v.scene_file_path = scene
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = BoxMesh.new()
	body.mesh.material = shared if shared != null else textured_material(Color.RED)
	v.add_child(body)
	var trim := MeshInstance3D.new()
	trim.name = "Trim"
	trim.mesh = BoxMesh.new()
	var tm := StandardMaterial3D.new()
	tm.albedo_color = Color(0.2, 0.2, 0.2)
	trim.mesh.material = tm
	body.add_child(trim)
	return v


func write_png(path: String, img: Image) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	img.save_png(path)


func write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func write_settings(enabled: bool, export: bool) -> void:
	write_text("user://mod_settings/custom_liveries.cfg",
		"[liveries]\nenabled=%s\nexport_templates=%s\n" % [str(enabled).to_lower(), str(export).to_lower()])


func fresh() -> void:
	wipe(ROOT)
	DirAccess.remove_absolute("user://mod_settings/custom_liveries.cfg")


func start_mod(hood: Hood) -> Node:
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "custom_liveries"})
	return mod


func spawn(v: Node) -> void:
	root.add_child(v)
	await process_frame
	await process_frame


func body_mat(v: Node) -> Material:
	return (v.get_node("Body") as MeshInstance3D).get_active_material(0)


func trim_mat(v: Node) -> Material:
	return (v.get_node("Body/Trim") as MeshInstance3D).get_active_material(0)


func tex_colour(m: Material) -> Color:
	var t: Texture2D = (m as BaseMaterial3D).albedo_texture
	return t.get_image().get_pixel(0, 0) if t != null else Color(0, 0, 0, 0)


func cleanup(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	await process_frame


func _run() -> void:
	await process_frame
	_naming()
	await _templates()
	await _skin()
	await _colours()
	await _detection()
	await _settings_off()
	await _bad_files()
	await _shared_material()
	await _reload()
	await _shader_material()
	await _live_reload()
	await _cache_and_warnings()
	await _card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _naming() -> void:
	var v := make_vehicle("Sedan2", "res://vehicles/Sedan.tscn")
	check("model name comes from the scene file", mod_script.model_name(v) == "sedan", mod_script.model_name(v))
	var w := make_vehicle("@Pickup Truck@12")
	check("without a scene, the node name is used without numbers",
		mod_script.model_name(w) == "pickup_truck", mod_script.model_name(w))
	var trim: MeshInstance3D = v.get_node("Body/Trim")
	check("part name is the mesh path with dots plus the surface",
		mod_script.part_name(v, trim, 1) == "Body.Trim_s1", mod_script.part_name(v, trim, 1))
	v.free()
	w.free()


func _templates() -> void:
	fresh()
	var hood := Hood.new()
	var mod := start_mod(hood)
	check("a README is written to the liveries folder", FileAccess.file_exists(ROOT + "/README.txt"))
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	var body := Image.load_from_file(ROOT + "/_templates/sedan/Body_s0.png")
	check("the textured part's template is its texture",
		body != null and body.get_pixel(0, 0).is_equal_approx(Color.RED), str(body))
	var trim := Image.load_from_file(ROOT + "/_templates/sedan/Body.Trim_s0.png")
	check("a colour-only part's template is a swatch of its colour",
		trim != null and trim.get_size() == Vector2i(256, 256) and trim.get_pixel(5, 5).is_equal_approx(Color(0.2, 0.2, 0.2)),
		str(trim))
	write_png(ROOT + "/_templates/sedan/Body_s0.png", solid(Color.BLUE))
	await cleanup([mod])
	mod = start_mod(hood)  # a new game session that sees the same model
	var again := make_vehicle("Car2", "res://v/sedan.tscn")
	await spawn(again)
	check("existing templates are not overwritten",
		Image.load_from_file(ROOT + "/_templates/sedan/Body_s0.png").get_pixel(0, 0).is_equal_approx(Color.BLUE))
	check("no skins means the paint is untouched", tex_colour(body_mat(v)).is_equal_approx(Color.RED))
	await cleanup([v, again, mod])


func _skin() -> void:
	fresh()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN, 8))
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	var m := body_mat(v) as BaseMaterial3D
	check("a skin PNG replaces the part's texture", tex_colour(m).is_equal_approx(Color.GREEN), str(tex_colour(m)))
	check("a skin is shown at full colour (no tint)", m.albedo_color == Color.WHITE, str(m.albedo_color))
	check("other parts keep their paint", (trim_mat(v) as BaseMaterial3D).albedo_color.is_equal_approx(Color(0.2, 0.2, 0.2)))
	var other := make_vehicle("Van", "res://v/van.tscn")
	await spawn(other)
	check("a skin only applies to its own vehicle model", tex_colour(body_mat(other)).is_equal_approx(Color.RED))
	var late := VehicleBody3D.new()
	late.scene_file_path = "res://v/sedan.tscn"
	root.add_child(late)  # the root enters first; its parts come right after
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = BoxMesh.new()
	body.mesh.material = textured_material(Color.RED)
	late.add_child(body)
	await process_frame
	await process_frame
	check("parts added just after the vehicle enters are painted", tex_colour(body_mat(late)).is_equal_approx(Color.GREEN))
	await cleanup([v, other, late, mod])


func _colours() -> void:
	fresh()
	write_text(ROOT + "/sedan/Body_s0.color", "#00ff00\n")
	write_text(ROOT + "/sedan/Body.Trim_s0.color", "#ffff00 flat")
	var mod := start_mod(Hood.new())
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	var b := body_mat(v) as BaseMaterial3D
	check("a colour file tints the part and keeps its texture",
		b.albedo_color.is_equal_approx(Color.GREEN) and b.albedo_texture != null, str(b.albedo_color))
	write_text(ROOT + "/van/Body_s0.color", "#ff00ff flat")
	var van := make_vehicle("Van", "res://v/van.tscn")
	await spawn(van)
	var f := body_mat(van) as BaseMaterial3D
	check("\"flat\" paints the part solid", f.albedo_color.is_equal_approx(Color.MAGENTA) and f.albedo_texture == null,
		str(f.albedo_texture))
	write_png(ROOT + "/truck/Body_s0.png", solid(Color.GREEN))
	write_text(ROOT + "/truck/Body_s0.color", "#ff0000 flat")
	var truck := make_vehicle("Truck", "res://v/truck.tscn")
	await spawn(truck)
	check("a skin wins over a colour file for the same part", tex_colour(body_mat(truck)).is_equal_approx(Color.GREEN))
	await cleanup([v, van, truck, mod])


func _detection() -> void:
	fresh()
	write_png(ROOT + "/bike/Body_s0.png", solid(Color.GREEN))
	write_png(ROOT + "/prop/Body_s0.png", solid(Color.GREEN))
	var mod := start_mod(Hood.new())
	var grouped := make_vehicle("Bike", "res://v/bike.tscn", "vehicles")
	await spawn(grouped)
	check("a body in the 'vehicles' group counts as a vehicle", tex_colour(body_mat(grouped)).is_equal_approx(Color.GREEN))
	var prop := make_vehicle("Prop", "res://v/prop.tscn", "props")
	await spawn(prop)
	check("other bodies are left alone", tex_colour(body_mat(prop)).is_equal_approx(Color.RED))
	await cleanup([grouped, prop, mod])
	# Vehicles already in the world when the mod starts are painted too.
	var early := make_vehicle("Bike", "res://v/bike.tscn")
	await spawn(early)
	var mod2 := start_mod(Hood.new())
	await process_frame
	check("vehicles already in the world are painted at start", tex_colour(body_mat(early)).is_equal_approx(Color.GREEN))
	await cleanup([early, mod2])


func _settings_off() -> void:
	fresh()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	write_settings(false, false)
	var mod := start_mod(Hood.new())
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	check("liveries off: paint untouched", tex_colour(body_mat(v)).is_equal_approx(Color.RED))
	check("template export off: no templates written", not FileAccess.file_exists(ROOT + "/_templates/sedan/Body_s0.png"))
	await cleanup([v, mod])


func _bad_files() -> void:
	fresh()
	write_text(ROOT + "/sedan/Body_s0.png", "this is not a png")
	write_text(ROOT + "/sedan/Body.Trim_s0.color", "blueish")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	check("an unreadable PNG keeps the original paint", tex_colour(body_mat(v)).is_equal_approx(Color.RED))
	check("an unreadable PNG is reported", hood.logs.any(func(l): return "can't read" in l), str(hood.logs))
	check("a bad colour is reported and ignored",
		hood.logs.any(func(l): return "write a colour like" in l)
		and (trim_mat(v) as BaseMaterial3D).albedo_color.is_equal_approx(Color(0.2, 0.2, 0.2)), str(hood.logs))
	write_png(ROOT + "/van/Body_s0.png", solid(Color.GREEN, 4097))
	var van := make_vehicle("Van", "res://v/van.tscn")
	await spawn(van)
	check("an image over 4096 pixels is refused", tex_colour(body_mat(van)).is_equal_approx(Color.RED)
		and hood.logs.any(func(l): return "larger than" in l), str(hood.logs))
	await cleanup([v, van, mod])


func _shared_material() -> void:
	fresh()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	var shared := textured_material(Color.RED)
	var mod := start_mod(Hood.new())
	var a := make_vehicle("Car", "res://v/sedan.tscn", "", shared)
	var b := make_vehicle("Van", "res://v/van.tscn", "", shared)
	await spawn(a)
	await spawn(b)
	check("painting one model doesn't repaint another that shares its material",
		tex_colour(body_mat(a)).is_equal_approx(Color.GREEN) and tex_colour(body_mat(b)).is_equal_approx(Color.RED)
		and tex_colour(shared).is_equal_approx(Color.RED))
	await cleanup([a, b, mod])


func _reload() -> void:
	fresh()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	var mod := start_mod(Hood.new())
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.BLUE))
	mod.reload()
	check("reload applies an edited skin", tex_colour(body_mat(v)).is_equal_approx(Color.BLUE))
	DirAccess.remove_absolute(ROOT + "/sedan/Body_s0.png")
	mod.reload()
	check("reload after deleting a skin restores the original paint", tex_colour(body_mat(v)).is_equal_approx(Color.RED)
		and (v.get_node("Body") as MeshInstance3D).get_surface_override_material(0) == null)
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	mod.reload()
	write_settings(false, true)
	mod.reload()
	check("reload picks up liveries being turned off", tex_colour(body_mat(v)).is_equal_approx(Color.RED))
	await cleanup([v, mod])


func _shader_material() -> void:
	fresh()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nuniform sampler2D albedo_tex;\nuniform vec4 base_color : source_color;\nvoid fragment() { ALBEDO = texture(albedo_tex, UV).rgb * base_color.rgb; }\n"
	var sm := ShaderMaterial.new()
	sm.shader = shader
	sm.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(solid(Color.RED)))
	var mod := start_mod(Hood.new())
	var v := make_vehicle("Car", "res://v/sedan.tscn", "", sm)
	await spawn(v)
	var tex: Texture2D = (body_mat(v) as ShaderMaterial).get_shader_parameter("albedo_tex")
	check("a shader material's albedo texture takes the skin", tex != null and tex.get_image().get_pixel(0, 0).is_equal_approx(Color.GREEN))
	var tpl := Image.load_from_file(ROOT + "/_templates/sedan/Body_s0.png")
	check("a shader material's texture is exported as the template", tpl != null and tpl.get_pixel(0, 0).is_equal_approx(Color.RED))
	await cleanup([v, mod])


func _card() -> void:
	fresh()
	var mod: Node = mod_script.new()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	var buttons := box.find_children("*", "Button", true, false).filter(func(b): return not (b is CheckBox))
	check("card has three toggles (all on) and two buttons",
		toggles.size() == 3 and toggles.all(func(t): return t.button_pressed) and buttons.size() == 2,
		"toggles=%d buttons=%d" % [toggles.size(), buttons.size()])
	if toggles.size() == 3:
		toggles[0].button_pressed = false
		var cfg := ConfigFile.new()
		check("turning liveries off is saved", cfg.load("user://mod_settings/custom_liveries.cfg") == OK
			and cfg.get_value("liveries", "enabled") == false and cfg.get_value("liveries", "export_templates") == true)
		var mod2: Node = mod_script.new()
		var box2 := VBoxContainer.new()
		root.add_child(box2)
		mod2._mod_settings(box2, Hood.new())
		var t2 := box2.find_children("*", "CheckBox", true, false)
		check("a new instance shows the saved toggles", not t2[0].button_pressed and t2[1].button_pressed)
		toggles[2].button_pressed = false
		cfg = ConfigFile.new()
		check("turning live updates off is saved", cfg.load("user://mod_settings/custom_liveries.cfg") == OK
			and cfg.get_value("liveries", "watch_changes") == false)
		mod2.free()
		box2.free()
	mod.free()
	box.free()


func _live_reload() -> void:
	fresh()
	var hood := Hood.new()
	var mod := start_mod(hood)
	var v := make_vehicle("Car", "res://v/sedan.tscn")
	await spawn(v)
	check("the watcher runs about once a second",
		mod.get_node_or_null("WatchLiveries") is Timer and is_equal_approx(mod.get_node("WatchLiveries").wait_time, 1.0)
		and not mod.get_node("WatchLiveries").is_stopped())
	mod._poll_changes()
	check("no file changes: nothing repainted and no toast", tex_colour(body_mat(v)).is_equal_approx(Color.RED)
		and not hood.ui.toasts.any(func(t): return "updated" in t[0]), str(hood.ui.toasts))
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	mod._poll_changes()
	check("a new skin file is applied live", tex_colour(body_mat(v)).is_equal_approx(Color.GREEN))
	check("a live update shows a toast", hood.ui.toasts.any(func(t): return "paint updated" in t[0]), str(hood.ui.toasts))
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.BLUE, 8))  # a different size, so the stamp changes
	mod._poll_changes()
	check("an edited skin file is applied live", tex_colour(body_mat(v)).is_equal_approx(Color.BLUE))
	write_png(ROOT + "/_templates/sedan/Body_s0.png", solid(Color.YELLOW, 16))
	write_png(ROOT + "/_templates/stray.png", solid(Color.YELLOW, 16))
	hood.ui.toasts.clear()
	mod._poll_changes()
	check("template changes don't trigger a repaint", hood.ui.toasts.is_empty(), str(hood.ui.toasts))
	DirAccess.remove_absolute(ROOT + "/sedan/Body_s0.png")
	mod._poll_changes()
	check("deleting a skin file restores the paint live", tex_colour(body_mat(v)).is_equal_approx(Color.RED))
	write_settings(true, true)
	write_text("user://mod_settings/custom_liveries.cfg",
		"[liveries]\nenabled=true\nexport_templates=true\nwatch_changes=false\n")
	mod._load_settings()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN, 4))
	mod._poll_changes()
	check("with live updates off, saving a file changes nothing", tex_colour(body_mat(v)).is_equal_approx(Color.RED))
	await cleanup([v, mod])


func _cache_and_warnings() -> void:
	fresh()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.GREEN))
	write_text(ROOT + "/van/Body_s0.png", "not a png")
	var hood := Hood.new()
	var mod := start_mod(hood)
	var a := make_vehicle("Car", "res://v/sedan.tscn")
	var b := make_vehicle("Car2", "res://v/sedan.tscn")
	await spawn(a)
	await spawn(b)
	var ta: Texture2D = (body_mat(a) as BaseMaterial3D).albedo_texture
	var tb: Texture2D = (body_mat(b) as BaseMaterial3D).albedo_texture
	check("cars of the same model share one loaded skin", ta != null and ta == tb)
	var vans := []
	for n in 3:
		var van := make_vehicle("Van%d" % n, "res://v/van.tscn")
		vans.append(van)
		await spawn(van)
	var count := func(): return hood.logs.filter(func(l): return "can't read" in l).size()
	check("a broken file is reported once, not once per vehicle", count.call() == 1, str(hood.logs))
	mod.reload()
	check("after a reload the problem is reported again (once)", count.call() == 2, str(hood.logs))
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.BLUE, 8))
	mod.reload()
	check("a changed skin file is read again", tex_colour(body_mat(a)).is_equal_approx(Color.BLUE)
		and (body_mat(a) as BaseMaterial3D).albedo_texture != ta)
	# With live updates off, a car spawning after an edit still gets the new skin.
	write_text("user://mod_settings/custom_liveries.cfg",
		"[liveries]\nenabled=true\nexport_templates=true\nwatch_changes=false\n")
	mod.reload()
	write_png(ROOT + "/sedan/Body_s0.png", solid(Color.YELLOW, 16))
	var c := make_vehicle("Car3", "res://v/sedan.tscn")
	await spawn(c)
	check("a car spawned after an edit (no reload) gets the edited skin", tex_colour(body_mat(c)).is_equal_approx(Color.YELLOW))
	await cleanup([a, b, c, mod] + vans)
