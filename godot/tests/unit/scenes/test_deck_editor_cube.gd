extends GutTest
## Deck editor in modalità cube (fase 4, progetto C): niente formato, legalità, sideboard,
## copertina né "Play with this deck"; testi del cube, vista per colore, salvataggio con i soli
## campi dei cube, import da Cube Cobra.

const E := preload("res://tests/unit/scenes/test_deck_editor.gd")
const DeckFakes := preload("res://tests/helpers/deck_fakes.gd")


class FakeCubes extends E.FakeDecks:
	var kind := "cube"
	var cube: Dictionary = {}
	var updates: Array = []
	var import_reply: Dictionary = {}
	func fetch(id: String) -> Deck:
		fetches += 1
		await get_tree().process_frame
		return Deck.from_dict(DecksCore.cube_to_deck(cube)) if id == cube["id"] else null
	func update_cube(id: String, fields: Dictionary) -> bool:
		updates.append([id, fields])
		await get_tree().process_frame
		for k in fields:
			cube[k] = fields[k]
		return true
	func import_cubecobra(_text: String) -> Dictionary:
		await get_tree().process_frame
		return import_reply


class MemSettings extends Node:
	signal changed(section: String, key: String)
	var values := {}
	func get_value(section: String, key: String) -> Variant:
		return values.get(section + "/" + key)
	func set_value(section: String, key: String, v: Variant) -> void:
		values[section + "/" + key] = v


var cubes: FakeCubes
var catalog: E.FakeCatalog
var shell: E.FakeShell
var settings: MemSettings


func before_each() -> void:
	cubes = FakeCubes.new()
	cubes.cube = {"id": "c1", "name": "My cube", "source": "manual", "cubecobraId": null, "description": null,
		"cards": [{"name": "Lightning Bolt", "count": 1}, {"name": "Counterspell", "count": 1}]}
	add_child_autofree(cubes)
	catalog = E.FakeCatalog.new()
	add_child_autofree(catalog)
	shell = E.FakeShell.new()
	add_child_autofree(shell)
	autofree(shell.play)
	settings = MemSettings.new()
	add_child_autofree(settings)


func _editor() -> DeckEditor:
	var e := DeckEditor.new()
	e.decks = cubes
	e.is_cube = true
	e.catalog = catalog
	e.settings = settings
	e.search = DeckFakes.FakeSearch.new()
	e.legality = DeckFakes.FakeLegality.new()
	e.shell = shell
	e.save_delay = 0.05
	add_child_autofree(e)
	await e.open("c1")
	await wait_process_frames(2)
	return e


func test_niente_cose_da_deck() -> void:
	var e := await _editor()
	assert_false(e.format_button().visible)
	assert_false(e.legal_button().visible)
	assert_false(e.sideboard().visible)
	assert_false(e.play_button().visible)


func test_testi() -> void:
	var e := await _editor()
	assert_eq(e.name_field().placeholder_text, tr("Cube name"))
	assert_eq(e.name_field().max_length, 80)
	e.open_card_menu("Lightning Bolt", "main", Vector2(10, 10))
	var labels := e.card_menu_labels()
	assert_has(labels, tr("Remove from the cube"))
	assert_does_not_have(labels, tr("Move 1 to the %s") % tr("sideboard"))
	assert_does_not_have(labels, tr("Use as cover art"))
	assert_does_not_have(labels, tr("Change printing…"))


func test_meta() -> void:
	cubes.cube["source"] = "cubecobra"
	cubes.cube["cubecobraId"] = "abc"
	var e := await _editor()
	assert_eq(e.meta_text(), "2 cards · Imported from Cube Cobra")
	assert_true(e.cubecobra_link().visible)
	assert_eq(e.cubecobra_link().text, "abc")


func test_meta_fatto_qui() -> void:
	var e := await _editor()
	assert_eq(e.meta_text(), "2 cards · Made here")
	assert_false(e.cubecobra_link().visible)


func test_vista_per_colore() -> void:
	var e := await _editor()
	assert_eq(e.piles().group_by, "color")
	e.piles().set_group("cost")
	assert_eq(settings.values.get("cube_editor/group"), "cost")
	assert_eq(settings.values.get("deck_editor/group"), null, "le preferenze dei deck non cambiano")


func test_salvataggio() -> void:
	var e := await _editor()
	var col := e.piles().columns()[0]
	var card: String = col.card_names()[0] if col.has_method("card_names") else "Lightning Bolt"
	e.build_draft().add(card, "main")
	await wait_seconds(0.2)
	assert_gt(cubes.saves.size(), 0)
	var f: Dictionary = DecksCore.cube_fields(cubes.saves[-1])
	assert_has(f, "name")
	assert_has(f, "cards")
	for k in ["format", "formatId", "sideboard", "commanders", "companion", "folderId"]:
		assert_false(f.has(k), k)


func test_import_nell_editor() -> void:
	cubes.import_reply = {"ok": true, "error": "", "cube": {"name": "The Pauper Cube", "description": "d",
		"cubecobraId": "thepaupercube", "cards": [{"name": "A", "count": 1}, {"name": "B", "count": 1}, {"name": "C", "count": 1}]}}
	var e := await _editor()
	e.open_cubecobra_import()
	var io: ImportExportDialog = e.io_dialog()
	assert_eq(io.subheading_text(), tr("Replaces the %d cards in this cube") % 2)
	io.set_link_text("thepaupercube")
	await io.press_import()
	await wait_process_frames(4)
	assert_eq(cubes.updates.size(), 1)
	var fields: Dictionary = cubes.updates[0][1]
	assert_eq(fields["source"], "cubecobra")
	assert_eq(fields["cubecobraId"], "thepaupercube")
	assert_eq((fields["cards"] as Array).size(), 3)
	assert_has(shell.toasts, tr("Imported %d cards from Cube Cobra.") % 3)


func test_avvisi_sul_servizio_dei_cube() -> void:
	var e := await _editor()
	e._commit_name("New name")
	var cube_notes := shell.get_node_or_null("CubeToasts")
	assert_not_null(cube_notes, "l'editor del cube usa il gestore dei cube")
	assert_eq(cube_notes.decks, cubes)
	var deck_notes := shell.get_node_or_null("DeckToasts")
	assert_true(deck_notes == null or deck_notes.decks != cubes)


func test_niente_legalita_alle_modifiche() -> void:
	var e := await _editor()
	var before: int = e.legality.checks.size()
	e.build_draft().add("Lightning Bolt", "main")
	await wait_seconds(0.2)
	assert_eq(e.legality.checks.size(), before)
