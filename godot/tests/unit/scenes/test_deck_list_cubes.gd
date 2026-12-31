extends GutTest
## Scheda "Cubes" dell'elenco dei deck (fase 4, progetto C): stesso elenco, servizio `Cubes`.

const T := preload("res://tests/unit/scenes/test_deck_list.gd")


class FakeCubes extends T.FakeDecks:
	var kind := "cube"
	var created: Array = []
	func create_cube(folder_id: String = "") -> String:
		created.append(folder_id)
		await get_tree().process_frame
		return "c-new"


class CubeShell extends T.FakeShell:
	var cubes_opened: Array = []
	func open_cube(id: String) -> void:
		cubes_opened.append(id)


var decks: T.FakeDecks
var cubes: FakeCubes
var shell: CubeShell


func _cube(id: String, name: String, count: int, source := "manual", folder := "") -> Deck:
	return Deck.from_dict(DecksCore.cube_to_deck({"id": id, "name": name, "cardCount": count, "source": source,
		"folderId": folder if folder != "" else null, "updatedAt": "2026-12-30T10:00:00Z"}))


func before_each() -> void:
	decks = T.FakeDecks.new()
	add_child_autofree(decks)
	decks.folders = [{"id": "F", "name": "Only decks", "parent_id": ""}]
	decks.decks = [Deck.from_dict({"id": "d1", "name": "Elves", "format": "constructed", "cardCount": 60, "updatedAt": "2026-12-29T10:00:00Z"})]
	cubes = FakeCubes.new()
	add_child_autofree(cubes)
	cubes.decks = [_cube("c1", "Pauper Cube", 360, "cubecobra"), _cube("c2", "My cube", 1)]
	shell = CubeShell.new()
	add_child_autofree(shell)


func _screen() -> DeckListScreen:
	var s := DeckListScreen.new()
	s.decks = decks
	s.cubes = cubes
	s.shell = shell
	s.settings = T.FakeSettings.new()
	add_child_autofree(s.settings)
	s.catalog = T.FakeCatalog.new()
	add_child_autofree(s.catalog)
	s.search_delay = 0.05
	add_child_autofree(s)
	return s


func test_scheda_cubes() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	assert_true(s.library().visible)
	assert_eq(s.shown_deck_ids(), ["c1", "c2"])
	assert_eq(s.search_field().placeholder_text, tr("Search cubes or a card in them"))
	assert_eq(s.title_text(), tr("Your cubes"))


func test_vuoto() -> void:
	cubes.decks.clear()
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	assert_string_contains(s.status_text(), tr("No cubes yet."))
	assert_eq(s.empty_new_button().text, tr("New cube"))


func test_nuovo_cube() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	s.empty_new_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(cubes.created, [""])
	assert_eq(shell.cubes_opened, ["c-new"])


func test_menu_cube() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	var labels := s.deck_menu_labels("c1")
	for l in [tr("Open"), tr("Rename"), tr("Move to…"), tr("Open a draft"), tr("Delete cube")]:
		assert_has(labels, l)
	for l in [tr("Set format…"), tr("Change cover"), tr("Duplicate"), tr("Export")]:
		assert_does_not_have(labels, l)


func test_tessera() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	assert_eq(s.tile("c1").format_text(), tr("From Cube Cobra"))
	assert_eq(s.tile("c1").meta_text(), tr("%d cards") % 360)
	assert_eq(s.tile("c2").meta_text(), tr("1 card"))


func test_librerie_separate() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	for r in s.shown_rows():
		assert_ne(r.get("type"), "folder", "le cartelle dei deck non compaiono tra i cube")
	s.delete_deck("c2")
	assert_has(cubes.calls, ["delete", "c2"])
	assert_eq(decks.calls.filter(func(c: Array) -> bool: return c[0] == "delete").size(), 0)
	s.kind_button("deck").pressed.emit()
	assert_eq(s.shown_deck_ids(), ["d1"])



func test_ricorda_la_scheda() -> void:
	var s := _screen()
	s.kind_button("cube").pressed.emit()
	var settings: Node = s.settings
	var s2 := DeckListScreen.new()
	s2.decks = decks
	s2.cubes = cubes
	s2.shell = shell
	s2.settings = settings
	s2.catalog = s.catalog
	add_child_autofree(s2)
	assert_eq(s2.title_text(), tr("Your cubes"), "tornando all'elenco si riapre la scheda dei cube")


func test_tornando_ai_deck_riprende_la_legalita() -> void:
	decks.decks = [Deck.from_dict({"id": "d1", "name": "Elves", "format": "constructed", "formatId": "Modern",
		"cardCount": 60, "updatedAt": "2026-12-29T10:00:00Z"})]
	var s := _screen()
	await wait_process_frames(2)
	var n: int = decks.legality_calls.size()
	s.kind_button("cube").pressed.emit()
	s.kind_button("deck").pressed.emit()
	await wait_process_frames(2)
	assert_gt(decks.legality_calls.size(), n, "la legalità dei deck riparte")


func test_non_salvato_apre_il_cube() -> void:
	var notes := DeckToasts.of(shell, cubes, "CubeToasts")
	shell.cubes_opened.clear()
	notes._on_save_failed("c1", "boom")
	var t: ShellToast = shell.toasts.back()
	t.action_button().pressed.emit()
	assert_eq(shell.cubes_opened, ["c1"])
