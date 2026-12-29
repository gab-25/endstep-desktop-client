extends GutTest

var gateway: FakeWsServer
var cell: FakeWsServer
var sock: EndstepSocket


func before_each() -> void:
	gateway = FakeWsServer.new()
	cell = FakeWsServer.new()
	add_child_autofree(gateway)
	add_child_autofree(cell)
	gateway.start()
	cell.start()
	gateway.replies["HELLO"] = [JSON.stringify({"type": "MOVE", "payload": {"to": "c1", "cell": "c1", "host": cell.host(), "origin": cell.origin(), "ticket": "tk1"}})]
	cell.replies["HELLO"] = [
		JSON.stringify({"type": "REAUTH_OK", "payload": {"expiresAt": 1, "cellCredential": {"cell": "c1", "origin": cell.origin(), "bearer": "ecb1.test.token"}}}),
		JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}}),
	]
	cell.replies["PING"] = ['{"type":"PONG"}']
	sock = EndstepSocket.new()
	sock.base_url = gateway.origin()
	sock.ws_params = {"mv": 1, "pv": 1, "build": "b", "cap": "a,b", "gw": "c1"}
	sock.user_agent = "EndstepDesktop/9.9"
	sock.backoff = [0.1]
	sock.ping_interval = 60.0
	sock.pong_timeout = 0.3
	sock.handshake_timeout = 5.0
	add_child_autofree(sock)


func _wait_state(s: String, secs: float = 5.0) -> bool:
	var t := 0.0
	while sock.state != s and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return sock.state == s


func _wait_emits(sig: String, n: int, secs: float = 5.0) -> bool:
	var t := 0.0
	while get_signal_emit_count(sock, sig) < n and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return get_signal_emit_count(sock, sig) >= n


func test_hello_move_reauth_ready() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_eq(sock.cell_bearer, "ecb1.test.token")
	assert_eq(sock.cell_origin, cell.origin())
	assert_true(sock.last_url.contains("ticket=…"))
	assert_false(sock.last_url.contains("tk1"))
	assert_eq(gateway.count_of("HELLO"), 1)
	assert_eq(cell.count_of("HELLO"), 1)


func test_reconnects_after_drop() -> void:
	watch_signals(sock)
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_emits("ready_changed", 1))
	cell.drop_all()
	assert_true(await _wait_emits("ready_changed", 3))
	assert_eq(get_signal_parameters(sock, "ready_changed", 0), [true])
	assert_eq(get_signal_parameters(sock, "ready_changed", 1), [false])
	assert_eq(get_signal_parameters(sock, "ready_changed", 2), [true])
	assert_eq(gateway.count_of("HELLO"), 2)
	assert_eq(sock.cell_bearer, "ecb1.test.token")


func test_keepalive_ping_is_sent() -> void:
	sock.ping_interval = 0.2
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	await get_tree().create_timer(0.7).timeout
	assert_gt(cell.count_of("PING"), 1)
	assert_eq(sock.state, "ready")


func test_pong_timeout_reconnects() -> void:
	cell.replies.erase("PING")
	sock.ping_interval = 0.2
	watch_signals(sock)
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_emits("ready_changed", 3))
	assert_eq(get_signal_parameters(sock, "ready_changed", 1), [false])
	assert_eq(get_signal_parameters(sock, "ready_changed", 2), [true])


## Come il sito: qualunque messaggio ricevuto prova che la connessione è viva (dal vivo il server
## non sempre risponde PONG al PING senza payload e il principale si riconnetteva ogni 35 s).
func test_any_message_counts_as_alive() -> void:
	cell.replies["PING"] = ['{"type":"LISTS_CHANGED","payload":{}}']
	sock.ping_interval = 0.2
	watch_signals(sock)
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	await get_tree().create_timer(1.2).timeout
	assert_eq(sock.state, "ready")
	assert_eq(get_signal_emit_count(sock, "ready_changed"), 1, "nessuna riconnessione")


func test_close_does_not_reconnect() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	sock.close()
	await get_tree().create_timer(0.5).timeout
	assert_eq(sock.state, "closed")
	assert_eq(gateway.count_of("HELLO"), 1)


func test_close_4401_emits_unauthorized_without_reconnect() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.drop_all(4401)
	assert_true(await _wait_emits("unauthorized", 1))
	await get_tree().create_timer(0.5).timeout
	assert_eq(sock.state, "closed")
	assert_eq(gateway.count_of("HELLO"), 1)


func test_close_4426_is_fatal() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.drop_all(4426)
	assert_true(await _wait_emits("fatal_close", 1))
	assert_signal_emitted_with_parameters(sock, "fatal_close", [4426, "drop"])
	await get_tree().create_timer(0.5).timeout
	assert_eq(sock.state, "closed")
	assert_eq(gateway.count_of("HELLO"), 1)


func test_close_4403_is_fatal() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.drop_all(4403)
	assert_true(await _wait_emits("fatal_close", 1))
	assert_signal_emitted_with_parameters(sock, "fatal_close", [4403, "drop"])
	await get_tree().create_timer(0.5).timeout
	assert_eq(sock.state, "closed")
	assert_eq(gateway.count_of("HELLO"), 1)


func test_close_4429_long_backoff() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	cell.drop_all(4429)
	assert_true(await _wait_state("reconnecting"))
	assert_gt(sock._retry_wait, 50.0)
	await get_tree().create_timer(0.5).timeout
	assert_eq(sock.state, "reconnecting")
	assert_eq(gateway.count_of("HELLO"), 1)


func test_handshake_timeout_retries() -> void:
	gateway.replies.erase("HELLO")
	sock.handshake_timeout = 0.3
	sock.connect_gateway(CookieJar.new())
	var t := 0.0
	while gateway.count_of("HELLO") < 2 and t < 5.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_gte(gateway.count_of("HELLO"), 2)
	assert_ne(sock.state, "ready")


func test_move_when_ready_clears_credentials() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.send_all(JSON.stringify({"type": "MOVE", "payload": {"host": cell.host(), "origin": cell.origin(), "ticket": "tk2"}}))
	assert_true(await _wait_emits("ready_changed", 1))
	assert_eq(get_signal_parameters(sock, "ready_changed", 0), [false])
	assert_true(await _wait_emits("ready_changed", 2))
	assert_eq(sock.cell_bearer, "ecb1.test.token")


func test_send_returns_false_when_not_open() -> void:
	assert_false(sock.send("X", {}))
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_true(sock.send("LISTS_INTEREST", {"lists": []}))


func test_invalid_json_emits_protocol_error() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.send_all("{not json")
	await get_tree().create_timer(0.3).timeout
	assert_signal_emitted(sock, "protocol_error")
	assert_eq(sock.state, "ready")


func test_unknown_type_is_forwarded() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.send_all('{"type":"BRAND_NEW","payload":{"x":1}}')
	await get_tree().create_timer(0.3).timeout
	assert_signal_emitted_with_parameters(sock, "message", ["BRAND_NEW", {"x": 1}])


func test_handshake_sends_origin_of_base_url() -> void:
	# Il gateway reale risponde 403 all'handshake senza Origin (verifica go/no-go, Task 8).
	sock.connect_gateway(CookieJar.new())
	var headers: PackedStringArray = sock._peer.handshake_headers
	assert_has(headers, "Origin: " + gateway.origin())
	assert_has(headers, "User-Agent: EndstepDesktop/9.9")


func _wait_hello(server: FakeWsServer, n: int, secs: float = 5.0) -> bool:
	var t := 0.0
	while server.count_of("HELLO") < n and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return server.count_of("HELLO") >= n


func test_close_4307_moved_reconnects_to_instance() -> void:
	# Il gateway reale chiude con 4307 "MOVED:<istanza>;cell=<cell>": il sito si riconnette
	# subito con gw=<istanza> (verifica go/no-go, Task 8).
	var move: Array = gateway.replies["HELLO"]
	gateway.replies["HELLO"] = []
	sock.backoff = [30.0]
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_hello(gateway, 1))
	assert_true(sock.last_url.contains("gw=c1"))
	for c in gateway._conns:
		(c["peer"] as WebSocketPeer).close(4307, "MOVED:c7;cell=c7")
	assert_true(await _wait_hello(gateway, 2, 3.0), "riconnessione immediata, senza backoff")
	assert_true(sock.last_url.contains("gw=c7"), sock.last_url)
	assert_eq(sock.ws_params["gw"], "c1", "la configurazione non cambia")
	# dopo lo spostamento il flusso normale (MOVE, REAUTH_OK, HELLO_SNAPSHOT) arriva a ready
	gateway.replies["HELLO"] = move
	gateway.send_all(move[0])
	assert_true(await _wait_state("ready", 3.0))


func test_move_uses_target_instance_as_gw() -> void:
	gateway.replies["HELLO"] = [JSON.stringify({"type": "MOVE", "payload": {"to": "c5", "cell": "c5", "host": cell.host(), "origin": cell.origin(), "ticket": "tk1"}})]
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_true(sock.last_url.contains("gw=c5"), sock.last_url)


func test_parse_moved() -> void:
	assert_eq(EndstepSocket.parse_moved("MOVED:c7;cell=c7"), "c7")
	assert_eq(EndstepSocket.parse_moved("MOVED:c2"), "c2")
	assert_eq(EndstepSocket.parse_moved("MOVED:;cell=c7"), "")
	assert_eq(EndstepSocket.parse_moved("MOVED:a b"), "")
	assert_eq(EndstepSocket.parse_moved("going away"), "")



func test_move_followed_by_immediate_close_is_not_lost() -> void:
	# Il gateway reale manda MOVE e chiude con 4307 "Move to cell" 1 ms dopo: il MOVE
	# arriva nello stesso poll della chiusura e va letto comunque (verifica go/no-go, Task 8).
	var move: String = gateway.replies["HELLO"][0]
	gateway.replies["HELLO"] = []
	sock.backoff = [30.0]
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_hello(gateway, 1))
	gateway.send_all(move)
	gateway.drop_all(4307)
	assert_true(await _wait_state("ready", 3.0))
	assert_eq(gateway.connection_count, 1)
	assert_eq(cell.count_of("HELLO"), 1)


func test_move_with_invalid_target_keeps_gw() -> void:
	gateway.replies["HELLO"] = [JSON.stringify({"type": "MOVE", "payload": {"to": "c1&ticket=x", "cell": "c1", "host": cell.host(), "origin": cell.origin(), "ticket": "tk1"}})]
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_true(sock.last_url.contains("gw=c1&"), sock.last_url)
	assert_false(sock.last_url.contains("%26ticket"), sock.last_url)


func test_envelope_received_carries_match_id() -> void:
	cell.replies["HELLO"].append('{"type":"GAME_EVENT","matchId":"m9","payload":{"type":"E"}}')
	watch_signals(sock)
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	var found := false
	for i in get_signal_emit_count(sock, "envelope_received"):
		var m: Dictionary = get_signal_parameters(sock, "envelope_received", i)[0]
		if m["type"] == "GAME_EVENT":
			found = true
			assert_eq(m["matchId"], "m9")
			assert_eq(m["payload"]["type"], "E")
	assert_true(found)


## Fix round 2 del Task 18: durante l'handshake (peer aperto, stato "gateway") send() non scrive
## nulla e restituisce false. Dal vivo un CONCEDE mandato così finiva sul gateway e si perdeva.
func test_send_before_ready_returns_false_and_writes_nothing() -> void:
	gateway.replies.erase("HELLO") # niente MOVE: si resta sul gateway con il peer aperto
	sock.connect_gateway(CookieJar.new())
	var t := 0.0
	while gateway.count_of("HELLO") < 1 and t < 5.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_eq(sock.state, "gateway")
	assert_false(sock.send("GAME_ACTION", {"type": "CONCEDE", "matchId": "m1"}))
	await get_tree().create_timer(0.2).timeout
	assert_eq(gateway.count_of("GAME_ACTION"), 0)
	assert_eq(gateway.count_of("HELLO"), 1, "l'handshake interno passa ancora")


func test_send_when_ready_writes() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_true(sock.send("CHAT", {"message": "x"}))
	var t := 0.0
	while cell.count_of("CHAT") < 1 and t < 5.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_eq(cell.count_of("CHAT"), 1)


# --- spostamento sulla cell di un tavolo (`fe` di client-*.js) ---

func _cell_socket(c: String, ticket := "tkMOVE7788") -> Dictionary:
	return {"cell": c, "host": "%s.%s" % [c, gateway.host()], "ticket": ticket}


func _log_text() -> String:
	return FileAccess.get_file_as_string("%s/endstep-%s.log" % [Log.DIR, Time.get_date_string_from_system()])


func test_move_to_cell_reopens_on_table_cell() -> void:
	var other := FakeWsServer.new()
	add_child_autofree(other)
	other.start()
	other.replies["HELLO"] = [
		JSON.stringify({"type": "REAUTH_OK", "payload": {"cellCredential": {"cell": "c2",
			"origin": other.origin(), "bearer": "ecb1.c2.token"}}}),
		JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}}),
	]
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_eq(sock.current_cell(), "c1", "da MOVE.cell")
	watch_signals(sock)
	var cs := _cell_socket("c2")
	sock.test_cell_hosts[cs["host"]] = other.host()
	var old := Log.debug_enabled
	Log.debug_enabled = true
	assert_true(sock.move_to_cell(cs))
	assert_eq(sock.state, "cell")
	assert_eq(sock.cell_origin, "", "credenziali della cell vecchia azzerate")
	assert_eq(sock.cell_bearer, "")
	assert_signal_emitted_with_parameters(sock, "ready_changed", [false])
	assert_true(await _wait_state("ready"))
	Log.debug_enabled = old
	assert_eq(other.count_of("HELLO"), 1)
	assert_eq(sock.current_cell(), "c2")
	assert_eq(sock.cell_bearer, "ecb1.c2.token")
	assert_true(sock.last_url.contains("ticket=…"))
	assert_false(sock.last_url.contains("tkMOVE7788"))
	assert_false(_log_text().contains("tkMOVE7788"), "il ticket non va nei log")
	# Di nuovo la stessa cell: nulla.
	assert_false(sock.move_to_cell(_cell_socket("c2", "tkOther")))
	assert_eq(other.count_of("HELLO"), 1)


func test_move_to_same_cell_does_nothing() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	assert_false(sock.move_to_cell(_cell_socket("c1")))
	assert_eq(sock.state, "ready")
	assert_signal_not_emitted(sock, "ready_changed")
	assert_eq(sock.cell_bearer, "ecb1.test.token")


func test_move_to_cell_rejects_invalid() -> void:
	assert_false(sock.move_to_cell(_cell_socket("c2")), "socket non aperto")
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	var base := gateway.host()
	for cs in [
		{"cell": "c2", "host": "c2.evil.example", "ticket": "t"},
		{"cell": "c2", "host": "c3." + base, "ticket": "t"},
		{"cell": "c2", "host": "c2", "ticket": "t"},
		{"cell": "x2", "host": "x2." + base, "ticket": "t"},
		{"cell": "c2", "host": "c2." + base, "ticket": ""},
		{"cell": "c2", "host": "c2." + base, "ticket": "x".repeat(2049)},
		{"cell": "c2", "host": "c2." + base},
		{"cell": 2, "host": "c2." + base, "ticket": "t"},
	]:
		assert_false(sock.move_to_cell(cs), str(cs).left(80))
	assert_eq(sock.state, "ready")
	assert_true(EndstepSocket.valid_cell_host("c2", "c2.endstep.cc", "endstep.cc"))
	assert_false(EndstepSocket.valid_cell_host("c2", "c2.endstep.cc.evil", "endstep.cc"))
	assert_false(EndstepSocket.valid_cell_host("c2", ".endstep.cc", "endstep.cc"))
