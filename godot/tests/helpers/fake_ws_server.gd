class_name FakeWsServer
extends Node
## Server WebSocket locale per i test (ws:// su localhost, porta libera). Va aggiunto
## all'albero: fa poll in _process.
## - `replies[type]`: Array di testi inviati ogni volta che arriva un messaggio di quel tipo.
## - `on_connect`: Array di testi inviati all'apertura di ogni connessione.
## - `received`: Array di {conn, type, payload, text}. `raw_received` i testi grezzi.

var port: int = 0
var replies: Dictionary = {}
var on_connect: Array = []
var received: Array = []
## `close_on[type] = code`: alla ricezione di quel tipo chiude la connessione con quel codice (senza risposte).
var close_on: Dictionary = {}
## `close_after_reply[type] = code`: invia le risposte e chiude con quel codice nello stesso poll.
var close_after_reply: Dictionary = {}
var raw_received: Array = []
var connection_count: int = 0
var _server := TCPServer.new()
var _conns: Array = [] # {id, peer: WebSocketPeer, opened: bool}


func start() -> int:
	_server.listen(0, "*")
	port = _server.get_local_port()
	return port


func origin() -> String:
	return "http://127.0.0.1:%d" % port


func host() -> String:
	return "127.0.0.1:%d" % port


func send_all(text: String) -> void:
	for c in _conns:
		if c["opened"]:
			(c["peer"] as WebSocketPeer).send_text(text)


## Default 1012 (workerRestarting): perdita di connessione da cui si riaggancia. 1001 = fine partita.
func drop_all(code: int = 1012) -> void:
	for c in _conns:
		(c["peer"] as WebSocketPeer).close(code, "drop")


func count_of(type: String) -> int:
	var n := 0
	for r in received:
		if r["type"] == type:
			n += 1
	return n


func _exit_tree() -> void:
	for c in _conns:
		(c["peer"] as WebSocketPeer).close()
	_server.stop()


func _process(_dt: float) -> void:
	while _server.is_connection_available():
		var ws := WebSocketPeer.new()
		ws.accept_stream(_server.take_connection())
		connection_count += 1
		_conns.append({"id": connection_count, "peer": ws, "opened": false})
	for c in _conns.duplicate():
		var peer: WebSocketPeer = c["peer"]
		peer.poll()
		match peer.get_ready_state():
			WebSocketPeer.STATE_OPEN:
				if not c["opened"]:
					c["opened"] = true
					for t in on_connect:
						peer.send_text(str(t))
				while peer.get_available_packet_count() > 0:
					var text := peer.get_packet().get_string_from_utf8()
					raw_received.append(text)
					var m := Messages.decode(text)
					received.append({"conn": c["id"], "type": m.get("type", ""), "payload": m.get("payload", {}), "text": text})
					if close_on.has(m.get("type", "")):
						peer.close(int(close_on[m["type"]]), "test")
						break
					for r in replies.get(m.get("type", ""), []):
						peer.send_text(str(r))
					if close_after_reply.has(m.get("type", "")):
						peer.close(int(close_after_reply[m["type"]]), "test")
						break
			WebSocketPeer.STATE_CLOSED:
				_conns.erase(c)
