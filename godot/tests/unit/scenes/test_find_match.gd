extends GutTest
## Gioca, scheda "Find a match" (Task 13): carte dei formati, scelta del deck per formato, opzioni
## della coda, "Find match" e ricerca in corso, "Play vs bot", scelte salvate in `Settings`,
## interesse della `Lobby` e testi mai sotto 11 px a 1280x720. Servizi finti; nessuna rete.

const FIX := "res://tests/fixtures/lobby/"
const SETTINGS_PATH := "user://test_find_match.cfg"


class FakeSession extends Node:
	var api: ApiClient = null
	var socket: Node = null
	var user: Dictionary = {"id": "u1", "username": "Gab25"}


class FakeLobby extends Node:
	signal list_updated(list: String)
	signal figures_changed()
	var online := 0
	var matches_in_progress := 0
	var queue_info: Dictionary = {}
	var owners: Dictionary = {}
	func set_interest(lists: Array, owner: String = "screen") -> void:
		if lists.is_empty():
			owners.erase(owner)
		else:
			owners[owner] = lists.duplicate()


class FakeMatchmaking extends Node:
	signal status_changed(status: String)
	signal match_found(found: Dictionary)
	var status := "idle"
	var searching_since := 0.0
	var last_error := ""
	var cooldown_until := 0.0
	var busy_until := 0.0
	var joins: Array = []
	var cancels := 0
	var now := 0.0
	func join(selection: Array, stakes: String, length: String, rating_range: int,
			ladder: bool = true) -> bool:
		joins.append({"selection": selection, "stakes": stakes, "length": length,
			"rating_range": rating_range, "ladder": ladder})
		status = "searching"
		searching_since = now
		status_changed.emit(status)
		return true
	func cancel() -> bool:
		cancels += 1
		status = "idle"
		searching_since = 0.0
		status_changed.emit(status)
		return true


class FakeDecks extends Node:
	signal list_changed()
	var decks: Array[Deck] = []
	var loads := 0
	var age := INF
	func list_age() -> float:
		return age
	func load_list() -> bool:
		loads += 1
		age = 0.0
		list_changed.emit()
		return true


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	var asked: Array = []
	func texture(card_name: String, size: String = "normal") -> Texture2D:
		asked.append([card_name, size])
		return null


class FakeShell extends Node:
	var games: Array = []
	var toasts: Array = []
	func open_game(id: String) -> void:
		games.append(id)
	func show_toast(text: String, _label: String = "", _action: Callable = Callable(), _secs: float = 5.0) -> void:
		toasts.append(text)


var session: FakeSession
var lobby: FakeLobby
var mm: FakeMatchmaking
var decks: FakeDecks
var catalog: FakeCatalog
var shell: FakeShell
var settings: Node
var host: Control
var play: PlayScreen
var now := 1000.0
var bot_calls: Array = []
var bot_result := {"match_id": "m1", "error": "", "resumed": false}


func before_each() -> void:
	now = 1000.0
	bot_calls = []
	bot_result = {"match_id": "m1", "error": "", "resumed": false}
	DirAccess.remove_absolute(SETTINGS_PATH)
	session = FakeSession.new()
	add_child_autofree(session)
	lobby = FakeLobby.new()
	lobby.queue_info = JsonUtil.parse(FileAccess.get_file_as_string(FIX + "queue_get.json"))
	add_child_autofree(lobby)
	mm = FakeMatchmaking.new()
	mm.now = now
	add_child_autofree(mm)
	decks = FakeDecks.new()
	decks.decks = _decks()
	decks.age = 1.0
	add_child_autofree(decks)
	catalog = FakeCatalog.new()
	add_child_autofree(catalog)
	shell = FakeShell.new()
	add_child_autofree(shell)
	settings = _settings()
	play = _make()


func after_each() -> void:
	DirAccess.remove_absolute(SETTINGS_PATH)


func _settings() -> Node:
	var s: Node = load("res://src/services/settings.gd").new()
	s.path = SETTINGS_PATH
	s.load_file()
	add_child_autofree(s)
	return s


func _decks() -> Array[Deck]:
	var out: Array[Deck] = []
	for d in [
		{"id": "d1", "name": "Elves", "format": "constructed", "formatId": "Pauper",
			"cover": {"cardName": "Llanowar Elves"}},
		{"id": "d2", "name": "Burn", "format": "constructed", "formatId": "Modern"},
		{"id": "d3", "name": "Slimefoot & Squee", "format": "commander", "formatId": "Commander",
			"commanders": [{"name": "Slimefoot and Squee", "quantity": 1}]},
		{"id": "d4", "name": "Pile", "format": "constructed", "formatId": "casual"},
	]:
		out.append(Deck.from_dict(d))
	return out


func _make(size := Vector2(1280, 720)) -> PlayScreen:
	var p := PlayScreen.new()
	p.session = session
	p.lobby = lobby
	p.matchmaking = mm
	p.settings = settings
	p.decks = decks
	p.catalog = catalog
	p.shell = shell
	p.clock = func() -> float: return now
	p.start_bot = func(deck: Dictionary) -> Dictionary:
		bot_calls.append(deck)
		return bot_result
	host = Control.new()
	host.size = size
	add_child_autofree(host)
	host.add_child(p)
	return p


func _panel() -> FindMatchPanel:
	return play.find_panel()


func test_select_multiple_formats() -> void:
	var f := _panel()
	assert_eq(f.shown_formats(), ["Pauper", "Modern", "Premodern", "Commander"],
		"senza pin salvati: i formati predefiniti del sito")
	f.format_card("Pauper").toggle_requested.emit()
	f.format_card("Commander").toggle_requested.emit()
	assert_eq(f.ticked(), ["Pauper", "Commander"])
	assert_true(f.format_card("Pauper").ticked)
	assert_true(f.format_card("Commander").ticked)
	assert_false(f.format_card("Modern").ticked)
	f.format_card("Pauper").toggle_requested.emit()
	assert_eq(f.ticked(), ["Commander"], "un secondo clic toglie la spunta")
	assert_eq(f.format_card("Modern").title_text(), "Modern")
	assert_eq(f.format_card("Modern").deck_text(), "No Modern deck")
	assert_eq(f.format_card("Modern").choose_button().text, "Choose")


func test_find_disabled_without_deck() -> void:
	var f := _panel()
	assert_true(f.find_button().disabled, "nessun formato spuntato")
	assert_eq(f.hint_text(), "Tick at least one format.")
	f.format_card("Pauper").toggle_requested.emit()
	assert_true(f.find_button().disabled, "Pauper senza deck")
	assert_eq(f.hint_text(), "Choose a Pauper deck")
	f.set_deck("Pauper", "d1")
	assert_false(f.find_button().disabled)
	assert_eq(f.format_card("Pauper").deck_text(), "Elves")
	assert_eq(f.format_card("Pauper").choose_button().text, "Change")
	f.format_card("Modern").toggle_requested.emit()
	assert_true(f.find_button().disabled, "ogni formato spuntato vuole il suo deck")
	f.set_deck("Modern", "d2")
	assert_false(f.find_button().disabled)
	mm.cooldown_until = now + 60.0
	f.refresh()
	assert_true(f.find_button().disabled, "coda ferma per il cooldown")
	assert_eq(f.hint_text(), "Matchmaking is paused.")


func test_find_calls_join_with_selection() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	f.set_deck("Pauper", "d1")
	f.format_card("Commander").toggle_requested.emit()
	f.set_deck("Commander", "d3")
	f.chip("stakes", "ranked").pressed.emit()
	f.chip("rating_range", 200).pressed.emit()
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(mm.joins.size(), 1)
	var j: Dictionary = mm.joins[0]
	assert_eq(j["selection"], [
		{"format_id": "Pauper", "deck_id": "d1", "ranked": true},
		{"format_id": "Commander", "deck_id": "d3", "ranked": false},
	])
	assert_eq(j["stakes"], "ranked")
	assert_eq(j["length"], "any")
	assert_eq(j["rating_range"], 200)
	assert_true(j["ladder"], "formatOptions ha formati ranked")


func test_searching_shows_timer_and_cancel() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	f.set_deck("Pauper", "d1")
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	assert_false(f.find_button().is_visible_in_tree(), "durante la ricerca niente Find match")
	assert_true(f.leave_button().is_visible_in_tree())
	assert_eq(f.leave_button().text, "Leave queue")
	now += 75.0
	await wait_process_frames(2)
	assert_eq(f.timer_label().text, "1:15")
	assert_string_contains(f.queue_text(), "Pauper")
	assert_true(f.format_card("Pauper").locked, "le scelte non cambiano durante la ricerca")
	f.leave_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(mm.cancels, 1)
	assert_true(f.find_button().is_visible_in_tree())
	assert_false(f.leave_button().is_visible_in_tree())
	mm.last_error = "Couldn't leave the queue"
	mm.status_changed.emit("searching")
	assert_eq(f.status_text(), "Couldn't leave the queue", "l'errore della coda va nella riga di stato")


func test_choices_persist_in_settings() -> void:
	assert_eq(settings.get_value("play", "formats"), [])
	assert_eq(settings.get_value("play", "decks"), {})
	assert_eq(settings.get_value("play", "length"), "any")
	assert_eq(settings.get_value("play", "stakes"), "either")
	assert_eq(settings.get_value("play", "rating_range"), 0)
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	f.set_deck("Pauper", "d1")
	f.format_card("Modern").toggle_requested.emit()
	f.chip("length", "quick").pressed.emit()
	f.chip("stakes", "casual").pressed.emit()
	f.chip("rating_range", 400).pressed.emit()
	assert_eq(settings.get_value("play", "formats"), ["Pauper", "Modern"])
	assert_eq(settings.get_value("play", "decks"), {"Pauper": "d1"})
	assert_eq(settings.get_value("play", "length"), "quick")
	assert_eq(settings.get_value("play", "stakes"), "casual")
	assert_eq(settings.get_value("play", "rating_range"), 400)
	# Un file nuovo letto da capo e una schermata nuova ritrovano le scelte.
	var again := _settings()
	assert_eq(again.get_value("play", "decks"), {"Pauper": "d1"})
	settings = again
	play = _make()
	var g := _panel()
	assert_eq(g.ticked(), ["Pauper", "Modern"])
	assert_eq(g.format_card("Pauper").deck_text(), "Elves")
	assert_true(g.chip("length", "quick").button_pressed)
	assert_true(g.chip("stakes", "casual").button_pressed)
	assert_true(g.chip("rating_range", 400).button_pressed)
	# Valori fuori dal dominio di U18: tornano ai default.
	settings.set_value("play", "stakes", "whatever")
	settings.set_value("play", "rating_range", 5)
	assert_eq(settings.get_value("play", "stakes"), "either")
	assert_eq(settings.get_value("play", "rating_range"), 0)


func test_vs_bot_opens_game() -> void:
	var f := _panel()
	f.format_card("Modern").toggle_requested.emit()
	f.format_card("Pauper").toggle_requested.emit()
	f.set_deck("Pauper", "d1")
	assert_eq(f.bot_button().text, "Play vs bot")
	f.bot_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(bot_calls.size(), 1)
	assert_eq(bot_calls[0], {"id": "d1", "name": "Elves", "format": "constructed",
		"formatId": "Pauper", "commanders": 0}, "il deck del primo formato spuntato che ne ha uno")
	assert_eq(shell.games, ["m1"])
	# Errore del server: nella riga di stato, nessuna partita aperta.
	bot_result = {"match_id": "", "error": "Couldn't start the game: Deck illegal (Forest banned)",
		"resumed": false}
	f.bot_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(shell.games, ["m1"])
	assert_eq(f.status_text(), "Couldn't start the game: Deck illegal (Forest banned)")
	assert_false(f.bot_button().disabled, "si può riprovare")


func test_vs_bot_without_ticked_deck_asks_for_one() -> void:
	var f := _panel()
	f.bot_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(bot_calls.size(), 0)
	var picker := f.deck_picker()
	assert_true(picker.visible)
	assert_eq(picker.deck_ids(), ["d1", "d2", "d3", "d4"], "contro il bot va bene ogni deck")
	picker.pick("d3")
	await wait_process_frames(2)
	assert_eq(bot_calls.size(), 1)
	assert_eq(bot_calls[0]["id"], "d3")
	assert_eq(bot_calls[0]["commanders"], 1)
	assert_eq(shell.games, ["m1"])


func test_deck_picker_filters_by_format() -> void:
	var ids := func(list: Array) -> Array: return list.map(func(d: Deck) -> String: return d.id)
	assert_eq(ids.call(DeckPicker.fitting(decks.decks, "constructed", "Pauper")), ["d1", "d4"])
	assert_eq(ids.call(DeckPicker.fitting(decks.decks, "commander", "Commander")), ["d3"])
	assert_eq(ids.call(DeckPicker.fitting(decks.decks, "constructed", "momir-basic")),
		["d1", "d2", "d3", "d4"])
	var f := _panel()
	f.format_card("Pauper").choose_button().pressed.emit()
	var picker := f.deck_picker()
	assert_true(picker.visible)
	assert_eq(picker.title, "Choose a Pauper deck")
	assert_eq(picker.deck_ids(), ["d1", "d4"])
	picker.pick("d4")
	assert_false(picker.visible)
	assert_eq(f.deck_for("Pauper"), "d4")
	assert_eq(f.ticked(), ["Pauper"], "scegliere il deck spunta il formato, come il sito")
	assert_eq(f.format_card("Pauper").deck_text(), "Pile")
	f.format_card("Pauper").choose_button().pressed.emit()
	assert_eq(f.deck_picker().title, "Change your Pauper deck")


func test_cover_art_from_deck() -> void:
	var f := _panel()
	f.set_deck("Pauper", "d1")
	assert_has(catalog.asked, ["Llanowar Elves", "artCrop"], "copertina del deck in artCrop")


func test_all_formats_dialog_ticks_any_format() -> void:
	var f := _panel()
	f.all_formats_button().pressed.emit()
	var dlg := f.all_formats_dialog()
	assert_true(dlg.visible)
	assert_eq(dlg.title, "All formats")
	assert_true(dlg.format_ids().has("Oathbreaker"), "elenco da formatOptions della coda")
	dlg.tick("Oathbreaker")
	assert_eq(f.ticked(), ["Oathbreaker"])
	assert_true(f.shown_formats().has("Oathbreaker"), "un formato spuntato compare tra le carte")
	assert_eq(f.format_card("momir-basic"), null)
	dlg.tick("momir-basic")
	assert_eq(f.format_card("momir-basic").deck_text(), "No deck needed")
	assert_null(f.format_card("momir-basic").choose_button(), "Momir non ha deck")
	f.format_card("Oathbreaker").toggle_requested.emit()
	assert_false(f.find_button().disabled, "Momir Basic non vuole un deck")


func test_ratings_on_ticked_ranked_cards() -> void:
	var f := _panel()
	f.apply_activity(JsonUtil.parse(FileAccess.get_file_as_string(FIX + "queue_activity.json")))
	f.format_card("Pauper").toggle_requested.emit()
	assert_eq(f.format_card("Pauper").rating_text(), "1,200", "solo il numero, come il sito")
	assert_eq(f.format_card("Modern").rating_text(), "Ranked", "non spuntata: niente rating")
	assert_eq(f.format_card("Commander").rating_text(), "Casual")
	assert_eq(f.activity_text(), "1074 games matching these settings in the last 2 hours")


func test_interest_lists_follow_tab() -> void:
	watch_signals(play)
	assert_eq(play.interest_lists(), ["queue"], "Find a match legge GET /api/queue dalla Lobby")
	play.show_tab("open")
	assert_signal_emitted(play, "interest_changed")
	assert_eq(play.interest_lists(), [])
	play.show_tab("find")
	assert_eq(play.interest_lists(), ["queue"])


func test_queue_info_update_refreshes_options() -> void:
	lobby.queue_info = {}
	play = _make()
	var f := _panel()
	assert_false(f.chip("stakes", "ranked").is_visible_in_tree(), "senza ladder niente Stakes")
	lobby.queue_info = JsonUtil.parse(FileAccess.get_file_as_string(FIX + "queue_get.json"))
	lobby.list_updated.emit("queue")
	assert_true(f.chip("stakes", "ranked").is_visible_in_tree())
	assert_eq(f.chip("length", "quick").text, "Quick")


func test_preselect_deck() -> void:
	play.show_tab("open")
	play.preselect_deck("d3")
	var f := _panel()
	assert_eq(play.current_tab(), "find")
	assert_eq(f.ticked(), ["Commander"])
	assert_eq(f.deck_for("Commander"), "d3")
	play.preselect_deck("d4")
	assert_eq(f.ticked(), ["Commander", "casual"], "deck casual: formato Casual / no banlist")
	assert_true(f.shown_formats().has("casual"))


func test_decks_loaded_when_stale() -> void:
	assert_eq(decks.loads, 0, "elenco letto da poco: nessuna richiesta")
	decks.age = 31.0
	play = _make()
	assert_eq(decks.loads, 1, "oltre 30 s (staleTime del sito): una lettura")


func test_text_never_below_11px_at_1280() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	f.set_deck("Pauper", "d1")
	await wait_process_frames(2)
	for n in play.find_children("*", "Control", true, false):
		if (n is Label or n is Button) and n.is_visible_in_tree() and str(n.text) != "":
			assert_gte((n as Control).get_theme_font_size("font_size"), 11, str(n.text))
	f.find_button().pressed.emit()
	await wait_process_frames(2)
	for n in play.find_children("*", "Control", true, false):
		if (n is Label or n is Button) and n.is_visible_in_tree() and str(n.text) != "":
			assert_gte((n as Control).get_theme_font_size("font_size"), 11, str(n.text))
	assert_lte(play.get_combined_minimum_size().y, 720.0 - 56.0, "sta sotto la barra a 1280x720")


func test_shell_declares_play_interest() -> void:
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = mm
	s.settings = settings
	s.decks = decks
	s.catalog = catalog
	s.native_dialogs = false
	var h := Control.new()
	h.size = Vector2(1600, 900)
	add_child_autofree(h)
	h.add_child(s)
	await wait_process_frames(1)
	assert_true(s.current_screen() is PlayScreen, "Gioca è la schermata vera")
	assert_eq(lobby.owners.get("screen"), ["queue"])
	(s.current_screen() as PlayScreen).show_tab("open")
	assert_false(lobby.owners.has("screen"), "la scheda cambia: la Shell ridichiara l'interesse")
	(s.current_screen() as PlayScreen).show_tab("find")
	assert_eq(lobby.owners.get("screen"), ["queue"])
	s.show_screen("decks")
	assert_false(lobby.owners.has("screen"), "fuori da Gioca nessun elenco")
	await wait_process_frames(1)
