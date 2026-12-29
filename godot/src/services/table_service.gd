class_name TableService
extends Node
## Operazioni su un tavolo (lobby) aperto, e la sua chat (mappa API, U13–U16 e U20). Un'istanza
## per tavolo; `session` si inietta nei test, altrimenti è l'autoload `Session`.
##
## Rotte: tutte le `/lobbies…` passano da `Session.cell_api` (cell del socket, ripetizione su 421).
## La risposta di create e join porta `cellSocket {cell, host, ticket}`: la cell si lega a
## `lobby:<id>`. Nota: il sito (`fe` di client-*.js) con quel `cellSocket` sposta il socket
## principale su quella cell se diversa dalla sua; qui si lega solo la rotta REST.
##
## Scritture una volta sola, mai ripetute in automatico (unica eccezione la ripetizione di
## `CellApi` dopo 421). Un errore va in `last_error`; l'utente può riprovare.
##
## Il tavolo che sparisce (Review Focus 5) chiude sempre con `closed(reason)`, mai un'attesa:
## - `LOBBY_CLOSED` / `LOBBY_KICKED` (filtrati per `lobbyId`, come `Ce` del sito) con i testi del
##   sito, per motivo;
## - un 404 su qualunque chiamata del tavolo: prima della partita "Lobby not found" (testo del
##   server); dopo l'avvio, o su `DELETE`, è "già chiuso" e `reason` resta vuota (U15: dopo la
##   fine `GET` e `DELETE` rispondono 404, senza `LOBBY_CLOSED`);
## - alla riconnessione del socket (il client non riprende la sessione WS, quindi ogni
##   riconnessione vale come un gap ≥ 30 s del sito) e ogni 5 minuti (polling di riserva del sito)
##   si rilegge `GET /lobbies/{id}`.
## `launch` rifiutato (400): si resta nel tavolo con `last_error` e l'elenco `last_issues`.
##
## Avvio: `match_started(match_id)` una volta sola per partita, da `launch` (201 o 409
## `ALREADY_IN_GAME`), da `MATCH_STATUS {status:"active"}` (vale per chi non è host; il payload
## non ha `lobbyId` e il sito non lo filtra) o da un tavolo letto con `status:"playing"`.
##
## Il codice d'invito non va mai nei log: nessun messaggio qui lo contiene, `Redact` toglie
## `invite_code` e i path `by-code/<codice>`.

signal table_changed(table: TableInfo)
signal closed(reason: String)
signal match_started(match_id: String)
## `launch` ha risposto 202: si aspettano gli altri (`waiting_for`).
signal launch_waiting(waiting_for: Array)
signal chat_changed()
signal chat_refused(reason: String)
signal typing_changed()

const INVITE_BASE := "https://endstep.cc/join/"
const CODE_RE := "^[A-Z0-9]{4,16}$"
const CHAT_MAX_CHARS := 500
const CHAT_KEEP := 200
const TYPING_TTL := 4.0
const POLL_SECS := 300.0

## Iniettabili (test). Senza `session` si usa l'autoload `Session`.
var session: Node = null
## Orologio in secondi (scadenza di "sta scrivendo").
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()

var table: TableInfo = null
var last_error: String = ""
## Problemi del deck dall'ultimo `launch` rifiutato ("Lightning Bolt is banned", …).
var last_issues: Array[String] = []
## Titolo dell'elenco dei problemi, come il sito ("Your deck illegal:", "{nome}'s deck illegal:").
var issues_title: String = ""
## true se `launch` ha restituito una partita già aperta (409 `ALREADY_IN_GAME`).
var resumed: bool = false
## Da un `launch` con 202: `[{userId, username}]` di chi non è ancora pronto.
var waiting_for: Array = []
## Messaggi della chat, dal più vecchio: `{message_id, client_message_id, user_id, username,
## message, ts (ms), sender_role, reply_to (Dictionary), mine, pending}`.
var chat_log: Array[Dictionary] = []
var is_closed: bool = false

var _socket: EndstepSocket = null
var _lost := false
var _started_match := ""
var _refreshing := false
## `launch` o `leave` in volo: un secondo clic non manda nulla.
var _busy := false
var _typing := {} # user_id -> {username, at}
var _poll: Timer

static var _code_re := _compile(CODE_RE)


func _ready() -> void:
	_poll = Timer.new()
	_poll.wait_time = POLL_SECS
	_poll.timeout.connect(_on_poll)
	add_child(_poll)
	# Create e join possono finire prima di entrare nell'albero (Gioca crea il servizio e lo passa
	# alla Shell solo a tavolo aperto): il polling di riserva parte qui.
	if table != null and not is_closed and _started_match == "":
		_poll.start()


## A ogni ingresso nell'albero (anche dopo una rimozione, per esempio quando la Shell sposta il
## servizio sotto la schermata del tavolo) il socket si ricollega; `_exit_tree` lo scollega.
func _enter_tree() -> void:
	if not is_closed:
		_attach()


func _exit_tree() -> void:
	_bind_socket(null)


# --- creare ed entrare ---

## Nome predefinito del sito: "{utente}'s {gioco} table" ("pod" per draft e sealed), "vs Bot"
## → "{utente}'s practice table".
static func default_name(kind: String, username: String) -> String:
	if kind == "vs_bot":
		return "%s's practice table" % (username if username != "" else "Solo")
	var labels := {"constructed": "Constructed", "commander": "Commander", "draft": "Draft",
		"sealed": "Sealed", "momir": "Momir Basic", "forgetful_fish": "Forgetful Fish",
		"freeplay": "Freeplay"}
	return "%s's %s %s" % [username if username != "" else "Open", labels.get(kind, kind),
		"pod" if kind in ["draft", "sealed"] else "table"]


## `POST /lobbies {name, config, isPrivate:true}` con `config` (per esempio quella ricordata,
## `TableMemory.config_for`) o, se vuota, `Formats.table_config(kind)`. Come il sito il
## tavolo nasce sempre privato; con `is_private` false segue `PATCH {visibility:"public"}`
## (INFERITO dal bundle: `visibility` friends/public non provata dal vivo). Nome vuoto: quello
## predefinito del sito.
func create(kind: String, name: String, is_private: bool = true, config: Dictionary = {}) -> bool:
	var cfg := config.duplicate(true) if not config.is_empty() and Formats.TABLE_KINDS.has(kind) \
		else Formats.table_config(kind)
	if cfg.is_empty() or not _usable() or table != null:
		return false
	if name.strip_edges() == "":
		name = default_name(kind, str(_user().get("username", "")))
	last_error = ""
	var r := await _cells().request(HTTPClient.METHOD_POST, "/lobbies",
		{"name": name.strip_edges(), "config": cfg, "isPrivate": true})
	if is_closed:
		return false
	if not _is_table(r):
		last_error = ApiErrors.describe(tr("Failed to open table"), r)
		return false
	_enter(r.data)
	if not is_private:
		await update({"visibility": "public"})
	return true


## Apre un tavolo esistente con `GET /lobbies/{id}` (per esempio dopo `queue_matched`, la cui
## cell va legata prima con `Session.cell_api.bind`).
func open(id: String) -> bool:
	if id == "" or not _usable() or table != null:
		return false
	last_error = ""
	var r := await _cells().request(HTTPClient.METHOD_GET, "/lobbies/" + id.uri_encode())
	if is_closed:
		return false
	if not _is_table(r):
		last_error = _server_text(r, tr("Lobby not found")) if r.status == 404 \
			else ApiErrors.describe(tr("Couldn't load the table"), r)
		return false
	_enter(r.data)
	return true


## Entra in un tavolo pubblico: `POST /lobbies/{id}/join` (U16, solo dal bundle).
func join(id: String) -> bool:
	if id == "" or not _usable() or table != null:
		return false
	last_error = ""
	var r := await _cells().request(HTTPClient.METHOD_POST, "/lobbies/%s/join" % id.uri_encode())
	if is_closed:
		return false
	if not _is_table(r):
		last_error = _join_error(r, tr("Lobby not found"))
		return false
	_enter(r.data)
	return true


## Entra con un codice d'invito o un link `…/join/<codice>` (U13): `POST
## /lobbies/by-code/<codice>/join`, chiave di instradamento `lobby:by-code` come il sito.
func join_by_code(code: String) -> bool:
	var c := normalize_code(code)
	if c == "" or not _usable() or table != null:
		return false
	last_error = ""
	var r := await _cells().request(HTTPClient.METHOD_POST, "/lobbies/by-code/%s/join" % c, null,
		"lobby:by-code")
	if is_closed:
		return false
	if not _is_table(r):
		last_error = _join_error(r, tr("Lobby not found with that invite code"))
		return false
	_enter(r.data)
	return true


## Codice d'invito da un codice o da un link (estrae `join/<codice>`, maiuscolo); "" se non valido.
static func normalize_code(text: String) -> String:
	var t := text.strip_edges()
	var i := t.find("join/")
	if i >= 0:
		t = t.substr(i + 5)
		for sep in ["/", "?", "#"]:
			var j := t.find(sep)
			if j >= 0:
				t = t.substr(0, j)
	t = t.to_upper()
	return t if _code_re.search(t) != null else ""


## Link d'invito del tavolo (U13); "" senza codice, per `vsBot` e per `blindPairing`.
func invite_link() -> String:
	if table == null or table.invite_code == "" or table.config.get("vsBot") == true \
			or table.raw.get("blindPairing") == true:
		return ""
	return INVITE_BASE + table.invite_code


## Rilegge il tavolo (`GET /lobbies/{id}`). true se letto. Un 404 chiude il tavolo.
func refresh() -> bool:
	if table == null or is_closed or _refreshing:
		return false
	_refreshing = true
	var r := await _cells().request(HTTPClient.METHOD_GET, _base())
	_refreshing = false
	if is_closed:
		return false
	if _is_table(r):
		_apply(r.data)
		return true
	if r.status == 404:
		_gone(r)
	else:
		Log.warn("TableService: tavolo non riletto", {"status": r.status, "error": r.error})
	return false


# --- configurare ---

## `PATCH /lobbies/{id}` con i campi di U14 (`name`, `visibility`, `gamesPerMatch`, `podSize`,
## `timeBankSeconds`, `allowSpectators`, `rollbackEnabled`, `format`, `formatId`, `botSeats`, …).
## La risposta è il tavolo completo.
func update(changes: Dictionary) -> bool:
	if changes.is_empty():
		return false
	return await _write(HTTPClient.METHOD_PATCH, _base(), changes, _update_error(changes))


## Deck del proprio posto: `PUT /lobbies/{id}/seats/me/deck {deckId}`. Il server risponde 200
## anche con un deck incompatibile: il controllo arriva al `launch`.
func set_deck(deck_id: String) -> bool:
	if deck_id == "":
		return false
	return await _write(HTTPClient.METHOD_PUT, _base() + "/seats/me/deck", {"deckId": deck_id},
		tr("Couldn't set the deck."))


## Aggiunge un bot come il sito: 1 contro 1 `PATCH {vsBot:true, aiOpponent:true}`; nei pod e nei
## draft un posto in `botSeats` (`{id:"bot-<uuid>", deckId:""}` nei pod FFA, `{id}` nei draft).
func add_bot() -> bool:
	if table == null:
		return false
	if not _uses_bot_seats():
		return await _write(HTTPClient.METHOD_PATCH, _base(), {"vsBot": true, "aiOpponent": true},
			tr("Failed to add the bot"))
	var seats := _bot_seats_body()
	var bot := {"id": "bot-" + Messages.uuid_v4()}
	if _is_ffa_pod():
		bot["deckId"] = ""
	seats.append(bot)
	return await _write(HTTPClient.METHOD_PATCH, _base(), {"botSeats": seats},
		tr("Failed to update bot seats"))


## Toglie il bot del posto `seat` (`SeatInfo.index`): `PATCH {vsBot:false}` per il bot dell'1
## contro 1, altrimenti `botSeats` senza quel bot. false senza richiesta se il posto non è un bot.
func remove_bot(seat: int) -> bool:
	if table == null:
		return false
	if table.config.get("vsBot") == true:
		return await _write(HTTPClient.METHOD_PATCH, _base(), {"vsBot": false},
			tr("Failed to remove the bot"))
	var target := ""
	for s in table.seats:
		if s.is_bot and s.index == seat:
			target = s.user_id
	if target == "":
		return false
	var seats := _bot_seats_body().filter(func(b): return b["id"] != target)
	return await _write(HTTPClient.METHOD_PATCH, _base(), {"botSeats": seats},
		tr("Failed to update bot seats"))


## L'host toglie un giocatore: `DELETE /lobbies/{id}/seats/<userId>` ("Remove from table").
func remove_player(user_id: String) -> bool:
	if user_id == "":
		return false
	return await _write(HTTPClient.METHOD_DELETE, _base() + "/seats/" + user_id.uri_encode(), null,
		tr("Failed to remove that player"))


# --- uscire e avviare ---

## L'host chiude il tavolo (`DELETE /lobbies/{id}`), gli altri lasciano il posto (`DELETE
## seats/me`). Riuscito, o 404 (tavolo già chiuso): `closed` con reason vuota, o con l'avviso del
## matchmaking per i tavoli abbinati dalla coda. Errore: si resta con `last_error`.
func leave() -> void:
	if table == null or is_closed or _busy:
		return
	var host := table.is_host(_me())
	last_error = ""
	var path := _base() if host else _base() + "/seats/me"
	_busy = true
	var r := await _cells().request(HTTPClient.METHOD_DELETE, path)
	_busy = false
	if is_closed:
		return
	if r.ok or r.status == 404:
		_finish(_matched_notice("closed" if host else "left", r.data))
		return
	last_error = ApiErrors.describe(tr("Failed to close the table") if host
		else tr("Failed to leave the table"), r)


## "Begin": `POST /lobbies/{id}/launch`, una volta sola. Restituisce il `matchId`:
## - 201 `{matchId}`: la partita (anche `match_started`);
## - 409 `ALREADY_IN_GAME`: la partita già aperta, `resumed` true;
## - 202 `{launched:false, waitingFor}`: "" con `waiting_for` e `launch_waiting`; il tavolo si
##   rilegge (come il sito) e la partita arriva poi da `MATCH_STATUS`;
## - 400 e altri errori: "" con `last_error` (`ApiErrors.describe`, con le `issues`),
##   `last_issues` e `issues_title`; il tavolo resta aperto. 404: tavolo sparito (`closed`).
func launch() -> String:
	if table == null or is_closed or _busy:
		return ""
	last_error = ""
	last_issues = []
	issues_title = ""
	resumed = false
	waiting_for = []
	_busy = true
	var r := await _cells().request(HTTPClient.METHOD_POST, _base() + "/launch")
	_busy = false
	if is_closed:
		return ""
	var d: Dictionary = r.data if r.data is Dictionary else {}
	if r.ok and str(d.get("matchId", "")) != "":
		_start_match(str(d["matchId"]))
		return str(d["matchId"])
	if r.status == 409 and str(d.get("code", "")) == "ALREADY_IN_GAME" and str(d.get("matchId", "")) != "":
		resumed = true
		_start_match(str(d["matchId"]))
		return str(d["matchId"])
	if r.ok:
		if d.get("waitingFor") is Array:
			waiting_for = d["waitingFor"]
		launch_waiting.emit(waiting_for)
		refresh()
		return ""
	if r.status == 404:
		_gone(r)
		return ""
	last_error = ApiErrors.describe(tr("Failed to begin match"), r)
	if d.get("issues") is Array:
		for i in d["issues"]:
			if i is Dictionary and i.get("message") != null and str(i["message"]) != "":
				var card := str(i.get("cardName", "")) if i.get("cardName") != null else ""
				last_issues.append((card + " " if card != "" else "") + str(i["message"]))
	if not last_issues.is_empty():
		var owner := str(d.get("deckOwner", "")) if d.get("deckOwner") != null else ""
		if d.get("deckOwnerIsYou") == true:
			issues_title = tr("Your deck for %s illegal:") % owner if owner != "" else tr("Your deck illegal:")
		else:
			issues_title = tr("%s's deck illegal:") % owner if owner != "" else tr("Deck illegal:")
	Log.info("TableService: launch rifiutato", {"status": r.status, "issues": last_issues.size()})
	return ""


# --- chat del tavolo (U20) ---

## `CHAT {message, lobbyId, clientMessageId, replyToId?}` sul socket principale, una volta sola.
## Il messaggio resta "pending" fino all'eco del server (stesso `clientMessageId`).
func send_chat(text: String, reply_to_id: String = "") -> bool:
	var msg := text.strip_edges().left(CHAT_MAX_CHARS)
	if msg == "" or table == null or is_closed or _socket == null:
		return false
	var cmid := Messages.uuid_v4()
	var payload := {"message": msg, "lobbyId": table.id, "clientMessageId": cmid}
	if reply_to_id != "":
		payload["replyToId"] = reply_to_id
	if not _socket.send("CHAT", payload):
		return false
	var me := _user()
	_push_chat({"message_id": "", "client_message_id": cmid, "user_id": str(me.get("id", "")),
		"username": str(me.get("username", "")), "message": msg,
		"ts": int(clock.call() * 1000.0), "sender_role": "player", "reply_to": {},
		"mine": true, "pending": true})
	return true


## `CHAT_TYPING {scope:"lobby", id, active}`.
func send_typing(active: bool) -> bool:
	if table == null or is_closed or _socket == null:
		return false
	return _socket.send("CHAT_TYPING", {"scope": "lobby", "id": table.id, "active": active})


## Nomi di chi sta scrivendo (non scaduti: 4 s dall'ultimo segnale).
func typing_names() -> Array[String]:
	var out: Array[String] = []
	var now: float = clock.call()
	for uid in _typing:
		if now - float(_typing[uid]["at"]) < TYPING_TTL:
			out.append(str(_typing[uid]["username"]))
	return out


# --- messaggi del socket ---

## Messaggio del socket principale (involucro completo `{type, payload, timestamp, …}`).
func handle_envelope(m: Dictionary) -> void:
	if table == null or is_closed:
		return
	var type := str(m.get("type", ""))
	var p: Dictionary = m["payload"] if m.get("payload") is Dictionary else {}
	match type:
		"LOBBY_UPDATE":
			if str(p.get("id", "")) == table.id:
				_apply(p)
		"LOBBY_FORMAT_CHANGED":
			if str(p.get("lobbyId", "")) == table.id:
				refresh()
		"LOBBY_CLOSED":
			if _for_me(p):
				_finish(_closed_text(p))
		"LOBBY_KICKED":
			if _for_me(p):
				_finish(_kicked_text(p))
		"MATCH_STATUS":
			if p.get("status") == "active" and str(p.get("matchId", "")) != "":
				_start_match(str(p["matchId"]))
		"CHAT":
			if str(p.get("lobbyId", "")) == table.id:
				_on_chat(p, m.get("timestamp"))
		"CHAT_REFUSED":
			_on_chat_refused(p)
		"CHAT_TYPING":
			if p.get("scope") == "lobby" and str(p.get("id", "")) == table.id:
				_on_typing(p)


# --- interni ---

func _attach() -> void:
	var s := _session()
	if s == null:
		return
	if s.has_signal("signed_out") and not s.signed_out.is_connected(_on_signed_out):
		s.signed_out.connect(_on_signed_out)
	_bind_socket(s.socket)


func _bind_socket(s: EndstepSocket) -> void:
	if _socket != null and is_instance_valid(_socket):
		if _socket.envelope_received.is_connected(handle_envelope):
			_socket.envelope_received.disconnect(handle_envelope)
		if _socket.ready_changed.is_connected(_on_ready_changed):
			_socket.ready_changed.disconnect(_on_ready_changed)
	_socket = s
	if s == null:
		return
	s.envelope_received.connect(handle_envelope)
	s.ready_changed.connect(_on_ready_changed)


func _on_ready_changed(is_ready: bool) -> void:
	if not is_ready:
		_lost = true
		return
	if _lost and table != null and not is_closed:
		_lost = false
		refresh()


func _on_poll() -> void:
	if table != null and not is_closed and _started_match == "":
		refresh()


## Uscita dall'account: il tavolo si chiude; con create/open/join in volo (tavolo ancora null)
## l'istanza si chiude in silenzio, così la risposta non apre un tavolo nella sessione chiusa.
func _on_signed_out() -> void:
	if is_closed:
		return
	if table != null:
		_finish("")
		return
	is_closed = true
	_bind_socket(null)


func _session() -> Node:
	if session == null:
		var loop := Engine.get_main_loop()
		if loop is SceneTree:
			session = (loop as SceneTree).root.get_node_or_null("Session")
	return session


func _cells() -> CellApi:
	return _session().cell_api


func _usable() -> bool:
	var s := _session()
	if s == null or s.get("cell_api") == null or is_closed:
		return false
	if _socket == null:
		_attach()
	return true


func _user() -> Dictionary:
	var s := _session()
	return s.user if s != null and s.user is Dictionary else {}


func _me() -> String:
	return str(_user().get("id", ""))


func _base() -> String:
	return "/lobbies/" + table.id.uri_encode()


static func _is_table(r: ApiResult) -> bool:
	return r.ok and r.data is Dictionary and r.data.get("id") is String and r.data["id"] != ""


## Primo tavolo (create, open, join): cell legata, chat, polling.
func _enter(d: Dictionary) -> void:
	var t := TableInfo.from_dict(d)
	# `cellSocket` (solo create e join): rotta legata se la cell non è quella del socket, e il
	# socket principale si sposta lì (`fe` di client-*.js); il suo ritorno a ready rilegge il
	# tavolo. La cell uguale a quella del socket non cambia nulla.
	var sock_cell := _socket.current_cell() if _socket != null else ""
	if t.cell != "" and t.cell != sock_cell:
		_cells().bind("lobby:" + t.id, t.cell)
		if _socket != null and d.get("cellSocket") is Dictionary:
			_socket.move_to_cell(d["cellSocket"])
	table = t
	_load_chat(d)
	if _poll != null and _poll.is_inside_tree():
		_poll.start()
	Log.info("TableService: tavolo aperto", {"id": t.id, "status": t.status, "cell": t.cell})
	table_changed.emit(table)
	_check_playing()


## Nuovo stato del tavolo (LOBBY_UPDATE o risposta REST): la cell nota resta.
func _apply(d: Dictionary) -> void:
	if table == null or str(d.get("id", "")) != table.id:
		return
	var t := TableInfo.from_dict(d)
	if t.cell == "":
		t.cell = table.cell
	table = t
	if d.get("chatLog") is Array:
		_load_chat(d)
	table_changed.emit(table)
	_check_playing()


func _check_playing() -> void:
	if table.status == "playing" and table.match_id != "":
		_start_match(table.match_id)


func _start_match(id: String) -> void:
	if id == "" or id == _started_match or is_closed:
		return
	_started_match = id
	if _poll != null:
		_poll.stop()
	Log.info("TableService: partita avviata", {"match": id})
	match_started.emit(id)


## Scrittura sul tavolo, una volta sola; la risposta col tavolo completo lo aggiorna.
func _write(method: int, path: String, body: Variant, what: String) -> bool:
	if table == null or is_closed:
		return false
	last_error = ""
	var r := await _cells().request(method, path, body)
	if is_closed:
		return false
	if r.ok:
		if r.data is Dictionary and str(r.data.get("id", "")) == table.id:
			_apply(r.data)
		return true
	if r.status == 404:
		_gone(r)
		return false
	last_error = ApiErrors.describe(what, r)
	return false


## Il tavolo non c'è più. Dopo l'avvio è la fine normale (U15): nessun messaggio.
func _gone(r: ApiResult) -> void:
	_finish("" if _started_match != "" else _server_text(r, tr("Lobby not found")))


func _finish(reason: String) -> void:
	if is_closed:
		return
	is_closed = true
	if _poll != null:
		_poll.stop()
	_bind_socket(null)
	_typing.clear()
	Log.info("TableService: tavolo chiuso", {"has_reason": reason != ""})
	closed.emit(reason)


func _for_me(p: Dictionary) -> bool:
	var id: Variant = p.get("lobbyId")
	return id == null or str(id) == table.id


func _closed_text(p: Dictionary) -> String:
	match str(p.get("reason", "")):
		"ready_timeout":
			var me := _me()
			var cool: Variant = null
			if p.get("cooldownSecondsByUser") is Dictionary and me != "":
				cool = p["cooldownSecondsByUser"].get(me)
			return _ready_check_text(cool != null or _warning(p) != "", p, cool)
		"draft_abandoned":
			return tr("The table closed.")
	return tr("The host closed the table.")


func _kicked_text(p: Dictionary) -> String:
	match str(p.get("reason", "")):
		"ready_timeout":
			return _ready_check_text(true, p, p.get("rankedCooldownSeconds"))
		"self_blocked":
			return tr("You left the table — you've blocked someone sitting at it.")
	return tr("The host removed you from the table.")


## `nt` di serverBusy-*.js.
func _ready_check_text(mine: bool, p: Dictionary, cooldown: Variant) -> String:
	if not mine:
		return tr("Your opponent missed the ready check.")
	var w := _warning(p)
	if w != "":
		return tr("You missed the ready check.") + " " + w
	if (cooldown is int or cooldown is float) and float(cooldown) > 0.0:
		return tr("You missed the ready check. Matchmaking is temporarily paused.")
	return tr("You missed the ready check.")


## Avviso dopo aver lasciato o chiuso un tavolo abbinato dalla coda (`tt` di serverBusy-*.js).
func _matched_notice(kind: String, data: Variant) -> String:
	var w := _warning(data if data is Dictionary else {})
	if w == "":
		return ""
	var head := {"left": tr("You left a matched table."), "closed": tr("You closed a matched table."),
		"removed": tr("You removed your matched opponent.")}
	return "%s %s" % [head[kind], w]


static func _warning(p: Dictionary) -> String:
	var w: Variant = p.get("matchmakingWarning")
	return str(w).strip_edges() if w is String else ""


## Come il sito: 404 con il suo testo, altrimenti il testo del server (403/409) o
## "Failed to join lobby".
func _join_error(r: ApiResult, not_found: String) -> String:
	if r.status == 404:
		return not_found
	return ApiErrors.describe(tr("Failed to join lobby"), r)


static func _server_text(r: ApiResult, fallback: String) -> String:
	if r.data is Dictionary and r.data.get("error") is String and r.data["error"] != "":
		return r.data["error"]
	return fallback


## Messaggio d'errore del sito per il campo cambiato (TableView: "Failed to …").
func _update_error(changes: Dictionary) -> String:
	var by_key := [
		["name", "Failed to rename the table"], ["visibility", "Failed to update visibility"],
		["gamesPerMatch", "Failed to update match length"], ["podSize", "Failed to set pod size"],
		["timeBankSeconds", "Failed to update clock"],
		["allowSpectators", "Failed to update spectator setting"],
		["rollbackEnabled", "Failed to update rewind setting"],
		["cheatsEnabled", "Failed to update cheats setting"],
		["format", "Failed to change format"], ["formatId", "Failed to update format"],
		["freeMulligans", "Failed to update mulligan rule"],
		["dandanMulligan", "Failed to update mulligan rule"],
		["startingLife", "Failed to update game rule"],
		["commanderDamageToLose", "Failed to update game rule"],
		["sharedDeckId", "Failed to set shared deck"], ["botSeats", "Failed to update bot seats"],
	]
	if changes.has("vsBot"):
		return tr("Failed to add the bot") if changes["vsBot"] == true else tr("Failed to remove the bot")
	for e in by_key:
		if changes.has(e[0]):
			return tr(e[1])
	return tr("Failed to update game rule")


## I bot sono posti in `botSeats` (pod con più di 2 giocatori, draft e sealed), non `vsBot`.
func _uses_bot_seats() -> bool:
	var fmt := str(table.config.get("format", ""))
	return int(table.config.get("podSize", 2)) > 2 or fmt in ["booster", "sealed", "draft"]


func _is_ffa_pod() -> bool:
	var fmt := str(table.config.get("format", ""))
	return int(table.config.get("podSize", 2)) > 2 and not (fmt in ["booster", "sealed", "draft"])


func _bot_seats_body() -> Array:
	var out: Array = []
	var ffa := _is_ffa_pod()
	if table.config.get("botSeats") is Array:
		for b in table.config["botSeats"]:
			if b is Dictionary and b.get("id") is String:
				var e := {"id": b["id"]}
				if ffa:
					e["deckId"] = str(b.get("deckId", "")) if b.get("deckId") != null else ""
				out.append(e)
	return out


func _load_chat(d: Dictionary) -> void:
	if not (d.get("chatLog") is Array):
		return
	var pending := chat_log.filter(func(e): return e["pending"])
	chat_log.clear()
	for e in d["chatLog"]:
		if e is Dictionary and e.get("message") is String and e["message"] != "":
			_append_unique(_chat_entry(e, e.get("ts"), ""))
	for e in pending:
		chat_log.append(e)
	_trim_chat()
	chat_changed.emit()


func _chat_entry(p: Dictionary, ts: Variant, cmid: String) -> Dictionary:
	var uid := str(p.get("userId", "")) if p.get("userId") != null else ""
	return {"message_id": str(p.get("messageId", "")) if p.get("messageId") != null else "",
		"client_message_id": cmid, "user_id": uid,
		"username": str(p.get("username", "")) if p.get("username") != null else "",
		"message": str(p["message"]),
		"ts": int(ts) if (ts is int or ts is float) else int(clock.call() * 1000.0),
		"sender_role": str(p.get("senderRole", "player")) if p.get("senderRole") != null else "player",
		"reply_to": p["replyTo"] if p.get("replyTo") is Dictionary else {},
		"mine": uid != "" and uid == _me(), "pending": false}


func _on_chat(p: Dictionary, ts: Variant) -> void:
	if not (p.get("message") is String) or p["message"] == "":
		return
	var cmid := str(p.get("clientMessageId", "")) if p.get("clientMessageId") != null else ""
	var entry := _chat_entry(p, ts, cmid)
	if cmid != "":
		for i in chat_log.size():
			if chat_log[i]["pending"] and chat_log[i]["client_message_id"] == cmid:
				chat_log[i] = entry
				chat_changed.emit()
				return
	if _append_unique(entry):
		_trim_chat()
		chat_changed.emit()


func _on_chat_refused(p: Dictionary) -> void:
	var cmid := str(p.get("clientMessageId", "")) if p.get("clientMessageId") != null else ""
	if cmid == "":
		return
	for i in chat_log.size():
		if chat_log[i]["pending"] and chat_log[i]["client_message_id"] == cmid:
			chat_log.remove_at(i)
			chat_changed.emit()
			chat_refused.emit(str(p.get("reason", "")) if p.get("reason") != null else "")
			return


func _on_typing(p: Dictionary) -> void:
	var uid := str(p.get("userId", "")) if p.get("userId") != null else ""
	if uid == "" or uid == _me():
		return
	if p.get("active") == true:
		_typing[uid] = {"username": str(p.get("username", "")), "at": float(clock.call())}
	else:
		_typing.erase(uid)
	typing_changed.emit()


func _push_chat(entry: Dictionary) -> void:
	chat_log.append(entry)
	_trim_chat()
	chat_changed.emit()


## Aggiunge se il `messageId` non c'è già (il sito deduplica per `messageId`).
func _append_unique(entry: Dictionary) -> bool:
	var mid: String = entry["message_id"]
	if mid != "" and chat_log.any(func(e): return e["message_id"] == mid):
		return false
	chat_log.append(entry)
	return true


func _trim_chat() -> void:
	while chat_log.size() > CHAT_KEEP:
		chat_log.remove_at(0)


static func _compile(pattern: String) -> RegEx:
	var re := RegEx.new()
	re.compile(pattern)
	return re
