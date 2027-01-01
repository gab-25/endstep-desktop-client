extends GutTest
## `LocalCatalogCore`: apertura offline del catalogo locale, ricerca con filtri, stati.

const DIR := "user://test_local_catalog"
const BULK := "res://tests/fixtures/scryfall/oracle_cards_sample.json"


func before_each() -> void:
	LocalCatalogCore.reset()
	_rm(DIR)
	DirAccess.make_dir_recursive_absolute(DIR)


func after_all() -> void:
	LocalCatalogCore.reset()
	_rm(DIR)


func _rm(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var abs := ProjectSettings.globalize_path(dir)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(abs.path_join(f))
	DirAccess.remove_absolute(abs)


func _abs(p: String) -> String:
	return ProjectSettings.globalize_path(p)


func _convert() -> void:
	assert_eq(LocalCatalogCore.convert_bulk(_abs(BULK), _abs(DIR + "/cards.json.gz")), 8)


func test_offline_senza_file_unavailable() -> void:
	assert_eq(LocalCatalogCore.state(), "absent")
	var st: Variant = await LocalCatalogCore.start_open(_abs(DIR), false)
	assert_eq(st, "unavailable")
	assert_eq(LocalCatalogCore.state(), "unavailable")


func test_loading_subito() -> void:
	_convert()
	var sig: Signal = LocalCatalogCore.start_open(_abs(DIR), false)
	# "loading" è impostato prima di avviare il worker; col file piccolo il worker può già
	# aver finito quando si legge lo stato, quindi anche "ready" è corretto.
	assert_has(["loading", "ready"], LocalCatalogCore.state())
	assert_eq(await sig, "ready")


func test_carica_file_convertito() -> void:
	_convert()
	assert_eq(await LocalCatalogCore.start_open(_abs(DIR), false), "ready")
	assert_eq(LocalCatalogCore.state(), "ready")
	var r: Dictionary = LocalCatalogCore.search({"kind": "creature", "costs": [1], "colors": ["U"]})
	assert_eq(Array(r["names"]), ["Delver of Secrets"])
	assert_eq(r["total"], 1)


func test_due_aperture_insieme() -> void:
	_convert()
	var got := []
	var a: Signal = LocalCatalogCore.start_open(_abs(DIR), false)
	var b: Signal = LocalCatalogCore.start_open(_abs(DIR), false)
	b.connect(func(st: String) -> void: got.append(st))
	assert_eq(await a, "ready")
	await wait_frames(2)
	assert_eq(got, ["ready"])


func test_file_rovinato() -> void:
	var f := FileAccess.open(DIR + "/cards.json.gz", FileAccess.WRITE)
	f.store_string("non è un catalogo")
	f.close()
	assert_eq(await LocalCatalogCore.start_open(_abs(DIR), false), "unavailable")


func test_cerca_senza_catalogo() -> void:
	var r: Dictionary = LocalCatalogCore.search({"name": "bolt"})
	assert_eq(r["total"], 0)
	assert_eq(Array(r["names"]), [])


func test_formato() -> void:
	assert_eq(LocalCatalogCore.scryfall_format("duel-commander"), "duel")
	assert_eq(LocalCatalogCore.scryfall_format("Modern"), "modern")
	assert_eq(LocalCatalogCore.scryfall_format("casual"), "")


func test_array_tipizzati() -> void:
	_convert()
	await LocalCatalogCore.start_open(_abs(DIR), false)
	var costs: Array[int] = [0]
	var colors: Array[String] = ["C"]
	var r: Dictionary = LocalCatalogCore.search({"costs": costs, "colors": colors, "kind": "artifact", "format": "vintage"})
	assert_eq(Array(r["names"]), ["Black Lotus", "Ornithopter"])


func test_convert_errore() -> void:
	assert_eq(LocalCatalogCore.convert_bulk(_abs(DIR + "/manca.json"), _abs(DIR + "/x.gz")), -1)
