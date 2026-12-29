extends Node
## Impostazioni locali (autoload `Settings`), salvate in un ConfigFile. Nessuna interfaccia qui.
## `path` si può cambiare prima di `load_file()` (i test non toccano il file vero).

signal changed(section: String, key: String)

const DEFAULTS := {
	"sound": {"enabled": true, "master": 50, "ui": 40, "game": 60, "music": 15},
	"visuals": {"animation_speed": 1.0, "effects": "full"},
	"gameplay": {
		"confirm_empty_attack": false,
		# Stop di fase inviati con SET_PHASE_STOPS all'inizio di ogni gara (valori del sito).
		"stops_my_turn": ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"],
		"stops_opp_turn": ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"],
		# HOLD (tieni la priorità), come `wr-hold-priority` del sito.
		"hold_priority": false,
	},
	"keys": {
		"pass": "Space", "pass_until_combat": "C", "pass_until_end_turn": "E",
		"pass_until_my_turn": "T", "pass_until_before_my_turn": "B", "pass_until_action": "R",
		"undo": "Ctrl+Z", "yield_to_stack": "F3", "yield_turn": "F4", "yield_always": "F6",
	},
}

var path: String = "user://settings.cfg"
var _cfg := ConfigFile.new()


func _ready() -> void:
	load_file()


func load_file() -> void:
	_cfg = ConfigFile.new()
	if FileAccess.file_exists(path):
		var err := _cfg.load(path)
		if err != OK:
			Log.warn("Settings: file illeggibile, uso i default", {"error": err})
			_cfg = ConfigFile.new()


func get_value(section: String, key: String) -> Variant:
	var def: Variant = DEFAULTS.get(section, {}).get(key)
	var v: Variant = _cfg.get_value(section, key, def)
	if def == null:
		return v
	v = _coerce(v, def)
	if v == null:
		return def
	match [section, key]:
		["sound", "master"], ["sound", "ui"], ["sound", "game"], ["sound", "music"]:
			if v < 0 or v > 100:
				return def
		["visuals", "animation_speed"]:
			if v < 0.5 or v > 2.0:
				return def
		["visuals", "effects"]:
			if not v in ["full", "subtle", "off"]:
				return def
	return v


## Converte `v` al tipo di `def`; null se non ha senso.
func _coerce(v: Variant, def: Variant) -> Variant:
	if typeof(v) == typeof(def):
		return v
	match typeof(def):
		TYPE_INT:
			if typeof(v) == TYPE_FLOAT and v == floorf(v):
				return int(v)
		TYPE_FLOAT:
			if typeof(v) == TYPE_INT:
				return float(v)
		TYPE_STRING:
			if typeof(v) == TYPE_STRING_NAME:
				return String(v)
	return null


func set_value(section: String, key: String, value: Variant) -> void:
	var def: Variant = DEFAULTS.get(section, {}).get(key)
	if def != null:
		var c: Variant = _coerce(value, def)
		if c == null:
			Log.warn("Settings: valore rifiutato", {"section": section, "key": key})
			return
		value = c
	if get_value(section, key) == value and _cfg.has_section_key(section, key):
		return
	_cfg.set_value(section, key, value)
	var err := _cfg.save(path)
	if err != OK:
		Log.error("Settings: salvataggio fallito", {"error": err})
	changed.emit(section, key)
