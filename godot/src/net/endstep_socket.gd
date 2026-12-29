class_name EndstepSocket
extends Node
## Socket principale: gateway (`gw=c1`), MOVE verso la cell, REAUTH_OK, HELLO_SNAPSHOT,
## keepalive PING/PONG e riconnessione con attesa crescente. Chiusura 4307 "MOVED:<istanza>;…":
## riconnessione immediata con `gw=<istanza>`, come il sito.

signal ready_changed(ready: bool)
signal message(type: String, payload: Dictionary)
## Come `message`, ma con l'involucro completo (type, payload e campi come matchId).
signal envelope_received(msg: Dictionary)
signal protocol_error(where: String, detail: String)
signal unauthorized()
## Chiusura definitiva (4426 build obsoleta, 4403 sessione revocata): nessuna riconnessione.
signal fatal_close(code: int, reason: String)

var base_url: String = ""
var ws_params: Dictionary = {}
var user_agent: String = ""
var ping_interval: float = 25.0
var pong_timeout: float = 10.0
var backoff: Array = [1.0, 2.0, 4.0, 8.0, 15.0]
var handshake_timeout: float = 15.0
## Attesa dopo 4429 (troppe connessioni).
var long_backoff: float = 60.0

const MAX_MOVES := 5
const MAX_TICKET := 2048
static var _INSTANCE_RE: RegEx = RegEx.create_from_string("^[A-Za-z0-9_.-]{1,64}$")
static var _CELL_RE: RegEx = RegEx.create_from_string("^c[0-9]{1,3}$")

var cell_origin: String = ""
var cell_bearer: String = ""
var state: String = "idle" # idle, gateway, cell, ready, reconnecting, closed
var last_url: String = "" # ultimo URL aperto, già oscurato con Redact.url
## Solo test: host reale (`127.0.0.1:<porta>`) da usare al posto di un host di cell
## (`c2.127.0.0.1:<porta>`, che non si risolve). Vuoto in produzione.
var test_cell_hosts: Dictionary = {}

var _jar: CookieJar
var _peer: RawWebSocket # non WebSocketPeer: vedi RawWebSocket (MOVE seguito da 4307)
var _hello_sent := false
var _ping_elapsed := 0.0
var _pong_wait := -1.0
var _retry_wait := -1.0
var _attempt := 0
var _was_ready := false
var _hs_elapsed := 0.0
var _gw := "" # istanza corrente (`gw`): dalla configurazione, poi da MOVE.to o da 4307
var _moves := 0 # chiusure 4307 consecutive senza arrivare a ready
## Cell corrente o in apertura (`y ?? b ?? "c1"` del sito): "c1" sul gateway, poi da MOVE.cell
## o dal prefisso dell'host della cell.
var _cell := "c1"


func _ready() -> void:
	if base_url == "":
		var cfg := ClientConfig.load_config()
		base_url = cfg.base_url
		ws_params = cfg.ws_params
		user_agent = cfg.user_agent


func connect_gateway(jar: CookieJar) -> void:
	_jar = jar
	if base_url == "":
		_ready()
	_attempt = 0
	_moves = 0
	_gw = str(ws_params.get("gw", ""))
	_open_gateway()


func close() -> void:
	state = "closed"
	_drop_peer()
	_set_ready(false)


## Cell del socket ("c1" sul gateway).
func current_cell() -> String:
	return _cell


## Sposta il socket principale sulla cell di un `cellSocket {cell, host, ticket}` (risposta di
## create/join di un tavolo, `NOTIFICATION queue_matched`), come `fe` di client-*.js: cell
## `^c[0-9]{1,3}$`, host `<cell>.<host base>`, ticket di 1–2048 caratteri, cell diversa da quella
## attuale. Poi come un MOVE: credenziali della cell azzerate, `ready_changed(false)`, apertura
## sulla cell con il ticket. true se lo spostamento parte. Il ticket non va nei log.
func move_to_cell(cs: Dictionary) -> bool:
	if state == "closed" or state == "idle":
		return false
	var cell: Variant = cs.get("cell")
	var host: Variant = cs.get("host")
	var ticket: Variant = cs.get("ticket")
	if not (cell is String) or _CELL_RE.search(cell) == null or not (host is String) \
			or not (ticket is String) or ticket == "" or ticket.length() > MAX_TICKET:
		return false
	if not valid_cell_host(cell, host, _base_host()) or cell == _cell:
		return false
	Log.info("ws: spostamento sulla cell del tavolo", {"cell": cell})
	cell_origin = ""
	cell_bearer = ""
	_set_ready(false)
	_open_cell(host, ticket)
	return true


## `S` del sito: host di al massimo 253 caratteri, `<cell>.<base>` con il prefisso uguale a `cell`.
static func valid_cell_host(cell: String, host: String, base: String) -> bool:
	if host.length() > 253 or base == "":
		return false
	var dot := host.find(".")
	if dot <= 0:
		return false
	return host.substr(0, dot) == cell and host.substr(dot + 1) == base


## false (e nessun invio) se il socket non è pronto (`state == "ready"`, dopo HELLO_SNAPSHOT).
## Durante l'handshake o la riconnessione il peer può essere aperto sul gateway o sulla cell prima
## di REAUTH_OK: un messaggio mandato lì si perderebbe senza errore (Task 18, CONCEDE perso). I
## messaggi interni dell'handshake (HELLO, PING) usano _send_text.
func send(type: String, payload: Dictionary) -> bool:
	if state != "ready":
		Log.warn("ws: non inviato %s (socket %s)" % [type, state])
		return false
	if not _send_text(Messages.encode(type, payload)):
		Log.warn("ws: non inviato " + type)
		return false
	Log.debug("ws >> " + type, payload)
	return true


## Istanza dal motivo di chiusura 4307 ("MOVED:<istanza>;cell=<cell>"), "" se assente.
static func parse_moved(reason: String) -> String:
	if not reason.begins_with("MOVED:"):
		return ""
	var inst := reason.substr(6).split(";")[0].strip_edges()
	return inst if _INSTANCE_RE.search(inst) != null else ""


func _scheme() -> String:
	return "ws" if base_url.begins_with("http://") else "wss"


func _base_host() -> String:
	return CookieJar.parse_url(base_url)["host"] + _port_suffix(base_url)


static func _port_suffix(url: String) -> String:
	var rest := url.substr(url.find("://") + 3)
	var slash := rest.find("/")
	var hp := rest if slash < 0 else rest.substr(0, slash)
	var colon := hp.rfind(":")
	return "" if colon < 0 else hp.substr(colon)


func _query(ticket: String) -> String:
	var parts: PackedStringArray = []
	for k in ["mv", "pv", "build", "cap"]:
		if ws_params.has(k):
			parts.append("%s=%s" % [k, str(ws_params[k]).uri_encode()])
	if _gw != "":
		parts.append("gw=" + _gw.uri_encode())
	if ticket != "":
		parts.append("ticket=" + ticket.uri_encode())
	return "&".join(parts)


func _open_gateway() -> void:
	state = "gateway"
	_cell = "c1"
	_open("%s://%s/ws?%s" % [_scheme(), _base_host(), _query("")])


func _open_cell(host: String, ticket: String) -> void:
	state = "cell"
	var dot := host.find(".")
	if dot > 0 and _CELL_RE.search(host.substr(0, dot)) != null:
		_cell = host.substr(0, dot)
	_open("%s://%s/ws?%s" % [_scheme(), str(test_cell_hosts.get(host, host)), _query(ticket)])


func _open(url: String) -> void:
	_drop_peer()
	last_url = Redact.url(url)
	_hs_elapsed = 0.0
	_hello_sent = false
	_pong_wait = -1.0
	_ping_elapsed = 0.0
	_peer = RawWebSocket.new()
	# Come il browser: il gateway reale risponde 403 all'handshake senza Origin.
	var headers: PackedStringArray = ["User-Agent: " + user_agent, "Origin: " + base_url.trim_suffix("/")]
	if _jar != null:
		var cookie := _jar.header_for(url.replace("wss://", "https://").replace("ws://", "http://"))
		if cookie != "":
			headers.append("Cookie: " + cookie)
	_peer.handshake_headers = headers
	var err := _peer.connect_to_url(url)
	Log.info("ws connect " + Redact.url(url))
	if err != OK:
		_peer = null
		_schedule_retry()


func _drop_peer() -> void:
	if _peer != null:
		_peer.close()
		_peer = null


func _send_text(text: String) -> bool:
	if _peer != null and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		return _peer.send_text(text) == OK
	return false


func _set_ready(v: bool) -> void:
	if v != _was_ready:
		_was_ready = v
		ready_changed.emit(v)


func _schedule_retry(wait: float = -1.0) -> void:
	_drop_peer()
	if state == "closed":
		return
	state = "reconnecting"
	cell_origin = ""
	cell_bearer = ""
	_set_ready(false)
	_retry_wait = wait if wait >= 0.0 else float(backoff[mini(_attempt, backoff.size() - 1)])
	_attempt += 1
	Log.warn("ws: riconnessione tra %.1fs" % _retry_wait)


func _process(delta: float) -> void:
	if state == "reconnecting":
		_retry_wait -= delta
		if _retry_wait <= 0.0:
			_open_gateway()
		return
	if _peer == null:
		return
	if state == "gateway" or state == "cell":
		_hs_elapsed += delta
		if _hs_elapsed >= handshake_timeout:
			Log.warn("ws: timeout dell'handshake")
			_schedule_retry()
			return
	var peer := _peer
	peer.poll()
	var rs := peer.get_ready_state()
	if rs == WebSocketPeer.STATE_OPEN and not _hello_sent:
		_hello_sent = true
		_send_text(Messages.to_wire(Messages.hello({})))
	# Anche a connessione chiusa: il gateway reale manda MOVE e chiude subito (4307).
	while _peer == peer and peer.get_available_packet_count() > 0:
		_handle_text(peer.get_packet().get_string_from_utf8())
	if _peer != peer:
		return # MOVE ha già aperto la connessione verso la cell
	match rs:
		WebSocketPeer.STATE_OPEN:
			_tick_keepalive(delta)
		WebSocketPeer.STATE_CLOSED:
			var code := _peer.get_close_code()
			var reason := _peer.get_close_reason()
			var moved := parse_moved(reason)
			if code == 4307 and moved != "" and _moves < MAX_MOVES:
				Log.info("ws chiuso 4307, istanza " + moved)
				_moves += 1
				_gw = moved
				_open_gateway()
			elif code == 4401:
				state = "closed"
				_drop_peer()
				_set_ready(false)
				unauthorized.emit()
			elif code == 4426 or code == 4403:
				state = "closed"
				_drop_peer()
				_set_ready(false)
				Log.warn("ws chiuso in modo definitivo (codice %d)" % code)
				fatal_close.emit(code, Redact.text(reason))
			elif code == 4429:
				Log.warn("ws chiuso 4429: troppe connessioni, attesa lunga")
				_schedule_retry(long_backoff)
			else:
				Log.warn("ws chiuso (codice %d, motivo %s)" % [code, Redact.text(reason)])
				_schedule_retry()


func _tick_keepalive(delta: float) -> void:
	if _pong_wait >= 0.0:
		_pong_wait += delta
		if _pong_wait >= pong_timeout:
			Log.warn("ws: nessun PONG")
			_schedule_retry()
		return
	_ping_elapsed += delta
	if _ping_elapsed >= ping_interval:
		_ping_elapsed = 0.0
		_pong_wait = 0.0
		_send_text('{"type":"PING"}')


func _handle_text(text: String) -> void:
	var m := Messages.decode(text)
	if m.is_empty():
		protocol_error.emit("decode", "JSON non valido o senza type")
		return
	var type: String = m["type"]
	var payload: Dictionary = m["payload"]
	Messages.log_received("ws << ", m)
	# Come il sito: ogni messaggio ricevuto prova che la connessione è viva e azzera l'attesa del
	# PONG; il PING parte solo dopo ping_interval di silenzio.
	_pong_wait = -1.0
	_ping_elapsed = 0.0
	match type:
		"PONG":
			pass
		"MOVE":
			var host := str(payload.get("host", ""))
			var ticket := str(payload.get("ticket", ""))
			if host == "" or ticket == "":
				protocol_error.emit("MOVE", "host o ticket mancante")
			else:
				var to = payload.get("to")
				if to is String and _INSTANCE_RE.search(to) != null:
					_gw = to
				elif to != null:
					Log.warn("ws: MOVE.to non valido, gw invariato")
				cell_origin = ""
				cell_bearer = ""
				_set_ready(false)
				_open_cell(host, ticket)
				var mc: Variant = payload.get("cell")
				if mc is String and _CELL_RE.search(mc) != null:
					_cell = mc
		"REAUTH_OK":
			var cred = payload.get("cellCredential")
			if cred is Dictionary:
				cell_origin = str(cred.get("origin", ""))
				cell_bearer = str(cred.get("bearer", ""))
			else:
				protocol_error.emit("REAUTH_OK", "cellCredential mancante")
		"HELLO_SNAPSHOT":
			state = "ready"
			_attempt = 0
			_moves = 0
			_set_ready(true)
		_:
			Log.info("ws: tipo non gestito " + type)
	message.emit(type, payload)
	envelope_received.emit(m)
