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
	sock = EndstepSocket.new()
	sock.base_url = gateway.origin()
	sock.ws_params = {"mv": 1, "pv": 1, "build": "b", "cap": "a,b", "gw": "c1"}
	sock.user_agent = "EndstepDesktop/9.9"
	sock.backoff = [0.1]
	sock.ping_interval = 0.2
	sock.pong_timeout = 0.5
	add_child_autofree(sock)


func _wait_state(s: String, secs: float = 5.0) -> bool:
	var t := 0.0
	while sock.state != s and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return sock.state == s


func test_hello_move_reauth_ready() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	assert_eq(sock.cell_bearer, "ecb1.test.token")
	assert_eq(sock.cell_origin, cell.origin())
	assert_true(sock.last_url.contains("ticket=tk1"))
	assert_eq(gateway.count_of("HELLO"), 1)
	assert_eq(cell.count_of("HELLO"), 1)


func test_reconnects_after_drop() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	watch_signals(sock)
	cell.drop_all()
	assert_true(await _wait_state("reconnecting"))
	assert_true(await _wait_state("ready"))
	assert_signal_emit_count(sock, "ready_changed", 2)
	assert_eq(get_signal_parameters(sock, "ready_changed", 0), [false])
	assert_eq(gateway.count_of("HELLO"), 2)


func test_keepalive_ping_is_sent() -> void:
	cell.replies["PING"] = ['{"type":"PONG"}']
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_state("ready"))
	await get_tree().create_timer(0.7).timeout
	assert_gt(cell.count_of("PING"), 1)
	assert_eq(sock.state, "ready")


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
