class_name MatchService
extends GameFeed
## Partita dal vivo sui socket della fase 1: GAME_ATTACH sul socket principale, ticket,
## socket di partita con ATTACH. I dati di gioco si prendono solo dal socket di partita
## (il principale li ritrasmette: sarebbero duplicati). Nessuna azione viene mai reinviata.

## Azioni senza promptVersion.
const EXEMPT := ["SET_PHASE_STOPS", "SET_AUTO_YIELDS", "CONCEDE", "CONCEDE_MATCH"]
const MAX_REFUSALS := 3
const MAX_RECONNECTS := 5

var status: String = "connecting"
var match_id: String = ""
var cell_origin: String = "" # se vuoto, quello del socket principale
var jar: CookieJar = null
var user_name: String = "" # nome utente per ricavare il posto, se audience non è un numero
var retry_delay: float = 1.0
var ticket_timeout: float = 10.0
var audience: String = ""
var acts: bool = false
## Callable() -> GameSocket
var game_socket_factory: Callable = _default_socket

var _main: Object = null # qualunque oggetto con send(type, payload) e segnale message
var _game: GameSocket = null
var _last_seq: int = -1
var _awaiting_ticket := false
var _attach_gen := 0
var _refusals := 0
var _failed_reconnects := 0
var _ended := false


## `main_socket`: EndstepSocket o equivalente. `factory`: se valida sostituisce la creazione
## del GameSocket (test).
func configure(main_socket: Object, factory: Callable = Callable()) -> void:
	if _main != null and _main.message.is_connected(_on_main_message):
		_main.message.disconnect(_on_main_message)
	_main = main_socket
	_main.message.connect(_on_main_message)
	if factory.is_valid():
		game_socket_factory = factory


func _exit_tree() -> void:
	_attach_gen += 1
	_drop_game()
	if _main != null and _main.message.is_connected(_on_main_message):
		_main.message.disconnect(_on_main_message)


func attach(id: String) -> void:
	match_id = id
	_ended = false
	_refusals = 0
	_failed_reconnects = 0
	_last_seq = -1
	_set_status("connecting")
	_request_ticket()


func concede_game() -> void:
	var n := 1
	if state != null and state.raw.get("matchScore") is Dictionary:
		n = Card.to_int(state.raw["matchScore"].get("gameNumber"))
	_dispatch({"type": "CONCEDE", "numberValue": n}, false)


func concede_match() -> void:
	# Sul socket principale, come il sito.
	var env := Messages.game_action(match_id, {"type": "CONCEDE_MATCH"})
	_main.send(env["type"], env["payload"])


func set_phase_stops(my_turn: Array, opp_turn: Array) -> void:
	_dispatch({"type": "SET_PHASE_STOPS", "myTurn": my_turn, "opponentTurn": opp_turn}, false)


func send_action(action: Dictionary) -> bool:
	var t := str(action.get("type", ""))
	if not EXEMPT.has(t) and prompt == null:
		action_rejected.emit("Nessuna richiesta in corso")
		return false
	var ok := _dispatch(action, not EXEMPT.has(t))
	if ok and not EXEMPT.has(t):
		can_act = false
	return ok


# --- invio ---------------------------------------------------------------------

func _dispatch(action: Dictionary, with_version: bool) -> bool:
	var pv := prompt.prompt_version if (with_version and prompt != null) else -1
	var env := Messages.game_action(match_id, action, pv)
	# Come il sito: sul socket di partita solo se ATTACHED dice acts true, altrimenti sul principale.
	if acts and _game != null:
		return _game.send_action(env)
	return _main.send(env["type"], env["payload"])


# --- aggancio --------------------------------------------------------------------

func _request_ticket() -> void:
	_attach_gen += 1
	var gen := _attach_gen
	_awaiting_ticket = true
	if not _main.send("GAME_ATTACH", Messages.game_attach(match_id)["payload"]):
		_awaiting_ticket = false
		_attach_failed("socket principale non connesso")
		return
	if ticket_timeout > 0.0 and is_inside_tree():
		get_tree().create_timer(ticket_timeout).timeout.connect(func() -> void:
			if gen == _attach_gen and _awaiting_ticket:
				_awaiting_ticket = false
				_attach_failed("nessun ticket"))


func _on_main_message(type: String, payload: Dictionary) -> void:
	match type:
		"GAME_ATTACH_TICKET":
			if _awaiting_ticket and str(payload.get("matchId", "")) == match_id:
				_awaiting_ticket = false
				_on_ticket(payload)
		"GAME_OVER":
			# CONCEDE_MATCH: la fine arriva sul principale. I GAME_OVER di gara no.
			if not _ended and _is_match_over(payload):
				_finish_match(payload)
		# GAME_STATE, GAME_EVENT, GAME_DELTA dal principale: ignorati (duplicati).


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


## Rifiuto o ticket mancante: attende e ripete GAME_ATTACH, al massimo MAX_REFUSALS volte.
func _attach_failed(why: String) -> void:
	if _ended:
		return
	_refusals += 1
	Log.warn("match: GAME_ATTACH fallito (%s), tentativo %d" % [why, _refusals])
	if _refusals > MAX_REFUSALS:
		_end_with_error("Impossibile agganciare la partita (%s)" % why)
		return
	await _delay()
	if not _ended and _attach_gen_ok():
		_request_ticket()


func _attach_gen_ok() -> bool:
	return is_inside_tree()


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
	_game.event_received.connect(func(e: Dictionary) -> void: event_received.emit(e))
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
	state = gs
	_last_seq = gs.sequence_number
	if local_seat < 0 and user_name != "":
		for i in gs.players.size():
			if gs.players[i].name == user_name:
				local_seat = i
	var old := prompt
	prompt = gs.pending_action
	can_act = prompt != null and local_seat >= 0
	state_changed.emit(gs)
	if _prompt_differs(old, prompt):
		prompt_changed.emit(prompt)


static func _prompt_differs(a: PendingAction, b: PendingAction) -> bool:
	if a == null or b == null:
		return a != b
	return a.type != b.type or a.prompt_version != b.prompt_version or a.message != b.message


func _on_action_error(payload: Dictionary) -> void:
	var msg := str(payload.get("message", payload.get("error", "Azione respinta")))
	can_act = prompt != null and local_seat >= 0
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
	await _delay()
	if not _ended and is_inside_tree() and status == "reconnecting":
		_request_ticket()


func _end_with_error(msg: String) -> void:
	_ended = true
	can_act = false
	action_rejected.emit(msg)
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
