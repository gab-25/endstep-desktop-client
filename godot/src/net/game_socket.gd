class_name GameSocket
extends Node
## Socket di una partita sulla cell. Non ritenta mai un'azione e non si riconnette da solo:
## dopo `closed` il servizio partita richiama `open` (con `since_seq`).

signal attached(info: Dictionary)
signal state_received(state: GameState)
signal event_received(event: Dictionary)
signal action_error(payload: Dictionary)
signal game_over(payload: Dictionary)
## GAME_DELTA con il `seq` dell'involucro (-1 se assente): lo applica il servizio partita.
signal delta_received(payload: Dictionary, seq: int)
## Risposta a REFRESH {ticket}: il diritto di agire da questo socket è rinnovato o no.
signal refreshed(acts: bool)
signal closed(reason: String)
signal protocol_error(where: String, detail: String)

var user_agent: String = ""
var origin: String = "" # header Origin dell'handshake (il sito, es. https://endstep.cc)
var jar: CookieJar = null
var ping_interval: float = 25.0
var pong_timeout: float = 10.0
var last_url: String = ""
## `seq` dell'involucro dell'ultimo GAME_STATE ricevuto (-1 se assente): è il valore di `sinceSeq`.
var last_seq: int = -1

var handshake_timeout: float = 15.0

var _peer: RawWebSocket # non WebSocketPeer: i messaggi prima della chiusura restano leggibili
var _hs_elapsed := 0.0
var _ticket := ""
var _since_seq := -1
var _attach_sent := false
var _ping_n := 0
var _ping_elapsed := 0.0
var _pong_wait := -1.0


func _ready() -> void:
	if user_agent == "" or origin == "":
		var cfg := ClientConfig.load_config()
		if user_agent == "":
			user_agent = cfg.user_agent
		if origin == "":
			origin = cfg.base_url.trim_suffix("/")


func open(cell_origin: String, path: String, ticket: String, since_seq: int = -1) -> void:
	close()
	var u := CookieJar.parse_url(cell_origin)
	var rest := cell_origin.substr(cell_origin.find("://") + 3)
	var slash := rest.find("/")
	var hostport := rest if slash < 0 else rest.substr(0, slash)
	var scheme := "ws" if u["scheme"] == "http" else "wss"
	var url := "%s://%s%s" % [scheme, hostport, path if path.begins_with("/") else "/" + path]
	last_url = Redact.url(url)
	_ticket = ticket
	_since_seq = since_seq
	_attach_sent = false
	_ping_elapsed = 0.0
	_pong_wait = -1.0
	_hs_elapsed = 0.0
	_peer = RawWebSocket.new()
	_peer.max_message_size = 16 * 1024 * 1024 # gli snapshot sono grandi
	var headers: PackedStringArray = ["User-Agent: " + user_agent]
	if origin != "":
		headers.append("Origin: " + origin)
	if jar != null:
		var cookie := jar.header_for(url.replace("wss://", "https://").replace("ws://", "http://"))
		if cookie != "":
			headers.append("Cookie: " + cookie)
	_peer.handshake_headers = headers
	Log.info("game ws connect " + last_url)
	if _peer.connect_to_url(url) != OK:
		_peer = null
		closed.emit("connect_failed")


func close() -> void:
	if _peer != null:
		_peer.close()
		_peer = null


## `action` è l'involucro prodotto da Messages.game_action. Invio unico, nessun ritentativo.
## false (con action_error) se il socket non è aperto.
func send_action(action: Dictionary) -> bool:
	if _peer == null or _peer.get_ready_state() != WebSocketPeer.STATE_OPEN \
			or _peer.send_text(Messages.to_wire(action)) != OK:
		Log.warn("game ws: non inviato " + str(action.get("type", "")))
		action_error.emit({"error": "not_connected"})
		return false
	Log.info("game ws >> " + str(action.get("type", "")), action.get("payload", {}))
	return true


## RESYNC {} (sito: dopo un GAME_DELTA non applicabile): il server rimanda lo stato completo.
func request_resync() -> bool:
	if _peer == null or _peer.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	Log.info("game ws >> RESYNC")
	return _peer.send_text(Messages.encode("RESYNC", {})) == OK


## Messaggio di controllo (es. REFRESH {ticket}). Il payload non si logga: può contenere un ticket.
func send_message(type: String, payload: Dictionary) -> bool:
	if _peer == null or _peer.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	Log.info("game ws >> " + type)
	return _peer.send_text(Messages.encode(type, payload)) == OK


func _process(delta: float) -> void:
	if _peer == null:
		return
	var peer := _peer
	if peer.get_ready_state() == WebSocketPeer.STATE_CONNECTING:
		_hs_elapsed += delta
		if _hs_elapsed >= handshake_timeout:
			Log.warn("game ws: timeout dell'handshake")
			close()
			closed.emit("timeout")
			return
	peer.poll()
	var rs := peer.get_ready_state()
	if rs == WebSocketPeer.STATE_OPEN and not _attach_sent:
		_attach_sent = true
		peer.send_text(Messages.to_wire(Messages.attach(_ticket, _since_seq)))
	# Anche a connessione chiusa: GAME_OVER seguito subito dalla chiusura non va perso.
	while _peer == peer and peer.get_available_packet_count() > 0:
		_handle_text(peer.get_packet().get_string_from_utf8())
	if _peer != peer:
		return
	match rs:
		WebSocketPeer.STATE_OPEN:
			_tick(delta)
		WebSocketPeer.STATE_CLOSED:
			var code := peer.get_close_code()
			_peer = null
			closed.emit("closed:%d" % code)


func _tick(delta: float) -> void:
	if _pong_wait >= 0.0:
		_pong_wait += delta
		if _pong_wait >= pong_timeout:
			close()
			closed.emit("pong_timeout")
		return
	_ping_elapsed += delta
	if _ping_elapsed >= ping_interval:
		_ping_elapsed = 0.0
		_pong_wait = 0.0
		_ping_n += 1
		_peer.send_text(Messages.encode("PING", {"n": _ping_n}))


func _handle_text(text: String) -> void:
	var m := Messages.decode(text)
	if m.is_empty():
		protocol_error.emit("decode", "JSON non valido o senza type")
		return
	var type: String = m["type"]
	var payload: Dictionary = m["payload"]
	Messages.log_received("game ws << ", m, true)
	match type:
		"PONG":
			_pong_wait = -1.0
		"ATTACHED":
			attached.emit(payload)
		"GAME_STATE":
			last_seq = Card.to_int(m.get("seq"), -1)
			var gs := GameState.from_dict(payload)
			if gs == null:
				protocol_error.emit("GAME_STATE", "stato non valido")
			else:
				state_received.emit(gs)
		"GAME_EVENT":
			event_received.emit(payload)
		"ACTION_ERROR":
			action_error.emit(payload)
		"GAME_OVER":
			game_over.emit(payload)
		"REFRESHED":
			refreshed.emit(payload.get("acts") == true)
		"GAME_DELTA":
			delta_received.emit(payload, Card.to_int(m.get("seq"), -1))
		_:
			Log.info("game ws: tipo non gestito " + type)
