extends GutTest
## Editor dei deck (Task 17): pile con − e +, trascinamento tra main e sideboard, intestazione,
## salvataggio con ritardo come il sito (U6), "Not saved" con "Try again", flush all'uscita.
## `Decks` e `CardCatalog` finti, nessuna rete. Lista Elves del mockup b7c2.

const FIX := "res://tests/fixtures/decks/elves_mockup.json"
const DeckFakes := preload("res://tests/helpers/deck_fakes.gd")


class FakeDecks extends Node:
	signal list_changed()
	signal deck_saved(id: String)
	signal save_failed(id: String, message: String)
	signal deck_deleted(id: String)
	signal put_saved(id: String)
	var fix: Dictionary = {}
	var decks: Array[Deck] = []
	var saves: Array[Deck] = []
	var fetches := 0
	var saving := false
	var failed := ""
	var retries := 0
	var renames: Array = []
	var last_error := ""
	func has_failed(_id: String) -> bool:
		return failed != ""
	func failed_message(_id: String) -> String:
		return failed
	func retry_save(_id: String) -> void:
		retries += 1
		saving = true
	func rename(id: String, n: String) -> bool:
		renames.append([id, n])
		return true
	func undo_delete(_id: String) -> bool:
		return false
	func fetch(id: String) -> Deck:
		fetches += 1
		await get_tree().process_frame
		if id != "d1":
			last_error = "Couldn't open the deck"
			return null
		return Deck.from_dict(fix["deck"])
	func save(deck: Deck) -> void:
		saves.append(deck)
		saving = true
	func is_saving(_id: String) -> bool:
		return saving
	func is_dirty(_id: String) -> bool:
		return saving
	func finish(ok: bool) -> void:
		saving = false
		if ok:
			failed = ""
			deck_saved.emit("d1")
		else:
			failed = "Couldn't save the deck: 500"
			save_failed.emit("d1", failed)


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	signal info_ready(card_name: String)
	var data: Dictionary = {}
	func info(n: String) -> Dictionary:
		return data.get(n, {})
	func request(_names: Array) -> void:
		pass
	func texture(_n: String, _size: String = "normal") -> Texture2D:
		return null
	func placeholder() -> Texture2D:
		return null


class FakePlay extends Control:
	var preselected: Array = []
	func preselect_deck(id: String) -> void:
		preselected.append(id)


class FakeShell extends Node:
	var shown: Array = []
	var toasts: Array = []
	var actions: Array = [] # [testo, etichetta, Callable]
	var play := FakePlay.new()
	var screen: Control = null
	var game := false
	var current_deck_id := ""
	var opened: Array = []
	func show_screen(id: String) -> void:
		shown.append(id)
	func current_screen() -> Control:
		return play if shown.size() > 0 and shown[-1] == "play" else screen
	func game_open() -> bool:
		return game
	func open_deck(id: String) -> void:
		opened.append(id)
	func show_toast(text: String, a: String = "", c: Callable = Callable(), _s: float = 5.0) -> Variant:
		toasts.append(text)
		actions.append([text, a, c])
		return null


var decks: FakeDecks
var catalog: FakeCatalog
var shell: FakeShell


func before_each() -> void:
	var fix: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX))
	decks = FakeDecks.new()
	decks.fix = fix
	add_child_autofree(decks)
	catalog = FakeCatalog.new()
	catalog.data = fix["info"]
	add_child_autofree(catalog)
	shell = FakeShell.new()
	add_child_autofree(shell)
	autofree(shell.play)


func _editor() -> DeckEditor:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.search = DeckFakes.FakeSearch.new()
	e.legality = DeckFakes.FakeLegality.new()
	e.shell = shell
	e.save_delay = 0.05
	add_child_autofree(e)
	await e.open("d1")
	await wait_process_frames(2)
	shell.screen = e
	shell.current_deck_id = "d1"
	return e


func _plus(e: DeckEditor, card: String) -> void:
	var col := e.piles().column_with(card)
	col.hover_card(card)
	col.plus_button().pressed.emit()


func test_plus_minus_buttons() -> void:
	var e: DeckEditor = await _editor()
	var col := e.piles().column_with("Llanowar Elves")
	assert_not_null(col)
	assert_false(col.plus_button().visible, "− e + solo al passaggio del mouse")
	col.hover_card("Llanowar Elves")
	assert_true(col.plus_button().visible)
	assert_true(col.minus_button().visible)
	assert_eq(col.plus_button().tooltip_text, tr("One more"))
	assert_eq(col.minus_button().tooltip_text, tr("One fewer"))
	col.plus_button().pressed.emit()
	assert_eq(e.draft().copies("Llanowar Elves", "main"), 4)
	assert_eq(e.count_text(), tr("%d cards + %d sideboard") % [61, 15])
	assert_true(col.plus_button().visible, "dopo + la carta resta sotto il mouse")
	for i in 4:
		col.minus_button().pressed.emit()
	assert_eq(e.draft().copies("Llanowar Elves", "main"), 0)
	assert_null(e.piles().column_with("Llanowar Elves"), "a zero copie esce dalle pile")
	# Nella sideboard come nelle pile.
	var strip := e.sideboard()
	strip.hover_row("Lignify")
	strip.plus_button().pressed.emit()
	assert_eq(e.draft().copies("Lignify", "sideboard"), 2)
	assert_eq(strip.title_text(), tr("Sideboard · %d") % 16)
	await wait_process_frames(2) # le pile rifatte si liberano


func test_drag_to_sideboard_moves() -> void:
	var e: DeckEditor = await _editor()
	var col := e.piles().column_with("Quirion Ranger")
	var data: Dictionary = col.drag_data("Quirion Ranger")
	var strip := e.sideboard()
	assert_true(strip._can_drop_data(Vector2.ZERO, data))
	strip._drop_data(Vector2.ZERO, data)
	assert_eq(e.draft().copies("Quirion Ranger", "main"), 3)
	assert_eq(e.draft().copies("Quirion Ranger", "sideboard"), 1)
	# Nei raggruppamenti automatici un'altra colonna del main non cambia nulla.
	var lands := e.piles().column_with("Forest")
	var d2: Dictionary = e.piles().column_with("Elvish Mystic").drag_data("Elvish Mystic")
	assert_true(lands._can_drop_data(Vector2.ZERO, d2), "si può lasciare, ma resta com'è")
	lands._drop_data(Vector2.ZERO, d2)
	assert_eq(e.draft().copies("Elvish Mystic", "main"), 2)
	assert_eq(e.draft().count("main"), 59)
	# Dalla sideboard alle pile: torna nel main.
	var back: Dictionary = strip.drag_data("Faerie Macabre")
	assert_false(strip._can_drop_data(Vector2.ZERO, back), "sulla sideboard stessa no")
	lands._drop_data(Vector2.ZERO, back)
	assert_eq(e.draft().copies("Faerie Macabre", "main"), 1)
	assert_eq(e.draft().copies("Faerie Macabre", "sideboard"), 3)
	assert_eq(e.count_text(), tr("%d cards + %d sideboard") % [60, 15])
	await wait_process_frames(2)


func test_header_count_text() -> void:
	var e: DeckEditor = await _editor()
	assert_eq(e.count_text(), tr("%d cards + %d sideboard") % [60, 15])
	assert_eq(e.name_field().text, "Elves")
	assert_eq(e.format_text(), "Pauper")
	assert_eq(e.play_button().text, tr("Play with this deck").to_upper())
	# Il deck della lista Elves: curva e conteggi della colonna di destra.
	assert_eq(e.stats().curve_values(), {"0": 0, "1": 16, "2": 16, "3": 8, "4": 0, "5+": 10})
	assert_eq(e.stats().type_values(), {"Creatures": 40, "Spells": 10, "Lands": 10})
	# Nome: si cambia dal campo e si salva come il resto.
	e.name_field().text = "Elves v2"
	e.name_field().text_submitted.emit("Elves v2")
	assert_eq(e.draft().to_deck().name, "Elves v2")
	# "Play with this deck": Gioca con il deck preselezionato, dopo il salvataggio.
	e.play_button().pressed.emit()
	assert_eq(decks.saves.size(), 1, "prima si salva")
	assert_eq(shell.shown, ["play"])
	assert_eq(shell.play.preselected, ["d1"])


func test_save_status_and_retry() -> void:
	var e: DeckEditor = await _editor()
	assert_eq(e.status_text(), tr("Saved"))
	assert_false(e.try_again_button().visible)
	var col := e.piles().column_with("Forest")
	col.hover_card("Forest")
	col.plus_button().pressed.emit()
	col.plus_button().pressed.emit()
	assert_eq(e.status_text(), tr("Saving…"), "subito, durante il ritardo")
	assert_eq(decks.saves.size(), 0, "il PUT aspetta 500 ms senza modifiche")
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1, "un solo salvataggio per le due modifiche")
	assert_eq(decks.saves[0].count("main"), 62)
	assert_eq(e.status_text(), tr("Saving…"))
	decks.finish(true)
	assert_eq(e.status_text(), tr("Saved"))
	# Errore: "Not saved" con "Try again", la vista torna all'ultima versione del server.
	col = e.piles().column_with("Forest")
	col.hover_card("Forest")
	col.plus_button().pressed.emit()
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 2)
	decks.finish(false)
	assert_eq(e.status_text(), tr("Not saved"))
	assert_true(e.try_again_button().visible)
	assert_eq(e.try_again_button().text, tr("Try again"))
	assert_eq(e.status_tooltip(), "Couldn't save the deck: 500")
	assert_eq(e.draft().count("main"), 62, "la versione del server")
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 2, "nessun nuovo invio da solo")
	e.try_again_button().pressed.emit()
	assert_eq(decks.saves.size(), 3, "Try again rimanda la modifica")
	assert_eq(decks.saves[2].count("main"), 63)
	assert_eq(e.draft().count("main"), 63)
	assert_eq(e.status_text(), tr("Saving…"))
	decks.finish(true)
	assert_eq(e.status_text(), tr("Saved"))


func test_before_leave_saves_dirty() -> void:
	var e: DeckEditor = await _editor()
	e.before_leave()
	assert_eq(decks.saves.size(), 0, "niente da salvare")
	e.sideboard()._drop_data(Vector2.ZERO, e.piles().column_with("Forest").drag_data("Forest"))
	e.before_leave()
	assert_eq(decks.saves.size(), 1, "flush subito, senza aspettare il ritardo")
	assert_eq(decks.saves[0].count("sideboard"), 16)
	e.before_leave()
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1, "idempotente: la Shell può chiamarla due volte")
	# Il deck eliminato altrove: l'editor torna a Decks, senza salvare.
	e.piles().column_with("Forest").hover_card("Forest")
	e.piles().column_with("Forest").plus_button().pressed.emit()
	decks.deck_deleted.emit("d1")
	assert_eq(shell.shown, ["decks"])
	e.before_leave()
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1, "un deck eliminato non si salva")


func test_open_failure_shows_message() -> void:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.search = DeckFakes.FakeSearch.new()
	e.legality = DeckFakes.FakeLegality.new()
	e.shell = shell
	add_child_autofree(e)
	await e.open("nope")
	assert_eq(e.error_text(), "Couldn't open the deck")
	e.before_leave()
	assert_eq(decks.saves.size(), 0)


## Review: dopo un PUT riuscito e uno fallito in coda, la vista torna alla versione del primo,
## non a quella aperta; la modifica dopo parte da lì (Decks vero, server finto).
func test_failure_returns_to_last_successful_put() -> void:
	var fix: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX))
	var server := FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	var client := ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	var real: Node = load("res://src/services/decks.gd").new()
	real.api = client
	add_child_autofree(real)
	var path := "/api/decks/d1"
	var ok := JSON.stringify({"id": "d1", "name": "Elves"})
	server.set_route_seq(path, [
		{"status": 200, "body": JSON.stringify(fix["deck"]), "headers": ["Content-Type: application/json"]},
		{"status": 200, "body": ok, "headers": ["Content-Type: application/json"]},
		{"status": 500, "body": "{\"error\":\"Server error\"}", "headers": ["Content-Type: application/json"]},
		{"status": 200, "body": ok, "headers": ["Content-Type: application/json"]}])
	var e := DeckEditor.new()
	e.decks = real
	e.catalog = catalog
	e.search = DeckFakes.FakeSearch.new()
	e.legality = DeckFakes.FakeLegality.new()
	e.shell = shell
	e.save_delay = 0.05
	add_child_autofree(e)
	await e.open("d1")
	server.held[path] = true
	_plus(e, "Forest") # A: 61
	await wait_until(func() -> bool: return _deck_reqs(server).size() == 2, 3.0)
	_plus(e, "Forest") # B: 62, in coda dietro A
	await wait_seconds(0.12)
	assert_eq(_deck_reqs(server).size(), 2, "B aspetta la risposta di A")
	server.release(path)
	await wait_until(func() -> bool: return e.status_text() == tr("Not saved"), 3.0)
	assert_eq(e.draft().count("main"), 61, "la vista torna ad A, che il server ha")
	var base: Dictionary = real.server_fields("d1")
	base["id"] = "d1"
	assert_eq(Deck.from_dict(base).count("main"), 61, "Decks: la versione nota del server è A")
	_plus(e, "Elvish Mystic")
	await wait_until(func() -> bool: return _deck_reqs(server).size() == 4, 3.0)
	var body: Dictionary = JSON.parse_string(_deck_reqs(server)[3]["body"])
	assert_eq(body.keys(), ["cards"], "solo le carte, rispetto ad A")
	var forest: Array = body["cards"].filter(func(c: Dictionary) -> bool: return c["name"] == "Forest")
	assert_eq(int(forest[0]["quantity"]), 11, "A non si annulla")
	await wait_until(func() -> bool: return e.status_text() == tr("Saved"), 3.0)


## Review: errore del flush partito uscendo dall'editor. Toast con "Open"; riaperto, l'editor
## dice "Not saved" e "Try again" rimanda la versione rimasta in Decks.
func test_failure_after_leaving_shows_toast_and_reopens_not_saved() -> void:
	var e: DeckEditor = await _editor()
	_plus(e, "Forest")
	e.before_leave()
	assert_eq(decks.saves.size(), 1)
	shell.screen = null
	shell.current_deck_id = ""
	remove_child(e)
	e.free()
	decks.finish(false)
	var notes := shell.get_node_or_null(DeckToasts.NODE_NAME) as DeckToasts
	assert_not_null(notes)
	var last: Array = shell.actions[-1]
	assert_eq(last[0], tr("Not saved") + "\nCouldn't save the deck: 500", "con il motivo")
	assert_eq(last[1], tr("Open"))
	(last[2] as Callable).call()
	assert_eq(shell.opened, ["d1"])
	var e2: DeckEditor = await _editor()
	assert_eq(e2.status_text(), tr("Not saved"))
	assert_true(e2.try_again_button().visible)
	assert_eq(e2.status_tooltip(), "Couldn't save the deck: 500")
	var toasts_before := shell.actions.size()
	e2.try_again_button().pressed.emit()
	assert_eq(decks.retries, 1, "rimanda la versione in Decks")
	assert_eq(e2.status_text(), tr("Saving…"))
	decks.finish(true)
	assert_eq(e2.status_text(), tr("Saved"))
	# Con l'editor davanti l'errore non fa un toast: lo stato è già lì.
	_plus(e2, "Forest")
	e2.before_leave()
	decks.finish(false)
	assert_eq(shell.actions.size(), toasts_before)
	assert_eq(e2.status_text(), tr("Not saved"))


## Fix finale (I4): "Not saved · deck" è uno per deck e si chiude quando un salvataggio di quel deck
## riesce (`deck_saved` o `put_saved`); il toast "Deleted" si chiude quando il DELETE è riuscito.
class ToastShell extends Node:
	var current_deck_id := ""
	var made: Array = []
	func show_toast(text: String, a: String = "", c: Callable = Callable(), s: float = 5.0) -> ShellToast:
		var t := ShellToast.new(text, a, c, s)
		add_child(t)
		made.append(t)
		return t
	func open_deck(_id: String) -> void:
		pass
	func game_open() -> bool:
		return false


func test_not_saved_toast_closes_after_success() -> void:
	var sh := ToastShell.new()
	add_child_autofree(sh)
	var d1 := Deck.from_dict({"id": "d1", "name": "Elves"})
	decks.decks = [d1] as Array[Deck]
	var notes := DeckToasts.of(sh, decks)
	decks.save_failed.emit("d1", "Couldn't save the deck: 500")
	assert_eq(sh.made.size(), 1)
	var t: ShellToast = sh.made[0]
	assert_eq(t.text(), tr("Not saved") + " · Elves\nCouldn't save the deck: 500")
	decks.save_failed.emit("d1", "Couldn't save the deck: 502")
	assert_true(t.is_dismissed(), "uno per deck: il vecchio si chiude")
	var t2: ShellToast = sh.made[1]
	decks.put_saved.emit("d2")
	assert_false(t2.is_dismissed(), "un altro deck non lo chiude")
	decks.deck_saved.emit("d1")
	assert_true(t2.is_dismissed())
	decks.save_failed.emit("d1", "x")
	decks.put_saved.emit("d1")
	assert_true((sh.made[2] as ShellToast).is_dismissed())
	# "Deleted X." con Undo: si chiude a DELETE riuscito (l'Undo non può più nulla).
	var del := notes.deck_deleted("d1", "Elves")
	assert_not_null(del)
	decks.deck_deleted.emit("d1")
	assert_true(del.is_dismissed())


## Review: deck eliminato con una partita sopra l'editor: la partita resta, l'editor si chiude.
func test_deleted_under_game_keeps_game() -> void:
	var e: DeckEditor = await _editor()
	shell.game = true
	decks.deck_deleted.emit("d1")
	assert_eq(shell.shown, [], "niente show_screen: chiuderebbe la partita")
	assert_true(e.is_closed())
	assert_eq(e.error_text(), tr("This deck has been deleted."))
	assert_true(e.play_button().disabled)


## Review: l'Undo di "Renamed to X." funziona anche dopo l'uscita dall'editor.
func test_rename_undo_after_leaving() -> void:
	var e: DeckEditor = await _editor()
	e.name_field().text_submitted.emit("Elves v2")
	var undo: Callable = shell.actions[-1][2]
	assert_eq(shell.actions[-1][0], tr("Renamed to %s.") % "Elves v2")
	# Con l'editor aperto torna nella bozza.
	undo.call()
	assert_eq(e.draft().deck().name, "Elves")
	e.name_field().text_submitted.emit("Elves v3")
	undo = shell.actions[-1][2]
	e.before_leave()
	remove_child(e)
	e.free()
	undo.call()
	await wait_process_frames(1)
	assert_eq(decks.renames, [["d1", "Elves"]])


## Fix finale: la chiusura passa da `Decks` (coordinatore unico): `closing` fa salvare l'editor.
func test_app_closing_flushes_editor() -> void:
	decks.add_user_signal("closing")
	var e: DeckEditor = await _editor()
	_plus(e, "Forest")
	assert_eq(decks.saves.size(), 0, "ancora nel ritardo")
	decks.emit_signal("closing")
	assert_eq(decks.saves.size(), 1, "flush subito")


## Fix finale (I1): editor aperto con una modifica e un altro deck in attesa di eliminazione.
## Alla chiusura partono PUT e DELETE, si esce una sola volta dopo entrambe le risposte, anche se
## nel frattempo la schermata cambia e arriva un secondo clic di chiusura. Decks vero.
func test_close_with_editor_and_pending_delete_quits_once() -> void:
	var fix: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX))
	var server := FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	var client := ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	var real: Node = load("res://src/services/decks.gd").new()
	real.api = client
	var quits := [0]
	real.quit = func() -> void: quits[0] += 1
	add_child_autofree(real)
	var jh := ["Content-Type: application/json"]
	server.set_route("/api/decks", 200, JSON.stringify([{"id": "d2", "name": "Other"}]), jh)
	server.set_route("/api/folders", 200, "{\"folders\":[]}", jh)
	await real.load_list()
	server.set_route_seq("/api/decks/d1", [
		{"status": 200, "body": JSON.stringify(fix["deck"]), "headers": jh},
		{"status": 200, "body": JSON.stringify({"id": "d1", "name": "Elves"}), "headers": jh}])
	server.set_route("/api/decks/d2", 204, "")
	var e := DeckEditor.new()
	e.decks = real
	e.catalog = catalog
	e.search = DeckFakes.FakeSearch.new()
	e.legality = DeckFakes.FakeLegality.new()
	e.shell = shell
	e.save_delay = 5.0
	add_child(e)
	await e.open("d1")
	await wait_process_frames(2)
	real.delete_with_undo("d2")
	_plus(e, "Forest")
	server.held["/api/decks/d1"] = true
	server.held["/api/decks/d2"] = true
	real.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_until(func() -> bool: return server.requests.filter(func(r): return r["method"] == "PUT").size() == 1 \
			and server.requests.filter(func(r): return r["method"] == "DELETE").size() == 1, 3.0)
	# La schermata cambia durante l'attesa e arriva un altro clic di chiusura.
	remove_child(e)
	e.free()
	real.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	server.release("/api/decks/d2")
	await wait_seconds(0.2)
	assert_eq(quits[0], 0, "aspetta anche il PUT")
	server.release("/api/decks/d1")
	await wait_until(func() -> bool: return quits[0] == 1, 3.0)
	await wait_seconds(0.3)
	assert_eq(quits[0], 1, "un solo quit")
	assert_eq(server.requests.filter(func(r): return r["method"] == "PUT").size(), 1)
	assert_eq(server.requests.filter(func(r): return r["method"] == "DELETE").size(), 1)


## Galleria: dopo un errore (replace) le tessere mostrano le copie della versione del server.
func test_gallery_after_replace() -> void:
	var e: DeckEditor = await _editor()
	e.piles().set_layout("gallery")
	_plus(e, "Forest")
	assert_eq(e.piles().column_with("Forest").cards[0].count, 11)
	await wait_seconds(0.12)
	decks.finish(false)
	assert_eq(e.piles().column_with("Forest").cards[0].count, 10)
	assert_eq(e.piles().column_with("Forest").cards[0], e.draft().cards("main")[0])


## L'editor liberato durante il caricamento: la risposta si scarta senza errori.
func test_freed_during_open() -> void:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.search = DeckFakes.FakeSearch.new()
	e.legality = DeckFakes.FakeLegality.new()
	e.shell = shell
	add_child(e)
	e.open("d1")
	await wait_process_frames(1)
	remove_child(e)
	e.free()
	await wait_process_frames(4)
	assert_eq(decks.fetches, 1)


## Richieste ai deck (il catalogo dei formati si legge all'apertura e non conta qui).
func _deck_reqs(server: FakeHttpServer) -> Array:
	return server.requests.filter(func(r: Dictionary) -> bool: return str(r["path"]).begins_with("/api/decks"))
