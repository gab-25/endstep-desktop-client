extends SceneTree
## Osservazione dal vivo dei cube (fase 4, progetto C): registra le chiamate dei cube e delle
## cartelle e un import da Cube Cobra, per la mappa delle API e le fixture dei test.
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s res://tools/recon_cube.gd [-- <id Cube Cobra>]
##
## Stesse regole di recon_draft.gd: solo un account ospite creato da questo strumento (cookie jar
## in tools/recon_cube/guest.jar, mai tools/xdg), richieste in sequenza con pause. Pulizia sempre:
## cube e cartelle eliminati. Le risposte vanno in tools/recon_cube/ (registro grezzo con i segreti
## oscurati e una risposta per file in tools/recon_cube/fx/). Esce con 0 solo se alla fine non resta
## nulla; con 2 se l'ospite non può creare cube (si chiede all'utente come procedere).

const DIR := "res://../tools/recon_cube"
const TOTAL_TIMEOUT := 600.0
const CLEANUP_SECS := 60.0
const PAUSE := 0.4
const DEFAULT_CC := "thepaupercube"

var _elapsed := 0.0
var _done := false
var _failed := false
var _stop := false
var _cleaning := false
var _s: Node
var _dir := ""
var _log: FileAccess
var _msgs: Array = []
var _cube_ids: Array = []
var _folder_ids: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if not _done and not _cleaning and _elapsed >= TOTAL_TIMEOUT:
		print("FAIL timeout complessivo")
		_failed = true
		_cleanup_and_quit.call_deferred()
	if not _done and _elapsed >= TOTAL_TIMEOUT + CLEANUP_SECS:
		print("pulizia interrotta: scadenza")
		_done = true
		quit(1)
	return false


func _run() -> void:
	_s = root.get_node_or_null("Session")
	if _s == null:
		print("FAIL autoload Session assente")
		quit(1)
		return
	_dir = ProjectSettings.globalize_path(DIR).simplify_path()
	DirAccess.make_dir_recursive_absolute(_dir.path_join("fx"))
	_s.jar_path = _dir.path_join("guest.jar")
	var args := OS.get_cmdline_user_args()
	var cc := args[0] if not args.is_empty() else DEFAULT_CC
	if not await _guest():
		await _cleanup_and_quit()
		return
	_open_log("cube")
	await _leftovers()
	if not await _cubes(cc):
		_failed = true
	await _cleanup_and_quit()


## Salva una risposta in fx/<name>.json ({request?, status, response}).
func _fx(name: String, r: ApiResult, request: Variant = null) -> void:
	var d := {"status": r.status, "response": _redact(r.data)}
	if request != null:
		d["request"] = request
	var f := FileAccess.open(_dir.path_join("fx/%s.json" % name), FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "  "))
	f.close()


func _leftovers() -> void:
	var c := await _req(HTTPClient.METHOD_GET, "/cubes")
	if c.data is Array:
		for e in c.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				await _req(HTTPClient.METHOD_DELETE, "/cubes/" + str(e["id"]))
	var f := await _req(HTTPClient.METHOD_GET, "/cube-folders")
	for e in _folders(f.data):
		if e is Dictionary and str(e.get("id", "")) != "":
			await _req(HTTPClient.METHOD_DELETE, "/cube-folders/" + str(e["id"]))


## Cartelle da `GET /cube-folders` (`{folders, rootCubeCount}`).
static func _folders(data: Variant) -> Array:
	return data["folders"] if data is Dictionary and data.get("folders") is Array else []


func _cubes(cc: String) -> bool:
	var l0 := await _req(HTTPClient.METHOD_GET, "/cubes")
	_fx("cubes_list_empty", l0)
	print("OK GET /cubes %d %s" % [l0.status, JSON.stringify(l0.data).left(200)])
	var body := {"name": "Untitled Cube", "cards": [], "source": "manual"}
	var cr := await _req(HTTPClient.METHOD_POST, "/cubes", body)
	_fx("cube_create", cr, body)
	if not cr.ok:
		print("STOP: l'ospite non può creare cube (%d %s)" % [cr.status, JSON.stringify(cr.data)])
		_stop = true
		return false
	var id := str(cr.data.get("id", "")) if cr.data is Dictionary else ""
	if id == "":
		return await _fail("POST /cubes senza id: " + JSON.stringify(cr.data))
	_cube_ids.append(id)
	print("OK cube creato %s: %s" % [id, JSON.stringify(cr.data).left(300)])
	var dt := await _req(HTTPClient.METHOD_GET, "/cubes/" + id)
	_fx("cube_detail", dt)
	print("OK dettaglio %d %s" % [dt.status, JSON.stringify(dt.data).left(300)])
	var pn := {"name": "recon cube"}
	var p1 := await _req(HTTPClient.METHOD_PATCH, "/cubes/" + id, pn)
	_fx("cube_patch_name", p1, pn)
	print("OK PATCH nome %d" % p1.status)
	var pc := {"cards": [{"name": "Lightning Bolt", "count": 1}, {"name": "Counterspell", "count": 1}]}
	var p2 := await _req(HTTPClient.METHOD_PATCH, "/cubes/" + id, pc)
	_fx("cube_patch_cards", p2, pc)
	print("OK PATCH carte %d %s" % [p2.status, JSON.stringify(p2.data).left(300)])
	var fl := await _req(HTTPClient.METHOD_GET, "/cube-folders")
	_fx("cube_folders", fl)
	var fb := {"name": "recon folder", "parentId": null}
	var fc := await _req(HTTPClient.METHOD_POST, "/cube-folders", fb)
	_fx("cube_folder_create", fc, fb)
	var fid := str(fc.data.get("id", "")) if fc.data is Dictionary else ""
	if fid != "":
		_folder_ids.append(fid)
	print("OK cartella %d %s" % [fc.status, JSON.stringify(fc.data).left(200)])
	var mb := {"folderId": fid}
	var mv := await _req(HTTPClient.METHOD_PATCH, "/cubes/" + id, mb)
	_fx("cube_move", mv, mb)
	print("OK spostato %d" % mv.status)
	var rb := {"folderId": fid, "orderedIds": [id]}
	var ro := await _req(HTTPClient.METHOD_PATCH, "/cubes/reorder", rb)
	_fx("cube_reorder", ro, rb)
	print("OK riordino %d %s" % [ro.status, JSON.stringify(ro.data).left(200)])
	var se := await _req(HTTPClient.METHOD_GET, "/cubes/search?q=bolt")
	_fx("cube_search", se)
	print("OK ricerca %d %s" % [se.status, JSON.stringify(se.data).left(300)])
	var ib := {"url": "https://cubecobra.com/cube/overview/" + cc}
	var im := await _req(HTTPClient.METHOD_POST, "/cubes/import-cubecobra", ib)
	if not im.ok and im.status >= 400 and im.status < 500:
		print("OK import con url rifiutato %d %s: provo con id" % [im.status, JSON.stringify(im.data).left(200)])
		ib = {"id": cc}
		im = await _req(HTTPClient.METHOD_POST, "/cubes/import-cubecobra", ib)
	_fx("cube_import_cubecobra", im, ib)
	print("OK import %s → %d %s" % [JSON.stringify(ib), im.status, JSON.stringify(im.data).left(400)])
	if im.ok and im.data is Dictionary and str(im.data.get("id", "")) != "" and str(im.data["id"]) != id:
		_cube_ids.append(str(im.data["id"]))
	var l1 := await _req(HTTPClient.METHOD_GET, "/cubes")
	_fx("cubes_list", l1)
	if l1.data is Array:
		for e in l1.data:
			if e is Dictionary and not str(e.get("id", "")) in _cube_ids:
				_cube_ids.append(str(e["id"]))
	print("OK elenco %d %s" % [l1.status, JSON.stringify(l1.data).left(400)])
	var de := await _req(HTTPClient.METHOD_DELETE, "/cubes/" + id)
	_fx("cube_delete", de)
	print("OK eliminato %d" % de.status)
	_cube_ids.erase(id)
	return true


func _cleanup_and_quit() -> void:
	if _cleaning:
		return
	_cleaning = true
	for id in _cube_ids:
		await _req(HTTPClient.METHOD_DELETE, "/cubes/" + str(id))
	for id in _folder_ids:
		await _req(HTTPClient.METHOD_DELETE, "/cube-folders/" + str(id))
	await _leftovers()
	var c := await _req(HTTPClient.METHOD_GET, "/cubes")
	var f := await _req(HTTPClient.METHOD_GET, "/cube-folders")
	var left := []
	if not (c.data is Array and (c.data as Array).is_empty()):
		left.append("cube %s" % ((c.data as Array).size() if c.data is Array else c.status))
	if not (f.data is Dictionary and _folders(f.data).is_empty()):
		left.append("cartelle %s" % (_folders(f.data).size() if f.data is Dictionary else f.status))
	print("FINE: %s" % ("nulla di aperto" if left.is_empty() else "RESTI: " + ", ".join(left)))
	if _log != null:
		_log.close()
	if _s.socket != null:
		_s.socket.close()
	_done = true
	quit(2 if _stop else (0 if left.is_empty() and not _failed else 1))


func _open_log(mode: String) -> void:
	if _log != null:
		_log.close()
	_log = FileAccess.open(_dir.path_join(mode + ".jsonl"), FileAccess.WRITE)
	print("registro: %s.jsonl" % mode)


func _rec(kind: String, data: Dictionary) -> void:
	data["kind"] = kind
	data["t"] = snappedf(_elapsed, 0.01)
	if _log != null:
		_log.store_line(JSON.stringify(_redact(data)))
		_log.flush()


func _redact(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = "<redacted>" if Redact.secret_keys().has(str(k).to_lower()) else _redact(v[k])
		return out
	if v is Array:
		return (v as Array).map(func(x: Variant) -> Variant: return _redact(x))
	return v


## Richiesta registrata: `cell` true per le rotte del tavolo, del draft e della partita.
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


func _on_msg(t: String, p: Dictionary) -> void:
	_msgs.append({"type": t, "payload": p})
	if t in ["PING", "PONG"]:
		return
	_rec("ws", {"type": t, "payload": p})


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
	print("FAIL " + Redact.text(err))
	_rec("fail", {"error": err})
	return false
