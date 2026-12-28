class_name MatchService
extends GameFeed
## Partita dal vivo sui socket della fase 1: GAME_ATTACH sul socket principale, ticket,
## socket di partita con ATTACH. I dati di gioco si prendono solo dal socket di partita
## (il principale li ritrasmette: sarebbero duplicati), tranne nella modalità "solo
## principale" (come il sito, dopo i rifiuti del ticket). Nessuna azione viene mai reinviata.

## Azioni senza promptVersion.
const EXEMPT := ["SET_PHASE_STOPS", "SET_AUTO_YIELDS", "CONCEDE", "CONCEDE_MATCH"]
## Azioni che vanno sempre sul socket principale: dal vivo (Task 18) sul socket di partita ricevono
## ACTION_ERROR `not_direct` (CONCEDE e CONCEDE_MATCH hanno le loro funzioni).
const VIA_MAIN := ["SIDEBOARD_SUBMIT"]
const RESYNC_INTERVAL_MS := 5500
const MAX_REFUSALS := 3
const MAX_RECONNECTS := 5

var status: String = "connecting"
var match_id: String = ""
var cell_origin: String = "" # se vuoto, quello del socket principale
var jar: CookieJar = null
var user_name: String = "" # nome utente per ricavare il posto, se audience non è un numero
var retry_delay: float = 1.0
var ticket_timeout: float = 10.0
## Attesa massima del socket principale (o del primo stato in modalità solo principale).
var main_wait_timeout: float = 60.0
var main_poll_interval: float = 1.0
var audience: String = ""
var acts: bool = false
## Spettatore (`spectate`): nessuna azione, nessuna richiesta, posto -1.
var spectating: bool = false
## Per `spectate`: POST /api/matches/{id}/spectate e /spectate/leave. Iniettabile.
var api: ApiClient = null
## Callable() -> GameSocket
var game_socket_factory: Callable = _default_socket

var _main: Object = null # qualunque oggetto con send(type, payload) e segnale message
var _game: GameSocket = null
var _last_seq: int = -1
var _awaiting_ticket := false
var _waiting_main := false
var _main_wait_id := 0
var _main_only := false
var _main_state_seen := false
var _last_action_pv := -1 # promptVersion dell'ultima azione inviata, -1 se esente o nessuna
var _attach_gen := 0
var _session := 0
var _refusals := 0
var _failed_reconnects := 0
var _ended := false
var _seen_seq: Dictionary = {}
var _left := false
var _last_resync := -1
## Ritardo casuale massimo prima del PING di risincronizzazione (ms); 0 nei test.
var resync_jitter_ms := 500


## `main_socket`: EndstepSocket o equivalente. `factory`: se valida sostituisce la creazione
## del GameSocket (test).
func configure(main_socket: Object, factory: Callable = Callable()) -> void:
	_disconnect_main()
	_main = main_socket
	if _main.has_signal("envelope_received"):
		_main.envelope_received.connect(_on_main_envelope)
	else:
		_main.message.connect(_on_main_message)
	if _main.has_signal("ready_changed"):
		_main.ready_changed.connect(_on_main_ready)
	if factory.is_valid():
		game_socket_factory = factory


func _disconnect_main() -> void:
	if _main == null:
		return
	if _main.message.is_connected(_on_main_message):
		_main.message.disconnect(_on_main_message)
	if _main.has_signal("envelope_received") and _main.envelope_received.is_connected(_on_main_envelope):
		_main.envelope_received.disconnect(_on_main_envelope)
	if _main.has_signal("ready_changed") and _main.ready_changed.is_connected(_on_main_ready):
		_main.ready_changed.disconnect(_on_main_ready)


func _exit_tree() -> void:
	_session += 1
	_attach_gen += 1
	if spectating and not _left and api != null and match_id != "":
		_left = true
		api.request(HTTPClient.METHOD_POST, "/api/matches/%s/spectate/leave" % match_id.uri_encode())
	_drop_game()
	_disconnect_main()


func attach(id: String) -> void:
	_session += 1
	_attach_gen += 1
	_drop_game()
	match_id = id
	_ended = false
	_main_only = false
	_waiting_main = false
	_awaiting_ticket = false
	_refusals = 0
	_failed_reconnects = 0
	_last_seq = -1
	_seen_seq.clear()
	local_seat = -1
	acts = false
	audience = ""
	end_reason = ""
	state = null
	prompt = null
	can_act = false
	spectating = false
	_set_status("connecting")
	_request_ticket()


## Guarda la partita `id` senza giocarla. Flusso dal bundle del sito (non provato dal vivo, vedi la
## mappa API): POST /api/matches/{id}/spectate risponde con lo stato attuale e gli spettatori,
## poi GAME_STATE / GAME_EVENT / GAME_DELTA arrivano sul socket principale (con matchId) fino a
## SPECTATE_ENDED o GAME_OVER. All'uscita si chiama POST /spectate/leave.
func spectate(id: String) -> void:
	_session += 1
	_attach_gen += 1
	_drop_game()
	match_id = id
	spectating = true
	_left = false
	_ended = false
	_main_only = true
	_main_state_seen = false
	_waiting_main = false
	_awaiting_ticket = false
	_last_seq = -1
	_seen_seq.clear()
	local_seat = -1
	acts = false
	audience = ""
	end_reason = ""
	state = null
	prompt = null
	can_act = false
	_set_status("connecting")
	_join_spectate()


func _join_spectate() -> void:
	if api == null:
		_end_with_error("Visione non disponibile")
		return
	_session += 1
	var session := _session
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST,
			"/api/matches/%s/spectate" % match_id.uri_encode())
	if _left:
		# Uscito mentre il POST era in corso: il server ci ha comunque iscritti, si esce di nuovo.
		if r != null and r.ok:
			api.request(HTTPClient.METHOD_POST, "/api/matches/%s/spectate/leave" % match_id.uri_encode())
		return
	if session != _session or _ended or not spectating:
		return
	if r == null or not r.ok:
		var gone := r != null and (r.status == 404 or r.status == 410)
		_end_with_error("Partita non trovata o già finita" if gone
				else "Non puoi guardare questa partita" if r != null and r.status == 403
				else "Visione non riuscita")
		return
	var st: Variant = r.data.get("state") if r.data is Dictionary else null
	var gs: GameState = GameState.from_dict(st) if st is Dictionary else null
	if gs == null:
		_end_with_error("Visione non riuscita")
		return
	# Dopo il POST la base è `stateSeq` (0 se manca), come il sito. Dal vivo (Task 18) sta accanto
	# a `state` nella risposta; dentro lo stato solo come ripiego.
	_apply_state(gs, Card.to_int(r.data.get("stateSeq", gs.raw.get("stateSeq")), 0), true)
	_set_status("live")


## `seq`: seq dell'involucro del GAME_DELTA (-1 se assente).
func _on_delta(p: Dictionary, seq: int = -1) -> void:
	if seq >= 0 and seq <= _last_seq:
		return # vecchio o duplicato: ignorato senza PING, come il sito
	if state == null:
		_request_resync("delta_gap")
		return
	# Come il sito: vale solo se parte dallo stato che abbiamo; altrimenti si chiede lo stato.
	if Card.to_int(p.get("baseSeq"), -2) != _last_seq:
		_request_resync("base")
		return
	var next: Variant = GameDelta.apply(state.raw, p)
	var gs: GameState = GameState.from_dict(next) if next is Dictionary else null
	if gs == null:
		_request_resync("apply")
		return
	_apply_state(gs, seq, false)


## PING {matchId, seq, cause} sul socket principale, al massimo uno ogni RESYNC_INTERVAL_MS, con
## un ritardo casuale di 0..resync_jitter_ms (0 = subito).
func _request_resync(cause: String) -> void:
	var now := Time.get_ticks_msec()
	if _last_resync >= 0 and now - _last_resync < RESYNC_INTERVAL_MS:
		return
	_last_resync = now
	if resync_jitter_ms > 0 and is_inside_tree():
		var session := _session
		await get_tree().create_timer(randf() * resync_jitter_ms / 1000.0).timeout
		if session != _session or _ended:
			return
	if _main != null:
		_main.send("PING", {"matchId": match_id, "seq": _last_seq, "cause": cause})


## Sul socket principale, come il sito (dal vivo, Task 18: sul socket di partita il server risponde
## ACTION_ERROR `not_direct`). false se non inviato o partita già finita.
func concede_game() -> bool:
	if _ended or _main == null or spectating:
		return false
	var n := 1
	if state != null and state.raw.get("matchScore") is Dictionary:
		n = Card.to_int(state.raw["matchScore"].get("gameNumber"), 1)
	_last_action_pv = -1
	var env := Messages.game_action(match_id, GameActions.concede(n))
	return _main.send(env["type"], env["payload"])


## Sul socket principale, come il sito. false se non inviato o partita già finita.
func concede_match() -> bool:
	if _ended or _main == null or spectating:
		return false
	var env := Messages.game_action(match_id, {"type": "CONCEDE_MATCH"})
	return _main.send(env["type"], env["payload"])


func set_phase_stops(my_turn: Array, opp_turn: Array, auto_pass_until: Dictionary = {"mode": "none"}) -> void:
	_dispatch({"type": "SET_PHASE_STOPS", "phaseStopsMyTurn": my_turn,
		"phaseStopsOppTurn": opp_turn, "autoPassUntil": auto_pass_until}, false)


func send_action(action: Dictionary) -> bool:
	if spectating:
		return false
	var t := str(action.get("type", ""))
	if EXEMPT.has(t):
		return _dispatch(action, false)
	if prompt == null:
		action_rejected.emit("Nessuna richiesta in corso")
		return false
	if not can_act:
		return false # già inviata una risposta a questa richiesta, o riconnessione in corso
	var ok := _dispatch(action, true)
	if ok:
		can_act = false
	return ok


# --- invio ---------------------------------------------------------------------

func _dispatch(action: Dictionary, with_version: bool) -> bool:
	if spectating:
		return false
	var pv := prompt.prompt_version if (with_version and prompt != null) else -1
	_last_action_pv = pv
	var ok := _route(Messages.game_action(match_id, action, pv))
	if not ok:
		_last_action_pv = -1
	return ok


func _route(env: Dictionary) -> bool:
	if _main_only or VIA_MAIN.has(str(env["payload"].get("type", ""))):
		return _main.send(env["type"], env["payload"])
	# Come il sito: sul socket di partita solo se ATTACHED dice acts true, altrimenti sul principale.
	# Con acts true e socket assente (riconnessione) non si ripiega sul principale.
	if acts:
		return _game != null and _game.send_action(env)
	return _main.send(env["type"], env["payload"])


# --- aggancio --------------------------------------------------------------------

func _request_ticket() -> void:
	_attach_gen += 1
	var gen := _attach_gen
	_awaiting_ticket = true
	if not _main.send("GAME_ATTACH", Messages.game_attach(match_id)["payload"]):
		# Socket principale non pronto (calo breve): non è un rifiuto, si attende.
		_awaiting_ticket = false
		_wait_for_main()
		return
	_waiting_main = false
	if ticket_timeout > 0.0 and is_inside_tree():
		get_tree().create_timer(ticket_timeout).timeout.connect(func() -> void:
			if gen == _attach_gen and _awaiting_ticket:
				_awaiting_ticket = false
				_attach_failed("nessun ticket"))


func _wait_for_main() -> void:
	if not is_inside_tree():
		return
	var session := _session
	if not _waiting_main: # nuovo episodio: un solo timeout complessivo
		_waiting_main = true
		_main_wait_id += 1
		var id := _main_wait_id
		get_tree().create_timer(main_wait_timeout).timeout.connect(func() -> void:
			if id == _main_wait_id and session == _session and _waiting_main and not _ended:
				_waiting_main = false
				_end_with_error("Socket principale non raggiungibile"))
	if not _main.has_signal("ready_changed"):
		_poll_main(session)


func _poll_main(session: int) -> void:
	await get_tree().create_timer(main_poll_interval).timeout
	if session == _session and _waiting_main and not _ended:
		_request_ticket() # se il principale è ancora giù, rientra in _wait_for_main


func _on_main_ready(is_ready: bool) -> void:
	if spectating and not _ended:
		if is_ready:
			if status == "reconnecting":
				_join_spectate()
		else:
			_set_status("reconnecting")
		return
	if is_ready and _waiting_main and not _ended:
		_request_ticket()


func _on_main_envelope(msg: Dictionary) -> void:
	var payload: Dictionary = msg.get("payload") if msg.get("payload") is Dictionary else {}
	_handle_main(str(msg.get("type", "")), payload, str(msg.get("matchId", payload.get("matchId", ""))),
			Card.to_int(msg.get("seq"), -1))


## Senza il segnale dell'involucro: il matchId si cerca solo nel payload.
func _on_main_message(type: String, payload: Dictionary) -> void:
	_handle_main(type, payload, str(payload.get("matchId", "")))


## `id`: matchId dell'involucro o del payload ("" se assente). Gli id diversi si scartano;
## in modalità solo principale si scartano anche i messaggi senza id.
func _handle_main(type: String, payload: Dictionary, id: String, seq: int = -1) -> void:
	if id != "" and id != match_id:
		return
	if _main_only and id == "" and type in ["GAME_STATE", "GAME_EVENT", "GAME_DELTA", "ACTION_ERROR", "GAME_OVER"]:
		return
	match type:
		"GAME_ATTACH_TICKET":
			if _awaiting_ticket and id == match_id:
				_awaiting_ticket = false
				_on_ticket(payload)
		"GAME_OVER":
			# CONCEDE_MATCH: la fine arriva sul principale. I GAME_OVER di gara no.
			if not _ended and _is_match_over(payload):
				_finish_match(payload)
		"ACTION_ERROR":
			if _main_only or not acts:
				_on_action_error(payload)
		"SPECTATE_ENDED":
			if spectating and not _ended:
				_end_with_error("La partita è terminata")
		"GAME_DELTA":
			if spectating or _main_only:
				_on_delta(payload, seq)
		"GAME_STATE":
			if _main_only:
				if seq >= 0 and state != null and seq <= _last_seq:
					return
				var gs := GameState.from_dict(payload)
				if gs != null:
					_apply_state(gs, seq, true)
		"GAME_EVENT":
			if _main_only:
				_on_event(payload)
		# Altrimenti il flusso di gioco del principale è un duplicato: ignorato.


func _on_ticket(p: Dictionary) -> void:
	if p.has("refused"):
		_attach_failed("rifiutato: " + str(p["refused"]))
		return
	var path := str(p.get("path", ""))
	var ticket := str(p.get("ticket", ""))
	if path == "" or ticket == "":
		_attach_failed("ticket incompleto")
		return
	_open_game(path, ticket)


## Rifiuto o ticket mancante: attende e ripete GAME_ATTACH, al massimo MAX_REFUSALS volte,
## poi passa alla modalità solo principale.
func _attach_failed(why: String) -> void:
	if _ended:
		return
	_refusals += 1
	Log.warn("match: GAME_ATTACH fallito (%s), tentativo %d" % [why, _refusals])
	if _refusals > MAX_REFUSALS:
		_enter_main_only()
		return
	var session := _session
	await _delay()
	if session == _session and not _ended and is_inside_tree():
		_request_ticket()


func _enter_main_only() -> void:
	Log.warn("match: modalità solo socket principale")
	_drop_game()
	_main_only = true
	_last_seq = -1 # altra sorgente, altra numerazione dei seq
	_main_state_seen = false
	acts = false
	var session := _session
	if is_inside_tree():
		get_tree().create_timer(main_wait_timeout).timeout.connect(func() -> void:
			if session == _session and _main_only and not _main_state_seen and not _ended:
				_end_with_error("Nessuno stato dal socket principale"))


func _delay() -> void:
	if retry_delay > 0.0 and is_inside_tree():
		await get_tree().create_timer(retry_delay).timeout


func _open_game(path: String, ticket: String) -> void:
	_drop_game()
	_game = game_socket_factory.call()
	if _game.get_parent() == null:
		add_child(_game)
	_game.attached.connect(_on_attached)
	_game.state_received.connect(_on_state)
	_game.event_received.connect(_on_event)
	_game.action_error.connect(_on_action_error)
	_game.game_over.connect(_on_game_over)
	_game.closed.connect(_on_game_closed.bind(_game))
	var origin := cell_origin
	if origin == "" and _main != null:
		origin = str(_main.get("cell_origin"))
	_game.open(origin, path, ticket, _last_seq)


func _drop_game() -> void:
	if _game != null:
		var g := _game
		_game = null
		g.close()
		g.queue_free()


func _on_attached(info: Dictionary) -> void:
	audience = str(info.get("audience", ""))
	acts = info.get("acts") == true
	_refusals = 0
	_failed_reconnects = 0
	if audience.is_valid_int():
		local_seat = int(audience)
	_set_status("live")


func _on_state(gs: GameState) -> void:
	var seq := _game.last_seq if _game != null else -1
	if seq >= 0 and state != null and seq <= _last_seq:
		return
	_apply_state(gs, seq, true)


## `seq`: seq dell'involucro (o stateSeq dopo il POST di spectate). `full`: stato completo, non delta.
func _apply_state(gs: GameState, seq: int, full := true) -> void:
	state = gs
	if seq >= 0: # senza seq nell'involucro resta quello di prima (mai sequenceNumber)
		_last_seq = seq
	if full:
		_last_resync = -1
	if local_seat < 0 and user_name != "" and not spectating:
		for i in gs.players.size():
			if gs.players[i].name == user_name:
				local_seat = i
	if _main_only:
		_main_state_seen = true
	if _main_only and status != "live":
		_set_status("live")
	var old := prompt
	prompt = null if spectating else gs.pending_action
	can_act = prompt != null and local_seat >= 0 and not spectating
	state_changed.emit(gs)
	if _prompt_differs(old, prompt):
		prompt_changed.emit(prompt)


## Dopo un riaggancio il server può ripetere eventi già visti: si scartano per sequenceNumber.
func _on_event(e: Dictionary) -> void:
	if e.has("sequenceNumber"):
		var k := Card.to_int(e["sequenceNumber"])
		if _seen_seq.has(k):
			return
		if e.get("type") == "GAME_STARTED":
			_seen_seq.clear()
		_seen_seq[k] = true
	elif e.get("type") == "GAME_STARTED":
		_seen_seq.clear()
	event_received.emit(e)


static func _prompt_differs(a: PendingAction, b: PendingAction) -> bool:
	if a == null or b == null:
		return a != b
	return a.type != b.type or a.prompt_version != b.prompt_version or a.message != b.message


func _on_action_error(payload: Dictionary) -> void:
	var msg := str(payload.get("message", payload.get("error", "Azione respinta")))
	if payload.get("retryOnMain") == true:
		# Dal vivo (Task 18): `act_expired` (gara 2 di un al meglio di 3) o `not_direct` (sideboard)
		# sul socket di partita. L'azione non è stata applicata e non si reinvia. Da qui si usa solo
		# il principale (azioni e stato, che il principale porta comunque con il matchId): con il
		# socket di partita non più "diretto" la partita si bloccava.
		if not _main_only:
			_enter_main_only()
		acts = false
		if not payload.has("message"):
			msg = "Azione non accettata: riprova."
	# Riattiva solo se l'ultima azione rispondeva alla richiesta corrente.
	if prompt != null and local_seat >= 0 and _last_action_pv >= 0 and _last_action_pv == prompt.prompt_version:
		can_act = true
	action_rejected.emit(msg)


func _on_game_over(payload: Dictionary) -> void:
	if _ended:
		return
	if _is_match_over(payload):
		_finish_match(payload)
	# altrimenti: sideboard o gara successiva, il match continua.


static func _is_match_over(p: Dictionary) -> bool:
	return p.get("matchScore") is Dictionary and p["matchScore"].get("isMatchOver") == true


func _finish_match(info: Dictionary) -> void:
	_ended = true
	can_act = false
	end_reason = ""
	game_over.emit(info)
	_set_status("ended")
	_drop_game()


func _on_game_closed(_reason: String, sock: GameSocket) -> void:
	if sock != _game or _ended:
		return
	_game = null
	sock.queue_free()
	_failed_reconnects += 1
	if _failed_reconnects > MAX_RECONNECTS:
		_end_with_error("Connessione alla partita persa")
		return
	can_act = false
	_set_status("reconnecting")
	_refusals = 0
	var session := _session
	await _delay()
	if session == _session and not _ended and is_inside_tree() and status == "reconnecting":
		_request_ticket()


func _end_with_error(msg: String) -> void:
	_ended = true
	can_act = false
	end_reason = msg
	_set_status("ended")
	_drop_game()


func _set_status(s: String) -> void:
	if status == s and s != "connecting":
		return
	status = s
	connection_changed.emit(s)


func _default_socket() -> GameSocket:
	var g := GameSocket.new()
	g.jar = jar
	return g
