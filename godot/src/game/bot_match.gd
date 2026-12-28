class_name BotMatch
extends RefCounted
## Partita di prova contro il bot, come lo smoke della fase 1: tavolo privato 1 contro 1
## (`POST /api/lobbies`, `PATCH {vsBot, aiOpponent}`, `PUT seats/me/deck`, `POST launch`).
## Le rotte /lobbies vanno alla cell del socket principale con il suo Bearer; su 421
## CELL_MISDIRECTED si chiede un bearer per l'altra cell (`POST /api/cells/token`) e si riprova.
## Default: `Session.api` e `Session.socket`; nei test si passano api e socket finti.

const LOBBY_NAME := "Practice game"
const TEST_DECK_NAME := "Practice vs bot"

## Testo dell'ultimo errore di `start` o `playable_decks` (vuoto se tutto è andato bene).
static var last_error := ""
## true se `start` ha restituito una partita già aperta (409 ALREADY_IN_GAME) invece di una nuova.
static var resumed := false


## Crea il tavolo contro il bot con il deck `deck_id` e lo avvia. Restituisce il `matchId`,
## oppure "" (motivo in `last_error`). Se l'utente ha già una partita aperta, chiude il tavolo
## appena creato e restituisce quella (`resumed`).
static func start(deck_id: String, api: ApiClient = null, sock: Object = null) -> String:
	last_error = ""
	resumed = false
	if api == null:
		api = _session_get("api")
	if sock == null:
		sock = _session_get("socket")
	if api == null or sock == null or str(sock.get("cell_origin")) in ["", "<null>"] \
			or str(sock.get("cell_bearer")) in ["", "<null>"]:
		last_error = TranslationServer.translate("Not connected to Endstep yet: try again in a moment.")
		return ""
	var creds := {}
	var r := await _cell(api, sock, creds, HTTPClient.METHOD_POST, "/lobbies", {"name": LOBBY_NAME,
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed"}, "isPrivate": true})
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		last_error = _describe(TranslationServer.translate("Couldn't create the table"), r)
		return ""
	var lobby := str(r.data["id"])
	var base := "/lobbies/" + lobby.uri_encode()
	r = await _cell(api, sock, creds, HTTPClient.METHOD_PATCH, base, {"vsBot": true, "aiOpponent": true})
	if r.ok:
		r = await _cell(api, sock, creds, HTTPClient.METHOD_PUT, base + "/seats/me/deck", {"deckId": deck_id})
	if r.ok:
		r = await _cell(api, sock, creds, HTTPClient.METHOD_POST, base + "/launch", null)
	if r.ok and r.data is Dictionary and str(r.data.get("matchId", "")) != "":
		return str(r.data["matchId"])
	var old := ""
	if r.status == 409 and r.data is Dictionary and str(r.data.get("code", "")) == "ALREADY_IN_GAME":
		old = str(r.data.get("matchId", ""))
	# Il tavolo non avviato non deve restare aperto.
	await _cell(api, sock, creds, HTTPClient.METHOD_DELETE, base, null)
	if old != "":
		resumed = true
		return old
	last_error = _describe(TranslationServer.translate("Couldn't start the game"), r)
	return ""


## Deck con cui giocare: `GET /api/decks` → [{id, name, format}]. Un ospite senza deck riceve un
## deck di prova di 60 Forest (`POST /api/decks`), come lo smoke della fase 1.
static func playable_decks(api: ApiClient = null, guest: bool = false) -> Array:
	last_error = ""
	if api == null:
		api = _session_get("api")
	if api == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return []
	var r := await api.request(HTTPClient.METHOD_GET, "/api/decks")
	if not r.ok:
		last_error = _describe(TranslationServer.translate("Couldn't load your decks"), r)
		return []
	var out := parse_decks(r.data)
	if not out.is_empty() or not guest:
		return out
	r = await api.request(HTTPClient.METHOD_POST, "/api/decks", {"name": TEST_DECK_NAME,
		"format": "constructed", "cards": [{"name": "Forest", "quantity": 60}], "sideboard": []})
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		last_error = _describe(TranslationServer.translate("Couldn't create the practice deck"), r)
		return []
	return [{"id": str(r.data["id"]), "name": TEST_DECK_NAME, "format": "constructed"}]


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
			out.append({"id": str(d["id"]), "name": str(d.get("name", "")) if d.get("name") != null else "",
				"format": str(d.get("format", "")) if d.get("format") != null else ""})
	return out


## Gli ospiti si chiamano guest_… (/api/auth/me non ha un campo "ospite").
static func is_guest(user: Dictionary) -> bool:
	return str(user.get("username", "")).begins_with("guest_")


static func _session_get(prop: String) -> Variant:
	var tree := Engine.get_main_loop() as SceneTree
	var s: Node = tree.root.get_node_or_null("/root/Session") if tree != null else null
	return s.get(prop) if s != null else null


static func _cell(api: ApiClient, sock: Object, creds: Dictionary, method: int, path: String,
		body: Variant) -> ApiResult:
	var origin := str(sock.get("cell_origin"))
	var bearer := str(sock.get("cell_bearer"))
	if creds.has("origin"):
		origin = creds["origin"]
		bearer = creds["bearer"]
	var r := await api.request(method, origin.trim_suffix("/") + "/api" + path, body, bearer)
	if r.status != 421 or not (r.data is Dictionary) or str(r.data.get("code", "")) != "CELL_MISDIRECTED" \
			or creds.has("origin"):
		return r
	var cell := str(r.data.get("cell", ""))
	Log.info("BotMatch: 421 CELL_MISDIRECTED", {"path": path, "cell": cell})
	var t := await api.request(HTTPClient.METHOD_POST, "/api/cells/token", {"cell": cell})
	if not t.ok or not (t.data is Dictionary) or str(t.data.get("origin", "")) == "":
		return r
	creds["origin"] = str(t.data["origin"])
	creds["bearer"] = str(t.data.get("bearer", ""))
	return await api.request(method, str(creds["origin"]).trim_suffix("/") + "/api" + path, body,
		str(creds["bearer"]))


static func _describe(what: String, r: ApiResult) -> String:
	if r.error == "network":
		return what + TranslationServer.translate(": can't reach Endstep.")
	var code := ""
	if r.data is Dictionary:
		code = str(r.data.get("message", r.data.get("code", "")))
	return TranslationServer.translate("%s (error %d%s).") % [what, r.status, (": " + code) if code != "" else ""]
