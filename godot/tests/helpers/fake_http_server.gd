class_name FakeHttpServer
extends Node
## Server HTTP/1.1 minimale per i test (solo http, su localhost, porta libera).
## `routes[path] = {status, headers: Array[String], body: String}`; `requests` registra
## {method, path, headers (chiavi minuscole), body}. Va aggiunto all'albero: fa poll in _process.

var port: int = 0
var routes: Dictionary = {}
var requests: Array = []
## Path trattenuti: la richiesta viene registrata ma la risposta parte solo dopo `release(path)`.
var held: Dictionary = {}
## Registro in ordine di arrivo e di risposta: "req <path>" e "resp <path>".
var events: Array = []
var _server := TCPServer.new()
var _conns: Array = [] # {peer: StreamPeerTCP, buf: PackedByteArray}


func start() -> int:
	_server.listen(0, "127.0.0.1")
	port = _server.get_local_port()
	return port


func url(path: String = "") -> String:
	return "http://127.0.0.1:%d%s" % [port, path]


func set_route(path: String, status: int, body: String, headers: Array = []) -> void:
	routes[path] = {"status": status, "headers": headers, "body": body}


## Risposte successive per lo stesso path: l'ultima resta valida. `seq` = Array di {status, body, headers}.
func set_route_seq(path: String, seq: Array) -> void:
	routes[path] = {"seq": seq.duplicate()}


## Risposta binaria (immagini).
func set_route_bin(path: String, status: int, body: PackedByteArray, headers: Array = []) -> void:
	routes[path] = {"status": status, "headers": headers, "body": "", "bin": body}


func release(path: String) -> void:
	held.erase(path)


func _exit_tree() -> void:
	_server.stop()
	for c in _conns:
		c["peer"].disconnect_from_host()


func _process(_dt: float) -> void:
	while _server.is_connection_available():
		_conns.append({"peer": _server.take_connection(), "buf": PackedByteArray()})
	for c in _conns.duplicate():
		var peer: StreamPeerTCP = c["peer"]
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_conns.erase(c)
			continue
		var n := peer.get_available_bytes()
		if n > 0:
			c["buf"].append_array(peer.get_data(n)[1])
		if _try_handle(c):
			peer.disconnect_from_host()
			_conns.erase(c)


func _try_handle(c: Dictionary) -> bool:
	var buf: PackedByteArray = c["buf"]
	var text := buf.get_string_from_utf8()
	var he := text.find("\r\n\r\n")
	if he < 0:
		return false
	var lines := text.substr(0, he).split("\r\n")
	var rl := lines[0].split(" ")
	var headers := {}
	for i in range(1, lines.size()):
		var ci := lines[i].find(":")
		if ci > 0:
			headers[lines[i].substr(0, ci).strip_edges().to_lower()] = lines[i].substr(ci + 1).strip_edges()
	var head_bytes := text.substr(0, he + 4).to_utf8_buffer().size()
	var clen := int(headers.get("content-length", "0"))
	if buf.size() - head_bytes < clen:
		return false
	var body := buf.slice(head_bytes, head_bytes + clen).get_string_from_utf8()
	var path := rl[1] if rl.size() > 1 else "/"
	if not c.get("logged", false):
		c["logged"] = true
		requests.append({"method": rl[0], "path": path, "headers": headers, "body": body})
		events.append("req " + path)
	if held.has(path.split("?")[0]):
		return false
	var route: Dictionary = routes.get(path.split("?")[0], {"status": 404, "headers": [], "body": ""})
	if route.has("seq"):
		var q: Array = route["seq"]
		route = q[0] if q.size() == 1 else q.pop_front()
	var payload: PackedByteArray = route["bin"] if route.has("bin") else str(route["body"]).to_utf8_buffer()
	var out := "HTTP/1.1 %d X\r\n" % route["status"]
	for h in route["headers"]:
		out += str(h) + "\r\n"
	out += "Content-Length: %d\r\nConnection: close\r\n\r\n" % payload.size()
	var pk: StreamPeerTCP = c["peer"]
	pk.put_data(out.to_utf8_buffer())
	pk.put_data(payload)
	events.append("resp " + path)
	return true
