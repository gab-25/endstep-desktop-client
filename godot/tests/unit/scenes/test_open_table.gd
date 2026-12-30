extends GutTest
## Gioca, scheda "Open a table" (Task 14): caselle dei tipi di tavolo con i testi del sito (U17),
## Draft e Sealed disattivati fino alla fase 4, creazione del tavolo (privato, U14) e apertura della
## sua lobby nella Shell, ingresso con un codice d'invito (U13). Servizi finti; nessuna rete.

const Fakes := preload("res://tests/helpers/play_fakes.gd")

var session: Fakes.FakeSession
var lobby: Fakes.FakeLobby
var shell: Fakes.FakeShell
var settings: Fakes.FakeSettings
var play: PlayScreen
var services: Array = []
## Chiamate di ogni servizio (restano dopo che Gioca libera il servizio di un errore).
var call_logs: Array = []
var next_ok := true
var next_error := ""


func before_each() -> void:
	services = []
	call_logs = []
	next_ok = true
	next_error = ""
	session = Fakes.FakeSession.new()
	add_child_autofree(session)
	lobby = Fakes.FakeLobby.new()
	add_child_autofree(lobby)
	shell = Fakes.FakeShell.new()
	add_child_autofree(shell)
	settings = Fakes.FakeSettings.new()
	add_child_autofree(settings)
	play = _make()


func after_each() -> void:
	for s in services:
		if is_instance_valid(s) and s.get_parent() == null:
			s.free()
	services = []


func _make(size := Vector2(1280, 720)) -> PlayScreen:
	var p := PlayScreen.new()
	p.session = session
	p.lobby = lobby
	p.matchmaking = Fakes.FakeMatchmaking.new()
	add_child_autofree(p.matchmaking)
	p.decks = Fakes.FakeDecks.new()
	add_child_autofree(p.decks)
	p.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(p.catalog)
	p.settings = settings
	p.shell = shell
	p.make_table_service = func() -> Node:
		var s := Fakes.FakeTableService.new()
		s.ok = next_ok
		s.error = next_error
		s.reply = Fakes.fixture("lobby_create_vsbot.json")
		services.append(s)
		call_logs.append(s.calls)
		return s
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	host.add_child(p)
	p.show_tab("open")
	return p


func _panel() -> OpenTablePanel:
	return play.open_panel()


func test_table_kind_tiles() -> void:
	var o := _panel()
	assert_eq(o.kinds(), Formats.TABLE_KINDS)
	var titles := o.kinds().map(func(k: String) -> String: return o.tile(k).title_text())
	assert_eq(titles, ["Constructed", "vs Bot", "Commander", "Draft", "Sealed", "Momir Basic",
		"Forgetful Fish", "Freeplay"], "nomi delle caselle del sito (U17)")
	assert_eq(o.tile("constructed").blurb_text(), "Bring your own deck.")
	assert_eq(o.tile("vs_bot").blurb_text(), "Solo practice against the AI.")
	assert_eq(o.tile("commander").blurb_text(), "100-card singleton, 40 life.")
	assert_eq(o.tile("momir").blurb_text(), "No deck, random creatures.")
	assert_eq(o.tile("forgetful_fish").blurb_text(), "Two duelists, one shared library.")
	assert_eq(o.tile("freeplay").blurb_text(), "Any cards, no deck rules.")
	assert_true(o.tile("constructed").is_visible_in_tree())
	assert_eq(o.code_edit().placeholder_text, "ABCD1234")


func test_draft_sealed_disabled_until_limited() -> void:
	var o := _panel()
	for k in ["draft", "sealed"]:
		var t := o.tile(k)
		assert_true(t.disabled, k + " disattivato fino alla fase 4")
		assert_true(t.is_visible_in_tree(), k + " visibile")
		assert_eq(t.badge_text(), "Coming soon")
		assert_string_contains(t.tooltip_text, "Coming soon.")
		assert_string_contains(t.tooltip_text, "arrive with Limited")
		t.pressed.emit()
	await wait_process_frames(3)
	assert_eq(services.size(), 0, "nessun tavolo draft o sealed")
	for k in ["constructed", "vs_bot", "commander", "momir", "forgetful_fish", "freeplay"]:
		assert_false(o.tile(k).disabled, k)
		assert_eq(o.tile(k).badge_text(), "")


func test_tile_creates_table_and_opens_lobby() -> void:
	var o := _panel()
	o.tile("vs_bot").pressed.emit()
	o.tile("constructed").pressed.emit() # secondo clic con la creazione in volo: niente
	assert_true(play.table_busy())
	assert_true(o.tile("constructed").disabled, "caselle ferme durante la creazione")
	await wait_process_frames(3)
	assert_eq(services.size(), 1, "una sola creazione")
	assert_eq(call_logs[0], [["create", "vs_bot", ""]],
		"vs Bot: tavolo privato con il bot (config del sito), nome predefinito")
	assert_eq(shell.tables.size(), 1)
	assert_eq(shell.tables[0][0], "00000000-0000-4000-8000-000000000030")
	assert_eq(shell.tables[0][1], services[0], "la lobby riceve il TableService del tavolo")
	assert_false(play.table_busy())
	assert_false(o.tile("constructed").disabled)
	# Errore: resta su Gioca con il messaggio, nessuna lobby.
	next_ok = false
	next_error = "Failed to open table (HTTP 500)"
	o.tile("commander").pressed.emit()
	await wait_process_frames(3)
	assert_eq(call_logs[1], [["create", "commander", ""]])
	assert_eq(shell.tables.size(), 1)
	assert_eq(o.status_text(), "Failed to open table (HTTP 500)")


func test_join_by_code() -> void:
	var o := _panel()
	assert_true(o.join_button().disabled, "campo vuoto")
	o.code_edit().text = "ab1"
	o.code_edit().text_changed.emit("ab1")
	assert_true(o.join_button().disabled, "meno di 4 caratteri")
	o.code_edit().text = "https://endstep.cc/join/k7qf2m"
	o.code_edit().text_changed.emit(o.code_edit().text)
	assert_false(o.join_button().disabled, "link d'invito valido")
	o.join_button().pressed.emit()
	o.join_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(services.size(), 1)
	assert_eq(call_logs[0], [["join_by_code", "https://endstep.cc/join/k7qf2m"]])
	assert_eq(shell.tables.size(), 1)
	assert_eq(shell.tables[0][1], services[0])
	# Codice sconosciuto: il testo del sito, nessuna lobby; Invio nel campo invia.
	next_ok = false
	next_error = "Lobby not found with that invite code"
	o.code_edit().text = "ZZZZ9999"
	o.code_edit().text_submitted.emit("ZZZZ9999")
	await wait_process_frames(3)
	assert_eq(call_logs[1], [["join_by_code", "ZZZZ9999"]])
	assert_eq(shell.tables.size(), 1)
	assert_eq(o.status_text(), "Lobby not found with that invite code")


func test_text_never_below_11px_at_1280() -> void:
	await wait_process_frames(2)
	for n in play.find_children("*", "Control", true, false):
		if (n is Label or n is Button or n is LineEdit) and n.is_visible_in_tree():
			assert_gte((n as Control).get_theme_font_size("font_size"), 11, str(n.get("text")))
	assert_lte(play.get_combined_minimum_size().y, 720.0 - 56.0, "sta sotto la barra a 1280x720")


func test_shell_open_table_keeps_service() -> void:
	var s: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	s.session = session
	s.lobby = lobby
	s.matchmaking = play.matchmaking
	s.decks = play.decks
	s.catalog = play.catalog
	s.native_dialogs = false
	var h := Control.new()
	h.size = Vector2(1280, 720)
	add_child_autofree(h)
	h.add_child(s)
	await wait_process_frames(1)
	var svc := TableService.new()
	svc.session = session
	svc.table = TableInfo.from_dict(Fakes.fixture("lobby_create_vsbot.json"))
	s.open_table("t1", svc)
	assert_true(s.current_screen() is TableLobbyScreen, "la lobby del tavolo (Task 15)")
	assert_eq(s.current_id, "table")
	assert_eq(s.current_table_id, "t1")
	assert_eq(s.table_service(), svc, "la Shell tiene il servizio del tavolo")
	assert_true(svc.is_inside_tree(), "il servizio vive con la schermata del tavolo")
	s.show_screen("play")
	await wait_process_frames(1)
	assert_false(is_instance_valid(svc), "lasciando il tavolo il servizio si libera")
	assert_eq(s.table_service(), null)


func test_create_error_without_text_uses_site_message() -> void:
	next_ok = false
	next_error = ""
	_panel().tile("freeplay").pressed.emit()
	await wait_process_frames(3)
	assert_eq(_panel().status_text(), "Failed to open table", "testo di pT del sito")


## Fix finale: Gioca liberata con la creazione in volo. La richiesta è già partita: rientrando in
## Gioca non si può creare un secondo tavolo finché la prima non risponde; poi il servizio si
## libera da solo e nessuna lobby si apre (il tavolo resta in Yours).
func test_reentering_play_mid_create_stays_busy() -> void:
	_panel().tile("constructed").pressed.emit()
	assert_eq(services.size(), 1)
	var svc: Node = services[0]
	play.get_parent().remove_child(play)
	play.free()
	play = _make()
	var o := _panel()
	assert_true(play.table_busy(), "stato condiviso tra le istanze di Gioca")
	assert_true(o.tile("constructed").disabled)
	o.tile("constructed").pressed.emit()
	assert_eq(services.size(), 1, "nessun secondo tavolo")
	await wait_process_frames(4)
	assert_false(is_instance_valid(svc), "finita la risposta, il servizio si libera")
	assert_eq(shell.tables, [], "nessuna lobby aperta")
	assert_false(play.table_busy())
	assert_false(o.tile("constructed").disabled, "le caselle tornano attive")


## Review Focus 1: se nel frattempo si è aperta una partita, il tavolo non si apre sopra.
func test_no_lobby_if_game_opened_meanwhile() -> void:
	_panel().tile("constructed").pressed.emit()
	shell.game = true
	await wait_process_frames(3)
	assert_eq(shell.tables, [], "la partita ha la precedenza")
	assert_false(is_instance_valid(services[0]), "il servizio non serve più")
	assert_eq(_panel().status_text(), "", "nessun errore: il tavolo resta in Yours")
	assert_false(play.table_busy())


## Task 15: le caselle Constructed, Commander e vs Bot creano il tavolo con la config ricordata
## dalla lobby (`endstep:table-memory:<gioco>` del sito, `_w`); senza memoria, quella iniziale.
func test_tiles_use_remembered_config() -> void:
	settings.set_value("table_memory", "constructed", {"formatId": "Pauper", "formatLabel": "Pauper",
		"gamesPerMatch": 3.0, "podSize": 2.0, "timeBankSeconds": 1500.0, "rollbackEnabled": true,
		"visibility": "public"})
	settings.set_value("table_memory", "commander", {"formatId": "Commander", "podSize": 4,
		"freeMulligans": 1})
	settings.set_value("table_memory", "vsBot", {"formatId": "casual", "aiOpponent": true,
		"aiProfile": "Reckless", "gamesPerMatch": 3, "timeBankSeconds": 600})
	var o := _panel()
	for k in ["constructed", "commander", "vs_bot", "momir"]:
		o.tile(k).pressed.emit()
		await wait_process_frames(3)
	var cfgs: Array = services.map(func(s: Node) -> Dictionary: return s.configs[0])
	assert_eq(cfgs[0], {"podSize": 2, "formatId": "Pauper", "format": "constructed",
		"gamesPerMatch": 3, "timeBankSeconds": 1500, "rollbackEnabled": true})
	assert_eq(cfgs[1], {"podSize": 4, "formatId": "Commander", "format": "commander",
		"freeMulligans": 1})
	assert_eq(cfgs[2], {"podSize": 2, "formatId": "casual", "format": "constructed",
		"gamesPerMatch": 1, "vsBot": true, "aiOpponent": true, "aiProfile": "Reckless"},
		"vs Bot: sempre 1 partita, niente orologio (come `_w`)")
	assert_eq(cfgs[3], Formats.table_config("momir"), "senza memoria: la config iniziale")


func test_remembered_config_ignores_bad_values() -> void:
	settings.set_value("table_memory", "constructed", {"formatId": 7, "podSize": 5,
		"gamesPerMatch": 2, "rollbackEnabled": "yes"})
	_panel().tile("constructed").pressed.emit()
	await wait_process_frames(3)
	assert_eq(services[0].configs[0], Formats.table_config("constructed"))
