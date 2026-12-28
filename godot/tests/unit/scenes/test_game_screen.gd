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
	func concede_game() -> bool:
		games += 1
		return true
	func concede_match() -> bool:
		matches += 1
		return true


class FakeSocket:
	extends Node
	signal envelope_received(msg: Dictionary)
	signal message(type: String, payload: Dictionary)
	var sent: Array = []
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


func test_reconnecting_banner() -> void:
	assert_false(screen.banner_visible())
	feed.connection_changed.emit("reconnecting")
	assert_true(screen.banner_visible())
	assert_eq(screen.banner_text(), "Riconnessione…")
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
	assert_eq(p.title_text(), "Vittoria")
	assert_eq(p.score_text(), "2–1")
	assert_eq(p.reason_text(), "")
	p.home_button().pressed.emit()
	assert_eq(closed.size(), 1)


func test_game_over_defeat_spectator_and_reason() -> void:
	feed.local_seat = 1
	feed.game_over.emit(_over(2, 1))
	assert_eq(screen.game_over_panel().title_text(), "Sconfitta")
	assert_eq(screen.game_over_panel().score_text(), "1–2")
	feed.local_seat = -1
	feed.game_over.emit(_over(2, 1))
	assert_eq(screen.game_over_panel().title_text(), "Partita terminata")
	feed.end_reason = "Connessione alla partita persa"
	feed.connection_changed.emit("ended")
	assert_eq(screen.game_over_panel().reason_text(), "Connessione alla partita persa")


func test_game_over_uses_winner_field_and_outcome_event() -> void:
	feed.game_over.emit({"winner": "1", "matchScore": {"isMatchOver": true}})
	assert_eq(screen.game_over_panel().title_text(), "Sconfitta")
	feed.event_received.emit({"type": "GAME_OUTCOME", "playerIndex": 0})
	feed.game_over.emit({"matchScore": {"isMatchOver": true}})
	assert_eq(screen.game_over_panel().title_text(), "Vittoria")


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
