class_name TableMemory
extends RefCounted
## Config ricordata per tipo di tavolo, come `localStorage["endstep:table-memory:<gioco>"]` del sito.
## Si salva in `Settings`, sezione `table_memory`. Facciata del nucleo Rust `TableMemoryCore`:
## resta GDScript per le costanti lette fuori dal modulo (per esempio `SPECIAL_GAMES`).

static var SECTION: String = TableMemoryCore.section()
## Tipo di `Formats.TABLE_KINDS` -> gioco del sito (chiave della memoria).
static var KIND_KEYS: Dictionary = TableMemoryCore.kind_keys()
## formatId dei giochi che hanno un formato proprio.
static var SPECIAL_GAMES: Dictionary = TableMemoryCore.special_games()
static var BUCKET_GAMES: Array = TableMemoryCore.bucket_games()
## Campi accettati alla lettura e il loro tipo.
static var TYPES: Dictionary = TableMemoryCore.types()
## Campi della config del tavolo che il sito ricorda.
static var REMEMBERED: Array = TableMemoryCore.remembered()


static func bucket_of(format: String) -> String:
	return TableMemoryCore.bucket_of(format)


static func game_key(bucket: String, format_id: String) -> String:
	return TableMemoryCore.game_key(bucket, format_id)


static func key_of(config: Dictionary) -> String:
	return TableMemoryCore.key_of(config)


static func from_config(config: Dictionary) -> Dictionary:
	return TableMemoryCore.from_config(config)


static func clean(raw: Variant) -> Dictionary:
	return TableMemoryCore.clean(raw)


static func config_for(kind: String, memory: Dictionary) -> Dictionary:
	return TableMemoryCore.config_for(kind, memory)


## Memoria del tipo `kind` letta da `settings` (`get_value`); {} se manca o senza settings.
static func read(settings: Object, kind: String) -> Dictionary:
	return TableMemoryCore.read(settings, kind)


## Ricorda la config del tavolo.
static func remember(settings: Object, config: Dictionary) -> void:
	TableMemoryCore.remember(settings, config)
