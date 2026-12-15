extends Node

## Doorman: a sawed-off double-barrel made from the game's shotgun.
## Base shotgun (resources/items/shotgun.tres, game 0.14.38): damage 25 per
## pellet, 7 pellets, magazine 6, attack_cooldown 0.95, ammo shotgun_shell.
## Where Street Sweeper is a 12-shell pump, the Doorman holds two shells that
## hit far harder per pellet, scatter wider and fall off sooner, and it fires
## both barrels back to back and reloads quickly.
## The spread, range and reload multipliers use property names this repo has
## not seen the game accept. If derive refuses them, the gun is derived again
## with only damage, magazine and fire rate, so it still loads (logged).

const GUN_ID := &"doorman"
const BASE_ID := &"shotgun"
const DEFAULT_SHELLS := 16
const MAX_SHELLS := 60
const SETTINGS_PATH := "user://mod_settings/doorman.cfg"
const CORE_PROPS := {
	"display_name": "Doorman",
	"description": "A sawed-off double-barrel. Two shells, a wide heavy blast up close, and a quick reload.",
	"damage": "*2.4",           # 25 -> 60 per pellet
	"magazine_size": 2,         # 6 -> 2
	"attack_cooldown": "*0.3",  # 0.95 -> about 0.29: both barrels back to back
}
const EXTRA_PROPS := {
	"spread": "*1.6",       # wider pellet cone
	"range": "*0.6",        # falls off sooner
	"reload_time": "*0.6",  # two shells go in fast
}
# The save's inventory can land well after player_ready, and load times vary a
# lot between machines, so the gift waits on the inventory, not on a fixed delay.
const POLL_SECONDS := 0.25
const SETTLE_SECONDS := 2.0           # inventory must exist this long, gun-free
const INVENTORY_WAIT_SECONDS := 20.0  # give up if it never shows up

var hood
var mod_id := "doorman"
var _granting := false
# Settings from the MODS window card (see _mod_settings).
var give_on_spawn := true
var start_shells := DEFAULT_SHELLS


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	# Registered every start, on every peer, before a save holding it loads.
	var props := CORE_PROPS.duplicate()
	props.merge(EXTRA_PROPS)
	var item = hood.items.derive(BASE_ID, GUN_ID, props, mod_id)
	if item == null:
		hood.log_info("Doorman: spread/range/reload not accepted, loading with damage, magazine and fire rate only", mod_id)
		item = hood.items.derive(BASE_ID, GUN_ID, CORE_PROPS.duplicate(), mod_id)
	if item == null:
		hood.ui.toast("Doorman failed to load (see mods_log.txt)", 3)
		hood.log_info("Doorman: derive from '%s' failed, no gun" % BASE_ID, mod_id)
		return
	hood.player_ready.connect(_on_player_ready)
	hood.log_info("Doorman ready", mod_id)
	hood.ui.toast("Doorman loaded", 1)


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
	# missing: wait until it exists and has held no Doorman for
	# SETTLE_SECONDS, checking again on every poll.
	var waited := 0.0
	var settled := 0.0
	while settled < SETTLE_SECONDS:
		if waited >= INVENTORY_WAIT_SECONDS:
			hood.log_info("Doorman: no inventory after %d s, no gift" % int(INVENTORY_WAIT_SECONDS), mod_id)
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
		hood.ui.toast("Doorman added to your bag", 1)


# Settings card in the MODS window. Only the host's settings matter in co-op,
# since only the host gives the gun.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var give := CheckBox.new()
	give.text = "Give a Doorman on spawn (host / single player)"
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
		hood.log_info("Doorman: could not save settings (error %d)" % err, mod_id)
