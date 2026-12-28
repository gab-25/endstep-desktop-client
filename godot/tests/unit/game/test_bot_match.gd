extends GutTest
## BotMatch: tavolo privato contro il bot e deck di prova, con il server HTTP finto (che fa
## anche da cell: le rotte /lobbies vanno all'origine della cell con il Bearer del socket).

const JSON_H := ["Content-Type: application/json"]


## Socket principale finto: solo le credenziali della cell.
class FakeSocket:
	extends RefCounted
	var cell_origin := ""
	var cell_bearer := "ecb1.test.bearer"


var http: FakeHttpServer
var api: ApiClient
var sock: FakeSocket


func before_each() -> void:
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	api = ApiClient.new()
	api.base_url = http.url()
	add_child_autofree(api)
	sock = FakeSocket.new()
	sock.cell_origin = http.url()


func _calls() -> Array:
	var out := []
	for r in http.requests:
		out.append("%s %s" % [r["method"], r["path"]])
	return out


func _body(i: int) -> Variant:
	var b: String = http.requests[i]["body"]
	return null if b == "" else JsonUtil.parse(b)


func test_bot_match_sequence() -> void:
	http.set_route("/api/lobbies", 201, '{"id":"L1","status":"waiting"}', JSON_H)
	http.set_route("/api/lobbies/L1", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L1/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L1/launch", 201, '{"matchId":"M1","forgeGameId":"F1"}', JSON_H)
	var id: String = await BotMatch.start("D7", api, sock)
	assert_eq(id, "M1")
	assert_eq(BotMatch.last_error, "")
	assert_eq(_calls(), [
		"POST /api/lobbies",
		"PATCH /api/lobbies/L1",
		"PUT /api/lobbies/L1/seats/me/deck",
		"POST /api/lobbies/L1/launch",
	])
	assert_eq(_body(0), {"name": BotMatch.LOBBY_NAME,
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed"}, "isPrivate": true})
	assert_eq(_body(1), {"vsBot": true, "aiOpponent": true})
	assert_eq(_body(2), {"deckId": "D7"})
	assert_null(_body(3))
	for r in http.requests:
		assert_eq(r["headers"].get("authorization"), "Bearer ecb1.test.bearer", "Bearer della cell")
		assert_false(r["headers"].has("cookie"), "niente cookie verso la cell")


## 421 CELL_MISDIRECTED: bearer per l'altra cell (POST /api/cells/token, con i cookie) e nuovo
## tentativo; le chiamate successive usano la nuova cell.
func test_cell_misdirected_gets_token_and_retries() -> void:
	http.set_route_seq("/api/lobbies", [
		{"status": 421, "body": '{"code":"CELL_MISDIRECTED","cell":"c2","origin":"x"}', "headers": JSON_H},
		{"status": 201, "body": '{"id":"L9"}', "headers": JSON_H},
	])
	http.set_route("/api/cells/token", 200, '{"origin":"%s","bearer":"ecb2.other"}' % http.url(), JSON_H)
	http.set_route("/api/lobbies/L9", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L9/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L9/launch", 201, '{"matchId":"M9"}', JSON_H)
	var id: String = await BotMatch.start("D7", api, sock)
	assert_eq(id, "M9")
	assert_eq(_calls(), ["POST /api/lobbies", "POST /api/cells/token", "POST /api/lobbies",
		"PATCH /api/lobbies/L9", "PUT /api/lobbies/L9/seats/me/deck", "POST /api/lobbies/L9/launch"])
	assert_eq(_body(1), {"cell": "c2"})
	assert_false(http.requests[1]["headers"].has("authorization"), "token chiesto con i cookie")
	for i in [2, 3, 4, 5]:
		assert_eq(http.requests[i]["headers"].get("authorization"), "Bearer ecb2.other")


func test_bot_match_failure_closes_lobby() -> void:
	http.set_route("/api/lobbies", 201, '{"id":"L2"}', JSON_H)
	http.set_route("/api/lobbies/L2", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L2/seats/me/deck", 400, '{"code":"BAD_DECK"}', JSON_H)
	var id: String = await BotMatch.start("D7", api, sock)
	assert_eq(id, "")
	assert_ne(BotMatch.last_error, "")
	assert_eq(_calls()[-1], "DELETE /api/lobbies/L2", "il tavolo non avviato si chiude")


func test_already_in_game_resumes_open_match() -> void:
	http.set_route("/api/lobbies", 201, '{"id":"L3"}', JSON_H)
	http.set_route("/api/lobbies/L3", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L3/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L3/launch", 409, '{"code":"ALREADY_IN_GAME","matchId":"OLD"}', JSON_H)
	var id: String = await BotMatch.start("D7", api, sock)
	assert_eq(id, "OLD", "si riprende la partita già aperta")
	assert_true(BotMatch.resumed)
	assert_eq(_calls()[-1], "DELETE /api/lobbies/L3")


func test_no_socket_no_requests() -> void:
	sock.cell_origin = ""
	var id: String = await BotMatch.start("D7", api, sock)
	assert_eq(id, "")
	assert_ne(BotMatch.last_error, "")
	assert_eq(http.requests.size(), 0)


func test_guest_without_decks_creates_test_deck() -> void:
	http.set_route_seq("/api/decks", [
		{"status": 200, "body": "[]", "headers": JSON_H},
		{"status": 201, "body": '{"id":"D1","name":"Prova contro bot"}', "headers": JSON_H},
	])
	var decks: Array = await BotMatch.playable_decks(api, true)
	assert_eq(_calls(), ["GET /api/decks", "POST /api/decks"])
	assert_eq(_body(1), {"name": BotMatch.TEST_DECK_NAME, "format": "constructed",
		"cards": [{"name": "Forest", "quantity": 60}], "sideboard": []})
	assert_eq(decks, [{"id": "D1", "name": BotMatch.TEST_DECK_NAME, "format": "constructed"}])


func test_user_decks_listed_without_creating() -> void:
	http.set_route("/api/decks", 200,
		'[{"id":"a","name":"Elfi","format":"pauper"},{"id":"b","name":"Burn"},{"name":"senza id"}]', JSON_H)
	var decks: Array = await BotMatch.playable_decks(api, false)
	assert_eq(_calls(), ["GET /api/decks"])
	assert_eq(decks, [{"id": "a", "name": "Elfi", "format": "pauper"},
		{"id": "b", "name": "Burn", "format": ""}])


func test_decks_wrapped_in_object() -> void:
	http.set_route("/api/decks", 200, '{"decks":[{"id":"a","name":"Elfi"}]}', JSON_H)
	var decks: Array = await BotMatch.playable_decks(api, true)
	assert_eq(decks.size(), 1)
	assert_eq(http.requests.size(), 1, "nessun deck di prova se l'ospite ne ha già")


func test_non_guest_without_decks_creates_nothing() -> void:
	http.set_route("/api/decks", 200, "[]", JSON_H)
	var decks: Array = await BotMatch.playable_decks(api, false)
	assert_eq(decks, [])
	assert_eq(_calls(), ["GET /api/decks"])


func test_is_guest() -> void:
	assert_true(BotMatch.is_guest({"username": "guest_ab12"}))
	assert_false(BotMatch.is_guest({"username": "gab"}))
	assert_false(BotMatch.is_guest({}))
