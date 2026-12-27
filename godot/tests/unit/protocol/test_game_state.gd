extends GutTest

const FIXTURE := "res://tests/fixtures/game_state_initial.json"


func _load() -> Dictionary:
	return JsonUtil.parse(FileAccess.get_file_as_string(FIXTURE))


func test_game_state_parses_fixture() -> void:
	var gs := GameState.from_dict(_load())
	assert_not_null(gs)
	assert_eq(gs.players.size(), 2)
	assert_eq(gs.players[0].life, 20)
	assert_eq(gs.turn_number, 0)
	assert_eq(gs.pending_action.type, "YES_NO")
	assert_eq(gs.pending_action.string_options, ["Play first", "Draw first"])
	assert_eq(gs.pending_action.prompt_version, 1)
	assert_eq(gs.pending_action.min_count, int(_load()["pendingAction"].get("min", 0)))
	assert_eq(gs.pending_action.max_count, int(_load()["pendingAction"].get("max", 0)))


func test_hidden_card_detected() -> void:
	var c := Card.from_dict({"id": 3, "name": "Hidden card", "faceDown": true})
	assert_true(c.is_hidden())
	var c2 := Card.from_dict({"id": 4, "name": "", "faceDown": true})
	assert_true(c2.is_hidden())
	assert_false(Card.from_dict({"id": 5, "name": "Island"}).is_hidden())


func test_game_state_rejects_missing_players() -> void:
	assert_null(GameState.from_dict({"gameId": "x"}))
	assert_null(GameState.from_dict({"players": []}))
	assert_null(GameState.from_dict({"gameId": "x", "players": "no"}))


func test_cards_are_parsed() -> void:
	var d := _load()
	d["players"][0]["hand"] = [{"id": "7", "name": "Island", "power": "2", "tapped": true, "types": ["Land"]}]
	var gs := GameState.from_dict(d)
	var c: Card = gs.players[0].hand[0]
	assert_eq(c.id, 7)
	assert_eq(c.power, 2)
	assert_true(c.tapped)
	assert_eq(c.types, ["Land"])
