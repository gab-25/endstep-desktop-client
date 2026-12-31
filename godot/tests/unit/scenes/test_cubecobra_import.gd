extends GutTest
## Import da Cube Cobra dall'elenco dei cube: dialogo, errori, creazione del cube importato.

const T := preload("res://tests/unit/scenes/test_deck_list.gd")


class FakeCubes extends T.FakeDecks:
	var kind := "cube"
	var reply: Dictionary = {}
	var asked: Array = []
	var created_from: Array = []
	func import_cubecobra(text: String) -> Dictionary:
		asked.append(text)
		await get_tree().process_frame
		return reply
	func create_cube_from(cube: Dictionary, folder_id: String = "") -> String:
		created_from.append([cube, folder_id])
		await get_tree().process_frame
		return "c-imp"


class CubeShell extends T.FakeShell:
	var cubes_opened: Array = []
	func open_cube(id: String) -> void:
		cubes_opened.append(id)


var cubes: FakeCubes
var shell: CubeShell
var screen: DeckListScreen


func before_each() -> void:
	var decks := T.FakeDecks.new()
	add_child_autofree(decks)
	cubes = FakeCubes.new()
	add_child_autofree(cubes)
	shell = CubeShell.new()
	add_child_autofree(shell)
	screen = DeckListScreen.new()
	screen.decks = decks
	screen.cubes = cubes
	screen.shell = shell
	screen.settings = T.FakeSettings.new()
	add_child_autofree(screen.settings)
	screen.catalog = T.FakeCatalog.new()
	add_child_autofree(screen.catalog)
	add_child_autofree(screen)
	screen.kind_button("cube").pressed.emit()


func _cube(n: int) -> Dictionary:
	var cards := []
	for i in n:
		cards.append({"name": "Card %d" % i, "count": 1})
	return {"name": "The Pauper Cube", "description": null, "cubecobraId": "thepaupercube", "cards": cards}


func test_import_dall_elenco() -> void:
	cubes.reply = {"ok": true, "error": "", "cube": _cube(3)}
	screen.open_cube_import()
	var io := screen.io_dialog()
	assert_true(io.visible)
	io.set_link_text("https://cubecobra.com/cube/overview/thepaupercube")
	await io.press_import()
	await wait_process_frames(3)
	assert_eq(cubes.asked, ["https://cubecobra.com/cube/overview/thepaupercube"])
	assert_eq(cubes.created_from.size(), 1)
	assert_eq(cubes.created_from[0][0]["cubecobraId"], "thepaupercube")
	assert_eq(shell.cubes_opened, ["c-imp"])
	assert_true(shell.toasts.any(func(t: ShellToast) -> bool: return t.text() == tr("Imported %d cards from Cube Cobra.") % 3))


func test_id_non_valido() -> void:
	screen.open_cube_import()
	var io := screen.io_dialog()
	io.set_link_text("nonsense link")
	await io.press_import()
	assert_eq(io.error_text(), tr("Enter a Cube Cobra link or ID."))
	assert_eq(cubes.asked, [])
	assert_eq(cubes.created_from, [])


func test_server_rifiuta() -> void:
	cubes.reply = {"ok": false, "error": "Cube not found", "cube": {}}
	screen.open_cube_import()
	var io := screen.io_dialog()
	io.set_link_text("thepaupercube")
	await io.press_import()
	assert_string_contains(io.error_text(), "Cube not found")
	assert_eq(cubes.created_from, [])
	assert_true(io.visible)


func test_sottotitolo() -> void:
	var io := screen.io_dialog()
	io.cube_importer = cubes
	io.open_cubecobra(360)
	assert_eq(io.subheading_text(), tr("Replaces the %d cards in this cube") % 360)
	io.open_cubecobra(0)
	assert_eq(io.subheading_text(), tr("Fills this cube"))
