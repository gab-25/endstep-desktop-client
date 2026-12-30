extends SceneTree
## Prova dal vivo della fase 3: lobby, tavoli e deck attraverso i servizi veri (Session, Lobby,
## Decks, TableService, MatchService, DeckLegality, CardSearch, DeckImport).
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s tools/smoke_lobby.gd [-- --import-link]
## Con --import-link prova anche `POST /api/decks/import-link` con un deck pubblico (una richiesta
## verso un sito esterno: solo quando serve, non a ogni run).
## Stampa `OK <n> <descrizione>` per passo, `CHECK <nome>: <esito>` per le verifiche dal vivo di ciò
## che prima si conosceva solo dal bundle, e `FAIL <n> <errore>` al primo errore (esce con 1).
##
## Solo un account ospite creato da questo strumento, con il suo cookie jar in
## tools/smoke_lobby/guest.jar (mai tools/xdg, che ha la sessione dell'utente: `Session.jar_path`
## si sposta prima di ogni accesso). Solo tavoli privati, con il bot. Mai la coda pubblica: nessun
## `POST /api/queue` (solo `GET /api/queue` e `GET /api/queue/activity` in lettura). Le richieste
## sono in sequenza, con una pausa tra l'una e l'altra. Pulizia sempre: partita abbandonata
## (CONCEDE_MATCH), tavolo chiuso, deck e cartelle eliminati, pin dei formati rimessi com'erano.
## Esce con 0 solo se alla fine non resta nulla di aperto.

const JAR_PATH := "res://../tools/smoke_lobby/guest.jar"
const TOTAL_TIMEOUT := 300.0
const CLEANUP_SECS := 40.0
const PAUSE := 0.4
## Un deck pubblico di uno dei siti supportati, per una sola prova di `import-link`.
const IMPORT_URL := "https://archidekt.com/decks/1"


## ApiClient che tiene l'ultima risposta, per stampare la forma di quella di `import-link` senza
## una seconda richiesta.
class RecApi extends ApiClient:
	var last: ApiResult = null

	func request(method: int, path: String, body: Variant = null, bearer: String = "") -> ApiResult:
		last = await super.request(method, path, body, bearer)
		return last


var _elapsed := 0.0
var _step := 0
var _done := false
var _failed := false
var _cleaning := false
var _clock_offset := 0.0

var _s: Node # Session
var _decks: Node
var _lobby: Node
var _jar := ""
var _msgs: Array = [] # messaggi del socket principale {type, payload}

var _deck_ids: Array = [] # deck creati, finché non risultano eliminati
var _folder_ids: Array = []
var _pins_orig: Variant = null
var _pins_touched := false
var _table: TableService = null
var _match_id := ""
var _ms: MatchService = null
var _checks: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if not _done and not _cleaning and _elapsed >= TOTAL_TIMEOUT:
		print("FAIL %d timeout complessivo di %ds" % [_step, int(TOTAL_TIMEOUT)])
		_failed = true
		_cleanup_and_quit.call_deferred()
	if not _done and _elapsed >= TOTAL_TIMEOUT + CLEANUP_SECS:
		print("pulizia interrotta: scadenza")
		_done = true
		quit(1)
	return false


func _run() -> void:
	_s = root.get_node_or_null("Session")
	_decks = root.get_node_or_null("Decks")
	_lobby = root.get_node_or_null("Lobby")
	if _s == null or _decks == null or _lobby == null:
		print("FAIL 0 autoload Session/Decks/Lobby assenti")
		quit(1)
		return
	_jar = ProjectSettings.globalize_path(JAR_PATH).simplify_path()
	DirAccess.make_dir_recursive_absolute(_jar.get_base_dir())
	# Prima di ogni accesso: il jar della sessione è quello dello strumento, mai user://session.jar.
	_s.jar_path = _jar
	# La finestra dell'annulla (60 s) si fa scadere spostando in avanti l'orologio di Decks.
	_decks.clock = func() -> float: return Time.get_ticks_msec() / 1000.0 + _clock_offset
	# Headless la finestra risulta minimizzata e Lobby non rilegge nulla (come il sito in
	# background): qui la finestra non c'è, quindi vale come visibile.
	_lobby.hidden = func() -> bool: return false
	for f in [_step_guest, _step_leftovers, _step_reads, _step_pins, _step_decks, _step_folders,
			_step_import, _step_table, _step_match, _step_final_decks]:
		if not await f.call():
			return
	await _cleanup_and_quit()


# --- passi -----------------------------------------------------------------------------------------

func _step_guest() -> bool:
	_step = 1
	var reused := false
	if FileAccess.file_exists(_jar):
		# Controllo con un client a parte: il socket si apre solo per un ospite.
		var probe := ApiClient.from_config(ClientConfig.load_config())
		root.add_child(probe)
		probe.jar = CookieJar.load(_jar)
		var me := await probe.request(HTTPClient.METHOD_GET, "/api/auth/me")
		probe.queue_free()
		if me.status == 200 and me.data is Dictionary and me.data.get("user") is Dictionary \
				and BotMatch.is_guest(me.data["user"]):
			reused = await _s.restore()
		else:
			DirAccess.remove_absolute(_jar)
	if not reused:
		var res: LoginResult = await _s.login_guest()
		if not res.ok:
			return await _fail("POST /api/auth/guest: " + res.message)
	if not BotMatch.is_guest(_s.user):
		return await _fail("l'account non risulta un ospite: stop")
	if not await _wait(func() -> bool: return _s.socket != null and _s.socket.state == "ready" \
			and _s.cell_api.is_ready(), 25.0):
		return await _fail("socket principale non pronto")
	_s.socket.message.connect(func(t: String, p: Dictionary) -> void: _msgs.append({"type": t, "payload": p}))
	_ok("ospite %s, socket pronto con la cell" % ("riusato" if reused else "creato"))
	return true


## Resti di un run interrotto: partite abbandonate, tavoli chiusi.
func _step_leftovers() -> bool:
	_step = 2
	var m := await _http_get("/api/matches/active")
	if m.data is Array:
		for e in m.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				print("resto: partita %s, CONCEDE_MATCH" % str(e["id"]))
				var env := Messages.game_action(str(e["id"]), {"type": "CONCEDE_MATCH"})
				_s.socket.send(env["type"], env["payload"])
				await _sleep(3.0)
	var l := await _http_get("/api/lobbies/mine")
	if l.data is Array:
		for e in l.data:
			if e is Dictionary and str(e.get("id", "")) != "":
				var r: ApiResult = await _s.cell_api.request(HTTPClient.METHOD_DELETE, "/lobbies/" + str(e["id"]))
				print("resto: tavolo chiuso (%d)" % r.status)
	_ok("nessun resto aperto")
	return true


## Letture: last-decks, catalogo dei formati, legalità dell'elenco, queue/activity con range/terms.
func _step_reads() -> bool:
	_step = 3
	var r := await _http_get("/api/me/last-decks")
	_check("GET /api/me/last-decks", r, r.ok and r.data is Dictionary and r.data.get("lastDecks") is Array)

	var cat: Array = await _decks.format_catalog()
	var first: Dictionary = cat[0] if not cat.is_empty() else {}
	var managed := cat.filter(func(e: Dictionary) -> bool: return e.get("managed") == true)
	var choices := FormatChoices.choices(cat)
	_checks.append("GET /api/forge/formats: %d formati, chiavi %s; managed %d, policyProfileId in %d; FormatChoices %d voci%s" % [
		cat.size(), first.keys(), managed.size(),
		cat.filter(func(e: Dictionary) -> bool: return e.has("policyProfileId")).size(), choices.size(),
		"" if not cat.is_empty() and first.has("id") and first.has("displayName") else " (FORMA DIVERSA)"])
	print("CHECK " + Redact.text(_checks[-1]))

	var leg: Variant = await _decks.library_legality("smoke", true)
	var raw := await _http_get("/api/decks/legality")
	_check("GET /api/decks/legality (nessun deck)", raw, leg is Dictionary and raw.data is Dictionary \
		and raw.data.has("verdicts"))

	var q := await _http_get("/api/queue")
	if not (q.data is Dictionary and q.data.get("formatOptions") is Array):
		return await _fail("GET /api/queue: " + _describe(q))
	var ranked := ""
	var other := ""
	for o in q.data["formatOptions"]:
		if o is Dictionary and o.get("ranked") == true and ranked == "" and str(o.get("id")) != "casual":
			ranked = str(o["id"])
		elif o is Dictionary and other == "" and str(o.get("id")) != ranked:
			other = str(o["id"])
	var formats := [ranked, other]
	formats.sort()
	# Stessa codifica di FindMatchPanel.activity_query.
	var query := "&".join(["formats=" + ",".join(formats).uri_encode(), "stakes=" + "either".uri_encode(),
		"length=" + "any".uri_encode(), "range=" + ("%s:%d" % [ranked, 200]).uri_encode(),
		"terms=" + ("%s:%s:%s" % [other, "casual", "quick"]).uri_encode()])
	var a := await _http_get("/api/queue/activity?" + query)
	_check("GET /api/queue/activity con range e terms (%s)" % query, a, a.ok and a.data is Dictionary \
		and a.data.has("games") and a.data.has("windowHours"))
	_ok("letture fatte")
	return true


## PUT /api/me/format-pins e ritorno ai pin di prima.
func _step_pins() -> bool:
	_step = 4
	var g := await _http_get("/api/me/format-pins")
	if not (g.data is Dictionary and g.data.has("pins")):
		return await _fail("GET /api/me/format-pins: " + _describe(g))
	_pins_orig = g.data["pins"]
	var want: Array = ["Pauper"] if not (_pins_orig is Array) else (_pins_orig as Array) + ["Pauper"]
	if _pins_orig is Array and "Pauper" in _pins_orig:
		want = (_pins_orig as Array).filter(func(x) -> bool: return x != "Pauper")
	_pins_touched = true
	var p := await _req(HTTPClient.METHOD_PUT, "/api/me/format-pins", {"pins": want})
	var g2 := await _http_get("/api/me/format-pins")
	_check("PUT /api/me/format-pins %s (prima %s, poi GET %s)" % [want, _pins_orig,
		g2.data.get("pins") if g2.data is Dictionary else null], p,
		p.ok and p.data is Dictionary and p.data.get("pins") == want)
	if not await _restore_pins():
		return await _fail("pin dei formati non rimessi com'erano")
	_ok("pin dei formati provati e rimessi (%s)" % [_pins_orig])
	return true


## Deck: creazione, stampa e nome (salvataggio), copertina, legalità, eliminazione con annulla.
func _step_decks() -> bool:
	_step = 5
	if not await _decks.load_list():
		return await _fail("Decks.load_list: " + _decks.last_error)
	var d1 := _new_deck("smoke one", [["Mountain", 56], ["Lightning Bolt", 4]])
	var id1: String = await _decks.create(d1)
	if id1 == "":
		return await _fail("Decks.create: " + _decks.last_error)
	_deck_ids.append(id1)
	await _sleep(PAUSE)

	var cs := CardSearch.new()
	root.add_child(cs)
	var prints: Array = await cs.printings("Lightning Bolt")
	cs.queue_free()
	var pick: Dictionary = {}
	for p in prints:
		if str(p.get("set", "")) != "" and str(p.get("collector_number", "")) != "":
			pick = p
			break
	if pick.is_empty():
		return await _fail("nessuna stampa di Lightning Bolt (%s)" % cs.last_error)
	for c in d1.main:
		if c.name == "Lightning Bolt":
			c.printing = str(pick["printing"])
	d1.name = "smoke one edited"
	var saved := [false, ""]
	var on_saved := func(id: String) -> void:
		if id == id1:
			saved[0] = true
	var on_failed := func(id: String, msg: String) -> void:
		if id == id1:
			saved[1] = msg
	_decks.deck_saved.connect(on_saved)
	_decks.save_failed.connect(on_failed)
	_decks.save(d1)
	await _wait(func() -> bool: return saved[0] or saved[1] != "", 15.0)
	_decks.deck_saved.disconnect(on_saved)
	_decks.save_failed.disconnect(on_failed)
	if not saved[0]:
		return await _fail("Decks.save: %s" % saved[1])
	var back: Deck = await _decks.fetch(id1)
	var bolt: DeckCard = null
	if back != null:
		for c in back.main:
			if c.name == "Lightning Bolt":
				bolt = c
	if back == null or back.name != "smoke one edited" or bolt == null or bolt.printing != str(pick["printing"]):
		return await _fail("deck riletto diverso (nome %s, stampa %s, attesa %s)" % [
			back.name if back else "?", bolt.printing if bolt else "?", pick["printing"]])
	await _sleep(PAUSE)
	if not await _decks.set_cover(id1, {"cardName": "Lightning Bolt", "setCode": bolt.set_code,
			"collectorNumber": bolt.collector_number}):
		return await _fail("Decks.set_cover: " + _decks.last_error)
	back = await _decks.fetch(id1)
	if back == null or not back.cover_chosen or back.cover != "Lightning Bolt" \
			or back.cover_set_code.to_lower() != bolt.set_code:
		return await _fail("copertina non salvata")
	_ok("deck creato, stampa %s e nome salvati, copertina scelta" % pick["printing"])

	var dl := DeckLegality.new()
	root.add_child(dl)
	var verdict := [{}]
	dl.verdict.connect(func(v: Dictionary) -> void: verdict[0] = v)
	dl.check(back, "Pauper")
	await _wait(func() -> bool: return not verdict[0].is_empty(), 15.0)
	dl.queue_free()
	var v: Dictionary = verdict[0]
	if v.get("legal") != true:
		return await _fail("DeckLegality Pauper: %s" % [v])
	_ok("DeckLegality: legale in Pauper (%d formati nel verdetto)" % (v.get("by_format", {}) as Dictionary).size())

	var leg: Variant = await _decks.library_legality("smoke2", true)
	var lv: Variant = leg.get("verdicts", {}).get(id1) if leg is Dictionary else null
	_checks.append("GET /api/decks/legality con un deck Pauper: pending %s, verdetto %s%s" % [
		leg.get("pending") if leg is Dictionary else "?", lv,
		"" if lv is Dictionary and lv.get("legal") == true else " (atteso legal:true; può essere in attesa)"])
	print("CHECK " + Redact.text(_checks[-1]))

	# Annulla prima della scadenza: nessun DELETE, il deck resta sul server.
	_decks.delete_with_undo(id1)
	await _sleep(1.0)
	if not _decks.undo_delete(id1):
		return await _fail("Decks.undo_delete rifiutato")
	_clock_offset += _decks.UNDO_SECS + 1.0
	await _sleep(1.0)
	var still := await _http_get("/api/decks/" + id1)
	if not still.ok:
		return await _fail("deck sparito dopo l'annulla (%d)" % still.status)
	_ok("eliminazione annullata entro la finestra: il deck c'è ancora")
	return true


## Cartelle: spostamento (parentId), ordine dei deck, eliminazione con annulla e definitiva.
func _step_folders() -> bool:
	_step = 6
	var fa: String = await _decks.create_folder("smoke A")
	if fa == "":
		return await _fail("create_folder: " + _decks.last_error)
	_folder_ids.append(fa)
	var fb: String = await _decks.create_folder("smoke B")
	if fb == "":
		return await _fail("create_folder: " + _decks.last_error)
	_folder_ids.append(fb)
	var d2 := _new_deck("smoke two", [["Forest", 60]])
	var id2: String = await _decks.create(d2)
	if id2 == "":
		return await _fail("Decks.create: " + _decks.last_error)
	_deck_ids.append(id2)
	var id1: String = _deck_ids[0]
	for id in [id1, id2]:
		await _sleep(PAUSE)
		if not await _decks.move_to_folder(id, fa):
			return await _fail("move_to_folder: " + _decks.last_error)

	# PATCH /api/folders/{id} {parentId}
	await _sleep(PAUSE)
	var moved: bool = await _decks.move_folder(fb, fa)
	var fl := await _http_get("/api/folders")
	var b := _find(fl.data.get("folders", []) if fl.data is Dictionary else [], fb)
	_check_bool("PATCH /api/folders/{id} {parentId} (Decks.move_folder): parentId letto %s" % b.get("parentId"),
		moved and str(b.get("parentId", "")) == fa)

	# PATCH /api/decks/reorder
	await _sleep(PAUSE)
	var before := await _http_get("/api/decks")
	var ok_reorder: bool = await _decks.reorder(fa, [id1, id2])
	var rr := await _http_get("/api/decks")
	_checks.append("PATCH /api/decks/reorder {folderId, orderedIds} (Decks.reorder): %s%s; ordine in GET /api/decks prima %s, dopo %s; chiavi %s" % [
		"ok" if ok_reorder else "ERRORE ", "" if ok_reorder else _decks.last_error,
		_order(before.data, [id1, id2]), _order(rr.data, [id1, id2]),
		(rr.data[0] as Dictionary).keys() if rr.data is Array and not rr.data.is_empty() else []])
	print("CHECK " + Redact.text(_checks[-1]))
	if not ok_reorder:
		return await _fail("Decks.reorder: " + _decks.last_error)

	# Eliminazione con annulla: nessun DELETE prima della scadenza.
	_decks.delete_folder_with_undo(fb)
	await _sleep(1.0)
	var undone: bool = _decks.undo_delete_folder(fb)
	_clock_offset += _decks.UNDO_SECS + 1.0
	await _sleep(1.0)
	fl = await _http_get("/api/folders")
	_check_bool("eliminazione di cartella annullata (Decks.undo_delete_folder): la cartella c'è ancora sul server",
		undone and not _find(fl.data.get("folders", []) if fl.data is Dictionary else [], fb).is_empty())

	# Eliminazione definitiva di A (con B dentro e i due deck) allo scadere della finestra.
	var deleted := [false, ""]
	var on_del := func(id: String) -> void:
		if id == fa:
			deleted[0] = true
	var on_del_fail := func(id: String, msg: String) -> void:
		if id == fa:
			deleted[1] = msg
	_decks.folder_deleted.connect(on_del)
	_decks.folder_delete_failed.connect(on_del_fail)
	_decks.delete_folder_with_undo(fa)
	_clock_offset += _decks.UNDO_SECS + 1.0
	await _wait(func() -> bool: return deleted[0] or deleted[1] != "", 15.0)
	_decks.folder_deleted.disconnect(on_del)
	_decks.folder_delete_failed.disconnect(on_del_fail)
	await _sleep(PAUSE)
	fl = await _http_get("/api/folders")
	var folders: Array = fl.data.get("folders", []) if fl.data is Dictionary else []
	var a_left := not _find(folders, fa).is_empty()
	var b_left := not _find(folders, fb).is_empty()
	var dk := await _http_get("/api/decks")
	var homes := []
	for id in [id1, id2]:
		homes.append(_find(dk.data if dk.data is Array else [], id).get("folderId", "<assente>"))
	_checks.append("DELETE /api/folders/{id} dopo la finestra (Decks.delete_folder_with_undo): %s; A rimasta %s, sottocartella B rimasta %s; folderId dei deck %s" % [
		"ok" if deleted[0] else "ERRORE " + str(deleted[1]), a_left, b_left, homes])
	print("CHECK " + Redact.text(_checks[-1]))
	if not a_left:
		_folder_ids.erase(fa)
	if not b_left:
		_folder_ids.erase(fb)
	if not deleted[0] or a_left:
		return await _fail("eliminazione della cartella non riuscita")
	if homes.any(func(h) -> bool: return h == "<assente>"):
		return await _fail("un deck è sparito con la cartella")
	_ok("cartelle: spostata, ordine, annulla, eliminata")
	return true


## POST /api/decks/import-link, una sola volta e solo con --import-link.
func _step_import() -> bool:
	_step = 7
	if not ("--import-link" in OS.get_cmdline_user_args()):
		_ok("import da link saltato (una prova sola: si fa con -- --import-link)")
		return true
	var rec := RecApi.new()
	rec.base_url = _s.api.base_url
	rec.user_agent = _s.api.user_agent
	rec.jar = _s.api.jar
	root.add_child(rec)
	var imp := DeckImport.new()
	imp.api = rec
	var out: Dictionary = await imp.from_link(IMPORT_URL)
	var shape: Variant = _shape(rec.last.data) if rec.last != null else null
	rec.queue_free()
	_checks.append("POST /api/decks/import-link {url: %s}: HTTP %d, forma %s; DeckImport: errore \"%s\" code \"%s\" label \"%s\" nome \"%s\", main %d righe, sideboard %d, comandanti %d, righe non lette %d" % [
		IMPORT_URL, rec.last.status if rec.last != null else 0, JSON.stringify(shape), out.get("error", ""),
		out.get("code", ""), out.get("label", ""), out.get("name", ""), (out.get("main", []) as Array).size(),
		(out.get("sideboard", []) as Array).size(), (out.get("commanders", []) as Array).size(),
		(out.get("errors", []) as Array).size()])
	print("CHECK " + Redact.text(_checks[-1]))
	_ok("import da link provato una volta")
	return true


## Tavolo privato: LISTS_CHANGED, opzioni, bot, visibilità, chat, deck e avvio.
func _step_table() -> bool:
	_step = 8
	var table_deck := _new_deck("smoke table", [["Mountain", 56], ["Lightning Bolt", 4]])
	var tid: String = await _decks.create(table_deck)
	if tid == "":
		return await _fail("Decks.create: " + _decks.last_error)
	_deck_ids.append(tid)

	var updates := {"n": 0}
	var on_list := func(l: String) -> void:
		if l == "lobbiesMine":
			updates["n"] += 1
	_lobby.list_updated.connect(on_list)
	_lobby.set_interest(["lobbiesMine"])
	await _wait(func() -> bool: return updates["n"] > 0, 10.0)
	var seen := int(updates["n"])
	var mark := _msgs.size()

	_table = TableService.new()
	root.add_child(_table)
	if not await _table.create("constructed", "smoke lobby", true):
		return await _fail("TableService.create: " + _table.last_error)
	var lid := _table.table.id
	if not _table.table.is_private:
		return await _fail("tavolo creato non privato")
	var got_changed := func() -> bool:
		for i in range(mark, _msgs.size()):
			var m: Dictionary = _msgs[i]
			if m["type"] == "LISTS_CHANGED" and "lobbiesMine" in (m["payload"].get("lists", []) as Array):
				return true
		return false
	var listed := func() -> bool:
		return int(updates["n"]) > seen and _lobby.my_tables.any(func(t: TableInfo) -> bool: return t.id == lid)
	var ok_changed := await _wait(got_changed, 15.0)
	var ok_listed := await _wait(listed, 15.0)
	_lobby.list_updated.disconnect(on_list)
	if not ok_changed or not ok_listed:
		var seen_types := []
		for i in range(mark, _msgs.size()):
			seen_types.append("%s%s" % [_msgs[i]["type"], _msgs[i]["payload"].get("lists", "")])
		return await _fail("Lobby: LISTS_CHANGED lobbiesMine %s, tavolo in my_tables %s (interesse %s, letture %d->%d, messaggi %s)" % [
			ok_changed, ok_listed, _lobby.interest(), seen, int(updates["n"]), seen_types])
	_ok("tavolo privato creato; LISTS_CHANGED lobbiesMine e Lobby.my_tables lo contiene")

	await _sleep(PAUSE)
	if not await _table.update({"name": "smoke lobby renamed", "gamesPerMatch": 1}):
		return await _fail("TableService.update: " + _table.last_error)
	# Visibilità "friends" sul tavolo ancora senza bot: un ospite non ha amici, quindi nessuno lo
	# vede; poi torna subito privato. "public" non si prova: con un posto libero il tavolo
	# comparirebbe nell'elenco pubblico e un giocatore vero potrebbe sedersi.
	var vis := []
	for value in ["friends", "private"]:
		await _sleep(PAUSE)
		var ok: bool = await _table.update({"visibility": value})
		vis.append("%s → %s (visibility %s, is_private %s)" % [value, "200" if ok else _table.last_error,
			_table.table.visibility, _table.table.is_private])
	if _table.table.visibility != "private" or not _table.table.is_private:
		return await _fail("il tavolo non è tornato privato")

	await _sleep(PAUSE)
	if not await _table.add_bot():
		return await _fail("TableService.add_bot: " + _table.last_error)
	if _table.table.config.get("vsBot") != true or _table.table.name != "smoke lobby renamed":
		return await _fail("opzioni non applicate (vsBot %s)" % _table.table.config.get("vsBot"))
	_ok("opzioni cambiate e bot aggiunto (tavolo pieno)")

	# Con il bot il server tiene il tavolo privato (il client nasconde la scelta, come il sito).
	await _sleep(PAUSE)
	var refused: bool = not await _table.update({"visibility": "friends"})
	vis.append("friends con il bot → %s (visibility %s)" % [_table.last_error if refused else "200",
		_table.table.visibility])
	_checks.append("PATCH /lobbies/{id} {visibility} sul tavolo privato dell'ospite: " + "; ".join(vis))
	print("CHECK " + Redact.text(_checks[-1]))
	if _table.table.visibility != "private" or not _table.table.is_private:
		return await _fail("il tavolo non è privato")

	# Chat del tavolo (U20).
	await _sleep(PAUSE)
	var cmark := _msgs.size()
	if not _table.send_chat("smoke check"):
		return await _fail("send_chat non inviato")
	var echoed := func() -> bool:
		return not _table.chat_log.is_empty() and _table.chat_log[-1].get("pending") == false
	var ok_chat := await _wait(echoed, 10.0)
	var echo_keys := []
	for i in range(cmark, _msgs.size()):
		if _msgs[i]["type"] == "CHAT":
			echo_keys = (_msgs[i]["payload"] as Dictionary).keys()
	_check_bool("CHAT sul tavolo privato dell'ospite: eco %s, chiavi %s, messageId %s" % [ok_chat, echo_keys,
		"presente" if ok_chat and str(_table.chat_log[-1].get("message_id", "")) != "" else "assente"], ok_chat)
	if not ok_chat:
		return await _fail("chat: nessuna eco del server")

	await _sleep(PAUSE)
	if not await _table.set_deck(tid):
		return await _fail("TableService.set_deck: " + _table.last_error)
	await _sleep(PAUSE)
	_match_id = await _table.launch()
	if _match_id == "":
		return await _fail("TableService.launch: %s %s" % [_table.last_error, _table.last_issues])
	_ok("deck scelto e tavolo avviato (resumed %s)" % _table.resumed)
	return true


func _step_match() -> bool:
	_step = 9
	_ms = MatchService.new()
	_ms.jar = _s.api.jar
	_ms.user_name = str(_s.user.get("username", ""))
	_ms.configure(_s.socket)
	root.add_child(_ms)
	var over := [false]
	_ms.game_over.connect(func(_i: Dictionary) -> void: over[0] = true)
	_ms.attach(_match_id)
	if not await _wait(func() -> bool: return _ms.state != null or _ms.status == "ended", 40.0) or _ms.state == null:
		return await _fail("MatchService: nessuno stato (status %s, %s)" % [_ms.status, _ms.end_reason])
	_ok("MatchService agganciato (status %s, acts %s)" % [_ms.status, _ms.acts])
	if not _ms.concede_match():
		return await _fail("CONCEDE_MATCH non inviato")
	if not await _wait(func() -> bool: return over[0] or _ms.status == "ended", 12.0):
		# Come in smoke_go_nogo: se CONCEDE_MATCH non chiude, si abbandona il game.
		_ms.concede_game()
		await _wait(func() -> bool: return over[0] or _ms.status == "ended", 10.0)
	if not over[0]:
		return await _fail("partita non chiusa dopo CONCEDE_MATCH (status %s)" % _ms.status)
	_match_id = ""
	_ok("CONCEDE_MATCH: GAME_OVER con isMatchOver")
	await _sleep(2.0)
	_table.leave()
	await _wait(func() -> bool: return _table.is_closed, 10.0)
	if not _table.is_closed:
		return await _fail("tavolo non chiuso: " + _table.last_error)
	var ld := await _http_get("/api/me/last-decks")
	var entries := []
	if ld.data is Dictionary and ld.data.get("lastDecks") is Array:
		for e in ld.data["lastDecks"]:
			if e is Dictionary:
				entries.append("{bucket %s, formatId %s, deckId %s}" % [e.get("bucket"), e.get("formatId"),
					"del deck del tavolo" if str(e.get("deckId", "")) in _deck_ids else e.get("deckId")])
	_checks.append("GET /api/me/last-decks dopo l'avvio con il deck (Pauper su tavolo casual): HTTP %d, forma %s, voci %s" % [
		ld.status, JSON.stringify(_shape(ld.data)), entries])
	print("CHECK " + Redact.text(_checks[-1]))
	_ok("tavolo chiuso dopo la partita")
	return true


## Eliminazione definitiva dei deck con Decks.delete_with_undo allo scadere della finestra.
func _step_final_decks() -> bool:
	_step = 10
	var gone := {}
	var on_del := func(id: String) -> void: gone[id] = true
	_decks.deck_deleted.connect(on_del)
	for id in _deck_ids:
		_decks.delete_with_undo(id)
	_clock_offset += _decks.UNDO_SECS + 1.0
	await _wait(func() -> bool: return gone.size() >= _deck_ids.size(), 20.0)
	_decks.deck_deleted.disconnect(on_del)
	for id in gone:
		_deck_ids.erase(id)
	if not _deck_ids.is_empty():
		return await _fail("deck non eliminati: %d" % _deck_ids.size())
	_ok("deck eliminati alla fine della finestra dell'annulla")
	return true


# --- pulizia ---------------------------------------------------------------------------------------

func _cleanup_and_quit() -> void:
	if _cleaning:
		return
	_cleaning = true
	if _match_id != "" and _s.socket != null:
		var env := Messages.game_action(_match_id, {"type": "CONCEDE_MATCH"})
		_s.socket.send(env["type"], env["payload"])
		print("pulizia: CONCEDE_MATCH inviato")
		await _sleep(4.0)
	if _table != null and _table.table != null and not _table.is_closed:
		_table.leave()
		await _wait(func() -> bool: return _table.is_closed, 8.0, true)
		print("pulizia: tavolo chiuso %s" % _table.is_closed)
	for id in _deck_ids.duplicate():
		var r := await _req(HTTPClient.METHOD_DELETE, "/api/decks/" + id)
		print("pulizia: DELETE deck -> %d" % r.status)
	for id in _folder_ids.duplicate():
		var r := await _req(HTTPClient.METHOD_DELETE, "/api/folders/" + id)
		print("pulizia: DELETE cartella -> %d" % r.status)
	if _pins_touched:
		await _restore_pins()

	# Verifica finale: niente di aperto.
	var clean := true
	var mine := await _http_get("/api/lobbies/mine")
	var active := await _http_get("/api/matches/active")
	var dk := await _http_get("/api/decks")
	var fl := await _http_get("/api/folders")
	var pins := await _http_get("/api/me/format-pins")
	var leftovers := []
	if not (mine.data is Array and mine.data.is_empty()):
		leftovers.append("tavoli %s" % [mine.data.size() if mine.data is Array else mine.status])
	if not (active.data is Array and active.data.is_empty()):
		leftovers.append("partite %s" % [active.data.size() if active.data is Array else active.status])
	if not (dk.data is Array and dk.data.is_empty()):
		leftovers.append("deck %s" % [dk.data.size() if dk.data is Array else dk.status])
	if not (fl.data is Dictionary and (fl.data.get("folders", []) as Array).is_empty()):
		leftovers.append("cartelle")
	if not (pins.data is Dictionary and pins.data.get("pins") == _pins_target()):
		leftovers.append("pin %s invece di %s" % [pins.data.get("pins") if pins.data is Dictionary else "?", _pins_target()])
	clean = leftovers.is_empty()
	print("FINE: lobbies/mine %s, matches/active %s, decks %s, folders %s, pins %s -> %s" % [
		(mine.data as Array).size() if mine.data is Array else mine.status, (active.data as Array).size() if active.data is Array else active.status,
		(dk.data as Array).size() if dk.data is Array else dk.status,
		(fl.data.get("folders", []) as Array).size() if fl.data is Dictionary else fl.status,
		pins.data.get("pins") if pins.data is Dictionary else pins.status,
		"nulla di aperto" if clean else "RESTI: " + ", ".join(leftovers)])
	if _s.socket != null:
		_s.socket.close()
	_done = true
	quit(0 if clean and not _failed else 1)


func _restore_pins() -> bool:
	var target := _pins_target()
	var r := await _req(HTTPClient.METHOD_PUT, "/api/me/format-pins", {"pins": target})
	var g := await _http_get("/api/me/format-pins")
	var ok: bool = g.data is Dictionary and g.data.get("pins") == target
	_checks.append("PUT /api/me/format-pins {pins: %s} (ritorno): HTTP %d%s, GET %s" % [target, r.status,
		"" if r.ok else " " + JSON.stringify(r.data), g.data.get("pins") if g.data is Dictionary else g.status])
	print("CHECK " + Redact.text(_checks[-1]))
	if ok:
		_pins_touched = false
	return ok


## Pin da rimettere. `PUT {pins: null}` risponde 400 (dal vivo) e il sito non lo manda mai: un
## ospite senza pin salvati (`null`, Gioca mostra i formati predefiniti del sito) torna a quei
## formati predefiniti salvati, cioè quello che vedeva prima.
func _pins_target() -> Array:
	return (_pins_orig as Array) if _pins_orig is Array else FindMatchPanel.DEFAULT_PINS


# --- supporto --------------------------------------------------------------------------------------

func _new_deck(deck_name: String, cards: Array) -> Deck:
	var d := Deck.new()
	d.name = deck_name
	d.format = "constructed"
	d.format_id = "Pauper"
	for c in cards:
		var dc := DeckCard.new()
		dc.name = c[0]
		dc.count = c[1]
		d.main.append(dc)
	d.complete = true
	return d


func _http_get(path: String) -> ApiResult:
	return await _req(HTTPClient.METHOD_GET, path)


func _req(method: int, path: String, body: Variant = null) -> ApiResult:
	await _sleep(PAUSE)
	return await _s.api.request(method, path, body)


func _find(list: Variant, id: String) -> Dictionary:
	if list is Array:
		for e in list:
			if e is Dictionary and str(e.get("id", "")) == id:
				return e
	return {}


## Posizioni dei deck `ids` nell'elenco (per vedere se l'ordine segue `reorder`).
func _order(list: Variant, ids: Array) -> Array:
	var out := []
	for id in ids:
		var pos := -1
		if list is Array:
			for i in (list as Array).size():
				if list[i] is Dictionary and str(list[i].get("id", "")) == id:
					pos = i
		out.append(pos)
	return out


func _check(label: String, r: ApiResult, ok: bool) -> void:
	_checks.append("%s: HTTP %d, %s, forma %s" % [label, r.status, "come atteso" if ok else "DIVERSO DAL CODICE",
		JSON.stringify(_shape(r.data))])
	print("CHECK " + Redact.text(_checks[-1]))


func _check_bool(label: String, ok: bool) -> void:
	_checks.append("%s: %s" % [label, "come atteso" if ok else "DIVERSO DAL CODICE"])
	print("CHECK " + Redact.text(_checks[-1]))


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


func _ok(desc: String) -> void:
	print("OK %d %s" % [_step, Redact.text(desc)])


func _fail(err: String) -> bool:
	if _cleaning:
		return false
	_failed = true
	print("FAIL %d %s" % [_step, Redact.text(err)])
	await _cleanup_and_quit()
	return false


func _describe(r: ApiResult) -> String:
	return Redact.text("%s status %d %s" % [r.error, r.status, JSON.stringify(_shape(r.data))])


## Forma della risposta (chiavi e tipi; segreti oscurati), per la mappa delle API.
func _shape(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = "<redacted>" if Redact.secret_keys().has(str(k).to_lower()) else _shape(v[k])
		return out
	if v is Array:
		return [_shape(v[0])] if v.size() > 0 else []
	return type_string(typeof(v))
