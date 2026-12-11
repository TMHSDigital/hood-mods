extends Node

## TM Street Sweeper: a stronger copy of the game's shotgun.
## Base shotgun (resources/items/shotgun.tres, game 0.14.38): damage 25 per
## pellet, 7 pellets, magazine 6, attack_cooldown 0.95, ammo shotgun_shell.

const GUN_ID := &"tm_street_sweeper"
const BASE_ID := &"shotgun"
const START_SHELLS := 24

var hood
var mod_id := "tm_street_sweeper"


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
	# Let the save's inventory land first, then give one only if none is owned.
	await get_tree().create_timer(2.0).timeout
	if not is_inside_tree() or not is_instance_valid(player):
		return
	var bag = player.get("inventory")
	if bag != null and bag.count_of(GUN_ID) > 0:
		return
	# Host only (does nothing on a co-op client): gun + shells, put in hand.
	if hood.weapons.give_and_equip(GUN_ID, START_SHELLS):
		hood.ui.toast("Street Sweeper added to your bag", 1)
