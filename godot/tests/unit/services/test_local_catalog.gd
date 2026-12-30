extends GutTest
## Autoload `LocalCatalog`: stati e segnale `state_changed` (sempre offline nei test).

const LocalCatalogScript := preload("res://src/services/local_catalog.gd")
const DIR := "user://test_local_catalog_service"
const EMPTY := "user://test_local_catalog_empty"
const BULK := "res://tests/fixtures/scryfall/oracle_cards_sample.json"

var lc: Node


func before_each() -> void:
	LocalCatalogCore.reset()
	DirAccess.make_dir_recursive_absolute(DIR)
	DirAccess.make_dir_recursive_absolute(EMPTY)
	LocalCatalogCore.convert_bulk(ProjectSettings.globalize_path(BULK), ProjectSettings.globalize_path(DIR + "/cards.json.gz"))
	lc = LocalCatalogScript.new()
	lc.offline = true
	lc.dir = DIR
	add_child_autofree(lc)
	watch_signals(lc)


func after_all() -> void:
	LocalCatalogCore.reset()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR + "/cards.json.gz"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(EMPTY))


func test_ensure_pronto() -> void:
	assert_false(lc.is_ready())
	lc.ensure()
	assert_signal_emitted_with_parameters(lc, "state_changed", ["loading"])
	await wait_for_signal(lc.state_changed, 5)
	assert_eq(lc.state(), "ready")
	assert_true(lc.is_ready())
	assert_signal_emit_count(lc, "state_changed", 2)
	assert_eq(get_signal_parameters(lc, "state_changed", 1), ["ready"])


func test_ensure_senza_file() -> void:
	lc.dir = EMPTY
	lc.ensure()
	await wait_for_signal(lc.state_changed, 5)
	assert_eq(lc.state(), "unavailable")
	assert_eq(get_signal_parameters(lc, "state_changed", 1), ["unavailable"])


func test_ensure_dopo_pronto_non_ricarica() -> void:
	lc.ensure()
	await wait_for_signal(lc.state_changed, 5)
	clear_signal_watcher()
	watch_signals(lc)
	lc.ensure()
	await wait_frames(3)
	assert_signal_not_emitted(lc, "state_changed")
	assert_true(lc.is_ready())


func test_ricerca() -> void:
	lc.ensure()
	await wait_for_signal(lc.state_changed, 5)
	await wait_frames(1)
	var r: Dictionary = lc.search({"kind": "land"})
	assert_eq(Array(r["names"]), ["Forest"])


func test_autoload_offline_sotto_gut() -> void:
	# Anche lanciando un solo file (senza l'hook di .gutconfig.json) i test non scaricano.
	var auto: Node = get_tree().root.get_node("LocalCatalog")
	assert_true(auto.offline)
	assert_ne(auto.dir, "user://cache/catalog")
