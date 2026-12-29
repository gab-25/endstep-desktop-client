extends GutTest
## BotMatch: tavolo privato contro il bot e deck di prova, con il server HTTP finto (che fa
## anche da cell: le rotte /lobbies vanno all'origine della cell con il Bearer del socket).

const JSON_H := ["Content-Type: application/json"]
const DECK := {"id": "D7", "name": "Burn", "format": "constructed", "formatId": "Pauper", "commanders": 0}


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
	var id: String = await BotMatch.start(DECK, api, sock)
	assert_eq(id, "M1")
	assert_eq(BotMatch.last_error, "")
	assert_eq(_calls(), [
		"POST /api/lobbies",
		"PATCH /api/lobbies/L1",
		"PUT /api/lobbies/L1/seats/me/deck",
		"POST /api/lobbies/L1/launch",
	])
	assert_eq(_body(0), {"name": BotMatch.LOBBY_NAME,
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed"}, "isPrivate": true},
		"deck constructed (anche Pauper): tavolo casual come il vs Bot del sito")
	assert_eq(_body(1), {"vsBot": true, "aiOpponent": true})
	assert_eq(_body(2), {"deckId": "D7"})
	assert_null(_body(3))
	for r in http.requests:
		assert_eq(r["headers"].get("authorization"), "Bearer ecb1.test.bearer", "Bearer della cell")
		assert_false(r["headers"].has("cookie"), "niente cookie verso la cell")


## 421 CELL_MISDIRECTED: bearer per l'altra cell (POST /api/cells/token, con i cookie) e nuovo
## tentativo; l'id del tavolo creato si lega alla nuova cell e le chiamate successive ci vanno.
func test_cell_misdirected_gets_token_and_retries() -> void:
	http.set_route_seq("/api/lobbies", [
		{"status": 421, "body": '{"code":"CELL_MISDIRECTED","cell":"c2","origin":"x"}', "headers": JSON_H},
		{"status": 201, "body": '{"id":"L9"}', "headers": JSON_H},
	])
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	http.set_route("/api/cells/token", 200, JSON.stringify({"cell": "c2", "origin": http.url(),
		"bearer": "ecb2.other", "expiresAt": now + 600000, "sessionExpiresAt": now + 3600000}), JSON_H)
	http.set_route("/api/lobbies/L9", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L9/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L9/launch", 201, '{"matchId":"M9"}', JSON_H)
	# Il server finto è http su 127.0.0.1: CellApi accetta la sua origine solo se dichiarata.
	var cell := CellApi.new(api, sock)
	cell.trusted_test_origin = http.url()
	var id: String = await BotMatch.start(DECK, api, sock, cell)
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
	var id: String = await BotMatch.start(DECK, api, sock)
	assert_eq(id, "")
	assert_ne(BotMatch.last_error, "")
	assert_eq(_calls()[-1], "DELETE /api/lobbies/L2", "il tavolo non avviato si chiude")


func test_already_in_game_resumes_open_match() -> void:
	http.set_route("/api/lobbies", 201, '{"id":"L3"}', JSON_H)
	http.set_route("/api/lobbies/L3", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L3/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L3/launch", 409, '{"code":"ALREADY_IN_GAME","matchId":"OLD"}', JSON_H)
	var id: String = await BotMatch.start(DECK, api, sock)
	assert_eq(id, "OLD", "si riprende la partita già aperta")
	assert_true(BotMatch.resumed)
	assert_eq(_calls()[-1], "DELETE /api/lobbies/L3")


func test_no_socket_no_requests() -> void:
	sock.cell_origin = ""
	var id: String = await BotMatch.start(DECK, api, sock)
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
	assert_eq(decks, [{"id": "D1", "name": BotMatch.TEST_DECK_NAME, "format": "constructed",
		"formatId": "casual", "commanders": 0}])


func test_user_decks_listed_without_creating() -> void:
	http.set_route("/api/decks", 200,
		'[{"id":"a","name":"Elfi","format":"constructed","formatId":"Pauper","commanders":[]},' +
		'{"id":"b","name":"Burn"},{"name":"senza id"},' +
		'{"id":"c","name":"Azusa","format":"commander","formatId":"Commander",' +
		'"commanders":[{"name":"Azusa, Lost but Seeking","quantity":1}]}]', JSON_H)
	var decks: Array = await BotMatch.playable_decks(api, false)
	assert_eq(_calls(), ["GET /api/decks"])
	assert_eq(decks, [{"id": "a", "name": "Elfi", "format": "constructed", "formatId": "Pauper", "commanders": 0},
		{"id": "b", "name": "Burn", "format": "", "formatId": "", "commanders": 0},
		{"id": "c", "name": "Azusa", "format": "commander", "formatId": "Commander", "commanders": 1}])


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


## Config del tavolo dal deck scelto, come il sito (gameFormats-*.js, _w("vsBot") + cambio Game
## del tavolo): constructed → casual; commander → bucket commander con il suo formatId; limited
## e freeplay → freeplay. Contro il bot il posto è sempre 2 (vsBot: niente pod FFA né botSeats).
func test_lobby_config_per_deck_format() -> void:
	var casual := {"podSize": 2, "formatId": "casual", "format": "constructed"}
	var cmd := {"podSize": 2, "formatId": "Commander", "format": "commander"}
	var free := {"podSize": 2, "formatId": "casual", "format": "freeplay"}
	var cases := [
		[{"format": "constructed", "formatId": "casual"}, casual],
		[{"format": "constructed", "formatId": "Standard"}, casual],
		[{"format": "constructed", "formatId": "Pauper"}, casual],
		[{"format": "constructed", "formatId": "Modern"}, casual],
		[{"format": "constructed", "formatId": "canadian-highlander"}, casual],
		[{"format": "", "formatId": ""}, casual],
		[{}, casual],
		[{"format": "commander", "formatId": "Commander", "commanders": 1}, cmd],
		[{"format": "commander", "formatId": ""}, cmd],
		[{"format": "commander", "formatId": "duel-commander", "commanders": 1},
			{"podSize": 2, "formatId": "duel-commander", "format": "commander"}],
		[{"format": "constructed", "formatId": "casual", "commanders": 1}, cmd],
		[{"format": "draft", "formatId": "casual"}, free],
		[{"format": "sealed", "formatId": "casual"}, free],
		[{"format": "freeplay", "formatId": "casual", "commanders": 1}, free],
	]
	for c in cases:
		assert_eq(BotMatch.lobby_config(c[0]), c[1], str(c[0]))


func test_commander_deck_creates_commander_table() -> void:
	http.set_route("/api/lobbies", 201, '{"id":"L5"}', JSON_H)
	http.set_route("/api/lobbies/L5", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L5/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L5/launch", 201, '{"matchId":"M5"}', JSON_H)
	var id: String = await BotMatch.start({"id": "C1", "format": "commander", "formatId": "Commander",
		"commanders": 1}, api, sock)
	assert_eq(id, "M5")
	assert_eq(_body(0)["config"], {"podSize": 2, "formatId": "Commander", "format": "commander"})
	assert_eq(_body(1), {"vsBot": true, "aiOpponent": true})
	assert_eq(_body(2), {"deckId": "C1"})


## 400 del launch (corpo reale osservato dal vivo): il testo del server arriva nella riga di
## stato e il tavolo non avviato si chiude.
func test_launch_400_shows_server_error() -> void:
	var msg := "Your deck has a commander, but this table does not use a command zone. " \
		+ "Change Game to Commander or Freeplay, or choose a deck without a commander."
	http.set_route("/api/lobbies", 201, '{"id":"L6"}', JSON_H)
	http.set_route("/api/lobbies/L6", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L6/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L6/launch", 400, JSON.stringify({"error": msg}), JSON_H)
	var id: String = await BotMatch.start(DECK, api, sock)
	assert_eq(id, "")
	assert_eq(BotMatch.last_error, "Couldn't start the game: " + msg)
	assert_eq(_calls()[-1], "DELETE /api/lobbies/L6", "il tavolo non avviato si chiude")


## Deck illegale (sito: `{error, issues:[{cardName, message}], deckOwnerIsYou}`): si elencano
## anche i problemi.
func test_launch_400_lists_deck_issues() -> void:
	http.set_route("/api/lobbies", 201, '{"id":"L7"}', JSON_H)
	http.set_route("/api/lobbies/L7", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L7/seats/me/deck", 200, "{}", JSON_H)
	http.set_route("/api/lobbies/L7/launch", 400, JSON.stringify({"error": "Deck is not legal",
		"deckOwnerIsYou": true, "issues": [{"cardName": "Lightning Bolt", "message": "is banned"},
		{"message": "Deck has fewer than 60 cards"}]}), JSON_H)
	var id: String = await BotMatch.start(DECK, api, sock)
	assert_eq(id, "")
	assert_eq(BotMatch.last_error,
		"Couldn't start the game: Deck is not legal (Lightning Bolt is banned; Deck has fewer than 60 cards)")


## Senza testo del server resta il codice di stato (e il `code`, se c'è).
func test_error_without_text_shows_status_and_code() -> void:
	http.set_route("/api/lobbies", 503, '{"code":"BUSY"}', JSON_H)
	var id: String = await BotMatch.start(DECK, api, sock)
	assert_eq(id, "")
	assert_eq(BotMatch.last_error, "Couldn't create the table (error 503: BUSY).")
