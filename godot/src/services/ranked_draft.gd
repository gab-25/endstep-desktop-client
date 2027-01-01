extends Node
## Autoload `RankedDraft`: l'hub del draft classificato (`GET /api/ranked-draft`) sempre letto in
## background, così le conferme del pod e della partita (60 s) arrivano anche fuori dalla
## schermata Limited. La schermata è solo vista; la shell mostra toast e fa i passaggi dai segnali.
##
## Ritmo: 3 s con qualcosa in corso (pod, conferma, ricerca, draft, chiusura, partita), anche a
## finestra ridotta a icona; 30 s solo con la schermata Limited aperta e la finestra visibile;
## altrimenti nessuna rilettura periodica (solo all'accesso, alla riconnessione, al ritorno del
## fuoco, alle notifiche `ranked_draft_*` e dopo ogni azione). Regole in `RankedCore` (Rust).

signal changed()
## Conferma nuova e aperta (pod o partita), una volta per `kind` + `expiresAt`.
signal ready_check(check: Dictionary)
## La conferma aperta non c'è più (data, scaduta o sparita).
signal ready_check_ended()
## Da aprire, una volta per id: `"draft"` con il `podLobbyId`, `"match"` con il `matchId`.
signal open_requested(what: String, id: String)
## Testo da mostrare fuori dalla schermata (notifiche del server).
signal notice(text: String)
## Un'azione non riuscita (testo già pronto).
signal failed(message: String)

## Fine di una lettura dell'hub (interno: attesa di `_finish`).
signal _refreshed()

const NOTIFICATION_KINDS := ["ranked_draft_ready", "ranked_draft_missed"]

## Iniettabili (test). Senza `session` si usa l'autoload `Session`; `clock` = ms Unix.
var session: Node = null
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
var window_hidden: Callable = func() -> bool:
	return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED
var fast_secs := 3.0
var slow_secs := 30.0

var hub: Dictionary = {}
var kind := ""
var view := ""
var busy := false
var loaded := false
var last_error := ""
## true se l'ultima lettura dell'hub non è riuscita ("Ranked could not be read.").
var read_failed := false

var _poll: Timer
var _socket: Node = null
var _watching := false
var _gen := 0
var _refreshing := false
var _again := false
var _opened: Dictionary = {}
var _check_key := ""
## `matchDbId` → `matchId` risolti (o "" se in corso / non trovato).
var _resolved: Dictionary = {}
var _cards: Dictionary = {}


func _ready() -> void:
	_poll = Timer.new()
	_poll.one_shot = false
	_poll.timeout.connect(_on_poll)
	add_child(_poll)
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
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and _signed():
		refresh()


func _signed() -> bool:
	return session != null and "user" in session and not (session.user as Dictionary).is_empty()


func _on_signed_in(_user: Dictionary) -> void:
	_bind_socket(session.socket if "socket" in session else null)
	refresh()


func _on_signed_out() -> void:
	_gen += 1
	_bind_socket(null)
	hub = {}
	kind = ""
	view = ""
	busy = false
	loaded = false
	read_failed = false
	last_error = ""
	_opened.clear()
	_resolved.clear()
	_cards.clear()
	_refreshing = false
	_again = false
	if _check_key != "":
		_check_key = ""
		ready_check_ended.emit()
	if _poll != null:
		_poll.stop()
	changed.emit()


func _bind_socket(s: Node) -> void:
	if _socket != null and is_instance_valid(_socket):
		if _socket.message.is_connected(_on_message):
			_socket.message.disconnect(_on_message)
		if _socket.has_signal("ready_changed") and _socket.ready_changed.is_connected(_on_ready_changed):
			_socket.ready_changed.disconnect(_on_ready_changed)
	_socket = s
	if s == null:
		return
	if s.has_signal("message"):
		s.message.connect(_on_message)
	if s.has_signal("ready_changed"):
		s.ready_changed.connect(_on_ready_changed)


func _on_ready_changed(is_ready: bool) -> void:
	if is_ready:
		refresh()


func _on_message(type: String, payload: Dictionary) -> void:
	if type != "NOTIFICATION" or not str(payload.get("kind", "")) in NOTIFICATION_KINDS:
		return
	var text := str(payload.get("title", ""))
	if text == "":
		text = str(payload.get("body", ""))
	if text != "":
		notice.emit(text)
	refresh()


func _on_poll() -> void:
	refresh()


# --- lettura -------------------------------------------------------------------------------------

## Rilegge l'hub; una lettura alla volta (una chiamata durante la lettura ne chiede un'altra dopo).
func refresh() -> void:
	if not _signed():
		return
	if _refreshing:
		_again = true
		return
	_refreshing = true
	var gen := _gen
	var r: Dictionary = await RankedCore.hub(session.api)
	if gen != _gen:
		return
	_refreshing = false
	if r["ok"] and r["data"] is Dictionary:
		read_failed = false
		_set_hub(r["data"])
	else:
		read_failed = true
		last_error = str(r["error"])
		changed.emit()
		_schedule()
	_refreshed.emit()
	if _again:
		_again = false
		refresh()


func _set_hub(h: Dictionary) -> void:
	hub = h
	kind = RankedCore.page_state(hub)
	view = RankedCore.page_view(hub)
	loaded = true
	_check_ready()
	_check_open()
	changed.emit()
	_schedule()


## La schermata Limited è aperta: ritmo di 30 s anche senza niente in corso.
func set_watching(on: bool) -> void:
	_watching = on
	_schedule()
	if on and _signed() and not loaded:
		refresh()


func _schedule() -> void:
	if _poll == null:
		return
	var secs := 0.0
	if _signed() and loaded:
		if RankedCore.poll_seconds(hub) <= 3:
			secs = fast_secs
		elif _watching and not window_hidden.call():
			secs = slow_secs
	elif _signed() and read_failed:
		# Prima lettura non riuscita: si riprova (una conferma in corso non deve perdersi).
		secs = slow_secs
	if secs <= 0.0:
		_poll.stop()
	elif _poll.is_stopped() or not is_equal_approx(_poll.wait_time, secs):
		_poll.wait_time = secs
		_poll.start()


func _check_ready() -> void:
	var rc: Dictionary = RankedCore.open_ready_check(hub, clock.call())
	if rc.is_empty():
		if _check_key != "":
			_check_key = ""
			ready_check_ended.emit()
		return
	var key := "%s|%s" % [rc.get("kind", ""), rc.get("expiresAt", "")]
	if key != _check_key:
		_check_key = key
		ready_check.emit(rc)


func _run() -> Dictionary:
	var run: Variant = hub.get("run")
	return run if run is Dictionary else {}


func _check_open() -> void:
	var run := _run()
	if run.is_empty():
		return
	var lid := str(run.get("podLobbyId", "")) if run.get("podLobbyId") != null else ""
	if str(run.get("status", "")) == "drafting" and lid != "":
		_open_once("draft", lid)
	var slot: Dictionary = RankedCore.live_slot(run)
	if slot.is_empty():
		return
	if str(slot["match_id"]) != "":
		_open_once("match", str(slot["match_id"]))
	elif str(slot["db_id"]) != "":
		_resolve(str(slot["db_id"]))


func _resolve(db_id: String) -> void:
	if _resolved.has(db_id):
		return
	_resolved[db_id] = ""
	var gen := _gen
	var r: Dictionary = await RankedCore.match_id_for(session.api, db_id)
	if gen != _gen:
		return
	if not r["ok"] or str(r["data"]) == "":
		# Non ancora elencata (o lettura fallita): ci riprova la prossima rilettura dell'hub.
		_resolved.erase(db_id)
		return
	_resolved[db_id] = str(r["data"])
	_open_once("match", str(r["data"]))


func _open_once(what: String, id: String) -> void:
	var key := what + ":" + id
	if _opened.has(key):
		return
	_opened[key] = true
	open_requested.emit(what, id)


## Dimentica che `id` è già stato aperto (test).
func forget_opened(id: String) -> void:
	for k in _opened.keys():
		if str(k).ends_with(":" + id):
			_opened.erase(k)


## true se `lobby_id` è il tavolo del draft della run aperta.
func is_run_draft(lobby_id: String) -> bool:
	var run := _run()
	return lobby_id != "" and not run.is_empty() and str(run.get("podLobbyId", "")) == lobby_id


## true se `match_id` è una partita della run aperta.
func is_run_match(match_id: String) -> bool:
	if match_id == "":
		return false
	if match_id in _resolved.values():
		return true
	var slots: Variant = _run().get("slots", [])
	if not slots is Array:
		return false
	for s in slots:
		if s is Dictionary and str(s.get("matchId", "")) == match_id:
			return true
	return false


## `matchId` della partita in corso della run ("" se nessuna o non ancora risolta).
func live_match_id() -> String:
	var slot: Dictionary = RankedCore.live_slot(_run())
	if slot.is_empty():
		return ""
	if str(slot["match_id"]) != "":
		return str(slot["match_id"])
	return str(_resolved.get(str(slot["db_id"]), ""))


## Carte del prodotto (`{productId, name, cards}`), lette una volta; `{}` se non si leggono.
func product_cards(id: String) -> Dictionary:
	if _cards.has(id):
		return _cards[id]
	if not _signed():
		return {}
	var r: Dictionary = await RankedCore.product_cards(session.api, id)
	if not r["ok"] or not r["data"] is Dictionary:
		return {}
	_cards[id] = r["data"]
	return r["data"]


# --- azioni --------------------------------------------------------------------------------------

func join_pod(product_id: String) -> bool:
	return _act(func() -> Signal: return RankedCore.join_pod(session.api, product_id), false)


func leave_pod() -> bool:
	return _act(func() -> Signal: return RankedCore.leave_pod(session.api), false)


func start_sealed(product_id: String) -> bool:
	return _act(func() -> Signal: return RankedCore.start_sealed(session.api, product_id), true)


func confirm() -> bool:
	return _act(func() -> Signal: return RankedCore.confirm(session.api), false)


## `rating_range`: null (il più vicino per primo) o un intero tra `rules.ratingRange.min` e `max`.
func find_match(rating_range: Variant) -> bool:
	return _act(func() -> Signal: return RankedCore.find_match(session.api, rating_range), true)


func stop_looking() -> bool:
	return _act(func() -> Signal: return RankedCore.stop_looking(session.api), true)


func leave_run() -> bool:
	return _act(func() -> Signal: return RankedCore.leave_run(session.api), true)


## Un'azione alla volta: false (senza richiesta) se un'altra è in volo o non c'è sessione.
func _act(call: Callable, with_run: bool) -> bool:
	if busy or not _signed():
		return false
	busy = true
	last_error = ""
	changed.emit()
	_finish(call, with_run)
	return true


func _finish(call: Callable, with_run: bool) -> void:
	var gen := _gen
	var r: Dictionary = await call.call()
	if gen != _gen:
		return
	if r["ok"]:
		var data: Variant = r["data"]
		if with_run and data is Dictionary and not (data as Dictionary).is_empty():
			_set_hub(RankedCore.apply_run(hub, data))
	else:
		last_error = str(r["error"])
		failed.emit(last_error)
	# `busy` resta vero fino alla rilettura: il pulsante non si riaccende con lo stato vecchio.
	refresh()
	while _refreshing or _again:
		# Segnale del servizio: se il servizio sparisce, l'attesa sparisce con lui.
		await _refreshed
		if gen != _gen:
			return
	busy = false
	changed.emit()
