extends SceneTree
# Headless tests for back_alley/main.gd with a fake `hood` API.
# Run by tests/test_back_alley.py, which copies this file and main.gd into a
# temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.

const SETTINGS := "user://mod_settings/back_alley.cfg"
const PISTOL := &"buzzcut"
const RIFLE := &"long_haul"
const PISTOL_GIFT := [PISTOL, 60]
const RIFLE_GIFT := [RIFLE, 30]


class Bag:
	var items := {}
	func count_of(id) -> int:
		return items.get(id, 0)


class Player extends Node:
	var inventory = null


class Items:
	var missing_bases := []
	var derived := []
	func derive(base, new_id, props, mod_id):
		derived.append([base, new_id, props, mod_id])
		return null if base in missing_bases else {}


class Weapons:
	var player
	var gifts := []
	var shows_in_bag := true
	func give_and_equip(id, ammo) -> bool:
		gifts.append([id, ammo])
		if shows_in_bag and player != null and player.inventory != null:
			player.inventory.items[id] = player.inventory.items.get(id, 0) + 1
		return true


class UI:
	var toasts := []
	func toast(text, kind):
		toasts.append([text, kind])


class Hood:
	signal player_ready(p)
	var items := Items.new()
	var weapons := Weapons.new()
	var ui := UI.new()
	var logs := []
	var listening := false  # player_ready had a listener right after _mod_init
	func log_info(msg, mod_id):
		logs.append([msg, mod_id])


var failures := 0
var mod_script: Script


func _initialize() -> void:
	mod_script = load("res://main.gd")
	Engine.time_scale = 10.0
	_run()


func check(name: String, ok: bool, why: String) -> void:
	if ok:
		print("PASS ", name)
	else:
		failures += 1
		print("FAIL ", name, ": ", why)


func write_settings(text: String) -> void:
	DirAccess.remove_absolute(SETTINGS)
	if text != "":
		DirAccess.make_dir_recursive_absolute(SETTINGS.get_base_dir())
		var f := FileAccess.open(SETTINGS, FileAccess.WRITE)
		f.store_string(text)
		f.close()


func wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func wait_until(done: Callable, max_seconds: float) -> void:
	var waited := 0.0
	while not done.call() and waited < max_seconds:
		await wait(0.25)
		waited += 0.25


func set_inventory_later(player: Player, bag: Bag, delay: float) -> void:
	await wait(delay)
	if is_instance_valid(player):
		player.inventory = bag


func gave_up(hood: Hood) -> bool:
	return hood.logs.any(func(l): return "no inventory" in str(l[0]))


# Options: inv_delay (0 at spawn, > 0 later, < 0 never), owned (ids already in
# the save), settings (file text), missing (base ids derive refuses),
# ready_twice_now, gift_in_bag, remove_after, settings_while_waiting.
func spawn(o := {}) -> Hood:
	write_settings(o.get("settings", ""))
	var hood := Hood.new()
	hood.items.missing_bases = o.get("missing", [])
	var mod: Node = mod_script.new()
	root.add_child(mod)
	var player := Player.new()
	root.add_child(player)
	hood.weapons.player = player
	hood.weapons.shows_in_bag = o.get("gift_in_bag", true)
	mod._mod_init(hood, {"id": "back_alley"})
	var bag := Bag.new()
	for id in o.get("owned", []):
		bag.items[id] = 1
	var inv_delay: float = o.get("inv_delay", 0.0)
	if inv_delay == 0.0:
		player.inventory = bag
	elif inv_delay > 0.0:
		set_inventory_later(player, bag, inv_delay)
	hood.player_ready.emit(player)
	if o.get("ready_twice_now", false):
		hood.player_ready.emit(player)
	if o.has("settings_while_waiting"):
		await wait(0.5)
		write_settings(o.settings_while_waiting)
	if o.has("remove_after"):
		await wait(o.remove_after)
		root.remove_child(mod)
	# Wait for an outcome, not a fixed time (timers run late under load); the
	# ceiling covers cases that end silently. After a gift, wait a little longer
	# so an unwanted second gift would still show up.
	await wait_until(func(): return not hood.weapons.gifts.is_empty() or gave_up(hood), 40.0)
	if not hood.weapons.gifts.is_empty():
		await wait(4.0)
	if mod.is_inside_tree():
		mod.queue_free()
	else:
		mod.free()
	player.queue_free()
	return hood


func gifts(hood: Hood) -> Array:
	return hood.weapons.gifts


func _run() -> void:
	await process_frame
	_derive_cases()

	var h := await spawn()
	check("fresh character gets both guns with their ammo", gifts(h) == [PISTOL_GIFT, RIFLE_GIFT], str(gifts(h)))
	check("one toast lists what was added",
		h.ui.toasts.any(func(t): return t[1] == 1 and "Buzzcut" in t[0] and "Long Haul" in t[0]), str(h.ui.toasts))

	h = await spawn({"inv_delay": 5.0, "owned": [PISTOL, RIFLE]})
	check("slow save holding both gives nothing", gifts(h) == [], str(gifts(h)))

	h = await spawn({"inv_delay": 5.0, "owned": [PISTOL]})
	check("slow save holding the Buzzcut gives only the Long Haul", gifts(h) == [RIFLE_GIFT], str(gifts(h)))

	h = await spawn({"inv_delay": 1.0, "owned": [RIFLE]})
	check("save landing inside the settle window holding the Long Haul gives only the Buzzcut",
		gifts(h) == [PISTOL_GIFT], str(gifts(h)))

	h = await spawn({"inv_delay": -1.0})
	check("inventory that never appears gives nothing", gifts(h) == [], str(gifts(h)))
	check("inventory that never appears is logged", gave_up(h), str(h.logs))

	h = await spawn({"ready_twice_now": true, "gift_in_bag": false})
	check("player_ready twice at once gives each gun once", gifts(h) == [PISTOL_GIFT, RIFLE_GIFT], str(gifts(h)))

	h = await spawn({"remove_after": 0.5})
	check("mod taken out of the tree while waiting gives nothing", gifts(h) == [], str(gifts(h)))

	h = await spawn({"settings": "[gift]\nbuzzcut=false\nlong_haul=true\n"})
	check("Buzzcut gift off gives only the Long Haul", gifts(h) == [RIFLE_GIFT], str(gifts(h)))

	h = await spawn({"settings": "[gift]\nbuzzcut=false\nlong_haul=false\n"})
	check("both gifts off gives nothing", gifts(h) == [], str(gifts(h)))

	h = await spawn({"settings": "[gift]\nbuzzcut=true\nlong_haul=true\n",
		"settings_while_waiting": "[gift]\nbuzzcut=true\nlong_haul=false\n"})
	check("turning a gift off while waiting is respected", gifts(h) == [PISTOL_GIFT], str(gifts(h)))

	h = await spawn({"settings": "not { a config"})
	check("corrupt settings file gives both (defaults)", gifts(h) == [PISTOL_GIFT, RIFLE_GIFT], str(gifts(h)))

	h = await spawn({"missing": [&"rifle"]})
	check("missing rifle base still gives the Buzzcut", gifts(h) == [PISTOL_GIFT], str(gifts(h)))

	h = await spawn({"missing": [&"pistol"]})
	check("missing pistol base still gives the Long Haul", gifts(h) == [RIFLE_GIFT], str(gifts(h)))

	_settings_card()
	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _init_mod(missing := []) -> Hood:
	var hood := Hood.new()
	hood.items.missing_bases = missing
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "back_alley"})
	hood.listening = not hood.get_signal_connection_list("player_ready").is_empty()
	mod.free()
	return hood


func _derive_cases() -> void:
	var h := _init_mod()
	var d: Array = h.items.derived
	check("derives from the pistol and rifle under the mod's id",
		d.size() == 2 and d[0][0] == &"pistol" and d[0][1] == PISTOL and d[1][0] == &"rifle" and d[1][1] == RIFLE
		and d[0][3] == "back_alley" and d[1][3] == "back_alley", str(d))
	var p: Dictionary = d[0][2] if d.size() > 0 else {}
	var r: Dictionary = d[1][2] if d.size() > 1 else {}
	check("Buzzcut stats: damage *0.7, magazine *2.5, cooldown *0.45",
		p.get("damage") == "*0.7" and p.get("magazine_size") == "*2.5" and p.get("attack_cooldown") == "*0.45"
		and p.get("display_name") == "Buzzcut", str(p))
	check("Long Haul stats: damage *2.2, magazine *0.5, cooldown *2.0",
		r.get("damage") == "*2.2" and r.get("magazine_size") == "*0.5" and r.get("attack_cooldown") == "*2.0"
		and r.get("display_name") == "Long Haul", str(r))
	check("every gun has a description", p.get("description", "") != "" and r.get("description", "") != "",
		str([p.get("description"), r.get("description")]))
	check("both loaded: listens for player_ready, no error toast",
		h.listening and not h.ui.toasts.any(func(t): return t[1] == 3),
		str(h.ui.toasts))
	check("both loaded: logs that it is ready",
		h.logs.any(func(l): return "ready (2 guns)" in str(l[0]) and l[1] == "back_alley"), str(h.logs))

	h = _init_mod([&"rifle"])
	check("missing rifle: error toast names Long Haul",
		h.ui.toasts.any(func(t): return t[1] == 3 and "Long Haul" in t[0]), str(h.ui.toasts))
	check("missing rifle: log line names the base and the gun",
		h.logs.any(func(l): return "'rifle'" in str(l[0]) and "Long Haul" in str(l[0])), str(h.logs))
	check("missing rifle: still listens for player_ready", h.listening, "not connected")

	h = _init_mod([&"pistol"])
	check("missing pistol: error toast names Buzzcut, not Long Haul",
		h.ui.toasts.filter(func(t): return t[1] == 3).map(func(t): return "Buzzcut" in t[0]) == [true],
		str(h.ui.toasts))

	h = _init_mod([&"pistol", &"rifle"])
	check("both missing: two error toasts", h.ui.toasts.filter(func(t): return t[1] == 3).size() == 2, str(h.ui.toasts))
	check("both missing: does not listen for player_ready", not h.listening, "still connected")


func _settings_card() -> void:
	write_settings("")
	var mod: Node = mod_script.new()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var toggles := box.find_children("*", "CheckBox", true, false)
	check("settings card has one toggle per gun, both on", toggles.size() == 2
		and toggles.all(func(t): return t.button_pressed), "toggles=%d" % toggles.size())
	if toggles.size() != 2:
		mod.free()
		box.free()
		return
	check("toggles are labelled with the gun names",
		"Buzzcut" in toggles[0].text and "Long Haul" in toggles[1].text, toggles[0].text + " / " + toggles[1].text)
	toggles[1].button_pressed = false
	var cfg := ConfigFile.new()
	var saved := cfg.load(SETTINGS) == OK
	check("turning a toggle off saves it",
		saved and cfg.get_value("gift", "buzzcut") == true and cfg.get_value("gift", "long_haul") == false,
		"loaded=%s" % saved)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	root.add_child(box2)
	mod2._mod_settings(box2, Hood.new())
	var t2 := box2.find_children("*", "CheckBox", true, false)
	check("a new instance shows the saved toggles", t2.size() == 2 and t2[0].button_pressed and not t2[1].button_pressed,
		"count=%d" % t2.size())
	mod.free()
	mod2.free()
	box.free()
	box2.free()
