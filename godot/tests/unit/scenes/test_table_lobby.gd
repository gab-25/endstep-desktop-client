extends GutTest
## Lobby del tavolo (Task 15): intestazione, posti, deck, bot, opzioni,
## invito, avvio, uscita e chiusura, chat "Table talk"; memoria della config per tipo di tavolo.
## `TableService` finto (stessi segnali, risposte dopo un frame), nessuna rete.

const Fakes := preload("res://tests/helpers/play_fakes.gd")
const FIX := "res://tests/fixtures/lobby/"
const ME := "00000000-0000-4000-8000-000000000028"
const GUEST := "00000000-0000-4000-8000-000000000033"
const MY_DECK := "00000000-0000-4000-8000-000000000002"


## Servizio del tavolo finto: registra le chiamate, risponde dopo un frame.
class FakeService extends TableService:
	var calls: Array = []
	var ok := true
	var fail_text := "Failed to update visibility: nope"
	## `launch`: id della partita, oppure "" con i problemi in `launch_issues`.
	var launch_reply := "match-1"
	var launch_issues: Array[String] = []
	var open_ok := true
	var _open_error := "Lobby not found"
	var open_reply: Dictionary = {}
	var chat_ok := true

	func _frame() -> void:
		await (Engine.get_main_loop() as SceneTree).process_frame

	func set_table(d: Dictionary) -> void:
		table = TableInfo.from_dict(d)
		table_changed.emit(table)

	func open(id: String) -> bool:
		calls.append(["open", id])
		await _frame()
		if not open_ok:
			last_error = _open_error
			return false
		set_table(open_reply)
		return true

	func update(changes: Dictionary) -> bool:
		calls.append(["update", changes])
		await _frame()
		if not ok:
			last_error = fail_text
		return ok

	func set_deck(deck_id: String) -> bool:
		calls.append(["set_deck", deck_id])
		await _frame()
		if ok:
			var d := table.raw.duplicate(true)
			d["config"]["seatDecks"][ME] = deck_id
			set_table(d)
		return ok

	func add_bot() -> bool:
		calls.append(["add_bot"])
		await _frame()
		return ok

	func remove_bot(seat: int) -> bool:
		calls.append(["remove_bot", seat])
		await _frame()
		return ok

	func remove_player(user_id: String) -> bool:
		calls.append(["remove_player", user_id])
		await _frame()
		return ok

	func refresh() -> bool:
		calls.append(["refresh"])
		return true

	func launch() -> String:
		calls.append(["launch"])
		last_error = ""
		last_issues = []
		issues_title = ""
		await _frame()
		if launch_reply != "":
			match_started.emit(launch_reply)
			return launch_reply
		last_error = "Failed to begin match: Deck is not legal (Lys Alana Huntmaster not legal)"
		last_issues = launch_issues
		issues_title = "Your deck illegal:"
		return ""

	func leave() -> void:
		calls.append(["leave"])
		await _frame()
		is_closed = true
		closed.emit("")

	func send_chat(text: String, _reply_to_id: String = "") -> bool:
		calls.append(["chat", text])
		if not chat_ok:
			return false
		chat_log.append({"message_id": "", "client_message_id": "c%d" % calls.size(), "user_id": ME,
			"username": "player_a", "message": text, "ts": 0, "sender_role": "player",
			"reply_to": {}, "mine": true, "pending": true})
		chat_changed.emit()
		return true


## Decks con `fetch` (deck completo dopo un frame).
class FetchDecks extends Fakes.FakeDecks:
	var fetched: Array = []
	func fetch(id: String) -> Deck:
		fetched.append(id)
		await (Engine.get_main_loop() as SceneTree).process_frame
		for d in decks:
			if d.id == id:
				return d
		return null


## `DeckLegality` finto: registra i controlli, il test manda il verdetto.
class FakeLegality extends Node:
	signal verdict(result: Dictionary)
	var checks: Array = []
	func check(deck: Deck, format_id: String = "") -> void:
		checks.append([deck.id, format_id])


class LobbyShell extends Fakes.FakeShell:
	var screens: Array = []
	var decks_opened: Array = []
	var current: Node = null
	func show_screen(id: String) -> void:
		screens.append(id)
	var deck_returns: Array = []
	func open_deck(id: String, back: Dictionary = {}) -> void:
		decks_opened.append(id)
		deck_returns.append(back)
	func current_screen() -> Node:
		return current
	var drafts_opened := 0
	var builds: Array = []
	func open_draft() -> void:
		drafts_opened += 1
	func open_build(ref: Dictionary) -> void:
		builds.append(ref)


## Come l'autoload `Draft`: registra gli avvii.
class FakeDraft extends Node:
	var begun: Array = []
	var sealed: Array = []
	func begin(lid: String, _first: Dictionary = {}) -> void:
		begun.append(lid)
	func begin_sealed(lid: String) -> void:
		sealed.append(lid)


var session: Fakes.FakeSession
var shell: LobbyShell
var decks: Fakes.FakeDecks
var settings: Fakes.FakeSettings
var svc: FakeService
var screen: TableLobbyScreen
var copied: Array = []
var now := [1798555300.0]


func before_each() -> void:
	copied = []
	now = [1798555300.0]
	session = Fakes.FakeSession.new()
	add_child_autofree(session)
	shell = LobbyShell.new()
	add_child_autofree(shell)
	decks = Fakes.FakeDecks.new()
	add_child_autofree(decks)
	for d in [
		{"id": MY_DECK, "name": "Elves", "format": "constructed", "formatId": "Pauper", "cardCount": 60},
		{"id": "d-burn", "name": "Mono-Red Burn", "format": "constructed", "formatId": "casual", "cardCount": 60},
		{"id": "d-cmd", "name": "Slimefoot", "format": "commander", "formatId": "Commander", "cardCount": 100},
		{"id": "d-modern", "name": "Murktide", "format": "constructed", "formatId": "Modern", "cardCount": 60},
	]:
		decks.decks.append(Deck.from_dict(d))
	settings = Fakes.FakeSettings.new()
	add_child_autofree(settings)


func _detail(changes: Dictionary = {}) -> Dictionary:
	var d: Dictionary = Fakes.fixture("lobby_detail.json")
	d["config"]["formatId"] = "Pauper"
	d["config"]["gamesPerMatch"] = 3
	for k in changes:
		if k == "config":
			for c in changes["config"]:
				d["config"][c] = changes["config"][c]
		else:
			d[k] = changes[k]
	return d


func _vs_bot(changes: Dictionary = {}) -> Dictionary:
	var d: Dictionary = Fakes.fixture("lobby_create_vsbot.json")
	for c in changes:
		d["config"][c] = changes[c]
	return d


func _make(table: Dictionary, me: String = ME, size := Vector2(1280, 720)) -> TableLobbyScreen:
	session.user = {"id": me, "username": "player_a" if me == ME else "player_b"}
	svc = FakeService.new()
	svc.session = session
	if not table.is_empty():
		svc.table = TableInfo.from_dict(table)
		svc._load_chat(table)
	var s := TableLobbyScreen.new()
	s.session = session
	s.decks = decks
	s.settings = settings
	s.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(s.catalog)
	s.shell = shell
	s.clock = func() -> float: return now[0]
	s.clipboard_set = func(t: String) -> void: copied.append(t)
	s.bind(svc)
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	host.add_child(s)
	shell.current = s
	screen = s
	return s


func _row(kind: String, i: int = 0) -> TableSeatRow:
	var rows := screen.seat_rows().filter(func(r: TableSeatRow) -> bool: return r.kind == kind)
	return rows[i] if i < rows.size() else null


func _updates() -> Array:
	return svc.calls.filter(func(c: Array) -> bool: return c[0] == "update").map(func(c: Array) -> Dictionary: return c[1])


# --- opzioni ------------------------------------------------------------------------------------

func test_host_options_editable() -> void:
	_make(_detail())
	await wait_process_frames(2)
	var o := screen.options()
	assert_true(o.is_editable())
	assert_eq(o.row_keys(), ["stakes", "game", "format", "match", "players", "clock", "spectators", "rewind"])
	assert_true(o.control("game") is OptionButton)
	assert_true(o.control("format") is OptionButton)
	assert_eq((o.control("format") as OptionButton).get_item_text((o.control("format") as OptionButton).selected), "Pauper")
	assert_eq(o.value_text("stakes"), "Casual", "Stakes resta in sola lettura")
	assert_true(o.seg_button("match", 1).button_pressed, "Bo3")
	assert_true(screen.rename_button().visible)
	assert_false(screen.visibility_button("public").disabled)
	assert_true(screen.close_button().visible, "l'host chiude il tavolo")
	assert_false(screen.leave_button().visible, "come il sito: l'host ha Close table")
	assert_eq(screen.title_text(), "Recon table 2")
	assert_string_contains(screen.sub_text(), "Constructed · Pauper · Best of 3")
	assert_true(screen.invite_box().visible)


func test_non_host_options_read_only() -> void:
	_make(_detail(), GUEST)
	await wait_process_frames(2)
	var o := screen.options()
	assert_false(o.is_editable())
	for k in o.row_keys():
		assert_true(o.control(k) is Label, k + " in sola lettura")
	assert_eq(o.value_text("game"), "Constructed")
	assert_eq(o.value_text("format"), "Pauper")
	assert_eq(o.value_text("match"), "Best of 3")
	assert_eq(o.value_text("clock"), "No clock")
	assert_eq(o.value_text("spectators"), "On")
	assert_eq(o.value_text("rewind"), "Off")
	assert_false(screen.rename_button().visible)
	assert_eq(screen.set_by_text(), "Set by player_a", "testo del sito per chi non è host")
	assert_true(screen.visibility_button("private").disabled)
	assert_false(screen.add_bot_button().visible)
	assert_false(screen.close_button().visible)
	assert_true(screen.leave_button().visible)
	assert_eq(_row("player", 1).info()["actions"], [], "niente \"Remove from table\" per chi non è host")


func test_option_change_sends_update() -> void:
	_make(_detail())
	await wait_process_frames(2)
	var o := screen.options()
	o.seg_button("match", 0).pressed.emit()
	await wait_process_frames(2)
	o.seg_button("spectators", 0).pressed.emit()
	await wait_process_frames(2)
	o.seg_button("rewind", 1).pressed.emit()
	await wait_process_frames(2)
	(o.control("players") as OptionButton).item_selected.emit(2)
	await wait_process_frames(2)
	o.clock_spin().value = 24
	o.clock_spin().value = 25 # due clic sulle frecce: una sola scrittura, l'ultima
	o.flush_clock()
	await wait_process_frames(2)
	var fmt := o.control("format") as OptionButton
	fmt.item_selected.emit(TableOptions.CONSTRUCTED_FORMATS.find("Modern"))
	await wait_process_frames(2)
	screen.visibility_button("public").pressed.emit()
	await wait_process_frames(2)
	screen.start_rename()
	screen.name_edit().text = "  Friday night  "
	screen.submit_rename()
	await wait_process_frames(2)
	assert_eq(_updates(), [{"gamesPerMatch": 1}, {"allowSpectators": false},
		{"rollbackEnabled": true}, {"podSize": 4}, {"timeBankSeconds": 1500},
		{"formatId": "Modern"}, {"visibility": "public"}, {"name": "Friday night"}])
	assert_eq(shell.toasts[0], ["Format: Modern.", "Undo"], "come il sito, con Undo")
	# Cambio di gioco con deck scelti: conferma del sito, poi il PATCH di `yt`.
	(o.control("game") as OptionButton).item_selected.emit(TableOptions.GAMES.find("commander"))
	await wait_process_frames(2)
	assert_eq(_updates().size(), 8, "niente prima della conferma")
	assert_eq(screen.confirm_dialog().title, "Change the game to Commander?")
	screen.confirm_dialog().confirmed.emit()
	await wait_process_frames(3)
	assert_eq(_updates()[-1], {"format": "commander", "podSize": 2, "formatId": "Commander",
		"botSeats": []})
	assert_eq(shell.toasts[-1][0], "Now Commander. Deck choices were cleared.")
	# Errore del server: resta nella lobby con il messaggio.
	svc.ok = false
	screen.visibility_button("friends").pressed.emit()
	await wait_process_frames(3)
	assert_eq(screen.error_text(), "Failed to update visibility: nope")


# --- posti e deck -------------------------------------------------------------------------------

func test_deck_picker_filters_incompatible() -> void:
	var d := _detail()
	d["config"]["seatDecks"] = {}
	_make(d)
	await wait_process_frames(2)
	var mine := _row("player", 0)
	assert_true(mine.info()["mine"])
	assert_eq(mine.info()["deck"]["title"], "Choose your deck")
	assert_eq(mine.state_text(), "Not ready")
	assert_eq(_row("player", 1).state_text(), "Choosing a deck")
	assert_eq(screen.begin_button().text, "Choose your deck", "azione del sito senza deck")
	mine.button("deck").pressed.emit()
	assert_eq(screen.deck_picker().deck_ids(), [MY_DECK, "d-burn"],
		"solo i deck adatti a Constructed Pauper (Formats.deck_fits_table)")
	screen.deck_picker().pick(MY_DECK)
	await wait_process_frames(3)
	assert_eq(svc.calls[-1], ["set_deck", MY_DECK])
	mine = _row("player", 0)
	assert_eq(mine.info()["deck"]["title"], "Elves", "nome del deck dai Decks")
	assert_eq(mine.info()["deck"]["sub"], "60 cards")
	assert_eq(screen.begin_button().text, "Begin with Elves", "come il sito con il deck scelto")
	# Nessun deck adatto: i testi del selettore del sito.
	_make(_detail({"config": {"formatId": "Vintage", "seatDecks": {}}}))
	await wait_process_frames(2)
	decks.decks = decks.decks.filter(func(dk: Deck) -> bool: return dk.format == "commander")
	_row("player", 0).button("deck").pressed.emit()
	assert_eq(screen.deck_picker().deck_ids(), [])
	assert_eq(screen.deck_picker().get("_empty").text, "No Vintage decks.")
	decks.decks.clear()
	screen.open_picker("yours")
	assert_eq(screen.deck_picker().get("_empty").text, "No decks yet.")


func test_copy_invite_link() -> void:
	_make(_detail())
	await wait_process_frames(2)
	screen.copy_button().pressed.emit()
	assert_eq(copied, ["https://endstep.cc/join/INVITE01"])
	assert_eq(screen.copy_button().text, "Link copied")
	now[0] += 2.5
	screen.tick()
	assert_eq(screen.copy_button().text, "Copy invite link", "dopo 2 s torna il testo")
	# Contro il bot non c'è invito.
	_make(_vs_bot())
	await wait_process_frames(2)
	assert_false(screen.invite_box().visible)


func test_add_and_remove_bot() -> void:
	# Tavolo 1 contro 1 con un posto libero: "Add a bot" (vsBot, come il sito).
	var d := _vs_bot({"vsBot": false, "aiOpponent": false})
	_make(d)
	await wait_process_frames(2)
	assert_true(screen.add_bot_button().visible)
	assert_eq(_row("open").info()["name"], "Open seat")
	screen.add_bot_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(svc.calls[-1], ["add_bot"])
	# Tavolo contro il bot: il bot non è un posto, ha la sua riga con "Remove the bot".
	_make(_vs_bot({"aiProfile": "Reckless"}))
	await wait_process_frames(2)
	assert_false(screen.add_bot_button().visible)
	var bot := _row("vsbot")
	assert_eq(bot.info()["name"], "Forge AI")
	assert_eq(bot.state_text(), "Ready")
	assert_eq(screen.title_text(), "Practice")
	assert_eq(screen.chat().lines(), [])
	assert_true(screen.chat().get("_hello").visible, "\"Say hello\" sotto \"No table talk yet.\" (sito)")
	assert_eq(_row("open"), null, "contro il bot nessun posto libero")
	bot.button("remove_vsbot").pressed.emit()
	await wait_process_frames(2)
	assert_eq(svc.calls[-1], ["remove_bot", -1])
	# Profilo del bot: Auto-pilot o Forge AI con profilo, come il sito.
	screen.ai_menu().id_pressed.emit(0)
	await wait_process_frames(2)
	assert_eq(svc.calls[-1], ["update", {"aiOpponent": false}])
	screen.ai_menu().id_pressed.emit(3)
	await wait_process_frames(2)
	assert_eq(svc.calls[-1], ["update", {"aiOpponent": true, "aiProfile": "Reckless"}])
	# Pod a 4 con bot nei posti: "Remove the bot" toglie quel posto.
	var pod := _detail({"config": {"podSize": 4, "botSeats": [{"id": "bot-1", "deckId": "d-burn"}]}})
	_make(pod)
	await wait_process_frames(2)
	var b := _row("bot")
	assert_eq(b.info()["name"], "Bot 1")
	assert_eq(b.info()["deck"]["title"], "Mono-Red Burn")
	assert_eq(_row("open").info()["name"], "Open seat")
	b.button("remove_bot:2").pressed.emit()
	await wait_process_frames(2)
	assert_eq(svc.calls[-1], ["remove_bot", 2])


# --- avvio --------------------------------------------------------------------------------------

func test_start_opens_game() -> void:
	# MATCH_STATUS all'host (dopo un 202): partita aperta, config non ricordata (solo con il launch).
	_make(_detail())
	await wait_process_frames(2)
	svc.match_started.emit("match-0")
	assert_eq(shell.games, ["match-0"])
	assert_eq(TableMemory.read(settings, "constructed"), {}, "come Fe: solo dal launch dell'host")
	shell.games.clear()
	_make(_detail())
	await wait_process_frames(2)
	assert_eq(screen.begin_button().text, "Begin with Elves")
	screen.begin_button().pressed.emit()
	screen.begin_button().pressed.emit() # doppio clic durante l'avvio: niente
	assert_true(screen.begin_button().disabled, "spento durante l'avvio")
	assert_eq(screen.status_text(), "", "l'avversario non è pronto: niente \"Starting…\" (ot del sito)")
	await wait_process_frames(3)
	assert_eq(svc.calls.filter(func(c: Array) -> bool: return c[0] == "launch").size(), 1)
	assert_eq(shell.games, ["match-1"])
	assert_eq(TableMemory.read(settings, "constructed"), {"formatId": "Pauper", "formatLabel": "Pauper",
		"gamesPerMatch": 3, "rollbackEnabled": false, "podSize": 2, "timeBankSeconds": 0,
		"aiOpponent": true}, "config ricordata per il tipo (Fe del sito)")
	# Contro il bot (o con gli altri pronti) durante l'avvio: "Starting…".
	_make(_vs_bot({"seatDecks": {ME: MY_DECK}}))
	await wait_process_frames(2)
	screen.begin_button().pressed.emit()
	assert_eq(screen.status_text(), "Starting…")
	await wait_process_frames(3)
	shell.games = ["match-1"]
	# Chi non è host entra nella partita con `match_started` (MATCH_STATUS o tavolo "playing").
	_make(_detail(), GUEST)
	await wait_process_frames(2)
	svc.match_started.emit("match-2")
	assert_eq(shell.games, ["match-1", "match-2"])
	# Formati fuori da freeplay/constructed/commander (draft, fase 4): niente partita, un toast.
	_make(_detail({"config": {"format": "booster"}}), GUEST)
	await wait_process_frames(2)
	svc.match_started.emit("match-3")
	assert_eq(shell.games, ["match-1", "match-2"])
	assert_eq(shell.toasts[-1][0], "The draft is starting")


func test_guest_begin_waits_for_others() -> void:
	var d := _detail()
	d["config"]["seatDecks"][GUEST] = "d-other"
	_make(d, GUEST)
	await wait_process_frames(2)
	assert_eq(screen.begin_button().text, "Begin the duel", "come il sito, ogni giocatore preme Begin")
	d["ready"] = [GUEST]
	svc.set_table(d)
	assert_false(screen.begin_button().visible)
	assert_eq(screen.status_text(), "You're in")
	assert_string_contains(screen.sub_text(), "Waiting on player_a")


func test_launch_error_shown_with_issues() -> void:
	_make(_detail())
	await wait_process_frames(2)
	svc.launch_reply = ""
	svc.launch_issues = ["Lys Alana Huntmaster not legal in Pauper (rare)",
		"Avenging Hunter 5 copies, the limit is 4"]
	screen.begin_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(shell.games, [], "nessuna partita")
	assert_eq(shell.screens, [], "si resta nel tavolo")
	assert_true(screen.issues_box().visible)
	assert_eq(screen.issues_title(), "Your deck illegal:")
	assert_eq(screen.issue_lines(), ["• Lys Alana Huntmaster not legal in Pauper (rare)",
		"• Avenging Hunter 5 copies, the limit is 4"])
	var mine := _row("player", 0)
	assert_eq(mine.info()["deck"]["sub"], "Not legal in Pauper · 2 issues")
	assert_true(mine.info()["deck"]["bad"])
	assert_eq(screen.begin_button().text, "Choose a legal deck")
	screen.fix_button().pressed.emit()
	assert_eq(shell.decks_opened, [MY_DECK])
	# L'editor torna a questo tavolo con l'elenco dei problemi aperto (`returnTo` del sito).
	assert_eq(shell.deck_returns[0], {"kind": "table", "id": screen.service.table.id, "issues": true})
	mine.button("fix").pressed.emit()
	assert_eq(shell.decks_opened, [MY_DECK, MY_DECK])
	# Un altro deck toglie l'elenco.
	mine.button("deck").pressed.emit()
	screen.deck_picker().pick("d-burn")
	await wait_process_frames(3)
	assert_false(screen.issues_box().visible)
	assert_eq(screen.begin_button().text, "Begin with Mono-Red Burn")


func test_table_closed_returns_to_play_with_toast() -> void:
	_make(_detail(), GUEST)
	await wait_process_frames(2)
	svc.closed.emit("The host closed the table.")
	assert_eq(shell.screens, ["play"])
	assert_eq(shell.toasts[-1][0], "The host closed the table.")
	# Con la partita del tavolo aperta non si torna a Gioca (lo fa la Shell a partita finita).
	_make(_detail(), GUEST)
	await wait_process_frames(2)
	shell.game = true
	svc.closed.emit("")
	assert_eq(shell.screens, ["play"])
	shell.game = false
	# "Leave seat": il tavolo si chiude per noi, Gioca senza toast.
	_make(_detail(), GUEST)
	await wait_process_frames(2)
	var toasts := shell.toasts.size()
	screen.leave_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(svc.calls[-1], ["leave"])
	assert_eq(shell.screens, ["play", "play"])
	assert_eq(shell.toasts.size(), toasts)


func test_close_table_asks_with_players_seated() -> void:
	_make(_detail())
	await wait_process_frames(2)
	screen.close_button().pressed.emit()
	assert_eq(svc.calls, [], "prima la conferma")
	assert_eq(screen.confirm_dialog().title, "Close this table?")
	assert_eq(screen.confirm_dialog().dialog_text, "The other players go back to the tables list.")
	screen.confirm_dialog().confirmed.emit()
	await wait_process_frames(3)
	assert_eq(svc.calls, [["leave"]])
	assert_eq(shell.screens, ["play"])


func test_open_by_id_failure_returns_to_play() -> void:
	_make({})
	screen.open_id = "missing"
	assert_true(screen.loading_visible())
	svc.open_ok = false
	screen.call("_open")
	await wait_process_frames(3)
	assert_eq(shell.screens, ["play"])
	assert_eq(shell.toasts[-1][0], "Lobby not found")
	# Errore senza testo: un messaggio vero, non "Lobby not found".
	_make({})
	screen.open_id = "t2"
	svc.open_ok = false
	svc.set("_open_error", "")
	screen.call("_open")
	await wait_process_frames(3)
	assert_eq(shell.toasts[-1][0], "Couldn't load the table")


func test_factory_opens_by_id_and_adopts_service() -> void:
	var svc2 := FakeService.new()
	var s := TableLobbyScreen.create("t1", svc2, shell)
	assert_eq(svc2.get_parent(), s, "la schermata adotta il servizio")
	s.free()
	var s3 := TableLobbyScreen.create("t9", null, shell)
	assert_true(s3.service is TableService)
	assert_eq(s3.open_id, "t9", "senza servizio apre il tavolo per id")
	s3.free()


func test_ready_check_countdown_and_expiry() -> void:
	var d := _detail({"readyDeadlineAt": (now[0] + 90.0) * 1000.0})
	_make(d, GUEST)
	await wait_process_frames(2)
	assert_eq(screen.countdown_text(), "Press Begin within 1:30")
	d["ready"] = [GUEST]
	svc.set_table(d)
	assert_eq(screen.countdown_text(), "Waiting for your opponent · 1:30")
	assert_false(screen.begin_button().disabled)
	now[0] += 94.0
	screen.tick()
	assert_eq(screen.countdown_text(), "Waiting for your opponent · 0:00")
	now[0] += 300.0
	screen.tick()
	assert_eq(svc.calls, [], "nessuna rilettura: il server chiude il tavolo con LOBBY_CLOSED")
	# Chi non ha premuto: a 0:00 Begin si spegne.
	d["ready"] = []
	svc.set_table(d)
	assert_true(screen.begin_button().visible)
	assert_true(screen.begin_button().disabled, "ready check scaduto")
	# Ready check scaduto: il tavolo si chiude con il testo del server.
	svc.closed.emit("Your opponent missed the ready check.")
	assert_eq(shell.screens, ["play"])
	assert_eq(shell.toasts[-1][0], "Your opponent missed the ready check.")


func test_before_leave_is_idempotent() -> void:
	_make(_detail())
	await wait_process_frames(2)
	screen.before_leave()
	screen.before_leave()
	assert_eq(svc.calls, [], "uscire dalla schermata non lascia né chiude il tavolo")
	assert_false(svc.is_closed)


# --- chat ---------------------------------------------------------------------------------------

func test_table_chat_send_once_and_receive() -> void:
	_make(_detail())
	await wait_process_frames(2)
	var chat := screen.chat()
	assert_eq(chat.lines().size(), 3, "registro del tavolo")
	assert_eq(chat.lines()[0], "You: hello table")
	assert_eq(chat.lines()[1], "player_b: hi")
	chat.input().text = "  glhf  "
	chat.input().text_submitted.emit(chat.input().text)
	chat.input().text_submitted.emit(chat.input().text) # campo vuoto: niente
	assert_eq(svc.calls, [["chat", "glhf"]], "una sola volta")
	assert_eq(chat.input().text, "")
	assert_eq(chat.lines()[-1], "You: glhf", "in attesa dell'eco si mostra come gli altri")
	# Eco del server.
	var e: Dictionary = svc.chat_log[-1].duplicate()
	e["pending"] = false
	e["message_id"] = "m-9"
	svc.chat_log[-1] = e
	svc.chat_changed.emit()
	assert_eq(chat.lines()[-1], "You: glhf")
	# Messaggio di un altro giocatore, testo come arriva.
	svc.chat_log.append({"message_id": "m-10", "client_message_id": "", "user_id": GUEST,
		"username": "player_b", "message": "[b]gg[/b]", "ts": 0, "mine": false, "pending": false})
	svc.chat_changed.emit()
	assert_eq(chat.lines()[-1], "player_b: [b]gg[/b]")
	# Rifiutato dal server: il servizio lo toglie, sparisce in silenzio (xe del sito), mai reinviato.
	chat.input().text = "spam"
	chat.send()
	svc.chat_log.remove_at(svc.chat_log.size() - 1)
	svc.chat_changed.emit()
	svc.chat_refused.emit("muted")
	assert_eq(chat.lines()[-1], "player_b: [b]gg[/b]")
	assert_eq(svc.calls.filter(func(c: Array) -> bool: return c[0] == "chat").size(), 2)
	# Socket assente: il testo del sito.
	svc.chat_ok = false
	chat.input().text = "hello?"
	chat.send()
	assert_eq(chat.status_text(), "Chat is offline.")
	assert_eq(chat.input().text, "hello?", "il testo resta per riprovare")


# --- memoria della config -----------------------------------------------------------------------

func test_table_memory_keys_and_values() -> void:
	assert_eq(TableMemory.key_of({"format": "constructed", "formatId": "Pauper"}), "constructed")
	assert_eq(TableMemory.key_of({"format": "commander", "formatId": "duel-commander"}), "duelCommander")
	assert_eq(TableMemory.key_of({"format": "constructed", "formatId": "forgetful-fish"}), "fish")
	assert_eq(TableMemory.key_of({"format": "constructed", "formatId": "casual", "vsBot": true}), "vsBot")
	assert_eq(TableMemory.key_of({"format": "booster"}), "draft")
	var m := TableMemory.from_config({"format": "constructed", "formatId": "casual",
		"gamesPerMatch": 3.0, "visibility": "public", "allowSpectators": false, "botSeats": [],
		"aiProfile": null})
	assert_eq(m, {"formatId": "casual", "formatLabel": "Casual", "gamesPerMatch": 3},
		"senza visibilità, spettatori né campi nulli (SC del sito)")
	assert_eq(TableMemory.clean({"podSize": 5, "freeMulligans": 11, "gamesPerMatch": 1,
		"aiProfile": "Cautious", "junk": 1}), {"gamesPerMatch": 1, "aiProfile": "Cautious"})


func test_text_never_below_11px_at_1280() -> void:
	var d := _detail()
	_make(d, ME, Vector2(1280, 664))
	svc.launch_reply = ""
	svc.launch_issues = ["Lys Alana Huntmaster not legal in Pauper (rare)"]
	screen.begin_button().pressed.emit()
	await wait_process_frames(4)
	for c in screen.find_children("*", "Control", true, false):
		var ctl := c as Control
		if not ctl.is_visible_in_tree():
			continue
		if ctl is Label or ctl is Button or ctl is LineEdit or ctl is OptionButton:
			assert_gte(ctl.get_theme_font_size("font_size"), 11, str(ctl.get_path()))
		elif ctl is RichTextLabel:
			assert_gte(ctl.get_theme_font_size("normal_font_size"), 11, str(ctl.get_path()))


# --- legalità e tavoli della coda (fix round 1) -------------------------------------------------

func _legal_screen(table: Dictionary) -> FakeLegality:
	var fd := FetchDecks.new()
	fd.decks = decks.decks
	add_child_autofree(fd)
	decks = fd
	var leg := FakeLegality.new()
	add_child_autofree(leg)
	_make(table)
	screen.legality = leg
	screen.call("_render")
	return leg


## Come `nn` del sito: il deck scelto si controlla per il formato del tavolo prima di Begin.
func test_deck_legality_before_begin() -> void:
	var leg := _legal_screen(_detail())
	await wait_process_frames(3)
	assert_eq((decks as FetchDecks).fetched, [MY_DECK], "deck completo da Decks")
	assert_eq(leg.checks, [[MY_DECK, "Pauper"]], "verdetto per il formato del tavolo")
	assert_eq(screen.begin_button().text, "Begin with Elves", "senza verdetto non si blocca")
	leg.verdict.emit({"format": "Pauper", "legal": false, "issues": [
		{"cardName": "Lys Alana Huntmaster", "code": "rarity", "message": "not legal"},
		{"cardName": "Avenging Hunter", "code": "copies", "message": "5 copies"}], "error": ""})
	var mine := _row("player", 0)
	assert_eq(mine.info()["deck"]["sub"], "Not legal in Pauper · 2 issues")
	assert_true(mine.info()["deck"]["fix"])
	assert_eq(screen.begin_button().text, "Choose a legal deck")
	screen.begin_button().pressed.emit()
	assert_eq(svc.calls.filter(func(c: Array) -> bool: return c[0] == "launch"), [], "niente launch")
	# Il verdetto di un altro formato non conta; uno legale sblocca Begin.
	leg.verdict.emit({"format": "Modern", "legal": true, "issues": [], "error": ""})
	assert_eq(screen.begin_button().text, "Choose a legal deck")
	leg.verdict.emit({"format": "Pauper", "legal": true, "issues": [], "error": ""})
	assert_eq(screen.begin_button().text, "Begin with Elves")
	assert_false(_row("player", 0).info()["deck"].get("bad", false))
	# Nuovi render dello stesso deck: nessun controllo in più.
	screen.call("_render")
	await wait_process_frames(2)
	assert_eq(leg.checks.size(), 1)


func test_no_legality_check_for_casual_momir_fish() -> void:
	assert_false(TableLobbyScreen.checks_legality("constructed", "casual"))
	assert_false(TableLobbyScreen.checks_legality("constructed", "momir-basic"))
	assert_false(TableLobbyScreen.checks_legality("constructed", "forgetful-fish"))
	assert_false(TableLobbyScreen.checks_legality("draft", "Pauper"))
	assert_true(TableLobbyScreen.checks_legality("commander", "Commander"))
	var leg := _legal_screen(_detail({"config": {"formatId": "casual"}}))
	await wait_process_frames(3)
	assert_eq(leg.checks, [], "casual: nessun controllo, come en() del sito")


## Tavolo abbinato dalla coda (`blindPairing`): niente visibilità né invito, l'host non cambia nulla.
func test_blind_pairing_hides_visibility_and_invite() -> void:
	var d := _detail({"blindPairing": true, "config": {"ranked": true}})
	d["seats"][1]["identityHidden"] = true
	d["config"]["podSize"] = 2
	_make(d)
	await wait_process_frames(2)
	assert_false(screen.visibility_button("public").is_visible_in_tree())
	assert_false(screen.invite_box().visible)
	assert_false(screen.options().is_editable())
	assert_false(screen.rename_button().visible)
	assert_false(screen.add_bot_button().visible)
	assert_eq(_row("player", 1).info()["actions"], [], "niente Remove from table")
	assert_eq(screen.set_by_text(), "Set by the Pauper ladder")
	screen.copy_invite()
	assert_eq(copied, [], "nessun link d'invito")
	# Tavolo non classificato ma abbinato alla cieca, con un posto libero: niente invito nella riga.
	var open := _vs_bot({"vsBot": false, "aiOpponent": false})
	open["blindPairing"] = true
	_make(open)
	await wait_process_frames(2)
	assert_eq(_row("open").info()["actions"], [])
	assert_false(screen.options().is_editable())
	# Ospite di un tavolo con l'host nascosto: "Set by the host".
	var g := _detail()
	g["seats"][0]["identityHidden"] = true
	_make(g, GUEST)
	await wait_process_frames(2)
	assert_eq(screen.set_by_text(), "Set by the host")



# --- Limited (fase 4) ---

class LimitedService extends FakeService:
	var started: Array = []
	var start_ok := true
	func start_draft() -> bool:
		started.append("draft")
		await _frame()
		if not start_ok:
			last_error = "Host must select a cube before starting the draft"
			return false
		draft_started.emit(table.id, "D1")
		return true
	func start_sealed() -> bool:
		started.append("sealed")
		await _frame()
		sealed_started.emit(table.id)
		return true


func _limited(fmt: String, extra: Dictionary = {}) -> Dictionary:
	var d := _detail()
	d["config"] = {"format": fmt, "formatId": "casual", "podSize": 8, "packSource": "set",
		"packSets": ["TRK", "TRK", "TRK"], "allowSpectators": true}
	for k in extra:
		d["config"][k] = extra[k]
	return d


func _make_limited(table: Dictionary, me: String = ME) -> TableLobbyScreen:
	session.user = {"id": me, "username": "player_a" if me == ME else "player_b"}
	svc = LimitedService.new()
	svc.session = session
	svc.table = TableInfo.from_dict(table)
	var s := TableLobbyScreen.new()
	s.session = session
	s.decks = decks
	s.settings = settings
	s.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(s.catalog)
	s.shell = shell
	s.draft = FakeDraft.new()
	add_child_autofree(s.draft)
	s.clock = func() -> float: return now[0]
	s.bind(svc)
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	host.add_child(s)
	shell.current = s
	screen = s
	return s


func test_begin_draft_host() -> void:
	var s := _make_limited(_limited("booster"))
	await wait_process_frames(2)
	assert_eq(s.action()["kind"], "begin")
	assert_eq(s.begin_button().text, tr("Begin the draft"))
	s.begin_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq((svc as LimitedService).started, ["draft"])
	assert_eq(s.draft.begun, [svc.table.id])
	assert_eq(shell.drafts_opened, 1)


func test_begin_sealed_host() -> void:
	var s := _make_limited(_limited("sealed"))
	await wait_process_frames(2)
	assert_eq(s.begin_button().text, tr("Begin sealed"))
	s.begin_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(s.draft.sealed, [svc.table.id])
	assert_eq(shell.builds, [{"source": "sealed", "id": svc.table.id}])


func test_avvio_fallito() -> void:
	var s := _make_limited(_limited("booster"))
	(svc as LimitedService).start_ok = false
	await wait_process_frames(2)
	s.begin_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(shell.drafts_opened, 0)
	assert_has(shell.toasts, ["Host must select a cube before starting the draft", ""])


func test_non_host() -> void:
	var s := _make_limited(_limited("booster"), GUEST)
	await wait_process_frames(2)
	assert_eq(s.action()["kind"], "status")
	assert_eq(s.status_text(), tr("Only the host begins"))
	assert_false(s.begin_button().visible)


func test_variante_bloccata() -> void:
	var s := _make_limited(_limited("winston", {"podSize": 2}))
	await wait_process_frames(2)
	assert_eq(s.status_text(), tr("This draft variant isn't available in the desktop client yet."))
	assert_false(s.begin_button().visible)


func test_torneo_bloccato() -> void:
	var s := _make_limited(_limited("booster", {"draftTournament": true}))
	await wait_process_frames(2)
	assert_eq(s.status_text(), tr("Tournament setup is now limited. Turn this off to use casual games."))
	assert_false(s.begin_button().visible)


func test_draft_avviato_da_altri() -> void:
	var s := _make_limited(_limited("booster"), GUEST)
	await wait_process_frames(2)
	svc.draft_started.emit(svc.table.id, "")
	assert_eq(s.draft.begun, [svc.table.id])
	assert_eq(shell.drafts_opened, 1)



class KindScreen extends Control:
	var kinds: Array = []
	func set_kind(k: String) -> void:
		kinds.append(k)


func test_cubes_requested_apre_la_scheda() -> void:
	var s := _make_limited(_limited("booster"))
	await wait_process_frames(2)
	var ks := KindScreen.new()
	add_child_autofree(ks)
	shell.current = ks
	s.options().cubes_requested.emit()
	assert_has(shell.screens, "decks")
	assert_eq(ks.kinds, ["cube"])
