extends GutTest
## Autoload `Cubes`: lo stesso servizio dei deck con `kind = "cube"` (percorsi `/api/cubes` e
## `/api/cube-folders`, salvataggio con `PATCH` e i soli campi dei cube).

const CubesScript := preload("res://src/services/cubes.gd")
const DecksScript := preload("res://src/services/decks.gd")
const FIX := "res://tests/fixtures/cube/"
const JSON_H := ["Content-Type: application/json"]

var server: FakeHttpServer
var client: ApiClient
var svc: Node
var now := 100.0


func before_each() -> void:
	now = 100.0
	server = FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	client = ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	svc = CubesScript.new()
	svc.api = client
	svc.clock = func() -> float: return now
	svc.quit = func() -> void: pass
	add_child_autofree(svc)
	watch_signals(svc)


func _fx(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _route(path: String, name: String, status: int = 200) -> void:
	server.set_route(path, status, JSON.stringify(_fx(name)["response"]), JSON_H)


func _reqs(method: String, path: String) -> Array:
	return server.requests.filter(func(r): return r["method"] == method and r["path"].split("?")[0] == path)


func _detail_with_cards() -> Dictionary:
	var d: Dictionary = _fx("cube_detail")["response"]
	d["cards"] = [{"name": "Lightning Bolt", "count": 2}, {"name": "Counterspell", "count": 1}]
	return d


func test_elenco() -> void:
	_route("/api/cubes", "cubes_list")
	_route("/api/cube-folders", "cube_folders")
	assert_true(await svc.load_list())
	assert_eq(svc.decks.size(), (_fx("cubes_list")["response"] as Array).size())
	assert_eq(svc.folders.size(), 0)
	assert_eq(svc.decks[0].format, "cube")
	assert_eq(_reqs("GET", "/api/decks").size(), 0)
	assert_eq(_reqs("GET", "/api/folders").size(), 0)


func test_dettaglio() -> void:
	var d := _detail_with_cards()
	server.set_route("/api/cubes/" + str(d["id"]), 200, JSON.stringify(d), JSON_H)
	var deck: Deck = await svc.fetch(str(d["id"]))
	assert_not_null(deck)
	assert_eq(deck.format, "cube")
	assert_eq(deck.main.size(), 2)
	assert_eq(deck.main[0].count, 2)


func test_salva_patch() -> void:
	var d := _detail_with_cards()
	var id := str(d["id"])
	server.set_route("/api/cubes/" + id, 200, JSON.stringify(d), JSON_H)
	var deck: Deck = await svc.fetch(id)
	server.set_route("/api/cubes/" + id, 200, JSON.stringify(_fx("cube_patch_cards")["response"]), JSON_H)
	var c := DeckCard.from_dict({"name": "Ponder", "quantity": 1})
	deck.main.append(c)
	svc.save(deck)
	await wait_until(func() -> bool: return not svc.is_dirty(id), 5.0)
	assert_eq(_reqs("PUT", "/api/cubes/" + id).size(), 0)
	var p := _reqs("PATCH", "/api/cubes/" + id)
	assert_eq(p.size(), 1)
	var body: Dictionary = JSON.parse_string(p[0]["body"])
	assert_eq(body.keys(), ["cards"])
	assert_eq(body["cards"][2], {"name": "Ponder", "count": 1.0})


func test_crea() -> void:
	server.set_route("/api/cubes", 201, JSON.stringify(_fx("cube_create")["response"]), JSON_H)
	var id: String = await svc.create_cube("f1")
	assert_eq(id, str(_fx("cube_create")["response"]["id"]))
	var body: Dictionary = JSON.parse_string(_reqs("POST", "/api/cubes")[0]["body"])
	assert_eq(body, {"name": "Untitled Cube", "cards": [], "source": "manual", "folderId": "f1"})


func test_crea_errore() -> void:
	server.set_route("/api/cubes", 500, "{}", JSON_H)
	assert_eq(await svc.create_cube(), "")
	assert_eq(svc.last_error, tr("The cube could not be made."))


func test_cartelle_e_spostamento() -> void:
	_route("/api/cubes", "cubes_list")
	_route("/api/cube-folders", "cube_folders")
	await svc.load_list()
	server.set_route("/api/cube-folders", 201, JSON.stringify(_fx("cube_folder_create")["response"]), JSON_H)
	var fid: String = await svc.create_folder("recon folder")
	assert_eq(fid, str(_fx("cube_folder_create")["response"]["id"]))
	var cid := str(svc.decks[0].id)
	server.set_route("/api/cubes/" + cid, 200, JSON.stringify(_fx("cube_patch_cards")["response"]), JSON_H)
	assert_true(await svc.move_to_folder(cid, fid))
	assert_eq(JSON.parse_string(_reqs("PATCH", "/api/cubes/" + cid)[0]["body"]), {"folderId": fid})
	_route("/api/cubes/reorder", "cube_reorder")
	assert_true(await svc.reorder(fid, [cid]))
	assert_eq(_reqs("PATCH", "/api/cubes/reorder").size(), 1)
	assert_eq(_reqs("POST", "/api/folders").size() + _reqs("PATCH", "/api/decks/reorder").size(), 0)


func test_import() -> void:
	_route("/api/cubes/import-cubecobra", "cube_import_cubecobra")
	var r: Dictionary = await svc.import_cubecobra("https://cubecobra.com/cube/overview/thepaupercube")
	assert_true(r["ok"])
	assert_eq(r["cube"]["name"], "The Pauper Cube")
	assert_eq(JSON.parse_string(_reqs("POST", "/api/cubes/import-cubecobra")[0]["body"]), {"url": "https://cubecobra.com/cube/overview/thepaupercube"})
	var bad: Dictionary = await svc.import_cubecobra("  ")
	assert_false(bad["ok"])
	assert_eq(bad["error"], tr("Enter a Cube Cobra link or ID."))
	assert_eq(_reqs("POST", "/api/cubes/import-cubecobra").size(), 1)


func test_aggiorna_cube() -> void:
	server.set_route("/api/cubes/c1", 200, JSON.stringify(_fx("cube_patch_cards")["response"]), JSON_H)
	assert_true(await svc.update_cube("c1", {"name": "X", "source": "cubecobra"}))
	assert_eq(JSON.parse_string(_reqs("PATCH", "/api/cubes/c1")[0]["body"]), {"name": "X", "source": "cubecobra"})


func test_eliminazione_con_annulla() -> void:
	_route("/api/cubes", "cubes_list")
	_route("/api/cube-folders", "cube_folders")
	await svc.load_list()
	var id := str(svc.decks[0].id)
	svc.delete_with_undo(id)
	assert_eq(svc.decks.size(), 0)
	assert_true(svc.undo_delete(id))
	assert_eq(svc.decks.size(), 1)
	server.set_route("/api/cubes/" + id, 204, "", [])
	svc.delete_with_undo(id)
	now += 100.0
	await wait_until(func() -> bool: return _reqs("DELETE", "/api/cubes/" + id).size() == 1, 3.0)
	assert_eq(_reqs("DELETE", "/api/cubes/" + id).size(), 1)
	assert_eq(_reqs("DELETE", "/api/decks/" + id).size(), 0)


func test_deck_invariati() -> void:
	var decks := DecksScript.new()
	decks.api = client
	decks.quit = func() -> void: pass
	add_child_autofree(decks)
	server.set_route("/api/decks", 200, "[]", JSON_H)
	server.set_route("/api/folders", 200, '{"folders":[]}', JSON_H)
	assert_true(await decks.load_list())
	assert_eq(_reqs("GET", "/api/decks").size(), 1)
	assert_eq(_reqs("GET", "/api/cubes").size(), 0)
	assert_eq(decks.kind, "deck")
	assert_eq(svc.kind, "cube")


func test_chiusura_aspetta_i_cube() -> void:
	var decks := DecksScript.new()
	decks.api = client
	decks.quit = func() -> void: pass
	add_child_autofree(decks)
	var cubes: Node = get_tree().root.get_node("Cubes")
	decks.close_peer = cubes
	assert_false(decks._close_busy())
	cubes._saving["c1"] = true
	assert_true(decks._close_busy(), "Decks aspetta il salvataggio di un cube prima di uscire")
	cubes._saving.erase("c1")
	assert_false(decks._close_busy())


func test_crea_da_cube_cobra() -> void:
	server.set_route("/api/cubes", 201, JSON.stringify(_fx("cube_create")["response"]), JSON_H)
	var cube: Dictionary = _fx("cube_import_cubecobra")["response"]
	var id: String = await svc.create_cube_from(cube)
	assert_ne(id, "")
	var body: Dictionary = JSON.parse_string(_reqs("POST", "/api/cubes")[0]["body"])
	assert_eq(body["source"], "cubecobra")
	assert_eq(body["cubecobraId"], "thepaupercube")
	assert_eq(body["name"], "The Pauper Cube")
	assert_eq((body["cards"] as Array).size(), 12)
	assert_false(body.has("folderId"))


func test_chiusura_avvisa_i_cube_prima_di_uscire() -> void:
	var quits := [0]
	var decks := DecksScript.new()
	decks.api = client
	decks.close_wait = 2.0
	decks.quit = func() -> void: quits[0] += 1
	add_child_autofree(decks)
	var cubes: Node = get_tree().root.get_node("Cubes")
	cubes._closing = false
	decks.close_peer = cubes
	# Come l'editor di un cube con una modifica non ancora mandata: il salvataggio parte su `closing`.
	var on_close := func() -> void:
		cubes._saving["c1"] = true
		get_tree().create_timer(0.3).timeout.connect(func() -> void: cubes._saving.erase("c1"))
	cubes.closing.connect(on_close)
	decks._on_close_request()
	await wait_process_frames(3)
	assert_eq(quits[0], 0, "non esce mentre il cube si salva")
	await wait_seconds(0.6)
	assert_eq(quits[0], 1)
	cubes.closing.disconnect(on_close)
	cubes._closing = false
