extends SceneTree
## Prova dal vivo della fase 4, progetto B: draft e sealed attraverso i servizi veri del client
## (`Session`, `Lobby`, `TableService`, `Draft`, `LimitedCore`) e la schermata di costruzione
## (`LimitedBuildScreen`), fino al deck salvato nella libreria.
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s res://tools/smoke_draft.gd
## Stampa `OK <n> <descrizione>` per passo e `FAIL <n> <errore>` al primo errore (esce con 1).
##
## Stesse regole di smoke_lobby.gd: solo un account ospite creato da questo strumento (cookie jar in
## tools/smoke_draft/guest.jar, mai tools/xdg), solo tavoli privati con 7 bot, richieste in
## sequenza con pause, mai la coda pubblica. Pulizia sempre: draft lasciato, tavoli chiusi, deck
## eliminati. Esce con 0 solo se alla fine non resta nulla di aperto.

const DIR := "res://../tools/smoke_draft"
const TOTAL_TIMEOUT := 1200.0
const CLEANUP_SECS := 60.0
const PAUSE := 0.4

var _elapsed := 0.0
var _done := false
var _failed := false
var _cleaning := false
var _step := 0
var _s: Node
var _lobby: Node
var _draft: Node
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
	if _s == null or _lobby == null or _draft == null:
		print("FAIL 0 autoload assenti")
		quit(1)
		return
	# In headless la finestra risulta ridotta a icona: Lobby non rileggerebbe nulla (come smoke_lobby).
	_lobby.hidden = func() -> bool: return false
	_dir = ProjectSettings.globalize_path(DIR).simplify_path()
	DirAccess.make_dir_recursive_absolute(_dir)
	_s.jar_path = _dir.path_join("guest.jar")
	_step = 1
	if not await _guest():
		await _cleanup_and_quit()
		return
	await _leftovers()
	for kind in ["draft", "sealed"]:
		if not await _flow(kind):
			break
		await _close_round()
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

func _flow(kind: String) -> bool:
	var sealed := kind == "sealed"
	_step = 6 if sealed else 2
	_table = TableService.new()
	root.add_child(_table)
	if not await _table.create(kind, "smoke " + kind, true):
		return await _fail("TableService.create(%s): %s" % [kind, _table.last_error])
	var seats := []
	for i in 7:
		seats.append({"id": "bot-" + Messages.uuid_v4()})
	if not await _table.update({"botSeats": seats}):
		return await _fail("bot: " + _table.last_error)
	var ed: Dictionary = await LimitedCore.fetch_editions(_s.api)
	if not ed["ok"]:
		return await _fail("draft-editions: " + str(ed["error"]))
	var recent: Array = LimitedCore.editions(ed["data"])["recent"]
	if recent.is_empty():
		return await _fail("nessun set")
	var code := str(recent[0]["code"])
	if not await _table.update(LimitedCore.pack_source_body("set", [code], 3, sealed, "")):
		return await _fail("fonte dei pacchetti: " + _table.last_error)
	await _wait(func() -> bool: return str(_table.table.config.get("packSource", "")) == "set", 10.0)
	_ok("tavolo %s privato con 7 bot, set %s, blocco %s" % [kind, code, LimitedCore.blocked(_table.table.config)])
	_table.draft_started.connect(func(lid: String, _d: String) -> void: _draft.begin(lid))
	_table.sealed_started.connect(func(lid: String) -> void: _draft.begin_sealed(lid))
	_step += 1
	if sealed:
		if not await _table.start_sealed():
			return await _fail("start_sealed: " + _table.last_error)
		if not await _wait(func() -> bool: return not _draft.pool_ref().is_empty(), 20.0):
			return await _fail("pool sealed non arrivato")
		_ok("sealed aperto, pool %s" % JSON.stringify(_draft.pool_ref()))
	else:
		if not await _table.start_draft():
			return await _fail("start_draft: " + _table.last_error)
		_draft_id = _draft.draft_id
		_ok("draft avviato")
		_step += 1
		if not await _picks():
			return false
	_step += 1
	return await _build(sealed)


func _picks() -> bool:
	_lobby.set_interest(["activeDrafts"], "smoke")
	var picks := 0
	var seen_yours := false
	var completed := [false]
	_draft.completed.connect(func(_r: Dictionary) -> void: completed[0] = true, CONNECT_ONE_SHOT)
	while not completed[0]:
		if not await _wait(func() -> bool: return completed[0] or (not _draft.state.is_empty() \
				and not (_draft.state["pack"] as Array).is_empty() and not _draft.picking), 60.0):
			return await _fail("nessun pacchetto dopo %d scelte (%s)" % [picks, _draft.last_error])
		if completed[0]:
			break
		_draft_id = _draft.draft_id
		var card: String = _draft.state["pack"][0]
		if not await _draft.pick(card):
			return await _fail("pick %s: %s" % [card, _draft.last_error])
		picks += 1
		if picks == 2:
			_lobby.refresh_all()
			seen_yours = await _wait(func() -> bool:
				return (_lobby.active_drafts as Array).any(func(e: Variant) -> bool:
					return e is Dictionary and str(e.get("lobbyId", "")) == _table.table.id), 15.0)
			_ok("a metà draft \"Yours\" %s il draft" % ("contiene" if seen_yours else "NON contiene"))
			if not seen_yours:
				return await _fail("draft non elencato in activeDrafts")
		await _sleep(PAUSE)
	_lobby.set_interest([], "smoke")
	_ok("draft completo dopo %d scelte, pool %s" % [picks, JSON.stringify(_draft.pool_ref())])
	return true


func _build(sealed: bool) -> bool:
	var b := LimitedBuildScreen.new()
	b.session = _s
	b.draft_service = _draft
	b.catalog = root.get_node_or_null("CardCatalog")
	root.add_child(b)
	if not await b.open(_draft.pool_ref()):
		b.queue_free()
		return await _fail("costruzione: " + b.note_text())
	if sealed:
		var pool: Array = b.pool_names()
		for i in mini(22, pool.size()):
			b.move(pool[i], true)
	var missing: int = LimitedCore.min_deck() - b.deck_names().size()
	if missing > 0:
		b.basics_panel().add("Island", missing)
	if b.save_button().disabled:
		b.queue_free()
		return await _fail("Save deck spento con %s" % b.count_text())
	await b.save()
	b.queue_free()
	var dk := await _req(HTTPClient.METHOD_GET, "/decks")
	var fmt := "sealed" if sealed else "draft"
	var found: Array = (dk.data as Array).filter(func(e: Variant) -> bool:
		return e is Dictionary and str(e.get("format", "")) == fmt) if dk.data is Array else []
	if found.is_empty():
		return await _fail("deck %s non trovato nella libreria" % fmt)
	_ok("deck %s salvato: %s (%s carte)" % [fmt, found[0].get("name", "?"), found[0].get("cardCount", "?")])
	return true


## Fine di un giro: draft lasciato, tavolo chiuso.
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
	_step = 7
	await _close_round()
	await _leftovers()
	var dk := await _req(HTTPClient.METHOD_GET, "/decks")
	if dk.data is Array:
		for e in dk.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				await _req(HTTPClient.METHOD_DELETE, "/decks/" + str(e["id"]))
	var live := await _req(HTTPClient.METHOD_GET, "/me/live")
	var decks := await _req(HTTPClient.METHOD_GET, "/decks")
	var left := []
	var d: Dictionary = live.data if live.data is Dictionary else {}
	for k in ["lobbies", "drafts", "matches"]:
		if d.get(k) is Array and not (d[k] as Array).is_empty():
			left.append("%s %d" % [k, (d[k] as Array).size()])
	if not (decks.data is Array and (decks.data as Array).is_empty()):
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
