extends Node
## Impostazioni locali (autoload `Settings`), salvate in un ConfigFile. Nessuna interfaccia qui.
## `path` si può cambiare prima di `load_file()` (i test non toccano il file vero).

signal changed(section: String, key: String)

const DEFAULTS := {
	"sound": {"enabled": true, "master": 50, "ui": 40, "game": 60, "music": 15},
	"visuals": {"animation_speed": 1.0, "effects": "full"},
	"gameplay": {"confirm_empty_attack": false},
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
		_cfg.load(path)


func get_value(section: String, key: String) -> Variant:
	var def: Variant = DEFAULTS.get(section, {}).get(key)
	var v: Variant = _cfg.get_value(section, key, def)
	# Un valore di tipo sbagliato (file modificato a mano) torna al default.
	if def != null and typeof(v) != typeof(def) and not (typeof(def) == TYPE_FLOAT and typeof(v) == TYPE_INT):
		return def
	return v


func set_value(section: String, key: String, value: Variant) -> void:
	if get_value(section, key) == value and _cfg.has_section_key(section, key):
		return
	_cfg.set_value(section, key, value)
	_cfg.save(path)
	changed.emit(section, key)
