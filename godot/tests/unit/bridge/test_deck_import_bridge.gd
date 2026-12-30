extends GutTest

const CardCatalogScript := preload("res://src/services/card_catalog.gd")
const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/decks/"
const CACHE := "user://test_deck_import_cache"
const BATCH := "/api/public/v1/cards/batch"
const LINK := "/api/decks/import-link"

var server: FakeHttpServer
var client: ApiClient
var cat: Node
var imp: DeckImport


func before_each() -> void:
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
	imp = DeckImport.new()
	imp.api = client
	imp.catalog = cat


func after_each() -> void:
	_rm_cache()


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


func test_unknown_names_reported() -> void:
	# Il batch conosce Fireball e Lightning Bolt; "Lightning Blot" no.
	server.set_route(BATCH, 200, _fix("cards_batch"), JSON_H)
	var parsed := DeckText.parse("4 Lightning Bolt\n4 Lightning Blot\n1 Fireball\n")
	var names: Array = parsed["main"].map(func(c): return c.name)
	var unknown: Array = await imp.unknown_names(names)
	assert_eq(unknown, ["Lightning Blot"])
	assert_eq(imp.unchecked, [])
	assert_eq(_reqs(BATCH).size(), 1)


func test_unknown_names_batch_failure_is_not_unknown() -> void:
	# Batch non riuscito: i nomi non si possono dire sconosciuti, finiscono in `unchecked`.
	server.set_route(BATCH, 500, "{}", JSON_H)
	var unknown: Array = await imp.unknown_names(["Lightning Bolt", "Lightning Bolt", ""])
	assert_eq(unknown, [])
	assert_eq(imp.unchecked, ["Lightning Bolt"])
	assert_ne(imp.last_error, "")


func test_link_import_error_message() -> void:
	server.set_route(LINK, 422, _fix("import_link_422"), JSON_H)
	var r: Dictionary = await imp.from_link("  https://example.com/deck/1  ")
	var reqs := _reqs(LINK)
	assert_eq(reqs.size(), 1)
	assert_eq(reqs[0]["method"], "POST")
	assert_eq(JSON.parse_string(reqs[0]["body"]), {"url": "https://example.com/deck/1"})
	assert_eq(r["error"], "Auto-import isn't available for this link. Open the deck on its site, choose Export → Plain Text, and paste the list instead.")
	assert_eq(r["code"], "unsupported_site")
	assert_eq(r["main"], [])
	assert_eq(r["sideboard"], [])


func test_link_import_reads_text() -> void:
	server.set_route(LINK, 200, JSON.stringify({"text": "4 Lightning Bolt\n20 Mountain\n???\n\n2 Duress",
		"label": "Moxfield", "name": "Burn\r\nDeck"}), JSON_H)
	var r: Dictionary = await imp.from_link("https://moxfield.com/decks/abc")
	assert_eq(r["error"], "")
	assert_eq(r["label"], "Moxfield")
	assert_eq(r["name"], "Burn Deck")
	assert_eq(r["main"].map(func(c): return c.name), ["Lightning Bolt", "Mountain", "???"])
	assert_eq(r["sideboard"].map(func(c): return c.name), ["Duress"])


func test_link_import_empty_deck() -> void:
	server.set_route(LINK, 200, JSON.stringify({"text": "", "label": "Archidekt"}), JSON_H)
	var r: Dictionary = await imp.from_link("https://archidekt.com/decks/1")
	assert_eq(r["error"], "The Archidekt deck came through empty.")


func test_link_import_server_error_not_retried() -> void:
	server.set_route(LINK, 500, "{}", JSON_H)
	var r: Dictionary = await imp.from_link("https://moxfield.com/decks/abc")
	assert_eq(r["error"], "The import failed.")
	assert_eq(r["main"], [])
	await wait_seconds(0.3)
	assert_eq(_reqs(LINK).size(), 1)
