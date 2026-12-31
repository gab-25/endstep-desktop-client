extends RefCounted
## Servizi finti per i test di Gioca, schede "Open a table" e "What's happening now" (Task 14).
## Nessuna rete: `Lobby` ha gli elenchi già letti, `TableService` registra le chiamate.

const FIX := "res://tests/fixtures/lobby/"
const ME := "00000000-0000-4000-8000-000000000028"


class FakeSession extends Node:
	signal signed_out()
	var api: ApiClient = null
	var socket: Node = null
	var user: Dictionary = {"id": ME, "username": "player_a"}


class FakeLobby extends Node:
	signal list_updated(list: String)
	signal figures_changed()
	var online := 0
	var matches_in_progress := 0
	var queue_info: Dictionary = {}
	var queue_entries: Array = []
	var tables: Array[TableInfo] = []
	var my_tables: Array[TableInfo] = []
	var live_matches: Array[MatchListing] = []
	var my_matches: Array[MatchListing] = []
	var active_drafts: Array = []
	var owners: Dictionary = {}
	func set_interest(lists: Array, owner: String = "screen") -> void:
		if lists.is_empty():
			owners.erase(owner)
		else:
			owners[owner] = lists.duplicate()


class FakeMatchmaking extends Node:
	signal status_changed(status: String)
	signal match_found(found: Dictionary)
	var status := "idle"
	var searching_since := 0.0
	var last_error := ""
	var cooldown_until := 0.0
	var busy_until := 0.0
	func join(_s: Array, _k: String, _l: String, _g: int, _ladder: bool = true) -> bool:
		return false
	func cancel() -> bool:
		return false


class FakeDecks extends Node:
	signal list_changed()
	var decks: Array[Deck] = []
	func list_age() -> float:
		return 0.0
	func load_list() -> bool:
		return true


## Impostazioni in memoria (`get_value`/`set_value` come `Settings`, senza default né file).
class FakeSettings extends Node:
	signal changed(section: String, key: String)
	var values: Dictionary = {}
	func get_value(section: String, key: String) -> Variant:
		return values.get(section + "/" + key)
	func set_value(section: String, key: String, v: Variant) -> void:
		values[section + "/" + key] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		changed.emit(section, key)


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	func texture(_n: String, _s: String = "normal") -> Texture2D:
		return null


class FakeShell extends Node:
	var tables: Array = [] # [table_id, service]
	var games: Array = []
	var spectates: Array = []
	var toasts: Array = []
	var game := false # una partita aperta nella Shell
	func game_open() -> bool:
		return game
	func open_table(id: String, service: Node = null) -> void:
		tables.append([id, service])
	func open_game(id: String) -> void:
		games.append(id)
	func open_spectate(id: String) -> void:
		spectates.append(id)
	func show_toast(text: String, label: String = "", _action: Callable = Callable(), _secs: float = 5.0) -> void:
		toasts.append([text, label])


## `TableService` finto: le chiamate rispondono dopo un frame (come una richiesta vera) con
## l'esito di `result` (true) o l'errore `error`.
class FakeTableService extends Node:
	var calls: Array = []
	var table: TableInfo = null
	var last_error := ""
	var ok := true
	var error := ""
	var reply: Dictionary = {}

	## Config passate a `create`, una per chiamata.
	var configs: Array = []

	func create(kind: String, name: String, _is_private: bool = true, config: Dictionary = {}) -> bool:
		calls.append(["create", kind, name])
		configs.append(config)
		return await _answer()

	func join(id: String) -> bool:
		calls.append(["join", id])
		return await _answer()

	func join_by_code(code: String) -> bool:
		calls.append(["join_by_code", code])
		return await _answer()

	func _answer() -> bool:
		await (Engine.get_main_loop() as SceneTree).process_frame
		if not ok:
			last_error = error
			return false
		table = TableInfo.from_dict(reply)
		return true


static func fixture(name: String) -> Variant:
	return JsonUtil.parse(FileAccess.get_file_as_string(FIX + name))


static func tables_of(src: Array) -> Array[TableInfo]:
	var out: Array[TableInfo] = []
	for d in src:
		out.append(TableInfo.from_dict(d))
	return out


static func matches_of(src: Array) -> Array[MatchListing]:
	var out: Array[MatchListing] = []
	for d in src:
		out.append(MatchListing.from_dict(d))
	return out
