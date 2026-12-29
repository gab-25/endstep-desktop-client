extends GutTest
## Shell: barra superiore (voci, contatore, segnalazioni, menu dell'account), segnaposto,
## schermate, partita trovata dalla coda da qualunque schermata (Review Focus 1), GameScreen a
## tutto schermo e toast. Servizi finti; nessuna rete tranne il server HTTP finto delle
## segnalazioni.

const JSON_H := ["Content-Type: application/json"]
const LOBBY_ID := "00000000-0000-4000-8000-000000000029"
const REPLAY := "res://tests/fixtures/replay_pauper_1.esreplay"


class FakeSocket extends Node:
	signal message(type: String, payload: Dictionary)


class FakeSession extends Node:
	signal signed_in(user: Dictionary)
	signal signed_out()
	var api: ApiClient = null
	var socket: Node = null
	var user: Dictionary = {"id": "u1", "username": "Gab25"}
	var logouts := 0
	func logout() -> void:
		logouts += 1


class FakeLobby extends Node:
	signal figures_changed()
	signal list_updated(list: String)
	var online := 0
	var matches_in_progress := 0
	var owners: Dictionary = {}
	func set_interest(lists: Array, owner: String = "screen") -> void:
		if lists.is_empty():
			owners.erase(owner)
		else:
			owners[owner] = lists.duplicate()


class FakeMatchmaking extends Node:
	signal match_found(found: Dictionary)
	signal status_changed(status: String)


class FakeSettings extends Node:
	signal changed(section: String, key: String)
	var values := {"sound/enabled": true}
	func get_value(section: String, key: String) -> Variant:
		return values.get(section + "/" + key)
	func set_value(section: String, key: String, v: Variant) -> void:
		values[section + "/" + key] = v
		changed.emit(section, key)


## Schermata finta: registra `before_leave` e dichiara gli elenchi della Lobby.
class FakeScreen extends Control:
	var leaves := 0
	var lists: Array = []
	var log: Array = [] # condiviso col test: sopravvive alla liberazione della schermata
	func before_leave() -> void:
		leaves += 1
		log.append("before_leave")
	func interest_lists() -> Array:
		return lists


## GameScreen finta: registra cosa le si chiede di aprire.
class FakeGame extends Control:
	signal closed()
	var opened: Array = []
	func open_match(id: String) -> void:
		opened.append(["match", id])
	func open_spectate(id: String) -> void:
		opened.append(["spectate", id])
	func open_replay_file(path: String) -> bool:
		opened.append(["replay", path])
		return true


var shell: Shell
var host: Control
var session: FakeSession
var sock: FakeSocket
var lobby: FakeLobby
var mm: FakeMatchmaking
var settings: FakeSettings
var games: Array = []
var urls: Array = []


func before_each() -> void:
	games = []
	urls = []
	sock = FakeSocket.new()
	add_child_autofree(sock)
	session = FakeSession.new()
	session.socket = sock
	add_child_autofree(session)
	lobby = FakeLobby.new()
	add_child_autofree(lobby)
	mm = FakeMatchmaking.new()
	add_child_autofree(mm)
	settings = FakeSettings.new()
	add_child_autofree(settings)
	shell = _make()


func _make() -> Shell:
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = mm
	s.settings = settings
	s.native_dialogs = false
	s.open_url = func(u: String) -> void: urls.append(u)
	s.make_game = func() -> Control:
		var g := FakeGame.new()
		games.append(g)
		return g
	host = Control.new()
	host.size = Vector2(1600, 900)
	add_child_autofree(host)
	host.add_child(s)
	return s


func _find_text(root: Node, text: String, type: String = "Button") -> Node:
	for n in root.find_children("*", type, true, false):
		if n.is_visible_in_tree() and str(n.get("text")) == text:
			return n
	return null


func _all_text(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for n in root.find_children("*", "", true, false):
		if (n is Label or n is Button) and n.is_visible_in_tree():
			out.append(str(n.text))
	return out


func test_nav_switches_screen_and_highlights_pill() -> void:
	assert_eq(shell.current_id, "play", "si parte da Gioca")
	var bar := shell.top_bar()
	for id in ["play", "limited", "decks", "tournaments", "history", "metagame", "leaderboard"]:
		assert_not_null(bar.nav_button(id), "voce " + id)
	assert_eq(bar.nav_button("tournaments").text, "Tournaments")
	assert_eq(bar.nav_button("leaderboard").text, "Leaderboard")
	bar.nav_button("decks").pressed.emit()
	assert_eq(shell.current_id, "decks")
	assert_eq(bar.active_id(), "decks")
	assert_true(bar.is_active(bar.nav_button("decks")))
	assert_false(bar.is_active(bar.nav_button("play")))
	shell.show_screen("history")
	assert_eq(bar.active_id(), "history")
	assert_true(bar.is_active(bar.nav_button("history")))
	assert_false(bar.is_active(bar.nav_button("decks")))


## Sotto 1360 px Metagame e Leaderboard vanno in "More" (come il sito); la voce attiva si vede.
func test_nav_more_menu_when_narrow() -> void:
	var bar := shell.top_bar()
	host.size = Vector2(1280, 720)
	await wait_process_frames(2)
	assert_false(bar.nav_button("metagame").visible)
	assert_true(bar.more_button().visible)
	assert_eq(bar.more_button().text, "More")
	shell.show_screen("leaderboard")
	assert_true(bar.is_active(bar.more_button()), "la voce attiva in More illumina More")
	assert_lte(bar.get_combined_minimum_size().x, 1280.0, "la barra sta in 1280 px")
	host.size = Vector2(1600, 900)
	await wait_process_frames(2)
	assert_true(bar.nav_button("metagame").visible)
	assert_false(bar.more_button().visible)


func test_later_phase_screens_are_placeholders() -> void:
	for id in ["limited", "tournaments", "metagame", "leaderboard"]:
		shell.show_screen(id)
		var p := shell.current_screen() as PlaceholderScreen
		assert_not_null(p, id + " è un segnaposto")
		assert_eq(p.title_text(), shell.top_bar().nav_button(id).text)
		assert_eq(p.body_text(), "Coming in a later update")
		assert_null(p.action_button(), id + " senza bottone")
	shell.top_bar().social_button().pressed.emit()
	assert_eq(shell.current_id, "social")
	assert_eq((shell.current_screen() as PlaceholderScreen).title_text(), "Social")
	assert_eq(shell.top_bar().active_id(), "", "nessuna voce attiva")
	shell.top_bar().reports_button().pressed.emit()
	assert_eq(shell.current_id, "reports")
	assert_eq((shell.current_screen() as PlaceholderScreen).title_text(), "Reports")


func test_history_placeholder_opens_replay_picker() -> void:
	shell.show_screen("history")
	var p := shell.current_screen() as PlaceholderScreen
	assert_eq(p.title_text(), "History")
	assert_eq(p.body_text(), "Coming in a later update")
	var b := p.action_button()
	assert_not_null(b)
	assert_eq(b.text, "Open a replay…")
	b.pressed.emit()
	var dlg := shell.replay_picker()
	assert_not_null(dlg, "si apre la scelta del file")
	assert_true(dlg.visible)
	assert_eq(dlg.filters, PackedStringArray(["*.esreplay ; Endstep replay"]))
	dlg.file_selected.emit(REPLAY)
	assert_eq(games.size(), 1)
	assert_eq(games[0].opened, [["replay", REPLAY]])
	assert_true(shell.game_open())


func test_account_menu_items() -> void:
	var bar := shell.top_bar()
	assert_eq(bar.account_button().text, "Gab25")
	bar.account_button().pressed.emit()
	var menu := shell.account_menu()
	assert_true(menu.visible)
	assert_eq(menu.item_labels(), ["Profile", "Settings", "Dev log", "Open a replay…",
		"Report a problem", "Sound", "About Endstep Desktop", "Sign out"])
	assert_eq(menu.username(), "Gab25")
	# Le voci delle fasi successive aprono un segnaposto col proprio titolo.
	for pair in [["Profile", "profile"], ["Settings", "settings"], ["Dev log", "devlog"],
			["Report a problem", "report"]]:
		bar.account_button().pressed.emit()
		menu.item(pair[0]).pressed.emit()
		assert_false(menu.visible, "il menu si chiude")
		assert_eq(shell.current_id, pair[1])
		assert_eq((shell.current_screen() as PlaceholderScreen).title_text(), pair[0])
	# Suono: interruttore sull'impostazione, con il toast del sito.
	bar.account_button().pressed.emit()
	var sound := menu.item("Sound") as CheckButton
	assert_true(sound.button_pressed)
	sound.toggled.emit(false)
	assert_eq(settings.values["sound/enabled"], false)
	assert_eq(shell.toasts().back().text(), "Sound off. Levels are in Settings.")
	# About: avviso di client non ufficiale.
	menu.item("About Endstep Desktop").pressed.emit()
	var about := shell.about_dialog()
	assert_not_null(about)
	assert_true(about.visible)
	assert_true(" ".join(_all_text(about)).contains("Unofficial client."))
	_find_text(about, "Releases page").pressed.emit()
	assert_eq(urls, ["https://github.com/gab-25/endstep-desktop-client/releases"])
	_find_text(about, "Close").pressed.emit()
	assert_false(about.visible)
	# Open a replay… e Sign out.
	bar.account_button().pressed.emit()
	menu.item("Open a replay…").pressed.emit()
	assert_not_null(shell.replay_picker())
	assert_true(shell.replay_picker().visible)
	shell.replay_picker().hide()
	bar.account_button().pressed.emit()
	menu.item("Sign out").pressed.emit()
	assert_eq(session.logouts, 1)


func test_online_counter_text() -> void:
	assert_eq(ShellTopBar.figures_text(2415, 553), "2,415 online · 553 games")
	assert_eq(ShellTopBar.figures_text(1, 1), "1 online · 1 game")
	assert_eq(ShellTopBar.figures_text(1234567, 0), "1,234,567 online · 0 games")
	lobby.online = 1897
	lobby.matches_in_progress = 362
	lobby.figures_changed.emit()
	assert_eq(shell.top_bar().counter_text(), "1,897 online · 362 games")


func test_reports_badge_from_me_reports() -> void:
	var http := FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	http.set_route("/api/me/reports", 200, JSON.stringify({"reports": [{"id": "r1", "unreadCount": 2}],
		"unreadTotal": 2}), JSON_H)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	var s := _make()
	await wait_until(func() -> bool: return s.top_bar().reports_count() == 2, 3.0)
	assert_eq(s.top_bar().reports_count(), 2)
	assert_eq(s.top_bar().reports_button().tooltip_text, "Reports, 2 unread")
	# CASE_THREAD_MESSAGE aggiorna la voce, come il sito.
	sock.message.emit("CASE_THREAD_MESSAGE", {"case": {"id": "r1", "unreadCount": 0}})
	assert_eq(s.top_bar().reports_count(), 0)


func test_lobby_interest_follows_visible_screen() -> void:
	var fake := FakeScreen.new()
	fake.lists = ["lobbies", "queue"]
	shell.screen_factories["play"] = func() -> Control: return fake
	shell.show_screen("play")
	assert_eq(lobby.owners.get("screen"), ["lobbies", "queue"])
	shell.show_screen("limited")
	assert_false(lobby.owners.has("screen"), "uscendo da Gioca l'interesse si svuota")
	shell.screen_factories["play"] = func() -> Control:
		var f := FakeScreen.new()
		f.lists = ["lobbies"]
		return f
	shell.show_screen("play")
	assert_eq(lobby.owners.get("screen"), ["lobbies"])
	shell.open_game("m9")
	assert_false(lobby.owners.has("screen"), "con la partita aperta nessun elenco")
	games[0].closed.emit()
	assert_eq(lobby.owners.get("screen"), ["lobbies"], "di nuovo dichiarato al ritorno")
	shell.free()
	assert_false(lobby.owners.has("screen"), "la Shell che esce svuota l'interesse")


## Review Focus 1: partita trovata mentre l'utente è altrove, con modifiche da salvare e un popup.
func test_match_found_opens_table_from_any_screen() -> void:
	var fake := FakeScreen.new()
	var log: Array = []
	fake.log = log
	shell.screen_factories["decks"] = func() -> Control: return fake
	shell.show_screen("decks")
	var popup := PopupPanel.new()
	popup.add_child(Label.new())
	fake.add_child(popup)
	popup.popup(Rect2i(100, 100, 200, 100))
	shell.top_bar().account_button().pressed.emit()
	assert_true(popup.visible)
	assert_true(shell.account_menu().visible)
	var t0 := Time.get_ticks_msec()
	mm.match_found.emit({"lobby_id": LOBBY_ID, "cell": "c2", "format_id": "", "ready_deadline_at": 0,
		"ranked": false, "source": "notification"})
	await wait_until(func() -> bool: return shell.current_id == "table", 1.0)
	assert_lt(Time.get_ticks_msec() - t0, 1000, "entro 1 s")
	assert_eq(shell.current_id, "table")
	assert_eq(shell.current_table_id, LOBBY_ID)
	assert_eq(log, ["before_leave"], "before_leave prima di lasciare l'editor")
	assert_false(is_instance_valid(popup) and popup.visible, "nessun popup sopra il tavolo")
	assert_false(shell.account_menu().visible)
	assert_eq(shell.top_bar().active_id(), "play", "il tavolo sta sotto Gioca")


## Con un replay aperto la partita trovata lo chiude e apre il tavolo; durante una partita vera
## si avvisa con un toast (come il sito, che non lascia /game/).
func test_match_found_over_game() -> void:
	shell.open_replay_file(REPLAY)
	assert_true(shell.game_open())
	mm.match_found.emit({"lobby_id": "t1", "source": "notification"})
	assert_false(shell.game_open())
	assert_eq(shell.current_table_id, "t1")
	shell.open_game("m1")
	mm.match_found.emit({"lobby_id": "t2", "source": "notification"})
	assert_true(shell.game_open(), "la partita vera resta")
	var toast: ShellToast = shell.toasts().back()
	assert_eq(toast.text(), "Opponent found")
	toast.action_button().pressed.emit()
	assert_false(shell.game_open())
	assert_eq(shell.current_table_id, "t2")


func test_open_table_and_deck_call_before_leave() -> void:
	var fake := FakeScreen.new()
	shell.screen_factories["decks"] = func() -> Control: return fake
	shell.show_screen("decks")
	shell.open_deck("d1")
	assert_eq(fake.leaves, 1)
	assert_eq(shell.current_id, "deck")
	assert_eq(shell.top_bar().active_id(), "decks")
	var fake2 := FakeScreen.new()
	shell.screen_factories["decks"] = func() -> Control: return fake2
	shell.show_screen("decks")
	shell.open_game("m2")
	assert_eq(fake2.leaves, 1, "before_leave anche prima della partita")


func test_game_closed_returns_to_previous_screen() -> void:
	shell.show_screen("tournaments")
	var before := shell.current_screen()
	shell.open_game("m1")
	assert_true(shell.game_open())
	assert_eq(games[0].opened, [["match", "m1"]])
	assert_false(shell.top_bar().is_visible_in_tree(), "la partita copre la barra")
	assert_eq(games[0].get_parent(), shell)
	shell.open_game("m1")
	assert_eq(games.size(), 1, "la stessa partita non si riapre")
	games[0].closed.emit()
	await wait_process_frames(1)
	assert_false(shell.game_open())
	assert_eq(shell.current_id, "tournaments")
	assert_eq(shell.current_screen(), before, "la stessa schermata di prima")
	assert_true(shell.top_bar().is_visible_in_tree())
	# Spettatore e ritorno.
	shell.open_spectate("m5")
	assert_eq(games[1].opened, [["spectate", "m5"]])
	games[1].closed.emit()
	assert_eq(shell.current_id, "tournaments")
	# Dal tavolo, a partita finita il tavolo non esiste più: si torna a Gioca.
	shell.open_table("t1")
	shell.open_game("m3")
	games[2].closed.emit()
	assert_eq(shell.current_id, "play")


## `MATCH_STATUS active` sul socket principale apre la partita da qualunque schermata, una volta.
func test_match_status_opens_game() -> void:
	shell.show_screen("history")
	sock.message.emit("MATCH_STATUS", {"format": "constructed", "matchId": "m7", "status": "active"})
	assert_true(shell.game_open())
	assert_eq(games[0].opened, [["match", "m7"]])
	games[0].closed.emit()
	sock.message.emit("MATCH_STATUS", {"matchId": "m7", "status": "active"})
	assert_false(shell.game_open(), "una partita chiusa dall'utente non si riapre da sola")
	sock.message.emit("MATCH_STATUS", {"matchId": "m8", "status": "finished"})
	assert_false(shell.game_open())


func test_toast_action_and_expiry() -> void:
	var hits := []
	shell.show_toast("Deck deleted.", "Undo", func() -> void: hits.append(1), 0.2)
	shell.show_toast("Saved.", "", Callable(), 5.0)
	assert_eq(shell.toasts().size(), 2)
	var t: ShellToast = shell.toasts()[0]
	assert_eq(t.text(), "Deck deleted.")
	assert_eq(t.action_button().text, "Undo")
	assert_null(shell.toasts()[1].action_button())
	t.action_button().pressed.emit()
	assert_eq(hits, [1])
	await wait_process_frames(1)
	assert_eq(shell.toasts().size(), 1, "l'azione chiude il toast")
	shell.show_toast("Short.", "", Callable(), 0.2)
	assert_eq(shell.toasts().size(), 2)
	await wait_seconds(0.4)
	assert_eq(shell.toasts().size(), 1, "scaduto")
	assert_eq(shell.toasts()[0].text(), "Saved.")
