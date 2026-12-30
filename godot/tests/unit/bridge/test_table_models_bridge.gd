extends GutTest

const DIR := "res://tests/fixtures/lobby/"
const HOST := "00000000-0000-4000-8000-000000000028"
const GUEST := "00000000-0000-4000-8000-000000000033"
const DECK := "00000000-0000-4000-8000-000000000002"


func _load(name: String) -> Variant:
	return JsonUtil.parse(FileAccess.get_file_as_string(DIR + name))


func test_table_from_create_response() -> void:
	var d: Dictionary = _load("lobby_create.json")
	var t := TableInfo.from_dict(d)
	assert_eq(t.id, "00000000-0000-4000-8000-000000000029")
	assert_eq(t.name, "Recon table")
	assert_eq(t.status, "waiting")
	assert_true(t.is_private)
	assert_eq(t.invite_code, "INVITE01")
	assert_eq(t.host_user_id, HOST)
	assert_eq(t.config["format"], "constructed")
	assert_eq(t.cell, "c1", "cell da cellSocket.cell")
	assert_eq(t.seats.size(), 1)
	var s: SeatInfo = t.seats[0]
	assert_eq(s.index, 0)
	assert_eq(s.user_id, HOST)
	assert_eq(s.username, "player_a")
	assert_true(s.is_host)
	assert_false(s.is_bot)
	assert_eq(s.deck_id, "")
	assert_true(t.is_host(HOST))
	assert_false(t.is_host(GUEST))
	assert_false(t.is_host(""))
	assert_eq(t.raw, d)


func test_table_from_lobby_update() -> void:
	var env: Dictionary = _load("lobby_update_ws.json")
	var t := TableInfo.from_dict(env["payload"])
	assert_eq(t.name, "Recon table 2")
	assert_eq(t.cell, "", "il LOBBY_UPDATE non ha cellSocket")
	assert_eq(t.seats.size(), 2)
	assert_eq(t.seats[0].deck_id, DECK, "deck da config.seatDecks")
	assert_true(t.seats[0].is_host)
	assert_eq(t.seats[1].user_id, GUEST)
	assert_eq(t.seats[1].username, "player_b")
	assert_eq(t.seats[1].index, 1)
	assert_false(t.seats[1].is_host)
	assert_eq(t.seats[1].deck_id, "")


func test_table_bot_seats() -> void:
	var d: Dictionary = _load("lobby_create.json")
	d["config"]["botSeats"] = [{"id": "bot-1", "deckId": "D9"}]
	var t := TableInfo.from_dict(d)
	assert_eq(t.seats.size(), 2)
	assert_true(t.seats[1].is_bot)
	assert_eq(t.seats[1].user_id, "bot-1")
	assert_eq(t.seats[1].deck_id, "D9")
	assert_eq(t.seats[1].index, 1)


func test_table_tolerates_missing_fields() -> void:
	var t := TableInfo.from_dict({})
	assert_eq(t.id, "")
	assert_false(t.is_private)
	assert_eq(t.seats.size(), 0)
	assert_eq(t.config, {})
	t = TableInfo.from_dict({"seats": [1, {"seat_number": "2"}], "config": "x", "cellSocket": "y"})
	assert_eq(t.seats.size(), 1)
	assert_eq(t.seats[0].index, 2)


func test_match_listing_from_live() -> void:
	var g: Dictionary = _load("matches_live.json")["games"][2]
	var m := MatchListing.from_dict(g)
	assert_eq(m.match_id, "00000000-0000-4000-8000-000000000014")
	assert_eq(m.players, ["player_j", "player_k"] as Array[String])
	assert_eq(m.format_label, "Pauper")
	assert_true(m.watchable)
	assert_eq(m.spectator_count, 0)
	assert_eq(m.game_number, 0)
	assert_eq(m.score, "")
	assert_eq(m.raw, g)
	var c := MatchListing.from_dict(_load("matches_live.json")["games"][1])
	assert_eq(c.format_label, "Commander")
	assert_eq(c.spectator_count, 1)


func test_match_listing_from_active() -> void:
	var m := MatchListing.from_dict(_load("matches_active.json")[0])
	assert_eq(m.match_id, "00000000-0000-4000-8000-000000000005")
	assert_eq(m.players, ["Forge AI"] as Array[String])
	assert_eq(m.format_label, "Casual / no banlist")
	assert_false(m.watchable)


func test_match_listing_dedupes_players() -> void:
	# matches_live: la partita Commander ripete "player_x" in `participants`.
	var c := MatchListing.from_dict(_load("matches_live.json")["games"][1])
	assert_eq(c.players, ["player_x", "player_h", "player_i"] as Array[String])
	var p := MatchListing.from_dict({"matchId": "m", "player1": {"username": "a"},
		"player2": {"username": "a"}})
	assert_eq(p.players, ["a"] as Array[String])


func test_table_ready_match_visibility_deck_format() -> void:
	var t := TableInfo.from_dict(_load("lobby_detail_playing.json"))
	assert_eq(t.status, "playing")
	assert_eq(t.match_id, "00000000-0000-4000-8000-000000000038")
	assert_eq(t.visibility, "private")
	assert_eq(t.ready, [GUEST, HOST] as Array[String])
	assert_true(t.is_ready(HOST))
	assert_false(t.is_ready(""))
	assert_eq(t.deck_format, {HOST: "casual", GUEST: "casual"})
	assert_true(t.has_seat(GUEST))
	assert_false(t.has_seat("someone"))
	var c := TableInfo.from_dict(_load("lobby_create.json"))
	assert_eq(c.match_id, "")
	assert_eq(c.ready, [] as Array[String])
	assert_eq(c.deck_format, {})
	# Senza `visibility` si ricava da `is_private`; senza nessuno dei due resta vuota.
	assert_eq(TableInfo.from_dict({"is_private": false}).visibility, "public")
	assert_eq(TableInfo.from_dict({"is_private": true}).visibility, "private")
	assert_eq(TableInfo.from_dict({}).visibility, "")
	assert_eq(TableInfo.from_dict({"ready": ["a", 3, "", null]}).ready, ["a"] as Array[String])
