extends GutTest

const DecksScript := preload("res://src/services/decks.gd")
const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/decks/"
const DECK_ID := "00000000-0000-4000-8000-000000000002"
const FOLDER_ID := "00000000-0000-4000-8000-000000000001"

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
	svc = DecksScript.new()
	svc.api = client
	svc.clock = func() -> float: return now
	svc.quit = func() -> void: pass
	add_child_autofree(svc)
	watch_signals(svc)


func _fix(name: String) -> String:
	return FileAccess.get_file_as_string(FIX + name + ".json")


func _detail() -> Deck:
	return Deck.from_dict(JsonUtil.parse(_fix("deck_detail")))


func _reqs(method: String, path: String) -> Array:
	return server.requests.filter(func(r): return r["method"] == method and r["path"] == path)


func _body(r: Dictionary) -> Dictionary:
	return JsonUtil.parse(r["body"])


func test_load_list_parses_decks_and_folders() -> void:
	server.set_route("/api/decks", 200, _fix("decks_get"), JSON_H)
	server.set_route("/api/folders", 200, _fix("folders_get"), JSON_H)
	var ok: bool = await svc.load_list()
	assert_true(ok)
	assert_eq(svc.decks.size(), 1)
	assert_eq(svc.decks[0].id, DECK_ID)
	assert_eq(svc.decks[0].name, "Recon deck")
	assert_false(svc.decks[0].complete)
	assert_eq(svc.folders.size(), 2)
	assert_eq(svc.folders[0]["id"], FOLDER_ID)
	assert_eq(svc.folders[0]["name"], "Recon folder 2")
	assert_signal_emitted(svc, "list_changed")


## Gioca rilegge l'elenco solo oltre la staleTime del sito: serve l'età dell'ultima lettura.
func test_list_age_tracks_last_successful_load() -> void:
	assert_eq(svc.list_age(), INF, "mai letto")
	server.set_route("/api/decks", 200, _fix("decks_get"), JSON_H)
	server.set_route("/api/folders", 200, _fix("folders_get"), JSON_H)
	await svc.load_list()
	now += 12.0
	assert_eq(svc.list_age(), 12.0)
	server.set_route("/api/decks", 500, "{\"error\":\"boom\"}", JSON_H)
	await svc.load_list()
	assert_eq(svc.list_age(), 12.0, "un errore non rinfresca l'età")
	svc._on_signed_out()
	assert_eq(svc.list_age(), INF, "all'uscita dall'account si rilegge")


func test_load_list_failure_keeps_error() -> void:
	server.set_route("/api/decks", 500, "{\"error\":\"boom\"}", JSON_H)
	server.set_route("/api/folders", 200, _fix("folders_get"), JSON_H)
	var ok: bool = await svc.load_list()
	assert_false(ok)
	assert_ne(svc.last_error, "")


func test_fetch_returns_complete_deck() -> void:
	server.set_route("/api/decks/" + DECK_ID, 200, _fix("deck_detail"), JSON_H)
	var d: Deck = await svc.fetch(DECK_ID)
	assert_not_null(d)
	assert_true(d.complete)
	assert_eq(d.main.size(), 8)


func test_fetch_failure_returns_null() -> void:
	server.set_route("/api/decks/" + DECK_ID, 404, "{\"error\":\"Deck not found\"}", JSON_H)
	var d: Deck = await svc.fetch(DECK_ID)
	assert_null(d)
	assert_string_contains(svc.last_error, "Deck not found")


func test_create_returns_id() -> void:
	server.set_route("/api/decks", 201, _fix("deck_create"), JSON_H)
	var d := Deck.new()
	d.name = "Untitled"
	d.format = "constructed"
	d.folder_id = FOLDER_ID
	var id: String = await svc.create(d)
	assert_eq(id, DECK_ID)
	assert_eq(d.id, DECK_ID)
	var posts := _reqs("POST", "/api/decks")
	assert_eq(posts.size(), 1)
	var b := _body(posts[0])
	assert_eq(b["name"], "Untitled")
	assert_eq(b["folderId"], FOLDER_ID)
	assert_eq(b["cards"], [])
	assert_eq(svc.decks.size(), 1)
	assert_signal_emitted(svc, "list_changed")


func test_create_failure_returns_empty() -> void:
	server.set_route("/api/decks", 400, "{\"error\":\"Bad deck\"}", JSON_H)
	var id: String = await svc.create(Deck.new())
	assert_eq(id, "")
	assert_string_contains(svc.last_error, "Bad deck")


func test_save_serializes_and_coalesces() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 200, _fix("deck_put"), JSON_H)
	server.held[path] = true
	var d := _detail()
	d.name = "v1"
	svc.save(d)
	await wait_until(func(): return server.requests.size() == 1, 3.0)
	assert_true(svc.is_saving(DECK_ID))
	for n in ["v2", "v3", "v4"]:
		d.name = n
		svc.save(d)
	await wait_seconds(0.2)
	assert_eq(_reqs("PUT", path).size(), 1, "un solo PUT in volo per deck")
	server.release(path)
	await wait_until(func(): return not svc.is_dirty(DECK_ID), 3.0)
	var puts := _reqs("PUT", path)
	assert_eq(puts.size(), 2)
	assert_eq(_body(puts[0])["name"], "v1")
	assert_eq(_body(puts[1])["name"], "v4")
	assert_false(svc.is_saving(DECK_ID))
	assert_signal_emit_count(svc, "deck_saved", 1)
	assert_signal_not_emitted(svc, "save_failed")


func test_save_sends_only_changed_fields_after_fetch() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route_seq(path, [
		{"status": 200, "body": _fix("deck_detail"), "headers": JSON_H},
		{"status": 200, "body": _fix("deck_put"), "headers": JSON_H}])
	var d: Deck = await svc.fetch(DECK_ID)
	d.name = "Renamed"
	svc.save(d)
	await wait_until(func(): return not svc.is_dirty(DECK_ID), 3.0)
	var puts := _reqs("PUT", path)
	assert_eq(puts.size(), 1)
	assert_eq(_body(puts[0]).keys(), ["name"])


func test_save_snapshot_ignores_later_mutation() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 200, _fix("deck_put"), JSON_H)
	server.held[path] = true
	var d := _detail()
	d.name = "snap"
	svc.save(d)
	d.name = "mutated, not saved"
	await wait_until(func(): return server.requests.size() == 1, 3.0)
	server.release(path)
	await wait_until(func(): return not svc.is_saving(DECK_ID), 3.0)
	var puts := _reqs("PUT", path)
	assert_eq(puts.size(), 1)
	assert_eq(_body(puts[0])["name"], "snap")


func test_save_refuses_incomplete_deck() -> void:
	server.set_route("/api/decks", 200, _fix("decks_get"), JSON_H)
	server.set_route("/api/folders", 200, _fix("folders_get"), JSON_H)
	await svc.load_list()
	var entry: Deck = svc.decks[0]
	entry.name = "would wipe cards"
	svc.save(entry)
	await wait_seconds(0.2)
	assert_eq(_reqs("PUT", "/api/decks/" + DECK_ID).size(), 0, "nessun PUT con cards: []")
	assert_signal_emitted(svc, "save_failed")
	assert_ne(svc.last_error, "")


func test_failed_save_keeps_dirty_without_retry() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 500, "{\"error\":\"Server error\"}", JSON_H)
	var d := _detail()
	d.name = "x"
	svc.save(d)
	await wait_until(func(): return not svc.is_saving(DECK_ID) and server.requests.size() == 1, 3.0)
	await wait_process_frames(2)
	assert_signal_emitted(svc, "save_failed")
	var params: Array = get_signal_parameters(svc, "save_failed")
	assert_eq(params[0], DECK_ID)
	assert_string_contains(params[1], "Server error")
	assert_true(svc.is_dirty(DECK_ID))
	now += 10.0
	await wait_seconds(0.3)
	assert_eq(_reqs("PUT", path).size(), 1, "nessun reinvio automatico")
	assert_true(svc.is_dirty(DECK_ID))


func test_retry_save_sends_latest() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route_seq(path, [
		{"status": 500, "body": "{}", "headers": JSON_H},
		{"status": 200, "body": _fix("deck_put"), "headers": JSON_H}])
	server.held[path] = true
	var d := _detail()
	d.name = "first"
	svc.save(d)
	await wait_until(func(): return server.requests.size() == 1, 3.0)
	d.name = "latest"
	svc.save(d)
	server.release(path)
	await wait_until(func(): return not svc.is_saving(DECK_ID), 3.0)
	await wait_process_frames(2)
	# Il primo PUT fallisce: niente secondo PUT automatico, nemmeno per la modifica in coda.
	assert_eq(_reqs("PUT", path).size(), 1)
	assert_true(svc.is_dirty(DECK_ID))
	svc.retry_save(DECK_ID)
	await wait_until(func(): return not svc.is_dirty(DECK_ID), 3.0)
	var puts := _reqs("PUT", path)
	assert_eq(puts.size(), 2)
	assert_eq(_body(puts[1])["name"], "latest")
	assert_signal_emitted_with_parameters(svc, "deck_saved", [DECK_ID])


func _with_list() -> void:
	server.set_route("/api/decks", 200, _fix("decks_get"), JSON_H)
	server.set_route("/api/folders", 200, _fix("folders_get"), JSON_H)
	await svc.load_list()


func test_undo_delete_sends_nothing() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 204, "")
	svc.delete_with_undo(DECK_ID)
	assert_eq(svc.decks.size(), 0)
	assert_signal_emitted_with_parameters(svc, "delete_pending", [DECK_ID])
	now += 1.0
	assert_true(svc.undo_delete(DECK_ID))
	assert_eq(svc.decks.size(), 1)
	now += svc.UNDO_SECS + 5.0
	await wait_seconds(0.2)
	assert_eq(_reqs("DELETE", "/api/decks/" + DECK_ID).size(), 0)
	assert_false(svc.undo_delete(DECK_ID))
	assert_signal_not_emitted(svc, "deck_deleted")


func test_delete_sent_after_undo_window() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 204, "")
	svc.delete_with_undo(DECK_ID)
	now += svc.UNDO_SECS - 1.0
	await wait_seconds(0.1)
	assert_eq(_reqs("DELETE", "/api/decks/" + DECK_ID).size(), 0)
	now += 2.0
	await wait_until(func(): return _reqs("DELETE", "/api/decks/" + DECK_ID).size() == 1, 3.0)
	await wait_until(func(): return get_signal_emit_count(svc, "deck_deleted") == 1, 3.0)
	assert_signal_emitted_with_parameters(svc, "deck_deleted", [DECK_ID])
	assert_false(svc.undo_delete(DECK_ID))
	now += 100.0
	await wait_seconds(0.1)
	assert_eq(_reqs("DELETE", "/api/decks/" + DECK_ID).size(), 1)


func test_failed_delete_restores_deck() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 500, "{}", JSON_H)
	svc.delete_with_undo(DECK_ID)
	now += svc.UNDO_SECS + 1.0
	await wait_until(func(): return svc.decks.size() == 1, 3.0)
	assert_eq(svc.decks[0].id, DECK_ID)
	assert_signal_not_emitted(svc, "deck_deleted")
	assert_signal_emitted(svc, "delete_failed")


func test_load_list_hides_pending_delete() -> void:
	await _with_list()
	svc.delete_with_undo(DECK_ID)
	await svc.load_list()
	assert_eq(svc.decks.size(), 0)
	assert_true(svc.undo_delete(DECK_ID))
	assert_eq(svc.decks.size(), 1)


## Decisione utente (fix finale): alla chiusura dell'app un'eliminazione in attesa parte subito,
## come `pagehide` del sito; si esce una volta sola, dopo la risposta.
func test_pending_delete_sent_on_close() -> void:
	await _with_list()
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 204, "")
	server.held[path] = true
	var quits := [0]
	svc.quit = func() -> void: quits[0] += 1
	svc.delete_with_undo(DECK_ID)
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_until(func(): return _reqs("DELETE", path).size() == 1, 3.0)
	assert_eq(_reqs("DELETE", path).size(), 1, "subito, senza aspettare i 60 s")
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_seconds(0.2)
	assert_eq(quits[0], 0, "aspetta la risposta")
	assert_false(svc.undo_delete(DECK_ID), "niente più Undo")
	server.release(path)
	await wait_until(func(): return quits[0] == 1, 3.0)
	assert_signal_emitted_with_parameters(svc, "deck_deleted", [DECK_ID])
	await wait_seconds(0.2)
	assert_eq(quits[0], 1, "un solo quit")
	assert_eq(_reqs("DELETE", path).size(), 1)


## Senza risposta si esce comunque dopo `close_wait`.
func test_close_quits_after_wait_limit() -> void:
	await _with_list()
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 204, "")
	server.held[path] = true
	var quits := [0]
	svc.quit = func() -> void: quits[0] += 1
	svc.close_wait = 0.2
	svc.delete_with_undo(DECK_ID)
	var flushes := [0]
	svc.closing.connect(func() -> void: flushes[0] += 1)
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	assert_eq(flushes[0], 1, "closing fa salvare l'editor")
	await wait_seconds(0.5)
	assert_eq(quits[0], 1)
	await wait_seconds(0.5)
	assert_eq(quits[0], 1, "la rete di sicurezza non esce una seconda volta")


## Chiusura senza nulla in sospeso: si esce subito.
func test_close_without_pending_quits_at_once() -> void:
	var quits := [0]
	svc.quit = func() -> void: quits[0] += 1
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_process_frames(3)
	assert_eq(quits[0], 1)


func test_save_after_close_request_still_sent() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 200, _fix("deck_put"), JSON_H)
	svc.quit = func() -> void: pass
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	var d := _detail()
	d.name = "flush on quit"
	svc.save(d)
	await wait_until(func(): return not svc.is_dirty(DECK_ID), 3.0)
	assert_eq(_reqs("PUT", path).size(), 1)
	assert_eq(_body(_reqs("PUT", path)[0])["name"], "flush on quit")
	assert_signal_emitted_with_parameters(svc, "deck_saved", [DECK_ID])
	# Il servizio resta usabile anche per le eliminazioni dopo una chiusura annullata.
	await _with_list()
	server.set_route(path, 204, "")
	svc.delete_with_undo(DECK_ID)
	now += svc.UNDO_SECS + 1.0
	await wait_until(func(): return _reqs("DELETE", path).size() == 1, 3.0)


func test_delete_waits_for_put_in_flight() -> void:
	await _with_list()
	var path := "/api/decks/" + DECK_ID
	server.set_route_seq(path, [
		{"status": 200, "body": _fix("deck_put"), "headers": JSON_H},
		{"status": 204, "body": "", "headers": []}])
	server.held[path] = true
	var d := _detail()
	d.name = "last edit"
	svc.save(d)
	await wait_until(func(): return server.requests.size() == 3, 3.0)
	svc.delete_with_undo(DECK_ID)
	now += svc.UNDO_SECS + 1.0
	await wait_seconds(0.2)
	assert_eq(_reqs("DELETE", path).size(), 0, "il DELETE aspetta il PUT in volo")
	server.release(path)
	await wait_until(func(): return get_signal_emit_count(svc, "deck_deleted") == 1, 3.0)
	assert_eq(_reqs("PUT", path).size(), 1)
	assert_eq(_reqs("DELETE", path).size(), 1)
	assert_signal_not_emitted(svc, "save_failed")
	# Dopo l'eliminazione un save() non manda nulla e non lascia il deck "non salvato".
	d.name = "after delete"
	svc.save(d)
	svc.retry_save(DECK_ID)
	await wait_seconds(0.2)
	assert_eq(_reqs("PUT", path).size(), 1)
	assert_false(svc.is_dirty(DECK_ID))
	assert_signal_not_emitted(svc, "save_failed")


func test_load_list_during_delete_does_not_resurrect() -> void:
	await _with_list()
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 204, "")
	server.held[path] = true
	svc.delete_with_undo(DECK_ID)
	now += svc.UNDO_SECS + 1.0
	await wait_until(func(): return _reqs("DELETE", path).size() == 1, 3.0)
	await svc.load_list()
	assert_eq(svc.decks.size(), 0, "nessun deck fantasma con il DELETE in volo")
	server.release(path)
	await wait_until(func(): return get_signal_emit_count(svc, "deck_deleted") == 1, 3.0)
	assert_eq(svc.decks.size(), 0)


func test_signed_out_drops_put_in_flight() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 500, "{\"error\":\"Server error\"}", JSON_H)
	server.held[path] = true
	var d := _detail()
	d.name = "previous user"
	svc.save(d)
	await wait_until(func(): return server.requests.size() == 1, 3.0)
	d.name = "queued"
	svc.save(d)
	svc._on_signed_out()
	server.release(path)
	await wait_until(func(): return server.events.has("resp " + path), 3.0)
	await wait_seconds(0.2)
	assert_signal_not_emitted(svc, "save_failed")
	assert_false(svc.is_dirty(DECK_ID))
	assert_false(svc.is_saving(DECK_ID))
	svc.retry_save(DECK_ID)
	await wait_seconds(0.1)
	assert_eq(_reqs("PUT", path).size(), 1)


func test_move_to_folder() -> void:
	await _with_list()
	var moved := JsonUtil.parse(_fix("deck_create")) as Dictionary
	moved["folderId"] = "00000000-0000-4000-8000-000000000004"
	server.set_route("/api/decks/" + DECK_ID, 200, JSON.stringify(moved), JSON_H)
	var ok: bool = await svc.move_to_folder(DECK_ID, "00000000-0000-4000-8000-000000000004")
	assert_true(ok)
	var reqs := _reqs("PATCH", "/api/decks/" + DECK_ID)
	assert_eq(reqs.size(), 1)
	assert_eq(_body(reqs[0]), {"folderId": "00000000-0000-4000-8000-000000000004"})
	assert_eq(svc.decks[0].folder_id, "00000000-0000-4000-8000-000000000004")
	# "" = nessuna cartella: il server vuole null.
	ok = await svc.move_to_folder(DECK_ID, "")
	assert_true(ok)
	reqs = _reqs("PATCH", "/api/decks/" + DECK_ID)
	assert_eq(_body(reqs[1]), {"folderId": null})


func test_folder_create_rename_delete() -> void:
	await _with_list()
	server.set_route("/api/folders", 201, _fix("folder_create"), JSON_H)
	var fid: String = await svc.create_folder("Recon sub")
	assert_eq(fid, "00000000-0000-4000-8000-000000000004")
	var post := _reqs("POST", "/api/folders")
	assert_eq(_body(post[0]), {"name": "Recon sub", "parentId": null})
	server.set_route("/api/folders/" + FOLDER_ID, 200, "{}", JSON_H)
	assert_true(await svc.rename_folder(FOLDER_ID, "Renamed"))
	assert_eq(_body(_reqs("PATCH", "/api/folders/" + FOLDER_ID)[0]), {"name": "Renamed"})
	var f: Array = svc.folders.filter(func(x): return x["id"] == FOLDER_ID)
	assert_eq(f[0]["name"], "Renamed")
	server.set_route("/api/folders/" + FOLDER_ID, 204, "")
	assert_true(await svc.delete_folder(FOLDER_ID))
	assert_eq(_reqs("DELETE", "/api/folders/" + FOLDER_ID).size(), 1)
	assert_true(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).is_empty())
	assert_eq(svc.decks[0].folder_id, "", "i deck della cartella eliminata restano senza cartella")


# --- elenco dei deck (Task 16) ---

func test_rename_and_set_format_use_put() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 200, _fix("deck_put"), JSON_H)
	assert_true(await svc.rename(DECK_ID, "Recon deck renamed"))
	var puts := _reqs("PUT", "/api/decks/" + DECK_ID)
	assert_eq(_body(puts[0]), {"name": "Recon deck renamed"})
	assert_eq(svc.decks[0].name, "Recon deck renamed")
	assert_true(await svc.set_format(DECK_ID, "commander", "Commander"))
	puts = _reqs("PUT", "/api/decks/" + DECK_ID)
	assert_eq(_body(puts[1]), {"format": "commander", "formatId": "Commander"})
	assert_true(await svc.set_format(DECK_ID, "constructed", ""))
	puts = _reqs("PUT", "/api/decks/" + DECK_ID)
	assert_eq(_body(puts[2]), {"format": "constructed", "formatId": null}, "No format: formatId null")
	server.set_route("/api/decks/" + DECK_ID, 500, "{\"error\":\"boom\"}", JSON_H)
	assert_false(await svc.rename(DECK_ID, "X"))
	assert_ne(svc.last_error, "")


func test_set_cover_patches() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 200, _fix("deck_patch_cover"), JSON_H)
	var cov := {"cardName": "Lightning Bolt", "setCode": "slc", "collectorNumber": "114"}
	assert_true(await svc.set_cover(DECK_ID, cov))
	var p := _reqs("PATCH", "/api/decks/" + DECK_ID)
	assert_eq(_body(p[0]), {"cover": cov})
	assert_true(svc.decks[0].cover_chosen)
	assert_true(await svc.set_cover(DECK_ID, null))
	p = _reqs("PATCH", "/api/decks/" + DECK_ID)
	assert_eq(_body(p[1]), {"cover": null}, "Automatic")


func test_duplicate_creates_copy_with_site_name() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 200, _fix("deck_detail"), JSON_H)
	var created := JsonUtil.parse(_fix("deck_create")) as Dictionary
	created["id"] = "00000000-0000-4000-8000-000000000009"
	server.set_route("/api/decks", 201, JSON.stringify(created), JSON_H)
	var id: String = await svc.duplicate_deck(DECK_ID)
	assert_eq(id, "00000000-0000-4000-8000-000000000009")
	var post := _body(_reqs("POST", "/api/decks")[0])
	var detail := JsonUtil.parse(_fix("deck_detail")) as Dictionary
	assert_eq(post["name"], str(detail["name"]) + " (copy)")
	assert_eq((post["cards"] as Array).size(), (detail["cards"] as Array).size())
	assert_eq(_copy_name("Elves (copy)", ["Elves (copy)"]), "Elves (copy 2)")
	assert_eq(_copy_name("Elves", ["Elves (copy)", "Elves (copy 2)"]), "Elves (copy 3)")


func _copy_name(n: String, taken: Array) -> String:
	return DecksScript.copy_name(n, taken)


func test_reorder_patches_and_reorders_locally() -> void:
	server.set_route("/api/decks", 200, JSON.stringify([
		{"id": "a", "name": "A", "folderId": null}, {"id": "b", "name": "B", "folderId": "f"},
		{"id": "c", "name": "C", "folderId": null}]), JSON_H)
	server.set_route("/api/folders", 200, "{\"folders\":[{\"id\":\"f\",\"name\":\"F\"}]}", JSON_H)
	await svc.load_list()
	server.set_route("/api/decks/reorder", 200, "{}", JSON_H)
	assert_true(await svc.reorder("", ["c", "a"]))
	assert_eq(_body(_reqs("PATCH", "/api/decks/reorder")[0]), {"folderId": null, "orderedIds": ["c", "a"]})
	var ids := []
	for d in svc.decks:
		ids.append(d.id)
	assert_eq(ids, ["c", "b", "a"])


func test_search_cards() -> void:
	server.set_route("/api/decks/search", 200, _fix("decks_search"), JSON_H)
	var hits: Variant = await svc.search_cards("bolt")
	assert_eq(hits, {DECK_ID: ["Lightning Bolt"]})
	assert_eq(server.requests[-1]["path"], "/api/decks/search?q=bolt")
	server.set_route("/api/decks/search", 500, "{}", JSON_H)
	assert_null(await svc.search_cards("bolt"), "errore: null")


func test_create_folder_inside_and_move_folder() -> void:
	await _with_list()
	server.set_route("/api/folders", 201, _fix("folder_create"), JSON_H)
	var fid: String = await svc.create_folder("Recon sub", FOLDER_ID)
	assert_eq(_body(_reqs("POST", "/api/folders")[0]), {"name": "Recon sub", "parentId": FOLDER_ID})
	assert_eq(fid, "00000000-0000-4000-8000-000000000004")
	server.set_route("/api/folders/" + fid, 200, "{}", JSON_H)
	assert_true(await svc.move_folder(fid, ""))
	assert_eq(_body(_reqs("PATCH", "/api/folders/" + fid)[0]), {"parentId": null})
	var f: Array = svc.folders.filter(func(x): return x["id"] == fid)
	assert_eq(f[0]["parent_id"], "")


## Come il sito (`removeFolder` con la stessa finestra dei deck): la cartella sparisce subito,
## i suoi deck restano senza cartella, il `DELETE` parte dopo `UNDO_SECS`; "Undo" la rimette.
func test_delete_folder_with_undo() -> void:
	await _with_list()
	server.set_route("/api/folders/" + FOLDER_ID, 204, "")
	svc.delete_folder_with_undo(FOLDER_ID)
	assert_true(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).is_empty())
	assert_eq(svc.decks[0].folder_id, "", "deck senza cartella durante l'attesa")
	assert_true(svc.undo_delete_folder(FOLDER_ID))
	assert_eq(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).size(), 1)
	assert_eq(svc.decks[0].folder_id, FOLDER_ID)
	now += svc.UNDO_SECS + 1.0
	await wait_seconds(0.2)
	assert_eq(_reqs("DELETE", "/api/folders/" + FOLDER_ID).size(), 0)
	svc.delete_folder_with_undo(FOLDER_ID)
	await svc.load_list()
	assert_true(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).is_empty(), "load_list non la fa tornare")
	now += svc.UNDO_SECS + 1.0
	await wait_until(func(): return _reqs("DELETE", "/api/folders/" + FOLDER_ID).size() == 1, 3.0)
	assert_false(svc.undo_delete_folder(FOLDER_ID))
	assert_eq(svc.decks[0].folder_id, "")


## Decisione utente: anche la cartella in attesa parte alla chiusura, e non torna nell'elenco.
func test_pending_folder_delete_sent_on_close() -> void:
	await _with_list()
	var path := "/api/folders/" + FOLDER_ID
	server.set_route(path, 204, "")
	var quits := [0]
	svc.quit = func() -> void: quits[0] += 1
	svc.delete_folder_with_undo(FOLDER_ID)
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_until(func(): return quits[0] == 1, 3.0)
	assert_eq(_reqs("DELETE", path).size(), 1)
	assert_true(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).is_empty())
	assert_signal_emitted_with_parameters(svc, "folder_deleted", [FOLDER_ID])


## Un deck con il PUT in volo: alla chiusura il DELETE parte dopo la risposta del PUT, poi si esce.
func test_close_waits_put_then_sends_delete() -> void:
	await _with_list()
	var path := "/api/decks/" + DECK_ID
	server.set_route_seq(path, [
		{"status": 200, "body": _fix("deck_put"), "headers": JSON_H},
		{"status": 204, "body": "", "headers": []}])
	server.held[path] = true
	var quits := [0]
	svc.quit = func() -> void: quits[0] += 1
	var d := _detail()
	d.name = "last edit"
	svc.save(d)
	await wait_until(func(): return _reqs("PUT", path).size() == 1, 3.0)
	svc.delete_with_undo(DECK_ID)
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_seconds(0.2)
	assert_eq(_reqs("DELETE", path).size(), 0, "aspetta il PUT")
	server.release(path)
	await wait_until(func(): return quits[0] == 1, 3.0)
	assert_eq(_reqs("DELETE", path).size(), 1)
	assert_signal_emitted_with_parameters(svc, "deck_deleted", [DECK_ID])


## I6: lasciando Decks le eliminazioni in attesa partono subito, come lo smontaggio della pagina.
func test_flush_pending_deletes_sends_now() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 204, "")
	server.set_route("/api/folders/" + FOLDER_ID, 204, "")
	svc.delete_with_undo(DECK_ID)
	svc.delete_folder_with_undo(FOLDER_ID)
	svc.flush_pending_deletes()
	await wait_until(func(): return get_signal_emit_count(svc, "deck_deleted") == 1, 3.0)
	assert_eq(_reqs("DELETE", "/api/decks/" + DECK_ID).size(), 1)
	assert_eq(_reqs("DELETE", "/api/folders/" + FOLDER_ID).size(), 1)
	assert_false(svc.undo_delete(DECK_ID))
	now += svc.UNDO_SECS + 1.0
	await wait_seconds(0.2)
	assert_eq(_reqs("DELETE", "/api/decks/" + DECK_ID).size(), 1, "una volta sola")


## I1b: all'uscita dall'account le eliminazioni partono con il client di `leaving` (jar di chi
## esce), prima di `signed_out`; gli esiti si scartano.
func test_leaving_sends_pending_deletes_with_old_jar() -> void:
	await _with_list()
	server.set_route("/api/decks/" + DECK_ID, 204, "")
	server.set_route("/api/folders/" + FOLDER_ID, 204, "")
	var old := ApiClient.new()
	old.base_url = server.url()
	old.jar.store_from_headers(server.url("/"), PackedStringArray(["Set-Cookie: sid=old; Path=/"]))
	add_child_autofree(old)
	svc.delete_with_undo(DECK_ID)
	svc.delete_folder_with_undo(FOLDER_ID)
	svc._on_leaving(old)
	svc._on_signed_out()
	await wait_until(func(): return _reqs("DELETE", "/api/folders/" + FOLDER_ID).size() == 1 \
			and _reqs("DELETE", "/api/decks/" + DECK_ID).size() == 1, 3.0)
	assert_eq(_reqs("DELETE", "/api/decks/" + DECK_ID)[0]["headers"].get("cookie"), "sid=old")
	assert_eq(_reqs("DELETE", "/api/folders/" + FOLDER_ID)[0]["headers"].get("cookie"), "sid=old")
	await wait_seconds(0.2)
	assert_eq(svc.decks.size(), 0)
	assert_eq(svc._deletes_in_flight, 0)


## I5: dopo un PUT riuscito con altre modifiche in coda, il successivo aspetta un nuovo ritardo
## di 500 ms (come il sito), e le modifiche di quell'intervallo diventano un solo PUT.
func test_queued_put_waits_requeue_delay() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 200, _fix("deck_put"), JSON_H)
	server.held[path] = true
	var d := _detail()
	d.name = "v1"
	svc.save(d)
	await wait_until(func(): return _reqs("PUT", path).size() == 1, 3.0)
	d.name = "v2"
	svc.save(d)
	server.release(path)
	await wait_until(func(): return get_signal_emit_count(svc, "put_saved") == 1, 3.0)
	var t0 := Time.get_ticks_msec()
	d.name = "v3"
	svc.save(d)
	assert_true(svc.is_saving(DECK_ID), "in attesa del ritardo")
	await wait_until(func(): return _reqs("PUT", path).size() == 2, 3.0)
	assert_gt(Time.get_ticks_msec() - t0, 350, "non subito")
	assert_eq(_body(_reqs("PUT", path)[1])["name"], "v3", "una sola richiesta con l'ultima versione")
	await wait_until(func(): return not svc.is_dirty(DECK_ID), 3.0)
	assert_eq(_reqs("PUT", path).size(), 2)


## Alla chiusura il PUT in coda non aspetta il ritardo.
func test_close_skips_requeue_delay() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route(path, 200, _fix("deck_put"), JSON_H)
	server.held[path] = true
	var quits := [0]
	svc.quit = func() -> void: quits[0] += 1
	svc.requeue_delay = 5.0
	var d := _detail()
	d.name = "v1"
	svc.save(d)
	await wait_until(func(): return _reqs("PUT", path).size() == 1, 3.0)
	d.name = "v2"
	svc.save(d)
	server.release(path)
	await wait_until(func(): return get_signal_emit_count(svc, "put_saved") == 1, 3.0)
	svc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await wait_until(func(): return quits[0] == 1, 3.0)
	assert_eq(_reqs("PUT", path).size(), 2)
	assert_false(svc.is_dirty(DECK_ID))


# --- fix round 1 ---

## Ogni load_list con una cartella in attesa non aggiunge di nuovo lo stesso deck a quelli da
## rimettere (prima confrontava un id con dei dizionari).
func test_load_list_with_pending_folder_records_deck_once() -> void:
	await _with_list()
	svc.delete_folder_with_undo(FOLDER_ID)
	await svc.load_list()
	await svc.load_list()
	assert_eq((svc._folder_deleting[FOLDER_ID]["decks"] as Array).size(), 1)
	assert_true(svc.undo_delete_folder(FOLDER_ID))
	assert_eq(svc.decks[0].folder_id, FOLDER_ID)


## Come `_gone` dei deck: con il DELETE della cartella in volo un load_list non la fa tornare;
## se il DELETE fallisce torna, con `folder_delete_failed`.
func test_folder_delete_in_flight_and_failure() -> void:
	await _with_list()
	var path := "/api/folders/" + FOLDER_ID
	server.set_route(path, 500, "{\"error\":\"boom\"}", JSON_H)
	server.held[path] = true
	svc.delete_folder_with_undo(FOLDER_ID)
	now += svc.UNDO_SECS + 1.0
	await wait_until(func(): return _reqs("DELETE", path).size() == 1, 3.0)
	await svc.load_list()
	assert_true(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).is_empty(), "in volo: resta fuori")
	assert_eq(svc.decks[0].folder_id, "")
	server.release(path)
	await wait_until(func(): return get_signal_emit_count(svc, "folder_delete_failed") == 1, 3.0)
	assert_eq(svc.folders.filter(func(x): return x["id"] == FOLDER_ID).size(), 1)
	assert_eq(svc.decks[0].folder_id, FOLDER_ID)
	assert_signal_not_emitted(svc, "folder_deleted")


## Rinomina con un salvataggio in volo: aspetta il PUT dell'editor; un Retry dopo un errore
## manda il nome nuovo, non quello vecchio.
func test_rename_waits_for_save_and_updates_pending_save() -> void:
	server.set_route("/api/decks/" + DECK_ID, 200, _fix("deck_detail"), JSON_H)
	var d: Deck = await svc.fetch(DECK_ID)
	var path := "/api/decks/" + DECK_ID
	server.set_route_seq(path, [
		{"status": 500, "body": "{\"error\":\"boom\"}", "headers": JSON_H},
		{"status": 200, "body": _fix("deck_put"), "headers": JSON_H}])
	server.held[path] = true
	d.name = "edited"
	d.format_id = "Modern"
	svc.save(d)
	await wait_until(func(): return _reqs("PUT", path).size() == 1, 3.0)
	var done := [false]
	var go := func() -> void:
		done[0] = await svc.rename(DECK_ID, "Renamed")
	go.call()
	await wait_seconds(0.2)
	assert_eq(_reqs("PUT", path).size(), 1, "il PUT della rinomina aspetta quello in volo")
	server.release(path)
	await wait_until(func(): return _reqs("PUT", path).size() == 2, 3.0)
	await wait_seconds(0.1)
	assert_eq(_body(_reqs("PUT", path)[1]), {"name": "Renamed"})
	assert_true(done[0])
	assert_true(svc.is_dirty(DECK_ID), "il salvataggio fallito resta da ritentare")
	svc.retry_save(DECK_ID)
	await wait_until(func(): return _reqs("PUT", path).size() == 3, 3.0)
	var retry := _body(_reqs("PUT", path)[2])
	assert_false(retry.get("name") == "edited", "il Retry non rimanda il nome vecchio")
	assert_eq(retry.get("formatId"), "Modern", "il resto della modifica parte")


## Task 17, review: un PUT riuscito con un altro in coda aggiorna subito la versione nota del
## server (`put_saved`, `server_fields`); il secondo fallisce e resta "non salvato".
func test_put_saved_updates_server_fields_before_queue_drains() -> void:
	var path := "/api/decks/" + DECK_ID
	server.set_route_seq(path, [
		{"status": 200, "body": _fix("deck_put"), "headers": JSON_H},
		{"status": 500, "body": "{\"error\":\"Server error\"}", "headers": JSON_H}])
	server.held[path] = true
	var d := _detail()
	d.name = "A"
	svc.save(d)
	await wait_until(func(): return server.requests.size() == 1, 3.0)
	d.name = "B"
	svc.save(d)
	server.release(path)
	await wait_until(func(): return svc.has_failed(DECK_ID), 3.0)
	assert_signal_emit_count(svc, "put_saved", 1)
	assert_signal_not_emitted(svc, "deck_saved")
	assert_eq(svc.server_fields(DECK_ID)["name"], "A")
	assert_string_contains(svc.failed_message(DECK_ID), "Server error")
	assert_true(svc.is_dirty(DECK_ID))
	svc.retry_save(DECK_ID)
	assert_false(svc.has_failed(DECK_ID))
	assert_eq(svc.failed_message(DECK_ID), "")


## Task 18: catalogo dei formati (`GET /api/forge/formats`) riletto solo dopo 5 minuti, una
## richiesta alla volta.
func test_format_catalog_cached() -> void:
	server.set_route("/api/forge/formats", 200, JSON.stringify([{"id": "Premodern", "displayName": "Premodern"},
		{"id": "Pauper", "displayName": "Pauper"}]), JSON_H)
	assert_eq(svc.formats_known(), [])
	var a: Array = await svc.format_catalog()
	assert_eq(a.size(), 2)
	assert_eq(svc.formats_known().size(), 2)
	await svc.format_catalog()
	assert_eq(_reqs("GET", "/api/forge/formats").size(), 1, "in cache")
	now += 301.0
	await svc.format_catalog()
	assert_eq(_reqs("GET", "/api/forge/formats").size(), 2, "dopo 5 minuti si rilegge")
	assert_signal_emitted(svc, "formats_changed")


## Task 18: legalità dell'elenco, `{pending, verdicts}`; stessa chiave entro un minuto dalla cache,
## `force` la rilegge.
func test_library_legality() -> void:
	server.set_route("/api/decks/legality", 200, JSON.stringify({"pending": 1,
		"verdicts": {"d1": {"legal": false, "issues": 3}, "d2": {"legal": true, "issues": 0}}}), JSON_H)
	var v: Variant = await svc.library_legality("k1")
	assert_eq(v, {"pending": 1, "verdicts": {"d1": {"legal": false, "issues": 3}, "d2": {"legal": true, "issues": 0}}})
	await svc.library_legality("k1")
	assert_eq(_reqs("GET", "/api/decks/legality").size(), 1, "stessa chiave: dalla cache")
	await svc.library_legality("k1", true)
	assert_eq(_reqs("GET", "/api/decks/legality").size(), 2, "force: si rilegge")
	await svc.library_legality("k2")
	assert_eq(_reqs("GET", "/api/decks/legality").size(), 3, "chiave nuova: si rilegge")
	server.set_route("/api/decks/legality", 500, "{}", JSON_H)
	assert_null(await svc.library_legality("k3"))
