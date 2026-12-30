extends GutTest

func _base() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/game_state_initial.json"))


func test_hashv2_state_players_and_pending() -> void:
	var b := _base()
	var seq: int = int(b["sequenceNumber"])
	var life1: int = int(b["players"][1]["life"])
	var d := {"baseSeq": seq, "hashV": 2, "pendingAction": {"type": "PRIORITY", "promptVersion": 9},
			"patch": {"state": {"turnNumber": 3, "sequenceNumber": seq + 1},
			"players": [{"i": 0, "life": 11}]}}
	var n: Variant = GameDelta.apply(b, d)
	assert_not_null(n)
	assert_eq(int(n["turnNumber"]), 3)
	assert_eq(int(n["sequenceNumber"]), seq + 1)
	assert_eq(int(n["players"][0]["life"]), 11)
	assert_eq(int(n["players"][1]["life"]), life1)
	assert_eq(n["pendingAction"]["promptVersion"], 9)
	assert_eq(n["players"][0]["name"], b["players"][0]["name"], "campi non toccati restano")
	assert_eq(int(b["players"][0]["life"]), int(_base()["players"][0]["life"]), "base intatta")
	# senza pendingAction nel payload, sparisce
	d.erase("pendingAction")
	assert_false((GameDelta.apply(b, d) as Dictionary).has("pendingAction"))


func test_hashv4_zones_stack_priv() -> void:
	var b := _base()
	b["players"][0]["hand"] = [{"id": "h1", "name": "A"}]
	b["players"][0]["graveyard"] = []
	var d := {"baseSeq": 123, "hashV": 4, "patch": {"state": {},
			"stack": {"a": [{"v": {"id": "s1", "name": "Bolt"}}]},
			"zones": [{"i": 0, "graveyard": {"a": [{"v": {"id": "g1", "name": "Swamp"}}]}}],
			"priv": {"players": [{"i": 0, "set": {"hand": [{"id": "h2", "name": "B"}], "life": 1},
					"unset": ["libraryTop"]}], "keywordReminders": {"x": 1}}}}
	var n: Variant = GameDelta.apply(b, d)
	assert_not_null(n)
	assert_eq(n["stack"][0]["name"], "Bolt")
	assert_eq(n["players"][0]["graveyard"][0]["name"], "Swamp")
	assert_eq(n["players"][0]["hand"][0]["id"], "h2")
	assert_ne(int(n["players"][0]["life"]), 1, "life non è un campo privato")
	assert_eq(n["keywordReminders"], {"x": 1})
	# con hashV 2 zones/stack si ignorano
	d["hashV"] = 2
	assert_eq((GameDelta.apply(b, d) as Dictionary)["stack"], b["stack"])


func test_unknown_or_malformed_returns_null() -> void:
	var b := _base()
	assert_null(GameDelta.apply(b, {"hashV": 9, "patch": {}}))
	assert_null(GameDelta.apply(b, {"hashV": 2}))
	assert_null(GameDelta.apply(b, {"hashV": 4, "patch": {"stack": {"a": [1]}}}))
	assert_null(GameDelta.apply(b, {"hashV": 4, "patch": {"stack": {"zz": 1}}}))
