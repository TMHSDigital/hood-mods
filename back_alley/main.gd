extends Node

## Back Alley: two guns that trade one strength for another.
## The Buzzcut turns the game's pistol into a machine pistol (many weak shots);
## the Long Haul turns its rifle into a marksman rifle (few heavy shots).
## Stats are multipliers on the base item, so they track the game's values.
## Each gun loads on its own: a missing base item skips only that gun.

const GUNS := [
	{
		"id": &"buzzcut",
		"base": &"pistol",
		"key": "buzzcut",
		"name": "Buzzcut",
		"props": {
			"display_name": "Buzzcut",
			"description": "A machine pistol with a long mag. Lighter hits, but it empties fast.",
			"damage": "*0.7",
			"magazine_size": "*2.5",
			"attack_cooldown": "*0.45",
		},
		"ammo": 60,
	},
	{
		"id": &"long_haul",
		"base": &"rifle",
		"key": "long_haul",
		"name": "Long Haul",
		"props": {
			"display_name": "Long Haul",
			"description": "A marksman rifle: each round hits more than twice as hard, with half the mag and a slow trigger.",
			"damage": "*2.2",
			"magazine_size": "*0.5",
			"attack_cooldown": "*2.0",
		},
		"ammo": 30,
	},
]
const SETTINGS_PATH := "user://mod_settings/back_alley.cfg"
# The gift waits for the player's inventory instead of a fixed delay.
const POLL_SECONDS := 0.25
const SETTLE_SECONDS := 2.0           # the inventory has to exist this long
const INVENTORY_WAIT_SECONDS := 20.0  # stop waiting after this

var hood
var mod_id := "back_alley"
var loaded: Array = []       # gun entries that derived successfully
var enabled := {}            # setting key -> give on spawn
var _granting := false


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	# Derive on every start and on every peer, so saves holding the guns load.
	for gun in GUNS:
		if hood.items.derive(gun.base, gun.id, gun.props, mod_id) == null:
			hood.ui.toast("Back Alley: %s failed to load (no '%s' item?)" % [gun.name, gun.base], 3)
			hood.log_info("Back Alley: derive from '%s' failed, %s skipped" % [gun.base, gun.name], mod_id)
			continue
		loaded.append(gun)
	if loaded.is_empty():
		return
	hood.player_ready.connect(_on_player_ready)
	hood.log_info("Back Alley ready (%d guns)" % loaded.size(), mod_id)
	hood.ui.toast("Back Alley loaded", 1)


func _on_player_ready(player: Node) -> void:
	if _granting:  # already waiting on an earlier spawn
		return
	_granting = true
	await _give_missing(player)
	_granting = false


func _wanted() -> Array:
	return loaded.filter(func(gun): return enabled.get(gun.key, true))


func _give_missing(player: Node) -> void:
	_load_settings()
	if _wanted().is_empty():
		return
	# Decide only once the inventory exists and has stayed for SETTLE_SECONDS;
	# check ownership on each poll so a save that lands late is respected.
	var waited := 0.0
	var settled := 0.0
	var bag = null
	while settled < SETTLE_SECONDS:
		if waited >= INVENTORY_WAIT_SECONDS:
			hood.log_info("Back Alley: no inventory after %d s, no gift" % int(INVENTORY_WAIT_SECONDS), mod_id)
			return
		await get_tree().create_timer(POLL_SECONDS).timeout
		waited += POLL_SECONDS
		if not is_inside_tree() or not is_instance_valid(player):
			return
		bag = player.get("inventory")
		if bag == null:
			settled = 0.0
			continue
		if _wanted().all(func(gun): return bag.count_of(gun.id) > 0):
			return
		settled += POLL_SECONDS
	_load_settings()  # pick up any change made in the card while waiting
	var given := []
	for gun in _wanted():
		if bag.count_of(gun.id) > 0:
			continue
		# Host only: a co-op client gets nothing from this call.
		if hood.weapons.give_and_equip(gun.id, gun.ammo):
			given.append(gun.name)
	if not given.is_empty():
		hood.ui.toast("Added to your bag: " + ", ".join(given), 1)


# Settings card in the MODS window, one toggle per gun. In co-op only the
# host's settings count, because only the host hands out guns.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	for gun in GUNS:
		var toggle := CheckBox.new()
		toggle.text = "Give a %s on spawn (host / single player)" % gun.name
		toggle.button_pressed = enabled.get(gun.key, true)
		box.add_child(toggle)
		var key: String = gun.key
		toggle.toggled.connect(func(on: bool) -> void:
			enabled[key] = on
			_save_settings())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # missing or unreadable: keep the defaults (every gift on)
	for gun in GUNS:
		enabled[gun.key] = bool(cfg.get_value("gift", gun.key, true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	for gun in GUNS:
		cfg.set_value("gift", gun.key, enabled.get(gun.key, true))
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Back Alley: could not save settings (error %d)" % err, mod_id)
