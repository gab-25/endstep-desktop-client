class_name FormatChoices
extends RefCounted
## Formati che si possono dare a un deck ("Set format…" dell'elenco e dell'editor), come `Ee` di
## `deckFormats` del sito. Facciata del nucleo Rust `FormatChoicesCore`: resta GDScript per i
## default `server = []`. Il catalogo arriva da chi la usa (`Decks.format_catalog`).

static var DESCRIPTIONS: Dictionary = FormatChoicesCore.descriptions()
static var OTHER_IDS: Array = FormatChoicesCore.other_ids()
static var TABLE_IDS: Array = FormatChoicesCore.table_ids()
static var COMMANDER_PROFILES: Array = FormatChoicesCore.commander_profiles()
const GROUP_CONSTRUCTED := "Constructed"
const GROUP_COMMANDER := "Commander and variants"
const GROUP_OTHER := "Other games"
static var FIXED: Dictionary = FormatChoicesCore.fixed()
const RECENT_MAX := 3


## Voci `{label, bucket, format_id, group, desc}` nell'ordine del sito.
static func choices(server: Array) -> Array:
	return FormatChoicesCore.choices(server)


static func is_commander(entry: Dictionary) -> bool:
	return FormatChoicesCore.is_commander(entry)


## Voce con l'etichetta `label`, {} se non c'è.
static func find(list: Array, label: String) -> Dictionary:
	return FormatChoicesCore.find(list, label)


## Etichetta del formato di un deck: "" senza formatId; altrimenti il nome del sito o del catalogo.
static func deck_label(bucket: String, format_id: String, server: Array = []) -> String:
	return FormatChoicesCore.deck_label(bucket, format_id, server)


static func is_static(format_id: String) -> bool:
	return FormatChoicesCore.is_static(format_id)


static func catalog_entry(server: Array, format_id: String) -> Dictionary:
	return FormatChoicesCore.catalog_entry(server, format_id)


static func has_companion(server: Array, format_id: String) -> bool:
	return FormatChoicesCore.has_companion(server, format_id)


## Formati degli ultimi deck modificati, al massimo `RECENT_MAX` e senza doppioni.
static func recent(decks: Array, server: Array = []) -> Array:
	return FormatChoicesCore.recent(decks, server)


## Voci che contengono `q` nell'etichetta o nella descrizione (minuscole).
static func filter(list: Array, q: String) -> Array:
	return FormatChoicesCore.filter(list, q)
