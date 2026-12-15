extends Node

## Street Mix: a volume trim for every audio bus, and muting in the background.
##
## Plain Godot AudioServer, no game assets. The game's buses are found by name
## at runtime (bus 0 is always Master; the rest are whatever the game made), so
## the settings card shows one slider per bus the game actually has.
##
## A trim is a percentage (0-150 %) turned into decibels (linear_to_db) and
## added on top of the volume the game set for that bus. For each trimmed bus
## the mod remembers the game's own volume (_base) and the value it wrote, as
## read back from the AudioServer (_applied). Ten times a second it reads each
## bus again: if the volume is no longer the one it wrote, the game changed it,
## so that becomes the game's volume and the trim goes on top of it again. Trims
## never stack, and the game's own volume sliders keep working.
## At 100 %, and when the mod is turned off or removed, the game's volume is put
## back exactly (unless the game has since set a new one, which is kept).
##
## "Mute when the game window is in the background" mutes the Master bus when
## the window loses focus (NOTIFICATION_APPLICATION_FOCUS_OUT) and unmutes it
## when it comes back (NOTIFICATION_APPLICATION_FOCUS_IN), but only if the mod
## was the one that muted it: a Master the game muted itself stays muted.
## Only this PC's sound changes (client mod).

const SETTINGS_PATH := "user://mod_settings/street_mix.cfg"
const TICK_SECONDS := 0.1          # 10 checks a second, not every frame
const SETTINGS_EVERY := 10         # re-check the settings file once a second
const MAX_PERCENT := 150
const STEP_PERCENT := 5
const SILENT_DB := -80.0           # the trim at 0 %: silent, but still a number
const MASTER := 0                  # Godot's Master bus is always bus 0

var hood
var mod_id := "street_mix"
var trims := {}                    # bus name -> percent; a bus not listed is at 100 %
var mute_in_background := false

var _running := false              # true for the instance the loader started
var _base := {}                    # bus name -> the game's own volume in dB
var _applied := {}                 # bus name -> the volume we wrote, as read back
var _applied_percent := {}         # bus name -> the trim that volume was for
var _focused := true
var _muted_master := false         # we muted Master (and so may unmute it)
var _timer: Timer
var _ticks := 0
var _settings_seen := ""           # the settings file's text when last read or written


func _mod_init(api, mod: Dictionary) -> void:
	hood = api
	mod_id = String(mod.get("id", mod_id))
	_running = true
	_load_settings()
	_timer = Timer.new()
	_timer.name = "MixTick"
	_timer.wait_time = TICK_SECONDS
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	sync()
	if hood != null:
		hood.log_info("Street Mix ready (%d bus(es))" % AudioServer.bus_count, mod_id)


func _exit_tree() -> void:
	if _running:
		restore_all()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_focused = false
		_update_mute()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_focused = true
		_update_mute()


## The trim for a percentage, in dB: 100 % is 0 dB, 50 % about -6 dB, 150 %
## about +3.5 dB, and 0 % is SILENT_DB.
static func offset_db(percent: int) -> float:
	if percent <= 0:
		return SILENT_DB
	return linear_to_db(percent / 100.0)


## The names of the game's audio buses, in bus order.
static func bus_names() -> Array:
	var names := []
	for i in AudioServer.bus_count:
		names.append(String(AudioServer.get_bus_name(i)))
	return names


func percent_for(bus: String) -> int:
	return clampi(int(trims.get(bus, 100)), 0, MAX_PERCENT)


## Brings every bus in line with its trim. Safe to call any time.
func sync() -> void:
	if not _running or not is_inside_tree():
		return
	var present := {}
	for i in AudioServer.bus_count:
		var bus := String(AudioServer.get_bus_name(i))
		present[bus] = true
		var now := AudioServer.get_bus_volume_db(i)
		var percent := percent_for(bus)
		if _applied.has(bus) and now != _applied[bus]:
			_base[bus] = now  # the game set a new volume: the trim goes on top of it
			_applied.erase(bus)
		if percent == 100:
			if _applied.has(bus):
				AudioServer.set_bus_volume_db(i, _base[bus])
			_forget(bus)
			continue
		if _applied.has(bus) and _applied_percent.get(bus) == percent:
			continue  # already right
		if not _base.has(bus):
			_base[bus] = now
		AudioServer.set_bus_volume_db(i, float(_base[bus]) + offset_db(percent))
		_applied[bus] = AudioServer.get_bus_volume_db(i)
		_applied_percent[bus] = percent
	for bus in _base.keys():
		if not present.has(bus):
			_forget(bus)  # the game removed or renamed it


func _forget(bus: String) -> void:
	_base.erase(bus)
	_applied.erase(bus)
	_applied_percent.erase(bus)


## Puts back the game's own volume on every bus we trimmed, and unmutes Master
## if we muted it. A volume the game changed since stays as the game set it.
func restore_all() -> void:
	for bus in _applied.keys():
		var i := AudioServer.get_bus_index(bus)
		if i >= 0 and AudioServer.get_bus_volume_db(i) == _applied[bus]:
			AudioServer.set_bus_volume_db(i, _base[bus])
	_base.clear()
	_applied.clear()
	_applied_percent.clear()
	_unmute()


func _update_mute() -> void:
	if not _running:
		return
	if mute_in_background and not _focused and is_inside_tree():
		if not AudioServer.is_bus_mute(MASTER):
			AudioServer.set_bus_mute(MASTER, true)
			_muted_master = true
	else:
		_unmute()


func _unmute() -> void:
	if _muted_master and AudioServer.is_bus_mute(MASTER):
		AudioServer.set_bus_mute(MASTER, false)
	_muted_master = false


func _tick() -> void:
	_ticks += 1
	if _ticks % SETTINGS_EVERY == 0:
		_reload_if_changed()
	sync()


## The card may belong to another instance of this script, so the running one
## also watches the settings file.
func _reload_if_changed() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	if FileAccess.get_file_as_string(SETTINGS_PATH) != _settings_seen:
		_load_settings()
		_update_mute()


# Settings card in the MODS window. Changes apply right away.
func _mod_settings(box, api) -> void:
	if hood == null:
		hood = api
	_load_settings()
	var mute := CheckBox.new()
	mute.text = "Mute when the game window is in the background"
	mute.button_pressed = mute_in_background
	box.add_child(mute)
	mute.toggled.connect(func(on: bool) -> void:
		mute_in_background = on
		_changed())
	var sliders := {}
	for bus in bus_names():
		sliders[bus] = _slider_row(box, bus)
	var reset := Button.new()
	reset.text = "Reset all to 100%"
	box.add_child(reset)
	reset.pressed.connect(func() -> void:
		trims.clear()
		for bus in sliders:
			var row: Array = sliders[bus]
			row[0].set_value_no_signal(100)
			row[1].text = "100%"
		_changed())


## One "<bus>  [slider]  100%" row. Returns [slider, value label].
func _slider_row(box, bus: String) -> Array:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = bus
	label.custom_minimum_size = Vector2(120, 0)
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = MAX_PERCENT
	slider.step = STEP_PERCENT
	slider.value = percent_for(bus)
	slider.custom_minimum_size = Vector2(200, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var shown := Label.new()
	shown.text = "%d%%" % percent_for(bus)
	shown.custom_minimum_size = Vector2(48, 0)
	row.add_child(label)
	row.add_child(slider)
	row.add_child(shown)
	box.add_child(row)
	slider.value_changed.connect(func(value: float) -> void:
		var percent := clampi(int(value), 0, MAX_PERCENT)
		if percent == 100:
			trims.erase(bus)
		else:
			trims[bus] = percent
		shown.text = "%d%%" % percent
		_changed())
	return [slider, shown]


func _changed() -> void:
	_save_settings()
	_update_mute()
	sync()


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return  # no file yet (or unreadable): keep the defaults
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
	mute_in_background = bool(cfg.get_value("mix", "mute_in_background", false))
	trims = {}
	var saved = cfg.get_value("mix", "trims", {})
	if saved is Dictionary:
		for bus in saved:
			var value = saved[bus]
			if (value is int or value is float) and int(value) != 100:
				trims[String(bus)] = clampi(int(value), 0, MAX_PERCENT)


func _save_settings() -> void:
	DirAccess.make_dir_recursive_absolute(SETTINGS_PATH.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("mix", "mute_in_background", mute_in_background)
	cfg.set_value("mix", "trims", trims)
	var err := cfg.save(SETTINGS_PATH)
	if err != OK:
		if hood != null:
			hood.log_info("Street Mix: could not save settings (error %d)" % err, mod_id)
		return
	_settings_seen = FileAccess.get_file_as_string(SETTINGS_PATH)
