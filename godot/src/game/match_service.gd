class_name MatchService
extends GameFeed
## Partita dal vivo sui socket della fase 1: GAME_ATTACH sul socket principale, ticket,
## socket di partita con ATTACH. I dati di gioco si prendono solo dal socket di partita
## (il principale li ritrasmette: sarebbero duplicati), tranne nella modalità "solo
## principale" (come il sito, dopo i rifiuti del ticket). Nessuna azione viene mai reinviata: se la
## connessione cade con una risposta in volo e dopo il riaggancio arriva uno stato con la stessa
## richiesta, la risposta è andata persa e la richiesta si riattiva (`prompt_changed` di nuovo).

## Azioni senza promptVersion.
const EXEMPT := ["SET_PHASE_STOPS", "SET_AUTO_YIELDS", "CONCEDE", "CONCEDE_MATCH"]
## Azioni che vanno sempre sul socket principale, come il sito (`useWebSocket-*.js`, insieme `Ne`):
## sul socket di partita ricevono ACTION_ERROR `not_direct` (visto dal vivo, Task 18).
const VIA_MAIN := ["CONCEDE", "CONCEDE_MATCH", "SIDEBOARD_SUBMIT", "SIDEBOARD_WITHDRAW", "CHEAT"]
## Codici di ACTION_ERROR del socket di partita che tolgono il diritto di agire da lì (sito: `Pe`).
const ACTS_LOST := ["not_allowed", "act_expired", "not_here", "not_direct"]
## Testo di action_rejected per un ACTION_ERROR con retryOnMain (l'azione non è stata applicata).
const MSG_RETRY_ON_MAIN := "The game connection was renewed: make your choice again"
const RESYNC_INTERVAL_MS := 5500
## RESYNC sul socket di partita: al massimo uno ogni 3 s; dopo 3 senza stato completo il sito
## chiude il socket (malformed) e resta sul principale.
const GAME_RESYNC_MAX_TRIES := 3
## Codice di chiusura del socket di partita a fine partita (sito: `gameEnded`).
const CLOSE_GAME_ENDED := 1001
const CLOSE_NORMAL := 1000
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
## Rinnovo del diritto di agire dal socket di partita (sito: `je` = 60 s): GAME_ATTACH sul principale,
## ticket al socket di partita con REFRESH, risposta REFRESHED {acts}. 0 = disattivato.
var acts_refresh_interval: float = 60.0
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
var _spec: SpectateSession = null # ingresso e uscita dello spettatore
## Risposta inviata (con promptVersion) senza ancora uno stato dopo; persa se nel frattempo è
## caduta la connessione da cui è partita.
var _action_unconfirmed := false
var _action_lost := false
## PING "action_lost" in attesa nel solo principale: la risposta vale anche con lo stesso seq.
var _lost_ping_asked := false
var _last_resync := -1
var _last_via_main := false # l'ultima azione è partita dal principale
var _refresh_asked := false
var _refresh_timer: Timer = null
## Intervallo minimo tra due RESYNC sul socket di partita (sito: 3 s). Iniettabile nei test.
var game_resync_interval_ms := 3000
var _game_resync_at := -1 # istante dell'ultimo RESYNC in attesa di stato, -1 se nessuno
var _game_resync_tries := 0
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
	if not is_instance_valid(_main): # già liberato (logout, chiusura fatale)
		_main = null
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
	_leave_spectate() # dopo la risposta del POST di ingresso, se è ancora in volo
	_drop_game()
	_disconnect_main()


func attach(id: String) -> void:
	_session += 1
	_attach_gen += 1
	_drop_game()
	_leave_spectate()
	_action_unconfirmed = false
	_action_lost = false
	_lost_ping_asked = false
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
	_stop_refresh()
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
	_leave_spectate()
	_action_unconfirmed = false
	_action_lost = false
	_lost_ping_asked = false
	match_id = id
	spectating = true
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
	_stop_refresh()
	_set_status("connecting")
	_join_spectate()


func _join_spectate() -> void:
	if api == null:
		_end_with_error(tr("Spectating unavailable"))
		return
	if _spec == null or _spec.state == "left":
		_spec = SpectateSession.new(api, match_id)
		_spec.join_finished.connect(_on_spectate_joined.bind(_spec))
	_spec.join()


## Esito del POST di ingresso. Non arriva se nel frattempo il servizio è uscito o è stato liberato:
## l'uscita la gestisce SpectateSession.
func _on_spectate_joined(r: ApiResult, spec: SpectateSession) -> void:
	if spec != _spec or _ended or not spectating:
		return
	if r == null or not r.ok:
		var gone := r != null and (r.status == 404 or r.status == 410)
		_end_with_error(tr("Game not found or already over") if gone
				else tr("You can't watch this game") if r != null and r.status == 403
				else tr("Couldn't spectate this game"))
		return
	var st: Variant = r.data.get("state") if r.data is Dictionary else null
	var gs: GameState = GameState.from_dict(st) if st is Dictionary else null
	if gs == null:
		_end_with_error(tr("Couldn't spectate this game"))
		return
	# Dopo il POST la base è `stateSeq` (0 se manca), come il sito. Dal vivo (Task 18) sta accanto
	# a `state` nella risposta; dentro lo stato solo come ripiego.
	_apply_state(gs, Card.to_int(r.data.get("stateSeq", gs.raw.get("stateSeq")), 0), true)
	_set_status("live")


func _leave_spectate() -> void:
	if _spec != null:
		_spec.leave()
		_spec = null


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
	# Principale non pronto: nessun invio, il limite si azzera e il prossimo delta richiede di nuovo.
	if _main != null and not _main.send("PING", {"matchId": match_id, "seq": _last_seq, "cause": cause}):
		_last_resync = -1


## Sul socket principale, come il sito (dal vivo, Task 18: sul socket di partita il server risponde
## ACTION_ERROR `not_direct`). false se non inviato o partita già finita.
func concede_game() -> bool:
	if _ended or _main == null or spectating:
		return false
	var n := 1
	if state != null and state.raw.get("matchScore") is Dictionary:
		n = Card.to_int(state.raw["matchScore"].get("gameNumber"), 1)
	_last_action_pv = -1
	_last_via_main = true
	var env := Messages.game_action(match_id, GameActions.concede(n))
	return _main.send(env["type"], env["payload"])


## Sul socket principale, come il sito. false se non inviato o partita già finita.
func concede_match() -> bool:
	if _ended or _main == null or spectating:
		return false
	_last_action_pv = -1
	_last_via_main = true
	var env := Messages.game_action(match_id, {"type": "CONCEDE_MATCH"})
	return _main.send(env["type"], env["payload"])


func set_phase_stops(my_turn: Array, opp_turn: Array, auto_pass_until: Dictionary = {"mode": "none"}) -> void:
	_dispatch({"type": "SET_PHASE_STOPS", "phaseStopsMyTurn": my_turn,
		"phaseStopsOppTurn": opp_turn, "autoPassUntil": auto_pass_until}, false)


## SET_AUTO_YIELDS come il sito (`_O` in GameView-*.js): il client non ha cessioni per abilità né
## risposte fisse ai trigger, quindi le tre liste sono vuote; `alwaysOrderGraveyard` c'è solo se
## vero. Senza promptVersion (EXEMPT), un invio per chiamata, mai ripetuto.
func set_auto_yields(disabled: bool, always_order_graveyard: bool) -> void:
	_dispatch(auto_yields_payload(disabled, always_order_graveyard), false)


static func auto_yields_payload(disabled: bool, always_order_graveyard: bool) -> Dictionary:
	var d := {"type": "SET_AUTO_YIELDS", "autoYieldAbilityKeys": [], "triggerAccept": [],
		"triggerDecline": [], "autoYieldsDisabled": disabled}
	if always_order_graveyard:
		d["alwaysOrderGraveyard"] = true
	return d


func send_action(action: Dictionary) -> bool:
	if spectating:
		return false
	var t := str(action.get("type", ""))
	if EXEMPT.has(t):
		return _dispatch(action, false)
	if prompt == null:
		action_rejected.emit(tr("No decision pending"))
		return false
	if not can_act:
		return false # già inviata una risposta a questa richiesta, o riconnessione in corso
	var ok := _dispatch(action, true)
	if ok:
		can_act = false
		_action_unconfirmed = true
		_action_lost = false
	return ok


# --- invio ---------------------------------------------------------------------

func _dispatch(action: Dictionary, with_version: bool) -> bool:
	if spectating:
		return false
	var pv := prompt.prompt_version if (with_version and prompt != null) else -1
	# Le azioni esenti (SET_PHASE_STOPS, …) non toccano la versione dell'ultima risposta.
	if with_version:
		_last_action_pv = pv
	var ok := _route(Messages.game_action(match_id, action, pv))
	if not ok and with_version:
		_last_action_pv = -1
	return ok


func _route(env: Dictionary) -> bool:
	if _main_only or VIA_MAIN.has(str(env["payload"].get("type", ""))):
		_last_via_main = true
		return _main.send(env["type"], env["payload"])
	# Come il sito: sul socket di partita solo se ATTACHED dice acts true, altrimenti sul principale.
	# Con acts true e socket assente (riconnessione) non si ripiega sul principale.
	if acts:
		_last_via_main = false
		return _game != null and _game.send_action(env)
	_last_via_main = true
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
				_end_with_error(tr("Can't reach Endstep")))
	if not _main.has_signal("ready_changed"):
		_poll_main(session)


func _poll_main(session: int) -> void:
	await get_tree().create_timer(main_poll_interval).timeout
	if session == _session and _waiting_main and not _ended:
		_request_ticket() # se il principale è ancora giù, rientra in _wait_for_main


func _on_main_ready(is_ready: bool) -> void:
	if not is_ready and _action_unconfirmed and (_main_only or _last_via_main):
		_action_lost = true # la risposta era partita dal principale, che è caduto
	if spectating and not _ended:
		if is_ready:
			if status == "reconnecting":
				_join_spectate()
		else:
			_set_status("reconnecting")
		return
	if is_ready and _waiting_main and not _ended:
		_request_ticket()
	elif is_ready and not _ended and _main_only and _action_lost:
		# Risposta partita dal principale e persa con lui: lo stato non è cambiato e il server non
		# lo ripete da solo. Un solo PING, la cui risposta vale anche con lo stesso seq.
		_lost_ping_asked = true
		_last_resync = -1
		_request_resync("action_lost")
	elif is_ready and not _ended and not _main_only and _game != null and status == "live":
		# Come il sito dopo una riconnessione del principale: si dichiara di nuovo il socket di
		# partita e (in più rispetto al sito, che aspetta il timer) si rinnova subito `acts`, che dal
		# vivo scadeva (`act_expired`) dopo la riconnessione.
		_main.send("GAME_ATTACH_STATE", {"matchId": match_id, "attached": true})
		_refresh_asked = false
		_refresh_acts(true)
		if _action_lost:
			_ask_state_after_lost_action()


func _on_main_envelope(msg: Dictionary) -> void:
	var payload: Dictionary = msg.get("payload") if msg.get("payload") is Dictionary else {}
	if str(msg.get("type", "")) == "ATTACH":
		# Come il sito (`ATTACH` → frames uno per uno, poi onMainFrame): dopo la riconnessione del
		# principale i frames possono contenere GAME_OVER, che altrimenti andrebbe perso.
		var frames: Variant = payload.get("frames")
		if frames is Array:
			for f in frames:
				if f is Dictionary and f.get("type") is String and f["type"] != "ATTACH":
					_on_main_envelope(f)
		return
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
	if _main_only and id == "" and type in ["GAME_STATE", "GAME_EVENT", "GAME_DELTA", "ACTION_ERROR"]:
		return
	# GAME_OVER senza matchId: solo se è la stessa partita (gameId del payload = stato completo).
	if type == "GAME_OVER" and id == "" and (state == null or str(payload.get("gameId", "")) != state.game_id):
		return
	# REPLAY_READY e GAME_GONE portano il matchId nel payload.
	if type in ["REPLAY_READY", "GAME_GONE"] and str(payload.get("matchId", id)) != match_id:
		return
	match type:
		"GAME_ATTACH_TICKET":
			if _refresh_asked and id == match_id and _game != null and not _awaiting_ticket:
				_on_refresh_ticket(payload)
			elif _awaiting_ticket and id == match_id:
				_awaiting_ticket = false
				_on_ticket(payload)
		"GAME_OVER":
			# CONCEDE_MATCH: la fine arriva sul principale. I GAME_OVER di gara no.
			if not _ended and _is_match_over(payload):
				_finish_match(payload)
		"ACTION_ERROR":
			# Anche con acts true se l'ultima azione è partita dal principale (sideboard, abbandono).
			if _main_only or not acts or _last_via_main:
				_on_action_error(payload)
		"SPECTATE_ENDED":
			if spectating and not _ended:
				_end_with_error(tr("The game is over"))
		"REPLAY_READY":
			# Arriva solo a match finito (circa 5 s dopo GAME_OVER; in FFA dopo l'abbandono anche
			# senza GAME_OVER). Se GAME_OVER è andato perso, chiude qui; l'esito lo decide l'ultimo
			# GAME_OUTCOME visto.
			if not _ended and not spectating:
				_finish_match({"matchId": match_id, "replayId": str(payload.get("replayId", ""))})
			elif spectating and not _ended:
				_end_with_error(tr("The game is over"))
		"GAME_GONE":
			# Il sito lo ricava dall'header `x-endstep-game-gone` di /me/live: partita non riprendibile.
			if not _ended:
				_end_with_error(str(payload.get("reason", tr("The game is over and can't be resumed"))))
		"GAME_DELTA":
			if spectating or _main_only:
				_on_delta(payload, seq)
		"GAME_STATE":
			if _main_only:
				# Dopo il PING "action_lost" vale anche lo stesso seq (come dopo un RESYNC).
				if seq >= 0 and state != null and (seq < _last_seq or (seq == _last_seq and not _lost_ping_asked)):
					return
				_lost_ping_asked = false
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
	_stop_refresh()
	var session := _session
	if is_inside_tree():
		get_tree().create_timer(main_wait_timeout).timeout.connect(func() -> void:
			if session == _session and _main_only and not _main_state_seen and not _ended:
				_end_with_error(tr("No game state from Endstep")))
	# Il principale non ripete gli stati da solo: si chiede subito lo stato.
	_last_resync = -1
	_request_resync("main_only")


func _delay() -> void:
	if retry_delay > 0.0 and is_inside_tree():
		await get_tree().create_timer(retry_delay).timeout


func _open_game(path: String, ticket: String) -> void:
	_drop_game()
	_game_resync_at = -1
	_game_resync_tries = 0
	_game = game_socket_factory.call()
	if _game.get_parent() == null:
		add_child(_game)
	_game.attached.connect(_on_attached)
	_game.state_received.connect(_on_state)
	_game.event_received.connect(_on_event)
	if _game.has_signal("delta_received"):
		_game.delta_received.connect(_on_game_delta)
	_game.action_error.connect(_on_action_error)
	_game.game_over.connect(_on_game_over)
	_game.closed.connect(_on_game_closed.bind(_game))
	if _game.has_signal("refreshed"):
		_game.refreshed.connect(_on_refreshed)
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
		_send_detached()


## Come il sito, a ogni chiusura del socket di partita: il principale torna a ripetere gli stati.
func _send_detached() -> void:
	if _main != null and is_instance_valid(_main) and match_id != "":
		_main.send("GAME_ATTACH_STATE", {"matchId": match_id, "attached": false})


func _on_attached(info: Dictionary) -> void:
	audience = str(info.get("audience", ""))
	acts = info.get("acts") == true
	_refusals = 0
	_failed_reconnects = 0
	_refresh_asked = false
	if audience.is_valid_int():
		local_seat = int(audience)
	# Il server può rimandare lo stesso seq (stato scartato): il diritto di agire tolto alla
	# chiusura si ricalcola qui, tranne per una richiesta già risposta (nessun doppio invio).
	can_act = prompt != null and local_seat >= 0 and not spectating \
			and _last_action_pv != prompt.prompt_version
	# Come il sito: si dichiara al principale che la partita arriva dal socket diretto. Se il
	# principale non è pronto, lo rimanda _on_main_ready al prossimo ready_changed(true).
	if _main != null:
		_main.send("GAME_ATTACH_STATE", {"matchId": match_id, "attached": true})
	_start_refresh_timer()
	_set_status("live")
	if _action_lost:
		_ask_state_after_lost_action()


## Risposta persa con la connessione: se il server non l'ha ricevuta il suo stato non è cambiato e
## dopo il riaggancio arriva con lo stesso seq, oppure non arriva. Un solo RESYNC sul socket di
## partita: la risposta vale anche con lo stesso seq e riapre la richiesta. L'azione non si reinvia.
func _ask_state_after_lost_action() -> void:
	_game_resync_at = -1
	_game_resync_tries = 0
	_request_game_resync()


# --- rinnovo di acts (sito: refreshTimer, REFRESH/REFRESHED) --------------------------

func _stop_refresh() -> void:
	_refresh_asked = false
	if _refresh_timer != null:
		_refresh_timer.stop()


func _start_refresh_timer() -> void:
	if acts_refresh_interval <= 0.0 or not is_inside_tree():
		return
	if _refresh_timer == null:
		_refresh_timer = Timer.new()
		_refresh_timer.timeout.connect(func() -> void: _refresh_acts(false))
		add_child(_refresh_timer)
	_refresh_timer.start(acts_refresh_interval)


## GAME_ATTACH sul principale per un nuovo ticket. Come il sito, il rinnovo periodico solo finché
## `acts` vale; `force` (dopo una riconnessione del principale) anche se è già decaduto.
func _refresh_acts(force: bool) -> void:
	if _ended or _main_only or _game == null or status != "live" or _refresh_asked or _awaiting_ticket:
		return
	if not acts and not force:
		return
	if _main.send("GAME_ATTACH", Messages.game_attach(match_id)["payload"]):
		_refresh_asked = true


func _on_refresh_ticket(p: Dictionary) -> void:
	_refresh_asked = false
	var ticket := "" if p.has("refused") else str(p.get("ticket", ""))
	if ticket == "" or not _game.has_method("send_message") or not _game.send_message("REFRESH", {"ticket": ticket}):
		acts = false


func _on_refreshed(now_acts: bool) -> void:
	acts = now_acts


func _on_state(gs: GameState) -> void:
	var seq := _game.last_seq if _game != null else -1
	# Come il sito (`te`): dopo un RESYNC vale anche lo stesso seq.
	var asked := _game_resync_at >= 0
	if seq >= 0 and state != null and (seq < _last_seq or (seq == _last_seq and not asked)):
		return
	_game_resync_at = -1
	_game_resync_tries = 0
	_apply_state(gs, seq, true)


## GAME_DELTA dal socket di partita (sito: `oe`): vale solo se parte dall'ultimo stato applicato
## (`baseSeq == _last_seq`); i frame vecchi si ignorano; altrimenti RESYNC con limite di frequenza.
func _on_game_delta(p: Dictionary, seq: int) -> void:
	if _main_only or _ended or spectating:
		return
	if seq >= 0 and seq <= _last_seq:
		return
	var next: Variant = null
	if state != null and Card.to_int(p.get("baseSeq"), -2) == _last_seq and p.get("patch") is Dictionary:
		next = GameDelta.apply(state.raw, p)
	var gs: GameState = GameState.from_dict(next) if next is Dictionary else null
	if gs != null:
		_apply_state(gs, seq, false)
		return
	_request_game_resync()


func _request_game_resync() -> void:
	var now := Time.get_ticks_msec()
	if _game_resync_at >= 0 and now - _game_resync_at < game_resync_interval_ms:
		return
	if _game_resync_at >= 0 and _game_resync_tries >= GAME_RESYNC_MAX_TRIES:
		Log.warn("match: nessuno stato dopo %d RESYNC, solo principale" % _game_resync_tries)
		_game_resync_at = -1
		_game_resync_tries = 0
		_enter_main_only()
		return
	_game_resync_tries = _game_resync_tries + 1 if _game_resync_at >= 0 else 1
	_game_resync_at = now
	if _game == null or not _game.request_resync():
		_game_resync_at = -1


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
	# Risposta persa con la connessione: la stessa richiesta torna attiva e si riannuncia.
	var lost := _action_lost and prompt != null and _last_action_pv >= 0 \
			and prompt.prompt_version == _last_action_pv
	_action_unconfirmed = false
	_action_lost = false
	_lost_ping_asked = false
	if lost:
		_last_action_pv = -1
		Log.info("match: risposta persa con la connessione, richiesta di nuovo attiva")
	state_changed.emit(gs)
	if lost:
		# Stesso promptVersion della risposta persa, anche se il testo è cambiato o prima non
		# c'era una richiesta: è una riapertura, chi ascolta torna ad accettare una scelta.
		prompt_reopened = true
		prompt_changed.emit(prompt)
		prompt_reopened = false
	elif _prompt_differs(old, prompt):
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
	var msg := str(payload.get("message", payload.get("error", tr("That action was not accepted. Please try again."))))
	# Come il sito: questi codici tolgono `acts`, le azioni successive vanno sul principale; lo
	# stato continua ad arrivare dal socket di partita (niente modalità solo principale). Il sito
	# reinvia da solo sul principale l'azione respinta con `retryOnMain`; qui no (Global
	# Constraints): la richiesta si riattiva e l'utente risponde di nuovo.
	if ACTS_LOST.has(str(payload.get("code", ""))):
		acts = false
	if payload.get("retryOnMain") == true and not payload.has("message"):
		msg = tr(MSG_RETRY_ON_MAIN)
	# Riattiva solo se l'ultima azione rispondeva alla richiesta corrente.
	if prompt != null and local_seat >= 0 and _last_action_pv >= 0 and _last_action_pv == prompt.prompt_version:
		can_act = true
		_action_unconfirmed = false
		_action_lost = false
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
	_stop_refresh()
	_ended = true
	can_act = false
	end_reason = ""
	game_over.emit(info)
	_set_status("ended")
	_drop_game()


func _on_game_closed(reason: String, sock: GameSocket) -> void:
	if sock != _game or _ended:
		return
	_refresh_asked = false
	_game = null
	sock.queue_free()
	_send_detached()
	Log.info("match: socket di partita chiuso (%s)" % reason)
	if reason in ["closed:%d" % CLOSE_GAME_ENDED, "closed:%d" % CLOSE_NORMAL]:
		# Chiusura voluta dal server (fine partita), non una perdita di connessione: come il sito,
		# nessun riaggancio con 1000 e 1001. Il GAME_OVER arriva sul principale; intanto lo stato
		# si chiede lì.
		_enter_main_only()
		return
	if _action_unconfirmed and not _last_via_main:
		_action_lost = true # la risposta era partita da questo socket
	_failed_reconnects += 1
	if _failed_reconnects > MAX_RECONNECTS:
		_end_with_error(tr("Lost the connection to the game"))
		return
	can_act = false
	_set_status("reconnecting")
	_refusals = 0
	var session := _session
	await _delay()
	if session == _session and not _ended and is_inside_tree() and status == "reconnecting":
		_request_ticket()


func _end_with_error(msg: String) -> void:
	_stop_refresh()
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
