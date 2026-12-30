extends Node
## Autoload `Matchmaking`: la coda pubblica (mappa API, U9 e U18). Senza `class_name` (il nome è
## quello dell'autoload); i test istanziano lo script e iniettano `session`, `lobby` e `clock`.
##
## Stati (`status`): "idle", "joining" (`POST /api/queue` in volo), "searching", "cancelling"
## (`DELETE /api/queue` in volo) e "found". Ogni scrittura parte una volta sola e non si ritenta
## mai: un errore va in `last_error` e l'utente può riprovare. Unica ripetizione, come il sito
## (`ke` di client-*.js): un 421 `CELL_MISDIRECTED`, perché la cell sbagliata non ha eseguito
## nulla. La coda sta sul gateway con il cookie; dopo un 421 la chiave `queue:self` si lega alla
## cell indicata e le chiamate seguenti vanno lì (`Session.cell_api`).
##
## Partita trovata. Non è `MATCH_STATUS`: il server crea un **tavolo** con i due giocatori, che
## devono premere "Begin" (`POST /lobbies/{id}/launch`, Task 11) prima di `readyDeadlineAt`.
## Si riconosce in tre modi, come il sito:
## - la risposta di `POST /api/queue` ha `matched:{lobbyId, ranked, formatId}` (abbinamento
##   immediato);
## - `NOTIFICATION {kind:"queue_matched", link:"/lobby/<id>", cellSocket:{cell, host, ticket}}`
##   sul socket principale: la cell del tavolo si lega con `Session.cell_api.bind("lobby:<id>")`;
## - ripiego: in `lobbiesMine` (da `Lobby.my_tables`, o letto una volta dopo una riconnessione) un
##   tavolo `status:"waiting"` con `readyDeadlineAt` futuro e un posto proprio.
## La partita trovata si annuncia **in qualunque stato**, anche dopo `cancel()` o dopo che la
## coda è tornata "idle": il tavolo esiste e va aperto. Ogni tavolo si annuncia una volta sola
## (il sito ricorda i tavoli aperti in `sessionStorage`), fino all'uscita dall'account.
##
## Payload di `match_found(found: Dictionary)`:
##   {lobby_id: String, cell: String ("" se ignota), format_id: String ("" se ignoto),
##    ready_deadline_at: int (ms epoch, 0 se ignota), ranked: bool,
##    source: "join" | "notification" | "lobbies_mine"}
## `NOTIFICATION queue_matched` nel bundle porta solo `link` e `cellSocket`: formato e scadenza
## si leggono lì se il server li aggiunge (non osservato), altrimenti li dà il tavolo
## (`GET /lobbies/{id}`: `config.formatId`, `readyDeadlineAt`). Con un solo formato in coda il
## formato si ricava dalla scelta.
##
## INFERITO dal bundle, non osservato dal vivo (vincolo: niente `POST /api/queue` dal vivo, si
## verifica nella revisione finale dell'utente): il corpo di `POST`, `matched`, la forma di
## `NOTIFICATION queue_matched`, i codici d'errore `ranked_requeue_cooldown` e 429 `server_busy`
## con `retryAfterSeconds`, e il fatto che `GET /api/queue` abbia `you:null` dopo l'abbinamento.
##
## Riconnessione: a ogni `ready_changed(true)` durante "searching" la verità è il server. Mentre
## si cerca `lobbiesMine` e `queue` sono nell'interesse di `Lobby` (proprietario "matchmaking"),
## che dopo la riconnessione li rilegge una volta (`refresh_all`; `queue` con lo stesso
## instradamento di POST e DELETE): nessuna lettura propria, si decide da `list_updated` quando
## entrambi sono arrivati dopo la riconnessione. Un tavolo abbinato apre la partita anche con
## `you` presente; altrimenti con `you` si resta in coda, con `you:null` si torna a "idle" con
## "You are no longer in the queue.". Mai un rientro automatico in coda.
##
## Uscita dall'account (`Session.leaving`) o build obsoleta (4426) durante la ricerca: un solo
## `DELETE /api/queue` senza attesa (best effort), così il server non abbina chi se ne va.
##
## "Attesa media": il sito non la ha (`average_wait` resta -1). Si mostra il tempo trascorso da
## `searching_since` (da `you.createdAt`) e, come il sito, le partite recenti di
## `GET /api/queue/activity` (compito della schermata Gioca).

signal status_changed(status: String)
signal match_found(found: Dictionary)

const QUEUE_PATH := "/api/queue"
const QUEUE_ROUTE := CellApi.QUEUE_ROUTE
## Limiti di `ratingRange` (`ratingRangeBounds` di `GET /api/queue`, U18).
const GAP_MIN := 25
const GAP_MAX := 1000
## Attesa del sito per un 429 `server_busy` senza `retryAfterSeconds`.
const BUSY_DEFAULT_SECS := 15
const LINK_RE := "^/lobby/([a-zA-Z0-9_-]+)$"

## Iniettabili (test). Senza `session` si usa l'autoload `Session`, senza `lobby` l'autoload
## `Lobby` (per il ripiego su `lobbiesMine`).
var session: Node = null
var lobby: Node = null
## Orologio in secondi epoch (scadenze del server in ms epoch).
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()

var status: String = "idle"
## Inizio della ricerca in secondi epoch (da `you.createdAt`); 0 fuori dalla ricerca.
var searching_since: float = 0.0
var last_error: String = ""
## Il sito non dà un'attesa media: sempre -1.
var average_wait: int = -1
## Secondi epoch fino a cui la coda è chiusa (cooldown ranked) o i server sono occupati; 0 se no.
var cooldown_until: float = 0.0
var busy_until: float = 0.0
## Ultima partita trovata (payload di `match_found`), {} se nessuna.
var found: Dictionary = {}

var _socket: EndstepSocket = null
var _signed_in := false
var _opened: Dictionary = {} # lobby_id -> true, tavoli già annunciati
var _formats: Array = [] # formati dell'ultima richiesta di coda
## Elenchi di `Lobby` da ricevere dopo una riconnessione prima di decidere, e da quando.
var _reconcile_wait: Dictionary = {}
var _reconcile_mark := 0.0
## Cresce a ogni uscita dall'account: gli esiti arrivati dopo si scartano.
var _gen := 0

static var _link_re := _compile(LINK_RE)


func _ready() -> void:
	if session == null:
		var s := get_node_or_null("/root/Session")
		if s != null and s != self:
			session = s
	if lobby == null:
		var l := get_node_or_null("/root/Lobby")
		if l != null and l != self:
			lobby = l
	if lobby != null and lobby.has_signal("list_updated"):
		lobby.list_updated.connect(_on_list_updated)
	if session == null or not session.has_signal("signed_in"):
		return
	session.signed_in.connect(_on_signed_in)
	session.signed_out.connect(_on_signed_out)
	if session.has_signal("fatal_close"):
		session.fatal_close.connect(_on_fatal_close)
	if session.has_signal("leaving"):
		session.leaving.connect(_on_leaving)
	if not (session.user as Dictionary).is_empty():
		_on_signed_in(session.user)


## Corpo di `POST /api/queue` come `tS` del sito (U9, U18). `selection`: Array di
## `{format_id, deck_id, ranked?: bool, stakes?: String, length?: String}` (`ranked` da
## `formatOptions`; `stakes`/`length` solo se il formato ha valori diversi da quelli comuni).
## `rating_range` 0 = "Any". `ladder`: true se almeno un formato della coda è ranked (sempre
## vero oggi): senza ladder ogni `stakes` diventa "either".
static func queue_body(selection: Array, stakes: String, length: String, rating_range: int,
		ladder: bool = true) -> Dictionary:
	var formats: Array = []
	var intents: Array = []
	var ranges := {}
	var decks := {}
	var gap := 0 if rating_range <= 0 else clampi(rating_range, GAP_MIN, GAP_MAX)
	for e in selection:
		if not (e is Dictionary):
			continue
		var f := str(e.get("format_id", ""))
		if f == "" or f in formats:
			continue
		formats.append(f)
		var ranked: bool = e.get("ranked") == true
		var s := str(e.get("stakes", stakes))
		var l := str(e.get("length", length))
		if not ladder:
			s = "either"
		elif not ranked:
			s = "casual"
		intents.append({"format": f, "stakes": s, "length": l})
		if gap > 0 and ranked and s != "casual":
			ranges[f] = gap
		var d := str(e.get("deck_id", ""))
		if d != "":
			decks[f] = d
	return {"formats": formats, "stakes": stakes if ladder else "either", "length": length,
		"intents": intents, "ratingRange": ranges, "decks": decks}


## Entra in coda con un solo `POST /api/queue`. true se ora si cerca (o la partita è già
## trovata). Solo da "idle" o "found"; mai durante un cooldown o con i server occupati.
func join(selection: Array, stakes: String, length: String, rating_range: int,
		ladder: bool = true) -> bool:
	if not _signed_in or not (status in ["idle", "found"]):
		return false
	var t := _now()
	if cooldown_until > t or busy_until > t:
		return false
	var body := queue_body(selection, stakes, length, rating_range, ladder)
	if (body["formats"] as Array).is_empty():
		return false
	_formats = body["formats"]
	last_error = ""
	found = {}
	_set_status("joining")
	var gen := _gen
	var r := await _queue_request(HTTPClient.METHOD_POST, body)
	if gen != _gen:
		return false
	if status != "joining":
		return status == "found" # la partita è arrivata mentre il POST era in volo
	if not r.ok:
		_join_failed(r)
		return false
	var data: Dictionary = r.data if r.data is Dictionary else {}
	if data.get("matched") is Dictionary:
		var m: Dictionary = data["matched"]
		_announce(str(m.get("lobbyId", "")), "", str(m.get("formatId", "")), 0,
			m.get("ranked") == true, "join")
		if status == "found":
			return true
	_start_searching(data.get("you"))
	return true


## Esce dalla coda con un solo `DELETE /api/queue`. true se la coda è stata lasciata. Solo da
## "searching". Se intanto arriva la partita, lo stato resta "found" e la partita si apre.
func cancel() -> bool:
	if not _signed_in or status != "searching":
		return false
	last_error = ""
	_set_status("cancelling")
	var gen := _gen
	var r := await _queue_request(HTTPClient.METHOD_DELETE)
	if gen != _gen or status != "cancelling":
		return false
	if r.ok:
		_set_idle()
		return true
	last_error = ApiErrors.describe(tr("Couldn't leave the queue"), r)
	_set_status("searching")
	return false


func _now() -> float:
	return clock.call()


func _set_status(s: String) -> void:
	if s == status:
		return
	status = s
	_declare_interest()
	status_changed.emit(s)


func _set_idle() -> void:
	searching_since = 0.0
	_formats = [] # una notifica arrivata da altrove non eredita il formato della coda locale
	_set_status("idle")


## Mentre si cerca, `lobbiesMine` e `queue` restano nell'interesse di `Lobby` (proprietario
## "matchmaking"): il ripiego quando la notifica non arriva e la riconciliazione dopo una
## riconnessione; le schermate dichiarano il loro a parte.
func _declare_interest() -> void:
	if lobby == null or not lobby.has_method("set_interest"):
		return
	var lists: Array = ["lobbiesMine", "queue"] if status in ["searching", "cancelling"] else []
	lobby.set_interest(lists, "matchmaking")


func _start_searching(you: Variant) -> void:
	searching_since = _now()
	if you is Dictionary and _is_num(you.get("createdAt")):
		searching_since = float(you["createdAt"]) / 1000.0
	_set_status("searching")


func _join_failed(r: ApiResult) -> void:
	var d: Dictionary = r.data if r.data is Dictionary else {}
	var code := str(d.get("code", ""))
	var secs: Variant = d.get("retryAfterSeconds")
	if code == "ranked_requeue_cooldown" and _is_num(secs) and float(secs) > 0.0:
		cooldown_until = _now() + ceilf(float(secs))
		last_error = tr("Matchmaking opens again in %s.") % _duration(ceili(float(secs)))
	elif r.status == 429 and code == "server_busy":
		var wait := ceili(float(secs)) if _is_num(secs) and float(secs) > 0.0 else BUSY_DEFAULT_SECS
		busy_until = _now() + wait
		last_error = tr("The servers are busy — try again in %s.") % _duration(wait)
	else:
		last_error = ApiErrors.describe(tr("Couldn't join the queue"), r)
	_set_idle()


## Coda instradata (`CellApi.queue_request`, lo stesso punto della lettura di `Lobby`).
func _queue_request(method: int, body: Variant = null) -> ApiResult:
	var cells: CellApi = session.cell_api if session != null else null
	return await CellApi.queue_request(session.api, cells, method, body)


# --- partita trovata ---

## Annuncia la partita del tavolo `lobby_id` una volta sola, in qualunque stato.
func _announce(lobby_id: String, cell: String, format_id: String, deadline: int, ranked: bool,
		source: String) -> void:
	if lobby_id == "" or _opened.has(lobby_id):
		return
	_opened[lobby_id] = true
	# Rotta legata solo se la cell non è già quella del socket (lì basta il bearer del socket).
	if cell != "" and session != null and session.cell_api != null and cell != _socket_cell():
		session.cell_api.bind("lobby:" + lobby_id, cell)
	if format_id == "" and _formats.size() == 1:
		format_id = str(_formats[0])
	_formats = []
	found = {"lobby_id": lobby_id, "cell": cell, "format_id": format_id,
		"ready_deadline_at": deadline, "ranked": ranked, "source": source}
	searching_since = 0.0
	_set_status("found")
	Log.info("Matchmaking: partita trovata", {"source": source, "cell": cell})
	match_found.emit(found.duplicate())


func _on_message(type: String, payload: Dictionary) -> void:
	if type != "NOTIFICATION" or not _signed_in or payload.get("kind") != "queue_matched":
		return
	var link: Variant = payload.get("link")
	if not (link is String):
		return
	var m := _link_re.search(link)
	if m == null:
		return
	var cell := ""
	var cs: Dictionary = payload["cellSocket"] if payload.get("cellSocket") is Dictionary else {}
	if not cs.is_empty():
		cell = str(cs.get("cell", ""))
	# Come il sito (`ox` di main → `fe` di client-*.js): con `{cell, host, ticket}` validi e una cell
	# diversa, il socket principale si sposta sulla cell del tavolo. La rotta si lega prima.
	var moving := cell != "" and cell != _socket_cell() and cs.get("host") is String \
		and cs.get("ticket") is String
	# `formatId`, `readyDeadlineAt` e `ranked` nella notifica: non nel bundle, letti se ci sono.
	var deadline := int(payload["readyDeadlineAt"]) if _is_num(payload.get("readyDeadlineAt")) else 0
	_announce(m.get_string(1), cell, str(payload.get("formatId", "")), deadline,
		payload.get("ranked") == true, "notification")
	if moving and _socket != null and is_instance_valid(_socket):
		_socket.move_to_cell(cs)


func _socket_cell() -> String:
	if session != null and session.socket != null and session.socket.has_method("current_cell"):
		return session.socket.current_cell()
	return ""


func _on_list_updated(list: String) -> void:
	if not _signed_in or lobby == null:
		return
	if list == "lobbiesMine":
		var raws: Array = []
		for t in lobby.my_tables:
			raws.append((t as TableInfo).raw)
		_check_mine(raws)
	if not _reconcile_wait.has(list):
		return
	# Solo una lettura partita dopo la riconnessione vale.
	if lobby.has_method("loaded_after") and not lobby.loaded_after(list, _reconcile_mark):
		return
	_reconcile_wait.erase(list)
	if _reconcile_wait.is_empty():
		_finish_reconcile()


## Ripiego del sito (`ox`): il tavolo `waiting` con `readyDeadlineAt` futuro e un posto proprio,
## non ancora annunciato, con la scadenza più lontana. true se ne ha annunciato uno.
func _check_mine(tables: Array) -> bool:
	var me := str((session.user as Dictionary).get("id", ""))
	if me == "":
		return false
	var now_ms := _now() * 1000.0
	var best: Dictionary = {}
	for d in tables:
		if not (d is Dictionary) or d.get("status") != "waiting":
			continue
		if not _is_num(d.get("readyDeadlineAt")) or float(d["readyDeadlineAt"]) <= now_ms:
			continue
		var id := str(d.get("id", ""))
		if id == "" or _opened.has(id) or not (d.get("seats") is Array):
			continue
		if not d["seats"].any(func(s): return s is Dictionary and str(s.get("user_id", "")) == me):
			continue
		if best.is_empty() or float(d["readyDeadlineAt"]) > float(best["readyDeadlineAt"]):
			best = d
	if best.is_empty():
		return false
	var cfg: Dictionary = best["config"] if best.get("config") is Dictionary else {}
	var cell := ""
	if best.get("cellSocket") is Dictionary:
		cell = str(best["cellSocket"].get("cell", ""))
	_announce(str(best["id"]), cell, str(cfg.get("formatId", "")), int(best["readyDeadlineAt"]),
		cfg.get("ranked") == true, "lobbies_mine")
	return true


# --- sessione e socket ---

func _on_ready_changed(is_ready: bool) -> void:
	if is_ready and _signed_in and status == "searching":
		_reconcile()


## Dopo una riconnessione: si aspettano `queue` e `lobbiesMine` riletti da `Lobby` (la notifica
## può essersi persa con il socket giù, e il server può tenere la riga in coda fino a "Begin": il
## tavolo abbinato si cerca anche con `you` presente, in `_on_list_updated`).
func _reconcile() -> void:
	if lobby == null:
		return
	_reconcile_mark = float(lobby.now()) if lobby.has_method("now") else 0.0
	_reconcile_wait = {"queue": true, "lobbiesMine": true}
	if lobby.has_method("refresh_all"):
		lobby.refresh_all()


func _finish_reconcile() -> void:
	if status != "searching":
		return
	var info: Variant = lobby.get("queue_info")
	if not (info is Dictionary) or (info as Dictionary).is_empty():
		return
	if info.get("you") is Dictionary:
		_start_searching(info["you"])
		return
	last_error = tr("You are no longer in the queue.")
	_set_idle()


## Uscita volontaria dall'account durante la ricerca: un `DELETE` con il client di chi esce
## (o sulla cell legata, con il suo bearer), senza attesa né ripetizione.
func _on_leaving(client: ApiClient) -> void:
	if _signed_in and status in ["joining", "searching"]:
		_send_leave(client)


func _send_leave(client: ApiClient) -> void:
	var cells: CellApi = session.cell_api if session != null else null
	if cells != null and cells.cell_for(QUEUE_ROUTE) != "":
		cells.request(HTTPClient.METHOD_DELETE, "/queue", null, QUEUE_ROUTE)
	elif client != null:
		client.request(HTTPClient.METHOD_DELETE, QUEUE_PATH)


func _on_signed_in(_user: Dictionary) -> void:
	_reset()
	_signed_in = true
	_bind_socket(session.socket)


func _on_signed_out() -> void:
	_reset()


func _reset() -> void:
	_gen += 1
	_signed_in = false
	_reconcile_wait = {}
	_bind_socket(null)
	_opened.clear()
	_formats = []
	found = {}
	last_error = ""
	cooldown_until = 0.0
	busy_until = 0.0
	_set_idle()


func _on_fatal_close(code: int, _reason: String) -> void:
	_bind_socket(null)
	# Build obsoleta: la sessione è ancora valida, ma il client non può più giocare. Si esce dalla
	# coda una volta (best effort). Con 4403 la sessione è già chiusa.
	if code == 4426 and _signed_in and status in ["joining", "searching"] and session != null:
		_send_leave(session.api)
		_set_idle()


func _bind_socket(s: EndstepSocket) -> void:
	if _socket != null and is_instance_valid(_socket):
		if _socket.ready_changed.is_connected(_on_ready_changed):
			_socket.ready_changed.disconnect(_on_ready_changed)
		if _socket.message.is_connected(_on_message):
			_socket.message.disconnect(_on_message)
	_socket = s
	if s == null:
		return
	s.ready_changed.connect(_on_ready_changed)
	s.message.connect(_on_message)


static func _duration(secs: int) -> String:
	if secs < 60:
		return TranslationServer.translate("%ds") % secs
	if secs < 3600:
		return TranslationServer.translate("%dm %02ds") % [secs / 60, secs % 60]
	return TranslationServer.translate("%dh %02dm") % [secs / 3600, (secs % 3600) / 60]


static func _is_num(v: Variant) -> bool:
	return v is int or v is float


static func _compile(pattern: String) -> RegEx:
	var re := RegEx.new()
	re.compile(pattern)
	return re
