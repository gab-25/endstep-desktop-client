class_name BotMatch
extends RefCounted
## Partita di prova contro il bot, come lo smoke della fase 1: tavolo privato 1 contro 1
## (`POST /api/lobbies`, `PATCH {vsBot, aiOpponent}`, `PUT seats/me/deck`, `POST launch`).
## Le rotte /lobbies passano da `CellApi` (cell del socket principale, ripetizione su 421).
## Default: `Session.cell_api` (rotte condivise); nei test si passano api e socket finti, oppure
## un `CellApi` già pronto.

const LOBBY_NAME := "Practice game"
const TEST_DECK_NAME := "Practice vs bot"

## Testo dell'ultimo errore di `start` o `playable_decks` (vuoto se tutto è andato bene).
static var last_error := ""
## true se `start` ha restituito una partita già aperta (409 ALREADY_IN_GAME) invece di una nuova.
static var resumed := false
## true se l'ultima `playable_decks` ha appena creato il deck di prova dell'ospite.
static var created_practice := false


## Bucket dei deck senza regole da constructed: vanno al tavolo Freeplay ("Any cards, no deck rules").
const FREEPLAY_BUCKETS := ["freeplay", "draft", "sealed"]


## Crea il tavolo contro il bot con il deck `deck` ({id, format, formatId, commanders} di
## `playable_decks`) e lo avvia. Restituisce il `matchId`, oppure "" (motivo in `last_error`).
## Se l'utente ha già una partita aperta, chiude il tavolo appena creato e restituisce quella
## (`resumed`).
static func start(deck: Dictionary, api: ApiClient = null, sock: Object = null,
		cell: CellApi = null) -> String:
	last_error = ""
	var deck_id := str(deck.get("id", ""))
	resumed = false
	if cell == null:
		if api == null and sock == null:
			cell = _session_get("cell_api")
		if cell == null:
			cell = CellApi.new(api if api != null else _session_get("api"),
				sock if sock != null else _session_get("socket"))
	if not cell.is_ready():
		last_error = TranslationServer.translate("Not connected to Endstep yet: try again in a moment.")
		return ""
	var r := await cell.request(HTTPClient.METHOD_POST, "/lobbies", {"name": LOBBY_NAME,
		"config": lobby_config(deck), "isPrivate": true})
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't create the table"), r)
		return ""
	var lobby := str(r.data["id"])
	var base := "/lobbies/" + lobby.uri_encode()
	r = await cell.request(HTTPClient.METHOD_PATCH, base, {"vsBot": true, "aiOpponent": true})
	if r.ok:
		r = await cell.request(HTTPClient.METHOD_PUT, base + "/seats/me/deck", {"deckId": deck_id})
	if r.ok:
		r = await cell.request(HTTPClient.METHOD_POST, base + "/launch", null)
	if r.ok and r.data is Dictionary and str(r.data.get("matchId", "")) != "":
		return str(r.data["matchId"])
	var old := ""
	if r.status == 409 and r.data is Dictionary and str(r.data.get("code", "")) == "ALREADY_IN_GAME":
		old = str(r.data.get("matchId", ""))
	# Il tavolo non avviato non deve restare aperto.
	await cell.request(HTTPClient.METHOD_DELETE, base, null)
	if old != "":
		resumed = true
		return old
	last_error = ApiErrors.describe(TranslationServer.translate("Couldn't start the game"), r)
	return ""


## Config del tavolo per il deck scelto, come il tavolo "vs Bot" del sito: `podSize` 2 (contro il
## bot non ci sono pod FFA né botSeats), constructed sempre `casual` (accetta ogni deck constructed,
## anche Pauper o Standard: verificato dal vivo), Commander col suo bucket (un deck con comandante
## su un tavolo constructed riceve 400 "Your deck has a commander, but this table does not use a
## command zone…"), deck limited o freeplay al tavolo Freeplay. Le config sono quelle di
## `Formats.table_config` (il bot si aggiunge dopo con `PATCH {vsBot, aiOpponent}`).
static func lobby_config(deck: Dictionary) -> Dictionary:
	var bucket := _text(deck.get("format")).to_lower()
	var fid := _text(deck.get("formatId"))
	if bucket in FREEPLAY_BUCKETS:
		return Formats.table_config("freeplay")
	if bucket == "commander" or int(deck.get("commanders", 0)) > 0:
		return Formats.table_config("commander", fid)
	return Formats.table_config("constructed")


## Deck con cui giocare: `GET /api/decks` → [{id, name, format, formatId, commanders}]
## (`commanders` = quanti comandanti ha il deck). Un ospite senza deck riceve un
## deck di prova di 60 Forest (`POST /api/decks`), come lo smoke della fase 1.
static func playable_decks(api: ApiClient = null, guest: bool = false) -> Array:
	last_error = ""
	created_practice = false
	if api == null:
		api = _session_get("api")
	if api == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return []
	var r := await api.request(HTTPClient.METHOD_GET, "/api/decks")
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't load your decks"), r)
		return []
	var out := parse_decks(r.data)
	if not out.is_empty() or not guest:
		return out
	r = await api.request(HTTPClient.METHOD_POST, "/api/decks", {"name": TEST_DECK_NAME,
		"format": "constructed", "cards": [{"name": "Forest", "quantity": 60}], "sideboard": []})
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't create the practice deck"), r)
		return []
	created_practice = true
	return [{"id": str(r.data["id"]), "name": TEST_DECK_NAME, "format": "constructed",
		"formatId": "casual", "commanders": 0}]


## Elenco dei deck da una risposta di GET /api/decks (array, oppure oggetto con `decks`/`data`/
## `items`). Le voci senza id si scartano.
static func parse_decks(data: Variant) -> Array:
	var list: Variant = data
	if data is Dictionary:
		for k in ["decks", "data", "items"]:
			if data.get(k) is Array:
				list = data[k]
				break
	var out := []
	if not (list is Array):
		return out
	for d in list:
		if d is Dictionary and str(d.get("id", "")) not in ["", "<null>"]:
			var cmd: Variant = d.get("commanders")
			out.append({"id": str(d["id"]), "name": _text(d.get("name")), "format": _text(d.get("format")),
				"formatId": _text(d.get("formatId")), "commanders": cmd.size() if cmd is Array else 0})
	return out


static func _text(v: Variant) -> String:
	return "" if v == null else str(v)


## Gli ospiti si chiamano guest_… (/api/auth/me non ha un campo "ospite").
static func is_guest(user: Dictionary) -> bool:
	return str(user.get("username", "")).begins_with("guest_")


static func _session_get(prop: String) -> Variant:
	var tree := Engine.get_main_loop() as SceneTree
	var s: Node = tree.root.get_node_or_null("/root/Session") if tree != null else null
	return s.get(prop) if s != null else null
