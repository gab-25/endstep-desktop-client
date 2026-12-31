extends SceneTree
## Osservazione dal vivo di draft e sealed (fase 4, progetto A): registra messaggi e risposte per
## la mappa delle API. Non è una prova del client: le chiamate draft/sealed sono fatte a mano.
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s res://tools/recon_draft.gd [-- draft|sealed|rejoin]
## (senza argomento: draft e poi sealed).
##
## Stesse regole di smoke_lobby.gd: solo un account ospite creato da questo strumento (cookie jar in
## tools/recon_draft/guest.jar, mai tools/xdg), solo tavoli privati con bot, richieste in sequenza
## con pause, mai la coda pubblica. Pulizia sempre: draft lasciato, partita conclusa con
## CONCEDE_MATCH, tavolo chiuso, deck salvati eliminati. Il registro grezzo (segreti oscurati) va in
## tools/recon_draft/<modo>.jsonl. Esce con 0 solo se alla fine non resta nulla di aperto.

const DIR := "res://../tools/recon_draft"
const TOTAL_TIMEOUT := 1200.0
const CLEANUP_SECS := 60.0
const PAUSE := 0.4
const BASICS := {"W": "Plains", "U": "Island", "B": "Swamp", "R": "Mountain", "G": "Forest"}

var _elapsed := 0.0
var _done := false
var _failed := false
var _cleaning := false
var _s: Node
var _dir := ""
var _log: FileAccess
var _table: TableService = null
var _draft_id := ""
var _match_ids: Array = []
var _deck_ids: Array = []
var _msgs: Array = []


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
	DirAccess.make_dir_recursive_absolute(_dir)
	_s.jar_path = _dir.path_join("guest.jar")
	var args := OS.get_cmdline_user_args()
	var modes := ["draft", "sealed"] if args.is_empty() else [args[0]]
	if not await _guest():
		await _cleanup_and_quit()
		return
	await _leftovers()
	for m in modes:
		_open_log(m)
		var ok := false
		if m == "draft" or m == "rejoin":
			ok = await _draft(m == "rejoin")
		else:
			ok = await _sealed()
		await _close_round()
		if not ok:
			_failed = true
			break
	await _cleanup_and_quit()


# --- registro ------------------------------------------------------------------------------------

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


# --- passi ---------------------------------------------------------------------------------------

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


func _open_table(kind: String) -> bool:
	_table = TableService.new()
	root.add_child(_table)
	if not await _table.create(kind, "recon " + kind, true):
		return await _fail("TableService.create(%s): %s" % [kind, _table.last_error])
	var t := await _req(HTTPClient.METHOD_GET, "/lobbies/" + _table.table.id, null, true)
	if not t.ok:
		return await _fail("GET tavolo %d" % t.status)
	var seats := []
	for i in 7:
		seats.append({"id": "bot-" + Messages.uuid_v4()})
	var b := await _req(HTTPClient.METHOD_PATCH, "/lobbies/" + _table.table.id, {"botSeats": seats}, true)
	if not b.ok:
		return await _fail("PATCH botSeats %d %s" % [b.status, JSON.stringify(b.data)])
	print("OK tavolo %s privato con 7 bot" % kind)
	# Senza cube il server rifiuta l'avvio ("Host must select a cube…"): pacchetti da un set
	# ufficiale, come "Packs from → Official set" del sito.
	var ed := await _req(HTTPClient.METHOD_GET, "/forge/formats/draft-editions")
	var code := _edition(ed.data)
	if code == "":
		return await _fail("nessuna espansione in draft-editions")
	var n := 6 if kind == "sealed" else 3
	var sets := []
	for i in n:
		sets.append(code)
	var key := "sealedPackSets" if kind == "sealed" else "packSets"
	var src := await _req(HTTPClient.METHOD_PATCH, "/lobbies/" + _table.table.id,
		{"packSource": "set", key: sets, "nativeBoosterSize": true}, true)
	if not src.ok:
		return await _fail("PATCH packSource %d %s" % [src.status, JSON.stringify(src.data)])
	print("OK pacchetti dal set %s" % code)
	return true


## Codice di un'espansione dall'elenco di draft-editions (forma ancora da vedere: si prova).
func _edition(data: Variant) -> String:
	var list: Variant = data
	if data is Dictionary:
		for k in ["editions", "sets", "data", "items"]:
			if data.get(k) is Array:
				list = data[k]
				break
	if list is Array and not (list as Array).is_empty():
		var e: Variant = list[0]
		if e is Dictionary:
			for k in ["code", "setCode", "id"]:
				if e.get(k) != null and str(e[k]) != "":
					return str(e[k])
		elif e is String:
			return e
	return ""


## `probe`: dopo 2 scelte registra come il server elenca il draft in corso (rientro da "Yours"):
## `GET /drafts/active` e `GET /me/live`, salvati anche in `rejoin_*.json`.
func _draft(probe := false) -> bool:
	if not await _open_table("draft"):
		return false
	var lid := _table.table.id
	await _req(HTTPClient.METHOD_GET, "/cubes")
	var st := await _req(HTTPClient.METHOD_POST, "/lobbies/%s/start" % lid, null, true)
	if not st.ok:
		return await _fail("start %d %s" % [st.status, JSON.stringify(st.data)])
	_draft_id = str(st.data.get("draftId", "")) if st.data is Dictionary else ""
	print("OK draft avviato %s" % _draft_id)
	var picks := 0
	var last_key := ""
	var complete: Dictionary = {}
	var undo_tried := false
	var deadline := _elapsed + 900.0
	while _elapsed < deadline:
		var mark := _msgs.size()
		var d := await _req(HTTPClient.METHOD_GET, "/lobbies/%s/draft" % lid, null, true)
		var state: Dictionary = d.data if d.data is Dictionary else {}
		if state.get("isComplete") == true and state.get("completionSettled", true) == true:
			complete = state
			break
		for i in range(mark, _msgs.size()):
			if _msgs[i]["type"] == "DRAFT_COMPLETE":
				complete = _msgs[i]["payload"]
		if not complete.is_empty():
			break
		if _draft_id == "":
			_draft_id = str(state.get("draftId", ""))
		var pack: Array = state.get("pack", []) if state.get("pack") is Array else []
		var key := "%s:%s" % [state.get("packNumber"), state.get("pickNumber")]
		if pack.is_empty() or key == last_key:
			await _sleep(1.5)
			continue
		var card: Variant = pack[0]
		var cname := str(card.get("name", "")) if card is Dictionary else str(card)
		if picks == 2 and not undo_tried:
			# Prova la selezione provvisoria (PUT selection) prima della scelta.
			await _req(HTTPClient.METHOD_PUT, "/drafts/%s/selection" % _draft_id, {"cardName": cname}, true)
		var p := await _req(HTTPClient.METHOD_POST, "/drafts/%s/pick" % _draft_id, {"cardName": cname}, true)
		if not p.ok:
			return await _fail("pick %d %s" % [p.status, JSON.stringify(p.data)])
		picks += 1
		last_key = key
		if probe and picks == 2:
			for path in ["/drafts/active", "/me/live"]:
				var r := await _req(HTTPClient.METHOD_GET, path)
				var f := FileAccess.open(_dir.path_join("rejoin_%s.json" % path.get_file()), FileAccess.WRITE)
				f.store_string(JSON.stringify(_redact(r.data), "  "))
				f.close()
				print("OK rientro %s: %s" % [path, JSON.stringify(_redact(r.data)).left(400)])
		if picks == 3 and not undo_tried:
			undo_tried = true
			await _req(HTTPClient.METHOD_POST, "/drafts/%s/undo" % _draft_id, null, true)
			last_key = ""
		if p.data is Dictionary and p.data.get("isComplete") == true:
			complete = p.data
			break
	if complete.is_empty():
		return await _fail("draft non completato dopo %d scelte" % picks)
	print("OK draft completo dopo %d scelte: %s" % [picks, JSON.stringify(complete.keys())])
	await _sleep(2.0)
	var match_id := str(complete.get("matchId", "")) if complete.get("matchId") != null else ""
	var pool: Array = []
	if _draft_id != "":
		var pl := await _req(HTTPClient.METHOD_GET, "/drafts/%s/pool" % _draft_id, null, true)
		pool = _names(pl.data)
	if match_id != "":
		_match_ids.append(match_id)
		var mm := await _req(HTTPClient.METHOD_GET, "/matches/" + match_id, null, true)
		if pool.is_empty():
			pool = _names(mm.data)
	print("OK pool di %d carte, match %s" % [pool.size(), match_id])
	if pool.is_empty():
		return await _fail("pool vuoto")
	await _req(HTTPClient.METHOD_GET, "/lobbies/" + lid, null, true)
	if match_id != "":
		return await _submit(match_id, pool)
	# Tavolo senza torneo: niente partita. Come il sito (DeckBuildView, source=draft): il deck va
	# nella libreria ("Draft pool — <data>") e il pool si reclama con quel deck.
	var deck := await _build(pool)
	var cr := await _req(HTTPClient.METHOD_POST, "/decks", {"name": "Draft pool — recon", "format": "draft",
		"cards": _stacks(deck[0]), "sideboard": _stacks(deck[1])})
	var deck_id := str(cr.data.get("id", "")) if cr.data is Dictionary else ""
	if deck_id == "":
		return await _fail("POST /decks %d %s" % [cr.status, JSON.stringify(cr.data)])
	_deck_ids.append(deck_id)
	var cl := await _req(HTTPClient.METHOD_POST, "/drafts/%s/pool/claim" % _draft_id, {"deckId": deck_id}, true)
	print("OK deck salvato e pool reclamato: %d %s" % [cl.status, JSON.stringify(cl.data)])
	await _sleep(3.0)
	await _req(HTTPClient.METHOD_GET, "/lobbies/" + lid, null, true)
	await _req(HTTPClient.METHOD_GET, "/drafts/active")
	await _req(HTTPClient.METHOD_GET, "/me/live")
	return true


func _sealed() -> bool:
	if not await _open_table("sealed"):
		return false
	var lid := _table.table.id
	var st := await _req(HTTPClient.METHOD_POST, "/lobbies/%s/sealed" % lid, null, true)
	if not st.ok:
		return await _fail("sealed %d %s" % [st.status, JSON.stringify(st.data)])
	var match_id := str(st.data.get("matchId", "")) if st.data is Dictionary and st.data.get("matchId") != null else ""
	await _sleep(2.0)
	var sp := await _req(HTTPClient.METHOD_GET, "/lobbies/%s/sealed-pool" % lid, null, true)
	var pool := _names(sp.data)
	if match_id != "":
		_match_ids.append(match_id)
		var mm := await _req(HTTPClient.METHOD_GET, "/matches/" + match_id, null, true)
		if pool.is_empty():
			pool = _names(mm.data)
	print("OK sealed: pool di %d carte, match %s" % [pool.size(), match_id])
	if pool.is_empty():
		return await _fail("pool sealed vuoto")
	if match_id != "":
		return await _submit(match_id, pool)
	# Come il draft da tavolo: deck nella libreria ("Sealed pool — <data>") e claim del pool.
	var deck := await _build(pool)
	var cr := await _req(HTTPClient.METHOD_POST, "/decks", {"name": "Sealed pool — recon", "format": "sealed",
		"cards": _stacks(deck[0]), "sideboard": _stacks(deck[1])})
	var deck_id := str(cr.data.get("id", "")) if cr.data is Dictionary else ""
	if deck_id == "":
		return await _fail("POST /decks %d %s" % [cr.status, JSON.stringify(cr.data)])
	_deck_ids.append(deck_id)
	var cl := await _req(HTTPClient.METHOD_POST, "/lobbies/%s/sealed-pool/claim" % lid, null, true)
	print("OK deck sealed salvato, claim: %d %s" % [cl.status, JSON.stringify(cl.data)])
	await _sleep(3.0)
	await _req(HTTPClient.METHOD_GET, "/lobbies/" + lid, null, true)
	await _req(HTTPClient.METHOD_GET, "/lobbies/%s/sealed-pool" % lid, null, true)
	await _req(HTTPClient.METHOD_GET, "/me/live")
	return true


## Deck di 40 carte: 23 carte del pool (prima quelle dei due colori più presenti, poi le altre) e
## 17 terre base di quei colori; il resto del pool va in sideboard.
func _submit(match_id: String, pool: Array) -> bool:
	if match_id == "":
		print("NOTA nessun matchId: deck non inviato")
		return true
	var deck := await _build(pool)
	var r := await _req(HTTPClient.METHOD_POST, "/matches/%s/deck" % match_id,
		{"deck": deck[0], "sideboard": deck[1], "commanders": []}, true)
	print("OK deck inviato: %d %s" % [r.status, JSON.stringify(r.data)])
	await _sleep(8.0)
	await _req(HTTPClient.METHOD_GET, "/matches/" + match_id, null, true)
	await _req(HTTPClient.METHOD_GET, "/matches/active")
	await _req(HTTPClient.METHOD_GET, "/me/live")
	return r.ok


## [mazzo, sideboard] in nomi ripetuti.
func _stacks(names: Array) -> Array:
	var counts := {}
	var order: Array = []
	for n in names:
		if not counts.has(n):
			order.append(n)
		counts[n] = int(counts.get(n, 0)) + 1
	return order.map(func(n: String) -> Dictionary: return {"name": n, "quantity": counts[n]})


func _build(pool: Array) -> Array:
	var counts := {}
	for n in pool:
		var info := await _card_colors(str(n))
		for c in info:
			counts[c] = int(counts.get(c, 0)) + 1
	var cols: Array = counts.keys()
	cols.sort_custom(func(a: String, b: String) -> bool: return counts[a] > counts[b])
	cols = cols.slice(0, 2)
	if cols.is_empty():
		cols = ["G"]
	var main: Array = []
	var side: Array = []
	for n in pool:
		if main.size() < 23:
			main.append(n)
		else:
			side.append(n)
	for i in 17:
		main.append(BASICS[cols[i % cols.size()]])
	return [main, side]


var _color_cache := {}


func _card_colors(card_name: String) -> Array:
	if _color_cache.has(card_name):
		return _color_cache[card_name]
	var out: Array = []
	if _color_cache.size() < 60:
		await _sleep(0.15)
		var r: ApiResult = await _s.api.request(HTTPClient.METHOD_GET,
			"/api/public/v1/cards/batch?name=" + card_name.uri_encode())
		if r.data is Dictionary and r.data.get("cards") is Array and not (r.data["cards"] as Array).is_empty():
			var c: Variant = r.data["cards"][0].get("card", {})
			if c is Dictionary and c.get("colors") is Array:
				out = c["colors"]
	_color_cache[card_name] = out
	return out


func _names(data: Variant) -> Array:
	var src: Variant = null
	if data is Dictionary:
		for k in ["picks", "pool", "cards", "sealedPool"]:
			if data.get(k) is Array and not (data[k] as Array).is_empty():
				src = data[k]
				break
	elif data is Array:
		src = data
	var out: Array = []
	if src is Array:
		for e in src:
			out.append(str(e.get("name", "")) if e is Dictionary else str(e))
	return out.filter(func(n: String) -> bool: return n != "")


func _concede(match_id: String) -> void:
	if _s.socket == null:
		return
	var env := Messages.game_action(match_id, {"type": "CONCEDE_MATCH"})
	_s.socket.send(env["type"], env["payload"])
	_rec("sent", {"type": "CONCEDE_MATCH", "matchId": match_id})


## Fine di un giro: partite concesse, draft lasciato, tavolo chiuso.
func _close_round() -> void:
	for id in _match_ids:
		_concede(id)
		await _sleep(4.0)
	_match_ids.clear()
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
	await _close_round()
	await _leftovers()
	var dk := await _req(HTTPClient.METHOD_GET, "/decks")
	if dk.data is Array:
		for e in dk.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				await _req(HTTPClient.METHOD_DELETE, "/decks/" + str(e["id"]))
	var mine := await _req(HTTPClient.METHOD_GET, "/lobbies/mine")
	var active := await _req(HTTPClient.METHOD_GET, "/matches/active")
	var drafts := await _req(HTTPClient.METHOD_GET, "/drafts/active")
	var decks := await _req(HTTPClient.METHOD_GET, "/decks")
	var left := []
	for pair in [["tavoli", mine], ["partite", active], ["draft", drafts], ["deck", decks]]:
		var r: ApiResult = pair[1]
		if not (r.data is Array and (r.data as Array).is_empty()):
			left.append("%s %s" % [pair[0], (r.data as Array).size() if r.data is Array else r.status])
	print("FINE: %s" % ("nulla di aperto" if left.is_empty() else "RESTI: " + ", ".join(left)))
	if _log != null:
		_log.close()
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
	print("FAIL " + Redact.text(err))
	_rec("fail", {"error": err})
	return false
