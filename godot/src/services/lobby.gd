extends Node
## Autoload `Lobby`: elenchi dal vivo della schermata Gioca (tavoli, coda, partite in corso, le
## proprie) e contatore online (mappa API, U10, U11 e U15). Senza `class_name` (il nome è quello
## dell'autoload); i test istanziano lo script e iniettano `session`, `clock` e `jitter`.
##
## - `LISTS_INTEREST` con tutti gli elenchi a ogni `ready_changed(true)` del socket principale,
##   quindi anche dopo una riconnessione; in quel momento si rileggono tutti gli elenchi, come fa
##   il sito dopo una riconnessione senza `RESUMED` breve (il client non riprende la sessione WS).
## - `LISTS_CHANGED {lists}` rilegge solo gli elenchi nominati, come il sito: dopo 700 ms più uno
##   sfasamento fisso di 0–300 ms, al massimo una rilettura ogni 5 s per elenco (15 s per
##   `spectatable`), al massimo una richiesta in volo per elenco; i cambi arrivati nel frattempo
##   diventano una sola rilettura successiva. Nessun polling di riserva.
## - `GET /api/live/figures` ogni 150 s, solo con la sessione aperta.
## - Tutti gli elenchi stanno sul gateway con il cookie (`Session.api`), mai sulla cell (U10).
## - Le partite in corso vengono da `activeMatches`, mai dai tavoli: un tavolo esce da
##   `lobbiesMine` all'avvio (U15).

signal list_updated(list: String)
signal figures_changed()

const LISTS := ["lobbies", "lobbiesMine", "spectatable", "activeMatches", "activeDrafts", "queue"]

## REST per elenco (U10).
const LIST_PATHS := {
	"lobbies": "/api/lobbies",
	"lobbiesMine": "/api/lobbies/mine",
	"spectatable": "/api/matches/live",
	"activeMatches": "/api/matches/active",
	"activeDrafts": "/api/drafts/active",
	"queue": "/api/queue",
}
## Tempi del sito (`cachePolicy`, U10 e U11), in secondi.
const LIST_DELAY := 0.7
const LIST_JITTER_MAX := 0.3
const LIST_MIN_INTERVAL := 5.0
const SPECTATABLE_MIN_INTERVAL := 15.0
const FIGURES_INTERVAL := 150.0
const FIGURES_PATH := "/api/live/figures"

## Iniettabili (test). Senza `session` si usa l'autoload `Session`.
var session: Node = null
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## Sfasamento fisso del ritardo delle riletture (il sito lo sceglie a caso una volta).
var jitter: float = randf() * LIST_JITTER_MAX

var tables: Array[TableInfo] = []
var my_tables: Array[TableInfo] = []
var live_matches: Array[MatchListing] = []
var my_matches: Array[MatchListing] = []
## Righe di `GET /api/queue` (`rows`, dizionari come arrivano).
var queue_entries: Array = []
## `GET /api/drafts/active` come arriva: nessuna interfaccia fino alla fase 4.
var active_drafts: Array = []
var online: int = 0
var matches_in_progress: int = 0

var _socket: EndstepSocket = null
var _signed_in := false
var _due: Dictionary = {} # elenco -> istante della prossima rilettura
var _inflight: Dictionary = {} # elenco -> true con una richiesta in volo
var _last_start: Dictionary = {} # elenco -> istante dell'ultima rilettura partita
var _figures_due := -1.0
var _figures_inflight := false
## Cresce a ogni uscita dall'account: gli esiti arrivati dopo si scartano.
var _gen := 0


func _ready() -> void:
	if session == null:
		var s := get_node_or_null("/root/Session")
		if s != null and s != self:
			session = s
	if session == null or not session.has_signal("signed_in"):
		return
	session.signed_in.connect(_on_signed_in)
	session.signed_out.connect(_on_signed_out)
	if not (session.user as Dictionary).is_empty():
		_on_signed_in(session.user)


func _now() -> float:
	return clock.call()


## Rilegge subito tutti gli elenchi (quelli già in volo una volta in più alla fine).
func refresh_all() -> void:
	if not _signed_in:
		return
	var t := _now()
	for l in LISTS:
		_due[l] = minf(float(_due.get(l, t)), t)


func _process(_dt: float) -> void:
	if not _signed_in:
		return
	var t := _now()
	for l in _due.keys():
		if not _inflight.has(l) and t >= float(_due[l]):
			_due.erase(l)
			_fetch_list(l)
	if _figures_due >= 0.0 and not _figures_inflight and t >= _figures_due:
		_figures_due = t + FIGURES_INTERVAL
		_fetch_figures()


# --- sessione e socket ---

func _on_signed_in(_user: Dictionary) -> void:
	_reset()
	_signed_in = true
	_figures_due = _now()
	_bind_socket(session.socket)


func _on_signed_out() -> void:
	_reset()
	_emit_all_lists()
	figures_changed.emit()


func _reset() -> void:
	_gen += 1
	_signed_in = false
	_bind_socket(null)
	_due.clear()
	_inflight.clear()
	_last_start.clear()
	_figures_due = -1.0
	_figures_inflight = false
	tables = []
	my_tables = []
	live_matches = []
	my_matches = []
	queue_entries = []
	active_drafts = []
	online = 0
	matches_in_progress = 0


func _emit_all_lists() -> void:
	for l in LISTS:
		list_updated.emit(l)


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
	if s.state == "ready":
		_on_ready_changed(true)


func _on_ready_changed(is_ready: bool) -> void:
	if not is_ready or not _signed_in or _socket == null:
		return
	var m := Messages.lists_interest(LISTS)
	_socket.send(m["type"], m["payload"])
	refresh_all()


func _on_message(type: String, payload: Dictionary) -> void:
	if type != "LISTS_CHANGED" or not _signed_in or not (payload.get("lists") is Array):
		return
	var t := _now()
	for l in payload["lists"]:
		if not (l is String) or not LIST_PATHS.has(l) or _due.has(l):
			continue # già in attesa: i cambi si accorpano
		var gap := SPECTATABLE_MIN_INTERVAL if l == "spectatable" else LIST_MIN_INTERVAL
		_due[l] = maxf(t + LIST_DELAY + jitter, float(_last_start.get(l, -INF)) + gap)


# --- richieste ---

func _fetch_list(l: String) -> void:
	var a: ApiClient = session.api if session != null else null
	if a == null:
		return
	var gen := _gen
	_inflight[l] = true
	_last_start[l] = _now()
	var r: ApiResult = await a.request(HTTPClient.METHOD_GET, LIST_PATHS[l])
	if gen != _gen:
		return
	_inflight.erase(l)
	if not r.ok or not _apply(l, r.data):
		Log.warn("lobby: elenco %s non valido (HTTP %d, %s)" % [l, r.status, r.error])
		return
	list_updated.emit(l)


## false se la risposta non ha la forma attesa: l'elenco resta quello di prima.
func _apply(l: String, data: Variant) -> bool:
	match l:
		"lobbies", "lobbiesMine":
			var src: Variant = data
			if data is Dictionary and data.get("lobbies") is Array:
				src = data["lobbies"]
			if not (src is Array):
				return false
			var out: Array[TableInfo] = []
			for e in src:
				if e is Dictionary:
					out.append(TableInfo.from_dict(e))
			if l == "lobbies":
				tables = out
			else:
				my_tables = out
		"spectatable":
			if not (data is Dictionary and data.get("games") is Array):
				return false
			live_matches = _matches(data["games"])
		"activeMatches":
			if not (data is Array):
				return false
			my_matches = _matches(data)
		"activeDrafts":
			var src: Variant = data
			if data is Dictionary and data.get("drafts") is Array:
				src = data["drafts"]
			if not (src is Array):
				return false
			active_drafts = src
		"queue":
			if not (data is Dictionary and data.get("rows") is Array):
				return false
			queue_entries = data["rows"]
	return true


static func _matches(src: Array) -> Array[MatchListing]:
	var out: Array[MatchListing] = []
	for e in src:
		if e is Dictionary:
			var m := MatchListing.from_dict(e)
			if m.match_id != "":
				out.append(m)
	return out


func _fetch_figures() -> void:
	var a: ApiClient = session.api if session != null else null
	if a == null:
		return
	var gen := _gen
	_figures_inflight = true
	var r: ApiResult = await a.request(HTTPClient.METHOD_GET, FIGURES_PATH)
	if gen != _gen:
		return
	_figures_inflight = false
	if not r.ok or not (r.data is Dictionary):
		Log.warn("lobby: cifre non valide (HTTP %d, %s)" % [r.status, r.error])
		return
	online = Card.to_int(r.data.get("online"))
	matches_in_progress = Card.to_int(r.data.get("games"))
	figures_changed.emit()
