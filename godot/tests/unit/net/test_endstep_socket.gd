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
