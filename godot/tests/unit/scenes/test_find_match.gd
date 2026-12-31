extends GutTest
## Gioca, scheda "Find a match" (Task 13): carte dei formati, scelta del deck per formato, opzioni
## della coda, "Find match" e ricerca in corso, "Play vs bot", scelte salvate in `Settings`,
## interesse della `Lobby` e testi mai sotto 11 px a 1280x720. Servizi finti; nessuna rete.

const FIX := "res://tests/fixtures/lobby/"
const SETTINGS_PATH := "user://test_find_match.cfg"
const PLAY_LISTS := ["lobbies", "lobbiesMine", "activeMatches", "activeDrafts", "queue"]
const MatchmakingScript := preload("res://src/services/matchmaking.gd")


class FakeSession extends Node:
	signal signed_out()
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
var practice := {"decks": [], "created": false}
var practice_calls := 0


func before_each() -> void:
	now = 1000.0
	bot_calls = []
	bot_result = {"match_id": "m1", "error": "", "resumed": false}
	practice = {"decks": [], "created": false}
	practice_calls = 0
	FindMatchPanel.clear_caches()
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
	p.practice_decks = func() -> Dictionary:
		practice_calls += 1
		return practice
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


## Il deck non blocca (decisione del coordinatore, come il sito): basta un formato spuntato.
func test_find_disabled_without_deck() -> void:
	var f := _panel()
	assert_true(f.find_button().disabled, "nessun formato spuntato")
	assert_eq(f.hint_text(), "Tick at least one format.")
	f.format_card("Pauper").toggle_requested.emit()
	assert_false(f.find_button().disabled, "Pauper senza deck: si può cercare")
	assert_eq(f.hint_text(), "")
	assert_eq(f.suggestion_text(), "Choose a Pauper deck", "resta un suggerimento")
	f.set_deck("Pauper", "d1")
	assert_eq(f.suggestion_text(), "")
	assert_eq(f.format_card("Pauper").deck_text(), "Elves")
	assert_eq(f.format_card("Pauper").choose_button().text, "Change")
	f.format_card("Modern").toggle_requested.emit()
	assert_false(f.find_button().disabled)
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(mm.joins[0]["selection"][1], {"format_id": "Modern", "deck_id": "", "ranked": true},
		"senza deck: deck_id vuoto, queue_body non lo mette in decks")
	var body := MatchmakingScript.queue_body(mm.joins[0]["selection"], "either", "any", 0)
	assert_eq(body["decks"], {"Pauper": "d1"})
	mm.cancel()
	mm.cooldown_until = now + 60.0
	f.refresh()
	assert_true(f.find_button().disabled, "coda ferma per il cooldown")
	assert_eq(f.hint_text(), "Matchmaking is paused.")


## Prima di GET /api/queue ranked e ladder non si conoscono: niente "Find match" (IMPORTANT 1).
func test_find_waits_for_queue_info() -> void:
	settings.set_value("play", "stakes", "ranked")
	settings.set_value("play", "rating_range", 200)
	lobby.queue_info = {}
	play = _make()
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	assert_true(f.find_button().disabled, "coda non letta")
	assert_eq(f.hint_text(), "Loading…")
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(mm.joins.size(), 0)
	lobby.queue_info = JsonUtil.parse(FileAccess.get_file_as_string(FIX + "queue_get.json"))
	lobby.list_updated.emit("queue")
	assert_false(f.find_button().disabled)
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	var j: Dictionary = mm.joins[0]
	var body := MatchmakingScript.queue_body(j["selection"], j["stakes"], j["length"], j["rating_range"],
		j["ladder"])
	assert_eq(body["stakes"], "ranked")
	assert_eq(body["ratingRange"], {"Pauper": 200}, "ranked e gap arrivano davvero al server")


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
	assert_eq(settings.get_value("play", "terms"), {})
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
	f.chip("stakes", "casual").pressed.emit()
	assert_eq(f.format_card("Pauper").rating_text(), "Ranked", "stakes casual: niente rating")
	f.chip("stakes", "either").pressed.emit()
	f.terms_dialog()
	f._set_terms("Pauper", {"stakes": "casual", "length": "any"})
	assert_eq(f.format_card("Pauper").rating_text(), "Ranked", "termini propri casual: niente rating")
	assert_eq(f.format_card("Commander").rating_text(), "Casual")
	assert_eq(f.activity_text(), "1074 games matching these settings in the last 2 hours")


func test_interest_lists_follow_tab() -> void:
	watch_signals(play)
	assert_true("queue" in play.interest_lists(), "Find a match legge GET /api/queue dalla Lobby")
	play.show_tab("open")
	assert_signal_emitted(play, "interest_changed")
	assert_eq(play.interest_lists(), PLAY_LISTS, "il pannello di destra conta la coda su ogni scheda")
	play.show_tab("find")
	assert_eq(play.interest_lists(), PLAY_LISTS)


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
	assert_eq(lobby.owners.get("screen"), PLAY_LISTS)
	(s.current_screen() as PlayScreen).now_panel().show_tab("live")
	assert_eq(lobby.owners.get("screen"), PLAY_LISTS + ["spectatable"],
		"la scheda cambia: la Shell ridichiara l'interesse")
	(s.current_screen() as PlayScreen).now_panel().show_tab("tables")
	assert_eq(lobby.owners.get("screen"), PLAY_LISTS)
	s.show_screen("decks")
	assert_false(lobby.owners.has("screen"), "fuori da Gioca nessun elenco")
	await wait_process_frames(1)


## Elenco dei deck vuoto (non arrivato o fallito): mai un deck non scelto (IMPORTANT 3).
func test_vs_bot_with_empty_list_asks_to_choose() -> void:
	decks.decks = []
	practice = {"decks": [{"id": "x1", "name": "Real deck", "format": "constructed",
		"formatId": "Modern", "commanders": 0}, {"id": "x2", "name": "Other", "format": "commander",
		"formatId": "Commander", "commanders": 1}], "created": false}
	play = _make()
	var f := _panel()
	f.bot_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(practice_calls, 1)
	assert_eq(bot_calls.size(), 0, "nessuna partita senza scelta")
	var picker := f.deck_picker()
	assert_true(picker.visible)
	assert_eq(picker.deck_ids(), ["x1", "x2"])
	picker.pick("x2")
	await wait_process_frames(2)
	assert_eq(bot_calls, [practice["decks"][1]], "il dizionario intero, con i comandanti")
	assert_eq(shell.games, ["m1"])


## Solo il deck di prova appena creato per l'ospite fa partire la partita da sola.
func test_vs_bot_guest_practice_deck_starts() -> void:
	decks.decks = []
	practice = {"decks": [{"id": "p1", "name": "Practice vs bot", "format": "constructed",
		"formatId": "casual", "commanders": 0}], "created": true}
	play = _make()
	var f := _panel()
	f.bot_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(bot_calls.size(), 1)
	assert_eq(bot_calls[0]["id"], "p1")
	assert_false(f.deck_picker().visible)
	assert_eq(decks.loads, 1, "l'elenco si rilegge con il deck nuovo")


## "Your own gap, 25 to 1000" (U18, `cw` del sito).
func test_custom_gap() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	var e := f.gap_edit()
	assert_eq(e.tooltip_text, "Your own gap, 25 to 1000")
	assert_true(e.editable)
	e.text = "5"
	e.text_changed.emit("5")
	assert_eq(f.hint_text(), "Enter 25 to 1000.")
	assert_true(f.find_button().disabled)
	e.text = "12a3"
	e.text_changed.emit("12a3")
	assert_eq(e.text, "123", "solo cifre")
	assert_eq(f.hint_text(), "")
	e.text = "1500"
	e.text_changed.emit("1500")
	e.text_submitted.emit("1500")
	assert_eq(settings.get_value("play", "rating_range"), 0, "fuori dai limiti: si torna a prima")
	assert_eq(e.text, "")
	e.text = "300"
	e.text_changed.emit("300")
	e.text_submitted.emit("300")
	assert_eq(settings.get_value("play", "rating_range"), 300)
	assert_eq(e.text, "300")
	for g in [100, 200, 400, 0]:
		assert_false(f.chip("rating_range", g).button_pressed, "nessun preset acceso")
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(mm.joins[0]["rating_range"], 300)
	mm.cancel()
	# Solo con un formato ranked non casual: altrimenti "Ranked only".
	f.format_card("Pauper").toggle_requested.emit()
	f.format_card("Commander").toggle_requested.emit()
	assert_false(e.editable)
	assert_false(f.gap_applies())


## "Length and stakes for this format" e "Same as the others: " (U17, `rw` del sito).
func test_terms_per_format() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	f.format_card("Commander").toggle_requested.emit()
	var card := f.format_card("Pauper")
	assert_true(card.terms_button().is_visible_in_tree())
	assert_eq(card.terms_button().text, "Any clock · Either stakes")
	assert_eq(f.format_card("Commander").terms_button().text, "Any clock · Casual",
		"senza ladder: sempre casual")
	assert_false(f.format_card("Modern").terms_button().is_visible_in_tree(), "solo spuntate")
	card.terms_button().pressed.emit()
	var dlg := f.terms_dialog()
	assert_true(dlg.visible)
	assert_eq(dlg.title, "Pauper")
	assert_not_null(dlg.button("Quick"))
	dlg.button("Quick").pressed.emit()
	assert_eq(card.terms_button().text, "Quick · Either stakes")
	dlg.button("Ranked").pressed.emit()
	assert_eq(card.terms_button().text, "Ranked · ladder clock")
	assert_eq(settings.get_value("play", "terms"), {"Pauper": {"stakes": "ranked", "length": "quick"}})
	assert_not_null(dlg.button("Same as the others: Any clock · Either stakes"))
	assert_true(dlg.button("Quick").disabled, "Ranked: la durata la fissa il ladder")
	f.format_card("Commander").terms_button().pressed.emit()
	assert_eq(dlg.title, "Commander")
	assert_null(dlg.button("Ranked"), "senza ladder niente Stakes")
	dlg.hide()
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	var sel: Array = mm.joins[0]["selection"]
	assert_eq(sel[0]["stakes"], "ranked")
	assert_eq(sel[0]["length"], "quick")
	assert_false(sel[1].has("stakes"), "Commander segue i termini comuni")
	var body := MatchmakingScript.queue_body(sel, "either", "any", 0)
	assert_eq(body["intents"][0], {"format": "Pauper", "stakes": "ranked", "length": "quick"})
	mm.cancel()
	# Termini comuni uguali a quelli propri: non sono più propri (`Xx`).
	f.chip("stakes", "ranked").pressed.emit()
	f.chip("length", "quick").pressed.emit()
	assert_eq(settings.get_value("play", "terms"), {})
	f.chip("stakes", "either").pressed.emit()
	f.format_card("Pauper").terms_button().pressed.emit()
	f.terms_dialog().button("Long").pressed.emit()
	f.terms_dialog().button("Same as the others: Quick · Either stakes").pressed.emit()
	assert_eq(settings.get_value("play", "terms"), {})
	assert_false(f.terms_dialog().visible)
	assert_string_contains(f.activity_query(), "terms=", "Commander casual differisce dai comuni")


## Durante la ricerca le scelte restano evidenziate anche se spente.
func test_searching_keeps_pills_highlighted() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	f.chip("stakes", "ranked").pressed.emit()
	f.chip("rating_range", 200).pressed.emit()
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	var b := f.chip("rating_range", 200)
	assert_true(b.disabled)
	assert_true(b.button_pressed)
	var on: StyleBoxFlat = b.get_theme_stylebox("disabled")
	var off: StyleBoxFlat = f.chip("rating_range", 100).get_theme_stylebox("disabled")
	assert_ne(on.border_color, off.border_color, "la scelta si distingue dalle altre")
	assert_eq(b.get_theme_color("font_disabled_color").r8, PlayScreen.GOLD2.r8)


## Cache di pin e attività: per utente, svuotate all'uscita e limitate.
func test_caches_cleared_and_bounded() -> void:
	var f := _panel()
	for i in 40:
		f._cache_activity("u1\nq%d" % i, {"games": i})
	assert_lte(f.activity_cache_size(), FindMatchPanel.ACTIVITY_CACHE_MAX)
	FindMatchPanel._pins_cache["u1"] = ["Pauper"]
	session.signed_out.emit()
	assert_eq(f.activity_cache_size(), 0)
	assert_eq(FindMatchPanel._pins_cache, {})


## "Find match" non prende il focus: il gap scritto senza Invio parte lo stesso (fix round 2).
func test_find_commits_typed_gap() -> void:
	var f := _panel()
	f.format_card("Pauper").toggle_requested.emit()
	var e := f.gap_edit()
	e.text = "300"
	e.text_changed.emit("300")
	f.find_button().pressed.emit()
	await wait_process_frames(1)
	assert_eq(mm.joins.size(), 1)
	var j: Dictionary = mm.joins[0]
	assert_eq(j["rating_range"], 300)
	var body := MatchmakingScript.queue_body(j["selection"], j["stakes"], j["length"], j["rating_range"],
		j["ladder"])
	assert_eq(body["ratingRange"], {"Pauper": 300})
	assert_eq(settings.get_value("play", "rating_range"), 300)


## `GET /api/me/last-decks` precompila i formati senza un deck valido (`ra`/`z` del sito), una
## lettura per sessione, di nuovo dopo l'uscita dall'account.
func test_last_decks_prefill() -> void:
	var http := FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	http.set_route("/api/me/format-pins", 200, JSON.stringify({"pins": null}), ["Content-Type: application/json"])
	http.set_route("/api/me/last-decks", 200, JSON.stringify({"lastDecks": [
		{"bucket": "constructed", "formatId": "Modern", "deckId": "d2"},
		{"bucket": "constructed", "formatId": "Pauper", "deckId": "d4"},
		{"bucket": "commander", "formatId": "Commander", "deckId": "gone"},
	]}), ["Content-Type: application/json"])
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	settings.set_value("play", "decks", {"Pauper": "d1", "Premodern": "zzz"})
	play = _make()
	var f := _panel()
	var n := func() -> int:
		return http.requests.filter(func(r): return r["path"] == "/api/me/last-decks").size()
	assert_true(await wait_until(func() -> bool: return f.deck_for("Modern") == "d2", 3.0))
	assert_eq(f.deck_for("Pauper"), "d1", "un deck valido già scelto resta")
	assert_eq(f.deck_for("Commander"), "", "il deck dell'ultima partita non esiste più")
	assert_eq(settings.get_value("play", "decks"), {"Pauper": "d1", "Modern": "d2"},
		"il deck sparito si toglie, il precompilato si salva")
	assert_eq(n.call(), 1)
	play = _make()
	await wait_process_frames(5)
	assert_eq(n.call(), 1, "una lettura per sessione")
	session.signed_out.emit()
	play = _make()
	assert_true(await wait_until(func() -> bool: return n.call() == 2, 3.0), "dopo l'uscita si rilegge")
