extends GutTest
## `TableService`: operazioni su un tavolo (U13–U16) e chat del tavolo (U20). HTTP e socket finti,
## fixture di `tests/fixtures/lobby/`. Il server HTTP finto fa da gateway e da cell (il bearer
## della cell distingue le due strade). Review Focus 5: tavolo che sparisce, launch rifiutato.

const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/lobby/"
const HOST := "00000000-0000-4000-8000-000000000028"
const GUEST := "00000000-0000-4000-8000-000000000033"
const LOBBY := "00000000-0000-4000-8000-000000000029"
const MATCH := "00000000-0000-4000-8000-000000000038"
const BASE := "/api/lobbies/" + LOBBY
const CELL_BEARER := "cellbearerT11"

class FakeSession extends Node:
	signal signed_in(user: Dictionary)
	signal signed_out()
	signal fatal_close(code: int, reason: String)
	var api: ApiClient
	var socket: EndstepSocket
	var cell_api: CellApi
	var user: Dictionary = {}


var http: FakeHttpServer
var gateway: FakeWsServer
var session: FakeSession
var sock: EndstepSocket
var svc: TableService
var closed_events: Array = []
var started_events: Array = []
var changed_count := 0


func before_each() -> void:
	closed_events = []
	started_events = []
	changed_count = 0
	http = FakeHttpServer.new()
	gateway = FakeWsServer.new()
	add_child_autofree(http)
	add_child_autofree(gateway)
	http.start()
	gateway.start()
	gateway.replies["HELLO"] = [JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}})]
	session = FakeSession.new()
	add_child_autofree(session)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	sock = EndstepSocket.new()
	sock.base_url = gateway.origin()
	sock.ws_params = {"mv": 1, "pv": 1, "build": "b", "cap": "a,b", "gw": "c1"}
	sock.backoff = [0.1]
	sock.ping_interval = 60.0
	sock.handshake_timeout = 5.0
	session.add_child(sock)
	sock.cell_origin = http.url()
	sock.cell_bearer = CELL_BEARER
	session.socket = sock
	session.cell_api = CellApi.new(session.api, sock)
	session.cell_api.trusted_test_origin = http.url()
	session.user = {"id": HOST, "username": "player_a"}
	svc = TableService.new()
	svc.session = session
	add_child_autofree(svc)
	svc.closed.connect(func(r): closed_events.append(r))
	svc.match_started.connect(func(m): started_events.append(m))
	svc.table_changed.connect(func(_t): changed_count += 1)


func _fix(name: String) -> String:
	return FileAccess.get_file_as_string(FIX + name + ".json")


func _fixd(name: String) -> Dictionary:
	return JsonUtil.parse(_fix(name))


func _calls() -> Array:
	return http.requests.map(func(r): return "%s %s" % [r["method"], r["path"]])


func _body(i: int) -> Variant:
	return JsonUtil.parse(http.requests[i]["body"])


func _auth(i: int) -> Variant:
	return http.requests[i]["headers"].get("authorization")


## Messaggio del socket principale come lo consegna `EndstepSocket`.
func _ws(env: Dictionary) -> void:
	var payload: Dictionary = env.get("payload", {})
	sock.message.emit(str(env["type"]), payload)
	sock.envelope_received.emit(env)


func _wait_until(cond: Callable, secs: float = 3.0) -> bool:
	var t := 0.0
	while not cond.call() and t < secs:
		await get_tree().create_timer(0.02).timeout
		t += 0.02
	return cond.call()


## Tavolo aperto con `GET /lobbies/{id}` (fixture `lobby_detail`, host player_a).
func _open_table(as_user := HOST) -> void:
	session.user = {"id": as_user, "username": "player_a" if as_user == HOST else "player_b"}
	http.set_route(BASE, 200, _fix("lobby_detail"), JSON_H)
	assert_true(await svc.open(LOBBY))
	http.requests.clear()


func _log_text() -> String:
	return FileAccess.get_file_as_string("%s/endstep-%s.log" % [Log.DIR, Time.get_date_string_from_system()])


# --- creare ed entrare ---

func test_create_private_table_body() -> void:
	http.set_route("/api/lobbies", 201, _fix("lobby_create"), JSON_H)
	assert_true(await svc.create("constructed", "player_a's Constructed table", true))
	assert_eq(_calls(), ["POST /api/lobbies"])
	assert_eq(_body(0), {"name": "player_a's Constructed table",
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed"}, "isPrivate": true})
	assert_eq(_auth(0), "Bearer " + CELL_BEARER, "alla cell del socket")
	assert_eq(svc.table.id, LOBBY)
	assert_eq(svc.table.invite_code, "INVITE01")
	assert_eq(svc.last_error, "")
	assert_eq(changed_count, 1)
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY), "",
		"cellSocket sulla cell del socket (c1): nessuna rotta, nessuno spostamento")
	assert_eq(svc.invite_link(), "https://endstep.cc/join/INVITE01")


func test_create_vs_bot_and_public() -> void:
	# vs Bot: config del sito con il bot; nome predefinito del sito.
	http.set_route("/api/lobbies", 201, _fix("lobby_create_vsbot"), JSON_H)
	assert_true(await svc.create("vs_bot", "", true))
	assert_eq(_body(0)["config"], {"podSize": 2, "formatId": "casual", "format": "constructed",
		"gamesPerMatch": 1, "vsBot": true, "aiOpponent": true})
	assert_eq(_body(0)["name"], "player_a's practice table")
	assert_eq(_body(0)["isPrivate"], true)
	assert_eq(svc.invite_link(), "", "nessun invito per vs Bot")
	# Pubblico: il sito crea sempre privato e poi cambia `visibility` (inferito dal bundle).
	var other := TableService.new()
	other.session = session
	add_child_autofree(other)
	http.requests.clear()
	http.set_route("/api/lobbies", 201, _fix("lobby_create"), JSON_H)
	var patched := _fixd("lobby_create")
	patched["visibility"] = "public"
	patched["is_private"] = false
	http.set_route(BASE, 200, JSON.stringify(patched), JSON_H)
	http.set_route("/api/cells/token", 200, _token("c1"), JSON_H)
	assert_true(await other.create("commander", "x", false))
	assert_eq(_body(0)["config"], {"podSize": 2, "formatId": "Commander", "format": "commander"})
	assert_eq(_body(0)["isPrivate"], true)
	assert_eq(_calls().filter(func(c): return c != "POST /api/cells/token"),
		["POST /api/lobbies", "PATCH " + BASE])
	assert_eq(_body(_calls().find("PATCH " + BASE)), {"visibility": "public"})
	assert_eq(other.table.visibility, "public")
	assert_false(await other.create("nope", "x", true), "tipo sconosciuto: nessuna richiesta")


func _token(cell: String) -> String:
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	return JSON.stringify({"cell": cell, "origin": http.url(), "bearer": "tok" + cell,
		"expiresAt": now + 600000, "sessionExpiresAt": now + 3600000})


func test_create_failure_no_retry() -> void:
	http.set_route("/api/lobbies", 500, '{"error":"Boom"}', JSON_H)
	assert_false(await svc.create("constructed", "t", true))
	await get_tree().create_timer(0.2).timeout
	assert_eq(_calls(), ["POST /api/lobbies"], "nessuna ripetizione")
	assert_string_contains(svc.last_error, "Boom")
	assert_null(svc.table)


func test_join_by_code() -> void:
	session.user = {"id": GUEST, "username": "player_b"}
	http.set_route("/api/lobbies/by-code/ABCD1234/join", 200, _fix("lobby_join_code"), JSON_H)
	assert_true(await svc.join_by_code(" https://endstep.cc/join/abcd1234 "))
	assert_eq(_calls(), ["POST /api/lobbies/by-code/ABCD1234/join"])
	assert_eq(svc.table.id, LOBBY)
	assert_eq(svc.table.seats.size(), 2)
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY), "", "stessa cell del socket")
	# Già seduti: 200 con alreadySeated, stesso esito.
	var again := TableService.new()
	again.session = session
	add_child_autofree(again)
	http.set_route("/api/lobbies/by-code/ABCD1234/join", 200, _fix("lobby_join_code_already"), JSON_H)
	assert_true(await again.join_by_code("ABCD1234"))
	# Codice non valido: nessuna richiesta.
	http.requests.clear()
	assert_false(await again.join_by_code("ab"))
	assert_false(await again.join_by_code("https://endstep.cc/join/"))
	assert_eq(_calls(), [])
	assert_eq(TableService.normalize_code("abcd-1234"), "")
	assert_eq(TableService.normalize_code("endstep.cc/join/Zx12ab"), "ZX12AB")
	# 404: testo del sito.
	var miss := TableService.new()
	miss.session = session
	add_child_autofree(miss)
	http.set_route("/api/lobbies/by-code/NOPE1234/join", 404, _fix("lobby_404"), JSON_H)
	assert_false(await miss.join_by_code("NOPE1234"))
	assert_eq(miss.last_error, "Lobby not found with that invite code")
	assert_null(miss.table)
	# 409: testo del server.
	http.set_route("/api/lobbies/by-code/FULL1234/join", 409, '{"error":"That table is full"}', JSON_H)
	assert_false(await miss.join_by_code("FULL1234"))
	assert_string_contains(miss.last_error, "That table is full")


func test_join_public_table() -> void:
	session.user = {"id": GUEST, "username": "player_b"}
	http.set_route(BASE + "/join", 200, _fix("lobby_join_code"), JSON_H)
	assert_true(await svc.join(LOBBY))
	assert_eq(_calls(), ["POST " + BASE + "/join"])
	assert_eq(svc.table.id, LOBBY)
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY), "")
	var other := TableService.new()
	other.session = session
	add_child_autofree(other)
	http.set_route(BASE + "/join", 500, "{}", JSON_H)
	assert_false(await other.join(LOBBY))
	assert_string_contains(other.last_error, "Failed to join lobby")


func test_open_loads_table_and_chat() -> void:
	await _open_table()
	assert_eq(svc.table.name, "Recon table 2")
	assert_eq(svc.chat_log.size(), 3)
	assert_eq(svc.chat_log[0]["message"], "hello table")
	assert_true(svc.chat_log[0]["mine"])
	assert_eq(svc.chat_log[1]["reply_to"]["messageId"], "00000000-0000-4000-8000-000000000031")
	assert_false(svc.chat_log[1]["mine"])
	# Tavolo inesistente: errore leggibile, nessun tavolo.
	var miss := TableService.new()
	miss.session = session
	add_child_autofree(miss)
	http.set_route("/api/lobbies/zzz", 404, _fix("lobby_404"), JSON_H)
	assert_false(await miss.open("zzz"))
	assert_string_contains(miss.last_error, "Lobby not found")
	assert_null(miss.table)


# --- configurare ---

func test_update_sends_patch_fields() -> void:
	await _open_table()
	http.set_route(BASE, 200, _fix("lobby_patch"), JSON_H)
	assert_true(await svc.update({"name": "Renamed", "gamesPerMatch": 3, "timeBankSeconds": 600}))
	assert_eq(_calls(), ["PATCH " + BASE])
	assert_eq(_body(0), {"name": "Renamed", "gamesPerMatch": 3, "timeBankSeconds": 600})
	assert_eq(_auth(0), "Bearer " + CELL_BEARER)
	assert_eq(svc.table.raw, _fixd("lobby_patch"), "la risposta è il tavolo completo")
	# 400 del server: messaggio leggibile, tavolo invariato, nessuna ripetizione.
	var before := svc.table
	http.set_route(BASE, 400, _fix("lobby_patch_400"), JSON_H)
	assert_false(await svc.update({"startingLife": 30}))
	assert_eq(_calls().size(), 2)
	assert_string_contains(svc.last_error, "startingLife is unavailable")
	assert_string_contains(svc.last_error, "Failed to update game rule")
	assert_eq(svc.table, before)
	assert_eq(closed_events, [])
	assert_false(await svc.update({}), "niente da mandare")
	assert_eq(_calls().size(), 2)


func test_set_deck_and_bots() -> void:
	await _open_table()
	http.set_route(BASE + "/seats/me/deck", 200, _fix("lobby_detail"), JSON_H)
	assert_true(await svc.set_deck("deck-9"))
	assert_eq(_calls(), ["PUT " + BASE + "/seats/me/deck"])
	assert_eq(_body(0), {"deckId": "deck-9"})
	# 1 contro 1: il bot è vsBot.
	http.set_route(BASE, 200, _fix("lobby_detail"), JSON_H)
	assert_true(await svc.add_bot())
	assert_eq(_body(1), {"vsBot": true, "aiOpponent": true})
	var vs := _fixd("lobby_detail")
	vs["config"]["vsBot"] = true
	_ws({"type": "LOBBY_UPDATE", "payload": vs})
	assert_true(await svc.remove_bot(1))
	assert_eq(_body(2), {"vsBot": false})
	# Pod di 4 (FFA): i bot sono botSeats {id, deckId}.
	var pod := _fixd("lobby_detail")
	pod["config"]["podSize"] = 4
	pod["config"]["botSeats"] = [{"id": "bot-a", "deckId": "D1"}]
	_ws({"type": "LOBBY_UPDATE", "payload": pod})
	assert_true(await svc.add_bot())
	var seats: Array = _body(3)["botSeats"]
	assert_eq(seats.size(), 2)
	assert_eq(seats[0], {"id": "bot-a", "deckId": "D1"})
	assert_true(str(seats[1]["id"]).begins_with("bot-"))
	assert_eq(seats[1]["deckId"], "")
	_ws({"type": "LOBBY_UPDATE", "payload": pod})
	assert_true(await svc.remove_bot(2), "posto 2 = primo bot dopo i due giocatori")
	assert_eq(_body(4), {"botSeats": []})
	assert_false(await svc.remove_bot(0), "posto umano: nessuna richiesta")
	assert_eq(_calls().size(), 5)
	# Togliere un giocatore (host).
	http.set_route(BASE + "/seats/" + GUEST, 200, _fix("lobby_create"), JSON_H)
	assert_true(await svc.remove_player(GUEST))
	assert_eq(_calls()[-1], "DELETE " + BASE + "/seats/" + GUEST)


# --- eventi del tavolo ---

func test_lobby_update_changes_table() -> void:
	await _open_table()
	var n := changed_count
	var env := _fixd("lobby_update_ws")
	env["payload"]["name"] = "New name"
	env["payload"]["ready"] = [GUEST]
	_ws(env)
	assert_eq(svc.table.name, "New name")
	assert_eq(svc.table.ready, [GUEST] as Array[String])
	assert_eq(changed_count, n + 1)
	# Un altro tavolo non tocca questo.
	var other := _fixd("lobby_update_ws")
	other["payload"]["id"] = "another"
	other["payload"]["name"] = "Other"
	_ws(other)
	assert_eq(svc.table.name, "New name")
	assert_eq(changed_count, n + 1)
	# Cambio di formato: il sito rilegge il tavolo.
	http.set_route(BASE, 200, _fix("lobby_patch"), JSON_H)
	_ws(_fixd("lobby_format_changed_ws"))
	assert_true(await _wait_until(func(): return _calls() == ["GET " + BASE]))


func test_closed_by_host_emits_closed() -> void:
	await _open_table(GUEST)
	# LOBBY_CLOSED di un altro tavolo: ignorato.
	_ws({"type": "LOBBY_CLOSED", "payload": {"lobbyId": "another"}})
	assert_eq(closed_events, [])
	_ws(_fixd("lobby_closed_ws"))
	assert_eq(closed_events, ["The host closed the table."])
	assert_true(svc.is_closed)
	# Dopo la chiusura nessun evento né operazione.
	_ws(_fixd("lobby_kicked_ws"))
	assert_false(await svc.update({"name": "x"}))
	assert_eq(closed_events.size(), 1)
	assert_eq(_calls(), [])


func test_kicked_and_ready_timeout_texts() -> void:
	await _open_table(GUEST)
	_ws(_fixd("lobby_kicked_ws"))
	assert_eq(closed_events, ["The host removed you from the table."])
	var t2 := TableService.new()
	t2.session = session
	add_child_autofree(t2)
	var got: Array = []
	t2.closed.connect(func(r): got.append(r))
	http.set_route(BASE, 200, _fix("lobby_detail"), JSON_H)
	assert_true(await t2.open(LOBBY))
	t2.handle_envelope({"type": "LOBBY_CLOSED", "payload": {"lobbyId": LOBBY,
		"reason": "ready_timeout"}})
	assert_eq(got, ["Your opponent missed the ready check."])
	var t3 := TableService.new()
	t3.session = session
	add_child_autofree(t3)
	t3.closed.connect(func(r): got.append(r))
	assert_true(await t3.open(LOBBY))
	t3.handle_envelope({"type": "LOBBY_KICKED", "payload": {"lobbyId": LOBBY,
		"reason": "self_blocked"}})
	assert_eq(got[-1], "You left the table — you've blocked someone sitting at it.")


func test_table_gone_on_reconnect_returns_to_play() -> void:
	await _open_table(GUEST)
	# Il tavolo sparisce mentre il socket era giù: alla riconnessione si rilegge e si chiude.
	http.set_route(BASE, 404, _fix("lobby_404"), JSON_H)
	sock.ready_changed.emit(false)
	sock.ready_changed.emit(true)
	assert_true(await _wait_until(func(): return closed_events.size() == 1))
	assert_eq(_calls(), ["GET " + BASE])
	assert_eq(closed_events, ["Lobby not found"])
	# Una scrittura su un tavolo sparito: si chiude con il messaggio del server.
	await _open_table_fresh()
	http.set_route(BASE, 404, _fix("lobby_404"), JSON_H)
	assert_false(await svc.update({"name": "x"}))
	assert_eq(closed_events, ["Lobby not found"])


func _open_table_fresh() -> void:
	svc = TableService.new()
	svc.session = session
	add_child_autofree(svc)
	closed_events = []
	svc.closed.connect(func(r): closed_events.append(r))
	await _open_table(GUEST)


# --- uscire ---

func test_leave_host_closes_guest_leaves_seat() -> void:
	await _open_table(HOST)
	http.set_route(BASE, 204, "", [])
	await svc.leave()
	assert_eq(_calls(), ["DELETE " + BASE])
	assert_eq(closed_events, [""])
	# Ospite: lascia il posto.
	await _open_table_fresh()
	http.set_route(BASE + "/seats/me", 200, _fix("lobby_create"), JSON_H)
	await svc.leave()
	assert_eq(_calls(), ["DELETE " + BASE + "/seats/me"])
	assert_eq(closed_events, [""])
	# Errore: si resta nel tavolo con il messaggio.
	await _open_table_fresh()
	http.set_route(BASE + "/seats/me", 500, '{"error":"Nope"}', JSON_H)
	await svc.leave()
	assert_eq(closed_events, [])
	assert_string_contains(svc.last_error, "Failed to leave the table")
	assert_false(svc.is_closed)


func test_leave_after_match_404_is_already_closed() -> void:
	await _open_table(HOST)
	http.set_route(BASE, 404, _fix("lobby_delete_404"), JSON_H)
	await svc.leave()
	assert_eq(closed_events, [""], "404 = tavolo già chiuso, non un errore")
	assert_eq(svc.last_error, "")


# --- avviare ---

func test_launch_201_returns_match_once() -> void:
	await _open_table(HOST)
	http.set_route(BASE + "/launch", 201, _fix("lobby_launch"), JSON_H)
	# MATCH_STATUS arriva prima della risposta, come dal vivo.
	_ws({"type": "MATCH_STATUS", "payload": {"format": "constructed",
		"matchId": "00000000-0000-4000-8000-000000000005", "status": "active"}})
	var id := await svc.launch()
	assert_eq(id, "00000000-0000-4000-8000-000000000005")
	assert_eq(_calls(), ["POST " + BASE + "/launch"])
	assert_eq(started_events, ["00000000-0000-4000-8000-000000000005"], "una volta sola")
	assert_false(svc.resumed)


func test_launch_202_waits_for_others() -> void:
	await _open_table(GUEST)
	http.set_route(BASE + "/launch", 202, _fix("lobby_launch_waiting"), JSON_H)
	http.set_route(BASE, 200, _fix("lobby_detail"), JSON_H)
	assert_eq(await svc.launch(), "")
	assert_eq(svc.last_error, "")
	assert_eq(svc.waiting_for, [{"userId": HOST, "username": "player_a"}])
	assert_true(await _wait_until(func(): return _calls().size() == 2))
	assert_eq(_calls(), ["POST " + BASE + "/launch", "GET " + BASE], "il sito rilegge il tavolo")
	assert_eq(started_events, [])


func test_launch_400_message_with_issues() -> void:
	await _open_table(HOST)
	http.set_route(BASE + "/launch", 400, JSON.stringify({"error": "Deck is not legal",
		"deckOwnerIsYou": true, "issues": [{"cardName": "Lightning Bolt", "message": "is banned"},
		{"message": "Deck has fewer than 60 cards"}]}), JSON_H)
	assert_eq(await svc.launch(), "")
	await get_tree().create_timer(0.2).timeout
	assert_eq(_calls(), ["POST " + BASE + "/launch"], "nessuna ripetizione")
	assert_string_contains(svc.last_error, "Deck is not legal")
	assert_string_contains(svc.last_error, "Lightning Bolt is banned")
	assert_eq(svc.last_issues, ["Lightning Bolt is banned", "Deck has fewer than 60 cards"])
	assert_eq(svc.issues_title, "Your deck illegal:")
	assert_eq(closed_events, [], "si resta nel tavolo")
	assert_false(svc.is_closed)
	assert_eq(started_events, [])
	assert_not_null(svc.table)


func test_launch_409_returns_existing_match() -> void:
	await _open_table(HOST)
	http.set_route(BASE + "/launch", 409, JSON.stringify({"code": "ALREADY_IN_GAME",
		"matchId": "old-match", "error": "Already in a game"}), JSON_H)
	assert_eq(await svc.launch(), "old-match")
	assert_true(svc.resumed)
	assert_eq(svc.last_error, "")
	assert_eq(_calls(), ["POST " + BASE + "/launch"], "nessuna chiusura automatica del tavolo")


func test_non_host_match_started_from_ws() -> void:
	await _open_table(GUEST)
	_ws(_fixd("match_status_ws"))
	assert_eq(started_events, [MATCH])
	_ws(_fixd("match_status_ws"))
	assert_eq(started_events, [MATCH], "una volta sola")
	# Tavolo riaperto già avviato (GET con status playing e matchId).
	var t2 := TableService.new()
	t2.session = session
	add_child_autofree(t2)
	var got: Array = []
	t2.match_started.connect(func(m): got.append(m))
	var playing := _fixd("lobby_detail_playing")
	http.set_route("/api/lobbies/" + str(playing["id"]), 200, JSON.stringify(playing), JSON_H)
	assert_true(await t2.open(str(playing["id"])))
	assert_eq(got, [MATCH])
	# Dopo la partita il tavolo non c'è più: il 404 è "già chiuso", senza messaggio.
	http.set_route("/api/lobbies/" + str(playing["id"]), 404, _fix("lobby_404"), JSON_H)
	var closes: Array = []
	t2.closed.connect(func(r): closes.append(r))
	assert_false(await t2.refresh())
	assert_eq(closes, [""])


# --- chat ---

func test_table_chat() -> void:
	await _open_table(HOST)
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_until(func(): return sock.state == "ready"))
	var changes := [0]
	svc.chat_changed.connect(func(): changes[0] += 1)
	assert_false(svc.send_chat("   "), "vuoto: niente")
	assert_true(svc.send_chat("  gl hf  ", "00000000-0000-4000-8000-000000000032"))
	assert_true(await _wait_until(func(): return gateway.count_of("CHAT") == 1))
	var sent: Dictionary = gateway.received.filter(func(r): return r["type"] == "CHAT")[0]["payload"]
	assert_eq(sent["message"], "gl hf")
	assert_eq(sent["lobbyId"], LOBBY)
	assert_eq(sent["replyToId"], "00000000-0000-4000-8000-000000000032")
	var cmid := str(sent["clientMessageId"])
	assert_eq(cmid.length(), 36)
	assert_eq(svc.chat_log.size(), 4)
	assert_true(svc.chat_log[-1]["pending"])
	# Eco del server: sostituisce il messaggio in attesa.
	_ws({"type": "CHAT", "timestamp": 1798555300000, "payload": {"lobbyId": LOBBY,
		"message": "gl hf", "messageId": "m-new", "senderRole": "player", "userId": HOST,
		"username": "player_a", "clientMessageId": cmid}})
	assert_eq(svc.chat_log.size(), 4)
	assert_false(svc.chat_log[-1]["pending"])
	assert_eq(svc.chat_log[-1]["message_id"], "m-new")
	assert_eq(svc.chat_log[-1]["ts"], 1798555300000)
	# Messaggio di un altro, duplicato e di un altro tavolo.
	var other := _fixd("chat_lobby_ws")
	other["payload"]["messageId"] = "m-other"
	_ws(other)
	_ws(other)
	var elsewhere := _fixd("chat_lobby_ws")
	elsewhere["payload"]["lobbyId"] = "another"
	elsewhere["payload"]["messageId"] = "m-else"
	_ws(elsewhere)
	assert_eq(svc.chat_log.size(), 5)
	assert_eq(svc.chat_log[-1]["username"], "player_b")
	# Messaggio lungo: tagliato a 500 prima dell'invio.
	assert_true(svc.send_chat("x".repeat(600)))
	assert_eq(str(svc.chat_log[-1]["message"]).length(), 500)
	# Rifiuto: il messaggio in attesa sparisce.
	var refused: Array = []
	svc.chat_refused.connect(func(r): refused.append(r))
	var pending_id := str(svc.chat_log[-1]["client_message_id"])
	_ws({"type": "CHAT_REFUSED", "payload": {"clientMessageId": pending_id, "reason": "muted"}})
	assert_eq(svc.chat_log.size(), 5)
	assert_eq(refused, ["muted"])
	assert_gt(changes[0], 3)


func test_chat_typing() -> void:
	await _open_table(GUEST)
	var now := [1000.0]
	svc.clock = func() -> float: return now[0]
	_ws(_fixd("chat_typing_ws"))
	assert_eq(svc.typing_names(), ["player_a"])
	now[0] += 4.5
	assert_eq(svc.typing_names(), [], "scade dopo 4 s")
	now[0] = 1000.0
	_ws(_fixd("chat_typing_ws"))
	var stop := _fixd("chat_typing_ws")
	stop["payload"]["active"] = false
	_ws(stop)
	assert_eq(svc.typing_names(), [])
	# Il proprio "sta scrivendo" non si mostra.
	var mine := _fixd("chat_typing_ws")
	mine["payload"]["userId"] = GUEST
	_ws(mine)
	assert_eq(svc.typing_names(), [])


# --- segreti ---

func test_invite_code_not_logged() -> void:
	var old := Log.debug_enabled
	Log.debug_enabled = true
	session.user = {"id": GUEST, "username": "player_b"}
	http.set_route("/api/lobbies/by-code/QZXW7788/join", 500, '{"error":"boom"}', JSON_H)
	assert_false(await svc.join_by_code("https://endstep.cc/join/qzxw7788"))
	var joined := _fixd("lobby_join_code")
	joined["invite_code"] = "QZXW9911"
	http.set_route("/api/lobbies/by-code/QZXW9911/join", 200, JSON.stringify(joined), JSON_H)
	assert_true(await svc.join_by_code("QZXW9911"))
	assert_eq(svc.invite_link(), "https://endstep.cc/join/QZXW9911")
	var upd := _fixd("lobby_update_ws")
	upd["payload"]["invite_code"] = "QZXW9911"
	_ws(upd)
	http.set_route(BASE, 500, "{}", JSON_H)
	assert_false(await svc.update({"name": "x"}))
	Log.debug_enabled = old
	var text := _log_text()
	assert_false(text.contains("QZXW7788"), "codice della join")
	assert_false(text.contains("QZXW9911"), "codice del tavolo")
	assert_false(text.contains(CELL_BEARER), "bearer della cell")


# --- cell del tavolo, doppio clic, uscita durante la richiesta (fix round 1) ---

## Il tavolo sta su c2: la rotta si lega, il socket principale si sposta lì e, tornato pronto,
## rilegge il tavolo e riceve i suoi LOBBY_UPDATE.
func test_join_moves_socket_to_table_cell() -> void:
	sock.connect_gateway(CookieJar.new())
	assert_true(await _wait_until(func(): return sock.state == "ready"))
	assert_eq(sock.current_cell(), "c1")
	var c2 := FakeWsServer.new()
	add_child_autofree(c2)
	c2.start()
	c2.replies["HELLO"] = [
		JSON.stringify({"type": "REAUTH_OK", "payload": {"cellCredential": {"cell": "c2",
			"origin": http.url(), "bearer": "cellbearerC2"}}}),
		JSON.stringify({"type": "HELLO_SNAPSHOT", "payload": {}}),
	]
	var host := "c2." + gateway.host()
	sock.test_cell_hosts[host] = c2.host()
	var joined := _fixd("lobby_join_code")
	joined["cellSocket"] = {"cell": "c2", "host": host, "ticket": "tkJOIN5566"}
	http.set_route("/api/lobbies/by-code/ABCD1234/join", 200, JSON.stringify(joined), JSON_H)
	http.set_route("/api/cells/token", 200, _token("c2"), JSON_H)
	http.set_route(BASE, 200, _fix("lobby_detail"), JSON_H)
	session.user = {"id": GUEST, "username": "player_b"}
	assert_true(await svc.join_by_code("ABCD1234"))
	assert_eq(session.cell_api.cell_for("lobby:" + LOBBY), "c2")
	assert_true(await _wait_until(func(): return sock.state == "ready" and sock.current_cell() == "c2"))
	assert_eq(c2.count_of("HELLO"), 1)
	# Il ritorno a ready rilegge il tavolo, sulla cell c2.
	assert_true(await _wait_until(func(): return _calls().has("GET " + BASE)))
	var get_i := _calls().find("GET " + BASE)
	assert_eq(_auth(get_i), "Bearer tokc2")
	assert_true(await _wait_until(func(): return not svc._refreshing), "rilettura finita")
	# Eventi del tavolo dalla nuova cell.
	var env := _fixd("lobby_update_ws")
	env["payload"]["name"] = "From c2"
	c2.send_all(JSON.stringify(env))
	assert_true(await _wait_until(func(): return svc.table.name == "From c2"))
	assert_false(_log_text().contains("tkJOIN5566"), "ticket mai nei log")


func test_double_click_launch_and_leave_send_once() -> void:
	await _open_table(HOST)
	http.set_route(BASE + "/launch", 201, _fix("lobby_launch"), JSON_H)
	http.held[BASE + "/launch"] = true
	var res := {}
	var first := func() -> void:
		res["a"] = await svc.launch()
	first.call()
	assert_true(await _wait_until(func(): return _calls().size() == 1))
	assert_eq(await svc.launch(), "", "secondo clic: niente")
	await svc.leave()
	http.release(BASE + "/launch")
	assert_true(await _wait_until(func(): return res.has("a")))
	assert_eq(res["a"], "00000000-0000-4000-8000-000000000005")
	assert_eq(_calls(), ["POST " + BASE + "/launch"])
	# leave: un solo DELETE.
	await _open_table_fresh()
	http.set_route(BASE + "/seats/me", 200, _fix("lobby_create"), JSON_H)
	http.held[BASE + "/seats/me"] = true
	var go := func() -> void:
		await svc.leave()
		res["left"] = true
	go.call()
	assert_true(await _wait_until(func(): return _calls().size() == 1))
	await svc.leave()
	http.release(BASE + "/seats/me")
	assert_true(await _wait_until(func(): return res.has("left")))
	assert_eq(_calls(), ["DELETE " + BASE + "/seats/me"])
	assert_eq(closed_events, [""])


func test_sign_out_during_create_does_not_open_table() -> void:
	http.set_route("/api/lobbies", 201, _fix("lobby_create"), JSON_H)
	http.held["/api/lobbies"] = true
	var res := {}
	var go := func() -> void:
		res["ok"] = await svc.create("constructed", "t", true)
	go.call()
	assert_true(await _wait_until(func(): return _calls().size() == 1))
	session.signed_out.emit()
	http.release("/api/lobbies")
	assert_true(await _wait_until(func(): return res.has("ok")))
	assert_false(res["ok"])
	assert_null(svc.table)
	assert_eq(changed_count, 0)
	assert_true(svc.is_closed)
	assert_false(await svc.join_by_code("ABCD1234"), "istanza chiusa: nessuna richiesta")
	assert_eq(_calls().size(), 1)


## Gioca crea il servizio fuori dall'albero e la Shell lo mette sotto la schermata del tavolo, a
## volte togliendolo da un altro genitore: a ogni ingresso il socket si ricollega e il polling di
## riserva parte già col tavolo aperto.
func test_service_out_of_tree_then_reparented_reattaches() -> void:
	var t := TableService.new()
	t.session = session
	http.set_route("/api/lobbies", 201, _fix("lobby_create"), JSON_H)
	assert_true(await t.create("constructed", ""))
	assert_false(t.is_inside_tree())
	var a := Node.new()
	add_child_autofree(a)
	a.add_child(t)
	assert_true(sock.envelope_received.is_connected(t.handle_envelope), "socket collegato")
	assert_false(t._poll.is_stopped(), "polling di riserva avviato all'ingresso")
	a.remove_child(t)
	assert_false(sock.envelope_received.is_connected(t.handle_envelope), "fuori dall'albero: scollegato")
	var b := Node.new()
	add_child_autofree(b)
	b.add_child(t)
	assert_true(sock.envelope_received.is_connected(t.handle_envelope), "ricollegato dopo lo spostamento")
	assert_false(t._poll.is_stopped())
	var upd := _fixd("lobby_create")
	upd["name"] = "Renamed"
	_ws({"type": "LOBBY_UPDATE", "payload": upd})
	assert_eq(t.table.name, "Renamed", "i messaggi del tavolo arrivano di nuovo")


# --- Limited (fase 4) ---

const DRAFT_FIX := "res://tests/fixtures/draft/"


func test_start_draft() -> void:
	await _open_table()
	http.set_route(BASE + "/start", 200, FileAccess.get_file_as_string(DRAFT_FIX + "lobby_draft_start.json"), JSON_H)
	watch_signals(svc)
	assert_true(await svc.start_draft())
	assert_eq(_calls(), ["POST " + BASE + "/start"])
	assert_signal_emitted_with_parameters(svc, "draft_started", [LOBBY, "bd6622dd-a504-4fe9-ac9f-ae1d769470d7"])


func test_start_draft_senza_cube() -> void:
	await _open_table()
	http.set_route(BASE + "/start", 400, '{"error":"Host must select a cube before starting the draft"}', JSON_H)
	assert_false(await svc.start_draft())
	assert_eq(svc.last_error, "Host must select a cube before starting the draft")


func test_start_sealed() -> void:
	await _open_table()
	http.set_route(BASE + "/sealed", 200, '{"format":"sealed"}', JSON_H)
	watch_signals(svc)
	assert_true(await svc.start_sealed())
	assert_signal_emitted_with_parameters(svc, "sealed_started", [LOBBY])
	assert_signal_emit_count(svc, "sealed_started", 1)
	svc.handle_envelope({"type": "DRAFT_COMPLETE", "payload": {"format": "sealed", "lobbyId": LOBBY, "pool": []}})
	assert_signal_emit_count(svc, "sealed_started", 1, "il DRAFT_COMPLETE dopo l'avvio non lo ripete")


func test_sealed_non_host() -> void:
	await _open_table(GUEST)
	watch_signals(svc)
	svc.handle_envelope({"type": "DRAFT_COMPLETE", "payload": {"format": "sealed", "lobbyId": "altro", "pool": []}})
	assert_signal_not_emitted(svc, "sealed_started")
	svc.handle_envelope({"type": "DRAFT_COMPLETE", "payload": {"format": "sealed", "lobbyId": LOBBY, "pool": []}})
	assert_signal_emitted_with_parameters(svc, "sealed_started", [LOBBY])


func test_drafting_non_host() -> void:
	await _open_table(GUEST)
	watch_signals(svc)
	var d := _fixd("lobby_detail")
	d["status"] = "drafting"
	d["config"]["format"] = "booster"
	svc.handle_envelope({"type": "LOBBY_UPDATE", "payload": d})
	svc.handle_envelope({"type": "LOBBY_UPDATE", "payload": d})
	assert_signal_emit_count(svc, "draft_started", 1)
	assert_signal_emitted_with_parameters(svc, "draft_started", [LOBBY, ""])
