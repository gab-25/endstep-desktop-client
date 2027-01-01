extends GutTest
## GameScreen: banner di riconnessione, fine partita, abbandono con conferma, chat.

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	func texture(_n: String, _s: String = "normal") -> Texture2D:
		return ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return ph
	func info(_n: String) -> Dictionary:
		return {}
	func request(_names: Array) -> void:
		pass


class FakeFeed:
	extends GameFeed
	var games := 0
	var matches := 0
	var accept := true
	func concede_game() -> bool:
		games += 1
		return accept
	func concede_match() -> bool:
		matches += 1
		return accept
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		state_changed.emit(state)


class FakeSocket:
	extends Node
	signal envelope_received(msg: Dictionary)
	signal message(type: String, payload: Dictionary)
	var sent: Array = []
	var cell_origin := ""
	var cell_bearer := ""
	func send(type: String, payload: Dictionary) -> bool:
		sent.append([type, payload])
		return true


var screen: GameScreen
var feed: FakeFeed
var sock: FakeSocket


func before_each() -> void:
	var cat := FakeCatalog.new()
	add_child_autofree(cat)
	sock = FakeSocket.new()
	add_child_autofree(sock)
	screen = load("res://scenes/game/game_screen.tscn").instantiate()
	screen.catalog = cat
	screen.chat_socket = sock
	screen.match_id = "m1"
	add_child_autofree(screen)
	feed = FakeFeed.new()
	feed.local_seat = 0
	add_child_autofree(feed)
	screen.open_feed(feed)


## La chat in basso a sinistra resta tutta dentro la finestra, con lo stesso margine dei riquadri
## dei giocatori, chiusa e aperta, con finestre di misure diverse.
func test_chat_stays_inside_window() -> void:
	var vp := SubViewport.new()
	add_child_autofree(vp)
	var s: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	s.match_id = "m2"
	vp.add_child(s)
	var c := s.chat()
	for sz in [Vector2i(1280, 720), Vector2i(800, 600), Vector2i(2400, 1300)]:
		vp.size = sz
		for open in [false, true, false]:
			c.set_open(open)
			await wait_process_frames(3)
			var r := c.get_global_rect()
			var why := "%s, aperta: %s" % [sz, open]
			assert_gte(r.position.x, GameScreen.EDGE_MARGIN, "margine a sinistra " + why)
			assert_lte(r.end.x, sz.x - GameScreen.EDGE_MARGIN, "dentro a destra " + why)
			assert_gte(r.position.y, 0.0, "dentro in alto " + why)
			assert_lte(r.end.y, float(sz.y), "dentro in basso " + why)


func test_reconnecting_banner() -> void:
	assert_false(screen.banner_visible())
	feed.connection_changed.emit("reconnecting")
	assert_true(screen.banner_visible())
	assert_eq(screen.banner_text(), "Reconnecting…")
	feed.connection_changed.emit("live")
	assert_false(screen.banner_visible())


func _over(a: int, b: int) -> Dictionary:
	return {"matchScore": {"isMatchOver": true, "gamesPerMatch": 3, "player0Wins": a, "player1Wins": b}}


func test_game_over_panel_on_match_over() -> void:
	var closed := []
	screen.closed.connect(func(): closed.append(1))
	feed.game_over.emit(_over(2, 1))
	var p := screen.game_over_panel()
	assert_true(p.visible)
	assert_eq(p.title_text(), "Victory")
	assert_eq(p.score_text(), "2–1")
	assert_eq(p.reason_text(), "")
	p.home_button().pressed.emit()
	assert_eq(closed.size(), 1)


func test_game_over_defeat_spectator_and_reason() -> void:
	feed.local_seat = 1
	feed.game_over.emit(_over(2, 1))
	assert_eq(screen.game_over_panel().title_text(), "Defeat")
	assert_eq(screen.game_over_panel().score_text(), "1–2")
	feed.local_seat = -1
	feed.game_over.emit(_over(2, 1))
	assert_eq(screen.game_over_panel().title_text(), "Game over")
	feed.end_reason = "Lost the connection to the game"
	feed.connection_changed.emit("ended")
	assert_eq(screen.game_over_panel().reason_text(), "Lost the connection to the game")


func test_game_over_uses_winner_field_and_outcome_event() -> void:
	feed.game_over.emit({"winner": "1", "matchScore": {"isMatchOver": true}})
	assert_eq(screen.game_over_panel().title_text(), "Defeat")
	feed.event_received.emit({"type": "GAME_OUTCOME", "playerIndex": 0})
	feed.game_over.emit({"matchScore": {"isMatchOver": true}})
	assert_eq(screen.game_over_panel().title_text(), "Victory")


func test_concede_asks_confirmation() -> void:
	var m := screen.menu()
	m.toggle_button().pressed.emit()
	m.game_button().pressed.emit()
	assert_true(m.confirm_visible())
	assert_eq(feed.games, 0, "non invia prima della conferma")
	m.cancel_button().pressed.emit()
	assert_false(m.confirm_visible())
	assert_eq(feed.games, 0)
	m.game_button().pressed.emit()
	m.confirm_button().pressed.emit()
	assert_eq(feed.games, 1)
	assert_eq(feed.matches, 0)
	m.toggle_button().pressed.emit()
	m.match_button().pressed.emit()
	assert_true(m.confirm_visible())
	assert_eq(feed.matches, 0)
	m.confirm_button().pressed.emit()
	assert_eq(feed.matches, 1)


func test_chat_shows_backlog() -> void:
	screen.apply_backlog({"gameIndex": 0, "events": [], "chat": [
		{"messageId": "a", "userId": "u1", "username": "Ann", "message": "ciao", "ts": 1000},
		{"messageId": "b", "userId": "u2", "username": "Bot", "message": "gl hf", "ts": 2000}]})
	assert_eq(screen.chat().message_texts(), ["Ann: ciao", "Bot: gl hf"])
	# Lo stesso backlog riletto non duplica.
	screen.apply_backlog({"chat": [{"messageId": "b", "userId": "u2", "username": "Bot", "message": "gl hf", "ts": 2000}]})
	assert_eq(screen.chat().message_texts().size(), 2)


## Dal vivo (Task 18): il backlog sull'origine principale risponde 421 CELL_MISDIRECTED; sulla
## cell del socket, con il Bearer, 200 {gameIndex, events, chat}.
func test_backlog_from_cell_with_bearer() -> void:
	var http := FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	http.set_route("/api/matches/m1/backlog", 200, '{"gameIndex":0,"events":[],"chat":[' \
		+ '{"messageId":"z","userId":"u","username":"Bot","message":"ciao","ts":1798454004160}]}',
		["Content-Type: application/json"])
	var api := ApiClient.new()
	api.base_url = "http://127.0.0.1:9" # l'origine principale non deve essere usata
	add_child_autofree(api)
	screen.api = api
	sock.cell_origin = http.url()
	sock.cell_bearer = "ecb1.test"
	feed.connection_changed.emit("reconnecting")
	feed.connection_changed.emit("live")
	var t := 0.0
	while screen.chat().message_texts().is_empty() and t < 5.0:
		await get_tree().create_timer(0.05).timeout
		t += 0.05
	assert_eq(screen.chat().message_texts(), ["Bot: ciao"])
	assert_eq(http.requests.size(), 1)
	assert_eq(http.requests[0]["headers"].get("authorization"), "Bearer ecb1.test")


func test_backlog_skipped_without_cell_credentials() -> void:
	var http := FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	var api := ApiClient.new()
	api.base_url = http.url()
	add_child_autofree(api)
	screen.api = api
	feed.connection_changed.emit("reconnecting")
	feed.connection_changed.emit("live")
	await get_tree().create_timer(0.3).timeout
	assert_eq(http.requests.size(), 0, "niente richiesta all'origine principale (421)")


func test_chat_receives_and_sends() -> void:
	sock.envelope_received.emit({"type": "CHAT", "matchId": "m1", "timestamp": 3000,
		"payload": {"message": "hey", "messageId": "c", "userId": "u2", "username": "Bot"}})
	sock.envelope_received.emit({"type": "CHAT", "matchId": "altro", "timestamp": 3000,
		"payload": {"message": "no", "messageId": "d", "userId": "u2", "username": "Bot"}})
	assert_eq(screen.chat().message_texts(), ["Bot: hey"])
	screen.chat().submit("  ciao a tutti ")
	assert_eq(sock.sent.size(), 1)
	assert_eq(sock.sent[0][0], "CHAT")
	assert_eq(sock.sent[0][1]["message"], "ciao a tutti")
	assert_eq(sock.sent[0][1]["matchId"], "m1")
	assert_true(str(sock.sent[0][1]["clientMessageId"]) != "")
	screen.chat().submit("   ")
	assert_eq(sock.sent.size(), 1)


func test_chat_hidden_in_replay_and_menu_too() -> void:
	var rf := FakeFeed.new()
	rf.is_replay = true
	add_child_autofree(rf)
	screen.open_feed(rf)
	assert_false(screen.chat().visible)
	assert_false(screen.menu().visible)


func _gs(game: String, nplayers := 2) -> Dictionary:
	var ps := []
	for i in nplayers:
		ps.append({"id": str(i), "name": "P%d" % i, "life": 20, "librarySize": 40, "handSize": 0,
			"hand": [], "battlefield": [], "graveyard": [], "exile": []})
	return {"gameId": game, "phase": "MAIN1", "step": "MAIN1", "turnNumber": 1, "sequenceNumber": 1,
		"players": ps, "stack": []}


func test_error_end_is_neutral_even_after_game_outcome() -> void:
	feed.event_received.emit({"type": "GAME_OUTCOME", "playerIndex": 0})
	feed.end_reason = "Lost the connection to the game"
	feed.connection_changed.emit("ended")
	var p := screen.game_over_panel()
	assert_eq(p.title_text(), "Game aborted")
	assert_eq(p.reason_text(), "Lost the connection to the game")


func test_outcome_reset_at_game_start() -> void:
	feed.event_received.emit({"type": "GAME_OUTCOME", "playerIndex": 0})
	feed.event_received.emit({"type": "GAME_STARTED"})
	feed.game_over.emit({"matchScore": {"isMatchOver": true}})
	assert_eq(screen.game_over_panel().title_text(), "Game over")


func test_seats_2_and_3_ignore_player01_score() -> void:
	feed.local_seat = 2
	feed.push(_gs("g", 4))
	var info := {"matchScore": {"isMatchOver": true, "player0Wins": 2, "player1Wins": 0}}
	feed.game_over.emit(info)
	assert_eq(screen.game_over_panel().title_text(), "Game over")
	assert_eq(screen.game_over_panel().score_text(), "")
	assert_eq(GameOverPanel.outcome_for({"winnerId": "2"}, 2, -1, 4,
		feed.state.players), "win")
	assert_eq(GameOverPanel.outcome_for({}, 3, 3, 4), "win")
	assert_eq(GameOverPanel.format_score({"matchScore": {"player2Wins": 1, "player0Wins": 2}}, 2, 4), "Wins: 1")


func test_conceded_match_shows_defeat_note() -> void:
	feed.push(_gs("g"))
	var m := screen.menu()
	m.match_button().pressed.emit()
	m.confirm_button().pressed.emit()
	assert_true(m.match_button().disabled)
	assert_true(m.game_button().disabled)
	feed.game_over.emit(_over(2, 0)) # il punteggio direbbe vittoria
	var p := screen.game_over_panel()
	assert_eq(p.title_text(), "Defeat")
	assert_eq(p.reason_text(), "You conceded the match")


func test_concede_game_disables_until_next_game() -> void:
	feed.push(_gs("g1"))
	var m := screen.menu()
	m.game_button().pressed.emit()
	m.confirm_button().pressed.emit()
	assert_true(m.game_button().disabled)
	assert_false(m.match_button().disabled)
	feed.push(_gs("g2"))
	assert_false(m.game_button().disabled)


func test_concede_failure_warns_and_keeps_buttons() -> void:
	feed.accept = false
	var m := screen.menu()
	m.game_button().pressed.emit()
	m.confirm_button().pressed.emit()
	assert_eq(m.notice_text(), "Connecting, try again")
	assert_false(m.game_button().disabled)
	assert_false(m.match_button().disabled)


## Socket principale non pronto (handshake o riconnessione): con il vero MatchService l'abbandono
## non parte, compare l'avviso e il bottone resta attivo. Nessun reinvio.
class NotReadyMain:
	extends RefCounted
	signal message(type: String, payload: Dictionary)
	var concedes := 0
	func send(_type: String, payload: Dictionary) -> bool:
		if str(payload.get("type", "")) == "CONCEDE":
			concedes += 1
		return false


func test_concede_with_main_not_ready_keeps_button() -> void:
	var main := NotReadyMain.new()
	var ms := MatchService.new()
	ms.configure(main)
	ms.match_id = "m1"
	ms.local_seat = 0
	add_child_autofree(ms)
	screen.open_feed(ms)
	ms.state_changed.emit(GameState.from_dict({"gameId": "g1", "players": [], "turnNumber": 1}))
	var m := screen.menu()
	m.game_button().pressed.emit()
	m.confirm_button().pressed.emit()
	assert_eq(main.concedes, 1)
	assert_eq(m.notice_text(), "Connecting, try again")
	assert_false(m.game_button().disabled)
	assert_false(m.match_button().disabled)
	await get_tree().create_timer(0.2).timeout
	assert_eq(main.concedes, 1, "nessun reinvio")


func test_double_confirm_sends_once() -> void:
	var m := screen.menu()
	m.game_button().pressed.emit()
	m.confirm_button().pressed.emit()
	m.confirm_button().pressed.emit()
	assert_eq(feed.games, 1)


func test_escape_closes_confirm() -> void:
	var m := screen.menu()
	m.game_button().pressed.emit()
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	m._input(ev)
	assert_false(m.confirm_visible())
	assert_eq(feed.games, 0)


func test_menu_follows_seat() -> void:
	feed.local_seat = -1
	feed.push(_gs("g"))
	assert_false(screen.menu().visible)
	feed.local_seat = 0
	feed.push(_gs("g"))
	assert_true(screen.menu().visible)


func test_chat_backlog_sorted_and_refusals() -> void:
	screen.chat().add_message({"messageId": "z", "username": "B", "message": "dopo", "ts": 3000})
	screen.apply_backlog({"chat": [
		{"messageId": "y", "username": "A", "message": "prima", "ts": 1000},
		{"messageId": "z", "username": "B", "message": "dopo", "ts": 3000}]})
	assert_eq(screen.chat().message_texts(), ["A: prima", "B: dopo"])
	sock.envelope_received.emit({"type": "CHAT_REFUSED", "matchId": "m1", "payload": {"reason": "spectator_muted"}})
	assert_eq(screen.chat().notice_text(), "Spectators can't chat in this game.")
	sock.envelope_received.emit({"type": "CHAT_REFUSED", "matchId": "m1", "payload": {"reason": "boh"}})
	assert_eq(screen.chat().notice_text(), "Message not sent.")
	sock.envelope_received.emit({"type": "CHAT_MUTE", "payload": {"mute": {"reason": "x", "mutedUntil": "2099-01-01T00:00:00Z"}}})
	assert_eq(screen.chat().notice_text(), "Muted for this match")


func test_lifecycle_after_queue_free() -> void:
	var s2: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	s2.chat_socket = sock
	s2.match_id = "m1"
	add_child(s2)
	s2.open_feed(feed)
	s2.queue_free()
	await get_tree().process_frame
	sock.envelope_received.emit({"type": "CHAT", "matchId": "m1", "payload": {"message": "x", "messageId": "q"}})
	feed.connection_changed.emit("reconnecting")
	feed.game_over.emit(_over(1, 0))
	assert_false(is_instance_valid(s2))


## M2: logout o chiusura fatale libera il socket principale prima della schermata.
func test_exit_after_main_socket_freed() -> void:
	sock.free()
	screen.get_parent().remove_child(screen)
	screen.free()
	assert_true(true, "nessun errore")



func test_fine_partita_della_run() -> void:
	screen.ranked_run = true
	feed.game_over.emit(_over(2, 1))
	assert_eq(screen.game_over_panel().home_button().text, "Return to Limited")
