extends SceneTree
# Headless tests for doorman/main.gd with a fake `hood` API.
# Run by tests/test_doorman.py, which copies this file and main.gd into
# a temporary Godot project. Prints one "PASS <name>" or "FAIL <name>: <why>"
# line per case, then "DONE <failures>", and exits 1 if any case failed.
# Timers run at 10x so the 2 s settle and 20 s give-up take a fraction of that.

const SETTINGS := "user://mod_settings/doorman.cfg"
const GUN := &"doorman"


class Bag:
	var items := {}
	func count_of(id) -> int:
		return items.get(id, 0)


class Player extends Node:
	var inventory = null


class Items:
	var fail := false
	var reject_extra := false  # refuse spread / range / reload_time, accept the rest
	var derived := []
	func derive(base, new_id, props, mod_id):
		derived.append([base, new_id, props, mod_id])
		if fail:
			return null
		if reject_extra and (props.has("spread") or props.has("range") or props.has("reload_time")):
			return null
		return {}


class Weapons:
	var player
	var gifts := []
	var shows_in_bag := true  # false: the gun goes to the hand, not counted in the bag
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


# Spawns a mod and a player, emits player_ready, and waits for the outcome.
# inv_delay: 0 = inventory ready at spawn, > 0 = appears after that
# many seconds, < 0 = never appears.
func spawn(inv_delay: float, owns_gun: bool, settings := "", ready_twice := false, free_mod_after := -1.0,
		gift_in_bag := true, ready_twice_now := false, remove_mod_after := -1.0) -> Hood:
	write_settings(settings)
	var hood := Hood.new()
	var mod: Node = mod_script.new()
	root.add_child(mod)
	var player := Player.new()
	root.add_child(player)
	hood.weapons.player = player
	hood.weapons.shows_in_bag = gift_in_bag
	mod._mod_init(hood, {"id": "doorman"})
	var bag := Bag.new()
	if owns_gun:
		bag.items[GUN] = 1
	if inv_delay == 0.0:
		player.inventory = bag
	elif inv_delay > 0.0:
		set_inventory_later(player, bag, inv_delay)
	hood.player_ready.emit(player)
	if ready_twice_now:
		hood.player_ready.emit(player)
	if ready_twice:
		await wait(0.5)
		hood.player_ready.emit(player)
	if free_mod_after >= 0.0:
		await wait(free_mod_after)
		mod.queue_free()
	if remove_mod_after >= 0.0:
		await wait(remove_mod_after)
		root.remove_child(mod)
	# Wait for an outcome (a gift, or the give-up log line) instead of a fixed
	# time: under CPU load the mod's timers fire late, so its nominal 20 s
	# give-up can take longer. The ceiling covers the cases that end silently
	# (gun owned, gift off, mod freed). After a gift, wait a little longer so a
	# second, unwanted gift would still be seen.
	await wait_until(func(): return not hood.weapons.gifts.is_empty() or gave_up(hood), 40.0)
	if not hood.weapons.gifts.is_empty():
		await wait(4.0)
	if is_instance_valid(mod):
		if mod.is_inside_tree():
			mod.queue_free()
		else:
			mod.free()
	player.queue_free()
	return hood


func gave_up(hood: Hood) -> bool:
	return hood.logs.any(func(l): return "no inventory" in str(l[0]))


func gifts_are(hood: Hood, expected: Array) -> bool:
	return hood.weapons.gifts == expected


func _run() -> void:
	await process_frame

	var h := await spawn(0.0, false)
	check("fresh character gets one gun with 16 shells", gifts_are(h, [[GUN, 16]]), str(h.weapons.gifts))

	h = await spawn(5.0, true)
	check("slow save holding the gun gives no second gun", gifts_are(h, []), str(h.weapons.gifts))

	h = await spawn(5.0, false)
	check("slow save without the gun still gives one", gifts_are(h, [[GUN, 16]]), str(h.weapons.gifts))

	h = await spawn(1.0, true)
	check("save landing inside the settle window holding the gun gives none", gifts_are(h, []), str(h.weapons.gifts))

	h = await spawn(-1.0, false)
	check("inventory that never appears gives no gun", gifts_are(h, []), str(h.weapons.gifts))
	check("inventory that never appears is logged", gave_up(h), str(h.logs))

	h = await spawn(0.0, false, "", true)
	check("player_ready twice while waiting gives one gun", gifts_are(h, [[GUN, 16]]), str(h.weapons.gifts))

	h = await spawn(0.0, false, "", false, -1.0, false, true)
	check("player_ready twice at once gives one gun even if the bag does not show it yet",
		gifts_are(h, [[GUN, 16]]), str(h.weapons.gifts))

	h = await spawn(0.0, false, "", false, 0.5)
	check("mod freed while waiting gives no gun", gifts_are(h, []), str(h.weapons.gifts))

	h = await spawn(0.0, false, "", false, -1.0, true, false, 0.5)
	check("mod taken out of the tree while waiting gives no gun", gifts_are(h, []), str(h.weapons.gifts))

	h = await spawn(0.0, false, "[gift]\ngive_on_spawn=false\nstart_shells=16\n")
	check("gift turned off in settings gives no gun", gifts_are(h, []), str(h.weapons.gifts))

	h = await spawn(0.0, false, "[gift]\ngive_on_spawn=true\nstart_shells=10\n")
	check("start_shells=10 gives 10 shells", gifts_are(h, [[GUN, 10]]), str(h.weapons.gifts))

	h = await spawn(0.0, false, "[gift]\ngive_on_spawn=true\nstart_shells=999\n")
	check("start_shells=999 is clamped to 60", gifts_are(h, [[GUN, 60]]), str(h.weapons.gifts))

	h = await spawn(0.0, false, "[gift]\ngive_on_spawn=true\nstart_shells=-5\n")
	check("start_shells=-5 is clamped to 0", gifts_are(h, [[GUN, 0]]), str(h.weapons.gifts))

	h = await spawn(0.0, false, "this is { not a config file")
	check("corrupt settings file falls back to the defaults", gifts_are(h, [[GUN, 16]]), str(h.weapons.gifts))

	_derive_failure()
	_derive_props()
	_derive_fallback()
	_settings_card()

	print("USERDIR ", OS.get_user_data_dir())
	print("DONE ", failures)
	quit(1 if failures > 0 else 0)


func _derive_props() -> void:
	var hood := Hood.new()
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "doorman"})
	var d: Array = hood.items.derived[0] if hood.items.derived.size() > 0 else []
	var props: Dictionary = d[2] if d.size() > 2 else {}
	check("derives from the shotgun under the mod's id",
		d.size() == 4 and d[0] == &"shotgun" and d[1] == GUN and d[3] == "doorman", str(d))
	check("derives once when every stat is accepted", hood.items.derived.size() == 1, str(hood.items.derived.size()))
	check("documented stats: damage *2.4, magazine 2, cooldown *0.3",
		props.get("damage") == "*2.4" and props.get("magazine_size") == 2 and props.get("attack_cooldown") == "*0.3",
		str(props))
	check("documented stats: spread *1.6, range *0.6, reload_time *0.6",
		props.get("spread") == "*1.6" and props.get("range") == "*0.6" and props.get("reload_time") == "*0.6",
		str(props))
	check("every stat change is a multiplier except the fixed 2-shell magazine",
		props.keys().all(func(k): return k in ["display_name", "description", "magazine_size"] or str(props[k]).begins_with("*")),
		str(props))
	check("listens for player_ready and shows the loaded toast",
		not hood.get_signal_connection_list("player_ready").is_empty() and hood.ui.toasts.any(func(t): return t[1] == 1),
		str(hood.ui.toasts))
	mod.free()


func _derive_fallback() -> void:
	var hood := Hood.new()
	hood.items.reject_extra = true
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "doorman"})
	var last: Array = hood.items.derived.back() if hood.items.derived.size() > 0 else []
	var props: Dictionary = last[2] if last.size() > 2 else {}
	check("refused spread/range/reload retries with the core stats",
		hood.items.derived.size() == 2 and props.get("damage") == "*2.4" and props.get("magazine_size") == 2
			and not props.has("spread") and not props.has("range") and not props.has("reload_time"),
		str(hood.items.derived))
	check("the fallback is logged", hood.logs.any(func(l): return "not accepted" in str(l[0])), str(hood.logs))
	check("the fallback still loads the gun without an error toast",
		not hood.get_signal_connection_list("player_ready").is_empty() and not hood.ui.toasts.any(func(t): return t[1] == 3),
		str(hood.ui.toasts))
	mod.free()


func _derive_failure() -> void:
	var hood := Hood.new()
	hood.items.fail = true
	var mod: Node = mod_script.new()
	root.add_child(mod)
	mod._mod_init(hood, {"id": "doorman"})
	check("failed derive shows an error toast",
		hood.ui.toasts.any(func(t): return t[1] == 3), str(hood.ui.toasts))
	check("failed derive writes a log entry",
		hood.logs.any(func(l): return "failed" in str(l[0]) and l[1] == "doorman"), str(hood.logs))
	check("failed derive does not listen for player_ready",
		hood.get_signal_connection_list("player_ready").is_empty(), "still connected")
	mod.free()


func _settings_card() -> void:
	write_settings("")
	var mod: Node = mod_script.new()
	var box := VBoxContainer.new()
	root.add_child(box)
	mod._mod_settings(box, Hood.new())
	var toggle := box.find_children("*", "CheckBox", true, false)
	var spins := box.find_children("*", "SpinBox", true, false)
	var built := toggle.size() == 1 and spins.size() == 1
	check("settings card has one toggle and one shell spin box", built, "toggles=%d spins=%d" % [toggle.size(), spins.size()])
	if not built:
		mod.free()
		box.free()
		return
	var check_box: CheckBox = toggle[0]
	var spin: SpinBox = spins[0]
	check("settings card shows the defaults", check_box.button_pressed and spin.value == 16 and spin.editable,
		"pressed=%s value=%s" % [check_box.button_pressed, spin.value])
	spin.value = 12
	check_box.button_pressed = false
	check("shell count is greyed out while the gift is off", not spin.editable, "spin still editable")
	var cfg := ConfigFile.new()
	var saved := cfg.load(SETTINGS) == OK
	check("changes are saved to the settings file",
		saved and cfg.get_value("gift", "give_on_spawn") == false and cfg.get_value("gift", "start_shells") == 12,
		"loaded=%s" % saved)
	var mod2: Node = mod_script.new()
	var box2 := VBoxContainer.new()
	root.add_child(box2)
	mod2._mod_settings(box2, Hood.new())
	var check2: CheckBox = box2.find_children("*", "CheckBox", true, false)[0]
	var spin2: SpinBox = box2.find_children("*", "SpinBox", true, false)[0]
	check("a new instance shows the saved settings", not check2.button_pressed and spin2.value == 12,
		"pressed=%s value=%s" % [check2.button_pressed, spin2.value])
	mod.free()
	mod2.free()
	box.free()
	box2.free()
