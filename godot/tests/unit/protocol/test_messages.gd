extends GutTest


func test_decode_rejects_non_object() -> void:
	assert_eq(Messages.decode("[1,2]"), {})
	assert_eq(Messages.decode("non json"), {})


func test_decode_rejects_missing_type() -> void:
	assert_eq(Messages.decode('{"a":1}'), {})
	assert_eq(Messages.decode('{"type":5}'), {})


func test_decode_accepts_valid() -> void:
	var d := Messages.decode('{"type":"PING","n":3}')
	assert_eq(d["type"], "PING")
	assert_eq(d["n"], 3)


func test_encode_adds_type() -> void:
	var d: Dictionary = JsonUtil.parse(Messages.encode("VIEW", {"name": "x"}))
	assert_eq(d["type"], "VIEW")
	assert_eq(d["name"], "x")


func test_game_action_adds_ids() -> void:
	var m := Messages.game_action("m1", {"type": "PASS_PRIORITY"}, 25)
	assert_eq(m["matchId"], "m1")
	assert_eq(m["promptVersion"], 25)
	assert_eq(String(m["actionId"]).length(), 36)
	assert_eq(m["type"], "PASS_PRIORITY")
	assert_ne(Messages.game_action("m1", {}, -1)["actionId"], m["actionId"])
	assert_false(Messages.game_action("m1", {}, -1).has("promptVersion"))


func test_attach_without_since_seq_has_only_ticket() -> void:
	var m := Messages.attach("t")
	assert_eq(m["ticket"], "t")
	assert_false(m.has("sinceSeq"))
	assert_eq(Messages.attach("t", 7)["sinceSeq"], 7)
