extends GutTest


func test_decode_rejects_non_object() -> void:
	assert_eq(Messages.decode("[1,2]"), {})
	assert_eq(Messages.decode("non json"), {})


func test_decode_rejects_missing_type() -> void:
	assert_eq(Messages.decode('{"payload":{}}'), {})
	assert_eq(Messages.decode('{"type":5}'), {})


func test_decode_rejects_non_dict_payload() -> void:
	assert_eq(Messages.decode('{"type":"X","payload":[1]}'), {})
	assert_eq(Messages.decode('{"type":"X","payload":"s"}'), {})


func test_decode_defaults_missing_payload() -> void:
	assert_eq(Messages.decode('{"type":"PING"}'), {"type": "PING", "payload": {}})


func test_decode_accepts_valid() -> void:
	var d := Messages.decode('{"type":"PING","payload":{"n":3},"timestamp":9}')
	assert_eq(d["type"], "PING")
	assert_eq(d["payload"]["n"], 3)
	assert_eq(d["timestamp"], 9)


func test_encode_wraps_payload() -> void:
	var d: Dictionary = JsonUtil.parse(Messages.encode("VIEW", {"view": "x"}))
	assert_eq(d, {"type": "VIEW", "payload": {"view": "x"}})


func test_hello_shape() -> void:
	assert_eq(Messages.hello(), {"type": "HELLO", "payload": {"resume": {}}})


func test_to_wire_roundtrip() -> void:
	var m := Messages.game_attach("m1")
	assert_eq(Messages.decode(Messages.to_wire(m)), m)


func test_game_action_keeps_action_type() -> void:
	var m := Messages.game_action("m1", {"type": "PASS_PRIORITY"}, 25)
	assert_eq(m["type"], "GAME_ACTION")
	var p: Dictionary = m["payload"]
	assert_eq(p["type"], "PASS_PRIORITY")
	assert_eq(p["matchId"], "m1")
	assert_eq(p["promptVersion"], 25)
	assert_eq(String(p["actionId"]).length(), 36)
	var m2 := Messages.game_action("m1", {"type": "X"})
	assert_ne(m2["payload"]["actionId"], p["actionId"])
	assert_false(m2["payload"].has("promptVersion"))


func test_attach_without_since_seq_has_only_ticket() -> void:
	var m := Messages.attach("t")
	assert_eq(m["type"], "ATTACH")
	assert_eq(m["payload"], {"ticket": "t"})
	assert_eq(Messages.attach("t", 7)["payload"]["sinceSeq"], 7)


# --- I4: log dei messaggi ricevuti senza payload completi ----------------------------------------

func _log_text() -> String:
	return FileAccess.get_file_as_string("%s/endstep-%s.log" % [Log.DIR, Time.get_date_string_from_system()])


func test_log_received_summarizes_game_frames() -> void:
	var mark := "lg-%d" % Time.get_ticks_usec()
	var old := Log.debug_enabled
	Log.debug_enabled = true
	var st := {"gameId": "g1", "sequenceNumber": 7, "players": [{"name": "SEGRETO_STATO"}]}
	Messages.log_received(mark + " << ", {"type": "GAME_STATE", "matchId": "m1", "seq": 9, "payload": st})
	Messages.log_received(mark + " << ", {"type": "GAME_DELTA", "matchId": "m1", "seq": 10,
		"payload": {"baseSeq": 9, "patch": {"state": {"x": "SEGRETO_DELTA"}}}})
	Messages.log_received(mark + " << ", {"type": "ATTACH", "payload": {"matchId": "m1", "fromSeq": 1,
		"headSeq": 3, "frames": [{"type": "GAME_STATE", "payload": {"x": "SEGRETO_FRAME"}}]}})
	Log.debug_enabled = false
	Messages.log_received(mark + " << ", {"type": "GAME_OVER", "matchId": "m1",
		"payload": {"gameId": "g1", "winnerId": "1", "players": [{"name": "SEGRETO_FINE"}]}})
	Messages.log_received(mark + " << ", {"type": "ERROR", "payload": {"code": "bad", "message": "x ecb1.a.b"}})
	Log.debug_enabled = old
	var text := _log_text()
	for s in ["SEGRETO_STATO", "SEGRETO_DELTA", "SEGRETO_FRAME", "SEGRETO_FINE", "ecb1.a.b"]:
		assert_false(text.contains(s), s)
	assert_true(text.contains(mark + " << GAME_STATE"))
	assert_true(text.contains(mark + " << GAME_OVER"), "GAME_OVER anche senza debug")
	assert_true(text.contains(mark + " << ERROR"), "ERROR anche senza debug")
	assert_true(text.contains("\"code\":\"bad\""))
	assert_true(text.contains("\"winnerId\":\"1\""))
	assert_true(text.contains("\"frames\":1"))
