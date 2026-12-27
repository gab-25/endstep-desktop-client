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
