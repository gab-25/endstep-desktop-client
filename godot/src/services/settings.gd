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
	# Gioca, "Find a match" (U18): formati spuntati (id di `formatOptions`), deck per formato
	# (id formato -> id deck), Length, Stakes e "Opponents within" (0 = "Any").
	# `terms`: termini propri per formato (id -> {stakes, length}), "Length and stakes for this format".
	"play": {"formats": [], "decks": {}, "length": "any", "stakes": "either", "rating_range": 0,
		"terms": {}},
	# Elenco dei deck (`endstep:decks:view` e `deck-library:collapsed-folders` del sito): "In
	# folders" o "One list", ordinamento, griglia o elenco, cartelle chiuse (id).
	"decks": {"by_folder": true, "sort": "edited", "view": "grid", "collapsed": []},
	# Editor dei deck (`deck:view-preference` e `endstep:deck:cardWidth` del sito): "Layout",
	# "Group by" e "Card size" (larghezza in px).
	"deck_editor": {"layout": "stacks", "group": "cost", "card_width": 128},
	# Fase 4, cube: scheda dell'elenco lasciata ("deck" o "cube"), preferenze dell'elenco dei cube e
	# dell'editor dei cube (`cube:view-preference` del sito: pile per colore).
	"deck_list": {"kind": "deck"},
	"cubes": {"by_folder": true, "sort": "edited", "view": "grid", "collapsed": []},
	"cube_editor": {"layout": "stacks", "group": "color", "card_width": 128},
}
const DECKS_SORTS := ["edited", "name", "format", "manual"]
const DECKS_VIEWS := ["grid", "list"]
const EDITOR_LAYOUTS := ["stacks", "gallery", "list"]
const EDITOR_GROUPS := ["cost", "type", "color", "rarity", "none"]
const EDITOR_CARD_MIN := 90
const EDITOR_CARD_MAX := 200
## Valori di U18 per la sezione `play`.
const PLAY_LENGTHS := ["any", "quick", "standard", "long"]
const PLAY_STAKES := ["ranked", "casual", "either"]
const PLAY_GAP_MIN := 25
const PLAY_GAP_MAX := 1000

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
		["play", "length"]:
			if not v in PLAY_LENGTHS:
				return def
		["play", "stakes"]:
			if not v in PLAY_STAKES:
				return def
		["play", "rating_range"]:
			if v != 0 and (v < PLAY_GAP_MIN or v > PLAY_GAP_MAX):
				return def
		["play", "formats"]:
			return (v as Array).filter(func(x: Variant) -> bool: return x is String)
		["play", "terms"]:
			var terms := {}
			for k in v:
				var t: Variant = v[k]
				if k is String and t is Dictionary and t.get("stakes") in PLAY_STAKES \
						and t.get("length") in PLAY_LENGTHS:
					terms[k] = {"stakes": t["stakes"], "length": t["length"]}
			return terms
		["decks", "sort"], ["cubes", "sort"]:
			if not v in DECKS_SORTS:
				return def
		["decks", "view"], ["cubes", "view"]:
			if not v in DECKS_VIEWS:
				return def
		["deck_editor", "layout"], ["cube_editor", "layout"]:
			if not v in EDITOR_LAYOUTS:
				return def
		["deck_editor", "group"], ["cube_editor", "group"]:
			if not v in EDITOR_GROUPS:
				return def
		["deck_editor", "card_width"], ["cube_editor", "card_width"]:
			if v < EDITOR_CARD_MIN or v > EDITOR_CARD_MAX:
				return def
		["deck_list", "kind"]:
			if not v in ["deck", "cube"]:
				return def
		["decks", "collapsed"], ["cubes", "collapsed"]:
			return (v as Array).filter(func(x: Variant) -> bool: return x is String)
		["play", "decks"]:
			var out := {}
			for k in v:
				if k is String and v[k] is String:
					out[k] = v[k]
			return out
	if v is Array or v is Dictionary:
		return v.duplicate(true) # mai il default costante né il valore interno del file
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
	if value is Array or value is Dictionary:
		value = value.duplicate(true)
	if get_value(section, key) == value and _cfg.has_section_key(section, key):
		return
	_cfg.set_value(section, key, value)
	var err := _cfg.save(path)
	if err != OK:
		Log.error("Settings: salvataggio fallito", {"error": err})
	changed.emit(section, key)
