extends Node

## Street Arsenal: stronger copies of the game's pistol and rifle.
## Stats are multipliers on the base item, so they follow the game's own
## values. Each weapon loads on its own: if one base item is missing, the
## other still works.

const WEAPONS := [
	{
		"id": &"corner_piece",
		"base": &"pistol",
		"key": "corner_piece",
		"name": "Corner Piece",
		"props": {
			"display_name": "Corner Piece",
			"description": "A tuned pistol with an extended mag. Hits a little harder and cycles faster.",
			"damage": "*1.25",
			"magazine_size": "*2",
			"attack_cooldown": "*0.8",
		},
		"ammo": 36,
	},
	{
		"id": &"block_party",
		"base": &"rifle",
		"key": "block_party",
		"name": "Block Party",
		"props": {
			"display_name": "Block Party",
			"description": "A drum-fed rifle: twice the rounds and a bit more punch, at a slightly slower rate.",
			"damage": "*1.15",
			"magazine_size": "*2",
			"attack_cooldown": "*1.1",
		},
		"ammo": 60,
	},
]
const SETTINGS_PATH := "user://mod_settings/street_arsenal.cfg"
# Same gift timing as Street Sweeper: wait on the inventory, not a delay.
const POLL_SECONDS := 0.25
const SETTLE_SECONDS := 2.0           # inventory must exist this long first
const INVENTORY_WAIT_SECONDS := 20.0  # give up if it never shows up

var hood
var mod_id := "street_arsenal"
var loaded: Array = []       # weapon entries whose derive succeeded
var enabled := {}            # setting key -> give on spawn
var _granting := false


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	# Registered every start, on every peer, before a save holding them loads.
	for w in WEAPONS:
		if hood.items.derive(w.base, w.id, w.props, mod_id) == null:
			hood.ui.toast("Street Arsenal: %s failed to load (no '%s' item?)" % [w.name, w.base], 3)
			hood.log_info("Street Arsenal: derive from '%s' failed, %s skipped" % [w.base, w.name], mod_id)
		else:
			loaded.append(w)
	if loaded.is_empty():
		return
	hood.player_ready.connect(_on_player_ready)
	hood.log_info("Street Arsenal ready (%d weapons)" % loaded.size(), mod_id)
	hood.ui.toast("Street Arsenal loaded", 1)


func _on_player_ready(player: Node) -> void:
	if _granting:  # a second spawn while one check is still waiting
		return
	_granting = true
	await _grant_missing(player)
	_granting = false


func _wanted() -> Array:
	return loaded.filter(func(w): return enabled.get(w.key, true))


func _grant_missing(player: Node) -> void:
	_load_settings()
	if _wanted().is_empty():
		return
	# Never decide while the inventory is missing: wait until it exists and has
	# held for SETTLE_SECONDS, checking ownership on every poll.
	var waited := 0.0
	var settled := 0.0
	var bag = null
	while settled < SETTLE_SECONDS:
		if waited >= INVENTORY_WAIT_SECONDS:
			hood.log_info("Street Arsenal: no inventory after %d s, no gift" % int(INVENTORY_WAIT_SECONDS), mod_id)
			return
		await get_tree().create_timer(POLL_SECONDS).timeout
		waited += POLL_SECONDS
		if not is_inside_tree() or not is_instance_valid(player):
			return
		bag = player.get("inventory")
		if bag == null:
			settled = 0.0
			continue
		if _wanted().all(func(w): return bag.count_of(w.id) > 0):
			return
		settled += POLL_SECONDS
	_load_settings()  # the card may have changed while we waited
	var given := []
	for w in _wanted():
		if bag.count_of(w.id) > 0:
			continue
		# Host only (does nothing on a co-op client): weapon + ammo, in hand.
		if hood.weapons.give_and_equip(w.id, w.ammo):
			given.append(w.name)
	if not given.is_empty():
		hood.ui.toast("Added to your bag: " + ", ".join(given), 1)


# Settings card in the MODS window: one toggle per weapon. Only the host's
# settings matter in co-op, since only the host gives weapons.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	for w in WEAPONS:
		var toggle := CheckBox.new()
		toggle.text = "Give a %s on spawn (host / single player)" % w.name
		toggle.button_pressed = enabled.get(w.key, true)
		box.add_child(toggle)
		var key: String = w.key
		toggle.toggled.connect(func(on: bool) -> void:
			enabled[key] = on
			_save_settings())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults (all on)
	for w in WEAPONS:
		enabled[w.key] = bool(cfg.get_value("gift", w.key, true))


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	for w in WEAPONS:
		cfg.set_value("gift", w.key, enabled.get(w.key, true))
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Street Arsenal: could not save settings (error %d)" % err, mod_id)
