extends Node
## Autoload `Draft`: la sessione del draft in corso, sempre attiva anche fuori dalla schermata
## del draft (decisione dell'utente: il draft continua in background). Tiene lo stato del server,
## le carte messe da parte ("On the side", solo nel client), la rilettura ogni `poll_secs`, il
## timer d'inattività e gli eventi del socket; la shell mostra i toast dai suoi segnali.
##
## Regole e chiamate sono in `LimitedCore` (core Rust): qui ci sono solo l'ordine degli eventi e
## i segnali. Un solo draft alla volta, come il server.

## Stato nuovo del draft (già filtrato: mai più vecchio del precedente).
signal state_changed(state: Dictionary)
## Un pacchetto da scegliere dopo un'attesa (o il primo).
signal pack_ready()
## Avviso d'inattività: mancano `seconds` secondi alla scelta automatica (una volta per pacchetto).
signal idle_warning(seconds: int)
## Draft o sealed finito: `pool_ref` = `{source: "draft"|"sealed"|"run", id}` per la costruzione
## ("run" = draft di una run classificata, costruzione con `GET /api/ranked-draft/run/cards`).
signal completed(pool_ref: Dictionary)
## Sessione chiusa dal server o lasciata ("" quando la lascia l'utente).
signal ended(message: String)
## Un posto del pod è passato a un bot.
signal seat_released(message: String)
## Un'operazione non riuscita (testo già pronto).
signal failed(message: String)

const NOT_RUNNING := "This draft isn't running"
const NOT_IN := "You're not in this draft"
const FINAL_PICK := "Your last pack has been passed on, so that pick is final."

## Iniettabili (test). Senza `session` si usa l'autoload `Session`; `clock` = ms locali Unix.
var session: Node = null
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
var poll_secs := 12.0

var state: Dictionary = {}
var lobby_id := ""
var draft_id := ""
var on_side: Array[String] = []
var picking := false
var last_error := ""
var selected := ""
## Draft del pod di una run classificata (`rankedRun` dello stato o di `DRAFT_COMPLETE`, o da chi
## lo avvia): a fine draft il pool ha sorgente "run".
var ranked_run := false

var _active := false
var _pool: Dictionary = {}
var _socket: Node = null
var _poll: Timer
var _idle: Timer
var _refreshing := false
var _idle_warned_for := ""
var _gen := 0
## 404 consecutivi della rilettura: oltre `MAX_404` il draft non c'è più.
var _not_found := 0
## Deck già creati per un pool il cui claim non è riuscito ("source:id" → deckId): ripresi da
## qualunque schermata di costruzione, così il deck non si duplica.
var _pending_decks: Dictionary = {}
const MAX_404 := 3


func _ready() -> void:
	_poll = Timer.new()
	_poll.timeout.connect(_on_poll)
	add_child(_poll)
	_idle = Timer.new()
	_idle.wait_time = 1.0
	_idle.timeout.connect(check_idle)
	add_child(_idle)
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


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and _active:
		refresh()


func _on_signed_in(_user: Dictionary) -> void:
	_bind_socket(session.socket if "socket" in session else null)


func _on_signed_out() -> void:
	_close()
	_pool = {}
	_bind_socket(null)


func _bind_socket(s: Node) -> void:
	if _socket != null and is_instance_valid(_socket) and _socket.message.is_connected(_on_message):
		_socket.message.disconnect(_on_message)
	_socket = s
	if s != null and s.has_signal("message"):
		s.message.connect(_on_message)


func _cells() -> Object:
	return session.cell_api if session != null and "cell_api" in session else null


# --- sessione ------------------------------------------------------------------------------------

## Attiva la sessione del draft del tavolo `lid`. Senza `first` rilegge subito lo stato.
func begin(lid: String, first: Dictionary = {}, is_ranked_run: bool = false) -> void:
	if lid != lobby_id:
		_close()
		on_side = []
		ranked_run = false
	if is_ranked_run:
		ranked_run = true
	lobby_id = lid
	_active = true
	_pool = {}
	_poll.wait_time = poll_secs
	_poll.start()
	_idle.start()
	if first.is_empty():
		refresh()
	else:
		_apply(first)


## Rientro (da "Yours" o dopo un riavvio): rilegge lo stato e attiva la sessione. false se il
## draft non c'è più o non è nostro (`last_error`).
func resume_from_lobby(lid: String, is_ranked_run: bool = false) -> bool:
	var r: Dictionary = await LimitedCore.fetch_state(_cells(), lid)
	if not r["ok"]:
		last_error = _load_error(int(r["status"]), str(r["error"]))
		return false
	begin(lid, r["data"], is_ranked_run)
	return true


func is_active() -> bool:
	return _active


## Riferimento del pool da costruire (`{source, id}`), vuoto finché il draft non è finito.
func pool_ref() -> Dictionary:
	return _pool.duplicate()


## Secondi rimasti per scegliere (int) o null senza scadenza.
func seconds_left() -> Variant:
	if state.is_empty():
		return null
	return LimitedCore.seconds_left(state, clock.call())


## Pool salvato nella libreria: niente più da costruire.
func clear_pool() -> void:
	_pool = {}


static func _pool_key(ref: Dictionary) -> String:
	return "%s:%s" % [ref.get("source", ""), ref.get("id", "")]


## Deck già creato per il pool `ref` (claim da ripetere), "" se nessuno.
func pending_deck(ref: Dictionary) -> String:
	return str(_pending_decks.get(_pool_key(ref), ""))


func set_pending_deck(ref: Dictionary, deck_id: String) -> void:
	if deck_id == "":
		_pending_decks.erase(_pool_key(ref))
	else:
		_pending_decks[_pool_key(ref)] = deck_id


## Sealed avviato (o finito per chi non è host): il pool del tavolo è da costruire.
func begin_sealed(lid: String) -> void:
	var ref := {"source": "sealed", "id": lid}
	if _pool == ref:
		return
	_close()
	lobby_id = lid
	_pool = ref
	completed.emit(ref.duplicate())


func refresh() -> void:
	if _refreshing or lobby_id == "" or _cells() == null:
		return
	_refreshing = true
	var gen := _gen
	var r: Dictionary = await LimitedCore.fetch_state(_cells(), lobby_id)
	_refreshing = false
	if gen != _gen or not _active:
		return
	if r["ok"]:
		_not_found = 0
		_apply(r["data"])
		return
	var status := int(r["status"])
	last_error = _load_error(status, str(r["error"]))
	if status == 403:
		_end(tr(NOT_IN))
	elif status == 404:
		_not_found += 1
		if _not_found >= MAX_404:
			_end(tr(NOT_RUNNING))


func _load_error(status: int, fallback: String) -> String:
	if status == 404:
		return tr(NOT_RUNNING)
	if status == 403:
		return tr(NOT_IN)
	return fallback


func _on_poll() -> void:
	if _active:
		refresh()


## Applica uno stato (dal server o dal socket) se non è più vecchio dell'attuale.
func _apply(raw: Variant) -> void:
	var s: Variant = LimitedCore.parse_state(raw)
	if s == null:
		return
	if raw is Dictionary and raw.get("rankedRun", false) == true:
		ranked_run = true
	var prev: Variant = null if state.is_empty() else state
	if not LimitedCore.is_newer(prev, s):
		return
	s["received_ms"] = clock.call()
	var was_waiting := state.is_empty() or (state.get("pack", []) as Array).is_empty()
	var new_pack := _pack_key(s) != _pack_key(state)
	state = s
	draft_id = str(s["draftId"])
	if lobby_id == "":
		lobby_id = str(s.get("lobbyId", ""))
	if new_pack:
		selected = ""
	state_changed.emit(state)
	if was_waiting and not (s["pack"] as Array).is_empty() and new_pack:
		pack_ready.emit()
	if s.get("isComplete", false):
		_complete()
	else:
		check_idle()


func _pack_key(s: Dictionary) -> String:
	if s.is_empty() or (s.get("pack", []) as Array).is_empty():
		return ""
	return "%s:%s:%s" % [s.get("draftId", ""), s.get("packNumber", 0), s.get("pickNumber", 0)]


func _complete() -> void:
	if not _pool.is_empty():
		return
	_pool = {"source": "run" if ranked_run else "draft", "id": draft_id}
	_active = false
	_poll.stop()
	_idle.stop()
	completed.emit(_pool.duplicate())


## Chiude la sessione senza segnali.
func _close() -> void:
	_gen += 1
	_not_found = 0
	_active = false
	state = {}
	draft_id = ""
	picking = false
	selected = ""
	_idle_warned_for = ""
	if _poll != null:
		_poll.stop()
		_idle.stop()


func _end(message: String) -> void:
	_close()
	lobby_id = ""
	on_side = []
	ended.emit(message)


## Controlla l'avviso d'inattività (ogni secondo e a ogni stato).
func check_idle() -> void:
	if not _active or state.is_empty() or (state["pack"] as Array).is_empty():
		return
	var key := _pack_key(state)
	if key == _idle_warned_for:
		return
	var left: Variant = seconds_left()
	if left == null:
		return
	if int(left) <= LimitedCore.idle_warning_at(int(state.get("timerSeconds", 0))):
		_idle_warned_for = key
		idle_warning.emit(int(left))


# --- azioni --------------------------------------------------------------------------------------

## Sceglie `card_name`; una sola richiesta alla volta (le altre restituiscono false subito).
func pick(card_name: String) -> bool:
	if picking or not _active or state.is_empty() or state.get("isComplete", false):
		return false
	picking = true
	var gen := _gen
	var r: Dictionary = await LimitedCore.pick(_cells(), draft_id, card_name)
	if gen != _gen:
		return false
	picking = false
	if not r["ok"]:
		last_error = str(r["error"])
		failed.emit(last_error)
		return false
	_apply(r["data"])
	return true


## Selezione provvisoria (la carta che il server sceglie allo scadere del tempo).
func select(card_name: String) -> void:
	selected = card_name
	if _active and draft_id != "":
		LimitedCore.select(_cells(), draft_id, card_name)


func undo() -> bool:
	if not _active:
		return false
	var r: Dictionary = await LimitedCore.undo(_cells(), draft_id)
	if r["ok"]:
		_apply(r["data"])
		return true
	var data: Variant = r["data"]
	if data is Dictionary and str(data.get("error", "")) == "pack-already-passed":
		last_error = tr(FINAL_PICK)
	else:
		last_error = str(r["error"])
	failed.emit(last_error)
	return false


func leave() -> bool:
	if draft_id == "":
		return false
	var r: Dictionary = await LimitedCore.leave(_cells(), draft_id)
	if not r["ok"]:
		last_error = str(r["error"])
		failed.emit(last_error)
		return false
	_end("")
	return true


## Sposta una copia di `card` tra le scelte e "On the side".
func move_to_side(card: String, on: bool) -> void:
	if on:
		on_side.append(card)
	else:
		on_side.erase(card)


# --- socket --------------------------------------------------------------------------------------

func _on_message(type: String, payload: Dictionary) -> void:
	match type:
		"DRAFT_PACK":
			if not _active:
				var lid := str(payload.get("lobbyId", ""))
				if lid == "" or LimitedCore.parse_state(payload) == null:
					return
				begin(lid, payload)
			else:
				_apply(payload)
		"DRAFT_COMPLETE":
			if str(payload.get("format", "")) == "sealed":
				var lid := str(payload.get("lobbyId", ""))
				if lid != "":
					begin_sealed(lid)
			elif draft_id != "" and str(payload.get("draftId", "")) == draft_id:
				if payload.get("rankedRun", false) == true:
					ranked_run = true
				_complete()
		"LISTS_CHANGED":
			if _active and "activeDrafts" in (payload.get("lists", []) as Array):
				refresh()
		"DRAFT_SEAT_RELEASED":
			if not _active:
				return
			var who := str(payload.get("name", ""))
			var msg := tr("%s was removed for missing picks. A bot picks for their seat now.") if str(payload.get("reason", "")) == "idle" \
					else tr("%s left the draft. A bot picks for their seat now.")
			seat_released.emit(msg % who)
		"DRAFT_KICKED":
			if _active:
				_end(tr("You were removed from this draft"))
		"LOBBY_CLOSED":
			if _active and str(payload.get("lobbyId", "")) == lobby_id and str(payload.get("reason", "")) == "draft_abandoned":
				_end(tr("This draft was closed"))
		"DRAFT_IDLE_WARNING":
			if _active and _idle_warned_for != _pack_key(state):
				_idle_warned_for = _pack_key(state)
				var left: Variant = seconds_left()
				idle_warning.emit(int(left) if left != null else 0)
