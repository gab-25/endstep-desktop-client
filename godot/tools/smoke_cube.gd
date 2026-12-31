extends SceneTree
## Prova dal vivo della fase 4, progetto C: cube attraverso i servizi veri del client (`Session`,
## `Cubes`, `TableService`, `Draft`, `Lobby`): creazione, nome, carte, cartella, riordino, import da
## Cube Cobra, draft privato dal cube importato con 7 bot (tre scelte e uscita), eliminazione.
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s res://tools/smoke_cube.gd [-- <id Cube Cobra>]
## Stampa `OK <n> <descrizione>` per passo e `FAIL <n> <errore>` al primo errore (esce con 1).
##
## Stesse regole degli altri strumenti dal vivo: solo un account ospite creato da questo strumento
## (cookie jar in tools/smoke_cube/guest.jar, mai tools/xdg), solo tavoli privati, richieste in
## sequenza con pause, mai la coda pubblica. Pulizia sempre: draft lasciato, tavolo chiuso, cube e
## cartelle eliminati. Esce con 0 solo se alla fine non resta nulla di aperto.

const DIR := "res://../tools/smoke_cube"
const TOTAL_TIMEOUT := 1200.0
const CLEANUP_SECS := 60.0
const PAUSE := 0.4
const DEFAULT_CC := "thepaupercube"
const NAMES := ["Lightning Bolt", "Counterspell", "Llanowar Elves", "Dark Ritual", "Swords to Plowshares",
	"Ponder", "Brainstorm", "Giant Growth", "Duress", "Shock"]

var _elapsed := 0.0
var _done := false
var _failed := false
var _cleaning := false
var _step := 0
var _s: Node
var _lobby: Node
var _draft: Node
var _cubes: Node
var _dir := ""
var _log: FileAccess = null
var _table: TableService = null
var _draft_id := ""
var _match_ids: Array = []
var _deck_ids: Array = []
var _msgs: Array = []
var _t0 := 0


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if not _done and not _cleaning and _elapsed >= TOTAL_TIMEOUT:
		print("FAIL %d timeout complessivo" % _step)
		_failed = true
		_cleanup_and_quit.call_deferred()
	if not _done and _elapsed >= TOTAL_TIMEOUT + CLEANUP_SECS:
		print("pulizia interrotta: scadenza")
		_done = true
		quit(1)
	return false


func _run() -> void:
	_s = root.get_node_or_null("Session")
	_lobby = root.get_node_or_null("Lobby")
	_draft = root.get_node_or_null("Draft")
	_cubes = root.get_node_or_null("Cubes")
	if _s == null or _lobby == null or _draft == null or _cubes == null:
		print("FAIL 0 autoload assenti")
		quit(1)
		return
	# In headless la finestra risulta ridotta a icona: Lobby non rileggerebbe nulla.
	_lobby.hidden = func() -> bool: return false
	_dir = ProjectSettings.globalize_path(DIR).simplify_path()
	DirAccess.make_dir_recursive_absolute(_dir)
	_s.jar_path = _dir.path_join("guest.jar")
	var args := OS.get_cmdline_user_args()
	var cc: String = args[0] if not args.is_empty() else DEFAULT_CC
	_step = 1
	if not await _guest():
		await _cleanup_and_quit()
		return
	await _leftovers()
	await _cube_leftovers()
	await _flow(cc)
	await _cleanup_and_quit()


func _ok(msg: String) -> void:
	print("OK %d %s (%.0f s)" % [_step, msg, _elapsed])


func _rec(_kind: String, _data: Dictionary) -> void:
	pass


func _redact(v: Variant) -> Variant:
	return v


func _concede(match_id: String) -> void:
	var env := Messages.game_action(match_id, {"type": "CONCEDE_MATCH"})
	_s.socket.send(env["type"], env["payload"])


func _on_msg(t: String, p: Dictionary) -> void:
	_msgs.append({"type": t, "payload": p})


func _req(method: int, path: String, body: Variant = null, cell := false) -> ApiResult:
	await _sleep(PAUSE)
	var r: ApiResult
	if cell:
		r = await _s.cell_api.request(method, path, body)
	else:
		r = await _s.api.request(method, "/api" + path, body)
	_rec("rest", {"method": ["GET", "HEAD", "POST", "PUT", "DELETE", "OPTIONS", "TRACE", "CONNECT", "PATCH"][method],
		"path": path, "body": body, "status": r.status, "data": r.data})
	return r


func _guest() -> bool:
	var reused := false
	if FileAccess.file_exists(_s.jar_path):
		var probe := ApiClient.from_config(ClientConfig.load_config())
		root.add_child(probe)
		probe.jar = CookieJar.load(_s.jar_path)
		var me := await probe.request(HTTPClient.METHOD_GET, "/api/auth/me")
		probe.queue_free()
		if me.status == 200 and me.data is Dictionary and me.data.get("user") is Dictionary \
				and BotMatch.is_guest(me.data["user"]):
			reused = await _s.restore()
		else:
			DirAccess.remove_absolute(_s.jar_path)
	if not reused:
		var res: LoginResult = await _s.login_guest()
		if not res.ok:
			return await _fail("login ospite: " + res.message)
	if not BotMatch.is_guest(_s.user):
		return await _fail("l'account non risulta un ospite: stop")
	if not await _wait(func() -> bool: return _s.socket != null and _s.socket.state == "ready" \
			and _s.cell_api.is_ready(), 25.0):
		return await _fail("socket principale non pronto")
	_s.socket.message.connect(_on_msg)
	print("OK ospite %s (%s)" % [_s.user.get("username", "?"), "riusato" if reused else "creato"])
	return true


func _leftovers() -> void:
	var d := await _req(HTTPClient.METHOD_GET, "/drafts/active")
	if d.data is Array:
		for e in d.data:
			var id := str(e.get("draftId", e.get("id", ""))) if e is Dictionary else ""
			if id != "":
				await _req(HTTPClient.METHOD_POST, "/drafts/%s/leave" % id, null, true)
	var m := await _req(HTTPClient.METHOD_GET, "/matches/active")
	if m.data is Array:
		for e in m.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				_concede(str(e["id"]))
				await _sleep(3.0)
	var l := await _req(HTTPClient.METHOD_GET, "/lobbies/mine")
	if l.data is Array:
		for e in l.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				await _req(HTTPClient.METHOD_DELETE, "/lobbies/" + str(e["id"]), null, true)



# --- flusso --------------------------------------------------------------------------------------


func _cube_leftovers() -> void:
	var c := await _req(HTTPClient.METHOD_GET, "/cubes")
	if c.data is Array:
		for e in c.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				await _req(HTTPClient.METHOD_DELETE, "/cubes/" + str(e["id"]))
	var f := await _req(HTTPClient.METHOD_GET, "/cube-folders")
	if f.data is Dictionary and f.data.get("folders") is Array:
		for e in f.data["folders"]:
			if e is Dictionary and str(e.get("id", "")) != "":
				await _req(HTTPClient.METHOD_DELETE, "/cube-folders/" + str(e["id"]))


# --- flusso --------------------------------------------------------------------------------------

func _flow(cc: String) -> bool:
	_step = 2
	var id: String = await _cubes.create_cube()
	if id == "":
		return await _fail("create_cube: " + str(_cubes.last_error))
	if not await _cubes.rename(id, "smoke cube"):
		return await _fail("rename: " + str(_cubes.last_error))
	var d: Deck = await _cubes.fetch(id)
	if d == null:
		return await _fail("fetch: " + str(_cubes.last_error))
	for n in NAMES:
		d.main.append(DeckCard.from_dict({"name": n, "quantity": 4}))
	_cubes.save(d)
	if not await _wait(func() -> bool: return not _cubes.is_dirty(id), 30.0):
		return await _fail("salvataggio delle carte non concluso: " + str(_cubes.failed_message(id)))
	var back: Deck = await _cubes.fetch(id)
	if back == null or back.count("main") != 40 or back.name != "smoke cube":
		return await _fail("verifica: %s carte, nome %s" % [back.count("main") if back != null else -1, back.name if back != null else "?"])
	_ok("cube creato, rinominato e con 40 carte (%s)" % id)
	_step = 3
	var fid: String = await _cubes.create_folder("smoke folder")
	if fid == "":
		return await _fail("create_folder: " + str(_cubes.last_error))
	if not await _cubes.move_to_folder(id, fid):
		return await _fail("move_to_folder: " + str(_cubes.last_error))
	if not await _cubes.reorder(fid, [id]):
		return await _fail("reorder: " + str(_cubes.last_error))
	if not await _cubes.load_list():
		return await _fail("load_list: " + str(_cubes.last_error))
	var moved: bool = _cubes.decks.any(func(x: Deck) -> bool: return x.id == id and x.folder_id == fid)
	_ok("cartella, spostamento e riordino (spostato: %s)" % moved)
	if not moved:
		return await _fail("il cube non risulta nella cartella")
	_step = 4
	var imp: Dictionary = await _cubes.import_cubecobra(cc)
	if not imp["ok"]:
		print("SKIP %d import da Cube Cobra rifiutato: %s (niente draft dal cube)" % [_step, imp["error"]])
		return true
	var cid: String = await _cubes.create_cube_from(imp["cube"])
	if cid == "":
		return await _fail("create_cube_from: " + str(_cubes.last_error))
	var imported: Deck = await _cubes.fetch(cid)
	if imported == null:
		return await _fail("fetch del cube importato: " + str(_cubes.last_error))
	_ok("import da Cube Cobra: %s, %d carte, provenienza %s" % [imported.name, imported.count("main"), imported.raw.get("source")])
	_step = 5
	return await _cube_draft(cid, imported.name)


func _cube_draft(cid: String, cube_name: String) -> bool:
	_table = TableService.new()
	root.add_child(_table)
	var cfg: Dictionary = TableMemory.config_for("draft", {})
	if not await _table.create("draft", "%s draft" % cube_name, true, cfg):
		return await _fail("TableService.create: " + _table.last_error)
	if not await _table.update(LimitedCore.pack_source_body("cube", [], 3, false, cid)):
		return await _fail("fonte cube: " + _table.last_error)
	var seats := []
	for i in 7:
		seats.append({"id": "bot-" + Messages.uuid_v4()})
	if not await _table.update({"botSeats": seats}):
		return await _fail("bot: " + _table.last_error)
	_table.draft_started.connect(func(lid: String, _d: String) -> void: _draft.begin(lid))
	if not await _table.start_draft():
		return await _fail("start_draft: " + _table.last_error)
	_ok("draft dal cube avviato (fonte %s)" % str(_table.table.config.get("packSource", "?")))
	var picks := 0
	while picks < 3:
		if not await _wait(func() -> bool: return not _draft.state.is_empty() \
				and not (_draft.state["pack"] as Array).is_empty() and not _draft.picking, 60.0):
			return await _fail("nessun pacchetto dopo %d scelte (%s)" % [picks, _draft.last_error])
		_draft_id = _draft.draft_id
		var card: String = _draft.state["pack"][0]
		if not await _draft.pick(card):
			return await _fail("pick: " + _draft.last_error)
		picks += 1
		await _sleep(PAUSE)
	_ok("tre scelte dal cube (prima: %s)" % _draft.state["picks"][0])
	if not await _draft.leave():
		return await _fail("leave: " + _draft.last_error)
	_draft_id = ""
	_ok("draft lasciato")
	return true


func _close_round() -> void:
	if _draft_id != "":
		await _req(HTTPClient.METHOD_POST, "/drafts/%s/leave" % _draft_id, null, true)
		_draft_id = ""
	if _table != null and _table.table != null and not _table.is_closed:
		_table.leave()
		await _wait(func() -> bool: return _table.is_closed, 10.0, true)
	if _table != null:
		_table.queue_free()
		_table = null
	await _sleep(3.0)


func _cleanup_and_quit() -> void:
	if _cleaning:
		return
	_cleaning = true
	_step = 6
	await _close_round()
	# Eliminazioni come l'elenco: con annulla, inviate subito.
	for d in (_cubes.decks as Array).duplicate():
		_cubes.delete_with_undo(d.id)
	for f in (_cubes.folders as Array).duplicate():
		_cubes.delete_folder_with_undo(f["id"])
	_cubes.flush_pending_deletes()
	await _sleep(3.0)
	await _leftovers()
	await _cube_leftovers()
	_step = 7
	var live := await _req(HTTPClient.METHOD_GET, "/me/live")
	var c := await _req(HTTPClient.METHOD_GET, "/cubes")
	var f := await _req(HTTPClient.METHOD_GET, "/cube-folders")
	var dk := await _req(HTTPClient.METHOD_GET, "/decks")
	var left := []
	var d: Dictionary = live.data if live.data is Dictionary else {}
	for k in ["lobbies", "drafts", "matches"]:
		if d.get(k) is Array and not (d[k] as Array).is_empty():
			left.append("%s %d" % [k, (d[k] as Array).size()])
	if not (c.data is Array and (c.data as Array).is_empty()):
		left.append("cube")
	if not (f.data is Dictionary and (f.data.get("folders", []) as Array).is_empty()):
		left.append("cartelle")
	if not (dk.data is Array and (dk.data as Array).is_empty()):
		left.append("deck")
	print("FINE: %s" % ("nulla di aperto" if left.is_empty() else "RESTI: " + ", ".join(left)))
	if _s.socket != null:
		_s.socket.close()
	_done = true
	quit(0 if left.is_empty() and not _failed else 1)


func _sleep(secs: float) -> void:
	await create_timer(secs).timeout


func _wait(cond: Callable, timeout: float, cleanup := false) -> bool:
	var limit := _elapsed + timeout
	var hard := TOTAL_TIMEOUT + CLEANUP_SECS - 1.0 if cleanup or _cleaning else TOTAL_TIMEOUT
	limit = minf(limit, hard)
	while _elapsed < limit:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _fail(err: String) -> bool:
	if _cleaning:
		return false
	_failed = true
	print("FAIL %d %s" % [_step, Redact.text(err)])
	return false
