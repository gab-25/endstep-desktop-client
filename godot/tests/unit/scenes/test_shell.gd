extends GutTest
## Shell: barra superiore (voci, contatore, segnalazioni, menu dell'account), segnaposto,
## schermate, partita trovata dalla coda da qualunque schermata (Review Focus 1), GameScreen a
## tutto schermo e toast. Servizi finti; nessuna rete tranne il server HTTP finto delle
## segnalazioni.

const JSON_H := ["Content-Type: application/json"]
const LOBBY_ID := "00000000-0000-4000-8000-000000000029"
const REPLAY := "res://tests/fixtures/replay_pauper_1.esreplay"
const RankedFakes := preload("res://tests/helpers/ranked_fakes.gd")


class FakeSfx extends Node:
	var played: Array = []
	func play(id: String) -> void:
		played.append(id)


## `Draft` finto per i passaggi alla run: `resume_from_lobby` registra e attiva.
class FakeRunDraft extends Node:
	signal state_changed(state: Dictionary)
	signal pack_ready()
	signal idle_warning(seconds: int)
	signal completed(pool_ref: Dictionary)
	signal ended(message: String)
	signal seat_released(message: String)
	signal failed(message: String)
	var state: Dictionary = {}
	var on_side: Array[String] = []
	var selected := ""
	var picking := false
	var lobby_id := ""
	var active := false
	var resumed: Array = []
	var last_error := ""
	func is_active() -> bool:
		return active
	func seconds_left() -> Variant:
		return null
	func pool_ref() -> Dictionary:
		return {}
	func resume_from_lobby(lid: String, ranked_run: bool = false) -> bool:
		resumed.append([lid, ranked_run])
		lobby_id = lid
		active = true
		return true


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
	var watch: Window = null # popup di cui registrare lo stato al momento di before_leave
	func before_leave() -> void:
		leaves += 1
		log.append("before_leave" + (":popup_open" if watch != null and watch.visible else ""))
	func interest_lists() -> Array:
		return lists


## GameScreen finta: registra cosa le si chiede di aprire.
class FakeGame extends Control:
	signal closed()
	var opened: Array = []
	var ranked_run := false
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
var minimized := false
var ranked: RankedFakes.FakeRanked
var sfx: FakeSfx
var unfocused := false
var attention := 0


func before_each() -> void:
	games = []
	urls = []
	minimized = false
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
	ranked = RankedFakes.FakeRanked.new()
	add_child_autofree(ranked)
	sfx = FakeSfx.new()
	add_child_autofree(sfx)
	unfocused = false
	attention = 0
	shell = _make()


func _make() -> Shell:
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = mm
	s.settings = settings
	s.default_screens = false
	s.native_dialogs = false
	s.window_hidden = func() -> bool: return minimized
	s.ranked = ranked
	s.sfx = sfx
	s.window_unfocused = func() -> bool: return unfocused
	s.request_attention = func() -> void: attention += 1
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
	host.size = Vector2(1360, 765)
	await wait_process_frames(2)
	assert_true(bar.more_button().visible, "a 1360 px compresi, come il sito")
	host.size = Vector2(1361, 765)
	await wait_process_frames(2)
	assert_false(bar.more_button().visible)
	host.size = Vector2(1280, 720)
	await wait_process_frames(2)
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
	fake.watch = popup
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
	assert_eq(log, ["before_leave:popup_open"],
		"before_leave prima di lasciare l'editor, e prima di chiudere i popup")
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
	assert_true(toast.is_persistent(), "non scade: il tavolo non si annuncia di nuovo")
	assert_not_null(toast.close_button())
	for i in 6:
		shell.show_toast("Other %d" % i, "", Callable(), 5.0)
	assert_true(toast in shell.toasts(), "altri toast non lo tolgono")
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


## Editor (Task 17): la fabbrica riceve il deck e la destinazione del ritorno.
func test_open_deck_passes_return_target() -> void:
	var got: Array = []
	shell.screen_factories["deck"] = func(id: String, back: Dictionary) -> Control:
		got.append([id, back])
		return FakeScreen.new()
	shell.open_deck("d1", {"kind": "table", "id": "t1"})
	shell.open_deck("d2")
	assert_eq(got, [["d1", {"kind": "table", "id": "t1"}], ["d2", {}]])
	assert_eq(shell.current_deck_id, "d2")
	await wait_process_frames(2) # la prima schermata si libera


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


## Schermata del tavolo finta che conosce la sua partita.
class FakeTableScreen extends Control:
	var mid := ""
	func match_id() -> String:
		return mid


## Fix finale: chiusa una partita aperta sopra il tavolo ma diversa da quella del tavolo, si torna
## al tavolo (che c'è ancora); chiusa la partita del tavolo, a Gioca.
func test_closing_other_game_returns_to_table() -> void:
	var table := FakeTableScreen.new()
	shell.screen_factories["table"] = func(_id: String, _svc: Node) -> Control: return table
	shell.open_table("t1")
	shell.open_game("m9")
	games[0].closed.emit()
	assert_eq(shell.current_id, "table")
	assert_eq(shell.current_screen(), table)
	table.mid = "m3"
	shell.open_spectate("m5")
	games[1].closed.emit()
	assert_eq(shell.current_id, "table")
	shell.open_game("m3")
	games[2].closed.emit()
	assert_eq(shell.current_id, "play")


## Fix finale: aprendo una partita, come per le schermate, prima `before_leave` (l'editor legge
## ancora i suoi popup), poi i popup si chiudono.
func test_open_game_calls_before_leave_before_closing_popups() -> void:
	var fake := FakeScreen.new()
	var log: Array = []
	fake.log = log
	shell.screen_factories["decks"] = func() -> Control: return fake
	shell.show_screen("decks")
	var popup := PopupPanel.new()
	popup.add_child(Label.new())
	fake.add_child(popup)
	popup.popup(Rect2i(100, 100, 200, 100))
	fake.watch = popup
	shell.open_game("m1")
	assert_eq(log, ["before_leave:popup_open"])
	assert_false(popup.visible)


## `MATCH_STATUS active` sul socket principale apre la partita da qualunque schermata, una volta.
## `MATCH_STATUS` non apre la partita da solo: avviso "Your game is starting" come il sito (`lk`),
## con "Open" solo per freeplay, constructed, commander o formato assente.
func test_match_status_shows_game_starting_toast() -> void:
	shell.show_screen("history")
	sock.message.emit("MATCH_STATUS", {"format": "constructed", "matchId": "m7", "status": "active"})
	assert_false(shell.game_open(), "nessuna apertura automatica")
	var t: ShellToast = shell.toasts().back()
	assert_eq(t.text(), "Your game is starting")
	assert_eq(t.action_button().text, "Open")
	sock.message.emit("MATCH_STATUS", {"format": "constructed", "matchId": "m7", "status": "active"})
	assert_eq(shell.toasts().size(), 1, "una volta per partita")
	t.action_button().pressed.emit()
	assert_true(shell.game_open())
	assert_eq(games[0].opened, [["match", "m7"]])
	games[0].closed.emit()
	sock.message.emit("MATCH_STATUS", {"matchId": "m8", "status": "active"})
	assert_not_null(shell.toasts().back().action_button(), "formato assente: con Open")
	sock.message.emit("MATCH_STATUS", {"format": "draft", "matchId": "m9", "status": "active"})
	assert_eq(shell.toasts().back().text(), "Your game is starting")
	assert_null(shell.toasts().back().action_button(), "draft: senza link, come il sito")
	var n := shell.toasts().size()
	sock.message.emit("MATCH_STATUS", {"format": "constructed", "matchId": "m10", "status": "deck_submit"})
	assert_eq(shell.toasts().size(), n, "deck_submit non avvisa")
	shell.open_game("m11")
	sock.message.emit("MATCH_STATUS", {"format": "constructed", "matchId": "m11", "status": "active"})
	assert_eq(shell.toasts().size(), n, "non per la partita già aperta")


## Il dialogo nativo può restare aperto dopo `hide()`: un file scelto dopo una partita trovata non
## copre il tavolo. Un replay aperto dal tavolo, chiuso, riporta al tavolo.
func test_replay_picked_after_match_found_is_ignored() -> void:
	shell.show_screen("history")
	(shell.current_screen() as PlaceholderScreen).action_button().pressed.emit()
	var dlg := shell.replay_picker()
	assert_true(dlg.visible)
	mm.match_found.emit({"lobby_id": "t1", "source": "notification"})
	assert_eq(shell.current_table_id, "t1")
	dlg.file_selected.emit(REPLAY)
	assert_false(shell.game_open(), "il replay non copre il tavolo")
	assert_eq(shell.current_id, "table")
	# Dal tavolo l'utente apre un replay di proposito: alla chiusura si torna al tavolo.
	shell.account_menu().chosen.emit("replay")
	shell.replay_picker().file_selected.emit(REPLAY)
	assert_true(shell.game_open())
	games[0].closed.emit()
	assert_eq(shell.current_id, "table", "dopo un replay il tavolo resta")
	assert_eq(shell.current_table_id, "t1")
	shell.open_spectate("m4")
	games[1].closed.emit()
	assert_eq(shell.current_id, "table", "anche dopo uno spettatore")


## U19: niente polling delle segnalazioni a finestra minimizzata; si rilegge al ritorno.
func test_reports_polling_paused_when_hidden() -> void:
	var http := FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	http.set_route("/api/me/reports", 200, JSON.stringify({"reports": [{"id": "r1", "unreadCount": 1}],
		"unreadTotal": 1}), JSON_H)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = mm
	s.settings = settings
	s.default_screens = false
	s.window_hidden = func() -> bool: return minimized
	s.reports_poll_secs = 0.2
	add_child_autofree(s)
	await wait_until(func() -> bool: return _count(http, "/api/me/reports") == 1, 3.0)
	minimized = true
	await wait_seconds(0.7)
	assert_eq(_count(http, "/api/me/reports"), 1, "minimizzata: nessuna rilettura")
	minimized = false
	await wait_until(func() -> bool: return _count(http, "/api/me/reports") >= 2, 3.0)
	assert_eq(_count(http, "/api/me/reports"), 2, "una rilettura al ritorno")


func _count(http: FakeHttpServer, path: String) -> int:
	var n := 0
	for r in http.requests:
		if str(r.get("path", "")).begins_with(path):
			n += 1
	return n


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


## Decks (Task 16): la Shell crea l'elenco dei deck con i suoi servizi.
func test_decks_screen_factory() -> void:
	var d: Control = shell._make_decks()
	assert_true(d is DeckListScreen)
	assert_eq(d.get("shell"), shell)
	assert_eq(d.get("settings"), settings)
	d.free()


# --- draft in background (fase 4) ---

class FakeDraftSvc extends Node:
	signal state_changed(state: Dictionary)
	signal pack_ready()
	signal idle_warning(seconds: int)
	signal completed(pool_ref: Dictionary)
	signal ended(message: String)
	signal seat_released(message: String)
	signal failed(message: String)
	var state: Dictionary = {}
	var on_side: Array[String] = []
	var selected := ""
	var picking := false
	func is_active() -> bool:
		return true
	func seconds_left() -> Variant:
		return null
	func pool_ref() -> Dictionary:
		return {}


func _shell_with_draft() -> FakeDraftSvc:
	var d := FakeDraftSvc.new()
	add_child_autofree(d)
	shell.queue_free()
	shell = _make_with(d)
	return d


func _make_with(d: Node) -> Shell:
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = mm
	s.settings = settings
	s.default_screens = false
	s.native_dialogs = false
	s.draft = d
	s.screen_factories["draft"] = func() -> Control: return Control.new()
	s.screen_factories["build"] = func(_ref: Dictionary) -> Control: return Control.new()
	add_child_autofree(s)
	return s


func test_toast_pacchetto_fuori_dal_draft() -> void:
	var d := _shell_with_draft()
	shell.show_screen("decks")
	d.pack_ready.emit()
	var t: ShellToast = shell.toasts().back()
	assert_eq(t.text(), tr("Your next pack is ready"))
	assert_not_null(t.action_button())
	t.action_button().pressed.emit()
	assert_eq(shell.current_id, "draft")


func test_nessun_toast_nel_draft() -> void:
	var d := _shell_with_draft()
	shell.open_draft()
	var n := shell.toasts().size()
	d.pack_ready.emit()
	d.idle_warning.emit(20)
	d.completed.emit({"source": "draft", "id": "D1"})
	assert_eq(shell.toasts().size(), n)


func test_toast_inattivita() -> void:
	var d := _shell_with_draft()
	shell.show_screen("play")
	d.idle_warning.emit(25)
	assert_eq(shell.toasts().back().text(), tr("Your pick is due in %d seconds") % 25)


func test_toast_fine() -> void:
	var d := _shell_with_draft()
	var opened: Array = []
	shell.screen_factories["build"] = func(ref: Dictionary) -> Control:
		opened.append(ref)
		return Control.new()
	shell.show_screen("decks")
	d.completed.emit({"source": "draft", "id": "D1"})
	var t: ShellToast = shell.toasts().back()
	assert_eq(t.text(), tr("Draft complete"))
	t.action_button().pressed.emit()
	assert_eq(opened, [{"source": "draft", "id": "D1"}])
	assert_eq(shell.current_id, "build")


func test_toast_fine_sessione() -> void:
	var d := _shell_with_draft()
	shell.show_screen("play")
	d.ended.emit("This draft was closed")
	assert_eq(shell.toasts().back().text(), "This draft was closed")
	var n := shell.toasts().size()
	d.ended.emit("")
	assert_eq(shell.toasts().size(), n, "uscita voluta: nessun toast")


func test_barra_play() -> void:
	_shell_with_draft()
	shell.open_draft()
	assert_eq(shell.current_id, "draft")
	assert_eq(shell.top_bar().active_id(), "play")
	shell.open_build({"source": "sealed", "id": "L1"})
	assert_eq(shell.current_id, "build")
	assert_eq(shell.top_bar().active_id(), "play")


func test_sealed_dal_tavolo_senza_toast() -> void:
	var d := _shell_with_draft()
	shell.open_table("L1")
	var n := shell.toasts().size()
	d.completed.emit({"source": "sealed", "id": "L1"})
	assert_eq(shell.toasts().size(), n, "il tavolo apre da sé la costruzione del sealed")


func test_apri_cube() -> void:
	var made: Array = []
	shell.screen_factories["cube"] = func(id: String) -> Control:
		made.append(id)
		return Control.new()
	shell.open_cube("c1")
	assert_eq(made, ["c1"])
	assert_eq(shell.current_id, "cube")
	assert_eq(shell.top_bar().active_id(), "decks")


# --- "Open a draft" da un cube (fase 4, progetto C) ---

class FakeTable extends Node:
	var calls: Array = []
	var update_ok := true
	var last_error := ""
	var table: TableInfo = null
	func create(kind: String, name: String, is_private: bool = true, config: Dictionary = {}) -> bool:
		calls.append(["create", kind, name, is_private, config])
		await (Engine.get_main_loop() as SceneTree).process_frame
		table = TableInfo.from_dict({"id": "L9", "status": "waiting", "seats": [], "config": {"format": "booster"}})
		return true
	func update(changes: Dictionary) -> bool:
		calls.append(["update", changes])
		await (Engine.get_main_loop() as SceneTree).process_frame
		if not update_ok:
			last_error = "Failed to set cube"
		return update_ok


class ActiveDraft extends FakeDraftSvc:
	var active := true
	func is_active() -> bool:
		return active


func _cube_draft_shell(active: bool) -> Array:
	var d := ActiveDraft.new()
	d.active = active
	add_child_autofree(d)
	shell.queue_free()
	shell = _make_with(d)
	var tables: Array = []
	shell.make_table_service = func() -> Node:
		var t := FakeTable.new()
		tables.append(t)
		return t
	shell.screen_factories["table"] = func(_id: String, _svc: Node) -> Control: return Control.new()
	return tables


func test_draft_dal_cube() -> void:
	var tables := _cube_draft_shell(false)
	await shell.open_cube_draft("c1", "My cube")
	assert_eq(tables.size(), 1)
	var t: FakeTable = tables[0]
	assert_eq(t.calls[0][1], "draft")
	assert_eq(t.calls[0][2], "My cube draft")
	assert_true(t.calls[0][3])
	assert_eq(t.calls[1], ["update", {"packSource": "cube", "cubeId": "c1"}])
	assert_eq(shell.current_id, "table")


func test_draft_in_corso() -> void:
	var tables := _cube_draft_shell(true)
	await shell.open_cube_draft("c1", "My cube")
	assert_eq(tables.size(), 0)
	var t: ShellToast = shell.toasts().back()
	assert_eq(t.text(), tr("Finish or leave your current draft first."))
	assert_not_null(t.action_button())


func test_doppio_clic() -> void:
	var tables := _cube_draft_shell(false)
	shell.open_cube_draft("c1", "My cube")
	await shell.open_cube_draft("c1", "My cube")
	await wait_process_frames(4)
	assert_eq(tables.size(), 1)


func test_fonte_fallita() -> void:
	var tables := _cube_draft_shell(false)
	shell.make_table_service = func() -> Node:
		var t := FakeTable.new()
		t.update_ok = false
		tables.append(t)
		return t
	await shell.open_cube_draft("c1", "My cube")
	assert_eq(shell.current_id, "table")
	assert_eq(shell.toasts().back().text(), "Failed to set cube")



# --- progetto D: Limited, conferme e passaggi alla run ----------------------------------------------

func _in(secs: int) -> String:
	return Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + secs) + "Z"


func _run_shell() -> FakeRunDraft:
	builds = []
	var d := FakeRunDraft.new()
	add_child_autofree(d)
	shell.get_parent().remove_child(shell)
	shell.free()
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = mm
	s.settings = settings
	s.default_screens = false
	s.native_dialogs = false
	s.draft = d
	s.ranked = ranked
	s.sfx = sfx
	s.window_unfocused = func() -> bool: return unfocused
	s.request_attention = func() -> void: attention += 1
	s.make_game = func() -> Control:
		var g := FakeGame.new()
		games.append(g)
		return g
	s.screen_factories["draft"] = func() -> Control: return Control.new()
	s.screen_factories["build"] = func(ref: Dictionary) -> Control:
		builds.append(ref)
		return Control.new()
	s.screen_factories["limited"] = func() -> Control: return Control.new()
	add_child_autofree(s)
	shell = s
	return d


var builds: Array = []


func _toast(text: String) -> ShellToast:
	for t in shell.toasts():
		if t.text() == text:
			return t
	return null


func test_voce_limited_apre_la_schermata() -> void:
	shell.screen_factories["limited"] = shell._make_limited
	ranked.set_hub(RankedFakes.fx("hub_guest"))
	shell.show_screen("limited")
	assert_true(shell.current_screen() is LimitedScreen)
	assert_eq(shell.top_bar().active_id(), "limited")
	assert_eq(lobby.owners.get("screen"), ["lobbies", "lobbiesMine"])


func test_conferma_fuori_da_limited() -> void:
	shell.show_screen("play")
	ranked.ready_check.emit({"kind": "pod", "expiresAt": _in(60), "confirmed": false})
	var t := _toast("Your pod is ready")
	assert_not_null(t)
	assert_eq(t.action_button().text, "I’m ready")
	t.action_button().pressed.emit()
	assert_eq(ranked.calls, [["confirm"]])
	assert_eq(sfx.played, ["your_priority"])
	assert_eq(attention, 0)


func test_conferma_partita() -> void:
	shell.show_screen("play")
	ranked.ready_check.emit({"kind": "match", "expiresAt": _in(60), "confirmed": false})
	assert_not_null(_toast("Opponent found"))


func test_conferma_con_finestra_senza_fuoco() -> void:
	unfocused = true
	shell.show_screen("play")
	ranked.ready_check.emit({"kind": "pod", "expiresAt": _in(60), "confirmed": false})
	assert_eq(attention, 1)


func test_toast_conferma_sparisce() -> void:
	shell.show_screen("play")
	ranked.ready_check.emit({"kind": "pod", "expiresAt": _in(60), "confirmed": false})
	ranked.ready_check_ended.emit()
	assert_null(_toast("Your pod is ready"))


func test_conferma_in_limited_senza_toast() -> void:
	shell.screen_factories["limited"] = func() -> Control: return Control.new()
	shell.show_screen("limited")
	ranked.ready_check.emit({"kind": "pod", "expiresAt": _in(60), "confirmed": false})
	assert_null(_toast("Your pod is ready"))
	assert_eq(sfx.played, ["your_priority"])


func test_conferma_in_limited_con_partita_aperta() -> void:
	shell.screen_factories["limited"] = func() -> Control: return Control.new()
	shell.show_screen("limited")
	shell.open_game("M0")
	ranked.ready_check.emit({"kind": "match", "expiresAt": _in(60), "confirmed": false})
	assert_not_null(_toast("Opponent found"))


func test_passaggio_al_draft_da_play() -> void:
	var d := _run_shell()
	ranked.run_drafts = ["L1"]
	shell.show_screen("play")
	ranked.open_requested.emit("draft", "L1")
	await wait_frames(2)
	assert_eq(d.resumed, [["L1", true]])
	assert_eq(shell.current_id, "draft")
	assert_eq(shell.top_bar().active_id(), "limited")


func test_draft_casual_accende_play() -> void:
	var d := _run_shell()
	d.lobby_id = "casual"
	d.active = true
	shell.open_draft()
	assert_eq(shell.top_bar().active_id(), "play")


func test_niente_passaggio_in_partita() -> void:
	var d := _run_shell()
	shell.show_screen("play")
	shell.open_game("M0")
	ranked.open_requested.emit("draft", "L1")
	await wait_frames(2)
	assert_true(shell.game_open())
	assert_eq(shell.current_id, "play")
	# La sessione del draft parte comunque in background (avvisi dei pacchetti).
	assert_eq(d.resumed, [["L1", true]])
	var t := _toast("Drafting now")
	assert_not_null(t)
	assert_true(t.is_persistent())
	assert_eq(t.action_button().text, "Back to the draft")
	t.action_button().pressed.emit()
	await wait_frames(2)
	assert_false(shell.game_open())
	assert_eq(shell.current_id, "draft")


func test_niente_passaggio_con_draft_casual() -> void:
	var d := _run_shell()
	d.lobby_id = "casual"
	d.active = true
	shell.show_screen("play")
	ranked.open_requested.emit("draft", "L1")
	await wait_frames(2)
	assert_eq(d.resumed, [])
	assert_eq(shell.current_id, "play")
	assert_not_null(_toast("Drafting now"))


class BusyScreen extends Control:
	func blocks_takeover() -> bool:
		return true


func test_niente_passaggio_con_editor_sporco() -> void:
	var d := _run_shell()
	shell.screen_factories["decks"] = func() -> Control: return BusyScreen.new()
	shell.show_screen("decks")
	ranked.open_requested.emit("draft", "L1")
	await wait_frames(2)
	assert_eq(d.resumed, [["L1", true]], "sessione in background, schermata intatta")
	assert_eq(shell.current_id, "decks")
	assert_not_null(_toast("Drafting now"))
	ranked.open_requested.emit("match", "M1")
	assert_eq(games.size(), 0)
	var t := _toast("Your game is starting")
	assert_not_null(t)
	assert_eq(t.action_button().text, "Return to the match")


func test_passaggio_alla_partita() -> void:
	_run_shell()
	ranked.run_matches = ["M1"]
	shell.show_screen("decks")
	ranked.open_requested.emit("match", "M1")
	assert_eq(games.size(), 1)
	assert_eq(games[0].opened, [["match", "M1"]])
	assert_true(games[0].ranked_run)


func test_passaggio_dal_replay() -> void:
	_run_shell()
	ranked.run_matches = ["M1"]
	shell.show_screen("play")
	shell.open_replay_file(REPLAY)
	ranked.open_requested.emit("match", "M1")
	assert_eq(games.size(), 2)
	assert_eq(games[1].opened, [["match", "M1"]])


func test_passaggio_non_ripetuto_dopo_uscita() -> void:
	_run_shell()
	ranked.run_matches = ["M1"]
	shell.show_screen("play")
	ranked.open_requested.emit("match", "M1")
	games[0].closed.emit()
	assert_false(shell.game_open())
	assert_eq(shell.current_id, "limited")
	assert_eq(games.size(), 1)


func test_partita_normale_non_e_della_run() -> void:
	_run_shell()
	shell.show_screen("play")
	shell.open_game("M9")
	assert_false(games[0].ranked_run)
	games[0].closed.emit()
	assert_eq(shell.current_id, "play")


func test_fine_draft_della_run() -> void:
	var d := _run_shell()
	ranked.run_drafts = ["L1"]
	d.lobby_id = "L1"
	d.active = true
	shell.open_draft()
	d.completed.emit({"source": "run", "id": "D"})
	assert_eq(builds, [{"source": "run", "banner": true}])
	assert_eq(shell.current_id, "build")
	assert_eq(shell.top_bar().active_id(), "limited")


func test_fine_draft_della_run_in_partita() -> void:
	var d := _run_shell()
	shell.show_screen("play")
	shell.open_game("M0")
	d.completed.emit({"source": "run", "id": "D"})
	assert_eq(builds, [])
	var t := _toast("Draft complete")
	assert_not_null(t)
	assert_true(t.is_persistent())


func test_notifica_della_run() -> void:
	ranked.notice.emit("You missed the ready check")
	assert_not_null(_toast("You missed the ready check"))


func test_errore_della_run_fuori_da_limited() -> void:
	shell.show_screen("play")
	ranked.failed.emit("Could not join the pod.")
	assert_not_null(_toast("Could not join the pod."))



func _open_check_hub() -> Dictionary:
	var h := RankedFakes.fx("hub_pod_ready_bundle")
	h["readyCheck"]["expiresAt"] = _in(60)
	return h


func test_conferma_ricompare_uscendo_da_limited() -> void:
	shell.screen_factories["limited"] = func() -> Control: return Control.new()
	shell.show_screen("limited")
	var h := _open_check_hub()
	ranked.hub = h
	ranked.ready_check.emit(h["readyCheck"])
	assert_null(_toast("Your pod is ready"))
	shell.show_screen("play")
	assert_not_null(_toast("Your pod is ready"))


func test_conferma_non_partita_ricompare() -> void:
	shell.show_screen("play")
	var h := _open_check_hub()
	ranked.hub = h
	ranked.ready_check.emit(h["readyCheck"])
	ranked.busy = true
	_toast("Your pod is ready").action_button().pressed.emit()
	assert_not_null(_toast("Your pod is ready"), "confirm() non partita: il toast torna")
	ranked.busy = false
	_toast("Your pod is ready").action_button().pressed.emit()
	assert_eq(ranked.calls, [["confirm"]])
	ranked.failed.emit("Could not confirm. Try again.")
	assert_not_null(_toast("Your pod is ready"), "conferma fallita: il toast torna")
