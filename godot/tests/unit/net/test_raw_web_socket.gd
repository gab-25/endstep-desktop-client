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


# --- rami scritti a mano, senza rete: byte iniettati nel buffer ------------------
# Senza stream (`_tcp` null) i frame in uscita finiscono in `_sent`.

func _frame(op: int, payload: PackedByteArray, fin := true) -> PackedByteArray:
	var f := PackedByteArray([(0x80 if fin else 0) | op])
	var n := payload.size()
	if n < 126:
		f.append(n)
	elif n < 65536:
		f.append_array([126, (n >> 8) & 0xff, n & 0xff])
	else:
		f.append(127)
		for k in range(7, -1, -1):
			f.append((n >> (8 * k)) & 0xff)
	f.append_array(payload)
	return f


func _open_ws() -> RawWebSocket:
	var w := RawWebSocket.new()
	w._phase = "open"
	w._state = WebSocketPeer.STATE_OPEN
	return w


func _sent_ops(w: RawWebSocket) -> Array:
	var ops := []
	for f in w._sent:
		ops.append((f as PackedByteArray)[0] & 0x0f)
	return ops


func _handshake_ws(head: String) -> RawWebSocket:
	var w := RawWebSocket.new()
	w._phase = "handshake"
	w._state = WebSocketPeer.STATE_CONNECTING
	w._key = "dGhlIHNhbXBsZSBub25jZQ=="
	w._in.append_array(head.to_utf8_buffer())
	w._handle_handshake(true)
	return w


func test_handshake_accepts_valid() -> void:
	# Esempio della RFC 6455: chiave "dGhlIHNhbXBsZSBub25jZQ==" → accept "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
	var w := _handshake_ws("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n")
	assert_eq(w.get_ready_state(), WebSocketPeer.STATE_OPEN)


func test_handshake_rejects_bad_accept() -> void:
	var w := _handshake_ws("HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: AAAA\r\n\r\n")
	assert_eq(w.get_ready_state(), WebSocketPeer.STATE_CLOSED)


func test_handshake_rejects_non_101() -> void:
	var w := _handshake_ws("HTTP/1.1 403 Forbidden\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n")
	assert_eq(w.get_ready_state(), WebSocketPeer.STATE_CLOSED)


func test_handshake_header_too_long() -> void:
	var w := _handshake_ws("HTTP/1.1 101 Switching Protocols\r\nX: " + "a".repeat(17000))
	assert_eq(w.get_ready_state(), WebSocketPeer.STATE_CLOSED)


func test_fragmented_message_with_ping_in_between() -> void:
	var w := _open_ws()
	w._in.append_array(_frame(0x1, "ab".to_utf8_buffer(), false))
	w._in.append_array(_frame(0x9, "p".to_utf8_buffer()))
	w._in.append_array(_frame(0x0, "cd".to_utf8_buffer(), false))
	w._in.append_array(_frame(0x0, "ef".to_utf8_buffer(), true))
	w._parse_frames()
	assert_eq(w.get_available_packet_count(), 1)
	assert_eq(w.get_packet().get_string_from_utf8(), "abcdef")
	assert_eq(_sent_ops(w), [0xA])


func test_server_ping_gets_pong() -> void:
	var w := _open_ws()
	w._in.append_array(_frame(0x9, "xyz".to_utf8_buffer()))
	w._parse_frames()
	assert_eq(_sent_ops(w), [0xA])
	var f: PackedByteArray = w._sent[0]
	assert_eq(f[1], 0x80 | 3, "pong mascherato con lo stesso payload")
	var mask := f.slice(2, 6)
	var data := f.slice(6)
	for k in data.size():
		data[k] = data[k] ^ mask[k % 4]
	assert_eq(data.get_string_from_utf8(), "xyz")
	assert_eq(w.get_available_packet_count(), 0)


func test_64bit_length_frame() -> void:
	var w := _open_ws()
	var big := "z".repeat(70000).to_utf8_buffer()
	w._in.append_array(_frame(0x1, big))
	w._parse_frames()
	assert_eq(w.get_available_packet_count(), 1)
	assert_eq(w.get_packet().size(), 70000)


func test_frame_split_across_polls() -> void:
	var w := _open_ws()
	var bytes := _frame(0x1, "x".repeat(300).to_utf8_buffer())
	w._in.append_array(bytes.slice(0, 1))
	w._parse_frames()
	w._in.append_array(bytes.slice(1, 3))
	w._parse_frames()
	w._in.append_array(bytes.slice(3, 100))
	w._parse_frames()
	assert_eq(w.get_available_packet_count(), 0)
	w._in.append_array(bytes.slice(100))
	w._parse_frames()
	assert_eq(w.get_available_packet_count(), 1)
	assert_eq(w.get_packet().size(), 300)


func test_rejects_negative_or_oversized_length() -> void:
	var w := _open_ws()
	w._in.append_array(PackedByteArray([0x81, 127, 0x80, 0, 0, 0, 0, 0, 0, 1]))
	w._parse_frames()
	assert_eq(w.get_ready_state(), WebSocketPeer.STATE_CLOSED)
	assert_eq(w.get_close_code(), 1002)
	var w2 := _open_ws()
	w2._in.append_array(PackedByteArray([0x81, 127, 0, 0, 0, 0, 0x01, 0x00, 0x00, 0x01]))
	w2._parse_frames()
	assert_eq(w2.get_ready_state(), WebSocketPeer.STATE_CLOSED)
	assert_eq(w2.get_close_code(), 1009)
	assert_eq(w2.get_available_packet_count(), 0)


func test_fragments_over_limit_are_rejected() -> void:
	var w := _open_ws()
	w.max_message_size = 10
	w._in.append_array(_frame(0x1, "123456".to_utf8_buffer(), false))
	w._in.append_array(_frame(0x0, "789012".to_utf8_buffer(), true))
	w._parse_frames()
	assert_eq(w.get_close_code(), 1009)
	assert_eq(w.get_available_packet_count(), 0)


func test_masked_server_frame_is_rejected() -> void:
	var w := _open_ws()
	w._in.append_array(PackedByteArray([0x81, 0x81, 1, 2, 3, 4, 0x61]))
	w._parse_frames()
	assert_eq(w.get_close_code(), 1002)
	assert_eq(w.get_available_packet_count(), 0)


func test_continuation_without_start_is_rejected() -> void:
	var w := _open_ws()
	w._in.append_array(_frame(0x0, "x".to_utf8_buffer()))
	w._parse_frames()
	assert_eq(w.get_close_code(), 1002)
	assert_eq(w.get_available_packet_count(), 0)


func test_messages_before_close_frame_stay_readable() -> void:
	var w := _open_ws()
	w._in.append_array(_frame(0x1, "m".to_utf8_buffer()))
	var close := PackedByteArray([0x10, 0xD3]) # 4307
	close.append_array("Move to cell".to_utf8_buffer())
	w._in.append_array(_frame(0x8, close))
	w._in.append_array(_frame(0x1, "dopo".to_utf8_buffer()))
	w._parse_frames()
	assert_eq(w.get_close_code(), 4307)
	assert_eq(w.get_close_reason(), "Move to cell")
	assert_eq(w.get_available_packet_count(), 1)
	assert_eq(_sent_ops(w), [0x8])


func test_dns_resolution_is_non_blocking() -> void:
	var t0 := Time.get_ticks_msec()
	assert_eq(ws.connect_to_url("ws://localhost:%d/ws" % server.port), OK)
	assert_lt(Time.get_ticks_msec() - t0, 500)
	assert_true(["resolving", "tcp", "handshake", "open"].has(ws._phase))
	assert_eq(ws.get_ready_state(), WebSocketPeer.STATE_CONNECTING)
	ws.close()


func test_dns_failure_reports_error() -> void:
	var err := ws.connect_to_url("ws://nonexistent.invalid:%d/ws" % server.port)
	if err == OK:
		assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_CLOSED, 15.0))
	assert_eq(ws.get_ready_state(), WebSocketPeer.STATE_CLOSED)
	assert_eq(ws.last_error, "resolve_failed")


func test_close_while_resolving_does_not_leak_to_next() -> void:
	var a := RawWebSocket.new()
	a.connect_to_url("ws://example.invalid:%d/ws" % server.port)
	a.close()
	assert_eq(ws.connect_to_url("ws://localhost:%d/ws" % server.port), OK)
	assert_true(await _pump(func(): return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	assert_eq(server.connection_count, 1)
