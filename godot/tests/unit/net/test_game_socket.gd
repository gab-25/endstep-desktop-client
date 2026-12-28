extends GutTest

var server: FakeWsServer
var sock: GameSocket


func before_each() -> void:
	server = FakeWsServer.new()
	add_child_autofree(server)
	server.start()
	sock = GameSocket.new()
	sock.user_agent = "EndstepDesktop/9.9"
	add_child_autofree(sock)


func _fixture() -> String:
	return FileAccess.get_file_as_string("res://tests/fixtures/game_state_initial.json")


func _wait_for(cond: Callable, secs: float = 5.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	return cond.call()


func test_attach_then_state() -> void:
	server.replies["ATTACH"] = [
		'{"type":"ATTACHED","payload":{"matchId":"m1","audience":"player","engine":"forge","acts":[]}}',
		'{"type":"GAME_STATE","payload":%s}' % _fixture(),
	]
	watch_signals(sock)
	sock.open(server.origin(), "/play/forge-a-k-2/ws", "tkt-1")
	assert_true(await _wait_for(func(): return get_signal_emit_count(sock, "state_received") > 0))
	assert_signal_emitted(sock, "attached")
	var st: GameState = get_signal_parameters(sock, "state_received")[0]
	assert_eq(st.players.size(), 2)
	assert_eq(server.received[0]["type"], "ATTACH")
	assert_eq(server.received[0]["payload"]["ticket"], "tkt-1")
	assert_false(sock.last_url.contains("?"))
	assert_true(sock.last_url.ends_with("/play/forge-a-k-2/ws"))


func test_bad_state_emits_protocol_error() -> void:
	server.replies["ATTACH"] = ['{"type":"GAME_STATE","payload":{"foo":1}}']
	watch_signals(sock)
	sock.open(server.origin(), "/x/ws", "t")
	assert_true(await _wait_for(func(): return get_signal_emit_count(sock, "protocol_error") > 0))
	assert_signal_not_emitted(sock, "state_received")


## Come il sito: il GAME_DELTA si consegna (con il seq dell'involucro) e il RESYNC lo decide il
## servizio partita, non il socket.
func test_delta_is_delivered_without_resync() -> void:
	server.replies["ATTACH"] = ['{"type":"GAME_DELTA","seq":7,"payload":{"baseSeq":5}}']
	watch_signals(sock)
	sock.open(server.origin(), "/x/ws", "t")
	assert_true(await _wait_for(func(): return get_signal_emit_count(sock, "delta_received") > 0))
	assert_eq(get_signal_parameters(sock, "delta_received"), [{"baseSeq": 5}, 7])
	await get_tree().create_timer(0.2).timeout
	assert_eq(server.count_of("RESYNC"), 0)


func test_request_resync_sends_resync() -> void:
	sock.open(server.origin(), "/x/ws", "t")
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") > 0))
	assert_true(sock.request_resync())
	assert_true(await _wait_for(func(): return server.count_of("RESYNC") == 1))


func test_action_not_resent_after_reconnect() -> void:
	watch_signals(sock)
	sock.open(server.origin(), "/x/ws", "t")
	assert_true(await _wait_for(func(): return server.count_of("ATTACH") > 0))
	sock.send_action(Messages.game_action("m1", {"type": "PASS_PRIORITY"}))
	assert_true(await _wait_for(func(): return server.count_of("GAME_ACTION") > 0))
	server.drop_all()
	assert_true(await _wait_for(func(): return get_signal_emit_count(sock, "closed") > 0))
	await get_tree().create_timer(0.5).timeout
	assert_eq(server.count_of("GAME_ACTION"), 1)
	assert_eq(server.connection_count, 1)


func test_send_action_returns_false_when_not_open() -> void:
	watch_signals(sock)
	assert_false(sock.send_action(Messages.game_action("m1", {"type": "PASS_PRIORITY"})))
	assert_signal_emitted(sock, "action_error")


func test_handshake_sends_origin() -> void:
	sock.origin = "https://endstep.cc"
	sock.open(server.origin(), "/play/forge-a-k-2/ws", "tkt-1")
	var headers: PackedStringArray = sock._peer.handshake_headers
	assert_has(headers, "Origin: https://endstep.cc")



func test_game_over_followed_by_close_is_delivered() -> void:
	server.replies["ATTACH"] = ['{"type":"GAME_OVER","payload":{"winner":"p1"}}']
	server.close_after_reply["ATTACH"] = 1000
	watch_signals(sock)
	sock.open(server.origin(), "/x/ws", "t")
	assert_true(await _wait_for(func(): return get_signal_emit_count(sock, "closed") > 0))
	assert_signal_emitted(sock, "game_over")


func test_game_socket_handshake_timeout() -> void:
	var silent := TCPServer.new()
	silent.listen(0, "127.0.0.1")
	var held: Array = []
	sock.handshake_timeout = 0.5
	watch_signals(sock)
	sock.open("http://127.0.0.1:%d" % silent.get_local_port(), "/x/ws", "t")
	var t0 := Time.get_ticks_msec()
	var ok := await _wait_for(func():
		if silent.is_connection_available():
			held.append(silent.take_connection())
		return get_signal_emit_count(sock, "closed") > 0, 5.0)
	assert_true(ok)
	assert_eq(get_signal_parameters(sock, "closed")[0], "timeout")
	assert_lt(Time.get_ticks_msec() - t0, 3000)
	silent.stop()
