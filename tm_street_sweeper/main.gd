extends Node

## TM Street Sweeper: a stronger copy of the game's shotgun.
## Base shotgun (resources/items/shotgun.tres, game 0.14.38): damage 25 per
## pellet, 7 pellets, magazine 6, attack_cooldown 0.95, ammo shotgun_shell.

const GUN_ID := &"tm_street_sweeper"
const BASE_ID := &"shotgun"
const DEFAULT_SHELLS := 24
const MAX_SHELLS := 60
const SETTINGS_PATH := "user://mod_settings/tm_street_sweeper.cfg"
# The save's inventory can land well after player_ready, and load times vary a
# lot between machines, so the gift waits on the inventory, not on a fixed delay.
const POLL_SECONDS := 0.25
const SETTLE_SECONDS := 2.0           # inventory must exist this long, gun-free
const INVENTORY_WAIT_SECONDS := 20.0  # give up if it never shows up

var hood
var mod_id := "tm_street_sweeper"
var _granting := false
# Settings from the MODS window card (see _mod_settings).
var give_on_spawn := true
var start_shells := DEFAULT_SHELLS


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	# Registered every start, on every peer, before a save holding it loads.
	var item = hood.items.derive(BASE_ID, GUN_ID, {
		"display_name": "Street Sweeper",
		"description": "A sawn-down pump gun that hits harder and holds twice the shells.",
		"damage": "*1.6",          # 25 -> 40 per pellet
		"magazine_size": 12,       # 6 -> 12
		"attack_cooldown": 0.7,    # 0.95 -> 0.7
	}, mod_id)
	if item == null:
		hood.ui.toast("Street Sweeper failed to load (see mods_log.txt)", 3)
		return
	hood.player_ready.connect(_on_player_ready)
	hood.log_info("Street Sweeper ready", mod_id)
	hood.ui.toast("TM Street Sweeper loaded", 1)


func _on_player_ready(player: Node) -> void:
	if _granting:  # a second spawn while one check is still waiting
		return
	_granting = true
	await _grant_if_missing(player)
	_granting = false


func _grant_if_missing(player: Node) -> void:
	_load_settings()
	if not give_on_spawn:
		return
	# Give one only if none is owned. Never decide while the inventory is
	# missing: wait until it exists and has held no Street Sweeper for
	# SETTLE_SECONDS, checking again on every poll.
	var waited := 0.0
	var settled := 0.0
	while settled < SETTLE_SECONDS:
		if waited >= INVENTORY_WAIT_SECONDS:
			hood.log_info("Street Sweeper: no inventory after %d s, no gift" % int(INVENTORY_WAIT_SECONDS), mod_id)
			return
		await get_tree().create_timer(POLL_SECONDS).timeout
		waited += POLL_SECONDS
		if not is_inside_tree() or not is_instance_valid(player):
			return
		var bag = player.get("inventory")
		if bag == null:
			settled = 0.0
			continue
		if bag.count_of(GUN_ID) > 0:
			return
		settled += POLL_SECONDS
	# Host only (does nothing on a co-op client): gun + shells, put in hand.
	if hood.weapons.give_and_equip(GUN_ID, start_shells):
		hood.ui.toast("Street Sweeper added to your bag", 1)


# Settings card in the MODS window. Only the host's settings matter in co-op,
# since only the host gives the gun.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var give := CheckBox.new()
	give.text = "Give a Street Sweeper on spawn (host / single player)"
	give.button_pressed = give_on_spawn
	box.add_child(give)
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Starting shells"
	var spin := SpinBox.new()
	spin.min_value = 0
	spin.max_value = MAX_SHELLS
	spin.step = 1
	spin.value = start_shells
	spin.editable = give_on_spawn
	row.add_child(label)
	row.add_child(spin)
	box.add_child(row)
	give.toggled.connect(func(on: bool) -> void:
		give_on_spawn = on
		spin.editable = on
		_save_settings())
	spin.value_changed.connect(func(value: float) -> void:
		start_shells = int(value)
		_save_settings())


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	give_on_spawn = bool(cfg.get_value("gift", "give_on_spawn", true))
	start_shells = clampi(int(cfg.get_value("gift", "start_shells", DEFAULT_SHELLS)), 0, MAX_SHELLS)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("gift", "give_on_spawn", give_on_spawn)
	cfg.set_value("gift", "start_shells", start_shells)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK and hood != null:
		hood.log_info("Street Sweeper: could not save settings (error %d)" % err, mod_id)
