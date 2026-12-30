extends GutTest

const CardCatalogScript := preload("res://src/services/card_catalog.gd")
const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/decks/"
const CACHE := "user://test_card_search_cache"
const AC := "/api/cards/autocomplete"
const BATCH := "/api/public/v1/cards/batch"
const PRINTINGS := "/api/cards/printings"

var server: FakeHttpServer
var client: ApiClient
var cat: Node
var search: CardSearch


func before_each() -> void:
	CardSearch.clear_cache()
	_rm_cache()
	server = FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	client = ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	cat = CardCatalogScript.new()
	cat.api = client
	cat.cache_dir = CACHE
	cat.use_session_api = false
	add_child_autofree(cat)
	search = CardSearch.new()
	search.api = client
	search.catalog = cat
	add_child_autofree(search)
	watch_signals(search)


func after_each() -> void:
	_rm_cache()
	LocalCatalogCore.reset()


func _rm_cache() -> void:
	var d := DirAccess.open(CACHE)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(CACHE)


func _fix(name: String) -> String:
	return FileAccess.get_file_as_string(FIX + name + ".json")


func _reqs(path: String) -> Array:
	return server.requests.filter(func(r): return r["path"].split("?")[0] == path)


func _card(card_name: String, colors: Array) -> Dictionary:
	return {"name": card_name, "card": {"name": card_name, "colors": colors, "colorIdentity": colors,
		"scryfallId": card_name.to_lower().replace(" ", "-"), "cmc": 1, "typeLine": "Instant"}}


func test_autocomplete_debounced_single_request() -> void:
	server.set_route(AC, 200, _fix("cards_autocomplete"), JSON_H)
	for q in ["L", "Li", "Lig", "Ligh", "Light"]:
		search.autocomplete(q)
		await wait_seconds(0.02)
	await wait_until(func(): return get_signal_emit_count(search, "suggestions") > 1, 2.0)
	await wait_seconds(0.3)
	var reqs := _reqs(AC)
	assert_eq(reqs.size(), 1)
	assert_eq(reqs[0]["path"], AC + "?q=Light")
	# "L" (sotto i 2 caratteri) svuota i suggerimenti senza richiesta; poi solo "Light".
	assert_signal_emit_count(search, "suggestions", 2)
	assert_eq(get_signal_parameters(search, "suggestions", 0), ["L", []])
	var p: Array = get_signal_parameters(search, "suggestions")
	assert_eq(p[0], "Light")
	assert_eq(p[1].size(), CardSearch.MAX_SUGGESTIONS)
	assert_eq(p[1][0], "Lightform")


func test_autocomplete_ignores_empty() -> void:
	server.set_route(AC, 200, _fix("cards_autocomplete"), JSON_H)
	search.autocomplete("Lightning")
	search.autocomplete("")
	search.autocomplete("   ")
	search.autocomplete("L")
	await wait_seconds(CardSearch.AUTOCOMPLETE_DELAY + 0.3)
	assert_eq(_reqs(AC).size(), 0)
	# Il campo vuoto svuota i suggerimenti senza chiedere nulla.
	var p: Array = get_signal_parameters(search, "suggestions")
	assert_eq(p[1], [])


func test_stale_suggestions_dropped() -> void:
	server.set_route(AC, 200, _fix("cards_autocomplete"), JSON_H)
	server.held[AC] = true
	search.autocomplete("Lig")
	await wait_until(func(): return _reqs(AC).size() == 1, 2.0)
	search.autocomplete("Light")
	await wait_until(func(): return _reqs(AC).size() == 2, 2.0)
	server.release(AC)
	await wait_until(func(): return get_signal_emit_count(search, "suggestions") > 0, 2.0)
	await wait_seconds(0.2)
	assert_signal_emit_count(search, "suggestions", 1)
	assert_eq(get_signal_parameters(search, "suggestions")[0], "Light")


func test_autocomplete_error_reported() -> void:
	server.set_route(AC, 500, "{\"error\":\"boom\"}", JSON_H)
	search.autocomplete("Light")
	await wait_until(func(): return get_signal_emit_count(search, "failed") > 0, 2.0)
	assert_signal_emitted(search, "failed")
	assert_signal_not_emitted(search, "suggestions")


func test_color_filter() -> void:
	server.set_route(AC, 200, JSON.stringify({"data": ["Lightning Bolt", "Llanowar Elves",
		"Lightning Helix", "Liquimetal Coating", "Lim-Dul's Vault"]}), JSON_H)
	# "Lim-Dul's Vault" manca nella risposta: sconosciuto, fuori dai risultati filtrati.
	server.set_route(BATCH, 200, JSON.stringify({"cards": [_card("Lightning Bolt", ["R"]),
		_card("Llanowar Elves", ["G"]), _card("Lightning Helix", ["R", "W"]),
		_card("Liquimetal Coating", [])]}), JSON_H)
	search.search("Li", ["G"])
	await wait_until(func(): return get_signal_emit_count(search, "results") == 1, 3.0)
	assert_eq(get_signal_parameters(search, "results", 0), ["Li", ["Llanowar Elves"]])
	search.search("Li", ["W", "C"])
	await wait_until(func(): return get_signal_emit_count(search, "results") == 2, 3.0)
	assert_eq(get_signal_parameters(search, "results", 1)[1], ["Lightning Helix", "Liquimetal Coating"])
	search.search("Li", [])
	await wait_until(func(): return get_signal_emit_count(search, "results") == 3, 3.0)
	assert_eq(get_signal_parameters(search, "results", 2)[1].size(), 5)
	# Il batch passa da CardCatalog: una sola richiesta per tutte e tre le ricerche.
	assert_eq(_reqs(BATCH).size(), 1)


func test_printings_cached() -> void:
	server.set_route(PRINTINGS, 200, _fix("printings"), JSON_H)
	var list: Array = await search.printings("Lightning Bolt")
	assert_eq(list.size(), 6)
	assert_eq(list[0]["id"], "bba5ea18-4e58-42a8-b613-2178706476a6")
	assert_eq(list[0]["set"], "slc")
	assert_eq(list[0]["collector_number"], "83")
	assert_string_starts_with(list[0]["image"], "https://cards.scryfall.io/normal/")
	assert_eq(list[0]["printing"], "slc:83")
	var again: Array = await search.printings("Lightning Bolt")
	assert_eq(again.size(), 6)
	var reqs := _reqs(PRINTINGS)
	assert_eq(reqs.size(), 1)
	assert_eq(reqs[0]["path"], PRINTINGS + "?name=Lightning%20Bolt")


func test_printings_concurrent_share_request() -> void:
	server.set_route(PRINTINGS, 200, _fix("printings"), JSON_H)
	server.held[PRINTINGS] = true
	var got := []
	var take := func(): got.append(await search.printings("Lightning Bolt"))
	take.call()
	take.call()
	await wait_until(func(): return _reqs(PRINTINGS).size() >= 1, 2.0)
	await wait_seconds(0.1)
	server.release(PRINTINGS)
	await wait_until(func(): return got.size() == 2, 2.0)
	assert_eq(_reqs(PRINTINGS).size(), 1)
	assert_eq(got[0].size(), 6)
	assert_eq(got[1].size(), 6)


func test_printings_failure_not_cached() -> void:
	server.set_route_seq(PRINTINGS, [{"status": 500, "body": "{}", "headers": JSON_H},
		{"status": 200, "body": _fix("printings"), "headers": JSON_H}])
	var first: Array = await search.printings("Lightning Bolt")
	assert_eq(first, [])
	var second: Array = await search.printings("Lightning Bolt")
	assert_eq(second.size(), 6)
	assert_eq(_reqs(PRINTINGS).size(), 2)


# --- ricerca locale (tappa 2) --------------------------------------------------------------------

const LocalCatalogScript := preload("res://src/services/local_catalog.gd")
const LOCAL_DIR := "user://test_card_search_local"


func _local_ready() -> Node:
	LocalCatalogCore.reset()
	DirAccess.make_dir_recursive_absolute(LOCAL_DIR)
	LocalCatalogCore.convert_bulk(ProjectSettings.globalize_path("res://tests/fixtures/scryfall/oracle_cards_sample.json"),
		ProjectSettings.globalize_path(LOCAL_DIR + "/cards.json.gz"))
	var lc: Node = LocalCatalogScript.new()
	lc.offline = true
	lc.dir = LOCAL_DIR
	add_child_autofree(lc)
	lc.ensure()
	await wait_for_signal(lc.state_changed, 5)
	await wait_frames(1)
	return lc


func test_search_local_ritardo() -> void:
	search.local = await _local_ready()
	search.search_local("bol", {})
	await wait_seconds(0.05)
	search.search_local("bolt", {})
	await wait_for_signal(search.local_results, 2)
	await wait_seconds(0.3)
	assert_signal_emit_count(search, "local_results", 1)
	assert_signal_emitted_with_parameters(search, "local_results", ["bolt", ["Lightning Bolt"], 1])


func test_search_local_risultati() -> void:
	search.local = await _local_ready()
	search.search_local("", {"kind": "land"})
	await wait_for_signal(search.local_results, 2)
	assert_signal_emitted_with_parameters(search, "local_results", ["", ["Forest"], 1])


func test_search_local_non_attivo() -> void:
	search.local = await _local_ready()
	search.search_local("", {})
	assert_signal_emitted_with_parameters(search, "local_results", ["", [], 0])
	search.search_local("x", {"format": "modern"})
	assert_signal_emit_count(search, "local_results", 2)


func test_search_local_annulla_ricerca_server() -> void:
	search.local = await _local_ready()
	search.search("bolt", [])
	search.search_local("bolt", {})
	await wait_seconds(CardSearch.AUTOCOMPLETE_DELAY + 0.2)
	assert_eq(_reqs(AC).size(), 0, "la ricerca dal server in attesa non parte più")
