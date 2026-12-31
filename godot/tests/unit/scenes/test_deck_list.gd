extends GutTest
## Elenco dei deck (Task 16): cartelle come il sito ("In folders" / "One list" in "View and sort"),
## ricerca, ordinamenti, griglia o elenco, menu del deck, spostamento, eliminazione con "Undo" e
## segnaposto di Cube. `Decks` finto, nessuna rete.

const F_PAUPER := "f-pauper"
const F_SUB := "f-sub"
const F_CMD := "f-cmd"


class FakeDecks extends Node:
	signal list_changed()
	signal deck_deleted(id: String)
	signal delete_failed(id: String, message: String)
	signal folder_deleted(id: String)
	signal folder_delete_failed(id: String, message: String)
	const UNDO_SECS := 60.0
	const UNDO_TOAST_SECS := 8.0
	var decks: Array[Deck] = []
	var folders: Array[Dictionary] = []
	var last_error := ""
	var calls: Array = []
	var pending: Dictionary = {} # id -> [Deck, index]
	var pending_folders: Dictionary = {}
	var hits: Variant = {}
	var fail_moves := false
	var loads := 0
	var age := INF
	func list_age() -> float:
		return age
	func load_list() -> bool:
		loads += 1
		age = 0.0
		return true
	func delete_with_undo(id: String) -> void:
		calls.append(["delete", id])
		for i in decks.size():
			if decks[i].id == id:
				pending[id] = [decks[i], i]
				decks.remove_at(i)
				break
		list_changed.emit()
	func flush_pending_deletes() -> void:
		calls.append(["flush"])
	func undo_delete(id: String) -> bool:
		calls.append(["undo", id])
		if not pending.has(id):
			return false
		decks.insert(pending[id][1], pending[id][0])
		pending.erase(id)
		list_changed.emit()
		return true
	func move_to_folder(id: String, folder_id: String) -> bool:
		calls.append(["move", id, folder_id])
		await get_tree().process_frame
		if fail_moves:
			return false
		for d in decks:
			if d.id == id:
				d.folder_id = folder_id
		list_changed.emit()
		return true
	func search_cards(q: String) -> Variant:
		calls.append(["search", q])
		await get_tree().process_frame
		return hits
	func delete_folder_with_undo(id: String) -> void:
		calls.append(["delete_folder", id])
		for i in folders.size():
			if folders[i]["id"] == id:
				pending_folders[id] = folders[i]
				folders.remove_at(i)
				break
		list_changed.emit()
	func undo_delete_folder(id: String) -> bool:
		calls.append(["undo_folder", id])
		if not pending_folders.has(id):
			return false
		folders.append(pending_folders[id])
		pending_folders.erase(id)
		list_changed.emit()
		return true
	func set_format(id: String, bucket: String, fid: String) -> bool:
		calls.append(["format", id, bucket, fid])
		for d in decks:
			if d.id == id:
				d.format = bucket
				d.format_id = fid
		list_changed.emit()
		return true
	func rename(id: String, n: String) -> bool:
		calls.append(["rename", id, n])
		for d in decks:
			if d.id == id:
				d.name = n
		list_changed.emit()
		return true
	var server_formats: Array = []
	var legality: Array = [] # risposte di library_legality, una per lettura
	var legality_calls: Array = []
	func format_catalog() -> Array:
		calls.append(["catalog"])
		await get_tree().process_frame
		return server_formats
	func formats_known() -> Array:
		return server_formats
	func library_legality(key: String, force: bool = false) -> Variant:
		legality_calls.append([key, force])
		await get_tree().process_frame
		return legality.pop_front() if not legality.is_empty() else null
	func create(deck: Deck) -> String:
		calls.append(["create", deck.name, deck.format, deck.folder_id])
		await get_tree().process_frame
		deck.id = "new1"
		return "new1"


class FakeShell extends Node:
	var toasts: Array[ShellToast] = []
	var opened: Array = []
	var secs_log: Array = []
	func show_toast(text: String, action_label: String = "", action: Callable = Callable(), secs: float = 5.0) -> ShellToast:
		secs_log.append(secs)
		var t := ShellToast.new(text, action_label, action, secs)
		add_child(t)
		toasts.append(t)
		return t
	var backs: Array = []
	func open_deck(id: String, back: Dictionary = {}) -> void:
		opened.append(id)
		backs.append(back)
	func live() -> Array:
		return toasts.filter(func(t: Variant) -> bool: return is_instance_valid(t) and not t.is_dismissed())


class FakeSettings extends Node:
	signal changed(section: String, key: String)
	var values := {}
	func get_value(section: String, key: String) -> Variant:
		return values.get(section + "/" + key)
	func set_value(section: String, key: String, v: Variant) -> void:
		values[section + "/" + key] = v
		changed.emit(section, key)


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	var asked: Array = []
	func texture(card_name: String, size: String = "normal") -> Texture2D:
		asked.append([card_name, size])
		return null
	func placeholder() -> Texture2D:
		return null


var decks: FakeDecks
var shell: FakeShell
var settings: FakeSettings
var catalog: FakeCatalog


func _deck(id: String, name: String, fid: String, folder: String, updated: String, cover := "") -> Deck:
	var bucket := "commander" if fid in ["Commander", "duel-commander"] else "constructed"
	return Deck.from_dict({"id": id, "name": name, "format": bucket, "formatId": fid if fid != "" else null,
		"folderId": folder if folder != "" else null, "updatedAt": updated, "cardCount": 60,
		"cover": {"cardName": cover if cover != "" else name, "chosen": false}})


func before_each() -> void:
	decks = FakeDecks.new()
	add_child_autofree(decks)
	shell = FakeShell.new()
	add_child_autofree(shell)
	settings = FakeSettings.new()
	add_child_autofree(settings)
	catalog = FakeCatalog.new()
	add_child_autofree(catalog)
	decks.folders = [
		{"id": F_PAUPER, "name": "Pauper", "parent_id": ""},
		{"id": F_SUB, "name": "Testing", "parent_id": F_PAUPER},
		{"id": F_CMD, "name": "Commander", "parent_id": ""},
	]
	decks.decks = [
		_deck("d1", "Elves", "Pauper", F_PAUPER, "2026-12-29T10:00:00Z", "Llanowar Elves"),
		_deck("d2", "Mono-Red Burn", "Pauper", F_PAUPER, "2026-12-28T10:00:00Z"),
		_deck("d3", "Slimefoot", "Commander", F_CMD, "2026-12-27T10:00:00Z"),
		_deck("d4", "Brew", "", "", "2026-12-20T10:00:00Z"),
		_deck("d5", "Affinity", "Modern", F_SUB, "2026-12-25T10:00:00Z"),
	]


func _screen() -> DeckListScreen:
	var s := DeckListScreen.new()
	s.decks = decks
	var cb := FakeDecks.new()
	cb.set_meta("cube", true)
	add_child_autofree(cb)
	s.cubes = cb
	s.shell = shell
	s.settings = settings
	s.catalog = catalog
	s.search_delay = 0.05
	add_child_autofree(s)
	return s


func _ids(rows: Array) -> Array:
	var out := []
	for r in rows:
		match r["type"]:
			"item":
				out.append(r["deck"].id)
			"folder":
				out.append("folder:" + r["folder"]["id"])
			"empty":
				out.append("empty:" + r["folder_id"])
	return out


func test_lists_decks() -> void:
	var s := _screen()
	await wait_process_frames(2)
	assert_eq(decks.loads, 1, "l'elenco si rilegge all'apertura")
	var t := s.tile("d1")
	assert_not_null(t)
	assert_eq(t.name_text(), "Elves")
	assert_eq(t.format_text(), "Pauper")
	assert_eq(s.tile("d4").format_text(), tr("No format"))
	assert_true(["Llanowar Elves", "artCrop"] in catalog.asked, "copertina dall'artCrop")
	assert_eq(s.count_text(), "5")
	# Un clic apre l'editor.
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	t._gui_input(ev)
	ev = ev.duplicate()
	ev.pressed = false
	t._gui_input(ev)
	assert_eq(shell.opened, ["d1"])
	# Un deck nuovo dall'elenco si vede.
	decks.decks.append(_deck("d9", "New one", "Pauper", "", "2026-12-29T12:00:00Z"))
	decks.list_changed.emit()
	assert_not_null(s.tile("d9"))


func test_search_filters() -> void:
	var s := _screen()
	s.set_query("elv")
	assert_eq(s.shown_deck_ids(), ["d1"], "per nome")
	s.set_query("modern")
	assert_eq(s.shown_deck_ids(), ["d5"], "per formato")
	s.set_query("testing")
	assert_eq(s.shown_deck_ids(), ["d5"], "per cartella (percorso)")
	s.set_query("")
	assert_eq(s.shown_deck_ids().size(), 5)
	# Carta nei deck: dopo il ritardo `GET /api/decks/search`, con "has <carte>" sulla riga.
	decks.hits = {"d2": ["Lightning Bolt"]}
	s.set_query("bolt")
	assert_eq(s.shown_deck_ids(), [])
	assert_eq(s.status_text(), tr("Searching inside your decks…"))
	await wait_until(func() -> bool: return s.shown_deck_ids() == ["d2"], 2.0)
	assert_eq(decks.calls.filter(func(c: Array) -> bool: return c[0] == "search"), [["search", "bolt"]])
	assert_string_contains(s.tile("d2").sub_text(), "Lightning Bolt")
	decks.hits = {}
	s.set_query("zzz")
	await wait_until(func() -> bool: return decks.calls.filter(func(c: Array) -> bool: return c[0] == "search").size() == 2, 2.0)
	await wait_process_frames(2)
	assert_eq(s.status_text(), tr("No deck or card matches “%s”.") % "zzz")
	# Un carattere solo: niente ricerca nelle carte.
	s.set_query("e")
	await wait_seconds(0.15)
	assert_eq(decks.calls.filter(func(c: Array) -> bool: return c[0] == "search").size(), 2)
	assert_placeholder_text(s)


func assert_placeholder_text(s: DeckListScreen) -> void:
	assert_eq(s.search_field().placeholder_text, tr("Search decks or a card in them"))


func test_sort_orders() -> void:
	var s := _screen()
	s.set_by_folder(false)
	s.set_sort("edited")
	assert_eq(s.shown_deck_ids(), ["d1", "d2", "d3", "d5", "d4"])
	s.set_sort("name")
	assert_eq(s.shown_deck_ids(), ["d5", "d4", "d1", "d2", "d3"])
	s.set_sort("format")
	# Etichette: Commander, Modern, Pauper, Pauper (le due per ultima modifica), nessun formato in fondo.
	assert_eq(s.shown_deck_ids(), ["d3", "d5", "d1", "d2", "d4"])
	s.set_sort("manual")
	assert_eq(s.shown_deck_ids(), ["d1", "d2", "d3", "d4", "d5"], "Your order: l'ordine del server")
	assert_eq(settings.values["decks/sort"], "manual", "ricordato")
	var labels := s.view_menu_labels()
	for l in ["In folders", "One list", "Last edited", "Name", "Format", "Your order"]:
		assert_true(tr(l) in labels, l)
	assert_false(tr("Most cards") in labels, "solo per i cube")


func test_view_in_folders_and_one_list() -> void:
	var s := _screen()
	# Predefinito come il sito: in cartelle, ultima modifica. Prima i deck senza cartella, poi le
	# cartelle con i loro deck e le sottocartelle dentro.
	assert_eq(_ids(s.shown_rows()), ["d4", "folder:" + F_PAUPER, "d1", "d2", "folder:" + F_SUB, "d5",
		"folder:" + F_CMD, "d3"])
	var head: Dictionary = s.shown_rows()[1]
	assert_eq(head["count"], 3, "conteggio con le sottocartelle")
	assert_eq(head["depth"], 0)
	assert_eq(s.shown_rows()[4]["depth"], 1)
	assert_eq(s.view_button().text, tr("In folders") + " · " + tr("Last edited") + " ▾")
	# Una cartella chiusa nasconde deck e sottocartelle, e mostra le copertine in anteprima.
	s.toggle_folder(F_PAUPER)
	assert_eq(_ids(s.shown_rows()), ["d4", "folder:" + F_PAUPER, "folder:" + F_CMD, "d3"])
	assert_eq((s.shown_rows()[1]["peek"] as Array).size(), 3)
	assert_eq(settings.values["decks/collapsed"], [F_PAUPER], "ricordato come il sito")
	# One list: tutti i deck, ognuno con il percorso della sua cartella.
	s.set_by_folder(false)
	assert_eq(_ids(s.shown_rows()), ["d1", "d2", "d3", "d5", "d4"])
	assert_eq(s.tile("d5").sub_text(), "Pauper / Testing")
	assert_eq(s.view_button().text, tr("One list") + " · " + tr("Last edited") + " ▾")
	assert_eq(settings.values["decks/by_folder"], false)
	# Griglia o elenco.
	s.set_view("list")
	assert_eq(s.tile("d1").mode, "list")
	s.set_view("grid")
	assert_eq(s.tile("d1").mode, "grid")
	# Una cartella vuota: "Empty."
	s.set_by_folder(true)
	s.toggle_folder(F_PAUPER)
	decks.folders.append({"id": "f-empty", "name": "Empty one", "parent_id": ""})
	decks.list_changed.emit()
	assert_true("empty:f-empty" in _ids(s.shown_rows()))


func test_move_to_folder() -> void:
	var s := _screen()
	var labels := s.deck_menu_labels("d4")
	assert_eq(labels, [tr("Open"), tr("Rename"), tr("Set format…"), tr("Change cover"), tr("Move to…"),
		tr("Duplicate"), tr("Export"), tr("Delete")])
	var targets := s.move_menu_labels("d4")
	assert_eq(targets, ["Pauper", "Pauper / Testing", "Commander", tr("Not in a folder")])
	await s.move_deck("d4", F_CMD)
	assert_eq(decks.calls[-1], ["move", "d4", F_CMD])
	assert_eq(shell.live().size(), 1)
	var t: ShellToast = shell.live()[0]
	assert_eq(t.text(), tr("Moved %s to %s.") % ["Brew", "Commander"])
	t.action_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(decks.calls[-1], ["move", "d4", ""], "Undo lo rimette dov'era")
	await s.move_deck("d1", "")
	assert_eq(shell.live()[-1].text(), tr("Moved %s to no folder.") % "Elves")
	# Stessa cartella: niente.
	var n := decks.calls.size()
	await s.move_deck("d1", "")
	assert_eq(decks.calls.size(), n)


func test_delete_shows_undo_and_undo_restores() -> void:
	var s := _screen()
	s.run_deck_action("d2", "delete")
	assert_eq(decks.calls[-1], ["delete", "d2"])
	assert_false("d2" in s.shown_deck_ids())
	var t: ShellToast = shell.live()[0]
	assert_eq(t.text(), tr("Deleted %s.") % "Mono-Red Burn")
	assert_eq(t.action_button().text, tr("Undo"))
	assert_eq(shell.secs_log[-1], 8.0, "il toast del sito resta 8 s")
	t.action_button().pressed.emit()
	assert_eq(decks.calls[-1], ["undo", "d2"])
	assert_true("d2" in s.shown_deck_ids())
	# Il deck torna da solo (chiusura annullata, DELETE fallito): il toast si chiude.
	s.run_deck_action("d1", "delete")
	var t2: ShellToast = shell.live()[-1]
	decks.undo_delete("d1")
	assert_true(t2.is_dismissed())
	# DELETE fallito: un avviso.
	decks.delete_failed.emit("d1", "boom")
	assert_string_contains(shell.live()[-1].text(), "Elves")


func test_delete_folder_has_undo() -> void:
	var s := _screen()
	s.delete_folder(F_PAUPER)
	assert_eq(decks.calls[-1], ["delete_folder", F_PAUPER])
	var t: ShellToast = shell.live()[-1]
	assert_eq(t.text(), tr("Deleted %s. Its decks are in no folder now; its subfolder goes with it.") % "Pauper")
	t.action_button().pressed.emit()
	assert_eq(decks.calls[-1], ["undo_folder", F_PAUPER])
	var fm := s.folder_menu_labels(F_CMD)
	assert_eq(fm, [tr("New deck here"), tr("New folder inside"), tr("Rename"), tr("Move to…"), tr("Delete folder")])


func test_cube_toggle() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	assert_true(s.library().visible)
	assert_eq(s.search_field().placeholder_text, tr("Search cubes or a card in them"))
	s.kind_button("deck").pressed.emit()
	assert_true(s.library().visible)
	assert_eq(s.search_field().placeholder_text, tr("Search decks or a card in them"))


func test_empty_state_text() -> void:
	decks.decks.clear()
	decks.folders.clear()
	var s := _screen()
	assert_eq(s.status_text(), tr("No decks yet.") + " " + tr("Start one, or import a list or a link."))
	assert_true(s.empty_new_button().visible)
	s.empty_new_button().pressed.emit()
	await wait_until(func() -> bool: return shell.opened.size() == 1, 2.0)
	assert_eq(decks.calls[0], ["create", "Untitled", "constructed", ""])
	assert_eq(shell.opened, ["new1"])


func test_set_format_rename_and_drop_on_folder() -> void:
	var s := _screen()
	decks.server_formats = [{"id": "Premodern", "displayName": "Premodern"}, {"id": "momir-basic", "displayName": "Momir Basic"}]
	s.run_deck_action("d4", "format")
	await wait_process_frames(3)
	var fp := s.format_picker()
	assert_true(fp.visible)
	assert_eq(fp.heading(), tr("Format of %s") % "Brew")
	var labels := fp.shown_labels()
	assert_eq(labels[0], "", "No format")
	assert_false("Momir Basic" in labels, "Momir non è un formato di deck")
	assert_true("Premodern" in labels, "un formato del catalogo del server")
	assert_eq(fp.recent_labels(), ["Pauper", "Commander", "Modern"], "i formati degli ultimi deck modificati")
	fp.filter_field().text = "comm"
	fp.filter_field().text_changed.emit("comm")
	assert_true("Commander" in fp.shown_labels() and "Duel Commander" in fp.shown_labels())
	assert_false("Standard" in fp.shown_labels(), "il filtro cerca nel nome e nella descrizione")
	fp.pick("Pauper")
	await wait_process_frames(2)
	assert_eq(decks.calls[-1], ["format", "d4", "constructed", "Pauper"])
	var t: ShellToast = shell.live()[-1]
	assert_eq(t.text(), tr("%s is now %s.") % ["Brew", "Pauper"])
	t.action_button().pressed.emit()
	assert_eq(decks.calls[-1], ["format", "d4", "constructed", ""], "Undo: di nuovo senza formato")
	await s.rename("deck", "d4", "Brew 2")
	assert_eq(decks.calls[-1], ["rename", "d4", "Brew 2"])
	assert_eq(shell.live()[-1].text(), tr("Renamed to %s.") % "Brew 2")
	# Trascinamento su una cartella: sposta.
	var data := {"deck_id": "d4"}
	assert_true(s._can_drop_folder(Vector2.ZERO, data, F_CMD))
	assert_false(s._can_drop_folder(Vector2.ZERO, {"deck_id": "d3"}, F_CMD), "è già lì")
	s._drop_folder(Vector2.ZERO, data, F_CMD)
	await wait_process_frames(3)
	assert_eq(decks.calls[-1], ["move", "d4", F_CMD])


## Un Undo che fallisce mostra il testo del sito.
func test_failed_undo_shows_site_text() -> void:
	var s := _screen()
	await s.move_deck("d4", F_CMD)
	var t: ShellToast = shell.live()[-1]
	decks.fail_moves = true
	t.action_button().pressed.emit()
	await wait_process_frames(4)
	assert_eq(shell.live()[-1].text(), tr("%s could not be moved back.") % "Brew" + " " + tr("Try again in a moment."))


## I toast di eliminazione vivono nella Shell: lasciata la schermata, si chiudono ancora quando
## deck o cartella tornano, e un DELETE fallito si mostra.
func test_delete_toasts_outlive_screen() -> void:
	var s := _screen()
	s.delete_deck("d1")
	s.delete_folder(F_CMD)
	var dt: ShellToast = shell.live()[0]
	var ft: ShellToast = shell.live()[1]
	assert_eq(ft.text(), tr("Deleted %s. Its decks are in no folder now.") % "Commander")
	s.queue_free()
	await wait_process_frames(2)
	decks.undo_delete("d1")
	assert_true(dt.is_dismissed(), "il deck è tornato")
	decks.undo_delete_folder(F_CMD)
	assert_true(ft.is_dismissed(), "la cartella è tornata")
	decks.folder_delete_failed.emit(F_CMD, "boom")
	assert_eq(shell.live()[-1].text(), tr("%s could not be deleted.") % "Commander" + " " + tr("Try again in a moment."))
	decks.delete_failed.emit("d1", "boom")
	assert_eq(shell.live()[-1].text(), tr("%s could not be deleted.") % "Elves" + " " + tr("Try again in a moment."))


## Come il sito: 8 deck per cartella con "Show N more in X" / "Show fewer", e 8 nell'elenco piatto.
func test_show_more_and_fewer() -> void:
	for i in 10:
		decks.decks.append(_deck("c%d" % i, "Cmd %d" % i, "Commander", F_CMD, "2026-12-01T10:00:00Z"))
	var s := _screen()
	var more: Array = s.shown_rows().filter(func(r: Dictionary) -> bool: return r["type"] == "more")
	assert_eq(more.size(), 1)
	assert_eq(more[0]["more"], 3)
	assert_eq(more[0]["folder_name"], "Commander")
	var in_cmd := func() -> int:
		return s.shown_rows().filter(func(r: Dictionary) -> bool:
			return r["type"] == "item" and r["deck"].folder_id == F_CMD).size()
	assert_eq(in_cmd.call(), 8)
	s.show_more(F_CMD)
	assert_eq(in_cmd.call(), 11)
	assert_eq(s.shown_rows().filter(func(r: Dictionary) -> bool: return r["type"] == "fewer").size(), 1)
	s.show_fewer(F_CMD)
	assert_eq(in_cmd.call(), 8)
	s.set_by_folder(false)
	assert_eq(s.shown_deck_ids().size(), 8, "elenco piatto: 8")
	s.show_more("")
	assert_eq(s.shown_deck_ids().size(), 15)


## Legalità dell'elenco (Task 18): "!" sul formato, "Show the issues" in cima al menu, letture di
## nuovo solo con `pending > 0` a 2 s, 4 s… fino a 60 s.
func test_legality_badge_and_show_issues() -> void:
	assert_eq(DeckListScreen.legality_delay(0, 1), 0.0)
	assert_eq(DeckListScreen.legality_delay(3, 1), 2.0)
	assert_eq(DeckListScreen.legality_delay(3, 2), 4.0)
	assert_eq(DeckListScreen.legality_delay(3, 9), 60.0)
	decks.age = 0.0
	decks.legality = [{"pending": 2, "verdicts": {"d1": {"legal": false, "issues": 2}}},
		{"pending": 0, "verdicts": {"d1": {"legal": false, "issues": 2}, "d5": {"legal": true, "issues": 0}}}]
	var s := _screen()
	await wait_process_frames(3)
	assert_eq(decks.legality_calls.size(), 1)
	assert_eq(decks.legality_calls[0][1], false)
	assert_eq(decks.legality_calls[0][0], s.legality_key())
	assert_eq(s.not_legal("d1"), 2)
	assert_eq(s.not_legal("d4"), 0, "senza formato nessun badge")
	var t := s.tile("d1")
	assert_true(t.flag_button().visible)
	assert_false(s.tile("d2").flag_button().visible)
	var labels := s.deck_menu_labels("d1")
	assert_eq(labels[0], tr("Show the issues"))
	assert_eq(labels[1], tr("Not legal in %s · %s") % ["Pauper", tr("%d issues") % 2])
	assert_true(s.choose_menu(tr("Show the issues")))
	assert_eq(shell.opened, ["d1"])
	assert_eq(shell.backs, [{"issues": true}])
	t.flag_button().pressed.emit()
	assert_eq(shell.backs[-1], {"issues": true})
	assert_false(tr("Show the issues") in s.deck_menu_labels("d2"))
	# pending > 0: la seconda lettura dopo 2 s, poi basta.
	await wait_seconds(2.3)
	assert_eq(decks.legality_calls.size(), 2)
	assert_eq(decks.legality_calls[1][1], true, "il refetch con pending")
	await wait_seconds(0.5)
	assert_eq(decks.legality_calls.size(), 2, "pending 0: niente altre letture")
	# Un deck cambiato cambia la chiave: una lettura nuova.
	decks.decks[0].format_id = "Modern"
	decks.list_changed.emit()
	await wait_process_frames(3)
	assert_eq(decks.legality_calls.size(), 3)
	assert_eq(decks.legality_calls[2][1], false)


## Review 1: una rilettura fallita con `pending > 0` riarma il timer con lo stesso ritardo.
func test_legality_failed_refetch_rearms() -> void:
	decks.age = 0.0
	decks.legality = [{"pending": 1, "verdicts": {}}, null, {"pending": 0, "verdicts": {}}]
	var s := _screen()
	await wait_process_frames(3)
	assert_eq(decks.legality_calls.size(), 1)
	await wait_seconds(2.3)
	assert_eq(decks.legality_calls.size(), 2, "prima rilettura (fallita)")
	await wait_seconds(2.3)
	assert_eq(decks.legality_calls.size(), 3, "riprova dopo lo stesso ritardo")
	assert_eq(decks.legality_calls[2][1], true)
	await wait_seconds(2.3)
	assert_eq(decks.legality_calls.size(), 3, "pending 0: basta")
	assert_not_null(s)


## Fix finale (I6): lasciando Decks le eliminazioni in attesa partono subito, come il sito.
func test_before_leave_flushes_pending_deletes() -> void:
	var s := _screen()
	await wait_process_frames(2)
	assert_false(decks.calls.has(["flush"]))
	s.before_leave()
	assert_eq(decks.calls.filter(func(c): return c == ["flush"]).size(), 1)
