extends GutTest

var server: FakeWsServer
var ws: RawWebSocket


func before_each() -> void:
	server = FakeWsServer.new()
	add_child_autofree(server)
	server.start()
	ws = RawWebSocket.new()
	ws.handshake_headers = PackedStringArray(["User-Agent: test", "Origin: https://endstep.cc"])


func _pump(cond: Callable, secs: float = 5.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		ws.poll()
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	return cond.call()


func test_text_roundtrip() -> void:
	server.replies["PING"] = ['{"type":"PONG","payload":{"n":1}}']
	assert_eq(ws.connect_to_url("ws://%s/ws?a=1" % server.host()), OK)
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	assert_eq(ws.send_text('{"type":"PING","payload":{}}'), OK)
	assert_true(await _pump(func(): return ws.get_available_packet_count() > 0))
	assert_eq(ws.get_packet().get_string_from_utf8(), '{"type":"PONG","payload":{"n":1}}')
	assert_eq(server.count_of("PING"), 1)


func test_large_message() -> void:
	var big := "x".repeat(60000) # oltre 65535 il WebSocketPeer del server finto non invia
	server.replies["BIG"] = [JSON.stringify({"type": "BIG", "payload": {"s": big}})]
	ws.connect_to_url("ws://%s/ws" % server.host())
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	ws.send_text(JSON.stringify({"type": "BIG", "payload": {"s": "y".repeat(300)}}))
	assert_true(await _pump(func(): return ws.get_available_packet_count() > 0))
	var m := Messages.decode(ws.get_packet().get_string_from_utf8())
	assert_eq(str(m["payload"]["s"]).length(), 60000)
	assert_eq(str(server.received[0]["payload"]["s"]).length(), 300)


func test_message_then_close_keeps_message() -> void:
	ws.connect_to_url("ws://%s/ws" % server.host())
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	server.send_all('{"type":"MOVE","payload":{"to":"c1"}}')
	server.drop_all(4307)
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_CLOSED))
	assert_eq(ws.get_close_code(), 4307)
	assert_eq(ws.get_close_reason(), "drop")
	assert_eq(ws.get_available_packet_count(), 1)
	assert_eq(Messages.decode(ws.get_packet().get_string_from_utf8())["type"], "MOVE")


func test_client_close() -> void:
	ws.connect_to_url("ws://%s/ws" % server.host())
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	ws.close(1000, "bye")
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_CLOSED))
	assert_eq(ws.send_text("x"), FAILED)


func test_connection_refused_closes() -> void:
	var port := server.port
	server.queue_free()
	await get_tree().process_frame
	ws.connect_to_url("ws://127.0.0.1:%d/ws" % port)
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_CLOSED))
