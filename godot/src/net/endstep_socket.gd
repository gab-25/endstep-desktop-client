class_name EndstepSocket
extends Node
## Socket principale: gateway (`gw=c1`), MOVE verso la cell, REAUTH_OK, HELLO_SNAPSHOT,
## keepalive PING/PONG e riconnessione con attesa crescente.

signal ready_changed(ready: bool)
signal message(type: String, payload: Dictionary)
signal protocol_error(where: String, detail: String)
signal unauthorized()

var base_url: String = ""
var ws_params: Dictionary = {}
var user_agent: String = ""
var ping_interval: float = 25.0
var pong_timeout: float = 10.0
var backoff: Array = [1.0, 2.0, 4.0, 8.0, 15.0]
var handshake_timeout: float = 15.0

var cell_origin: String = ""
var cell_bearer: String = ""
var state: String = "idle" # idle, gateway, cell, ready, reconnecting, closed
var last_url: String = "" # ultimo URL aperto, già oscurato con Redact.url

var _jar: CookieJar
var _peer: WebSocketPeer
var _hello_sent := false
var _ping_elapsed := 0.0
var _pong_wait := -1.0
var _retry_wait := -1.0
var _attempt := 0
var _was_ready := false
var _raw_url := "" # URL reale (con ticket): mai esposto né loggato
var _hs_elapsed := 0.0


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
	_open_gateway()


func close() -> void:
	state = "closed"
	_drop_peer()
	_set_ready(false)


## false (e nessun invio) se il socket non è aperto.
func send(type: String, payload: Dictionary) -> bool:
	if not _send_text(Messages.encode(type, payload)):
		Log.warn("ws: non inviato " + type)
		return false
	Log.info("ws >> " + type, payload)
	return true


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
	for k in ["mv", "pv", "build", "cap", "gw"]:
		if ws_params.has(k):
			parts.append("%s=%s" % [k, str(ws_params[k]).uri_encode()])
	if ticket != "":
		parts.append("ticket=" + ticket.uri_encode())
	return "&".join(parts)


func _open_gateway() -> void:
	state = "gateway"
	_open("%s://%s/ws?%s" % [_scheme(), _base_host(), _query("")])


func _open_cell(host: String, ticket: String) -> void:
	state = "cell"
	_open("%s://%s/ws?%s" % [_scheme(), host, _query(ticket)])


func _open(url: String) -> void:
	_drop_peer()
	_raw_url = url
	last_url = Redact.url(url)
	_hs_elapsed = 0.0
	_hello_sent = false
	_pong_wait = -1.0
	_ping_elapsed = 0.0
	_peer = WebSocketPeer.new()
	var headers: PackedStringArray = ["User-Agent: " + user_agent]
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


func _schedule_retry() -> void:
	_drop_peer()
	if state == "closed":
		return
	state = "reconnecting"
	cell_origin = ""
	cell_bearer = ""
	_set_ready(false)
	_retry_wait = float(backoff[mini(_attempt, backoff.size() - 1)])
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
	_peer.poll()
	match _peer.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not _hello_sent:
				_hello_sent = true
				_send_text(Messages.to_wire(Messages.hello({})))
			while _peer != null and _peer.get_available_packet_count() > 0:
				_handle_text(_peer.get_packet().get_string_from_utf8())
			if _peer != null:
				_tick_keepalive(delta)
		WebSocketPeer.STATE_CLOSED:
			var code := _peer.get_close_code()
			if code == 4401:
				state = "closed"
				_drop_peer()
				_set_ready(false)
				unauthorized.emit()
			else:
				Log.warn("ws chiuso (codice %d)" % code)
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
	Log.info("ws << " + type, payload)
	match type:
		"PONG":
			_pong_wait = -1.0
		"MOVE":
			var host := str(payload.get("host", ""))
			var ticket := str(payload.get("ticket", ""))
			if host == "" or ticket == "":
				protocol_error.emit("MOVE", "host o ticket mancante")
			else:
				cell_origin = ""
				cell_bearer = ""
				_set_ready(false)
				_open_cell(host, ticket)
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
			_set_ready(true)
		_:
			Log.info("ws: tipo non gestito " + type)
	message.emit(type, payload)
