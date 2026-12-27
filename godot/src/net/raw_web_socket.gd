class_name RawWebSocket
extends RefCounted
## Client WebSocket minimale (RFC 6455, solo testo) su StreamPeerTCP/StreamPeerTLS, con la
## stessa interfaccia di WebSocketPeer per le parti usate da EndstepSocket.
##
## Esiste perché WebSocketPeer di Godot 4.8 svuota i messaggi ricevuti quando arriva la
## chiusura nello stesso poll (WSLPeer::close() → in_buffer.clear()): il gateway reale manda
## MOVE e chiude con 4307 un millisecondo dopo, e con WebSocketPeer il MOVE va perso.
## Qui i messaggi ricevuti restano leggibili anche dopo la chiusura.

const MAX_HEADER_SIZE := 16 * 1024
const MAX_READS_PER_POLL := 64
const CLOSE_PROTOCOL_ERROR := 1002
const CLOSE_TOO_BIG := 1009

var handshake_headers: PackedStringArray = []
var max_message_size: int = 16 * 1024 * 1024

var _tcp: StreamPeerTCP
var _tls: StreamPeerTLS
var _host := ""
var _port := 0
var _target := ""
var _secure := false
var _phase := "idle" # idle, resolving, tcp, tls, handshake, open, closed
var _dns_id := IP.RESOLVER_INVALID_ID
## ID DNS cancellati mentre erano ancora in attesa: si liberano solo a risoluzione finita,
## altrimenti lo slot si riusa e l'esito tardivo finisce su una richiesta nuova.
static var _orphan_dns: Array[int] = []
## Motivo dell'ultima chiusura anomala ("" se nessuna): "resolve_failed", "connect_failed", ...
var last_error := ""
var _state := WebSocketPeer.STATE_CLOSED
var _key := ""
var _in := PackedByteArray()
var _packets: Array[PackedByteArray] = []
var _frag := PackedByteArray()
var _frag_op := -1
var _close_sent := false
var _close_code := -1
var _close_reason := ""
var _sent: Array[PackedByteArray] = [] # frame in uscita quando non c'è uno stream (solo test)


func connect_to_url(url: String) -> Error:
	_reap_orphans()
	var i := url.find("://")
	if i < 0:
		return ERR_INVALID_PARAMETER
	var scheme := url.substr(0, i).to_lower()
	if scheme != "ws" and scheme != "wss":
		return ERR_INVALID_PARAMETER
	_secure = scheme == "wss"
	var rest := url.substr(i + 3)
	var slash := rest.find("/")
	var hostport := rest if slash < 0 else rest.substr(0, slash)
	_target = "/" if slash < 0 else rest.substr(slash)
	_port = 443 if _secure else 80
	_host = hostport
	var colon := hostport.rfind(":")
	if colon >= 0 and not hostport.ends_with("]"):
		_host = hostport.substr(0, colon)
		_port = int(hostport.substr(colon + 1))
	_tcp = StreamPeerTCP.new()
	last_error = ""
	_state = WebSocketPeer.STATE_CONNECTING
	if _host.is_valid_ip_address():
		return _start_tcp(_host)
	# Risoluzione asincrona: non blocca il frame; l'esito si legge in poll().
	_dns_id = IP.resolve_hostname_queue_item(_host)
	if _dns_id == IP.RESOLVER_INVALID_ID:
		_state = WebSocketPeer.STATE_CLOSED
		last_error = "resolve_failed"
		return ERR_CANT_RESOLVE
	_phase = "resolving"
	return OK


func _start_tcp(ip: String) -> Error:
	if _tcp.connect_to_host(ip, _port) != OK:
		_state = WebSocketPeer.STATE_CLOSED
		last_error = "connect_failed"
		return ERR_CANT_CONNECT
	_phase = "tcp"
	return OK


func get_ready_state() -> int:
	return _state


func get_close_code() -> int:
	return _close_code


func get_close_reason() -> String:
	return _close_reason


func get_available_packet_count() -> int:
	return _packets.size()


func get_packet() -> PackedByteArray:
	return _packets.pop_front() if not _packets.is_empty() else PackedByteArray()


func send_text(text: String) -> Error:
	if _state != WebSocketPeer.STATE_OPEN:
		return FAILED
	return _send_frame(0x1, text.to_utf8_buffer())


func close(code: int = 1000, reason: String = "") -> void:
	if _state == WebSocketPeer.STATE_OPEN and not _close_sent:
		var p := PackedByteArray([(code >> 8) & 0xff, code & 0xff])
		p.append_array(reason.to_utf8_buffer())
		_send_frame(0x8, p)
		_close_sent = true
		_state = WebSocketPeer.STATE_CLOSING
	else:
		_finish(_close_code)


func poll() -> void:
	if _phase == "idle" or _phase == "closed":
		return
	if _phase == "resolving":
		_poll_resolving()
		return
	_tcp.poll()
	var st := _tcp.get_status()
	if st == StreamPeerTCP.STATUS_ERROR:
		_finish(-1)
		return
	match _phase:
		"tcp":
			if st == StreamPeerTCP.STATUS_CONNECTED:
				if _secure:
					_tls = StreamPeerTLS.new()
					if _tls.connect_to_stream(_tcp, _host, TLSOptions.client()) != OK:
						_finish(-1)
						return
					_phase = "tls"
				else:
					_send_handshake()
			elif st == StreamPeerTCP.STATUS_NONE:
				_finish(-1)
		"tls":
			_tls.poll()
			var ts := _tls.get_status()
			if ts == StreamPeerTLS.STATUS_CONNECTED:
				_send_handshake()
			elif ts != StreamPeerTLS.STATUS_HANDSHAKING:
				_finish(-1)
		"handshake":
			_handle_handshake(_pull())
		"open":
			# Prima si legge e si interpreta tutto ciò che è arrivato, poi si guarda se la
			# connessione è finita: così i messaggi prima della chiusura non vanno persi.
			var alive := _pull()
			_parse_frames()
			if not alive:
				_finish(-1)


static func _reap_orphans() -> void:
	for id in _orphan_dns.duplicate():
		if IP.get_resolve_item_status(id) != IP.RESOLVER_STATUS_WAITING:
			IP.erase_resolve_item(id)
			_orphan_dns.erase(id)


func _poll_resolving() -> void:
	_reap_orphans()
	match IP.get_resolve_item_status(_dns_id):
		IP.RESOLVER_STATUS_WAITING:
			return
		IP.RESOLVER_STATUS_DONE:
			var ip := IP.get_resolve_item_address(_dns_id)
			IP.erase_resolve_item(_dns_id)
			_dns_id = IP.RESOLVER_INVALID_ID
			if ip == "" or _start_tcp(ip) != OK:
				if last_error == "":
					last_error = "resolve_failed"
				_finish(-1)
		_:
			last_error = "resolve_failed"
			_finish(-1)


func _stream() -> StreamPeer:
	return _tls if _secure else _tcp


func _send_handshake() -> void:
	_key = Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(16))
	var host_header := _host if (_port == (443 if _secure else 80)) else "%s:%d" % [_host, _port]
	var lines := PackedStringArray([
		"GET %s HTTP/1.1" % _target,
		"Host: " + host_header,
		"Upgrade: websocket",
		"Connection: Upgrade",
		"Sec-WebSocket-Key: " + _key,
		"Sec-WebSocket-Version: 13",
	])
	lines.append_array(handshake_headers)
	var req := "\r\n".join(lines) + "\r\n\r\n"
	if _stream().put_data(req.to_utf8_buffer()) != OK:
		_finish(-1)
		return
	_phase = "handshake"


## Interpreta la risposta all'handshake già in `_in`; con `alive` false la connessione è finita.
func _handle_handshake(alive: bool) -> void:
	var end := _find_header_end()
	if end < 0:
		if not alive or _in.size() > MAX_HEADER_SIZE:
			_finish(-1)
		return
	var head := _in.slice(0, end).get_string_from_utf8()
	_in = _in.slice(end + 4)
	if end > MAX_HEADER_SIZE or not _handshake_ok(head):
		_finish(-1)
		return
	_phase = "open"
	_state = WebSocketPeer.STATE_OPEN
	_parse_frames()
	if not alive:
		_finish(-1)


func _handshake_ok(head: String) -> bool:
	var lines := head.split("\r\n")
	if lines.is_empty() or lines[0].split(" ").size() < 2 or lines[0].split(" ")[1] != "101":
		Log.warn("raw ws: handshake rifiutato: " + Redact.text(lines[0] if not lines.is_empty() else ""))
		return false
	var expected := Marshalls.raw_to_base64((_key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").sha1_buffer())
	for l in lines:
		var c := l.find(":")
		if c > 0 and l.substr(0, c).strip_edges().to_lower() == "sec-websocket-accept":
			return l.substr(c + 1).strip_edges() == expected
	return false


func _find_header_end() -> int:
	for i in range(0, mini(_in.size(), MAX_HEADER_SIZE + 4) - 3):
		if _in[i] == 13 and _in[i + 1] == 10 and _in[i + 2] == 13 and _in[i + 3] == 10:
			return i
	return -1


## Legge i byte disponibili; false se la connessione è finita (dopo averli letti).
func _pull() -> bool:
	var s := _stream()
	# Con TLS ogni poll() decifra un solo record e get_available_bytes() conta solo quello:
	# una lettura per frame accumulerebbe arretrato se il server manda più messaggi per
	# frame. Si ripete poll + lettura finché arrivano byte (al massimo MAX_READS_PER_POLL).
	for _i in MAX_READS_PER_POLL:
		if _secure:
			_tls.poll()
		var n := s.get_available_bytes()
		if n <= 0:
			break
		var r: Array = s.get_partial_data(n)
		if r[0] != OK:
			return false
		_in.append_array(r[1])
		if not _secure:
			break # TCP: get_available_bytes() conta già tutto il buffer del socket
	if _secure:
		return _tls.get_status() == StreamPeerTLS.STATUS_CONNECTED
	return _tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED


func _parse_frames() -> void:
	while _phase == "open" and _in.size() >= 2:
		var b0 := _in[0]
		var b1 := _in[1]
		var op := b0 & 0x0f
		var fin := (b0 & 0x80) != 0
		var masked := (b1 & 0x80) != 0
		var len := b1 & 0x7f
		var off := 2
		if len == 126:
			if _in.size() < 4:
				return
			len = (_in[2] << 8) | _in[3]
			off = 4
		elif len == 127:
			if _in.size() < 10:
				return
			if _in[2] & 0x80:
				_protocol_close(CLOSE_PROTOCOL_ERROR, "lunghezza a 64 bit con il bit alto")
				return
			len = 0
			for k in range(2, 10):
				len = (len << 8) | _in[k]
			off = 10
		if len < 0:
			_protocol_close(CLOSE_PROTOCOL_ERROR, "lunghezza negativa")
			return
		if len > max_message_size:
			_protocol_close(CLOSE_TOO_BIG, "frame troppo grande")
			return
		if masked:
			# RFC 6455 5.1: il client chiude se il server manda frame mascherati.
			_protocol_close(CLOSE_PROTOCOL_ERROR, "frame mascherato dal server")
			return
		if op >= 0x8 and (not fin or len > 125):
			_protocol_close(CLOSE_PROTOCOL_ERROR, "frame di controllo non valido")
			return
		if _in.size() < off + len:
			return
		var payload := _in.slice(off, off + len)
		_in = _in.slice(off + len)
		_on_frame(op, fin, payload)


func _on_frame(op: int, fin: bool, payload: PackedByteArray) -> void:
	match op:
		0x0, 0x1, 0x2:
			if op == 0x0 and _frag_op == -1:
				_protocol_close(CLOSE_PROTOCOL_ERROR, "continuazione senza frame iniziale")
				return
			if op != 0x0 and _frag_op != -1:
				_protocol_close(CLOSE_PROTOCOL_ERROR, "nuovo messaggio dentro uno frammentato")
				return
			if op != 0x0:
				_frag = PackedByteArray()
				_frag_op = op
			if _frag.size() + payload.size() > max_message_size:
				_protocol_close(CLOSE_TOO_BIG, "messaggio troppo grande")
				return
			_frag.append_array(payload)
			if fin:
				_packets.append(_frag)
				_frag = PackedByteArray()
				_frag_op = -1
		0x8:
			var code := 1005
			var reason := ""
			if payload.size() >= 2:
				code = (payload[0] << 8) | payload[1]
				reason = payload.slice(2).get_string_from_utf8()
			if not _close_sent:
				_send_frame(0x8, payload.slice(0, 2) if payload.size() >= 2 else PackedByteArray())
				_close_sent = true
			_close_reason = reason
			_finish(code)
		0x9:
			_send_frame(0xA, payload)
		_:
			pass # PONG e opcode sconosciuti: ignorati


func _send_frame(op: int, payload: PackedByteArray) -> Error:
	var frame := PackedByteArray([0x80 | op])
	var n := payload.size()
	if n < 126:
		frame.append(0x80 | n)
	elif n < 65536:
		frame.append_array([0x80 | 126, (n >> 8) & 0xff, n & 0xff])
	else:
		frame.append(0x80 | 127)
		for k in range(7, -1, -1):
			frame.append((n >> (8 * k)) & 0xff)
	var mask := Crypto.new().generate_random_bytes(4)
	frame.append_array(mask)
	var masked := payload.duplicate()
	for k in masked.size():
		masked[k] = masked[k] ^ mask[k % 4]
	frame.append_array(masked)
	var stream := _stream()
	if stream == null:
		_sent.append(frame)
		return OK
	var err := stream.put_data(frame)
	if err != OK:
		_finish(-1)
	return err


## Chiusura per errore di protocollo: manda il frame di chiusura (se possibile) e finisce.
func _protocol_close(code: int, reason: String) -> void:
	Log.warn("raw ws: " + reason)
	if not _close_sent and _phase == "open":
		_send_frame(0x8, PackedByteArray([(code >> 8) & 0xff, code & 0xff]))
		_close_sent = true
	_close_reason = reason
	_in = PackedByteArray()
	_finish(code)


func _finish(code: int) -> void:
	if _phase == "closed":
		return
	_phase = "closed"
	_state = WebSocketPeer.STATE_CLOSED
	_close_code = code
	if _dns_id != IP.RESOLVER_INVALID_ID:
		if IP.get_resolve_item_status(_dns_id) == IP.RESOLVER_STATUS_WAITING:
			_orphan_dns.append(_dns_id)
		else:
			IP.erase_resolve_item(_dns_id)
		_dns_id = IP.RESOLVER_INVALID_ID
	if _tls != null:
		_tls.disconnect_from_stream()
	if _tcp != null:
		_tcp.disconnect_from_host()
